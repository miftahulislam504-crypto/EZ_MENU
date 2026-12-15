-- ============================================================================
-- EZ Menu Phase 5, slice B: POS and ERP integration, inventory and stock integration
--
--   integration_connections   one row per connected system (EZ POS, EZ ERP or a webhook)
--   integration_secrets       api key and signing secret, write only, never readable
--   integration_branch_map    our branch to the branch id of the other system
--   integration_item_map      our dish to the product id of the other system (one to one)
--   integration_events        the outbox: what we send (orders, payments, invoices, cancellations, refunds)
--   integration_sync_log      visible history of what came in and what went wrong
--   stock_levels              stock per branch and dish, from the other system or counted by hand
--
-- Principles
--   * EZ Menu works on its own. A connection is optional and can be paused at any time.
--   * Every kind of data has one master. Dish prices belong to EZ Menu unless the connection says
--     master_menu_price = 'external'. Stock belongs to nobody unless master_stock = 'external'.
--     An inbound change that the master rules do not allow is refused with a reason, never applied.
--   * A failed send is never silent: the event stays in the outbox with its error, is retried with
--     backoff, and staff can retry or skip it. An order from a branch that is not mapped becomes a
--     visible 'skipped' event instead of nothing.
--   * The same dish maps to one external product and the reverse (unique on both sides).
--   * Stock closes a dish only when it was available, and reopens only a dish that stock closed
--     itself. A dish that staff closed or reopened by hand is never touched by stock again.
--
-- Permissions (no new keys): connections, secrets and maps need 'business.manage'. The stock board
-- is seen by people who may set availability, operate the kitchen or view reports; counts and low
-- levels are set by people who may set availability.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- Tables
-- ----------------------------------------------------------------------------
create table public.integration_connections (
  id          uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses (id) on delete cascade,
  provider    text not null check (provider in ('ez_pos','ez_erp','webhook')),
  name        text not null check (char_length(btrim(name)) between 1 and 80),
  base_url    text check (base_url is null
                          or (char_length(base_url) <= 400 and base_url ~* '^https://[a-z0-9]([a-z0-9.-]*[a-z0-9])?(:[0-9]{1,5})?(/[^[:space:]]*)?$')),
  status      text not null default 'draft' check (status in ('draft','connected','paused','error')),
  -- Who owns dish prices: EZ Menu, or the other system (then inbound prices are applied).
  master_menu_price text not null default 'ez_menu' check (master_menu_price in ('ez_menu','external')),
  -- Who owns stock: nobody (counted by hand), or the other system.
  master_stock      text not null default 'none' check (master_stock in ('none','external')),
  push_orders        boolean not null default true,
  push_payments      boolean not null default true,
  push_invoices      boolean not null default false,
  push_cancellations boolean not null default true,
  stock_auto_sold_out boolean not null default true,
  stock_auto_restock  boolean not null default true,
  last_success_at     timestamptz,
  last_error          text check (last_error is null or char_length(last_error) <= 300),
  consecutive_failures int not null default 0 check (consecutive_failures >= 0),
  inbound_key_hash    text,
  inbound_key_hint    text check (inbound_key_hint is null or char_length(inbound_key_hint) <= 8),
  created_by  uuid references auth.users (id) on delete set null,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  unique (business_id, provider, name)
);
create index integration_connections_key_idx on public.integration_connections (inbound_key_hash)
  where inbound_key_hash is not null;
alter table public.integration_connections enable row level security;
create trigger integration_connections_set_updated_at before update on public.integration_connections
  for each row execute function public.set_updated_at();

create table public.integration_secrets (
  connection_id  uuid primary key references public.integration_connections (id) on delete cascade,
  api_key        text check (api_key is null or char_length(api_key) between 8 and 300),
  signing_secret text check (signing_secret is null or char_length(signing_secret) between 8 and 300),
  updated_at     timestamptz not null default now()
);
alter table public.integration_secrets enable row level security;

create table public.integration_branch_map (
  connection_id      uuid not null references public.integration_connections (id) on delete cascade,
  branch_id          uuid not null references public.branches (id) on delete cascade,
  external_branch_id text not null check (char_length(btrim(external_branch_id)) between 1 and 120),
  created_at         timestamptz not null default now(),
  primary key (connection_id, branch_id),
  unique (connection_id, external_branch_id)
);
alter table public.integration_branch_map enable row level security;

create table public.integration_item_map (
  connection_id       uuid not null references public.integration_connections (id) on delete cascade,
  item_id             uuid not null references public.menu_items (id) on delete cascade,
  external_product_id text not null check (char_length(btrim(external_product_id)) between 1 and 120),
  external_sku        text check (external_sku is null or char_length(external_sku) <= 120),
  last_synced_at      timestamptz,
  created_at          timestamptz not null default now(),
  primary key (connection_id, item_id),
  unique (connection_id, external_product_id)
);
create index integration_item_map_item_idx on public.integration_item_map (item_id);
alter table public.integration_item_map enable row level security;

create table public.integration_events (
  id            uuid primary key default gen_random_uuid(),
  business_id   uuid not null references public.businesses (id) on delete cascade,
  connection_id uuid not null references public.integration_connections (id) on delete cascade,
  branch_id     uuid references public.branches (id) on delete set null,
  kind          text not null check (kind in ('order_completed','payment_recorded','invoice_issued',
                                              'order_cancelled','refund_issued','test')),
  entity_type   text not null check (entity_type in ('order','payment','invoice','test')),
  entity_id     uuid,
  dedupe_key    text not null check (char_length(dedupe_key) between 1 and 160),
  payload       jsonb not null default '{}'::jsonb,
  status        text not null default 'pending' check (status in ('pending','sending','sent','failed','skipped')),
  attempts      int not null default 0 check (attempts >= 0),
  next_attempt_at timestamptz not null default now(),
  last_error    text check (last_error is null or char_length(last_error) <= 300),
  locked_at     timestamptz,
  created_at    timestamptz not null default now(),
  sent_at       timestamptz,
  unique (connection_id, dedupe_key)
);
create index integration_events_due_idx on public.integration_events (next_attempt_at) where status = 'pending';
create index integration_events_conn_idx on public.integration_events (connection_id, created_at desc);
create index integration_events_status_idx on public.integration_events (connection_id, status, created_at desc);
alter table public.integration_events enable row level security;

create table public.integration_sync_log (
  id            uuid primary key default gen_random_uuid(),
  business_id   uuid not null references public.businesses (id) on delete cascade,
  connection_id uuid not null references public.integration_connections (id) on delete cascade,
  direction     text not null check (direction in ('out','in')),
  kind          text not null check (char_length(kind) between 1 and 40),
  status        text not null check (status in ('applied','partial','rejected','error')),
  summary       jsonb not null default '{}'::jsonb,
  created_at    timestamptz not null default now()
);
create index integration_sync_log_conn_idx on public.integration_sync_log (connection_id, created_at desc);
alter table public.integration_sync_log enable row level security;

create table public.stock_levels (
  branch_id   uuid not null references public.branches (id) on delete cascade,
  item_id     uuid not null references public.menu_items (id) on delete cascade,
  business_id uuid not null references public.businesses (id) on delete cascade,
  quantity    numeric(14,3),
  low_level   numeric(14,3) check (low_level is null or low_level >= 0),
  source      text not null default 'manual' check (source in ('integration','manual')),
  connection_id uuid references public.integration_connections (id) on delete set null,
  closed_by_stock boolean not null default false,
  updated_at  timestamptz not null default now(),
  primary key (branch_id, item_id)
);
create index stock_levels_business_idx on public.stock_levels (business_id, branch_id);
alter table public.stock_levels enable row level security;

-- These tables hold secrets, keys and order data: staff reach them only through the functions below.
revoke all on public.integration_connections, public.integration_secrets, public.integration_branch_map,
              public.integration_item_map, public.integration_events, public.integration_sync_log,
              public.stock_levels from anon, authenticated;

-- ----------------------------------------------------------------------------
-- Small helpers
-- ----------------------------------------------------------------------------
create or replace function public._integration_biz(p_connection_id uuid)
returns uuid language sql stable security definer set search_path = public
as $$ select c.business_id from public.integration_connections c where c.id = p_connection_id; $$;

-- Seconds to wait after a failed attempt (attempt 1 is the first failure).
create or replace function public._integration_backoff(p_attempts int)
returns int language sql immutable
as $$
  select (array[30, 120, 600, 1800, 3600, 10800, 21600, 43200])[greatest(1, least(coalesce(p_attempts, 1), 8))];
$$;

-- A base url must be https and must not point at this machine or a private network.
create or replace function public._integration_url_check(p_url text)
returns void language plpgsql immutable
as $$
declare
  v_host text;
begin
  if p_url is null then
    return;
  end if;
  if char_length(p_url) > 400 or p_url !~* '^https://[a-z0-9]([a-z0-9.-]*[a-z0-9])?(:[0-9]{1,5})?(/[^[:space:]]*)?$' then
    raise exception 'The address must start with https:// and be a valid web address';
  end if;
  v_host := lower(substring(p_url from '^https://([^/:]+)'));
  if v_host = 'localhost' or v_host like '%.localhost' or v_host like '%.local' or v_host like '%.internal'
     or v_host ~ '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$' or position('.' in v_host) = 0 then
    raise exception 'Use a public web address with a domain name. Local and private addresses are not allowed';
  end if;
end;
$$;

create or replace function public._integration_health(
  p_status text, p_pending int, p_failed int, p_skipped int, p_failures int
) returns text language sql immutable
as $$
  select case
    when p_status = 'draft' then 'draft'
    when p_status = 'paused' then 'paused'
    when p_status = 'error' then 'error'
    when coalesce(p_failed, 0) > 0 or coalesce(p_skipped, 0) > 0 or coalesce(p_failures, 0) > 0 then 'attention'
    else 'healthy'
  end;
$$;

create or replace function public._stock_status(p_quantity numeric, p_low numeric)
returns text language sql immutable
as $$
  select case
    when p_quantity is null then 'untracked'
    when p_quantity <= 0 then 'out'
    when p_low is not null and p_quantity <= p_low then 'low'
    else 'ok'
  end;
$$;

create or replace function public._integration_log(
  p_business_id uuid, p_connection_id uuid, p_direction text, p_kind text, p_status text, p_summary jsonb
) returns void language sql volatile security definer set search_path = public
as $$
  insert into public.integration_sync_log (business_id, connection_id, direction, kind, status, summary)
  values (p_business_id, p_connection_id, p_direction, p_kind, p_status, coalesce(p_summary, '{}'::jsonb));
$$;

-- ----------------------------------------------------------------------------
-- The snapshot of an order that is sent. Money is copied as it stands, nothing is worked out again.
-- ----------------------------------------------------------------------------
create or replace function public._integration_order_payload(
  p_order_id uuid, p_connection_id uuid, p_kind text, p_entity_id uuid
) returns jsonb
language plpgsql stable security definer set search_path = public
as $$
declare
  o record;
  v_branch jsonb;
  v_items jsonb;
  v_payments jsonb;
  v_unmapped int;
  v_out jsonb;
  v_one jsonb;
begin
  select * into o from public.orders where id = p_order_id;
  if not found then
    return '{}'::jsonb;
  end if;
  select jsonb_build_object('id', b.id, 'name_en', b.name_en, 'name_bn', b.name_bn,
                            'external_id', m.external_branch_id)
    into v_branch
    from public.branches b
    left join public.integration_branch_map m on m.branch_id = b.id and m.connection_id = p_connection_id
   where b.id = o.branch_id;

  select coalesce(jsonb_agg(jsonb_build_object(
           'line_no', oi.line_no, 'item_id', oi.item_id,
           'external_product_id', im.external_product_id, 'external_sku', im.external_sku,
           'sku', mi.sku, 'name_en', oi.name_en, 'name_bn', oi.name_bn,
           'quantity', oi.quantity, 'unit_price', oi.unit_price, 'line_total', oi.line_total,
           'options', oi.options, 'note', oi.note) order by oi.line_no), '[]'::jsonb),
         count(*) filter (where im.external_product_id is null)
    into v_items, v_unmapped
    from public.order_items oi
    left join public.menu_items mi on mi.id = oi.item_id
    left join public.integration_item_map im on im.connection_id = p_connection_id and im.item_id = oi.item_id
   where oi.order_id = p_order_id and not oi.is_voided;

  select coalesce(jsonb_agg(jsonb_build_object(
           'id', p.id, 'kind', p.kind, 'method', p.method, 'provider', p.provider, 'channel', p.channel,
           'amount', p.amount, 'status', p.status, 'reference', p.reference, 'tran_id', p.tran_id,
           'completed_at', p.completed_at, 'created_at', p.created_at) order by p.created_at), '[]'::jsonb)
    into v_payments
    from public.payments p
   where p.order_id = p_order_id and p.status = 'succeeded';

  v_out := jsonb_build_object(
    'order', jsonb_build_object(
      'id', o.id, 'order_no', o.order_no, 'order_type', o.order_type, 'status', o.status,
      'placed_at', o.placed_at, 'completed_at', o.completed_at, 'cancelled_at', o.cancelled_at,
      'cancel_reason', o.cancel_reason, 'currency', o.currency, 'table_name', o.table_name,
      'subtotal', o.subtotal, 'item_savings', o.item_savings, 'discount_total', o.discount_total,
      'service_rate', o.service_rate, 'service_charge', o.service_charge,
      'tax_label', o.tax_label, 'tax_rate', o.tax_rate, 'tax_mode', o.tax_mode, 'tax_total', o.tax_total,
      'delivery_charge', o.delivery_charge, 'total', o.total,
      'payment_method', o.payment_method, 'payment_status', o.payment_status,
      'amount_paid', o.amount_paid, 'amount_refunded', o.amount_refunded,
      'customer_name', o.customer_name, 'customer_phone', o.customer_phone),
    'branch', v_branch,
    'items', v_items,
    'payments', v_payments,
    'unmapped_items', coalesce(v_unmapped, 0));

  if p_kind in ('payment_recorded', 'refund_issued') and p_entity_id is not null then
    select jsonb_build_object('id', p.id, 'kind', p.kind, 'method', p.method, 'provider', p.provider,
                              'channel', p.channel, 'amount', p.amount, 'reference', p.reference,
                              'tran_id', p.tran_id, 'completed_at', p.completed_at, 'created_at', p.created_at)
      into v_one from public.payments p where p.id = p_entity_id;
    v_out := v_out || jsonb_build_object('payment', v_one);
  end if;

  if p_kind = 'invoice_issued' then
    v_out := v_out || jsonb_build_object('invoice', jsonb_build_object(
      'number', (select upper(b.slug) from public.branches b where b.id = o.branch_id) || '-' || lpad(o.order_no::text, 6, '0'),
      'issued_at', coalesce(o.completed_at, now()),
      'tax_label', o.tax_label, 'tax_rate', o.tax_rate, 'tax_mode', o.tax_mode, 'tax_total', o.tax_total,
      'service_charge', o.service_charge, 'discount_total', o.discount_total,
      'delivery_charge', o.delivery_charge, 'total', o.total));
  end if;
  return v_out;
end;
$$;

-- ----------------------------------------------------------------------------
-- Queue an event for every connection that wants it. Idempotent through dedupe_key.
-- ----------------------------------------------------------------------------
create or replace function public._integration_enqueue(
  p_kind text, p_order_id uuid, p_entity_type text, p_entity_id uuid, p_dedupe text
) returns void
language plpgsql volatile security definer set search_path = public
as $$
declare
  c record;
  v_order record;
  v_ext text;
  v_wanted boolean;
begin
  select o.id, o.business_id, o.branch_id into v_order from public.orders o where o.id = p_order_id;
  if not found then
    return;
  end if;
  for c in
    select * from public.integration_connections
     where business_id = v_order.business_id and status in ('connected', 'error')
  loop
    v_wanted := case p_kind
      when 'order_completed'  then c.push_orders
      when 'invoice_issued'   then c.push_invoices
      when 'payment_recorded' then c.push_payments
      when 'refund_issued'    then c.push_payments
      when 'order_cancelled'  then c.push_cancellations
      else false end;
    continue when not v_wanted;
    select m.external_branch_id into v_ext
      from public.integration_branch_map m
     where m.connection_id = c.id and m.branch_id = v_order.branch_id;
    insert into public.integration_events
      (business_id, connection_id, branch_id, kind, entity_type, entity_id, dedupe_key, payload,
       status, last_error, next_attempt_at)
    values
      (v_order.business_id, c.id, v_order.branch_id, p_kind, p_entity_type, p_entity_id, p_dedupe,
       public._integration_order_payload(p_order_id, c.id, p_kind, p_entity_id),
       case when v_ext is null then 'skipped' else 'pending' end,
       case when v_ext is null then 'Branch not mapped' end,
       now())
    on conflict (connection_id, dedupe_key) do nothing;
  end loop;
end;
$$;

-- Orders: completed, cancelled or rejected. A failure here must never stop an order, so it is logged instead.
create or replace function public._integration_on_order_status()
returns trigger
language plpgsql volatile security definer set search_path = public
as $$
begin
  if new.status = 'completed' then
    perform public._integration_enqueue('order_completed', new.id, 'order', new.id, 'order_completed:' || new.id::text);
    perform public._integration_enqueue('invoice_issued', new.id, 'invoice', new.id, 'invoice_issued:' || new.id::text);
  elsif new.status in ('cancelled', 'rejected') then
    perform public._integration_enqueue('order_cancelled', new.id, 'order', new.id, 'order_cancelled:' || new.id::text);
  end if;
  return new;
exception when others then
  insert into public.integration_sync_log (business_id, connection_id, direction, kind, status, summary)
  select new.business_id, c.id, 'out', 'enqueue', 'error',
         jsonb_build_object('order_id', new.id, 'error', left(sqlerrm, 200))
    from public.integration_connections c
   where c.business_id = new.business_id and c.status in ('connected', 'error');
  return new;
end;
$$;

create trigger orders_integration_status
  after update of status on public.orders
  for each row
  when (old.status is distinct from new.status and new.status in ('completed', 'cancelled', 'rejected'))
  execute function public._integration_on_order_status();

-- Payments and refunds: when one becomes succeeded.
create or replace function public._integration_on_payment()
returns trigger
language plpgsql volatile security definer set search_path = public
as $$
begin
  if new.kind = 'refund' then
    perform public._integration_enqueue('refund_issued', new.order_id, 'payment', new.id, 'refund_issued:' || new.id::text);
  else
    perform public._integration_enqueue('payment_recorded', new.order_id, 'payment', new.id, 'payment_recorded:' || new.id::text);
  end if;
  return new;
exception when others then
  insert into public.integration_sync_log (business_id, connection_id, direction, kind, status, summary)
  select new.business_id, c.id, 'out', 'enqueue', 'error',
         jsonb_build_object('payment_id', new.id, 'error', left(sqlerrm, 200))
    from public.integration_connections c
   where c.business_id = new.business_id and c.status in ('connected', 'error');
  return new;
end;
$$;

create trigger payments_integration_insert
  after insert on public.payments
  for each row
  when (new.status = 'succeeded')
  execute function public._integration_on_payment();

create trigger payments_integration_update
  after update of status on public.payments
  for each row
  when (new.status = 'succeeded' and old.status is distinct from 'succeeded')
  execute function public._integration_on_payment();

-- ----------------------------------------------------------------------------
-- Stock: who closed a dish. A hand change on a branch dish takes the dish out of stock's hands.
-- ----------------------------------------------------------------------------
create or replace function public._stock_manual_override()
returns trigger
language plpgsql volatile security definer set search_path = public
as $$
begin
  if coalesce(current_setting('ez.stock_sync', true), '') <> '1' then
    update public.stock_levels
       set closed_by_stock = false, updated_at = now()
     where branch_id = new.branch_id and item_id = new.item_id and closed_by_stock;
  end if;
  return new;
end;
$$;

create trigger branch_item_settings_stock_owner
  after update of is_sold_out, sold_out_until on public.branch_item_settings
  for each row
  when (old.is_sold_out is distinct from new.is_sold_out or old.sold_out_until is distinct from new.sold_out_until)
  execute function public._stock_manual_override();

-- Set a stock quantity and close or reopen the dish by the rules above. Returns 'closed', 'reopened' or 'none'.
create or replace function public._stock_apply(
  p_business_id uuid, p_branch_id uuid, p_item_id uuid, p_quantity numeric,
  p_source text, p_connection_id uuid, p_auto_close boolean, p_auto_open boolean
) returns text
language plpgsql volatile security definer set search_path = public
as $$
declare
  v_closed boolean;
  v_sold boolean;
  v_result text := 'none';
begin
  insert into public.stock_levels (branch_id, item_id, business_id, quantity, source, connection_id)
  values (p_branch_id, p_item_id, p_business_id, p_quantity, p_source, p_connection_id)
  on conflict (branch_id, item_id) do update
    set quantity = excluded.quantity, source = excluded.source,
        connection_id = excluded.connection_id, updated_at = now();

  select s.closed_by_stock into v_closed
    from public.stock_levels s where s.branch_id = p_branch_id and s.item_id = p_item_id;

  select (i.is_sold_out and (i.sold_out_until is null or i.sold_out_until > now()))
         or (coalesce(b.is_sold_out, false) and (b.sold_out_until is null or b.sold_out_until > now()))
    into v_sold
    from public.menu_items i
    left join public.branch_item_settings b on b.item_id = i.id and b.branch_id = p_branch_id
   where i.id = p_item_id;

  perform set_config('ez.stock_sync', '1', true);
  if p_quantity is not null and p_quantity <= 0 then
    if p_auto_close and not coalesce(v_sold, false) then
      insert into public.branch_item_settings (branch_id, item_id, is_sold_out, sold_out_until)
      values (p_branch_id, p_item_id, true, null)
      on conflict (branch_id, item_id) do update set is_sold_out = true, sold_out_until = null;
      update public.stock_levels set closed_by_stock = true
       where branch_id = p_branch_id and item_id = p_item_id;
      v_result := 'closed';
    end if;
  elsif v_closed and p_auto_open then
    update public.branch_item_settings
       set is_sold_out = false, sold_out_until = null
     where branch_id = p_branch_id and item_id = p_item_id;
    update public.stock_levels set closed_by_stock = false
     where branch_id = p_branch_id and item_id = p_item_id;
    v_result := 'reopened';
  end if;
  perform set_config('ez.stock_sync', '', true);
  return v_result;
end;
$$;

-- ============================================================================
-- Service role only: the dispatcher and the inbound endpoint call these
-- ============================================================================

-- Which connection does this inbound key belong to. The key itself is never stored, only its hash.
create or replace function public.find_connection_by_key(p_key text)
returns jsonb
language sql stable security definer set search_path = public
as $$
  select jsonb_build_object(
           'id', c.id, 'business_id', c.business_id, 'provider', c.provider, 'name', c.name,
           'status', c.status, 'master_menu_price', c.master_menu_price, 'master_stock', c.master_stock)
    from public.integration_connections c
   where nullif(btrim(coalesce(p_key, '')), '') is not null
     and c.inbound_key_hash = encode(sha256(convert_to(btrim(p_key), 'utf8')), 'hex')
   limit 1;
$$;

-- Take the events that are due. Paused and draft connections keep their events waiting.
create or replace function public.claim_integration_events(p_limit int default 20)
returns jsonb
language plpgsql volatile security definer set search_path = public
as $$
declare
  v jsonb;
begin
  with picked as (
    select e.id
      from public.integration_events e
      join public.integration_connections c on c.id = e.connection_id
     where c.status in ('connected', 'error')
       and ((e.status = 'pending' and e.next_attempt_at <= now())
         or (e.status = 'sending' and e.locked_at < now() - interval '10 minutes'))
     order by e.created_at
     limit greatest(1, least(coalesce(p_limit, 20), 100))
     for update of e skip locked
  ), claimed as (
    update public.integration_events e
       set status = 'sending', attempts = e.attempts + 1, locked_at = now()
      from picked
     where e.id = picked.id
    returning e.*
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'event', jsonb_build_object('id', cl.id, 'kind', cl.kind, 'entity_type', cl.entity_type,
                                       'entity_id', cl.entity_id, 'dedupe_key', cl.dedupe_key,
                                       'payload', cl.payload, 'attempts', cl.attempts, 'created_at', cl.created_at),
           'connection', jsonb_build_object('id', c.id, 'provider', c.provider, 'name', c.name, 'base_url', c.base_url),
           'secrets', jsonb_build_object('api_key', s.api_key, 'signing_secret', s.signing_secret),
           'business', jsonb_build_object('id', b.id, 'slug', b.slug, 'name_en', b.name_en, 'name_bn', b.name_bn),
           'branch', jsonb_build_object('id', br.id, 'name_en', br.name_en, 'external_id', m.external_branch_id)
         ) order by cl.created_at), '[]'::jsonb)
    into v
    from claimed cl
    join public.integration_connections c on c.id = cl.connection_id
    join public.businesses b on b.id = cl.business_id
    left join public.integration_secrets s on s.connection_id = c.id
    left join public.branches br on br.id = cl.branch_id
    left join public.integration_branch_map m on m.connection_id = cl.connection_id and m.branch_id = cl.branch_id;
  return v;
end;
$$;

-- Record the result of one send. A negative p_retry_after_seconds means do not retry (the other
-- system refused the event for good); null uses the backoff schedule; 8 attempts end in 'failed'.
create or replace function public.complete_integration_event(
  p_id uuid, p_ok boolean, p_error text default null, p_retry_after_seconds int default null
) returns jsonb
language plpgsql volatile security definer set search_path = public
as $$
declare
  e record;
  c record;
  v_status text;
  v_wait int;
  v_failures int;
begin
  select * into e from public.integration_events where id = p_id and status = 'sending' for update;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'not_sending');
  end if;
  select * into c from public.integration_connections where id = e.connection_id for update;

  if coalesce(p_ok, false) then
    update public.integration_events
       set status = 'sent', sent_at = now(), last_error = null, locked_at = null
     where id = p_id;
    update public.integration_connections
       set last_success_at = now(), consecutive_failures = 0, last_error = null,
           status = case when status = 'error' then 'connected' else status end
     where id = e.connection_id;
    if c.status = 'error' then
      perform public._integration_log(e.business_id, e.connection_id, 'out', 'recovered', 'applied',
        jsonb_build_object('message', 'The connection is working again'));
    end if;
    return jsonb_build_object('ok', true, 'status', 'sent');
  end if;

  if p_retry_after_seconds is not null and p_retry_after_seconds < 0 then
    v_status := 'failed';
  elsif e.attempts >= 8 then
    v_status := 'failed';
  else
    v_status := 'pending';
  end if;
  v_wait := case when p_retry_after_seconds is not null and p_retry_after_seconds >= 0
                 then least(p_retry_after_seconds, 86400)
                 else public._integration_backoff(e.attempts) end;

  update public.integration_events
     set status = v_status, last_error = left(coalesce(nullif(btrim(p_error), ''), 'The send failed'), 300),
         locked_at = null,
         next_attempt_at = case when v_status = 'pending' then now() + make_interval(secs => v_wait) else next_attempt_at end
   where id = p_id;

  v_failures := c.consecutive_failures + 1;
  update public.integration_connections
     set consecutive_failures = v_failures,
         last_error = left(coalesce(nullif(btrim(p_error), ''), 'The send failed'), 300),
         status = case when status = 'connected' and v_failures >= 5 then 'error' else status end
   where id = e.connection_id;

  if v_status = 'failed' then
    perform public._integration_log(e.business_id, e.connection_id, 'out', e.kind, 'error',
      jsonb_build_object('event_id', e.id, 'attempts', e.attempts, 'error', left(coalesce(p_error, ''), 200)));
  end if;
  if c.status = 'connected' and v_failures >= 5 then
    perform public._integration_log(e.business_id, e.connection_id, 'out', 'connection_error', 'error',
      jsonb_build_object('message', 'Five sends in a row failed', 'error', left(coalesce(p_error, ''), 200)));
  end if;
  return jsonb_build_object('ok', true, 'status', v_status);
end;
$$;

-- Inbound stock. Only for connections that own stock, only for mapped branches and dishes.
create or replace function public.apply_inbound_stock(p_connection_id uuid, p_rows jsonb)
returns jsonb
language plpgsql volatile security definer set search_path = public
as $$
declare
  c record;
  r record;
  v_branch uuid;
  v_item uuid;
  v_qty numeric;
  v_ext_branch text;
  v_ext_product text;
  v_ext_sku text;
  v_action text;
  v_applied int := 0;
  v_closed int := 0;
  v_reopened int := 0;
  v_bad int := 0;
  v_problems jsonb := '[]'::jsonb;
  v_status text;
  v_seen int := 0;
begin
  select * into c from public.integration_connections where id = p_connection_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'not_found', 'reason', 'Connection not found');
  end if;
  if c.status not in ('connected', 'error') then
    return jsonb_build_object('ok', false, 'error', 'connection_not_active',
                              'reason', 'This connection is not switched on');
  end if;
  if p_rows is null or jsonb_typeof(p_rows) <> 'array' then
    return jsonb_build_object('ok', false, 'error', 'invalid_rows', 'reason', 'rows must be a list');
  end if;
  if jsonb_array_length(p_rows) > 5000 then
    return jsonb_build_object('ok', false, 'error', 'too_many_rows', 'reason', 'Send at most 5000 rows at a time');
  end if;
  if c.master_stock <> 'external' then
    perform public._integration_log(c.business_id, c.id, 'in', 'stock', 'rejected',
      jsonb_build_object('rows', jsonb_array_length(p_rows), 'reason', 'Stock is not owned by this connection'));
    return jsonb_build_object('ok', false, 'error', 'stock_not_external',
      'reason', 'Stock is counted in EZ Menu for this connection. Choose the other system as the owner of stock first',
      'applied', 0, 'rejected', jsonb_array_length(p_rows));
  end if;

  for r in select t.value as row, t.ord from jsonb_array_elements(p_rows) with ordinality as t(value, ord) loop
    v_seen := v_seen + 1;
    v_branch := null; v_item := null; v_qty := null;
    if jsonb_typeof(r.row) <> 'object' then
      v_bad := v_bad + 1;
      v_problems := v_problems || jsonb_build_array(jsonb_build_object('row', r.ord, 'status', 'invalid', 'reason', 'The row must be an object'));
      continue;
    end if;
    v_ext_branch := nullif(btrim(coalesce(r.row ->> 'external_branch_id', '')), '');
    v_ext_product := nullif(btrim(coalesce(r.row ->> 'external_product_id', '')), '');
    v_ext_sku := nullif(btrim(coalesce(r.row ->> 'sku', '')), '');
    if v_ext_branch is null or (v_ext_product is null and v_ext_sku is null) or not (r.row ? 'quantity') then
      v_bad := v_bad + 1;
      v_problems := v_problems || jsonb_build_array(jsonb_build_object('row', r.ord, 'status', 'invalid',
        'reason', 'Each row needs external_branch_id, external_product_id (or sku) and quantity'));
      continue;
    end if;
    if jsonb_typeof(r.row -> 'quantity') = 'number' then
      v_qty := (r.row ->> 'quantity')::numeric;
      if v_qty < -999999 or v_qty > 99999999 then
        v_bad := v_bad + 1;
        v_problems := v_problems || jsonb_build_array(jsonb_build_object('row', r.ord, 'status', 'invalid', 'reason', 'The quantity is out of range'));
        continue;
      end if;
    elsif jsonb_typeof(r.row -> 'quantity') = 'null' then
      v_qty := null;
    else
      v_bad := v_bad + 1;
      v_problems := v_problems || jsonb_build_array(jsonb_build_object('row', r.ord, 'status', 'invalid', 'reason', 'The quantity must be a number or null'));
      continue;
    end if;

    select m.branch_id into v_branch from public.integration_branch_map m
     where m.connection_id = c.id and m.external_branch_id = v_ext_branch;
    if v_branch is null then
      v_bad := v_bad + 1;
      v_problems := v_problems || jsonb_build_array(jsonb_build_object('row', r.ord, 'status', 'unmapped_branch',
        'reason', 'Branch ' || v_ext_branch || ' is not mapped'));
      continue;
    end if;
    if v_ext_product is not null then
      select m.item_id into v_item from public.integration_item_map m
       where m.connection_id = c.id and m.external_product_id = v_ext_product;
    else
      select m.item_id into v_item from public.integration_item_map m
       where m.connection_id = c.id and m.external_sku = v_ext_sku limit 1;
    end if;
    if v_item is null then
      v_bad := v_bad + 1;
      v_problems := v_problems || jsonb_build_array(jsonb_build_object('row', r.ord, 'status', 'unmapped_item',
        'reason', 'Product ' || coalesce(v_ext_product, v_ext_sku) || ' is not mapped'));
      continue;
    end if;

    v_action := public._stock_apply(c.business_id, v_branch, v_item, v_qty, 'integration', c.id,
                                    c.stock_auto_sold_out, c.stock_auto_restock);
    v_applied := v_applied + 1;
    if v_action = 'closed' then v_closed := v_closed + 1; end if;
    if v_action = 'reopened' then v_reopened := v_reopened + 1; end if;
    update public.integration_item_map set last_synced_at = now()
     where connection_id = c.id and item_id = v_item;
  end loop;

  v_status := case when v_bad = 0 then 'applied' when v_applied = 0 then 'rejected' else 'partial' end;
  perform public._integration_log(c.business_id, c.id, 'in', 'stock', v_status,
    jsonb_build_object('rows', v_seen, 'applied', v_applied, 'closed', v_closed, 'reopened', v_reopened,
                       'problems', v_bad, 'problem_rows', (select coalesce(jsonb_agg(x), '[]'::jsonb) from (select x from jsonb_array_elements(v_problems) x limit 20) q)));
  if v_applied > 0 then
    update public.integration_connections set last_success_at = now() where id = c.id;
  end if;
  return jsonb_build_object('ok', true, 'status', v_status, 'rows', v_seen, 'applied', v_applied,
                            'closed', v_closed, 'reopened', v_reopened, 'rejected', v_bad,
                            'problems', (select coalesce(jsonb_agg(x), '[]'::jsonb) from (select x from jsonb_array_elements(v_problems) x limit 200) q));
end;
$$;

-- Inbound prices. Applied only when the other system owns dish prices, only for mapped dishes, and every
-- change is written to the sync log with the old and the new price.
create or replace function public.apply_inbound_prices(p_connection_id uuid, p_rows jsonb)
returns jsonb
language plpgsql volatile security definer set search_path = public
as $$
declare
  c record;
  r record;
  v_item uuid;
  v_branch uuid;
  v_ext_branch text;
  v_ext_product text;
  v_price numeric;
  v_disc numeric;
  v_has_disc boolean;
  v_old_price numeric;
  v_old_disc numeric;
  v_name text;
  v_applied int := 0;
  v_unchanged int := 0;
  v_bad int := 0;
  v_seen int := 0;
  v_changes jsonb := '[]'::jsonb;
  v_problems jsonb := '[]'::jsonb;
  v_status text;
  v_cleared boolean;
begin
  select * into c from public.integration_connections where id = p_connection_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'not_found', 'reason', 'Connection not found');
  end if;
  if c.status not in ('connected', 'error') then
    return jsonb_build_object('ok', false, 'error', 'connection_not_active',
                              'reason', 'This connection is not switched on');
  end if;
  if p_rows is null or jsonb_typeof(p_rows) <> 'array' then
    return jsonb_build_object('ok', false, 'error', 'invalid_rows', 'reason', 'rows must be a list');
  end if;
  if jsonb_array_length(p_rows) > 5000 then
    return jsonb_build_object('ok', false, 'error', 'too_many_rows', 'reason', 'Send at most 5000 rows at a time');
  end if;
  if c.master_menu_price <> 'external' then
    perform public._integration_log(c.business_id, c.id, 'in', 'prices', 'rejected',
      jsonb_build_object('rows', jsonb_array_length(p_rows), 'reason', 'Dish prices are owned by EZ Menu'));
    return jsonb_build_object('ok', false, 'error', 'price_master_is_ez_menu',
      'reason', 'Dish prices are owned by EZ Menu for this connection, so incoming prices were not applied',
      'applied', 0, 'rejected', jsonb_array_length(p_rows));
  end if;

  for r in select t.value as row, t.ord from jsonb_array_elements(p_rows) with ordinality as t(value, ord) loop
    v_seen := v_seen + 1;
    v_item := null; v_branch := null; v_price := null; v_disc := null; v_cleared := false;
    if jsonb_typeof(r.row) <> 'object' then
      v_bad := v_bad + 1;
      v_problems := v_problems || jsonb_build_array(jsonb_build_object('row', r.ord, 'status', 'invalid', 'reason', 'The row must be an object'));
      continue;
    end if;
    v_ext_product := nullif(btrim(coalesce(r.row ->> 'external_product_id', '')), '');
    v_ext_branch := nullif(btrim(coalesce(r.row ->> 'external_branch_id', '')), '');
    if v_ext_product is null or jsonb_typeof(r.row -> 'price') is distinct from 'number' then
      v_bad := v_bad + 1;
      v_problems := v_problems || jsonb_build_array(jsonb_build_object('row', r.ord, 'status', 'invalid',
        'reason', 'Each row needs external_product_id and a numeric price'));
      continue;
    end if;
    v_price := (r.row ->> 'price')::numeric;
    if v_price < 0 or v_price > 9999999.99 then
      v_bad := v_bad + 1;
      v_problems := v_problems || jsonb_build_array(jsonb_build_object('row', r.ord, 'status', 'invalid', 'reason', 'The price is out of range'));
      continue;
    end if;
    v_has_disc := r.row ? 'discount_price';
    if v_has_disc then
      if jsonb_typeof(r.row -> 'discount_price') = 'number' then
        v_disc := (r.row ->> 'discount_price')::numeric;
        if v_disc < 0 or v_disc > v_price then
          v_bad := v_bad + 1;
          v_problems := v_problems || jsonb_build_array(jsonb_build_object('row', r.ord, 'status', 'invalid',
            'reason', 'The discount price must be between 0 and the price'));
          continue;
        end if;
      elsif jsonb_typeof(r.row -> 'discount_price') = 'null' then
        v_disc := null;
      else
        v_bad := v_bad + 1;
        v_problems := v_problems || jsonb_build_array(jsonb_build_object('row', r.ord, 'status', 'invalid', 'reason', 'The discount price must be a number or null'));
        continue;
      end if;
    end if;

    select m.item_id into v_item from public.integration_item_map m
     where m.connection_id = c.id and m.external_product_id = v_ext_product;
    if v_item is null then
      v_bad := v_bad + 1;
      v_problems := v_problems || jsonb_build_array(jsonb_build_object('row', r.ord, 'status', 'unmapped_item',
        'reason', 'Product ' || v_ext_product || ' is not mapped'));
      continue;
    end if;
    if v_ext_branch is not null then
      select m.branch_id into v_branch from public.integration_branch_map m
       where m.connection_id = c.id and m.external_branch_id = v_ext_branch;
      if v_branch is null then
        v_bad := v_bad + 1;
        v_problems := v_problems || jsonb_build_array(jsonb_build_object('row', r.ord, 'status', 'unmapped_branch',
          'reason', 'Branch ' || v_ext_branch || ' is not mapped'));
        continue;
      end if;
    end if;

    select coalesce(i.name_en, i.name_bn) into v_name from public.menu_items i where i.id = v_item;
    if v_branch is null then
      select i.price, i.discount_price into v_old_price, v_old_disc from public.menu_items i where i.id = v_item;
      if not v_has_disc then
        v_disc := case when v_old_disc is not null and v_old_disc <= v_price then v_old_disc else null end;
        v_cleared := v_old_disc is not null and v_disc is null;
      end if;
      if v_old_price = v_price and v_old_disc is not distinct from v_disc then
        v_unchanged := v_unchanged + 1;
      else
        update public.menu_items set price = v_price, discount_price = v_disc where id = v_item;
        v_applied := v_applied + 1;
        v_changes := v_changes || jsonb_build_array(jsonb_build_object(
          'item_id', v_item, 'name', v_name, 'branch_id', null,
          'old_price', v_old_price, 'new_price', v_price, 'old_discount_price', v_old_disc, 'new_discount_price', v_disc,
          'discount_cleared', v_cleared));
      end if;
    else
      select s.price, s.discount_price into v_old_price, v_old_disc
        from public.branch_item_settings s where s.branch_id = v_branch and s.item_id = v_item;
      if not v_has_disc then
        v_disc := case when v_old_disc is not null and v_old_disc <= v_price then v_old_disc else null end;
        v_cleared := v_old_disc is not null and v_disc is null;
      end if;
      if v_old_price is not distinct from v_price and v_old_disc is not distinct from v_disc then
        v_unchanged := v_unchanged + 1;
      else
        insert into public.branch_item_settings (branch_id, item_id, price, discount_price)
        values (v_branch, v_item, v_price, v_disc)
        on conflict (branch_id, item_id) do update set price = excluded.price, discount_price = excluded.discount_price;
        v_applied := v_applied + 1;
        v_changes := v_changes || jsonb_build_array(jsonb_build_object(
          'item_id', v_item, 'name', v_name, 'branch_id', v_branch,
          'old_price', v_old_price, 'new_price', v_price, 'old_discount_price', v_old_disc, 'new_discount_price', v_disc,
          'discount_cleared', v_cleared));
      end if;
    end if;
    update public.integration_item_map set last_synced_at = now()
     where connection_id = c.id and item_id = v_item;
  end loop;

  v_status := case when v_bad = 0 then 'applied' when v_applied + v_unchanged = 0 then 'rejected' else 'partial' end;
  perform public._integration_log(c.business_id, c.id, 'in', 'prices', v_status,
    jsonb_build_object('rows', v_seen, 'applied', v_applied, 'unchanged', v_unchanged, 'problems', v_bad,
                       'changes', (select coalesce(jsonb_agg(x), '[]'::jsonb) from (select x from jsonb_array_elements(v_changes) x limit 200) q),
                       'problem_rows', (select coalesce(jsonb_agg(x), '[]'::jsonb) from (select x from jsonb_array_elements(v_problems) x limit 20) q)));
  if v_applied > 0 then
    update public.integration_connections set last_success_at = now() where id = c.id;
  end if;
  return jsonb_build_object('ok', true, 'status', v_status, 'rows', v_seen, 'applied', v_applied,
                            'unchanged', v_unchanged, 'rejected', v_bad, 'changes', v_changes,
                            'problems', (select coalesce(jsonb_agg(x), '[]'::jsonb) from (select x from jsonb_array_elements(v_problems) x limit 200) q));
end;
$$;

-- The menu as the other system should see it: ids, SKUs, prices, and per mapped branch the price and availability.
create or replace function public.get_integration_menu(p_connection_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = public
as $$
declare
  c record;
begin
  select * into c from public.integration_connections where id = p_connection_id;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  if c.status not in ('connected', 'error') then
    return jsonb_build_object('ok', false, 'error', 'connection_not_active');
  end if;
  return jsonb_build_object(
    'ok', true,
    'currency', 'BDT',
    'master_menu_price', c.master_menu_price,
    'branches', coalesce((
      select jsonb_agg(jsonb_build_object('branch_id', b.id, 'external_branch_id', m.external_branch_id,
                                           'name_en', b.name_en, 'name_bn', b.name_bn) order by b.sort_order, b.name_en)
        from public.integration_branch_map m join public.branches b on b.id = m.branch_id
       where m.connection_id = c.id), '[]'::jsonb),
    'items', coalesce((
      select jsonb_agg(jsonb_build_object(
               'item_id', i.id, 'external_product_id', im.external_product_id, 'external_sku', im.external_sku,
               'sku', i.sku, 'name_en', i.name_en, 'name_bn', i.name_bn,
               'category_en', cat.name_en, 'category_bn', cat.name_bn,
               'price', i.price, 'discount_price', i.discount_price,
               'sold_out', (i.is_sold_out and (i.sold_out_until is null or i.sold_out_until > now())),
               'branches', coalesce((
                  select jsonb_agg(jsonb_build_object(
                           'branch_id', bm.branch_id, 'external_branch_id', bm.external_branch_id,
                           'offered', coalesce(s.is_offered, true),
                           'price', coalesce(s.price, i.price),
                           'discount_price', case when s.price is not null then s.discount_price else i.discount_price end,
                           'sold_out', (i.is_sold_out and (i.sold_out_until is null or i.sold_out_until > now()))
                                       or (coalesce(s.is_sold_out, false) and (s.sold_out_until is null or s.sold_out_until > now()))))
                    from public.integration_branch_map bm
                    left join public.branch_item_settings s on s.branch_id = bm.branch_id and s.item_id = i.id
                   where bm.connection_id = c.id), '[]'::jsonb)
             ) order by cat.sort_order, i.sort_order, i.name_en)
        from public.menu_items i
        join public.menu_categories cat on cat.id = i.category_id
        left join public.integration_item_map im on im.connection_id = c.id and im.item_id = i.id
       where i.business_id = c.business_id and i.deleted_at is null and i.is_active and cat.deleted_at is null), '[]'::jsonb));
end;
$$;

-- ============================================================================
-- Staff functions: connections, secrets, maps, events
-- ============================================================================
create or replace function public._integration_counts(p_connection_id uuid)
returns jsonb
language sql stable security definer set search_path = public
as $$
  select jsonb_build_object(
    'pending',  count(*) filter (where e.status in ('pending', 'sending')),
    'failed',   count(*) filter (where e.status = 'failed'),
    'skipped',  count(*) filter (where e.status = 'skipped'),
    'sent_24h', count(*) filter (where e.status = 'sent' and e.sent_at > now() - interval '24 hours'),
    'sent',     count(*) filter (where e.status = 'sent'))
    from public.integration_events e where e.connection_id = p_connection_id;
$$;

create or replace function public._integration_json(c public.integration_connections)
returns jsonb
language sql stable security definer set search_path = public
as $$
  select jsonb_build_object(
    'id', c.id, 'business_id', c.business_id, 'provider', c.provider, 'name', c.name, 'base_url', c.base_url,
    'status', c.status,
    'master_menu_price', c.master_menu_price, 'master_stock', c.master_stock,
    'push_orders', c.push_orders, 'push_payments', c.push_payments, 'push_invoices', c.push_invoices,
    'push_cancellations', c.push_cancellations,
    'stock_auto_sold_out', c.stock_auto_sold_out, 'stock_auto_restock', c.stock_auto_restock,
    'last_success_at', c.last_success_at, 'last_error', c.last_error,
    'consecutive_failures', c.consecutive_failures,
    'inbound_key_hint', c.inbound_key_hint, 'has_inbound_key', c.inbound_key_hash is not null,
    'created_at', c.created_at, 'updated_at', c.updated_at);
$$;

create or replace function public.list_integrations(p_business_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = public
as $$
begin
  if auth.uid() is null or not public.can_manage_business(p_business_id) then
    return jsonb_build_object('error', 'not_allowed');
  end if;
  return jsonb_build_object('connections', coalesce((
    select jsonb_agg(public._integration_json(c)
             || jsonb_build_object(
                  'counts', public._integration_counts(c.id),
                  'health', public._integration_health(c.status,
                              (public._integration_counts(c.id) ->> 'pending')::int,
                              (public._integration_counts(c.id) ->> 'failed')::int,
                              (public._integration_counts(c.id) ->> 'skipped')::int,
                              c.consecutive_failures),
                  'branches_mapped', (select count(*) from public.integration_branch_map m where m.connection_id = c.id),
                  'items_mapped', (select count(*) from public.integration_item_map m where m.connection_id = c.id),
                  'has_credentials', exists (select 1 from public.integration_secrets s
                                              where s.connection_id = c.id and (s.api_key is not null or s.signing_secret is not null)))
             order by c.created_at)
      from public.integration_connections c
     where c.business_id = p_business_id), '[]'::jsonb));
end;
$$;

create or replace function public.get_integration(p_connection_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = public
as $$
declare
  c public.integration_connections;
  v_counts jsonb;
begin
  select * into c from public.integration_connections where id = p_connection_id;
  if not found or auth.uid() is null or not public.can_manage_business(c.business_id) then
    return jsonb_build_object('error', 'not_allowed');
  end if;
  v_counts := public._integration_counts(c.id);
  return jsonb_build_object(
    'connection', public._integration_json(c),
    'counts', v_counts,
    'health', public._integration_health(c.status, (v_counts ->> 'pending')::int, (v_counts ->> 'failed')::int,
                                         (v_counts ->> 'skipped')::int, c.consecutive_failures),
    'has_api_key', coalesce((select s.api_key is not null from public.integration_secrets s where s.connection_id = c.id), false),
    'has_signing_secret', coalesce((select s.signing_secret is not null from public.integration_secrets s where s.connection_id = c.id), false),
    'branches', coalesce((
      select jsonb_agg(jsonb_build_object('branch_id', b.id, 'name_en', b.name_en, 'name_bn', b.name_bn,
                                           'is_active', b.is_active, 'external_branch_id', m.external_branch_id)
                       order by b.sort_order, b.name_en)
        from public.branches b
        left join public.integration_branch_map m on m.branch_id = b.id and m.connection_id = c.id
       where b.business_id = c.business_id), '[]'::jsonb),
    'items_total', (select count(*) from public.menu_items i where i.business_id = c.business_id and i.deleted_at is null),
    'items_mapped', (select count(*) from public.integration_item_map m where m.connection_id = c.id),
    'last_sync', (select jsonb_build_object('direction', l.direction, 'kind', l.kind, 'status', l.status, 'at', l.created_at)
                    from public.integration_sync_log l where l.connection_id = c.id order by l.created_at desc limit 1));
end;
$$;

create or replace function public.save_integration(
  p_business_id uuid,
  p_connection_id uuid,
  p_provider text,
  p_name text,
  p_base_url text default null,
  p_master_menu_price text default 'ez_menu',
  p_master_stock text default 'none',
  p_push_orders boolean default true,
  p_push_payments boolean default true,
  p_push_invoices boolean default false,
  p_push_cancellations boolean default true,
  p_stock_auto_sold_out boolean default true,
  p_stock_auto_restock boolean default true
) returns jsonb
language plpgsql volatile security definer set search_path = public
as $$
declare
  v_name text := nullif(btrim(coalesce(p_name, '')), '');
  v_url text := nullif(btrim(coalesce(p_base_url, '')), '');
  v_id uuid;
  old public.integration_connections;
begin
  if auth.uid() is null or not public.can_manage_business(p_business_id) then
    raise exception 'You do not have permission to manage integrations';
  end if;
  if v_name is null or char_length(v_name) > 80 then
    raise exception 'Enter a name of up to 80 characters';
  end if;
  if p_provider is null or p_provider not in ('ez_pos', 'ez_erp', 'webhook') then
    raise exception 'Choose EZ POS, EZ ERP or a webhook';
  end if;
  if coalesce(p_master_menu_price, 'ez_menu') not in ('ez_menu', 'external') then
    raise exception 'Choose who owns dish prices';
  end if;
  if coalesce(p_master_stock, 'none') not in ('none', 'external') then
    raise exception 'Choose who owns stock';
  end if;
  perform public._integration_url_check(v_url);

  if p_connection_id is null then
    if (select count(*) from public.integration_connections where business_id = p_business_id) >= 10 then
      raise exception 'A business can have at most 10 connections';
    end if;
    begin
      insert into public.integration_connections
        (business_id, provider, name, base_url, master_menu_price, master_stock,
         push_orders, push_payments, push_invoices, push_cancellations,
         stock_auto_sold_out, stock_auto_restock, created_by)
      values
        (p_business_id, p_provider, v_name, v_url, coalesce(p_master_menu_price, 'ez_menu'), coalesce(p_master_stock, 'none'),
         coalesce(p_push_orders, true), coalesce(p_push_payments, true), coalesce(p_push_invoices, false),
         coalesce(p_push_cancellations, true), coalesce(p_stock_auto_sold_out, true), coalesce(p_stock_auto_restock, true),
         auth.uid())
      returning id into v_id;
    exception when unique_violation then
      raise exception 'A connection with this name already exists for this system';
    end;
    perform public._log_activity(p_business_id, null, 'integration.create', 'integration', v_id,
      'Added the connection ' || v_name, jsonb_build_object('provider', p_provider));
    return jsonb_build_object('ok', true, 'id', v_id);
  end if;

  select * into old from public.integration_connections where id = p_connection_id and business_id = p_business_id;
  if not found then
    raise exception 'You do not have permission to manage integrations';
  end if;
  if old.provider <> p_provider then
    raise exception 'The system type cannot be changed. Add a new connection instead';
  end if;
  if old.status in ('connected', 'error') and v_url is null
     and (coalesce(p_push_orders, true) or coalesce(p_push_payments, true)
          or coalesce(p_push_invoices, false) or coalesce(p_push_cancellations, true)) then
    raise exception 'Set a web address or switch off sending before saving a connected connection';
  end if;
  begin
    update public.integration_connections
       set name = v_name, base_url = v_url,
           master_menu_price = coalesce(p_master_menu_price, 'ez_menu'),
           master_stock = coalesce(p_master_stock, 'none'),
           push_orders = coalesce(p_push_orders, true), push_payments = coalesce(p_push_payments, true),
           push_invoices = coalesce(p_push_invoices, false), push_cancellations = coalesce(p_push_cancellations, true),
           stock_auto_sold_out = coalesce(p_stock_auto_sold_out, true),
           stock_auto_restock = coalesce(p_stock_auto_restock, true)
     where id = p_connection_id;
  exception when unique_violation then
    raise exception 'A connection with this name already exists for this system';
  end;
  perform public._log_activity(p_business_id, null, 'integration.update', 'integration', p_connection_id,
    'Changed the settings of the connection ' || v_name,
    jsonb_build_object('master_menu_price', coalesce(p_master_menu_price, 'ez_menu'), 'master_stock', coalesce(p_master_stock, 'none')));
  return jsonb_build_object('ok', true, 'id', p_connection_id);
end;
$$;

-- Write only. A blank value keeps what is stored; nothing here ever returns a secret.
create or replace function public.save_integration_credentials(
  p_connection_id uuid, p_api_key text default null, p_signing_secret text default null
) returns jsonb
language plpgsql volatile security definer set search_path = public
as $$
declare
  v_business uuid := public._integration_biz(p_connection_id);
  v_key text := nullif(btrim(coalesce(p_api_key, '')), '');
  v_secret text := nullif(btrim(coalesce(p_signing_secret, '')), '');
begin
  if auth.uid() is null or v_business is null or not public.can_manage_business(v_business) then
    raise exception 'You do not have permission to manage integrations';
  end if;
  if v_key is null and v_secret is null then
    raise exception 'Enter an API key or a signing secret';
  end if;
  if (v_key is not null and (char_length(v_key) < 8 or char_length(v_key) > 300 or v_key ~ '\s'))
     or (v_secret is not null and (char_length(v_secret) < 8 or char_length(v_secret) > 300 or v_secret ~ '\s')) then
    raise exception 'Keys must be 8 to 300 characters with no spaces';
  end if;
  insert into public.integration_secrets (connection_id, api_key, signing_secret)
  values (p_connection_id, v_key, v_secret)
  on conflict (connection_id) do update
    set api_key = coalesce(v_key, public.integration_secrets.api_key),
        signing_secret = coalesce(v_secret, public.integration_secrets.signing_secret),
        updated_at = now();
  perform public._log_activity(v_business, null, 'integration.credentials', 'integration', p_connection_id,
    'Saved credentials for an integration', '{}'::jsonb);
  return jsonb_build_object('ok', true,
    'has_api_key', (select s.api_key is not null from public.integration_secrets s where s.connection_id = p_connection_id),
    'has_signing_secret', (select s.signing_secret is not null from public.integration_secrets s where s.connection_id = p_connection_id));
end;
$$;

-- The key the other system uses to call us. Shown once; only its hash is stored.
create or replace function public.rotate_inbound_key(p_connection_id uuid)
returns jsonb
language plpgsql volatile security definer set search_path = public
as $$
declare
  v_business uuid := public._integration_biz(p_connection_id);
  v_key text;
begin
  if auth.uid() is null or v_business is null or not public.can_manage_business(v_business) then
    raise exception 'You do not have permission to manage integrations';
  end if;
  v_key := 'ezk_' || replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');
  update public.integration_connections
     set inbound_key_hash = encode(sha256(convert_to(v_key, 'utf8')), 'hex'),
         inbound_key_hint = right(v_key, 4)
   where id = p_connection_id;
  perform public._log_activity(v_business, null, 'integration.inbound_key', 'integration', p_connection_id,
    'Created a new inbound key for an integration', '{}'::jsonb);
  return jsonb_build_object('ok', true, 'key', v_key, 'hint', right(v_key, 4));
end;
$$;

create or replace function public.set_integration_status(p_connection_id uuid, p_status text)
returns jsonb
language plpgsql volatile security definer set search_path = public
as $$
declare
  v_business uuid := public._integration_biz(p_connection_id);
  c public.integration_connections;
  v_creds boolean;
begin
  if auth.uid() is null or v_business is null or not public.can_manage_business(v_business) then
    raise exception 'You do not have permission to manage integrations';
  end if;
  if p_status not in ('connected', 'paused') then
    raise exception 'Choose connected or paused';
  end if;
  select * into c from public.integration_connections where id = p_connection_id;
  if p_status = 'connected' then
    v_creds := exists (select 1 from public.integration_secrets s
                        where s.connection_id = c.id and (s.api_key is not null or s.signing_secret is not null));
    if c.base_url is null and (c.push_orders or c.push_payments or c.push_invoices or c.push_cancellations) then
      raise exception 'Add the web address of the other system before connecting';
    end if;
    if c.base_url is not null and not v_creds then
      raise exception 'Save an API key or a signing secret before connecting';
    end if;
    if c.master_menu_price = 'external' or c.master_stock = 'external' then
      if c.inbound_key_hash is null then
        raise exception 'Create an inbound key first, because the other system sends prices or stock';
      end if;
    end if;
    update public.integration_connections
       set status = 'connected', consecutive_failures = 0, last_error = null
     where id = c.id;
  else
    if c.status = 'draft' then
      raise exception 'Connect it first, then it can be paused';
    end if;
    update public.integration_connections set status = 'paused' where id = c.id;
  end if;
  perform public._log_activity(v_business, null, 'integration.status', 'integration', c.id,
    (case when p_status = 'connected' then 'Switched on the connection ' else 'Paused the connection ' end) || c.name,
    jsonb_build_object('status', p_status));
  perform public._integration_log(v_business, c.id, 'out', 'status', 'applied',
    jsonb_build_object('status', p_status));
  return jsonb_build_object('ok', true, 'status', p_status);
end;
$$;

create or replace function public.delete_integration(p_connection_id uuid)
returns jsonb
language plpgsql volatile security definer set search_path = public
as $$
declare
  v_business uuid := public._integration_biz(p_connection_id);
  v_name text;
begin
  if auth.uid() is null or v_business is null or not public.can_manage_business(v_business) then
    raise exception 'You do not have permission to manage integrations';
  end if;
  select name into v_name from public.integration_connections where id = p_connection_id;
  update public.stock_levels set source = 'manual', connection_id = null where connection_id = p_connection_id;
  delete from public.integration_connections where id = p_connection_id;
  perform public._log_activity(v_business, null, 'integration.delete', 'integration', p_connection_id,
    'Removed the connection ' || coalesce(v_name, ''), '{}'::jsonb);
  return jsonb_build_object('ok', true);
end;
$$;

-- ----------------------------------------------------------------------------
-- Maps
-- ----------------------------------------------------------------------------
create or replace function public.save_branch_map(p_connection_id uuid, p_branch_id uuid, p_external_branch_id text)
returns jsonb
language plpgsql volatile security definer set search_path = public
as $$
declare
  v_business uuid := public._integration_biz(p_connection_id);
  v_ext text := nullif(btrim(coalesce(p_external_branch_id, '')), '');
  v_retryable int := 0;
begin
  if auth.uid() is null or v_business is null or not public.can_manage_business(v_business) then
    raise exception 'You do not have permission to manage integrations';
  end if;
  if public.business_of_branch(p_branch_id) is distinct from v_business then
    raise exception 'Branch not found';
  end if;
  if v_ext is null then
    delete from public.integration_branch_map where connection_id = p_connection_id and branch_id = p_branch_id;
    return jsonb_build_object('ok', true, 'mapped', false);
  end if;
  if char_length(v_ext) > 120 then
    raise exception 'The branch id of the other system is too long';
  end if;
  begin
    insert into public.integration_branch_map (connection_id, branch_id, external_branch_id)
    values (p_connection_id, p_branch_id, v_ext)
    on conflict (connection_id, branch_id) do update set external_branch_id = excluded.external_branch_id;
  exception when unique_violation then
    raise exception 'That branch id of the other system is already used by another branch';
  end;
  select count(*) into v_retryable from public.integration_events e
   where e.connection_id = p_connection_id and e.branch_id = p_branch_id
     and e.status = 'skipped' and e.last_error = 'Branch not mapped';
  perform public._log_activity(v_business, p_branch_id, 'integration.branch_map', 'integration', p_connection_id,
    'Mapped a branch to ' || v_ext, '{}'::jsonb);
  return jsonb_build_object('ok', true, 'mapped', true, 'retryable_events', v_retryable);
end;
$$;

create or replace function public.list_item_map(
  p_connection_id uuid, p_search text default null, p_limit int default 50, p_offset int default 0,
  p_filter text default 'all'
) returns jsonb
language plpgsql stable security definer set search_path = public
as $$
declare
  v_business uuid := public._integration_biz(p_connection_id);
  v_search text := nullif(btrim(coalesce(p_search, '')), '');
  v_filter text := coalesce(p_filter, 'all');
begin
  if auth.uid() is null or v_business is null or not public.can_manage_business(v_business) then
    return jsonb_build_object('error', 'not_allowed');
  end if;
  if v_filter not in ('all', 'mapped', 'unmapped') then
    v_filter := 'all';
  end if;
  return (
    with base as (
      select i.id, i.name_en, i.name_bn, i.sku, i.price, c.name_en as category_en, c.name_bn as category_bn,
             c.sort_order as c_sort, i.sort_order as i_sort,
             m.external_product_id, m.external_sku, m.last_synced_at
        from public.menu_items i
        join public.menu_categories c on c.id = i.category_id
        left join public.integration_item_map m on m.connection_id = p_connection_id and m.item_id = i.id
       where i.business_id = v_business and i.deleted_at is null
    ), filtered as (
      select * from base b
       where (v_filter = 'all' or (v_filter = 'mapped' and b.external_product_id is not null)
              or (v_filter = 'unmapped' and b.external_product_id is null))
         and (v_search is null
              or b.name_en ilike '%' || v_search || '%' or b.name_bn ilike '%' || v_search || '%'
              or b.sku ilike '%' || v_search || '%' or b.external_product_id ilike '%' || v_search || '%'
              or b.external_sku ilike '%' || v_search || '%')
    )
    select jsonb_build_object(
      'total', (select count(*) from filtered),
      'mapped', (select count(*) from base where external_product_id is not null),
      'unmapped', (select count(*) from base where external_product_id is null),
      'items', coalesce((
        select jsonb_agg(jsonb_build_object(
                 'item_id', f.id, 'name_en', f.name_en, 'name_bn', f.name_bn, 'sku', f.sku, 'price', f.price,
                 'category_en', f.category_en, 'category_bn', f.category_bn,
                 'external_product_id', f.external_product_id, 'external_sku', f.external_sku,
                 'last_synced_at', f.last_synced_at) order by f.c_sort, f.i_sort, f.name_en)
          from (select * from filtered order by c_sort, i_sort, name_en
                 limit greatest(1, least(coalesce(p_limit, 50), 200)) offset greatest(coalesce(p_offset, 0), 0)) f), '[]'::jsonb)));
end;
$$;

create or replace function public.save_item_map(
  p_connection_id uuid, p_item_id uuid, p_external_product_id text, p_external_sku text default null
) returns jsonb
language plpgsql volatile security definer set search_path = public
as $$
declare
  v_business uuid := public._integration_biz(p_connection_id);
  v_ext text := nullif(btrim(coalesce(p_external_product_id, '')), '');
  v_sku text := nullif(btrim(coalesce(p_external_sku, '')), '');
  v_other text;
begin
  if auth.uid() is null or v_business is null or not public.can_manage_business(v_business) then
    raise exception 'You do not have permission to manage integrations';
  end if;
  if not exists (select 1 from public.menu_items i where i.id = p_item_id and i.business_id = v_business and i.deleted_at is null) then
    raise exception 'Dish not found';
  end if;
  if v_ext is null or char_length(v_ext) > 120 then
    raise exception 'Enter the product id of the other system';
  end if;
  if v_sku is not null and char_length(v_sku) > 120 then
    raise exception 'The SKU of the other system is too long';
  end if;
  select coalesce(i.name_en, i.name_bn) into v_other
    from public.integration_item_map m join public.menu_items i on i.id = m.item_id
   where m.connection_id = p_connection_id and m.external_product_id = v_ext and m.item_id <> p_item_id;
  if v_other is not null then
    raise exception 'That product is already linked to %', v_other;
  end if;
  insert into public.integration_item_map (connection_id, item_id, external_product_id, external_sku)
  values (p_connection_id, p_item_id, v_ext, v_sku)
  on conflict (connection_id, item_id) do update
    set external_product_id = excluded.external_product_id, external_sku = excluded.external_sku;
  return jsonb_build_object('ok', true);
end;
$$;

create or replace function public.delete_item_map(p_connection_id uuid, p_item_id uuid)
returns jsonb
language plpgsql volatile security definer set search_path = public
as $$
declare
  v_business uuid := public._integration_biz(p_connection_id);
begin
  if auth.uid() is null or v_business is null or not public.can_manage_business(v_business) then
    raise exception 'You do not have permission to manage integrations';
  end if;
  delete from public.integration_item_map where connection_id = p_connection_id and item_id = p_item_id;
  return jsonb_build_object('ok', true);
end;
$$;

-- Bulk mapping. Rows: {item_id or sku, external_product_id, external_sku}. A row that would link a dish
-- twice, or one external product to two dishes, is reported as a conflict and not applied.
create or replace function public.import_item_map(p_connection_id uuid, p_rows jsonb, p_overwrite boolean default false)
returns jsonb
language plpgsql volatile security definer set search_path = public
as $$
declare
  v_business uuid := public._integration_biz(p_connection_id);
  r record;
  v_item uuid;
  v_item_text text;
  v_sku text;
  v_ext text;
  v_esku text;
  v_n int;
  v_cur text;
  v_owner uuid;
  v_created int := 0;
  v_updated int := 0;
  v_unchanged int := 0;
  v_unmatched jsonb := '[]'::jsonb;
  v_conflicts jsonb := '[]'::jsonb;
  v_unmatched_n int := 0;
  v_conflict_n int := 0;
  v_total int := 0;
begin
  if auth.uid() is null or v_business is null or not public.can_manage_business(v_business) then
    raise exception 'You do not have permission to manage integrations';
  end if;
  if p_rows is null or jsonb_typeof(p_rows) <> 'array' then
    raise exception 'Send the rows as a list';
  end if;
  if jsonb_array_length(p_rows) > 2000 then
    raise exception 'Import at most 2000 rows at a time';
  end if;
  for r in select t.value as row, t.ord from jsonb_array_elements(p_rows) with ordinality as t(value, ord) loop
    v_total := v_total + 1;
    v_item := null;
    if jsonb_typeof(r.row) <> 'object' then
      v_unmatched_n := v_unmatched_n + 1;
      v_unmatched := v_unmatched || jsonb_build_array(jsonb_build_object('row', r.ord, 'reason', 'The row must be an object'));
      continue;
    end if;
    v_item_text := nullif(btrim(coalesce(r.row ->> 'item_id', '')), '');
    v_sku := nullif(btrim(coalesce(r.row ->> 'sku', '')), '');
    v_ext := nullif(btrim(coalesce(r.row ->> 'external_product_id', '')), '');
    v_esku := nullif(btrim(coalesce(r.row ->> 'external_sku', '')), '');
    if v_ext is null or char_length(v_ext) > 120 or (v_esku is not null and char_length(v_esku) > 120) then
      v_unmatched_n := v_unmatched_n + 1;
      v_unmatched := v_unmatched || jsonb_build_array(jsonb_build_object('row', r.ord, 'reason', 'Missing or too long external product id'));
      continue;
    end if;
    if v_item_text is not null then
      if v_item_text !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
        v_unmatched_n := v_unmatched_n + 1;
        v_unmatched := v_unmatched || jsonb_build_array(jsonb_build_object('row', r.ord, 'reason', 'The dish id is not valid'));
        continue;
      end if;
      select i.id into v_item from public.menu_items i
       where i.id = v_item_text::uuid and i.business_id = v_business and i.deleted_at is null;
      if v_item is null then
        v_unmatched_n := v_unmatched_n + 1;
        v_unmatched := v_unmatched || jsonb_build_array(jsonb_build_object('row', r.ord, 'reason', 'No dish with that id'));
        continue;
      end if;
    elsif v_sku is not null then
      select count(*) into v_n from public.menu_items i
       where i.business_id = v_business and i.deleted_at is null and lower(btrim(i.sku)) = lower(v_sku);
      if v_n = 0 then
        v_unmatched_n := v_unmatched_n + 1;
        v_unmatched := v_unmatched || jsonb_build_array(jsonb_build_object('row', r.ord, 'reason', 'No dish has the SKU ' || v_sku));
        continue;
      elsif v_n > 1 then
        v_conflict_n := v_conflict_n + 1;
        v_conflicts := v_conflicts || jsonb_build_array(jsonb_build_object('row', r.ord, 'reason', 'More than one dish has the SKU ' || v_sku));
        continue;
      end if;
      select i.id into v_item from public.menu_items i
       where i.business_id = v_business and i.deleted_at is null and lower(btrim(i.sku)) = lower(v_sku);
    else
      v_unmatched_n := v_unmatched_n + 1;
      v_unmatched := v_unmatched || jsonb_build_array(jsonb_build_object('row', r.ord, 'reason', 'Give the dish id or the dish SKU'));
      continue;
    end if;

    select m.item_id into v_owner from public.integration_item_map m
     where m.connection_id = p_connection_id and m.external_product_id = v_ext;
    if v_owner is not null and v_owner <> v_item then
      v_conflict_n := v_conflict_n + 1;
      v_conflicts := v_conflicts || jsonb_build_array(jsonb_build_object('row', r.ord,
        'reason', 'The product ' || v_ext || ' is already linked to another dish'));
      continue;
    end if;
    select m.external_product_id into v_cur from public.integration_item_map m
     where m.connection_id = p_connection_id and m.item_id = v_item;
    if v_cur is null then
      insert into public.integration_item_map (connection_id, item_id, external_product_id, external_sku)
      values (p_connection_id, v_item, v_ext, v_esku);
      v_created := v_created + 1;
    elsif v_cur = v_ext then
      update public.integration_item_map set external_sku = coalesce(v_esku, external_sku)
       where connection_id = p_connection_id and item_id = v_item and external_sku is distinct from coalesce(v_esku, external_sku);
      v_unchanged := v_unchanged + 1;
    elsif coalesce(p_overwrite, false) then
      update public.integration_item_map set external_product_id = v_ext, external_sku = v_esku
       where connection_id = p_connection_id and item_id = v_item;
      v_updated := v_updated + 1;
    else
      v_conflict_n := v_conflict_n + 1;
      v_conflicts := v_conflicts || jsonb_build_array(jsonb_build_object('row', r.ord,
        'reason', 'This dish is already linked to ' || v_cur));
    end if;
  end loop;
  perform public._log_activity(v_business, null, 'integration.item_map', 'integration', p_connection_id,
    'Imported the dish mapping', jsonb_build_object('created', v_created, 'updated', v_updated));
  return jsonb_build_object('ok', true, 'total', v_total, 'created', v_created, 'updated', v_updated,
    'unchanged', v_unchanged, 'unmatched_count', v_unmatched_n, 'conflict_count', v_conflict_n,
    'matched', v_created + v_updated + v_unchanged,
    'unmatched', (select coalesce(jsonb_agg(x), '[]'::jsonb) from (select x from jsonb_array_elements(v_unmatched) x limit 200) q),
    'conflicts', (select coalesce(jsonb_agg(x), '[]'::jsonb) from (select x from jsonb_array_elements(v_conflicts) x limit 200) q));
end;
$$;

-- ----------------------------------------------------------------------------
-- Events and the sync log
-- ----------------------------------------------------------------------------
create or replace function public.list_integration_events(
  p_connection_id uuid, p_status text default null, p_limit int default 50, p_offset int default 0
) returns jsonb
language plpgsql stable security definer set search_path = public
as $$
declare
  v_business uuid := public._integration_biz(p_connection_id);
begin
  if auth.uid() is null or v_business is null or not public.can_manage_business(v_business) then
    return jsonb_build_object('error', 'not_allowed');
  end if;
  if p_status is not null and p_status not in ('pending', 'sending', 'sent', 'failed', 'skipped') then
    p_status := null;
  end if;
  return jsonb_build_object(
    'counts', public._integration_counts(p_connection_id),
    'total', (select count(*) from public.integration_events e
               where e.connection_id = p_connection_id and (p_status is null or e.status = p_status)),
    'events', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', x.id, 'kind', x.kind, 'status', x.status, 'attempts', x.attempts, 'last_error', x.last_error,
               'created_at', x.created_at, 'sent_at', x.sent_at, 'next_attempt_at', x.next_attempt_at,
               'branch_id', x.branch_id, 'branch_name', x.branch_name,
               'order_no', x.payload #>> '{order,order_no}', 'total', x.payload #>> '{order,total}',
               'amount', x.payload #>> '{payment,amount}', 'unmapped_items', x.payload ->> 'unmapped_items')
             order by x.created_at desc)
        from (select e.*, b.name_en as branch_name
                from public.integration_events e left join public.branches b on b.id = e.branch_id
               where e.connection_id = p_connection_id and (p_status is null or e.status = p_status)
               order by e.created_at desc
               limit greatest(1, least(coalesce(p_limit, 50), 200)) offset greatest(coalesce(p_offset, 0), 0)) x), '[]'::jsonb));
end;
$$;

create or replace function public._integration_requeue(p_event_id uuid)
returns text
language plpgsql volatile security definer set search_path = public
as $$
declare
  e public.integration_events;
  v_ext text;
  v_order uuid;
begin
  select * into e from public.integration_events where id = p_event_id for update;
  if not found or e.status not in ('failed', 'skipped') then
    return 'not_retryable';
  end if;
  if e.entity_type <> 'test' then
    select m.external_branch_id into v_ext from public.integration_branch_map m
     where m.connection_id = e.connection_id and m.branch_id = e.branch_id;
    if v_ext is null then
      return 'branch_not_mapped';
    end if;
    v_order := nullif(e.payload #>> '{order,id}', '')::uuid;
    if v_order is not null then
      update public.integration_events
         set payload = public._integration_order_payload(v_order, e.connection_id, e.kind,
                                                         case when e.entity_type = 'payment' then e.entity_id end)
       where id = e.id;
    end if;
  end if;
  update public.integration_events
     set status = 'pending', attempts = 0, next_attempt_at = now(), last_error = null, locked_at = null
   where id = e.id;
  return 'queued';
end;
$$;

create or replace function public.retry_integration_event(p_event_id uuid)
returns jsonb
language plpgsql volatile security definer set search_path = public
as $$
declare
  v_business uuid;
  v_result text;
begin
  select e.business_id into v_business from public.integration_events e where e.id = p_event_id;
  if auth.uid() is null or v_business is null or not public.can_manage_business(v_business) then
    raise exception 'You do not have permission to manage integrations';
  end if;
  v_result := public._integration_requeue(p_event_id);
  if v_result = 'branch_not_mapped' then
    raise exception 'Map the branch of this order first, then retry';
  elsif v_result = 'not_retryable' then
    raise exception 'Only failed or skipped events can be retried';
  end if;
  return jsonb_build_object('ok', true, 'status', 'pending');
end;
$$;

create or replace function public.retry_failed_events(p_connection_id uuid)
returns jsonb
language plpgsql volatile security definer set search_path = public
as $$
declare
  v_business uuid := public._integration_biz(p_connection_id);
  r record;
  v_queued int := 0;
  v_waiting int := 0;
begin
  if auth.uid() is null or v_business is null or not public.can_manage_business(v_business) then
    raise exception 'You do not have permission to manage integrations';
  end if;
  for r in
    select e.id from public.integration_events e
     where e.connection_id = p_connection_id
       and (e.status = 'failed' or (e.status = 'skipped' and e.last_error = 'Branch not mapped'))
     order by e.created_at
  loop
    if public._integration_requeue(r.id) = 'queued' then
      v_queued := v_queued + 1;
    else
      v_waiting := v_waiting + 1;
    end if;
  end loop;
  return jsonb_build_object('ok', true, 'queued', v_queued, 'still_waiting', v_waiting);
end;
$$;

create or replace function public.skip_integration_event(p_event_id uuid)
returns jsonb
language plpgsql volatile security definer set search_path = public
as $$
declare
  v_business uuid;
  v_n int;
begin
  select e.business_id into v_business from public.integration_events e where e.id = p_event_id;
  if auth.uid() is null or v_business is null or not public.can_manage_business(v_business) then
    raise exception 'You do not have permission to manage integrations';
  end if;
  update public.integration_events
     set status = 'skipped', last_error = 'Skipped by staff', locked_at = null
   where id = p_event_id and status in ('pending', 'failed');
  get diagnostics v_n = row_count;
  if v_n = 0 then
    raise exception 'Only waiting or failed events can be skipped';
  end if;
  return jsonb_build_object('ok', true, 'status', 'skipped');
end;
$$;

create or replace function public.list_sync_log(p_connection_id uuid, p_limit int default 50, p_offset int default 0)
returns jsonb
language plpgsql stable security definer set search_path = public
as $$
declare
  v_business uuid := public._integration_biz(p_connection_id);
begin
  if auth.uid() is null or v_business is null or not public.can_manage_business(v_business) then
    return jsonb_build_object('error', 'not_allowed');
  end if;
  return jsonb_build_object(
    'total', (select count(*) from public.integration_sync_log l where l.connection_id = p_connection_id),
    'entries', coalesce((
      select jsonb_agg(jsonb_build_object('id', x.id, 'direction', x.direction, 'kind', x.kind, 'status', x.status,
                                          'summary', x.summary, 'created_at', x.created_at) order by x.created_at desc)
        from (select * from public.integration_sync_log l where l.connection_id = p_connection_id
               order by l.created_at desc
               limit greatest(1, least(coalesce(p_limit, 50), 200)) offset greatest(coalesce(p_offset, 0), 0)) x), '[]'::jsonb));
end;
$$;

create or replace function public.send_test_event(p_connection_id uuid)
returns jsonb
language plpgsql volatile security definer set search_path = public
as $$
declare
  v_business uuid := public._integration_biz(p_connection_id);
  c public.integration_connections;
  v_id uuid;
begin
  if auth.uid() is null or v_business is null or not public.can_manage_business(v_business) then
    raise exception 'You do not have permission to manage integrations';
  end if;
  select * into c from public.integration_connections where id = p_connection_id;
  if c.status not in ('connected', 'error') then
    raise exception 'Switch the connection on before sending a test';
  end if;
  if c.base_url is null then
    raise exception 'Add the web address of the other system first';
  end if;
  insert into public.integration_events (business_id, connection_id, kind, entity_type, dedupe_key, payload)
  values (v_business, c.id, 'test', 'test', 'test:' || gen_random_uuid()::text,
          jsonb_build_object('test', true, 'message', 'This is a test event from EZ Menu. No order is attached.'))
  returning id into v_id;
  return jsonb_build_object('ok', true, 'event_id', v_id);
end;
$$;

-- ----------------------------------------------------------------------------
-- Stock board and counts
-- ----------------------------------------------------------------------------
create or replace function public.can_see_stock(p_business_id uuid)
returns boolean language sql stable security definer set search_path = public
as $$
  select public.can_set_availability(p_business_id) or public.can_operate_kitchen(p_business_id)
      or public.can_view_reports(p_business_id);
$$;

create or replace function public.get_stock_board(p_branch_id uuid)
returns jsonb
language plpgsql stable security definer set search_path = public
as $$
declare
  v_business uuid := public.business_of_branch(p_branch_id);
  v_owner jsonb;
begin
  if auth.uid() is null or v_business is null or not public.can_see_stock(v_business)
     or not public.can_access_branch(p_branch_id) then
    return jsonb_build_object('error', 'not_allowed');
  end if;
  select jsonb_build_object('connection_id', c.id, 'name', c.name, 'provider', c.provider)
    into v_owner
    from public.integration_connections c
   where c.business_id = v_business and c.master_stock = 'external' and c.status in ('connected', 'error', 'paused')
   order by c.created_at limit 1;
  return jsonb_build_object(
    'stock_owner', v_owner,
    'can_edit', public.can_set_availability(v_business),
    'items', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', i.id, 'name_en', i.name_en, 'name_bn', i.name_bn, 'sku', i.sku,
               'category_id', i.category_id, 'category_name_en', c.name_en, 'category_name_bn', c.name_bn,
               'quantity', s.quantity, 'low_level', s.low_level,
               'status', public._stock_status(s.quantity, s.low_level),
               'closed_by_stock', coalesce(s.closed_by_stock, false),
               'source', s.source, 'updated_at', s.updated_at,
               'sold_out', (i.is_sold_out and (i.sold_out_until is null or i.sold_out_until > now()))
                           or (coalesce(b.is_sold_out, false) and (b.sold_out_until is null or b.sold_out_until > now())))
             order by c.sort_order, i.sort_order, i.name_en)
        from public.menu_items i
        join public.menu_categories c on c.id = i.category_id
        left join public.branch_item_settings b on b.item_id = i.id and b.branch_id = p_branch_id
        left join public.stock_levels s on s.item_id = i.id and s.branch_id = p_branch_id
       where i.business_id = v_business and i.deleted_at is null and i.is_active
         and coalesce(b.is_offered, true) and c.deleted_at is null), '[]'::jsonb));
end;
$$;

create or replace function public.set_stock_level(p_branch_id uuid, p_item_id uuid, p_quantity numeric)
returns jsonb
language plpgsql volatile security definer set search_path = public
as $$
declare
  v_business uuid := public.business_of_branch(p_branch_id);
  v_owner uuid;
  v_auto_close boolean := true;
  v_auto_open boolean := true;
  v_action text;
  v_name text;
  v_low numeric;
begin
  if auth.uid() is null or v_business is null or not public.can_set_availability(v_business)
     or not public.can_access_branch(p_branch_id) then
    raise exception 'You do not have permission to change stock';
  end if;
  select coalesce(i.name_en, i.name_bn) into v_name from public.menu_items i
   where i.id = p_item_id and i.business_id = v_business and i.deleted_at is null;
  if not found then
    raise exception 'Dish not found';
  end if;
  if p_quantity is not null and (p_quantity < -999999 or p_quantity > 99999999) then
    raise exception 'The quantity is out of range';
  end if;
  select c.id, c.stock_auto_sold_out, c.stock_auto_restock into v_owner, v_auto_close, v_auto_open
    from public.integration_connections c
   where c.business_id = v_business and c.master_stock = 'external' and c.status in ('connected', 'error')
   order by c.created_at limit 1;
  v_auto_close := coalesce(v_auto_close, true);
  v_auto_open := coalesce(v_auto_open, true);
  v_action := public._stock_apply(v_business, p_branch_id, p_item_id, p_quantity, 'manual', null, v_auto_close, v_auto_open);
  select s.low_level into v_low from public.stock_levels s where s.branch_id = p_branch_id and s.item_id = p_item_id;
  perform public._log_activity(v_business, p_branch_id, 'stock.count', 'item', p_item_id,
    'Counted ' || coalesce(v_name, 'a dish') || ': ' || coalesce(p_quantity::text, 'not tracked'),
    jsonb_build_object('quantity', p_quantity, 'action', v_action));
  return jsonb_build_object('ok', true, 'status', public._stock_status(p_quantity, v_low), 'action', v_action,
                            'external_owner', v_owner is not null);
end;
$$;

create or replace function public.set_stock_low_level(p_branch_id uuid, p_item_id uuid, p_low_level numeric)
returns jsonb
language plpgsql volatile security definer set search_path = public
as $$
declare
  v_business uuid := public.business_of_branch(p_branch_id);
  v_qty numeric;
begin
  if auth.uid() is null or v_business is null or not public.can_set_availability(v_business)
     or not public.can_access_branch(p_branch_id) then
    raise exception 'You do not have permission to change stock';
  end if;
  if not exists (select 1 from public.menu_items i where i.id = p_item_id and i.business_id = v_business and i.deleted_at is null) then
    raise exception 'Dish not found';
  end if;
  if p_low_level is not null and (p_low_level < 0 or p_low_level > 99999999) then
    raise exception 'The low level must be zero or more';
  end if;
  insert into public.stock_levels (branch_id, item_id, business_id, quantity, low_level, source)
  values (p_branch_id, p_item_id, v_business, null, p_low_level, 'manual')
  on conflict (branch_id, item_id) do update set low_level = excluded.low_level, updated_at = now();
  select s.quantity into v_qty from public.stock_levels s where s.branch_id = p_branch_id and s.item_id = p_item_id;
  return jsonb_build_object('ok', true, 'status', public._stock_status(v_qty, p_low_level));
end;
$$;

-- ----------------------------------------------------------------------------
-- Privileges
-- ----------------------------------------------------------------------------
do $$
declare r record;
begin
  for r in
    select p.oid::regprocedure as sig
      from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public'
       and p.proname = any (array[
         'list_integrations','get_integration','save_integration','save_integration_credentials','rotate_inbound_key',
         'set_integration_status','delete_integration','save_branch_map','list_item_map','save_item_map','delete_item_map',
         'import_item_map','list_integration_events','retry_integration_event','retry_failed_events',
         'skip_integration_event','list_sync_log','send_test_event','can_see_stock','get_stock_board',
         'set_stock_level','set_stock_low_level'])
  loop
    execute format('revoke all on function %s from public, anon', r.sig);
    execute format('grant execute on function %s to authenticated', r.sig);
  end loop;

  for r in
    select p.oid::regprocedure as sig
      from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public'
       and p.proname = any (array[
         'claim_integration_events','complete_integration_event','apply_inbound_stock','apply_inbound_prices',
         'get_integration_menu','find_connection_by_key'])
  loop
    execute format('revoke all on function %s from public, anon, authenticated', r.sig);
    execute format('grant execute on function %s to service_role', r.sig);
  end loop;

  for r in
    select p.oid::regprocedure as sig
      from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public'
       and p.proname = any (array[
         '_integration_biz','_integration_backoff','_integration_url_check','_integration_health','_stock_status',
         '_integration_log','_integration_order_payload','_integration_enqueue','_integration_on_order_status',
         '_integration_on_payment','_stock_manual_override','_stock_apply','_integration_counts','_integration_json',
         '_integration_requeue'])
  loop
    execute format('revoke all on function %s from public, anon, authenticated', r.sig);
  end loop;
end;
$$;
