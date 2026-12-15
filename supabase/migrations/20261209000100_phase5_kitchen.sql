-- =============================================================================
-- EZ Menu - Phase 5, slice A: kitchen station routing and advanced printer support
--
-- Routing
--   station_routes             rules: a dish, a category or an order type goes to a station
--   order_settings.default_station_id   the branch fallback when no rule matches
--   resolve_station            which station makes a line (internal, used by the trigger)
--   get_station_routing, save_station_route, delete_station_route, set_default_station,
--   preview_station_route, reroute_open_orders
--
-- Printers
--   printers                   a branch's receipt, kitchen, bar and label printers
--   print_jobs                 the print queue; a staff device acts as the print agent
--   list_printers, save_printer, delete_printer, set_printer_active, report_printer_check
--   enqueue_print, enqueue_test_print, claim_print_jobs, complete_print_job,
--   list_print_jobs, retry_print_job, cancel_print_job
--   Automatic printing: triggers on orders (accepted, ready, completed) and payments.
--
-- Additive only. The Phase 3 trigger function _order_items_set_station is replaced by a
-- superset: with no rules and no default station it chooses exactly what it chose before.
--
-- Precedence of the routing rules, most specific first
--   1 a dish for this order type          2 a dish
--   3 the dish's category for this order type
--   4 the dish's category (a station_routes rule or the Phase 3 station_categories row)
--   5 the parent category for this order type
--   6 the parent category (rule or station_categories row)
--   7 a catch-all rule for this order type
--   8 the branch default station          9 no station
-- A rule that points at a station that is turned off is skipped.
-- =============================================================================

-- ----------------------------------------------------------------------------
-- Who may use and manage the kitchen tools of a branch
-- ----------------------------------------------------------------------------
create or replace function public.can_use_kitchen_tools(p_branch_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select auth.uid() is not null
     and public.business_of_branch(p_branch_id) is not null
     and public.is_business_member(public.business_of_branch(p_branch_id))
     and public.can_access_branch(p_branch_id)
     and (public.can_operate_kitchen(public.business_of_branch(p_branch_id))
          or public.can_operate_orders(public.business_of_branch(p_branch_id))
          or public.can_manage_operations(public.business_of_branch(p_branch_id)));
$$;

create or replace function public.can_manage_kitchen_tools(p_branch_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select auth.uid() is not null
     and public.business_of_branch(p_branch_id) is not null
     and public.is_business_member(public.business_of_branch(p_branch_id))
     and public.can_access_branch(p_branch_id)
     and public.can_manage_operations(public.business_of_branch(p_branch_id));
$$;

-- ----------------------------------------------------------------------------
-- Default station of a branch
-- ----------------------------------------------------------------------------
alter table public.order_settings
  add column default_station_id uuid references public.kitchen_stations (id) on delete set null;

create or replace function public._order_settings_check_station()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.default_station_id is not null
     and not exists (select 1 from public.kitchen_stations ks
                      where ks.id = new.default_station_id and ks.branch_id = new.branch_id) then
    raise exception 'The default station must belong to this branch';
  end if;
  return new;
end;
$$;

create trigger order_settings_check_station
  before insert or update of default_station_id on public.order_settings
  for each row execute function public._order_settings_check_station();

-- ----------------------------------------------------------------------------
-- station_routes
-- ----------------------------------------------------------------------------
create table public.station_routes (
  id          uuid primary key default gen_random_uuid(),
  branch_id   uuid not null references public.branches (id) on delete cascade,
  station_id  uuid not null references public.kitchen_stations (id) on delete cascade,
  -- A rule targets one dish, or one category, or neither (a catch-all for an order type).
  item_id     uuid references public.menu_items (id) on delete cascade,
  category_id uuid references public.menu_categories (id) on delete cascade,
  order_type  text check (order_type is null or order_type in ('dine_in', 'takeaway', 'delivery')),
  is_active   boolean not null default true,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  constraint station_routes_one_target check (item_id is null or category_id is null),
  constraint station_routes_catch_all_needs_type
    check (item_id is not null or category_id is not null or order_type is not null)
);

create unique index station_routes_target_unique on public.station_routes (
  branch_id,
  coalesce(item_id, '00000000-0000-0000-0000-000000000000'::uuid),
  coalesce(category_id, '00000000-0000-0000-0000-000000000000'::uuid),
  coalesce(order_type, '')
);
create index station_routes_branch_idx on public.station_routes (branch_id, is_active);
create index station_routes_station_idx on public.station_routes (station_id);
create index station_routes_item_idx on public.station_routes (item_id) where item_id is not null;
create index station_routes_category_idx on public.station_routes (category_id) where category_id is not null;

create trigger station_routes_set_updated_at
  before update on public.station_routes
  for each row execute function public.set_updated_at();

-- The station, the dish and the category must belong to the branch and its business.
create or replace function public._station_routes_validate()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_business uuid := public.business_of_branch(new.branch_id);
begin
  if v_business is null then
    raise exception 'Branch not found';
  end if;
  if not exists (select 1 from public.kitchen_stations ks where ks.id = new.station_id and ks.branch_id = new.branch_id) then
    raise exception 'The station does not belong to this branch';
  end if;
  if new.item_id is not null
     and not exists (select 1 from public.menu_items mi where mi.id = new.item_id and mi.business_id = v_business) then
    raise exception 'Dish not found';
  end if;
  if new.category_id is not null
     and not exists (select 1 from public.menu_categories c where c.id = new.category_id and c.business_id = v_business) then
    raise exception 'Category not found';
  end if;
  return new;
end;
$$;

create trigger station_routes_validate
  before insert or update on public.station_routes
  for each row execute function public._station_routes_validate();

-- A category made at one station: whichever of the Phase 3 setting and a station_routes rule
-- (without an order type) was written last is the only one left, so the two never disagree.
create or replace function public._station_categories_clear_route()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  delete from public.station_routes r
   where r.branch_id = new.branch_id and r.category_id = new.category_id
     and r.item_id is null and r.order_type is null;
  return null;
end;
$$;

create trigger station_categories_clear_route
  after insert or update on public.station_categories
  for each row execute function public._station_categories_clear_route();

-- ----------------------------------------------------------------------------
-- Which station makes a line
-- ----------------------------------------------------------------------------
create or replace function public._resolve_station_detail(p_branch_id uuid, p_item_id uuid, p_order_type text)
returns jsonb
language sql
stable
security definer
set search_path = public
as $$
  with it as (
    select mi.id, mi.category_id, c.parent_id
      from public.menu_items mi
      left join public.menu_categories c on c.id = mi.category_id
     where mi.id = p_item_id
  ),
  cand as (
    select 1 as rank, 'dish_order_type'::text as kind, r.station_id, r.id as route_id, null::uuid as category_id, 'route'::text as source
      from it join public.station_routes r
        on r.branch_id = p_branch_id and r.is_active and r.item_id = it.id and r.order_type = p_order_type
    union all
    select 2, 'dish', r.station_id, r.id, null::uuid, 'route'
      from it join public.station_routes r
        on r.branch_id = p_branch_id and r.is_active and r.item_id = it.id and r.order_type is null
    union all
    select 3, 'category_order_type', r.station_id, r.id, r.category_id, 'route'
      from it join public.station_routes r
        on r.branch_id = p_branch_id and r.is_active and r.item_id is null
       and r.category_id = it.category_id and r.order_type = p_order_type
    union all
    select 4, 'category', r.station_id, r.id, r.category_id, 'route'
      from it join public.station_routes r
        on r.branch_id = p_branch_id and r.is_active and r.item_id is null
       and r.category_id = it.category_id and r.order_type is null
    union all
    select 5, 'category', sc.station_id, null::uuid, sc.category_id, 'category_setup'
      from it join public.station_categories sc
        on sc.branch_id = p_branch_id and sc.category_id = it.category_id
    union all
    select 6, 'parent_order_type', r.station_id, r.id, r.category_id, 'route'
      from it join public.station_routes r
        on r.branch_id = p_branch_id and r.is_active and r.item_id is null
       and r.category_id = it.parent_id and r.order_type = p_order_type
    union all
    select 7, 'parent', r.station_id, r.id, r.category_id, 'route'
      from it join public.station_routes r
        on r.branch_id = p_branch_id and r.is_active and r.item_id is null
       and r.category_id = it.parent_id and r.order_type is null
    union all
    select 8, 'parent', sc.station_id, null::uuid, sc.category_id, 'category_setup'
      from it join public.station_categories sc
        on sc.branch_id = p_branch_id and sc.category_id = it.parent_id
    union all
    select 9, 'catch_all', r.station_id, r.id, null::uuid, 'route'
      from public.station_routes r
     where r.branch_id = p_branch_id and r.is_active and r.item_id is null and r.category_id is null
       and r.order_type = p_order_type
    union all
    select 10, 'default', os.default_station_id, null::uuid, null::uuid, 'default'
      from public.order_settings os
     where os.branch_id = p_branch_id and os.default_station_id is not null
  )
  select coalesce(
    (select jsonb_build_object('station_id', ks.id, 'kind', c.kind, 'rank', c.rank,
                               'route_id', c.route_id, 'category_id', c.category_id, 'source', c.source)
       from cand c
       join public.kitchen_stations ks on ks.id = c.station_id and ks.is_active and ks.branch_id = p_branch_id
      order by c.rank
      limit 1),
    jsonb_build_object('station_id', null, 'kind', 'none', 'rank', 11,
                       'route_id', null, 'category_id', null, 'source', 'none'));
$$;

create or replace function public.resolve_station(p_branch_id uuid, p_item_id uuid, p_order_type text)
returns uuid
language sql
stable
security definer
set search_path = public
as $$
  select nullif(public._resolve_station_detail(p_branch_id, p_item_id, p_order_type) ->> 'station_id', '')::uuid;
$$;

-- The Phase 3 trigger, now through the rules. Same name, same trigger.
create or replace function public._order_items_set_station()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_branch uuid;
  v_type text;
begin
  if new.station_id is null and new.item_id is not null then
    select o.branch_id, o.order_type into v_branch, v_type from public.orders o where o.id = new.order_id;
    if v_branch is not null then
      new.station_id := public.resolve_station(v_branch, new.item_id, v_type);
    end if;
  end if;
  return new;
end;
$$;

-- ----------------------------------------------------------------------------
-- Routing screen: read
-- ----------------------------------------------------------------------------
create or replace function public.get_station_routing(p_branch_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_business uuid := public.business_of_branch(p_branch_id);
  v_default uuid;
begin
  if not public.can_use_kitchen_tools(p_branch_id) then
    return jsonb_build_object('error', 'not_allowed');
  end if;
  select os.default_station_id into v_default from public.order_settings os where os.branch_id = p_branch_id;

  return jsonb_build_object(
    'branch_id', p_branch_id,
    'default_station_id', v_default,
    'can_manage', public.can_manage_operations(v_business),
    'stations', (select coalesce(jsonb_agg(jsonb_build_object(
                   'id', ks.id, 'name_en', ks.name_en, 'name_bn', ks.name_bn, 'color', ks.color,
                   'sort_order', ks.sort_order, 'is_active', ks.is_active
                 ) order by ks.sort_order, ks.created_at), '[]'::jsonb)
                  from public.kitchen_stations ks where ks.branch_id = p_branch_id),
    'rules', (select coalesce(jsonb_agg(x.j order by x.rank, x.sort_name), '[]'::jsonb)
                from (
                  select (case when r.item_id is not null and r.order_type is not null then 1
                               when r.item_id is not null then 2
                               when r.category_id is not null and r.order_type is not null then 3
                               when r.category_id is not null then 4
                               else 5 end) as rank,
                         lower(coalesce(mi.name_en, mi.name_bn, c.name_en, c.name_bn, r.order_type, '')) as sort_name,
                         jsonb_build_object(
                           'id', r.id, 'source', 'route',
                           'station_id', r.station_id, 'station_name_en', ks.name_en, 'station_name_bn', ks.name_bn,
                           'station_color', ks.color, 'station_active', ks.is_active,
                           'item_id', r.item_id, 'item_name_en', mi.name_en, 'item_name_bn', mi.name_bn,
                           'category_id', r.category_id, 'category_name_en', c.name_en, 'category_name_bn', c.name_bn,
                           'order_type', r.order_type, 'is_active', r.is_active,
                           'kind', case when r.item_id is not null and r.order_type is not null then 'dish_order_type'
                                        when r.item_id is not null then 'dish'
                                        when r.category_id is not null and r.order_type is not null then 'category_order_type'
                                        when r.category_id is not null then 'category'
                                        else 'catch_all' end
                         ) as j
                    from public.station_routes r
                    join public.kitchen_stations ks on ks.id = r.station_id
                    left join public.menu_items mi on mi.id = r.item_id
                    left join public.menu_categories c on c.id = r.category_id
                   where r.branch_id = p_branch_id
                  union all
                  select 4, lower(coalesce(c.name_en, c.name_bn, '')),
                         jsonb_build_object(
                           'id', null, 'source', 'category_setup',
                           'station_id', sc.station_id, 'station_name_en', ks.name_en, 'station_name_bn', ks.name_bn,
                           'station_color', ks.color, 'station_active', ks.is_active,
                           'item_id', null, 'item_name_en', null, 'item_name_bn', null,
                           'category_id', sc.category_id, 'category_name_en', c.name_en, 'category_name_bn', c.name_bn,
                           'order_type', null, 'is_active', true, 'kind', 'category')
                    from public.station_categories sc
                    join public.kitchen_stations ks on ks.id = sc.station_id
                    join public.menu_categories c on c.id = sc.category_id
                   where sc.branch_id = p_branch_id and c.deleted_at is null
                ) x),
    'categories', (select coalesce(jsonb_agg(jsonb_build_object(
                     'id', c.id, 'parent_id', c.parent_id, 'name_en', c.name_en, 'name_bn', c.name_bn
                   ) order by c.sort_order, c.created_at), '[]'::jsonb)
                    from public.menu_categories c
                   where c.business_id = v_business and c.deleted_at is null),
    'items', (select coalesce(jsonb_agg(jsonb_build_object(
                'id', y.id, 'category_id', y.category_id, 'name_en', y.name_en, 'name_bn', y.name_bn
              ) order by y.sort_order, y.created_at), '[]'::jsonb)
               from (select mi.id, mi.category_id, mi.name_en, mi.name_bn, mi.sort_order, mi.created_at
                       from public.menu_items mi
                      where mi.business_id = v_business and mi.deleted_at is null
                      order by mi.sort_order, mi.created_at
                      limit 2000) y));
end;
$$;

-- ----------------------------------------------------------------------------
-- Routing screen: write
-- ----------------------------------------------------------------------------
create or replace function public._route_json(p_route_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = public
as $$
  select jsonb_build_object(
           'id', r.id, 'source', 'route', 'branch_id', r.branch_id,
           'station_id', r.station_id, 'station_name_en', ks.name_en, 'station_name_bn', ks.name_bn,
           'station_color', ks.color, 'station_active', ks.is_active,
           'item_id', r.item_id, 'item_name_en', mi.name_en, 'item_name_bn', mi.name_bn,
           'category_id', r.category_id, 'category_name_en', c.name_en, 'category_name_bn', c.name_bn,
           'order_type', r.order_type, 'is_active', r.is_active,
           'kind', case when r.item_id is not null and r.order_type is not null then 'dish_order_type'
                        when r.item_id is not null then 'dish'
                        when r.category_id is not null and r.order_type is not null then 'category_order_type'
                        when r.category_id is not null then 'category'
                        else 'catch_all' end)
    from public.station_routes r
    join public.kitchen_stations ks on ks.id = r.station_id
    left join public.menu_items mi on mi.id = r.item_id
    left join public.menu_categories c on c.id = r.category_id
   where r.id = p_route_id;
$$;

create or replace function public.save_station_route(
  p_branch_id uuid,
  p_station_id uuid,
  p_item_id uuid default null,
  p_category_id uuid default null,
  p_order_type text default null,
  p_is_active boolean default true,
  p_route_id uuid default null
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  v_business uuid := public.business_of_branch(p_branch_id);
  v_station public.kitchen_stations%rowtype;
  v_type text := nullif(btrim(coalesce(p_order_type, '')), '');
  v_old public.station_routes%rowtype;
  v_id uuid;
  v_what text;
begin
  if not public.can_manage_kitchen_tools(p_branch_id) then
    raise exception 'You do not have permission to change station routing';
  end if;
  if v_type is not null and v_type not in ('dine_in', 'takeaway', 'delivery') then
    raise exception 'Order type must be dine in, takeaway or delivery';
  end if;
  if p_item_id is not null and p_category_id is not null then
    raise exception 'A rule is for one dish or one category, not both';
  end if;
  if p_item_id is null and p_category_id is null and v_type is null then
    raise exception 'A catch-all rule needs an order type. Use the default station for every order type';
  end if;
  select * into v_station from public.kitchen_stations ks where ks.id = p_station_id and ks.branch_id = p_branch_id;
  if not found then
    raise exception 'Station not found';
  end if;
  if not v_station.is_active then
    raise exception 'This station is turned off. Turn it on before sending dishes to it';
  end if;
  if p_item_id is not null
     and not exists (select 1 from public.menu_items mi where mi.id = p_item_id and mi.business_id = v_business and mi.deleted_at is null) then
    raise exception 'Dish not found';
  end if;
  if p_category_id is not null
     and not exists (select 1 from public.menu_categories c where c.id = p_category_id and c.business_id = v_business and c.deleted_at is null) then
    raise exception 'Category not found';
  end if;

  if p_route_id is not null then
    select * into v_old from public.station_routes r where r.id = p_route_id and r.branch_id = p_branch_id;
    if not found then
      raise exception 'Rule not found';
    end if;
    -- Moving a rule onto the target of another rule replaces that one.
    delete from public.station_routes r
     where r.branch_id = p_branch_id and r.id <> p_route_id
       and r.item_id is not distinct from p_item_id and r.category_id is not distinct from p_category_id
       and r.order_type is not distinct from v_type;
    update public.station_routes
       set station_id = p_station_id, item_id = p_item_id, category_id = p_category_id,
           order_type = v_type, is_active = coalesce(p_is_active, true)
     where id = p_route_id;
    v_id := p_route_id;
  else
    select r.id into v_id from public.station_routes r
     where r.branch_id = p_branch_id and r.item_id is not distinct from p_item_id
       and r.category_id is not distinct from p_category_id and r.order_type is not distinct from v_type;
    if v_id is not null then
      update public.station_routes set station_id = p_station_id, is_active = coalesce(p_is_active, true) where id = v_id;
    else
      insert into public.station_routes (branch_id, station_id, item_id, category_id, order_type, is_active)
      values (p_branch_id, p_station_id, p_item_id, p_category_id, v_type, coalesce(p_is_active, true))
      returning id into v_id;
    end if;
  end if;

  -- A category rule for every order type replaces the Phase 3 setting of that category.
  if p_category_id is not null and v_type is null then
    delete from public.station_categories sc where sc.branch_id = p_branch_id and sc.category_id = p_category_id;
  end if;

  v_what := case when p_item_id is not null then 'a dish'
                 when p_category_id is not null then 'a category'
                 else 'all ' || replace(v_type, '_', ' ') || ' orders' end;
  perform public._log_activity(v_business, p_branch_id, 'kitchen.route', 'station_route', v_id,
    'Sent ' || v_what || ' to the station ' || coalesce(v_station.name_en, v_station.name_bn),
    jsonb_build_object('order_type', v_type));
  return public._route_json(v_id);
end;
$$;

create or replace function public.delete_station_route(p_route_id uuid)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  r public.station_routes%rowtype;
begin
  select * into r from public.station_routes where id = p_route_id;
  if not found then
    raise exception 'Rule not found';
  end if;
  if not public.can_manage_kitchen_tools(r.branch_id) then
    raise exception 'You do not have permission to change station routing';
  end if;
  delete from public.station_routes where id = r.id;
  perform public._log_activity(public.business_of_branch(r.branch_id), r.branch_id, 'kitchen.route_deleted',
    'station_route', r.id, 'Removed a station routing rule', '{}'::jsonb);
  return jsonb_build_object('deleted', true, 'id', r.id);
end;
$$;

create or replace function public.set_default_station(p_branch_id uuid, p_station_id uuid)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  v_business uuid := public.business_of_branch(p_branch_id);
  v_station public.kitchen_stations%rowtype;
begin
  if not public.can_manage_kitchen_tools(p_branch_id) then
    raise exception 'You do not have permission to change station routing';
  end if;
  if p_station_id is not null then
    select * into v_station from public.kitchen_stations ks where ks.id = p_station_id and ks.branch_id = p_branch_id;
    if not found then
      raise exception 'Station not found';
    end if;
    if not v_station.is_active then
      raise exception 'This station is turned off. Turn it on before making it the default';
    end if;
  end if;
  update public.order_settings set default_station_id = p_station_id where branch_id = p_branch_id;
  perform public._log_activity(v_business, p_branch_id, 'kitchen.default_station', 'station', p_station_id,
    case when p_station_id is null then 'Cleared the default station'
         else 'Set the default station to ' || coalesce(v_station.name_en, v_station.name_bn) end,
    '{}'::jsonb);
  return jsonb_build_object('default_station_id', p_station_id);
end;
$$;

-- Where does this dish go, and why.
create or replace function public.preview_station_route(p_branch_id uuid, p_item_id uuid, p_order_type text default null)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_business uuid := public.business_of_branch(p_branch_id);
  v_type text := nullif(btrim(coalesce(p_order_type, '')), '');
  it record;
  d jsonb;
  ks public.kitchen_stations%rowtype;
  mc public.menu_categories%rowtype;
begin
  if not public.can_use_kitchen_tools(p_branch_id) then
    return jsonb_build_object('error', 'not_allowed');
  end if;
  if v_type is not null and v_type not in ('dine_in', 'takeaway', 'delivery') then
    return jsonb_build_object('error', 'invalid_order_type');
  end if;
  select mi.id, mi.name_en, mi.name_bn, mi.category_id, c.name_en as category_name_en, c.name_bn as category_name_bn,
         c.parent_id, pc.name_en as parent_name_en, pc.name_bn as parent_name_bn
    into it
    from public.menu_items mi
    left join public.menu_categories c on c.id = mi.category_id
    left join public.menu_categories pc on pc.id = c.parent_id
   where mi.id = p_item_id and mi.business_id = v_business and mi.deleted_at is null;
  if not found then
    return jsonb_build_object('error', 'item_not_found');
  end if;
  d := public._resolve_station_detail(p_branch_id, p_item_id, v_type);
  select * into ks from public.kitchen_stations where id = nullif(d ->> 'station_id', '')::uuid;
  select * into mc from public.menu_categories where id = nullif(d ->> 'category_id', '')::uuid;
  return jsonb_build_object(
    'item', jsonb_build_object('id', it.id, 'name_en', it.name_en, 'name_bn', it.name_bn,
                               'category_id', it.category_id, 'category_name_en', it.category_name_en,
                               'category_name_bn', it.category_name_bn, 'parent_id', it.parent_id,
                               'parent_name_en', it.parent_name_en, 'parent_name_bn', it.parent_name_bn),
    'order_type', v_type,
    'station', case when ks.id is null then null
                    else jsonb_build_object('id', ks.id, 'name_en', ks.name_en, 'name_bn', ks.name_bn, 'color', ks.color) end,
    'kind', d ->> 'kind',
    'source', d ->> 'source',
    'route_id', d -> 'route_id',
    'matched_category_id', d -> 'category_id',
    'matched_category_name_en', mc.name_en,
    'matched_category_name_bn', mc.name_bn);
end;
$$;

-- Lines of open orders that have not been started follow the rules as they are now.
create or replace function public.reroute_open_orders(p_branch_id uuid)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  v_business uuid := public.business_of_branch(p_branch_id);
  v_checked int;
  v_changed int;
begin
  if not public.can_manage_kitchen_tools(p_branch_id) then
    raise exception 'You do not have permission to change station routing';
  end if;
  select count(*) into v_checked
    from public.order_items oi join public.orders o on o.id = oi.order_id
   where o.branch_id = p_branch_id and o.status in ('confirmed', 'preparing')
     and oi.item_status = 'pending' and not oi.is_voided and oi.item_id is not null;
  with changed as (
    update public.order_items oi
       set station_id = public.resolve_station(p_branch_id, oi.item_id, o.order_type)
      from public.orders o
     where o.id = oi.order_id and o.branch_id = p_branch_id and o.status in ('confirmed', 'preparing')
       and oi.item_status = 'pending' and not oi.is_voided and oi.item_id is not null
       and oi.station_id is distinct from public.resolve_station(p_branch_id, oi.item_id, o.order_type)
    returning oi.id
  )
  select count(*) into v_changed from changed;
  perform public._log_activity(v_business, p_branch_id, 'kitchen.reroute', 'branch', p_branch_id,
    'Applied station routing to open orders (' || v_changed || ' lines changed)',
    jsonb_build_object('changed', v_changed, 'checked', v_checked));
  return jsonb_build_object('changed', v_changed, 'checked', v_checked);
end;
$$;

-- =============================================================================
-- Printers
-- =============================================================================
create or replace function public._is_valid_printer_host(p_host text)
returns boolean
language sql
immutable
as $$
  select p_host is not null
     and char_length(p_host) between 1 and 253
     and p_host ~ '^[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?)*$'
     and (p_host !~ '^[0-9.]+$'
          or p_host ~ '^((25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])\.){3}(25[0-5]|2[0-4][0-9]|1[0-9]{2}|[1-9]?[0-9])$');
$$;

create table public.printers (
  id             uuid primary key default gen_random_uuid(),
  business_id    uuid not null references public.businesses (id) on delete cascade,
  branch_id      uuid not null references public.branches (id) on delete cascade,
  name           text not null check (char_length(btrim(name)) between 1 and 60),
  kind           text not null check (kind in ('receipt', 'kitchen', 'bar', 'label')),
  connection     text not null check (connection in ('network', 'bluetooth', 'usb', 'browser')),
  host           text,
  port           integer not null default 9100 check (port between 1 and 65535),
  bt_address     text check (bt_address is null or bt_address ~ '^([0-9A-F]{2}:){5}[0-9A-F]{2}$'),
  paper_width_mm smallint not null default 80 check (paper_width_mm in (58, 80)),
  -- Bangla needs raster printing, so the picture mode is the default.
  render_mode    text not null default 'image' check (render_mode in ('image', 'text')),
  copies         smallint not null default 1 check (copies between 1 and 5),
  cut_paper      boolean not null default true,
  open_drawer    boolean not null default false,
  -- A kitchen printer with a station prints only the lines of that station.
  station_id     uuid references public.kitchen_stations (id) on delete set null,
  auto_events    text[] not null default '{}'::text[]
                   check (auto_events <@ array['accepted', 'ready', 'completed', 'payment']::text[]),
  is_active      boolean not null default true,
  last_status    text not null default 'unknown' check (last_status in ('unknown', 'ok', 'failed')),
  last_checked_at timestamptz,
  last_error     text check (last_error is null or char_length(last_error) <= 300),
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now(),
  constraint printers_network_needs_host check (connection <> 'network' or public._is_valid_printer_host(host)),
  constraint printers_bluetooth_needs_address check (connection <> 'bluetooth' or bt_address is not null),
  constraint printers_station_kinds check (station_id is null or kind in ('kitchen', 'bar', 'label')),
  constraint printers_receipt_events check (kind <> 'receipt' or auto_events <@ array['completed', 'payment']::text[]),
  constraint printers_browser_manual check (connection <> 'browser' or auto_events = '{}'::text[])
);

create unique index printers_name_unique on public.printers (branch_id, lower(btrim(name)));
create index printers_branch_idx on public.printers (branch_id, is_active);

create trigger printers_set_updated_at
  before update on public.printers
  for each row execute function public.set_updated_at();

create or replace function public._printers_validate()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  new.business_id := public.business_of_branch(new.branch_id);
  if new.business_id is null then
    raise exception 'Branch not found';
  end if;
  if new.station_id is not null
     and not exists (select 1 from public.kitchen_stations ks where ks.id = new.station_id and ks.branch_id = new.branch_id) then
    raise exception 'The station does not belong to this branch';
  end if;
  return new;
end;
$$;

create trigger printers_validate
  before insert or update on public.printers
  for each row execute function public._printers_validate();

-- ----------------------------------------------------------------------------
-- print_jobs
-- ----------------------------------------------------------------------------
create table public.print_jobs (
  id             uuid primary key default gen_random_uuid(),
  business_id    uuid not null references public.businesses (id) on delete cascade,
  branch_id      uuid not null references public.branches (id) on delete cascade,
  printer_id     uuid not null references public.printers (id) on delete cascade,
  order_id       uuid references public.orders (id) on delete set null,
  kind           text not null check (kind in ('kitchen_ticket', 'receipt', 'test')),
  -- Set only for jobs the system created by itself: one job per order, printer and event.
  auto_event     text check (auto_event is null or auto_event in ('accepted', 'ready', 'completed', 'payment')),
  status         text not null default 'pending' check (status in ('pending', 'printing', 'done', 'failed', 'cancelled')),
  attempts       smallint not null default 0 check (attempts >= 0),
  max_attempts   smallint not null default 3 check (max_attempts between 1 and 10),
  last_error     text check (last_error is null or char_length(last_error) <= 300),
  payload        jsonb not null default '{}'::jsonb check (jsonb_typeof(payload) = 'object'),
  next_attempt_at timestamptz not null default now(),
  locked_at      timestamptz,
  created_at     timestamptz not null default now(),
  printed_at     timestamptz,
  requested_by   uuid references auth.users (id) on delete set null,
  constraint print_jobs_auto_once unique (order_id, printer_id, auto_event)
);

create index print_jobs_claim_idx on public.print_jobs (branch_id, status, next_attempt_at);
create index print_jobs_printer_idx on public.print_jobs (printer_id, created_at desc);
create index print_jobs_branch_created_idx on public.print_jobs (branch_id, created_at desc);
create index print_jobs_order_idx on public.print_jobs (order_id) where order_id is not null;

-- ----------------------------------------------------------------------------
-- Row level security: members read, only the functions below write
-- ----------------------------------------------------------------------------
alter table public.station_routes enable row level security;
alter table public.printers       enable row level security;
alter table public.print_jobs     enable row level security;

create policy station_routes_select on public.station_routes
  for select to authenticated
  using (public.can_use_kitchen_tools(branch_id));

create policy printers_select on public.printers
  for select to authenticated
  using (public.can_use_kitchen_tools(branch_id));

create policy print_jobs_select on public.print_jobs
  for select to authenticated
  using (public.can_use_kitchen_tools(branch_id));

revoke all on public.station_routes, public.printers, public.print_jobs from anon;
revoke insert, update, delete, truncate on public.station_routes, public.printers, public.print_jobs from authenticated;

do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    alter publication supabase_realtime add table public.print_jobs;
  end if;
exception when duplicate_object then
  null;
end;
$$;

-- ----------------------------------------------------------------------------
-- JSON shapes
-- ----------------------------------------------------------------------------
create or replace function public._printer_json(p_printer_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = public
as $$
  select jsonb_build_object(
           'id', p.id, 'branch_id', p.branch_id, 'name', p.name, 'kind', p.kind, 'connection', p.connection,
           'host', p.host, 'port', p.port, 'bt_address', p.bt_address, 'paper_width_mm', p.paper_width_mm,
           'render_mode', p.render_mode, 'copies', p.copies, 'cut_paper', p.cut_paper, 'open_drawer', p.open_drawer,
           'station_id', p.station_id, 'station_name_en', ks.name_en, 'station_name_bn', ks.name_bn,
           'auto_events', to_jsonb(p.auto_events), 'is_active', p.is_active,
           'last_status', p.last_status, 'last_checked_at', p.last_checked_at, 'last_error', p.last_error,
           'created_at', p.created_at, 'updated_at', p.updated_at)
    from public.printers p
    left join public.kitchen_stations ks on ks.id = p.station_id
   where p.id = p_printer_id;
$$;

create or replace function public._print_job_json(p_job_id uuid, p_with_payload boolean default false)
returns jsonb
language sql
stable
security definer
set search_path = public
as $$
  select jsonb_build_object(
           'id', j.id, 'printer_id', j.printer_id, 'printer_name', p.name, 'printer_kind', p.kind,
           'printer_connection', p.connection, 'order_id', j.order_id, 'order_no', o.order_no,
           'table_name', o.table_name, 'order_type', o.order_type,
           'kind', j.kind, 'auto_event', j.auto_event, 'status', j.status,
           'attempts', j.attempts, 'max_attempts', j.max_attempts, 'last_error', j.last_error,
           'next_attempt_at', j.next_attempt_at, 'created_at', j.created_at, 'printed_at', j.printed_at,
           'requested_by', j.requested_by, 'requested_by_name', pr.full_name,
           'line_count', case when jsonb_typeof(j.payload -> 'items') = 'array' then jsonb_array_length(j.payload -> 'items') else null end,
           'station_name', j.payload ->> 'station_name')
         || case when p_with_payload then jsonb_build_object('payload', j.payload) else '{}'::jsonb end
    from public.print_jobs j
    join public.printers p on p.id = j.printer_id
    left join public.orders o on o.id = j.order_id
    left join public.profiles pr on pr.id = j.requested_by
   where j.id = p_job_id;
$$;

-- ----------------------------------------------------------------------------
-- What a kitchen ticket holds: a snapshot, so the print does not depend on later edits
-- ----------------------------------------------------------------------------
create or replace function public._kitchen_payload(p_order_id uuid, p_station_id uuid, p_event text)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  o public.orders%rowtype;
  v_items jsonb;
  v_station text;
begin
  select * into o from public.orders where id = p_order_id;
  if not found then
    return null;
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
           'line_no', i.line_no, 'name_en', i.name_en, 'name_bn', i.name_bn, 'quantity', i.quantity,
           'options', case when jsonb_typeof(i.options) = 'array'
                           then (select coalesce(jsonb_agg(jsonb_build_object('name_en', x ->> 'name_en', 'name_bn', x ->> 'name_bn')), '[]'::jsonb)
                                   from jsonb_array_elements(i.options) x)
                           else '[]'::jsonb end,
           'note', i.note, 'is_addition', i.is_addition,
           'station_name', coalesce(nullif(btrim(ks.name_en), ''), nullif(btrim(ks.name_bn), ''))
         ) order by i.line_no), '[]'::jsonb)
    into v_items
    from public.order_items i
    left join public.kitchen_stations ks on ks.id = i.station_id
   where i.order_id = o.id and not i.is_voided
     and (p_station_id is null or i.station_id = p_station_id);
  if jsonb_array_length(v_items) = 0 then
    return null;
  end if;
  select coalesce(nullif(btrim(ks.name_en), ''), nullif(btrim(ks.name_bn), '')) into v_station
    from public.kitchen_stations ks where ks.id = p_station_id;
  return jsonb_build_object(
    'version', 1, 'event', p_event, 'order_id', o.id, 'order_no', o.order_no, 'order_type', o.order_type,
    'table_name', o.table_name, 'customer', o.customer_name, 'note', o.note, 'priority', o.priority,
    'placed_at', o.placed_at, 'scheduled_for', o.scheduled_for,
    'station_id', p_station_id, 'station_name', v_station, 'items', v_items);
end;
$$;

-- ----------------------------------------------------------------------------
-- Automatic printing
-- ----------------------------------------------------------------------------
create or replace function public._enqueue_event_prints(p_order_id uuid, p_event text)
returns integer
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  o public.orders%rowtype;
  pr public.printers%rowtype;
  v_payload jsonb;
  v_n int := 0;
  v_rows int;
begin
  select * into o from public.orders where id = p_order_id;
  if not found then
    return 0;
  end if;
  for pr in
    select * from public.printers p
     where p.branch_id = o.branch_id and p.is_active and p.connection <> 'browser' and p_event = any (p.auto_events)
     order by p.created_at, p.id
  loop
    if pr.kind = 'receipt' then
      if p_event not in ('completed', 'payment') then
        continue;
      end if;
      insert into public.print_jobs (business_id, branch_id, printer_id, order_id, kind, auto_event, payload)
      values (o.business_id, o.branch_id, pr.id, o.id, 'receipt', p_event, jsonb_build_object('order_id', o.id))
      on conflict (order_id, printer_id, auto_event) do nothing;
    else
      v_payload := public._kitchen_payload(o.id, pr.station_id, p_event);
      if v_payload is null then
        continue;
      end if;
      insert into public.print_jobs (business_id, branch_id, printer_id, order_id, kind, auto_event, payload)
      values (o.business_id, o.branch_id, pr.id, o.id, 'kitchen_ticket', p_event, v_payload)
      on conflict (order_id, printer_id, auto_event) do nothing;
    end if;
    get diagnostics v_rows = row_count;
    v_n := v_n + v_rows;
  end loop;
  return v_n;
end;
$$;

-- Deferred to the end of the transaction: an order that starts as accepted is inserted
-- first and its lines after it, and the ticket needs the lines.
create or replace function public._orders_enqueue_prints()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_event text;
begin
  if tg_op = 'UPDATE' and new.status is not distinct from old.status then
    return null;
  end if;
  v_event := case new.status when 'confirmed' then 'accepted' when 'ready' then 'ready'
                             when 'completed' then 'completed' else null end;
  if v_event is not null then
    begin
      perform public._enqueue_event_prints(new.id, v_event);
    exception when others then
      -- A printing problem must never stop an order from moving.
      raise warning 'Printing was not queued for order %: %', new.id, sqlerrm;
    end;
  end if;
  return null;
end;
$$;

create constraint trigger orders_enqueue_prints
  after insert or update of status on public.orders
  deferrable initially deferred
  for each row execute function public._orders_enqueue_prints();

create or replace function public._payments_enqueue_prints()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.kind = 'payment' and new.status = 'succeeded'
     and (tg_op = 'INSERT' or old.status is distinct from 'succeeded') then
    begin
      perform public._enqueue_event_prints(new.order_id, 'payment');
    exception when others then
      raise warning 'Printing was not queued for payment %: %', new.id, sqlerrm;
    end;
  end if;
  return null;
end;
$$;

create trigger payments_enqueue_prints
  after insert or update of status on public.payments
  for each row execute function public._payments_enqueue_prints();

-- Old finished jobs are removed when someone prints by hand.
create or replace function public._prune_print_jobs(p_branch_id uuid)
returns void
language sql
volatile
security definer
set search_path = public
as $$
  delete from public.print_jobs
   where id in (select j.id from public.print_jobs j
                 where j.branch_id = p_branch_id and j.status in ('done', 'failed', 'cancelled')
                   and j.created_at < now() - interval '30 days'
                 limit 500);
$$;

-- ----------------------------------------------------------------------------
-- Printers: read
-- ----------------------------------------------------------------------------
create or replace function public.list_printers(p_branch_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_business uuid := public.business_of_branch(p_branch_id);
begin
  if not public.can_use_kitchen_tools(p_branch_id) then
    return jsonb_build_object('error', 'not_allowed');
  end if;
  return jsonb_build_object(
    'branch_id', p_branch_id,
    'can_manage', public.can_manage_operations(v_business),
    'printers', (select coalesce(jsonb_agg(public._printer_json(p.id)
                          || jsonb_build_object(
                               'waiting_jobs', (select count(*) from public.print_jobs j where j.printer_id = p.id and j.status in ('pending', 'printing')),
                               'failed_jobs', (select count(*) from public.print_jobs j where j.printer_id = p.id and j.status = 'failed'
                                                  and j.created_at > now() - interval '7 days'))
                          order by p.created_at, p.id), '[]'::jsonb)
                   from public.printers p where p.branch_id = p_branch_id),
    'stations', (select coalesce(jsonb_agg(jsonb_build_object(
                   'id', ks.id, 'name_en', ks.name_en, 'name_bn', ks.name_bn, 'color', ks.color, 'is_active', ks.is_active
                 ) order by ks.sort_order, ks.created_at), '[]'::jsonb)
                  from public.kitchen_stations ks where ks.branch_id = p_branch_id));
end;
$$;

-- ----------------------------------------------------------------------------
-- Printers: write
-- ----------------------------------------------------------------------------
create or replace function public.save_printer(
  p_branch_id uuid,
  p_name text,
  p_kind text,
  p_connection text,
  p_id uuid default null,
  p_host text default null,
  p_port int default 9100,
  p_bt_address text default null,
  p_paper_width_mm int default 80,
  p_render_mode text default 'image',
  p_copies int default 1,
  p_cut_paper boolean default true,
  p_open_drawer boolean default false,
  p_station_id uuid default null,
  p_auto_events text[] default '{}'::text[],
  p_is_active boolean default true
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  v_business uuid := public.business_of_branch(p_branch_id);
  v_name text := btrim(coalesce(p_name, ''));
  v_host text := nullif(btrim(coalesce(p_host, '')), '');
  v_bt text := nullif(upper(replace(btrim(coalesce(p_bt_address, '')), '-', ':')), '');
  v_port int := coalesce(p_port, 9100);
  v_events text[];
  v_old public.printers%rowtype;
  v_id uuid;
begin
  if not public.can_manage_kitchen_tools(p_branch_id) then
    raise exception 'You do not have permission to manage printers';
  end if;
  if char_length(v_name) not between 1 and 60 then
    raise exception 'Give the printer a name of up to 60 characters';
  end if;
  if p_kind is null or p_kind not in ('receipt', 'kitchen', 'bar', 'label') then
    raise exception 'Printer type must be receipt, kitchen, bar or label';
  end if;
  if p_connection is null or p_connection not in ('network', 'bluetooth', 'usb', 'browser') then
    raise exception 'Connection must be network, bluetooth, usb or browser';
  end if;
  if p_connection = 'network' then
    if v_host is null then
      raise exception 'Enter the printer address, for example 192.168.1.50';
    end if;
    if not public._is_valid_printer_host(v_host) then
      raise exception 'The printer address must be a host name or an IPv4 address without http:// or a path';
    end if;
    if v_port not between 1 and 65535 then
      raise exception 'The port must be between 1 and 65535';
    end if;
  else
    v_host := null;
    v_port := 9100;
  end if;
  if p_connection = 'bluetooth' then
    if v_bt is null then
      raise exception 'Enter the Bluetooth address of the printer';
    end if;
    if v_bt !~ '^([0-9A-F]{2}:){5}[0-9A-F]{2}$' then
      raise exception 'The Bluetooth address looks like 66:32:AB:12:34:56';
    end if;
  else
    v_bt := null;
  end if;
  if coalesce(p_paper_width_mm, 0) not in (58, 80) then
    raise exception 'Paper width must be 58 or 80 mm';
  end if;
  if p_render_mode is null or p_render_mode not in ('image', 'text') then
    raise exception 'Print mode must be image or text';
  end if;
  if coalesce(p_copies, 0) not between 1 and 5 then
    raise exception 'Copies must be between 1 and 5';
  end if;
  select coalesce(array_agg(e order by array_position(array['accepted', 'ready', 'completed', 'payment'], e)), '{}'::text[])
    into v_events
    from (select distinct x as e from unnest(coalesce(p_auto_events, '{}'::text[])) x) s;
  if exists (select 1 from unnest(v_events) e where e is null or e not in ('accepted', 'ready', 'completed', 'payment')) then
    raise exception 'Automatic printing events are accepted, ready, completed and payment';
  end if;
  if p_connection = 'browser' and cardinality(v_events) > 0 then
    raise exception 'A printer that uses the browser print dialog cannot print by itself. Turn off automatic printing for it';
  end if;
  if p_kind = 'receipt' and exists (select 1 from unnest(v_events) e where e not in ('completed', 'payment')) then
    raise exception 'A receipt printer can print automatically when an order is completed or paid';
  end if;
  if p_station_id is not null then
    if p_kind = 'receipt' then
      raise exception 'Only kitchen, bar and label printers can be tied to a station';
    end if;
    if not exists (select 1 from public.kitchen_stations ks where ks.id = p_station_id and ks.branch_id = p_branch_id) then
      raise exception 'Station not found';
    end if;
  end if;

  begin
    if p_id is not null then
      select * into v_old from public.printers p where p.id = p_id and p.branch_id = p_branch_id;
      if not found then
        raise exception 'Printer not found';
      end if;
      update public.printers set
        name = v_name, kind = p_kind, connection = p_connection, host = v_host, port = v_port,
        bt_address = v_bt, paper_width_mm = p_paper_width_mm, render_mode = p_render_mode, copies = p_copies,
        cut_paper = coalesce(p_cut_paper, true), open_drawer = coalesce(p_open_drawer, false),
        station_id = p_station_id, auto_events = v_events, is_active = coalesce(p_is_active, true),
        -- A different address means the old test result no longer counts.
        last_status = case when v_old.connection is distinct from p_connection or v_old.host is distinct from v_host
                                or v_old.port is distinct from v_port or v_old.bt_address is distinct from v_bt
                           then 'unknown' else v_old.last_status end,
        last_checked_at = case when v_old.connection is distinct from p_connection or v_old.host is distinct from v_host
                                    or v_old.port is distinct from v_port or v_old.bt_address is distinct from v_bt
                               then null else v_old.last_checked_at end,
        last_error = case when v_old.connection is distinct from p_connection or v_old.host is distinct from v_host
                               or v_old.port is distinct from v_port or v_old.bt_address is distinct from v_bt
                          then null else v_old.last_error end
       where id = p_id;
      v_id := p_id;
    else
      if (select count(*) from public.printers p where p.branch_id = p_branch_id) >= 20 then
        raise exception 'A branch can have up to 20 printers';
      end if;
      insert into public.printers (business_id, branch_id, name, kind, connection, host, port, bt_address,
                                   paper_width_mm, render_mode, copies, cut_paper, open_drawer, station_id,
                                   auto_events, is_active)
      values (v_business, p_branch_id, v_name, p_kind, p_connection, v_host, v_port, v_bt,
              p_paper_width_mm, p_render_mode, p_copies, coalesce(p_cut_paper, true), coalesce(p_open_drawer, false),
              p_station_id, v_events, coalesce(p_is_active, true))
      returning id into v_id;
    end if;
  exception when unique_violation then
    raise exception 'A printer named % already exists in this branch', v_name;
  end;

  perform public._log_activity(v_business, p_branch_id, 'printer.save', 'printer', v_id,
    (case when p_id is null then 'Added the printer ' else 'Changed the printer ' end) || v_name,
    jsonb_build_object('kind', p_kind, 'connection', p_connection));
  return public._printer_json(v_id);
end;
$$;

create or replace function public.delete_printer(p_printer_id uuid)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  p public.printers%rowtype;
begin
  select * into p from public.printers where id = p_printer_id;
  if not found then
    raise exception 'Printer not found';
  end if;
  if not public.can_manage_kitchen_tools(p.branch_id) then
    raise exception 'You do not have permission to manage printers';
  end if;
  delete from public.printers where id = p.id;
  perform public._log_activity(p.business_id, p.branch_id, 'printer.delete', 'printer', p.id,
    'Removed the printer ' || p.name, '{}'::jsonb);
  return jsonb_build_object('deleted', true, 'id', p.id);
end;
$$;

create or replace function public.set_printer_active(p_printer_id uuid, p_active boolean)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  p public.printers%rowtype;
begin
  select * into p from public.printers where id = p_printer_id;
  if not found then
    raise exception 'Printer not found';
  end if;
  if not public.can_manage_kitchen_tools(p.branch_id) then
    raise exception 'You do not have permission to manage printers';
  end if;
  update public.printers set is_active = coalesce(p_active, false) where id = p.id;
  if not coalesce(p_active, false) then
    update public.print_jobs
       set status = 'cancelled', last_error = 'The printer was turned off', locked_at = null
     where printer_id = p.id and status in ('pending', 'printing');
  end if;
  perform public._log_activity(p.business_id, p.branch_id, 'printer.active', 'printer', p.id,
    (case when coalesce(p_active, false) then 'Turned on the printer ' else 'Turned off the printer ' end) || p.name,
    '{}'::jsonb);
  return public._printer_json(p.id);
end;
$$;

-- The result of "Test connection", measured by the device that tried to reach the printer.
create or replace function public.report_printer_check(p_printer_id uuid, p_ok boolean, p_error text default null)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  p public.printers%rowtype;
begin
  select * into p from public.printers where id = p_printer_id;
  if not found then
    raise exception 'Printer not found';
  end if;
  if not public.can_use_kitchen_tools(p.branch_id) then
    raise exception 'You do not have permission to manage print jobs';
  end if;
  update public.printers
     set last_status = case when coalesce(p_ok, false) then 'ok' else 'failed' end,
         last_checked_at = now(),
         last_error = case when coalesce(p_ok, false) then null
                           else left(coalesce(nullif(btrim(p_error), ''), 'The printer did not respond'), 300) end
   where id = p.id;
  return public._printer_json(p.id);
end;
$$;

-- ----------------------------------------------------------------------------
-- Print queue: enqueue
-- ----------------------------------------------------------------------------
create or replace function public.enqueue_print(p_order_id uuid, p_printer_id uuid, p_kind text default null)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  p public.printers%rowtype;
  o public.orders%rowtype;
  v_kind text;
  v_payload jsonb;
  v_id uuid;
begin
  select * into p from public.printers where id = p_printer_id;
  if not found then
    raise exception 'Printer not found';
  end if;
  if not public.can_use_kitchen_tools(p.branch_id) then
    raise exception 'You do not have permission to print';
  end if;
  select * into o from public.orders where id = p_order_id;
  if not found or o.branch_id <> p.branch_id then
    raise exception 'Order not found';
  end if;
  v_kind := coalesce(nullif(btrim(coalesce(p_kind, '')), ''), case when p.kind = 'receipt' then 'receipt' else 'kitchen_ticket' end);
  if v_kind not in ('kitchen_ticket', 'receipt') then
    raise exception 'Choose kitchen ticket or receipt';
  end if;
  if not p.is_active then
    raise exception 'Turn the printer on before printing to it';
  end if;
  if p.connection = 'browser' then
    raise exception 'This printer uses the browser print dialog. Print from the order screen instead';
  end if;
  if (select count(*) from public.print_jobs j where j.printer_id = p.id and j.status in ('pending', 'printing')) >= 100 then
    raise exception 'This printer already has 100 jobs waiting. Clear its queue first';
  end if;
  if v_kind = 'kitchen_ticket' then
    if o.status in ('cancelled', 'rejected') then
      raise exception 'This order was cancelled, so there is nothing to make';
    end if;
    v_payload := public._kitchen_payload(o.id, p.station_id, 'manual');
    if v_payload is null then
      raise exception 'This order has no dishes for the station of this printer';
    end if;
  else
    v_payload := jsonb_build_object('order_id', o.id);
  end if;
  insert into public.print_jobs (business_id, branch_id, printer_id, order_id, kind, payload, requested_by)
  values (p.business_id, p.branch_id, p.id, o.id, v_kind, v_payload, auth.uid())
  returning id into v_id;
  perform public._prune_print_jobs(p.branch_id);
  perform public._log_activity(p.business_id, p.branch_id, 'print.enqueue', 'order', o.id,
    'Sent order ' || o.order_no || ' to the printer ' || p.name, jsonb_build_object('kind', v_kind));
  return public._print_job_json(v_id);
end;
$$;

create or replace function public.enqueue_test_print(p_printer_id uuid)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  p public.printers%rowtype;
  v_id uuid;
begin
  select * into p from public.printers where id = p_printer_id;
  if not found then
    raise exception 'Printer not found';
  end if;
  if not public.can_use_kitchen_tools(p.branch_id) then
    raise exception 'You do not have permission to print';
  end if;
  if not p.is_active then
    raise exception 'Turn the printer on before testing it';
  end if;
  if p.connection = 'browser' then
    raise exception 'A printer that uses the browser print dialog is tested from the print dialog';
  end if;
  if (select count(*) from public.print_jobs j where j.printer_id = p.id and j.status in ('pending', 'printing')) >= 100 then
    raise exception 'This printer already has 100 jobs waiting. Clear its queue first';
  end if;
  insert into public.print_jobs (business_id, branch_id, printer_id, kind, payload, requested_by)
  values (p.business_id, p.branch_id, p.id, 'test',
          jsonb_build_object('printer_name', p.name, 'printer_kind', p.kind, 'connection', p.connection,
                             'paper_width_mm', p.paper_width_mm, 'render_mode', p.render_mode,
                             'requested_at', now()),
          auth.uid())
  returning id into v_id;
  perform public._prune_print_jobs(p.branch_id);
  return public._print_job_json(v_id);
end;
$$;

-- ----------------------------------------------------------------------------
-- Print queue: the device that prints
-- ----------------------------------------------------------------------------
-- Takes up to p_limit jobs that are due. A job whose device vanished (printing for more than
-- two minutes) is taken again, until it has used all its attempts. p_connections lets a device
-- say what it can reach; the Dart agent asks for network printers only.
create or replace function public.claim_print_jobs(
  p_branch_id uuid,
  p_limit int default 10,
  p_connections text[] default array['network', 'bluetooth', 'usb']::text[]
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  v_limit int := least(greatest(coalesce(p_limit, 10), 1), 20);
  v_jobs jsonb;
  v_ids uuid[];
begin
  if not public.can_use_kitchen_tools(p_branch_id) then
    raise exception 'You do not have permission to print';
  end if;
  -- Jobs that ran out of attempts while a device was holding them, and jobs nobody could print for a day.
  update public.print_jobs
     set status = 'failed', locked_at = null,
         last_error = coalesce(last_error, 'The device stopped before the printer answered')
   where branch_id = p_branch_id and status = 'printing' and locked_at < now() - interval '2 minutes'
     and attempts >= max_attempts;
  update public.print_jobs
     set status = 'failed', last_error = 'No device printed this job within a day'
   where branch_id = p_branch_id and status = 'pending' and created_at < now() - interval '1 day';

  with picked as (
    select j.id
      from public.print_jobs j
      join public.printers p on p.id = j.printer_id
     where j.branch_id = p_branch_id and p.is_active and p.connection = any (coalesce(p_connections, '{}'::text[]))
       and ((j.status = 'pending' and j.next_attempt_at <= now())
            or (j.status = 'printing' and j.locked_at < now() - interval '2 minutes' and j.attempts < j.max_attempts))
     order by j.next_attempt_at, j.created_at, j.id
     limit v_limit
     for update of j skip locked
  ), claimed as (
    update public.print_jobs j
       set status = 'printing', locked_at = now(), attempts = j.attempts + 1
      from picked
     where j.id = picked.id
    returning j.id
  )
  select coalesce(array_agg(c.id), '{}'::uuid[]) into v_ids from claimed c;

  -- A separate statement, so the answer shows the jobs as they are after the claim.
  select coalesce(jsonb_agg(
           public._print_job_json(x.id, true) || jsonb_build_object('printer', public._printer_json(x.printer_id))
           order by x.created_at, x.id), '[]'::jsonb)
    into v_jobs
    from public.print_jobs x
   where x.id = any (v_ids);
  return jsonb_build_object('jobs', v_jobs, 'server_time', now());
end;
$$;

create or replace function public.complete_print_job(p_job_id uuid, p_ok boolean, p_error text default null)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  j public.print_jobs%rowtype;
  v_error text := left(coalesce(nullif(btrim(coalesce(p_error, '')), ''), 'The printer did not respond'), 300);
begin
  select * into j from public.print_jobs where id = p_job_id for update;
  if not found then
    raise exception 'Print job not found';
  end if;
  if not public.can_use_kitchen_tools(j.branch_id) then
    raise exception 'You do not have permission to manage print jobs';
  end if;
  -- A late answer for a job that was cancelled or taken by another device changes nothing.
  if j.status <> 'printing' then
    return jsonb_build_object('ok', false, 'ignored', true, 'job', public._print_job_json(j.id));
  end if;
  if coalesce(p_ok, false) then
    update public.print_jobs set status = 'done', printed_at = now(), locked_at = null, last_error = null where id = j.id;
    update public.printers set last_status = 'ok', last_checked_at = now(), last_error = null where id = j.printer_id;
  elsif j.attempts >= j.max_attempts then
    update public.print_jobs set status = 'failed', locked_at = null, last_error = v_error where id = j.id;
    update public.printers set last_status = 'failed', last_checked_at = now(), last_error = v_error where id = j.printer_id;
  else
    update public.print_jobs
       set status = 'pending', locked_at = null, last_error = v_error,
           next_attempt_at = now() + case when j.attempts <= 1 then interval '30 seconds' else interval '2 minutes' end
     where id = j.id;
    update public.printers set last_status = 'failed', last_checked_at = now(), last_error = v_error where id = j.printer_id;
  end if;
  return jsonb_build_object('ok', true, 'ignored', false, 'job', public._print_job_json(j.id));
end;
$$;

create or replace function public.list_print_jobs(p_branch_id uuid, p_status text default null, p_limit int default 50)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_status text := nullif(btrim(coalesce(p_status, '')), '');
  v_limit int := least(greatest(coalesce(p_limit, 50), 1), 200);
begin
  if not public.can_use_kitchen_tools(p_branch_id) then
    return jsonb_build_object('error', 'not_allowed');
  end if;
  if v_status is not null and v_status not in ('pending', 'printing', 'done', 'failed', 'cancelled') then
    return jsonb_build_object('error', 'invalid_status');
  end if;
  return jsonb_build_object(
    'jobs', (select coalesce(jsonb_agg(public._print_job_json(x.id) order by x.created_at desc, x.id), '[]'::jsonb)
               from (select j.id, j.created_at from public.print_jobs j
                      where j.branch_id = p_branch_id and (v_status is null or j.status = v_status)
                      order by j.created_at desc, j.id
                      limit v_limit) x),
    'counts', jsonb_build_object(
      'pending',   (select count(*) from public.print_jobs j where j.branch_id = p_branch_id and j.status = 'pending'),
      'printing',  (select count(*) from public.print_jobs j where j.branch_id = p_branch_id and j.status = 'printing'),
      'done',      (select count(*) from public.print_jobs j where j.branch_id = p_branch_id and j.status = 'done'),
      'failed',    (select count(*) from public.print_jobs j where j.branch_id = p_branch_id and j.status = 'failed'),
      'cancelled', (select count(*) from public.print_jobs j where j.branch_id = p_branch_id and j.status = 'cancelled')),
    'server_time', now());
end;
$$;

create or replace function public.retry_print_job(p_job_id uuid)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  j public.print_jobs%rowtype;
  p public.printers%rowtype;
begin
  select * into j from public.print_jobs where id = p_job_id for update;
  if not found then
    raise exception 'Print job not found';
  end if;
  if not public.can_use_kitchen_tools(j.branch_id) then
    raise exception 'You do not have permission to manage print jobs';
  end if;
  if j.status not in ('failed', 'cancelled') then
    raise exception 'Only a failed or cancelled job can be tried again';
  end if;
  select * into p from public.printers where id = j.printer_id;
  if not p.is_active then
    raise exception 'Turn the printer on before trying again';
  end if;
  update public.print_jobs
     set status = 'pending', attempts = 0, last_error = null, locked_at = null, printed_at = null,
         next_attempt_at = now(), created_at = now()
   where id = j.id;
  return public._print_job_json(j.id);
end;
$$;

create or replace function public.cancel_print_job(p_job_id uuid)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  j public.print_jobs%rowtype;
begin
  select * into j from public.print_jobs where id = p_job_id for update;
  if not found then
    raise exception 'Print job not found';
  end if;
  if not public.can_use_kitchen_tools(j.branch_id) then
    raise exception 'You do not have permission to manage print jobs';
  end if;
  if j.status not in ('pending', 'printing') then
    raise exception 'Only a waiting or printing job can be cancelled';
  end if;
  update public.print_jobs set status = 'cancelled', locked_at = null, last_error = 'Cancelled by staff' where id = j.id;
  return public._print_job_json(j.id);
end;
$$;

-- ----------------------------------------------------------------------------
-- Function privileges
-- ----------------------------------------------------------------------------
do $$
declare
  r record;
begin
  -- Signed-in staff
  for r in
    select p.oid::regprocedure as sig
      from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public'
       and p.proname = any (array[
         'can_use_kitchen_tools','can_manage_kitchen_tools',
         'get_station_routing','save_station_route','delete_station_route','set_default_station',
         'preview_station_route','reroute_open_orders',
         'list_printers','save_printer','delete_printer','set_printer_active','report_printer_check',
         'enqueue_print','enqueue_test_print','claim_print_jobs','complete_print_job',
         'list_print_jobs','retry_print_job','cancel_print_job'])
  loop
    execute format('revoke all on function %s from public, anon', r.sig);
    execute format('grant execute on function %s to authenticated', r.sig);
  end loop;

  -- Internal
  for r in
    select p.oid::regprocedure as sig
      from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public'
       and p.proname = any (array[
         'resolve_station','_resolve_station_detail','_order_items_set_station','_order_settings_check_station',
         '_station_routes_validate','_station_categories_clear_route','_route_json',
         '_printers_validate','_printer_json','_print_job_json','_kitchen_payload','_enqueue_event_prints',
         '_orders_enqueue_prints','_payments_enqueue_prints','_prune_print_jobs'])
  loop
    execute format('revoke all on function %s from public, anon, authenticated', r.sig);
  end loop;
end;
$$;
