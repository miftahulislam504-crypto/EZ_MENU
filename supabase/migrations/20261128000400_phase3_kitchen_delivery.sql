-- =============================================================================
-- EZ Menu - Phase 3: Kitchen, delivery, scheduled orders and the richer order view
--
--   Kitchen
--     get_kitchen_board         tickets by status, items with their own status, late flags
--     set_item_status           item by item preparation (moves the order along by itself)
--     set_order_priority        a ticket that must be made first
--     get_kitchen_setup, set_station_categories    stations and what each one makes
--     get_availability_board    dishes with their sold out state, for the quick switch
--     get_kitchen_performance   waiting time, preparation time, late tickets, slow dishes
--   Delivery
--     assign_rider, dispatch_order, get_delivery_board, get_delivery_stats
--   Scheduled orders
--     reschedule_order_customer, reschedule_order_staff, get_scheduled_orders
--     slot capacity inside quote and slots; customers may cancel up to a cutoff
--   Orders
--     the order view now carries session, priority, staff, rider, item status
--     get_reorder_lines         the lines of an earlier order, to order again
--
-- Phase 1 and Phase 2 functions that change behaviour are wrapped, not rewritten: the
-- original is kept under a name ending in _base and the wrapper adds to its answer.
-- =============================================================================

-- ----------------------------------------------------------------------------
-- Each line goes to the station that prepares its category
-- ----------------------------------------------------------------------------
create or replace function public._order_items_set_station()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.station_id is null and new.item_id is not null then
    select sc.station_id into new.station_id
      from public.orders o
      join public.menu_items mi on mi.id = new.item_id
      join public.menu_categories c on c.id = mi.category_id
      join public.station_categories sc on sc.branch_id = o.branch_id and sc.category_id in (c.id, c.parent_id)
      join public.kitchen_stations ks on ks.id = sc.station_id and ks.is_active
     where o.id = new.order_id
     order by (sc.category_id = c.id) desc
     limit 1;
  end if;
  return new;
end;
$$;

create trigger order_items_set_station
  before insert on public.order_items
  for each row execute function public._order_items_set_station();

-- ----------------------------------------------------------------------------
-- Moving an order along without a permission check (the callers have checked)
-- ----------------------------------------------------------------------------
create or replace function public._advance_order(p_order_id uuid, p_to text, p_actor uuid, p_message text)
returns void
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  o public.orders%rowtype;
  v_from text;
begin
  select * into o from public.orders where id = p_order_id for update;
  if not found then
    return;
  end if;
  v_from := o.status;
  if not ((v_from = 'confirmed' and p_to = 'preparing')
          or (v_from = 'preparing' and p_to = 'ready')
          or (v_from = 'ready' and p_to = 'served' and o.order_type <> 'delivery')) then
    return;
  end if;
  update public.orders set
    status = p_to,
    preparing_at = case when p_to = 'preparing' then now() else preparing_at end,
    ready_at     = case when p_to = 'ready' then now() else ready_at end,
    served_at    = case when p_to = 'served' then now() else served_at end
   where id = o.id;
  perform public._add_order_event(o.id, o.business_id, 'status', v_from, p_to, 'staff', p_actor, p_message, '{}'::jsonb);
  if p_to = 'served' then
    perform public._complete_if_settled(o.id, 'system', null);
  end if;
end;
$$;

-- The order follows its items: the first dish started starts the order, the last dish
-- ready makes it ready, the last dish served serves it.
create or replace function public._sync_order_from_items(p_order_id uuid, p_actor uuid)
returns void
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  v_status text;
  v_total int;
  v_started int;
  v_ready int;
  v_served int;
begin
  select status into v_status from public.orders where id = p_order_id;
  select count(*),
         count(*) filter (where item_status in ('preparing', 'ready', 'served')),
         count(*) filter (where item_status in ('ready', 'served')),
         count(*) filter (where item_status = 'served')
    into v_total, v_started, v_ready, v_served
    from public.order_items where order_id = p_order_id and not is_voided;
  if v_total = 0 then
    return;
  end if;
  perform set_config('ez.item_driven', '1', true);
  if v_status = 'confirmed' and v_started > 0 then
    perform public._advance_order(p_order_id, 'preparing', p_actor, 'Preparation started');
    v_status := 'preparing';
  end if;
  if v_status = 'preparing' and v_ready = v_total then
    perform public._advance_order(p_order_id, 'ready', p_actor, 'All items are ready');
    v_status := 'ready';
  end if;
  if v_status = 'ready' and v_served = v_total then
    perform public._advance_order(p_order_id, 'served', p_actor, 'All items served');
  end if;
  perform set_config('ez.item_driven', '', true);
end;
$$;

-- ----------------------------------------------------------------------------
-- Kitchen board
-- ----------------------------------------------------------------------------
create or replace function public.get_kitchen_board(p_branch_id uuid, p_station_id uuid default null)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_business uuid := public.business_of_branch(p_branch_id);
  s public.order_settings%rowtype;
  v_orders jsonb;
  v_stations jsonb;
  v_upcoming int;
begin
  if auth.uid() is null or v_business is null or not public.is_business_member(v_business)
     or not public.can_access_branch(p_branch_id)
     or not (public.can_operate_kitchen(v_business) or public.can_operate_orders(v_business)) then
    return jsonb_build_object('error', 'not_allowed');
  end if;
  select * into s from public.order_settings where branch_id = p_branch_id;

  select coalesce(jsonb_agg(jsonb_build_object(
           'id', ks.id, 'name_en', ks.name_en, 'name_bn', ks.name_bn, 'color', ks.color
         ) order by ks.sort_order, ks.created_at), '[]'::jsonb)
    into v_stations
    from public.kitchen_stations ks where ks.branch_id = p_branch_id and ks.is_active;

  select coalesce(jsonb_agg(x.j order by x.pri desc, x.sort_at), '[]'::jsonb) into v_orders
  from (
    select o.priority as pri,
           coalesce(o.confirmed_at, o.placed_at) as sort_at,
           jsonb_build_object(
             'id', o.id, 'order_no', o.order_no, 'order_type', o.order_type, 'status', o.status,
             'table_name', o.table_name, 'priority', o.priority, 'note', o.note, 'source', o.source,
             'placed_at', o.placed_at, 'confirmed_at', o.confirmed_at, 'preparing_at', o.preparing_at,
             'ready_at', o.ready_at, 'scheduled_for', o.scheduled_for, 'estimated_ready_at', o.estimated_ready_at,
             'threshold_min', th.minutes,
             'due_at', case when o.status in ('confirmed', 'preparing') then
                         (case when o.scheduled_for is not null
                               then greatest(coalesce(o.confirmed_at, o.placed_at),
                                             o.scheduled_for - make_interval(mins => th.minutes))
                               else coalesce(o.confirmed_at, o.placed_at) end)
                         + make_interval(mins => th.minutes) end,
             'items', (select coalesce(jsonb_agg(jsonb_build_object(
                          'id', i.id, 'line_no', i.line_no, 'name_en', i.name_en, 'name_bn', i.name_bn,
                          'quantity', i.quantity, 'options', i.options, 'note', i.note,
                          'item_status', i.item_status, 'status_at', i.status_at,
                          'station_id', i.station_id, 'is_addition', i.is_addition
                        ) order by i.line_no), '[]'::jsonb)
                         from public.order_items i
                        where i.order_id = o.id and not i.is_voided
                          and (p_station_id is null or i.station_id = p_station_id))
           ) as j
      from public.orders o
      cross join lateral (
        select case when s.kds_delay_after_min > 0 then s.kds_delay_after_min::int
                    else greatest(s.prep_time_min,
                                  coalesce((select max(i2.prep_time_min) from public.order_items i2
                                             where i2.order_id = o.id and not i2.is_voided), 0))::int end as minutes
      ) th
     where o.branch_id = p_branch_id
       and (o.status in ('confirmed', 'preparing')
            or (o.status = 'ready' and o.ready_at > now() - interval '2 hours'))
       and (o.scheduled_for is null
            or o.status <> 'confirmed'
            or o.scheduled_for <= now() + make_interval(mins => s.kds_scheduled_lead_min))
       and (p_station_id is null or exists (
              select 1 from public.order_items i3
               where i3.order_id = o.id and not i3.is_voided and i3.station_id = p_station_id))
  ) x;

  select count(*) into v_upcoming from public.orders o
   where o.branch_id = p_branch_id and o.status = 'confirmed' and o.scheduled_for is not null
     and o.scheduled_for > now() + make_interval(mins => s.kds_scheduled_lead_min);

  return jsonb_build_object(
    'orders', v_orders,
    'stations', v_stations,
    'upcoming_scheduled', v_upcoming,
    'settings', jsonb_build_object(
      'item_tracking', s.kds_item_tracking, 'partial_ready', s.kds_partial_ready,
      'delay_after_min', s.kds_delay_after_min, 'scheduled_lead_min', s.kds_scheduled_lead_min,
      'prep_time_min', s.prep_time_min),
    'can', jsonb_build_object(
      'operate', public.can_operate_kitchen(v_business),
      'availability', public.can_set_availability(v_business)),
    'server_time', now());
end;
$$;

create or replace function public.set_item_status(p_item_ids uuid[], p_status text)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  r record;
  v_orders uuid[] := '{}'::uuid[];
  v_order uuid;
  v_count int;
begin
  if auth.uid() is null or p_item_ids is null or cardinality(p_item_ids) = 0 then
    raise exception 'Choose the items';
  end if;
  if p_status not in ('pending', 'preparing', 'ready', 'served') then
    raise exception 'Choose a valid item status';
  end if;
  select count(*) into v_count from public.order_items where id = any (p_item_ids) and not is_voided;
  if v_count <> cardinality(p_item_ids) then
    raise exception 'Some of these items are no longer on the order';
  end if;

  for r in
    select distinct o.id, o.business_id, o.branch_id, o.status
      from public.order_items i join public.orders o on o.id = i.order_id
     where i.id = any (p_item_ids)
     order by o.id
  loop
    if not public.is_business_member(r.business_id) or not public.can_access_branch(r.branch_id) then
      raise exception 'Item not found';
    end if;
    if p_status = 'served' then
      if not (public.can_operate_tables(r.business_id) or public.can_operate_kitchen(r.business_id)) then
        raise exception 'You do not have permission to serve items';
      end if;
    elsif not public.can_operate_kitchen(r.business_id) then
      raise exception 'You do not have permission to work the kitchen display';
    end if;
    if r.status not in ('confirmed', 'preparing', 'ready') then
      raise exception 'Accept the order before changing its items';
    end if;
    v_orders := v_orders || r.id;
  end loop;

  update public.order_items set item_status = p_status, status_at = now()
   where id = any (p_item_ids) and not is_voided;

  foreach v_order in array v_orders loop
    perform public._sync_order_from_items(v_order, auth.uid());
  end loop;
  return jsonb_build_object('ok', true, 'orders', (
    select coalesce(jsonb_agg(jsonb_build_object('id', o.id, 'status', o.status)), '[]'::jsonb)
      from public.orders o where o.id = any (v_orders)));
end;
$$;

create or replace function public.set_order_priority(p_order_id uuid, p_priority boolean)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  o public.orders%rowtype;
begin
  select * into o from public.orders where id = p_order_id for update;
  if not found or auth.uid() is null or not public.can_operate_orders(o.business_id)
     or not public.can_access_branch(o.branch_id) then
    raise exception 'Order not found';
  end if;
  if o.status in ('completed', 'cancelled', 'rejected') then
    raise exception 'This order is closed';
  end if;
  if o.priority is distinct from coalesce(p_priority, false) then
    update public.orders set priority = coalesce(p_priority, false) where id = o.id;
    perform public._add_order_event(o.id, o.business_id, 'system', null, null, 'staff', auth.uid(),
      case when coalesce(p_priority, false) then 'Marked as priority' else 'Priority removed' end, '{}'::jsonb);
  end if;
  return public._order_view(o.id, true);
end;
$$;

-- ----------------------------------------------------------------------------
-- Stations: what each station makes
-- ----------------------------------------------------------------------------
create or replace function public.get_kitchen_setup(p_branch_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_business uuid := public.business_of_branch(p_branch_id);
begin
  if auth.uid() is null or v_business is null or not public.is_business_member(v_business)
     or not public.can_access_branch(p_branch_id) then
    return jsonb_build_object('error', 'not_allowed');
  end if;
  return jsonb_build_object(
    'stations', (select coalesce(jsonb_agg(jsonb_build_object(
                   'id', ks.id, 'name_en', ks.name_en, 'name_bn', ks.name_bn, 'color', ks.color,
                   'sort_order', ks.sort_order, 'is_active', ks.is_active,
                   'category_ids', (select coalesce(jsonb_agg(sc.category_id), '[]'::jsonb)
                                      from public.station_categories sc
                                     where sc.station_id = ks.id)
                 ) order by ks.sort_order, ks.created_at), '[]'::jsonb)
                  from public.kitchen_stations ks where ks.branch_id = p_branch_id),
    'categories', (select coalesce(jsonb_agg(jsonb_build_object(
                     'id', c.id, 'parent_id', c.parent_id, 'name_en', c.name_en, 'name_bn', c.name_bn
                   ) order by c.sort_order, c.created_at), '[]'::jsonb)
                    from public.menu_categories c
                   where c.business_id = v_business and c.deleted_at is null));
end;
$$;

create or replace function public.set_station_categories(p_station_id uuid, p_category_ids uuid[])
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  st public.kitchen_stations%rowtype;
  v_business uuid;
  v_ids uuid[];
begin
  select * into st from public.kitchen_stations where id = p_station_id;
  if not found then
    raise exception 'Station not found';
  end if;
  v_business := public.business_of_branch(st.branch_id);
  if auth.uid() is null or not public.can_manage_operations(v_business) or not public.can_access_branch(st.branch_id) then
    raise exception 'You do not have permission to change stations';
  end if;
  select coalesce(array_agg(c.id), '{}'::uuid[]) into v_ids
    from public.menu_categories c
   where c.business_id = v_business and c.deleted_at is null and c.id = any (coalesce(p_category_ids, '{}'::uuid[]));
  -- A category is made at one station only: taking it here takes it from the others.
  delete from public.station_categories
   where branch_id = st.branch_id and (category_id = any (v_ids) or station_id = st.id);
  insert into public.station_categories (branch_id, category_id, station_id)
  select st.branch_id, x, st.id from unnest(v_ids) x;
  perform public._log_activity(v_business, st.branch_id, 'kitchen.station', 'station', st.id,
    'Changed what the station ' || coalesce(st.name_en, st.name_bn) || ' makes', '{}'::jsonb);
  return public.get_kitchen_setup(st.branch_id);
end;
$$;

-- ----------------------------------------------------------------------------
-- Dishes and whether they are available, for the quick sold out switch
-- ----------------------------------------------------------------------------
create or replace function public.get_availability_board(p_branch_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_business uuid := public.business_of_branch(p_branch_id);
begin
  if auth.uid() is null or v_business is null or not public.is_business_member(v_business)
     or not public.can_access_branch(p_branch_id) then
    return jsonb_build_object('error', 'not_allowed');
  end if;
  return jsonb_build_object('items', coalesce((
    select jsonb_agg(jsonb_build_object(
             'id', i.id, 'name_en', i.name_en, 'name_bn', i.name_bn,
             'category_id', i.category_id,
             'category_name_en', c.name_en, 'category_name_bn', c.name_bn,
             'sold_out', (i.is_sold_out and (i.sold_out_until is null or i.sold_out_until > now()))
                         or (coalesce(b.is_sold_out, false) and (b.sold_out_until is null or b.sold_out_until > now())),
             'sold_out_until', case
                 when coalesce(b.is_sold_out, false) and (b.sold_out_until is null or b.sold_out_until > now()) then b.sold_out_until
                 when i.is_sold_out and (i.sold_out_until is null or i.sold_out_until > now()) then i.sold_out_until end,
             'branch_override', coalesce(b.is_sold_out, false)
           ) order by c.sort_order, i.sort_order, i.name_en)
      from public.menu_items i
      join public.menu_categories c on c.id = i.category_id
      left join public.branch_item_settings b on b.item_id = i.id and b.branch_id = p_branch_id
     where i.business_id = v_business and i.deleted_at is null and i.is_active
       and coalesce(b.is_offered, true) and c.deleted_at is null), '[]'::jsonb));
end;
$$;

-- ----------------------------------------------------------------------------
-- Kitchen performance
-- ----------------------------------------------------------------------------
create or replace function public.get_kitchen_performance(
  p_business_id uuid,
  p_branch_id uuid default null,
  p_from timestamptz default null,
  p_to timestamptz default null
)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_from timestamptz := coalesce(p_from, now() - interval '7 days');
  v_to timestamptz := coalesce(p_to, now());
  v_tz text;
  v_out jsonb;
begin
  if auth.uid() is null or not (public.can_view_reports(p_business_id) or public.can_operate_kitchen(p_business_id)) then
    return jsonb_build_object('error', 'not_allowed');
  end if;
  select coalesce(timezone, 'Asia/Dhaka') into v_tz from public.businesses where id = p_business_id;

  with k as (
    select o.id, o.ready_at,
           extract(epoch from (o.preparing_at - o.confirmed_at)) / 60.0 as wait_min,
           extract(epoch from (o.ready_at - o.preparing_at)) / 60.0 as prep_min,
           extract(epoch from (o.ready_at - o.confirmed_at)) / 60.0 as total_min,
           extract(epoch from (o.ready_at - o.confirmed_at)) / 60.0 >
             case when s.kds_delay_after_min > 0 then s.kds_delay_after_min else s.prep_time_min end as late
      from public.orders o
      join public.order_settings s on s.branch_id = o.branch_id
     where o.business_id = p_business_id
       and (p_branch_id is null or o.branch_id = p_branch_id)
       and o.confirmed_at is not null and o.preparing_at is not null and o.ready_at is not null
       and o.scheduled_for is null
       and o.status not in ('cancelled', 'rejected')
       and o.ready_at >= v_from and o.ready_at < v_to
  ), summary as (
    select jsonb_build_object(
             'orders', count(*),
             'avg_wait_min', round(avg(wait_min), 1),
             'avg_prep_min', round(avg(prep_min), 1),
             'avg_total_min', round(avg(total_min), 1),
             'late', count(*) filter (where late)) as j
      from k
  ), hours as (
    select coalesce(jsonb_agg(jsonb_build_object(
             'hour', h.hour, 'orders', h.n, 'avg_total_min', h.avg_total) order by h.hour), '[]'::jsonb) as j
      from (select extract(hour from (ready_at at time zone v_tz))::int as hour,
                   count(*) as n, round(avg(total_min), 1) as avg_total
              from k group by 1) h
  ), slow as (
    select coalesce(jsonb_agg(jsonb_build_object(
             'name', z.name, 'orders', z.n, 'avg_total_min', z.avg_total) order by z.avg_total desc), '[]'::jsonb) as j
      from (select coalesce(i.name_en, i.name_bn) as name, count(distinct k.id) as n,
                   round(avg(k.total_min), 1) as avg_total
              from k join public.order_items i on i.order_id = k.id and not i.is_voided
             group by 1 having count(distinct k.id) >= 2
             order by avg(k.total_min) desc limit 5) z
  )
  select jsonb_build_object('summary', (select j from summary), 'by_hour', (select j from hours),
                            'slowest', (select j from slow))
    into v_out;
  return v_out;
end;
$$;

-- ----------------------------------------------------------------------------
-- Delivery
-- ----------------------------------------------------------------------------
create or replace function public._assign_rider(
  p_order_id uuid,
  p_rider_id uuid,
  p_name text,
  p_phone text,
  p_ref text
)
returns public.orders
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  o public.orders%rowtype;
  rd public.delivery_riders%rowtype;
  v_name text := nullif(left(btrim(coalesce(p_name, '')), 80), '');
  v_phone text := nullif(left(btrim(coalesce(p_phone, '')), 32), '');
  v_ref text := nullif(left(btrim(coalesce(p_ref, '')), 120), '');
begin
  select * into o from public.orders where id = p_order_id for update;
  if not found or auth.uid() is null or not public.can_manage_delivery(o.business_id)
     or not public.can_access_branch(o.branch_id) then
    raise exception 'Order not found';
  end if;
  if o.order_type <> 'delivery' then
    raise exception 'Only delivery orders have a rider';
  end if;
  if o.status not in ('confirmed', 'preparing', 'ready', 'out_for_delivery') then
    raise exception 'Accept the order before choosing a rider';
  end if;

  if p_rider_id is not null then
    select * into rd from public.delivery_riders
     where id = p_rider_id and business_id = o.business_id and is_active
       and (branch_id is null or branch_id = o.branch_id);
    if not found then
      raise exception 'That rider is not available for this branch';
    end if;
    v_name := rd.name;
    v_phone := coalesce(rd.phone, v_phone);
  elsif v_name is null then
    if o.status = 'out_for_delivery' then
      raise exception 'The order is already out. Choose another rider instead';
    end if;
    -- No rider and no name: take the rider off the order.
    update public.orders
       set rider_id = null, rider_name = null, rider_phone = null, delivery_ref = null, rider_assigned_at = null
     where id = o.id;
    perform public._add_order_event(o.id, o.business_id, 'delivery', null, null, 'staff', auth.uid(),
      'Rider removed', '{}'::jsonb);
    select * into o from public.orders where id = o.id;
    return o;
  end if;

  update public.orders
     set rider_id = p_rider_id, rider_name = v_name, rider_phone = v_phone,
         delivery_ref = v_ref, rider_assigned_at = now()
   where id = o.id;
  perform public._add_order_event(o.id, o.business_id, 'delivery', null, null, 'staff', auth.uid(),
    'Rider: ' || v_name, jsonb_build_object('rider_id', p_rider_id, 'delivery_ref', v_ref));
  select * into o from public.orders where id = o.id;
  return o;
end;
$$;

create or replace function public.assign_rider(
  p_order_id uuid,
  p_rider_id uuid default null,
  p_rider_name text default null,
  p_rider_phone text default null,
  p_delivery_ref text default null
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
begin
  perform public._assign_rider(p_order_id, p_rider_id, p_rider_name, p_rider_phone, p_delivery_ref);
  return public._order_view(p_order_id, true);
end;
$$;

-- Choose the rider and send the order out in one step.
create or replace function public.dispatch_order(
  p_order_id uuid,
  p_rider_id uuid default null,
  p_rider_name text default null,
  p_rider_phone text default null,
  p_delivery_ref text default null
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  o public.orders%rowtype;
begin
  if p_rider_id is null and nullif(btrim(coalesce(p_rider_name, '')), '') is null then
    raise exception 'Choose a rider or enter the courier details';
  end if;
  o := public._assign_rider(p_order_id, p_rider_id, p_rider_name, p_rider_phone, p_delivery_ref);
  if o.status <> 'ready' then
    raise exception 'The order is not ready yet';
  end if;
  update public.orders set status = 'out_for_delivery', dispatched_at = now() where id = o.id;
  perform public._add_order_event(o.id, o.business_id, 'status', 'ready', 'out_for_delivery', 'staff', auth.uid(),
    'Sent out with ' || o.rider_name, '{}'::jsonb);
  return public._order_view(o.id, true);
end;
$$;

create or replace function public.get_delivery_board(p_branch_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_business uuid := public.business_of_branch(p_branch_id);
  v_contacts boolean;
  v_tz text;
  v_day_start timestamptz;
begin
  if auth.uid() is null or v_business is null or not public.is_business_member(v_business)
     or not public.can_access_branch(p_branch_id)
     or not (public.can_manage_delivery(v_business) or public.can_operate_orders(v_business)) then
    return jsonb_build_object('error', 'not_allowed');
  end if;
  v_contacts := public.member_has_permission(v_business, 'customers.contact');
  select coalesce(timezone, 'Asia/Dhaka') into v_tz from public.businesses where id = v_business;
  v_day_start := date_trunc('day', now() at time zone v_tz) at time zone v_tz;

  return jsonb_build_object(
    'orders', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', o.id, 'order_no', o.order_no, 'status', o.status, 'source', o.source,
               'customer_name', o.customer_name,
               'customer_phone', case when v_contacts then o.customer_phone end,
               'zone', o.delivery_zone_name, 'district', o.delivery_district,
               'thana', case when v_contacts then o.delivery_thana end,
               'area', case when v_contacts then o.delivery_area end,
               'address', case when v_contacts then o.delivery_address end,
               'instructions', case when v_contacts then o.delivery_instructions end,
               'provider', o.delivery_provider, 'total', o.total, 'payment_method', o.payment_method,
               'payment_status', o.payment_status,
               'amount_due', greatest(o.total - o.amount_paid + o.amount_refunded, 0),
               'rider_id', o.rider_id, 'rider_name', o.rider_name,
               'rider_phone', o.rider_phone, 'delivery_ref', o.delivery_ref,
               'rider_assigned_at', o.rider_assigned_at,
               'placed_at', o.placed_at, 'confirmed_at', o.confirmed_at, 'ready_at', o.ready_at,
               'dispatched_at', o.dispatched_at, 'served_at', o.served_at,
               'scheduled_for', o.scheduled_for, 'estimated_ready_at', o.estimated_ready_at,
               'item_count', (select coalesce(sum(i.quantity), 0) from public.order_items i
                               where i.order_id = o.id and not i.is_voided)
             ) order by coalesce(o.scheduled_for, o.placed_at))
        from public.orders o
       where o.branch_id = p_branch_id and o.order_type = 'delivery'
         and (o.status in ('confirmed', 'preparing', 'ready', 'out_for_delivery')
              or (o.status in ('served', 'completed')
                  and coalesce(o.served_at, o.completed_at) > now() - interval '12 hours'))), '[]'::jsonb),
    'riders', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', r.id, 'name', r.name, 'phone', r.phone, 'kind', r.kind, 'provider_name', r.provider_name,
               'is_active', r.is_active, 'branch_id', r.branch_id,
               'active_orders', (select count(*) from public.orders o
                                  where o.rider_id = r.id and o.status in ('confirmed', 'preparing', 'ready', 'out_for_delivery')),
               'delivered_today', (select count(*) from public.orders o
                                    where o.rider_id = r.id and o.status in ('served', 'completed')
                                      and o.served_at >= v_day_start)
             ) order by r.is_active desc, r.name)
        from public.delivery_riders r
       where r.business_id = v_business and (r.branch_id is null or r.branch_id = p_branch_id)), '[]'::jsonb),
    'can', jsonb_build_object('manage', public.can_manage_delivery(v_business), 'contacts', v_contacts),
    'provider', (select delivery_provider from public.order_settings where branch_id = p_branch_id));
end;
$$;

create or replace function public.get_delivery_stats(
  p_business_id uuid,
  p_branch_id uuid default null,
  p_from timestamptz default null,
  p_to timestamptz default null
)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_from timestamptz := coalesce(p_from, now() - interval '7 days');
  v_to timestamptz := coalesce(p_to, now());
begin
  if auth.uid() is null or not (public.can_view_reports(p_business_id) or public.can_manage_delivery(p_business_id)) then
    return jsonb_build_object('error', 'not_allowed');
  end if;
  return jsonb_build_object(
    'summary', (select jsonb_build_object(
                  'delivered', count(*),
                  'avg_dispatch_to_door_min', round(avg(extract(epoch from (o.served_at - o.dispatched_at)) / 60.0), 1),
                  'avg_order_to_door_min', round(avg(extract(epoch from (o.served_at - o.placed_at)) / 60.0), 1),
                  'sales', coalesce(sum(o.total), 0))
                 from public.orders o
                where o.business_id = p_business_id and o.order_type = 'delivery'
                  and o.status in ('served', 'completed') and o.dispatched_at is not null
                  and o.served_at >= v_from and o.served_at < v_to
                  and (p_branch_id is null or o.branch_id = p_branch_id)),
    'riders', coalesce((select jsonb_agg(jsonb_build_object(
                  'rider', x.rider, 'deliveries', x.n, 'avg_minutes', x.avg_min) order by x.n desc)
                 from (select coalesce(o.rider_name, 'Not recorded') as rider, count(*) as n,
                              round(avg(extract(epoch from (o.served_at - o.dispatched_at)) / 60.0), 1) as avg_min
                         from public.orders o
                        where o.business_id = p_business_id and o.order_type = 'delivery'
                          and o.status in ('served', 'completed') and o.dispatched_at is not null
                          and o.served_at >= v_from and o.served_at < v_to
                          and (p_branch_id is null or o.branch_id = p_branch_id)
                        group by 1) x), '[]'::jsonb));
end;
$$;

-- ----------------------------------------------------------------------------
-- Scheduled orders: slot capacity
-- ----------------------------------------------------------------------------

-- Orders already booked in the quarter hour that contains p_time.
create or replace function public._slot_load(p_branch_id uuid, p_time timestamptz, p_exclude uuid default null)
returns int
language sql
stable
security definer
set search_path = public
as $$
  select count(*)::int from public.orders o
   where o.branch_id = p_branch_id
     and o.scheduled_for >= to_timestamp(floor(extract(epoch from p_time) / 900) * 900)
     and o.scheduled_for <  to_timestamp(floor(extract(epoch from p_time) / 900) * 900 + 900)
     and o.status not in ('cancelled', 'rejected')
     and (p_exclude is null or o.id <> p_exclude);
$$;

alter function public._compute_order(uuid, text, jsonb, uuid, timestamptz, timestamptz)
  rename to _compute_order_base;

create or replace function public._compute_order(
  p_branch_id uuid,
  p_order_type text,
  p_lines jsonb,
  p_zone_id uuid default null,
  p_scheduled_for timestamptz default null,
  p_now timestamptz default now()
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  v jsonb := public._compute_order_base(p_branch_id, p_order_type, p_lines, p_zone_id, p_scheduled_for, p_now);
  v_cap int;
begin
  if p_scheduled_for is not null then
    select slot_capacity into v_cap from public.order_settings where branch_id = p_branch_id;
    if coalesce(v_cap, 0) > 0 and public._slot_load(p_branch_id, p_scheduled_for, null) >= v_cap then
      v := jsonb_set(v, '{blockers}', coalesce(v -> 'blockers', '[]'::jsonb) || to_jsonb('slot_full'::text));
      v := jsonb_set(v, '{ok}', 'false'::jsonb);
    end if;
  end if;
  return v;
end;
$$;

alter function public.get_order_slots(uuid, timestamptz) rename to _get_order_slots_base;

create or replace function public.get_order_slots(p_branch_id uuid, p_from timestamptz default now())
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  v jsonb := public._get_order_slots_base(p_branch_id, p_from);
  v_cap int;
begin
  select slot_capacity into v_cap from public.order_settings where branch_id = p_branch_id;
  if coalesce(v_cap, 0) = 0 then
    return v;
  end if;
  return coalesce((
    select jsonb_agg(s) from jsonb_array_elements(v) s
     where public._slot_load(p_branch_id, (s #>> '{}')::timestamptz, null) < v_cap), '[]'::jsonb);
end;
$$;

-- Staff may book a full slot; the restaurant decides for itself.
create or replace function public._staff_quote(
  p_branch_id uuid,
  p_order_type text,
  p_lines jsonb,
  p_zone_id uuid default null,
  p_scheduled_for timestamptz default null
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  v_q jsonb := public._compute_order(p_branch_id, p_order_type, p_lines, p_zone_id, p_scheduled_for, now());
  v_b jsonb;
begin
  select coalesce(jsonb_agg(b), '[]'::jsonb) into v_b
    from jsonb_array_elements(coalesce(v_q -> 'blockers', '[]'::jsonb)) b
   where (b #>> '{}') <> all (array[
     'branch_closed', 'temporarily_closed', 'schedule_required', 'ordering_disabled',
     'payment_unavailable', 'min_order', 'schedule_too_soon', 'schedule_too_far',
     'closed_at_time', 'schedule_not_allowed', 'menu_unpublished', 'slot_full']);
  return jsonb_set(
           jsonb_set(v_q, '{blockers}', v_b),
           '{ok}',
           to_jsonb(jsonb_array_length(v_b) = 0 and jsonb_array_length(coalesce(v_q -> 'issues', '[]'::jsonb)) = 0));
end;
$$;

-- ----------------------------------------------------------------------------
-- Changing the time of a scheduled order
-- ----------------------------------------------------------------------------
create or replace function public._reschedule_core(
  p_order_id uuid,
  p_new_time timestamptz,
  p_actor_kind text,
  p_actor_id uuid,
  p_reason text
)
returns void
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  o public.orders%rowtype;
  v_zone text;
begin
  select * into o from public.orders where id = p_order_id for update;
  update public.orders
     set scheduled_for = p_new_time, estimated_ready_at = p_new_time,
         rescheduled_count = rescheduled_count + case when p_actor_kind = 'customer' then 1 else 0 end
   where id = o.id;
  perform public._add_order_event(o.id, o.business_id, 'schedule', null, null, p_actor_kind, p_actor_id,
    coalesce(nullif(left(btrim(coalesce(p_reason, '')), 200), ''), 'Time changed'),
    jsonb_build_object('from', o.scheduled_for, 'to', p_new_time));
end;
$$;

create or replace function public.reschedule_order_customer(p_token text, p_new_time timestamptz)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  o public.orders%rowtype;
  s public.order_settings%rowtype;
begin
  select * into o from public.orders where public_token = btrim(coalesce(p_token, '')) for update;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  select * into s from public.order_settings where branch_id = o.branch_id;
  if o.scheduled_for is null or o.order_type = 'dine_in' then
    return jsonb_build_object('ok', false, 'error', 'not_scheduled');
  end if;
  if not s.customer_can_reschedule then
    return jsonb_build_object('ok', false, 'error', 'not_allowed');
  end if;
  if o.rescheduled_count >= 3 then
    return jsonb_build_object('ok', false, 'error', 'limit');
  end if;
  if not (o.status in ('pending_payment', 'new')
          or (o.status = 'confirmed' and s.scheduled_change_cutoff_min > 0
              and now() <= o.scheduled_for - make_interval(mins => s.scheduled_change_cutoff_min))) then
    return jsonb_build_object('ok', false,
      'error', case when o.status in ('confirmed', 'preparing', 'ready', 'out_for_delivery') and s.scheduled_change_cutoff_min = 0
                    then 'already_accepted' else 'too_late' end);
  end if;
  if p_new_time is null or p_new_time < now() + make_interval(mins => s.schedule_lead_min) then
    return jsonb_build_object('ok', false, 'error', 'too_soon');
  end if;
  if p_new_time > now() + make_interval(days => s.schedule_max_days) then
    return jsonb_build_object('ok', false, 'error', 'too_far');
  end if;
  if not coalesce((public.branch_status(o.branch_id, p_new_time) ->> 'is_open')::boolean, false) then
    return jsonb_build_object('ok', false, 'error', 'closed_at_time');
  end if;
  if s.slot_capacity > 0 and public._slot_load(o.branch_id, p_new_time, o.id) >= s.slot_capacity then
    return jsonb_build_object('ok', false, 'error', 'slot_full');
  end if;
  perform public._reschedule_core(o.id, p_new_time, 'customer', null, 'Time changed by the customer');
  return jsonb_build_object('ok', true, 'scheduled_for', p_new_time);
end;
$$;

create or replace function public.reschedule_order_staff(p_order_id uuid, p_new_time timestamptz, p_reason text default null)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  o public.orders%rowtype;
begin
  select * into o from public.orders where id = p_order_id for update;
  if not found or auth.uid() is null or not public.can_operate_orders(o.business_id)
     or not public.can_access_branch(o.branch_id) then
    raise exception 'Order not found';
  end if;
  if o.scheduled_for is null or o.order_type = 'dine_in' then
    raise exception 'Only scheduled orders have a time to change';
  end if;
  if o.status not in ('pending_payment', 'new', 'confirmed') then
    raise exception 'The kitchen has already started this order';
  end if;
  if p_new_time is null or p_new_time <= now() then
    raise exception 'Choose a time in the future';
  end if;
  perform public._reschedule_core(o.id, p_new_time, 'staff', auth.uid(),
    coalesce(nullif(btrim(p_reason), ''), 'Time changed by staff'));
  return public._order_view(o.id, true);
end;
$$;

-- Queue a message when the time of an order changes.
create or replace function public._enqueue_reschedule_notification()
returns trigger
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  s public.order_settings%rowtype;
  b public.businesses%rowtype;
  br public.branches%rowtype;
  v_payload jsonb;
begin
  if old.scheduled_for is null or new.scheduled_for is null or new.scheduled_for = old.scheduled_for then
    return new;
  end if;
  select * into s from public.order_settings where branch_id = new.branch_id;
  if not found or not (s.notify_sms or s.notify_email) then
    return new;
  end if;
  select * into b from public.businesses where id = new.business_id;
  select * into br from public.branches where id = new.branch_id;
  v_payload := jsonb_build_object(
    'order_no', new.order_no, 'token', new.public_token, 'status', new.status,
    'order_type', new.order_type, 'total', new.total, 'currency', new.currency,
    'scheduled_for', new.scheduled_for, 'previous_scheduled_for', old.scheduled_for,
    'timezone', b.timezone,
    'business_name_en', b.name_en, 'business_name_bn', b.name_bn,
    'branch_name_en', br.name_en, 'branch_name_bn', br.name_bn);
  if s.notify_sms and new.customer_phone is not null then
    insert into public.notification_outbox (business_id, order_id, channel, recipient, template, locale, payload)
    values (new.business_id, new.id, 'sms', new.customer_phone, 'order_rescheduled', new.language, v_payload);
  end if;
  if s.notify_email and new.customer_email is not null then
    insert into public.notification_outbox (business_id, order_id, channel, recipient, template, locale, payload)
    values (new.business_id, new.id, 'email', new.customer_email, 'order_rescheduled', new.language, v_payload);
  end if;
  return new;
end;
$$;

create trigger orders_enqueue_reschedule_notification
  after update of scheduled_for on public.orders
  for each row execute function public._enqueue_reschedule_notification();

-- Scheduled orders for staff: the list and how full each quarter hour is
create or replace function public.get_scheduled_orders(
  p_branch_id uuid,
  p_from timestamptz default null,
  p_to timestamptz default null
)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_business uuid := public.business_of_branch(p_branch_id);
  v_from timestamptz := coalesce(p_from, now() - interval '2 hours');
  v_to timestamptz := coalesce(p_to, now() + interval '14 days');
  v_contacts boolean;
  v_cap int;
begin
  if auth.uid() is null or v_business is null or not public.is_business_member(v_business)
     or not public.can_access_branch(p_branch_id) then
    return jsonb_build_object('error', 'not_allowed');
  end if;
  v_contacts := public.member_has_permission(v_business, 'customers.contact');
  select slot_capacity into v_cap from public.order_settings where branch_id = p_branch_id;
  return jsonb_build_object(
    'capacity', coalesce(v_cap, 0),
    'orders', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', o.id, 'order_no', o.order_no, 'order_type', o.order_type, 'status', o.status,
               'scheduled_for', o.scheduled_for, 'rescheduled_count', o.rescheduled_count,
               'customer_name', o.customer_name,
               'customer_phone', case when v_contacts then o.customer_phone end,
               'total', o.total, 'payment_status', o.payment_status, 'source', o.source,
               'item_count', (select coalesce(sum(i.quantity), 0) from public.order_items i
                               where i.order_id = o.id and not i.is_voided)
             ) order by o.scheduled_for, o.order_no)
        from public.orders o
       where o.branch_id = p_branch_id and o.scheduled_for is not null
         and o.scheduled_for >= v_from and o.scheduled_for < v_to
         and o.status not in ('completed', 'cancelled', 'rejected')), '[]'::jsonb),
    'slots', coalesce((
      select jsonb_agg(jsonb_build_object('slot', x.slot, 'count', x.n) order by x.slot)
        from (select to_timestamp(floor(extract(epoch from o.scheduled_for) / 900) * 900) as slot, count(*) as n
                from public.orders o
               where o.branch_id = p_branch_id and o.scheduled_for >= v_from and o.scheduled_for < v_to
                 and o.status not in ('completed', 'cancelled', 'rejected')
               group by 1) x), '[]'::jsonb));
end;
$$;

-- ----------------------------------------------------------------------------
-- Customers may also cancel an accepted scheduled order until the cutoff
-- ----------------------------------------------------------------------------
alter function public.cancel_order_customer(text, text) rename to _cancel_order_customer_base;

create or replace function public.cancel_order_customer(p_token text, p_reason text default null)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  o public.orders%rowtype;
  s public.order_settings%rowtype;
  v_reason text := coalesce(nullif(left(btrim(coalesce(p_reason, '')), 300), ''), 'Cancelled by the customer');
begin
  select * into o from public.orders where public_token = btrim(coalesce(p_token, ''));
  if found and o.scheduled_for is not null and o.status = 'confirmed' and o.amount_paid = 0 then
    select * into s from public.order_settings where branch_id = o.branch_id;
    if s.customer_can_cancel and s.scheduled_change_cutoff_min > 0
       and now() <= o.scheduled_for - make_interval(mins => s.scheduled_change_cutoff_min) then
      select * into o from public.orders where id = o.id for update;
      if o.status = 'confirmed' then
        update public.payments set status = 'cancelled', failure_reason = 'order cancelled'
         where order_id = o.id and status = 'pending';
        update public.orders
           set status = 'cancelled', cancelled_at = now(), cancelled_by = 'customer', cancel_reason = v_reason
         where id = o.id;
        perform public._add_order_event(o.id, o.business_id, 'status', 'confirmed', 'cancelled', 'customer', null,
          v_reason, '{}'::jsonb);
        perform public._refresh_order_payment(o.id);
        return jsonb_build_object('ok', true);
      end if;
    end if;
  end if;
  return public._cancel_order_customer_base(p_token, p_reason);
end;
$$;

-- ----------------------------------------------------------------------------
-- The order as one document, now with Phase 3 details
-- ----------------------------------------------------------------------------
alter function public._order_view(uuid, boolean) rename to _order_view_base;

create or replace function public._order_view(p_order_id uuid, p_staff boolean)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v jsonb := public._order_view_base(p_order_id, p_staff);
  o public.orders%rowtype;
  s public.order_settings%rowtype;
  v_items jsonb;
  v_order jsonb;
  v_can jsonb;
  v_contacts boolean := true;
  v_window boolean;
  v_dine boolean;
begin
  if v ->> 'error' is not null then
    return v;
  end if;
  select * into o from public.orders where id = p_order_id;
  select * into s from public.order_settings where branch_id = o.branch_id;

  select coalesce(jsonb_agg(jsonb_build_object(
           'id', i.id, 'line_no', i.line_no, 'item_id', i.item_id,
           'name_en', i.name_en, 'name_bn', i.name_bn, 'quantity', i.quantity,
           'unit_price', i.unit_price, 'original_unit_price', i.original_unit_price,
           'line_total', i.line_total, 'options', i.options, 'note', i.note,
           'item_status', i.item_status, 'is_addition', i.is_addition,
           'settled', i.settled_payment_id is not null,
           'station', (select coalesce(ks.name_en, ks.name_bn) from public.kitchen_stations ks where ks.id = i.station_id)
         ) order by i.line_no), '[]'::jsonb)
    into v_items
    from public.order_items i where i.order_id = o.id and not i.is_voided;

  v_order := v -> 'order';
  v_order := v_order || jsonb_build_object(
    'session_id', o.session_id, 'priority', o.priority, 'guests', o.guests, 'source', o.source,
    'rescheduled_count', o.rescheduled_count,
    'rider', case when o.rider_name is not null
                       and (p_staff or o.status in ('out_for_delivery', 'served', 'completed'))
                  then jsonb_build_object('name', o.rider_name, 'phone', o.rider_phone,
                                          'ref', o.delivery_ref, 'assigned_at', o.rider_assigned_at) end);

  if p_staff then
    if auth.uid() is not null then
      v_contacts := public.member_has_permission(o.business_id, 'customers.contact');
    end if;
    v_order := v_order || jsonb_build_object(
      'assigned_to', o.assigned_to,
      'assigned_to_name', (select p.full_name from public.profiles p where p.id = o.assigned_to),
      'created_by_name', (select p.full_name from public.profiles p where p.id = o.created_by),
      'accepted_by_name', (select p.full_name from public.profiles p where p.id = o.accepted_by),
      'served_by_name', (select p.full_name from public.profiles p where p.id = o.served_by),
      'rider_id', o.rider_id,
      'table_names', case when o.session_id is null then null else
          (select coalesce(jsonb_agg(t.name order by t.name), '[]'::jsonb)
             from public.table_session_tables st join public.restaurant_tables t on t.id = st.table_id
            where st.session_id = o.session_id and st.is_open) end);
    if not v_contacts then
      v_order := v_order || jsonb_build_object('customer_phone', null, 'customer_email', null);
      v_order := jsonb_set(v_order, '{delivery}',
        (v_order -> 'delivery') || jsonb_build_object('thana', null, 'area', null, 'address', null, 'instructions', null));
    end if;
  end if;

  v_window := o.scheduled_for is not null and s.scheduled_change_cutoff_min > 0
              and now() <= o.scheduled_for - make_interval(mins => s.scheduled_change_cutoff_min);
  v_dine := o.order_type = 'dine_in' and o.table_id is not null and o.status not in ('cancelled', 'rejected', 'completed');
  v_can := jsonb_build_object(
    'cancel', (v -> 'can' ->> 'cancel')::boolean
              or (s.customer_can_cancel and o.status = 'confirmed' and v_window and o.amount_paid = 0),
    'reschedule', o.scheduled_for is not null and o.order_type <> 'dine_in' and s.customer_can_reschedule
                  and o.rescheduled_count < 3
                  and (o.status in ('pending_payment', 'new') or (o.status = 'confirmed' and v_window)),
    'change_until', case when o.scheduled_for is not null and s.scheduled_change_cutoff_min > 0
                         then o.scheduled_for - make_interval(mins => s.scheduled_change_cutoff_min) end,
    'call_waiter', v_dine and s.call_waiter_enabled,
    'request_bill', v_dine and s.request_bill_enabled and o.status <> 'pending_payment',
    'open_requests', case when v_dine then
        (select coalesce(jsonb_agg(r.kind), '[]'::jsonb) from public.service_requests r
          where r.table_id = o.table_id and r.status in ('open', 'acknowledged')) else '[]'::jsonb end);

  return jsonb_set(jsonb_set(jsonb_set(v, '{order}', v_order), '{items}', v_items),
                   '{can}', (v -> 'can') || v_can);
end;
$$;

-- The lines of an earlier order, ready to put on a new one (prices are looked up again)
create or replace function public.get_reorder_lines(p_order_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  o public.orders%rowtype;
begin
  select * into o from public.orders where id = p_order_id;
  if not found or auth.uid() is null or not public.is_business_member(o.business_id)
     or not public.can_access_branch(o.branch_id) then
    return jsonb_build_object('error', 'not_found');
  end if;
  return jsonb_build_object(
    'order_type', o.order_type,
    'lines', coalesce((
      select jsonb_agg(jsonb_build_object(
               'item_id', i.item_id, 'quantity', i.quantity, 'note', i.note,
               'name_en', i.name_en, 'name_bn', i.name_bn,
               'option_ids', (select coalesce(jsonb_agg(op ->> 'option_id'), '[]'::jsonb)
                                from jsonb_array_elements(i.options) op)
             ) order by i.line_no)
        from public.order_items i
       where i.order_id = o.id and not i.is_voided and i.item_id is not null), '[]'::jsonb));
end;
$$;

-- ----------------------------------------------------------------------------
-- Privileges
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
         'get_kitchen_board','set_item_status','set_order_priority','get_kitchen_setup','set_station_categories',
         'get_availability_board','get_kitchen_performance','assign_rider','dispatch_order','get_delivery_board',
         'get_delivery_stats','reschedule_order_staff','get_scheduled_orders','get_reorder_lines'])
  loop
    execute format('revoke all on function %s from public, anon', r.sig);
    execute format('grant execute on function %s to authenticated', r.sig);
  end loop;

  -- Customers: no sign in
  for r in
    select p.oid::regprocedure as sig
      from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public'
       and p.proname = any (array['reschedule_order_customer','cancel_order_customer','get_order_slots'])
  loop
    execute format('revoke all on function %s from public', r.sig);
    execute format('grant execute on function %s to anon, authenticated', r.sig);
  end loop;

  -- Internal, including the originals that the wrappers call
  for r in
    select p.oid::regprocedure as sig
      from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public'
       and p.proname = any (array[
         '_order_items_set_station','_advance_order','_sync_order_from_items','_assign_rider','_slot_load',
         '_compute_order','_compute_order_base','_get_order_slots_base','_staff_quote','_reschedule_core',
         '_enqueue_reschedule_notification','_cancel_order_customer_base','_order_view','_order_view_base'])
  loop
    execute format('revoke all on function %s from public, anon, authenticated', r.sig);
  end loop;
end;
$$;
