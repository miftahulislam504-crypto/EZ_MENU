-- =============================================================================
-- EZ Menu - Phase 3: Restaurant operations, schema
--
-- Tables
--   staff_roles            custom roles (a name, a base role and a set of permissions)
--   member_branches        which branches a staff member may work in (none = all)
--   staff_invites          people invited by email, accepted when they sign in
--   staff_activity         audit trail of staff, table and delivery actions
--   floors                 floors and zones of a branch, with a grid for the floor plan
--   table_sessions         one sitting at a table (the bill), with merged tables
--   table_session_tables   the tables a sitting uses
--   service_requests       call waiter and request bill
--   kitchen_stations       Grill, Drinks, Bakery ...
--   station_categories     which menu categories a station prepares
--   delivery_riders        own riders and third-party couriers
--
-- Columns added
--   business_members       custom role, PIN, last activity
--   restaurant_tables      floor, position on the plan, default waiter, manual status
--   orders                 table session, priority, assigned staff, who served, rider,
--                          reschedule count
--   order_items            preparation status per item, station, additions, split payment
--   order_settings         kitchen options, slot capacity, customer reschedule rules,
--                          table service switches
--
-- Nothing in Phase 1 or Phase 2 is dropped. The old restaurant_tables.zone text keeps
-- working: it is turned into a floor automatically.
-- =============================================================================

-- ----------------------------------------------------------------------------
-- Permission catalog (the one list of permission keys the database accepts)
-- ----------------------------------------------------------------------------
create or replace function public.permission_catalog()
returns text[]
language sql
immutable
as $$
  select array[
    'orders.operate',     -- move orders along: accept, prepare, ready, served
    'orders.create',      -- take orders for guests, by phone or at the counter
    'orders.payment',     -- collect payments and correct items
    'orders.cancel',      -- decline or cancel orders
    'orders.refund',      -- give money back
    'tables.operate',     -- seat guests, move, merge and split bills, clear tables
    'kitchen.operate',    -- work the kitchen display
    'delivery.manage',    -- riders and deliveries
    'menu.availability',  -- mark dishes sold out or available
    'menu.price_edit',    -- change prices
    'operations.manage',  -- menu, opening hours, floors, tables and QR codes
    'business.manage',    -- restaurant profile, branches, branding and order settings
    'staff.manage',       -- add staff, roles and permissions
    'reports.view',       -- sales numbers, reports and staff performance
    'customers.contact',  -- see customer phone numbers and addresses
    'discount.approve'    -- approve discounts (used when promotions arrive)
  ]::text[];
$$;

-- What each built-in role may do. The owner can always do everything.
create or replace function public.role_default_permissions(p_role text)
returns text[]
language sql
immutable
as $$
  select case p_role
    when 'owner' then public.permission_catalog()
    when 'admin' then public.permission_catalog()
    when 'manager' then array[
      'orders.operate','orders.create','orders.payment','orders.cancel','orders.refund',
      'tables.operate','kitchen.operate','delivery.manage','menu.availability','menu.price_edit',
      'operations.manage','reports.view','customers.contact','discount.approve']::text[]
    when 'cashier' then array[
      'orders.operate','orders.create','orders.payment','orders.cancel',
      'tables.operate','delivery.manage','customers.contact']::text[]
    when 'waiter' then array[
      'orders.operate','orders.create','tables.operate','customers.contact']::text[]
    when 'kitchen' then array[
      'orders.operate','kitchen.operate','menu.availability']::text[]
    else '{}'::text[]
  end;
$$;

-- ----------------------------------------------------------------------------
-- staff_roles
-- ----------------------------------------------------------------------------
create table public.staff_roles (
  id          uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses (id) on delete cascade,
  name        text not null check (char_length(btrim(name)) between 2 and 40),
  description text check (description is null or char_length(description) <= 200),
  -- The built-in role this one starts from. Never owner.
  base_role   text not null check (base_role in ('admin','manager','cashier','waiter','kitchen')),
  permissions text[] not null default '{}'::text[]
                check (permissions <@ public.permission_catalog()),
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  unique (business_id, name)
);

create unique index staff_roles_name_ci on public.staff_roles (business_id, lower(btrim(name)));

create trigger staff_roles_set_updated_at
  before update on public.staff_roles
  for each row execute function public.set_updated_at();

-- ----------------------------------------------------------------------------
-- business_members: custom role, PIN, last activity
-- ----------------------------------------------------------------------------
alter table public.business_members
  add column custom_role_id uuid references public.staff_roles (id) on delete restrict,
  add column pin_hash       text,
  add column pin_set_at     timestamptz,
  add column pin_failed     smallint not null default 0,
  add column pin_locked_until timestamptz,
  add column invited_by     uuid references auth.users (id) on delete set null,
  add column deactivated_at timestamptz,
  add column note           text check (note is null or char_length(note) <= 200);

-- ----------------------------------------------------------------------------
-- member_branches: no rows for a member means every branch
-- ----------------------------------------------------------------------------
create table public.member_branches (
  business_id uuid not null,
  user_id     uuid not null,
  branch_id   uuid not null references public.branches (id) on delete cascade,
  primary key (user_id, branch_id),
  foreign key (business_id, user_id)
    references public.business_members (business_id, user_id) on delete cascade
);

create index member_branches_business_idx on public.member_branches (business_id, user_id);

-- ----------------------------------------------------------------------------
-- staff_invites
-- ----------------------------------------------------------------------------
create table public.staff_invites (
  id             uuid primary key default gen_random_uuid(),
  business_id    uuid not null references public.businesses (id) on delete cascade,
  email          text not null check (email = lower(btrim(email)) and char_length(email) between 5 and 160),
  full_name      text check (full_name is null or char_length(full_name) <= 120),
  phone          text check (phone is null or char_length(phone) <= 32),
  role           text not null check (role in ('admin','manager','cashier','waiter','kitchen')),
  custom_role_id uuid references public.staff_roles (id) on delete cascade,
  branch_ids     uuid[] not null default '{}'::uuid[],
  invited_by     uuid references auth.users (id) on delete set null,
  status         text not null default 'pending' check (status in ('pending','accepted','revoked','declined')),
  expires_at     timestamptz not null default (now() + interval '14 days'),
  accepted_by    uuid references auth.users (id) on delete set null,
  accepted_at    timestamptz,
  created_at     timestamptz not null default now()
);

create unique index staff_invites_one_pending
  on public.staff_invites (business_id, email) where status = 'pending';
create index staff_invites_email_idx on public.staff_invites (email) where status = 'pending';

-- ----------------------------------------------------------------------------
-- staff_activity
-- ----------------------------------------------------------------------------
create table public.staff_activity (
  id          uuid primary key default gen_random_uuid(),
  seq         bigint generated always as identity,
  business_id uuid not null references public.businesses (id) on delete cascade,
  branch_id   uuid references public.branches (id) on delete set null,
  actor_id    uuid references auth.users (id) on delete set null,
  action      text not null check (char_length(action) <= 60),
  entity_type text check (entity_type is null or char_length(entity_type) <= 40),
  entity_id   uuid,
  summary     text check (summary is null or char_length(summary) <= 300),
  meta        jsonb not null default '{}'::jsonb,
  created_at  timestamptz not null default now()
);

create index staff_activity_business_idx on public.staff_activity (business_id, created_at desc);
create index staff_activity_actor_idx on public.staff_activity (business_id, actor_id, created_at desc);

-- ----------------------------------------------------------------------------
-- floors
-- ----------------------------------------------------------------------------
create table public.floors (
  id         uuid primary key default gen_random_uuid(),
  branch_id  uuid not null references public.branches (id) on delete cascade,
  name_en    text check (name_en is null or char_length(name_en) <= 60),
  name_bn    text check (name_bn is null or char_length(name_bn) <= 60),
  sort_order integer not null default 0,
  -- The floor plan is a grid. Tables sit on its cells.
  grid_cols  smallint not null default 12 check (grid_cols between 4 and 40),
  grid_rows  smallint not null default 8  check (grid_rows between 3 and 40),
  is_active  boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint floors_name_required
    check (coalesce(btrim(name_en), '') <> '' or coalesce(btrim(name_bn), '') <> '')
);

create index floors_branch_idx on public.floors (branch_id, sort_order);
create unique index floors_name_unique
  on public.floors (branch_id, lower(coalesce(nullif(btrim(name_en), ''), btrim(name_bn))));

create trigger floors_set_updated_at
  before update on public.floors
  for each row execute function public.set_updated_at();

-- ----------------------------------------------------------------------------
-- restaurant_tables: floor, plan position, default waiter, manual status
-- ----------------------------------------------------------------------------
alter table public.restaurant_tables
  add column floor_id    uuid references public.floors (id) on delete set null,
  add column pos_x       smallint check (pos_x is null or pos_x between 0 and 39),
  add column pos_y       smallint check (pos_y is null or pos_y between 0 and 39),
  add column span_w      smallint not null default 1 check (span_w between 1 and 6),
  add column span_h      smallint not null default 1 check (span_h between 1 and 6),
  add column shape       text not null default 'square' check (shape in ('square','round','wide')),
  add column assigned_waiter_id uuid references auth.users (id) on delete set null,
  -- Set by hand when nobody is seated: cleaning after guests leave, or held for a booking.
  add column manual_status text check (manual_status is null or manual_status in ('cleaning','reserved')),
  add column manual_note   text check (manual_note is null or char_length(manual_note) <= 120),
  add column reserved_for  timestamptz,
  add column status_changed_at timestamptz;

create index restaurant_tables_floor_idx on public.restaurant_tables (floor_id);

create or replace function public._floor_label(p_floor_id uuid)
returns text
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(nullif(btrim(f.name_en), ''), nullif(btrim(f.name_bn), ''))
    from public.floors f where f.id = p_floor_id;
$$;

-- Keeps the old free-text zone and the new floor in step, so the Phase 1 table
-- screen keeps working: a zone typed there becomes (or finds) a floor, and a
-- floor chosen here fills the zone text.
create or replace function public._tables_sync_floor()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_zone text := nullif(btrim(coalesce(new.zone, '')), '');
  v_id uuid;
begin
  if tg_op = 'INSERT' then
    if new.floor_id is null and v_zone is not null then
      select id into v_id from public.floors
       where branch_id = new.branch_id
         and lower(coalesce(nullif(btrim(name_en), ''), btrim(name_bn))) = lower(v_zone);
      if v_id is null then
        insert into public.floors (branch_id, name_en, sort_order)
        values (new.branch_id, v_zone,
                coalesce((select max(sort_order) + 1 from public.floors where branch_id = new.branch_id), 0))
        returning id into v_id;
      end if;
      new.floor_id := v_id;
    elsif new.floor_id is not null then
      new.zone := public._floor_label(new.floor_id);
    end if;
  else
    if new.floor_id is distinct from old.floor_id then
      if new.floor_id is not null then
        new.zone := public._floor_label(new.floor_id);
      end if;
    elsif new.zone is distinct from old.zone then
      if v_zone is null then
        new.floor_id := null;
        new.zone := null;
      else
        select id into v_id from public.floors
         where branch_id = new.branch_id
           and lower(coalesce(nullif(btrim(name_en), ''), btrim(name_bn))) = lower(v_zone);
        if v_id is null then
          insert into public.floors (branch_id, name_en, sort_order)
          values (new.branch_id, v_zone,
                  coalesce((select max(sort_order) + 1 from public.floors where branch_id = new.branch_id), 0))
          returning id into v_id;
        end if;
        new.floor_id := v_id;
      end if;
    end if;
  end if;
  return new;
end;
$$;

create trigger restaurant_tables_sync_floor
  before insert or update on public.restaurant_tables
  for each row execute function public._tables_sync_floor();

-- Existing zones become floors.
insert into public.floors (branch_id, name_en, sort_order)
select t.branch_id, t.zone, (row_number() over (partition by t.branch_id order by min(t.sort_order), t.zone))::int - 1
  from public.restaurant_tables t
 where nullif(btrim(coalesce(t.zone, '')), '') is not null
 group by t.branch_id, t.zone
on conflict do nothing;

update public.restaurant_tables t
   set floor_id = f.id
  from public.floors f
 where t.floor_id is null
   and f.branch_id = t.branch_id
   and lower(coalesce(nullif(btrim(f.name_en), ''), btrim(f.name_bn))) = lower(btrim(coalesce(t.zone, '')));

-- ----------------------------------------------------------------------------
-- table_sessions: one sitting at a table. Orders of a sitting share one bill.
-- ----------------------------------------------------------------------------
create table public.table_sessions (
  id          uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses (id) on delete cascade,
  branch_id   uuid not null references public.branches (id) on delete cascade,
  -- The main table of the sitting. Kept as history when a table is deleted later.
  table_id    uuid references public.restaurant_tables (id) on delete set null,
  table_name  text,
  status      text not null default 'open' check (status in ('open','closed','merged')),
  guests      smallint check (guests is null or guests between 1 and 200),
  waiter_id   uuid references auth.users (id) on delete set null,
  source      text not null default 'staff' check (source in ('staff','customer')),
  opened_by   uuid references auth.users (id) on delete set null,
  opened_at   timestamptz not null default now(),
  bill_requested_at timestamptz,
  bill_requested_by text check (bill_requested_by is null or bill_requested_by in ('customer','staff')),
  bill_presented_at timestamptz,
  closed_at   timestamptz,
  closed_by   uuid references auth.users (id) on delete set null,
  close_reason text check (close_reason is null or char_length(close_reason) <= 200),
  merged_into uuid references public.table_sessions (id) on delete set null,
  note        text check (note is null or char_length(note) <= 200),
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);

create index table_sessions_branch_idx on public.table_sessions (branch_id, status, opened_at desc);
create index table_sessions_table_idx on public.table_sessions (table_id, opened_at desc);

create trigger table_sessions_set_updated_at
  before update on public.table_sessions
  for each row execute function public.set_updated_at();

-- A table with guests seated cannot be deleted.
create or replace function public._tables_block_delete_when_seated()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if exists (select 1 from public.table_session_tables st where st.table_id = old.id and st.is_open) then
    raise exception 'Guests are seated at this table. Clear the table before deleting it';
  end if;
  return old;
end;
$$;

create trigger restaurant_tables_block_delete
  before delete on public.restaurant_tables
  for each row execute function public._tables_block_delete_when_seated();

create table public.table_session_tables (
  session_id uuid not null references public.table_sessions (id) on delete cascade,
  table_id   uuid not null references public.restaurant_tables (id) on delete cascade,
  is_open    boolean not null default true,
  added_at   timestamptz not null default now(),
  primary key (session_id, table_id)
);

-- A table can be in only one open sitting.
create unique index table_session_tables_one_open
  on public.table_session_tables (table_id) where is_open;

-- ----------------------------------------------------------------------------
-- kitchen stations
-- ----------------------------------------------------------------------------
create table public.kitchen_stations (
  id         uuid primary key default gen_random_uuid(),
  branch_id  uuid not null references public.branches (id) on delete cascade,
  name_en    text check (name_en is null or char_length(name_en) <= 60),
  name_bn    text check (name_bn is null or char_length(name_bn) <= 60),
  color      text not null default '#166A4C' check (color ~ '^#[0-9A-Fa-f]{6}$'),
  sort_order integer not null default 0,
  is_active  boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint kitchen_stations_name_required
    check (coalesce(btrim(name_en), '') <> '' or coalesce(btrim(name_bn), '') <> '')
);

create index kitchen_stations_branch_idx on public.kitchen_stations (branch_id, sort_order);
create unique index kitchen_stations_name_unique
  on public.kitchen_stations (branch_id, lower(coalesce(nullif(btrim(name_en), ''), btrim(name_bn))));

create trigger kitchen_stations_set_updated_at
  before update on public.kitchen_stations
  for each row execute function public.set_updated_at();

-- A category is prepared at one station per branch.
create table public.station_categories (
  branch_id   uuid not null references public.branches (id) on delete cascade,
  category_id uuid not null references public.menu_categories (id) on delete cascade,
  station_id  uuid not null references public.kitchen_stations (id) on delete cascade,
  primary key (branch_id, category_id)
);

create index station_categories_station_idx on public.station_categories (station_id);

-- ----------------------------------------------------------------------------
-- delivery riders
-- ----------------------------------------------------------------------------
create table public.delivery_riders (
  id          uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses (id) on delete cascade,
  -- Null means the rider works for every branch.
  branch_id   uuid references public.branches (id) on delete cascade,
  name        text not null check (char_length(btrim(name)) between 1 and 80),
  phone       text check (phone is null or char_length(phone) <= 32),
  kind        text not null default 'own' check (kind in ('own','third_party')),
  provider_name text check (provider_name is null or char_length(provider_name) <= 60),
  note        text check (note is null or char_length(note) <= 200),
  is_active   boolean not null default true,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);

create index delivery_riders_business_idx on public.delivery_riders (business_id, is_active);

create trigger delivery_riders_set_updated_at
  before update on public.delivery_riders
  for each row execute function public.set_updated_at();

create or replace function public._riders_fill_business()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.branch_id is not null then
    new.business_id := public.business_of_branch(new.branch_id);
    if new.business_id is null then
      raise exception 'Branch not found';
    end if;
  end if;
  return new;
end;
$$;

create trigger delivery_riders_fill_business_trg
  before insert on public.delivery_riders
  for each row execute function public._riders_fill_business();

-- ----------------------------------------------------------------------------
-- orders and order_items: what operations need to remember
-- ----------------------------------------------------------------------------
alter table public.orders
  add column session_id   uuid references public.table_sessions (id) on delete set null,
  add column priority     boolean not null default false,
  add column assigned_to  uuid references auth.users (id) on delete set null,
  add column created_by   uuid references auth.users (id) on delete set null,
  add column accepted_by  uuid references auth.users (id) on delete set null,
  add column ready_by     uuid references auth.users (id) on delete set null,
  add column served_by    uuid references auth.users (id) on delete set null,
  add column rider_id     uuid references public.delivery_riders (id) on delete set null,
  add column rider_name   text check (rider_name is null or char_length(rider_name) <= 80),
  add column rider_phone  text check (rider_phone is null or char_length(rider_phone) <= 32),
  add column delivery_ref text check (delivery_ref is null or char_length(delivery_ref) <= 120),
  add column rider_assigned_at timestamptz,
  add column rescheduled_count smallint not null default 0,
  add column guests       smallint check (guests is null or guests between 1 and 200);

create index orders_session_idx on public.orders (session_id) where session_id is not null;
create index orders_rider_idx on public.orders (rider_id, status) where rider_id is not null;
create index orders_scheduled_idx on public.orders (branch_id, scheduled_for) where scheduled_for is not null;

alter table public.order_items
  add column item_status text not null default 'pending'
               check (item_status in ('pending','preparing','ready','served')),
  add column status_at   timestamptz,
  add column station_id  uuid references public.kitchen_stations (id) on delete set null,
  add column is_addition boolean not null default false,
  add column settled_payment_id uuid references public.payments (id) on delete set null;

create index order_items_station_idx on public.order_items (station_id) where station_id is not null;

-- More kinds of timeline entries.
alter table public.order_events drop constraint order_events_kind_check;
alter table public.order_events add constraint order_events_kind_check
  check (kind in ('placed','status','payment','refund','edit','note','system',
                  'item','delivery','table','schedule'));

-- ----------------------------------------------------------------------------
-- service_requests: call waiter, request bill
-- ----------------------------------------------------------------------------
create table public.service_requests (
  id          uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses (id) on delete cascade,
  branch_id   uuid not null references public.branches (id) on delete cascade,
  table_id    uuid references public.restaurant_tables (id) on delete set null,
  table_name  text,
  session_id  uuid references public.table_sessions (id) on delete set null,
  order_id    uuid references public.orders (id) on delete set null,
  kind        text not null check (kind in ('call_waiter','request_bill')),
  status      text not null default 'open' check (status in ('open','acknowledged','done','cancelled')),
  source      text not null default 'customer' check (source in ('customer','staff')),
  note        text check (note is null or char_length(note) <= 200),
  created_at  timestamptz not null default now(),
  acknowledged_at timestamptz,
  acknowledged_by uuid references auth.users (id) on delete set null,
  done_at     timestamptz,
  done_by     uuid references auth.users (id) on delete set null
);

create index service_requests_branch_idx on public.service_requests (branch_id, status, created_at);
create index service_requests_session_idx on public.service_requests (session_id) where session_id is not null;
create unique index service_requests_one_open
  on public.service_requests (table_id, kind) where status in ('open','acknowledged') and table_id is not null;

-- ----------------------------------------------------------------------------
-- order_settings: kitchen, schedule and table service switches
-- ----------------------------------------------------------------------------
alter table public.order_settings
  -- Kitchen display
  add column kds_item_tracking boolean not null default false,
  add column kds_partial_ready boolean not null default false,
  -- A ticket counts as late this many minutes after it was accepted. 0 = use the dish
  -- preparation time (or the branch preparation time).
  add column kds_delay_after_min smallint not null default 0 check (kds_delay_after_min between 0 and 240),
  -- Scheduled orders appear on the kitchen screen this long before they are wanted.
  add column kds_scheduled_lead_min smallint not null default 60 check (kds_scheduled_lead_min between 0 and 720),
  -- Scheduled orders
  add column slot_capacity smallint not null default 0 check (slot_capacity between 0 and 200),
  add column customer_can_reschedule boolean not null default true,
  -- Customers may cancel or change the time until this many minutes before it, even after
  -- the restaurant accepted. 0 = only before the restaurant accepts.
  add column scheduled_change_cutoff_min smallint not null default 60
               check (scheduled_change_cutoff_min between 0 and 1440),
  -- Table service
  add column call_waiter_enabled boolean not null default true,
  add column request_bill_enabled boolean not null default true;

-- ----------------------------------------------------------------------------
-- Row level security
-- ----------------------------------------------------------------------------
alter table public.staff_roles          enable row level security;
alter table public.member_branches      enable row level security;
alter table public.staff_invites        enable row level security;
alter table public.staff_activity       enable row level security;
alter table public.floors               enable row level security;
alter table public.table_sessions       enable row level security;
alter table public.table_session_tables enable row level security;
alter table public.service_requests     enable row level security;
alter table public.kitchen_stations     enable row level security;
alter table public.station_categories   enable row level security;
alter table public.delivery_riders      enable row level security;

revoke all on public.staff_roles, public.member_branches, public.staff_invites,
              public.staff_activity, public.floors, public.table_sessions,
              public.table_session_tables, public.service_requests,
              public.kitchen_stations, public.station_categories, public.delivery_riders
  from anon;

-- Policies are created in the next migration, after the permission helpers they use.
