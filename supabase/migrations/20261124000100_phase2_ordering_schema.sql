-- =============================================================================
-- EZ Menu - Phase 2: Ordering and payments, schema
--
-- Tables
--   order_settings            per-branch rules (order types, tax, service charge, payments)
--   delivery_zones            per-branch delivery areas with charge, minimum and ETA
--   order_counters            sequential order numbers per branch
--   orders, order_items       the order and its lines (names and prices are snapshots)
--   order_events              timeline and audit trail
--   payments                  payments and refunds ledger
--   payment_gateway_configs   merchant credentials per business (service role only)
--   payment_webhook_events    raw gateway callbacks for idempotency (service role only)
--   notification_outbox       customer messages waiting to be sent (service role only)
--
-- Rules this schema enforces
--   * Customers (anon) never touch these tables. They use the RPCs in the next
--     migration, which recompute every price on the server.
--   * Dashboard members can READ orders, items, events and payments. They cannot
--     write them directly; every change goes through an RPC that checks the
--     transition and writes the audit trail.
--   * Gateway secrets and raw callbacks are visible to the service role only.
-- =============================================================================

-- ----------------------------------------------------------------------------
-- Helpers
-- ----------------------------------------------------------------------------

-- Secret token a customer uses to follow their order (no sign in needed).
create or replace function public.generate_order_token()
returns text
language sql
volatile
as $$
  select substr(replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', ''), 1, 28);
$$;

-- uuid cast that returns NULL instead of failing.
create or replace function public.safe_uuid(p_text text)
returns uuid
language plpgsql
immutable
as $$
begin
  return p_text::uuid;
exception when others then
  return null;
end;
$$;

-- Bangladesh mobile number in the 01XXXXXXXXX form, or NULL when it is not one.
create or replace function public.normalize_bd_phone(p_phone text)
returns text
language plpgsql
immutable
as $$
declare
  v text := regexp_replace(coalesce(p_phone, ''), '[\s\-\(\)]', '', 'g');
begin
  if v like '+88%' then
    v := substr(v, 4);
  elsif v like '88%' and char_length(v) = 13 then
    v := substr(v, 3);
  end if;
  if v ~ '^01[3-9][0-9]{8}$' then
    return v;
  end if;
  return null;
end;
$$;

-- ----------------------------------------------------------------------------
-- order_settings: one row per branch
-- ----------------------------------------------------------------------------
create table public.order_settings (
  branch_id uuid primary key references public.branches (id) on delete cascade,

  -- What the branch accepts
  ordering_enabled  boolean not null default true,
  dine_in_enabled   boolean not null default true,
  takeaway_enabled  boolean not null default true,
  delivery_enabled  boolean not null default false,
  acceptance_mode   text not null default 'manual' check (acceptance_mode in ('manual','auto')),
  prep_time_min     smallint not null default 20 check (prep_time_min between 0 and 600),
  min_order_amount  numeric(12,2) not null default 0 check (min_order_amount >= 0),

  -- What dine-in customers must tell us (takeaway and delivery always need both)
  require_name_dine_in  boolean not null default false,
  require_phone_dine_in boolean not null default false,

  -- Tax and service charge
  tax_label            text not null default 'VAT' check (char_length(btrim(tax_label)) between 1 and 20),
  tax_rate             numeric(5,2) not null default 0 check (tax_rate between 0 and 100),
  tax_mode             text not null default 'exclusive' check (tax_mode in ('exclusive','inclusive')),
  tax_registration_no  text check (tax_registration_no is null or char_length(tax_registration_no) <= 60),
  service_charge_rate  numeric(5,2) not null default 0 check (service_charge_rate between 0 and 100),
  service_charge_types text[] not null default array['dine_in']::text[]
                         check (service_charge_types <@ array['dine_in','takeaway','delivery']::text[]),

  -- Delivery
  delivery_provider       text not null default 'restaurant' check (delivery_provider in ('restaurant','third_party')),
  delivery_default_charge numeric(12,2) not null default 0 check (delivery_default_charge >= 0),
  delivery_out_of_zone    text not null default 'block' check (delivery_out_of_zone in ('block','default_charge')),
  delivery_eta_min        smallint not null default 45 check (delivery_eta_min between 5 and 600),

  -- Payments
  cash_types            text[] not null default array['dine_in','takeaway','delivery']::text[]
                          check (cash_types <@ array['dine_in','takeaway','delivery']::text[]),
  online_payment_enabled boolean not null default false,
  online_required_types text[] not null default '{}'::text[]
                          check (online_required_types <@ array['dine_in','takeaway','delivery']::text[]),
  -- 0 = off. Otherwise the customer may pay this share online now and the rest later.
  advance_percent       smallint not null default 0 check (advance_percent between 0 and 99),

  -- Choosing a later time (takeaway and delivery)
  allow_scheduled     boolean not null default true,
  schedule_lead_min   smallint not null default 30 check (schedule_lead_min between 0 and 1440),
  schedule_max_days   smallint not null default 2 check (schedule_max_days between 1 and 14),

  -- Cancellation and alerts
  customer_can_cancel boolean not null default true,
  pending_alert_min   smallint not null default 5 check (pending_alert_min between 1 and 120),

  -- Customer messages (in-app tracking is always on)
  notify_sms   boolean not null default false,
  notify_email boolean not null default false,

  -- Receipt wording
  receipt_header_en text check (receipt_header_en is null or char_length(receipt_header_en) <= 200),
  receipt_header_bn text check (receipt_header_bn is null or char_length(receipt_header_bn) <= 200),
  receipt_footer_en text check (receipt_footer_en is null or char_length(receipt_footer_en) <= 300),
  receipt_footer_bn text check (receipt_footer_bn is null or char_length(receipt_footer_bn) <= 300),

  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create trigger order_settings_set_updated_at
  before update on public.order_settings
  for each row execute function public.set_updated_at();

-- Every branch gets its settings row, now and in the future.
create or replace function public.create_default_order_settings()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  insert into public.order_settings (branch_id) values (new.id) on conflict (branch_id) do nothing;
  return new;
end;
$$;

create trigger branches_create_order_settings
  after insert on public.branches
  for each row execute function public.create_default_order_settings();

insert into public.order_settings (branch_id)
select id from public.branches
on conflict (branch_id) do nothing;

-- ----------------------------------------------------------------------------
-- delivery_zones
-- ----------------------------------------------------------------------------
create table public.delivery_zones (
  id         uuid primary key default gen_random_uuid(),
  branch_id  uuid not null references public.branches (id) on delete cascade,
  name_en    text check (name_en is null or char_length(name_en) <= 120),
  name_bn    text check (name_bn is null or char_length(name_bn) <= 120),
  charge     numeric(12,2) not null default 0 check (charge >= 0),
  min_order  numeric(12,2) not null default 0 check (min_order >= 0),
  free_delivery_over numeric(12,2) check (free_delivery_over is null or free_delivery_over > 0),
  eta_min    smallint check (eta_min is null or eta_min between 5 and 600),
  is_active  boolean not null default true,
  sort_order integer not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint delivery_zones_name_required
    check (coalesce(btrim(name_en), '') <> '' or coalesce(btrim(name_bn), '') <> '')
);

create index delivery_zones_branch_idx on public.delivery_zones (branch_id, sort_order);

create trigger delivery_zones_set_updated_at
  before update on public.delivery_zones
  for each row execute function public.set_updated_at();

-- ----------------------------------------------------------------------------
-- order_counters: 1001, 1002, ... per branch
-- ----------------------------------------------------------------------------
create table public.order_counters (
  branch_id uuid primary key references public.branches (id) on delete cascade,
  last_no   bigint not null default 1000
);

create or replace function public.next_order_no(p_branch_id uuid)
returns bigint
language sql
volatile
security definer
set search_path = public
as $$
  insert into public.order_counters as c (branch_id, last_no)
  values (p_branch_id, 1001)
  on conflict (branch_id) do update set last_no = c.last_no + 1
  returning c.last_no;
$$;

-- ----------------------------------------------------------------------------
-- orders
-- ----------------------------------------------------------------------------
create table public.orders (
  id           uuid primary key default gen_random_uuid(),
  business_id  uuid not null references public.businesses (id) on delete cascade,
  branch_id    uuid not null references public.branches (id) on delete restrict,
  order_no     bigint not null,
  public_token text not null unique default public.generate_order_token(),

  order_type   text not null check (order_type in ('dine_in','takeaway','delivery')),
  source       text not null default 'customer' check (source in ('customer','staff')),
  status       text not null default 'new'
                 check (status in ('pending_payment','new','confirmed','preparing','ready',
                                   'out_for_delivery','served','completed','cancelled','rejected')),

  -- Where the order came from
  qr_code_id   uuid references public.qr_codes (id) on delete set null,
  table_id     uuid references public.restaurant_tables (id) on delete set null,
  table_name   text,

  -- Customer
  customer_name  text check (customer_name is null or char_length(customer_name) <= 120),
  customer_phone text check (customer_phone is null or char_length(customer_phone) <= 32),
  customer_email text check (customer_email is null or char_length(customer_email) <= 160),
  language       text not null default 'bn' check (language in ('bn','en')),
  note           text check (note is null or char_length(note) <= 500),

  -- Delivery
  delivery_zone_id     uuid references public.delivery_zones (id) on delete set null,
  delivery_zone_name   text,
  delivery_provider    text check (delivery_provider is null or delivery_provider in ('restaurant','third_party')),
  delivery_district    text check (delivery_district is null or char_length(delivery_district) <= 80),
  delivery_thana       text check (delivery_thana is null or char_length(delivery_thana) <= 80),
  delivery_area        text check (delivery_area is null or char_length(delivery_area) <= 120),
  delivery_address     text check (delivery_address is null or char_length(delivery_address) <= 300),
  delivery_instructions text check (delivery_instructions is null or char_length(delivery_instructions) <= 300),

  -- Timing
  scheduled_for      timestamptz,
  estimated_ready_at timestamptz,

  -- Money (rates are snapshots of the settings at the time of the order)
  currency        text not null default 'BDT' check (char_length(currency) = 3),
  subtotal        numeric(12,2) not null default 0 check (subtotal >= 0),
  item_savings    numeric(12,2) not null default 0 check (item_savings >= 0),
  discount_total  numeric(12,2) not null default 0 check (discount_total >= 0),
  service_rate    numeric(5,2) not null default 0,
  service_charge  numeric(12,2) not null default 0 check (service_charge >= 0),
  tax_label       text not null default 'VAT',
  tax_rate        numeric(5,2) not null default 0,
  tax_mode        text not null default 'exclusive' check (tax_mode in ('exclusive','inclusive')),
  tax_total       numeric(12,2) not null default 0 check (tax_total >= 0),
  delivery_charge numeric(12,2) not null default 0 check (delivery_charge >= 0),
  total           numeric(12,2) not null default 0 check (total >= 0),

  -- Payment
  payment_method  text not null default 'cash' check (payment_method in ('cash','online')),
  payment_status  text not null default 'unpaid'
                    check (payment_status in ('unpaid','pending','partially_paid','paid','failed','refunded')),
  amount_paid     numeric(12,2) not null default 0 check (amount_paid >= 0),
  amount_refunded numeric(12,2) not null default 0 check (amount_refunded >= 0),

  -- Timeline
  placed_at    timestamptz not null default now(),
  confirmed_at timestamptz,
  preparing_at timestamptz,
  ready_at     timestamptz,
  dispatched_at timestamptz,
  served_at    timestamptz,
  completed_at timestamptz,
  cancelled_at timestamptz,
  cancel_reason text check (cancel_reason is null or char_length(cancel_reason) <= 300),
  cancelled_by  text check (cancelled_by is null or cancelled_by in ('customer','staff','system')),

  -- The same request sent twice must not create two orders.
  client_request_id uuid,

  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),

  unique (branch_id, order_no)
);

create unique index orders_client_request_idx
  on public.orders (branch_id, client_request_id) where client_request_id is not null;
create index orders_business_placed_idx on public.orders (business_id, placed_at desc);
create index orders_branch_status_idx   on public.orders (branch_id, status, placed_at desc);
create index orders_phone_idx           on public.orders (branch_id, customer_phone, placed_at desc)
  where customer_phone is not null;
create index orders_table_idx           on public.orders (table_id, placed_at desc)
  where table_id is not null;

create trigger orders_set_updated_at
  before update on public.orders
  for each row execute function public.set_updated_at();

create or replace function public.business_of_order(p_order_id uuid)
returns uuid
language sql
stable
security definer
set search_path = public
as $$
  select o.business_id from public.orders o where o.id = p_order_id;
$$;

-- ----------------------------------------------------------------------------
-- order_items
-- ----------------------------------------------------------------------------
create table public.order_items (
  id          uuid primary key default gen_random_uuid(),
  order_id    uuid not null references public.orders (id) on delete cascade,
  business_id uuid not null references public.businesses (id) on delete cascade,
  line_no     smallint not null,
  item_id     uuid references public.menu_items (id) on delete set null,
  name_en     text,
  name_bn     text,
  quantity    smallint not null check (quantity between 1 and 99),
  unit_price           numeric(12,2) not null check (unit_price >= 0),
  original_unit_price  numeric(12,2) not null check (original_unit_price >= 0),
  line_total           numeric(12,2) not null check (line_total >= 0),
  -- [{group_id, group_name_en, group_name_bn, option_id, name_en, name_bn, price, mode}]
  options     jsonb not null default '[]'::jsonb,
  note        text check (note is null or char_length(note) <= 300),
  prep_time_min smallint,
  -- A line removed by staff stays on record but no longer counts.
  is_voided   boolean not null default false,
  voided_reason text check (voided_reason is null or char_length(voided_reason) <= 300),
  created_at  timestamptz not null default now(),
  unique (order_id, line_no)
);

create index order_items_order_idx on public.order_items (order_id, line_no);
create index order_items_business_item_idx on public.order_items (business_id, item_id);

-- ----------------------------------------------------------------------------
-- order_events: timeline for the customer, audit trail for staff
-- ----------------------------------------------------------------------------
create table public.order_events (
  id          uuid primary key default gen_random_uuid(),
  -- Several events can be written in one transaction (and so share a timestamp);
  -- seq keeps the timeline in the order things happened.
  seq         bigint generated always as identity,
  order_id    uuid not null references public.orders (id) on delete cascade,
  business_id uuid not null references public.businesses (id) on delete cascade,
  kind        text not null
                check (kind in ('placed','status','payment','refund','edit','note','system')),
  from_status text,
  to_status   text,
  actor_kind  text not null default 'system' check (actor_kind in ('customer','staff','system','gateway')),
  actor_id    uuid,
  message     text check (message is null or char_length(message) <= 500),
  meta        jsonb not null default '{}'::jsonb,
  created_at  timestamptz not null default now()
);

create index order_events_order_idx on public.order_events (order_id, seq);

-- ----------------------------------------------------------------------------
-- payments: money in (kind payment) and money out (kind refund)
-- ----------------------------------------------------------------------------
create table public.payments (
  id          uuid primary key default gen_random_uuid(),
  order_id    uuid not null references public.orders (id) on delete cascade,
  business_id uuid not null references public.businesses (id) on delete cascade,
  branch_id   uuid not null references public.branches (id) on delete restrict,
  kind        text not null default 'payment' check (kind in ('payment','refund')),
  method      text not null check (method in ('cash','card','mfs','online','other')),
  provider    text check (provider is null or char_length(provider) <= 40),
  channel     text check (channel is null or char_length(channel) <= 60),
  amount      numeric(12,2) not null check (amount > 0),
  status      text not null default 'succeeded' check (status in ('pending','succeeded','failed','cancelled')),
  -- Gateway transaction id we generate (tran_id) and the bank or MFS reference we receive.
  tran_id     text,
  reference   text check (reference is null or char_length(reference) <= 120),
  -- Cash handed over and change given back
  tendered    numeric(12,2) check (tendered is null or tendered >= 0),
  change_given numeric(12,2) check (change_given is null or change_given >= 0),
  note        text check (note is null or char_length(note) <= 300),
  failure_reason text check (failure_reason is null or char_length(failure_reason) <= 200),
  received_by uuid references auth.users (id) on delete set null,
  created_at  timestamptz not null default now(),
  completed_at timestamptz
);

create unique index payments_tran_idx on public.payments (provider, tran_id) where tran_id is not null;
-- One bank transaction can never be credited twice.
create unique index payments_reference_once_idx
  on public.payments (provider, reference)
  where provider is not null and reference is not null and status = 'succeeded' and kind = 'payment';
create index payments_order_idx on public.payments (order_id, created_at);
create index payments_business_idx on public.payments (business_id, created_at desc);

-- ----------------------------------------------------------------------------
-- Gateway credentials and callbacks (service role only)
-- ----------------------------------------------------------------------------
create table public.payment_gateway_configs (
  business_id uuid not null references public.businesses (id) on delete cascade,
  provider    text not null check (provider in ('sslcommerz')),
  mode        text not null default 'sandbox' check (mode in ('sandbox','live')),
  store_id    text not null check (char_length(store_id) between 1 and 120),
  secret      text not null check (char_length(secret) between 1 and 240),
  is_active   boolean not null default true,
  updated_at  timestamptz not null default now(),
  primary key (business_id, provider)
);

create table public.payment_webhook_events (
  id          uuid primary key default gen_random_uuid(),
  provider    text not null,
  event_key   text not null,
  tran_id     text,
  payload     jsonb not null default '{}'::jsonb,
  result      text,
  received_at timestamptz not null default now(),
  unique (provider, event_key)
);

-- ----------------------------------------------------------------------------
-- notification_outbox (service role only)
-- ----------------------------------------------------------------------------
create table public.notification_outbox (
  id          uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses (id) on delete cascade,
  order_id    uuid not null references public.orders (id) on delete cascade,
  channel     text not null check (channel in ('sms','email')),
  recipient   text not null,
  template    text not null,
  locale      text not null default 'bn' check (locale in ('bn','en')),
  payload     jsonb not null default '{}'::jsonb,
  status      text not null default 'pending' check (status in ('pending','sending','sent','failed')),
  attempts    smallint not null default 0,
  last_error  text,
  locked_at   timestamptz,
  created_at  timestamptz not null default now(),
  sent_at     timestamptz
);

create index notification_outbox_pending_idx on public.notification_outbox (created_at) where status = 'pending';
create index notification_outbox_order_idx on public.notification_outbox (order_id);

-- ----------------------------------------------------------------------------
-- Row level security
-- ----------------------------------------------------------------------------
alter table public.order_settings          enable row level security;
alter table public.delivery_zones          enable row level security;
alter table public.order_counters          enable row level security;
alter table public.orders                  enable row level security;
alter table public.order_items             enable row level security;
alter table public.order_events            enable row level security;
alter table public.payments                enable row level security;
alter table public.payment_gateway_configs enable row level security;
alter table public.payment_webhook_events  enable row level security;
alter table public.notification_outbox     enable row level security;

create policy order_settings_select on public.order_settings
  for select to authenticated
  using (public.is_business_member(public.business_of_branch(branch_id)));
create policy order_settings_write on public.order_settings
  for all to authenticated
  using (public.can_manage_business(public.business_of_branch(branch_id)))
  with check (public.can_manage_business(public.business_of_branch(branch_id)));

create policy delivery_zones_select on public.delivery_zones
  for select to authenticated
  using (public.is_business_member(public.business_of_branch(branch_id)));
create policy delivery_zones_write on public.delivery_zones
  for all to authenticated
  using (public.can_manage_operations(public.business_of_branch(branch_id)))
  with check (public.can_manage_operations(public.business_of_branch(branch_id)));

create policy orders_select on public.orders
  for select to authenticated using (public.is_business_member(business_id));
create policy order_items_select on public.order_items
  for select to authenticated using (public.is_business_member(business_id));
create policy order_events_select on public.order_events
  for select to authenticated using (public.is_business_member(business_id));
create policy payments_select on public.payments
  for select to authenticated using (public.is_business_member(business_id));

-- order_counters, payment_gateway_configs, payment_webhook_events and
-- notification_outbox get no policy: only the service role and the
-- SECURITY DEFINER functions can reach them.

-- ----------------------------------------------------------------------------
-- Table privileges (new tables get Supabase's broad defaults, so state them)
-- ----------------------------------------------------------------------------
revoke all on public.order_settings, public.delivery_zones, public.order_counters,
              public.orders, public.order_items, public.order_events, public.payments,
              public.payment_gateway_configs, public.payment_webhook_events,
              public.notification_outbox
  from anon;

-- Dashboard users read orders; only RPCs write them.
revoke insert, update, delete, truncate on
  public.orders, public.order_items, public.order_events, public.payments
  from authenticated;

revoke all on public.order_counters, public.payment_gateway_configs,
              public.payment_webhook_events, public.notification_outbox
  from authenticated;

-- ----------------------------------------------------------------------------
-- Realtime: the dashboard listens for new and changed orders. Supabase only;
-- skipped where the publication does not exist.
-- ----------------------------------------------------------------------------
do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    alter publication supabase_realtime add table public.orders;
  end if;
exception when duplicate_object then
  null;
end;
$$;
