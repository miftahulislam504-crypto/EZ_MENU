-- =============================================================================
-- EZ Menu - Phase 3: Tables, floors, the table bill and the waiter workflow
--
-- A "sitting" (table_sessions) is the guests at one or more tables and their bill.
-- Orders reach it by themselves: a dine-in order for a table joins the sitting that is
-- open at that table, or opens one. Everything the bill needs is computed from the
-- orders, so nothing here can drift from them.
--
--   Floor plan and tables
--     get_table_board        floors, tables with live status, sitting summary, requests
--     save_floor_layout      positions of tables on a floor grid
--     set_table_status       available, cleaning or reserved (only when nobody sits)
--     assign_table_waiter    default waiter of a table
--   Sittings
--     open_table_session, update_table_session, close_table_session
--     merge_table_into_session, release_session_table, transfer_session_table
--     get_table_session      the bill: orders, items, payments, totals
--   Taking orders
--     create_staff_order     for guests at the table, on the phone or at the counter
--     add_order_items        add dishes to an order that is not ready yet
--     assign_order           who looks after an order
--   Paying
--     record_session_payment pay all or part of the table bill
--     quote_items_payment, record_items_payment    pay for chosen items (split by item)
--     set_bill_requested     mark that the bill was asked for or brought
--   Table service (customer and staff)
--     get_table_service, create_service_request    call waiter, request bill
--     update_service_request, list_service_requests
--   Waiter
--     get_waiter_board, get_waiter_performance
-- =============================================================================

-- ----------------------------------------------------------------------------
-- A floor grid cannot shrink under the tables on it
-- ----------------------------------------------------------------------------
create or replace function public._floors_check_grid()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if exists (
    select 1 from public.restaurant_tables t
     where t.floor_id = new.id and t.pos_x is not null and t.pos_y is not null
       and (t.pos_x + t.span_w > new.grid_cols or t.pos_y + t.span_h > new.grid_rows)
  ) then
    raise exception 'Move the tables inside the new size first';
  end if;
  return new;
end;
$$;

create trigger floors_check_grid
  before update of grid_cols, grid_rows on public.floors
  for each row execute function public._floors_check_grid();

-- ----------------------------------------------------------------------------
-- Staff orders use the same pricing as customers. These checks exist to protect the
-- guest from an order the restaurant cannot make; they do not apply to the restaurant
-- itself: opening hours, a paused online menu, minimum amounts and lead times.
-- ----------------------------------------------------------------------------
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
     'closed_at_time', 'schedule_not_allowed', 'menu_unpublished']);
  return jsonb_set(
           jsonb_set(v_q, '{blockers}', v_b),
           '{ok}',
           to_jsonb(jsonb_array_length(v_b) = 0 and jsonb_array_length(coalesce(v_q -> 'issues', '[]'::jsonb)) = 0));
end;
$$;

-- The price the staff order builder shows while dishes are being added. It is the same
-- calculation create_staff_order uses, so the total on screen is the total that is saved.
create or replace function public.quote_staff_order(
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
  v_business uuid := public.business_of_branch(p_branch_id);
begin
  if v_business is null or auth.uid() is null or not public.can_create_orders(v_business)
     or not public.can_access_branch(p_branch_id) then
    raise exception 'You do not have permission to take orders';
  end if;
  return public._staff_quote(p_branch_id, p_order_type, p_lines, p_zone_id, p_scheduled_for);
end;
$$;

-- ----------------------------------------------------------------------------
-- Loading a sitting for a signed-in member (raises when it is not theirs)
-- ----------------------------------------------------------------------------
create or replace function public._load_session(p_session_id uuid, p_lock boolean default false)
returns public.table_sessions
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  s public.table_sessions%rowtype;
begin
  if p_lock then
    select * into s from public.table_sessions where id = p_session_id for update;
  else
    select * into s from public.table_sessions where id = p_session_id;
  end if;
  if not found or auth.uid() is null
     or not public.is_business_member(s.business_id)
     or not public.can_access_branch(s.branch_id) then
    raise exception 'Table not found';
  end if;
  return s;
end;
$$;

create or replace function public._is_waiter(p_business_id uuid, p_user_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (select 1 from public.business_members m
                  where m.business_id = p_business_id and m.user_id = p_user_id
                    and m.is_active and m.role = 'waiter');
$$;

-- A person who can be put in charge of tables and orders.
create or replace function public._assert_assignable(p_business_id uuid, p_branch_id uuid, p_user_id uuid)
returns void
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  if p_user_id is null then
    return;
  end if;
  if not exists (
       select 1 from public.business_members m
        where m.business_id = p_business_id and m.user_id = p_user_id and m.is_active
          and (m.role = 'owner'
               or not exists (select 1 from public.member_branches mb
                               where mb.business_id = m.business_id and mb.user_id = m.user_id)
               or exists (select 1 from public.member_branches mb
                           where mb.user_id = m.user_id and mb.branch_id = p_branch_id))) then
    raise exception 'That person is not on the team of this branch';
  end if;
end;
$$;

-- ----------------------------------------------------------------------------
-- Orders join the sitting of their table
-- ----------------------------------------------------------------------------
create or replace function public._orders_attach_session()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_session uuid;
  v_table public.restaurant_tables%rowtype;
begin
  if new.order_type <> 'dine_in' or new.table_id is null or new.session_id is not null then
    return new;
  end if;
  select s.id into v_session
    from public.table_session_tables st
    join public.table_sessions s on s.id = st.session_id
   where st.table_id = new.table_id and st.is_open and s.status = 'open';
  if v_session is null then
    select * into v_table from public.restaurant_tables where id = new.table_id;
    begin
      insert into public.table_sessions (business_id, branch_id, table_id, table_name, guests, waiter_id, source, opened_by)
      values (new.business_id, new.branch_id, new.table_id, v_table.name, new.guests,
              coalesce(v_table.assigned_waiter_id,
                       case when new.source = 'staff' and new.created_by is not null
                                 and public._is_waiter(new.business_id, new.created_by)
                            then new.created_by end),
              new.source, new.created_by)
      returning id into v_session;
      insert into public.table_session_tables (session_id, table_id) values (v_session, new.table_id);
      update public.restaurant_tables
         set manual_status = null, manual_note = null, reserved_for = null, status_changed_at = now()
       where id = new.table_id;
    exception when unique_violation then
      -- Another order opened the sitting a moment earlier.
      select s.id into v_session
        from public.table_session_tables st
        join public.table_sessions s on s.id = st.session_id
       where st.table_id = new.table_id and st.is_open and s.status = 'open';
    end;
  end if;
  new.session_id := v_session;
  return new;
end;
$$;

create trigger orders_attach_session
  before insert on public.orders
  for each row execute function public._orders_attach_session();

-- ----------------------------------------------------------------------------
-- Closing a sitting
-- ----------------------------------------------------------------------------
create or replace function public._session_close(p_session_id uuid, p_by uuid, p_reason text)
returns void
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  s public.table_sessions%rowtype;
begin
  select * into s from public.table_sessions where id = p_session_id and status = 'open' for update;
  if not found then
    return;
  end if;
  update public.restaurant_tables t
     set manual_status = 'cleaning', manual_note = null, reserved_for = null, status_changed_at = now()
    from public.table_session_tables st
   where st.session_id = s.id and st.is_open and t.id = st.table_id;
  update public.table_session_tables set is_open = false where session_id = s.id and is_open;
  update public.table_sessions
     set status = 'closed', closed_at = now(), closed_by = p_by, close_reason = left(p_reason, 200)
   where id = s.id;
  update public.service_requests
     set status = 'done', done_at = now(), done_by = p_by
   where session_id = s.id and status in ('open', 'acknowledged');
end;
$$;

-- When the last order of a sitting is finished and paid, the table is cleared by itself.
create or replace function public._session_try_close(p_session_id uuid)
returns void
language plpgsql
volatile
security definer
set search_path = public
as $$
begin
  if not exists (select 1 from public.table_sessions where id = p_session_id and status = 'open') then
    return;
  end if;
  if exists (select 1 from public.orders
              where session_id = p_session_id and status not in ('completed', 'cancelled', 'rejected')) then
    return;
  end if;
  if not exists (select 1 from public.orders where session_id = p_session_id and status = 'completed') then
    return;
  end if;
  perform public._session_close(p_session_id, auth.uid(), 'Bill settled');
end;
$$;

create or replace function public._orders_session_settle()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.session_id is not null
     and new.status in ('completed', 'cancelled', 'rejected')
     and old.status is distinct from new.status then
    perform public._session_try_close(new.session_id);
  end if;
  return null;
end;
$$;

create trigger orders_session_settle
  after update on public.orders
  for each row execute function public._orders_session_settle();

-- ----------------------------------------------------------------------------
-- The sitting as one document: tables, orders with items, payments, totals
-- ----------------------------------------------------------------------------
create or replace function public._session_view(p_session_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  s public.table_sessions%rowtype;
  v_currency text;
  v_orders jsonb;
  v_money jsonb;
begin
  select * into s from public.table_sessions where id = p_session_id;
  if not found then
    return jsonb_build_object('error', 'not_found');
  end if;
  select b.currency into v_currency from public.businesses b where b.id = s.business_id;

  select coalesce(jsonb_agg(jsonb_build_object(
           'id', o.id, 'order_no', o.order_no, 'order_type', o.order_type, 'status', o.status,
           'placed_at', o.placed_at, 'ready_at', o.ready_at, 'served_at', o.served_at, 'source', o.source,
           'subtotal', o.subtotal, 'service_charge', o.service_charge, 'tax_total', o.tax_total, 'total', o.total,
           'amount_paid', o.amount_paid, 'amount_refunded', o.amount_refunded,
           'due', greatest(o.total - o.amount_paid + o.amount_refunded, 0),
           'payment_status', o.payment_status, 'note', o.note, 'table_name', o.table_name,
           'created_by_name', (select p.full_name from public.profiles p where p.id = o.created_by),
           'items', (select coalesce(jsonb_agg(jsonb_build_object(
                        'id', i.id, 'line_no', i.line_no, 'item_id', i.item_id,
                        'name_en', i.name_en, 'name_bn', i.name_bn, 'quantity', i.quantity,
                        'unit_price', i.unit_price, 'line_total', i.line_total, 'options', i.options,
                        'note', i.note, 'item_status', i.item_status, 'is_addition', i.is_addition,
                        'settled', i.settled_payment_id is not null) order by i.line_no), '[]'::jsonb)
                       from public.order_items i where i.order_id = o.id and not i.is_voided)
         ) order by o.order_no), '[]'::jsonb)
    into v_orders
    from public.orders o
   where o.session_id = s.id and o.status not in ('cancelled', 'rejected');

  select jsonb_build_object(
           'subtotal', coalesce(sum(o.subtotal), 0),
           'service_charge', coalesce(sum(o.service_charge), 0),
           'tax_total', coalesce(sum(o.tax_total), 0),
           'total', coalesce(sum(o.total), 0),
           'paid', coalesce(sum(o.amount_paid), 0),
           'refunded', coalesce(sum(o.amount_refunded), 0),
           'due', coalesce(sum(greatest(o.total - o.amount_paid + o.amount_refunded, 0)), 0),
           'currency', v_currency)
    into v_money
    from public.orders o
   where o.session_id = s.id and o.status not in ('cancelled', 'rejected');

  return jsonb_build_object(
    'session', jsonb_build_object(
      'id', s.id, 'branch_id', s.branch_id, 'status', s.status, 'guests', s.guests,
      'table_id', s.table_id, 'table_name', s.table_name,
      'waiter_id', s.waiter_id,
      'waiter_name', (select p.full_name from public.profiles p where p.id = s.waiter_id),
      'source', s.source, 'opened_at', s.opened_at,
      'bill_requested_at', s.bill_requested_at, 'bill_requested_by', s.bill_requested_by,
      'bill_presented_at', s.bill_presented_at,
      'closed_at', s.closed_at, 'close_reason', s.close_reason, 'note', s.note),
    'tables', (select coalesce(jsonb_agg(jsonb_build_object(
                  'id', t.id, 'name', t.name, 'is_open', st.is_open) order by t.name), '[]'::jsonb)
                 from public.table_session_tables st
                 join public.restaurant_tables t on t.id = st.table_id
                where st.session_id = s.id),
    'orders', v_orders,
    'cancelled_count', (select count(*) from public.orders o
                         where o.session_id = s.id and o.status in ('cancelled', 'rejected')),
    'money', v_money,
    'payments', (select coalesce(jsonb_agg(jsonb_build_object(
                    'id', p.id, 'order_no', o.order_no, 'kind', p.kind, 'method', p.method, 'amount', p.amount,
                    'reference', p.reference, 'created_at', p.created_at,
                    'received_by', (select pr.full_name from public.profiles pr where pr.id = p.received_by)
                  ) order by p.created_at), '[]'::jsonb)
                   from public.payments p
                   join public.orders o on o.id = p.order_id
                  where o.session_id = s.id and p.status = 'succeeded'),
    'requests', (select coalesce(jsonb_agg(jsonb_build_object(
                    'id', r.id, 'kind', r.kind, 'status', r.status, 'created_at', r.created_at
                  ) order by r.created_at), '[]'::jsonb)
                   from public.service_requests r
                  where r.session_id = s.id and r.status in ('open', 'acknowledged')));
end;
$$;

create or replace function public.get_table_session(p_session_id uuid)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
begin
  perform public._load_session(p_session_id);
  return public._session_view(p_session_id);
end;
$$;

-- ----------------------------------------------------------------------------
-- The table board
-- ----------------------------------------------------------------------------
create or replace function public.get_table_board(p_branch_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_business uuid := public.business_of_branch(p_branch_id);
  v_tables jsonb;
  v_floors jsonb;
  v_requests jsonb;
begin
  if auth.uid() is null or v_business is null
     or not public.is_business_member(v_business) or not public.can_access_branch(p_branch_id) then
    return jsonb_build_object('error', 'not_allowed');
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
           'id', f.id, 'name_en', f.name_en, 'name_bn', f.name_bn, 'grid_cols', f.grid_cols,
           'grid_rows', f.grid_rows, 'sort_order', f.sort_order, 'is_active', f.is_active
         ) order by f.sort_order, f.created_at), '[]'::jsonb)
    into v_floors
    from public.floors f where f.branch_id = p_branch_id and f.is_active;

  select coalesce(jsonb_agg(row_json order by sort_key, name_key), '[]'::jsonb) into v_tables
  from (
    select t.sort_order as sort_key, t.name as name_key,
           jsonb_build_object(
             'id', t.id, 'name', t.name, 'capacity', t.capacity, 'floor_id', t.floor_id, 'zone', t.zone,
             'pos_x', t.pos_x, 'pos_y', t.pos_y, 'span_w', t.span_w, 'span_h', t.span_h, 'shape', t.shape,
             'assigned_waiter_id', t.assigned_waiter_id,
             'status', case
                         when sess.id is not null and sess.bill_requested_at is not null then 'bill_requested'
                         when sess.id is not null then 'occupied'
                         when t.manual_status is not null then t.manual_status
                         else 'available' end,
             'manual_note', t.manual_note, 'reserved_for', t.reserved_for,
             'since', case when sess.id is not null then sess.opened_at else t.status_changed_at end,
             'session', case when sess.id is null then null else jsonb_build_object(
                'id', sess.id, 'guests', sess.guests, 'opened_at', sess.opened_at,
                'table_id', sess.table_id, 'table_name', sess.table_name,
                'waiter_id', sess.waiter_id,
                'waiter_name', (select p.full_name from public.profiles p where p.id = sess.waiter_id),
                'bill_requested_at', sess.bill_requested_at, 'bill_presented_at', sess.bill_presented_at,
                'order_count', agg.order_count, 'ready_count', agg.ready_count, 'new_count', agg.new_count,
                'total', agg.total, 'due', agg.due,
                'tables', (select coalesce(jsonb_agg(t2.name order by t2.name), '[]'::jsonb)
                             from public.table_session_tables st2
                             join public.restaurant_tables t2 on t2.id = st2.table_id
                            where st2.session_id = sess.id and st2.is_open)) end,
             'requests', (select coalesce(jsonb_agg(jsonb_build_object(
                             'id', r.id, 'kind', r.kind, 'status', r.status, 'created_at', r.created_at
                           ) order by r.created_at), '[]'::jsonb)
                            from public.service_requests r
                           where r.table_id = t.id and r.status in ('open', 'acknowledged'))
           ) as row_json
      from public.restaurant_tables t
      left join lateral (
        select s.* from public.table_session_tables st
          join public.table_sessions s on s.id = st.session_id
         where st.table_id = t.id and st.is_open and s.status = 'open'
         limit 1) sess on true
      left join lateral (
        select count(*) filter (where o.status not in ('cancelled', 'rejected')) as order_count,
               count(*) filter (where o.status = 'ready') as ready_count,
               count(*) filter (where o.status in ('new', 'pending_payment')) as new_count,
               coalesce(sum(o.total) filter (where o.status not in ('cancelled', 'rejected')), 0) as total,
               coalesce(sum(greatest(o.total - o.amount_paid + o.amount_refunded, 0))
                        filter (where o.status not in ('cancelled', 'rejected')), 0) as due
          from public.orders o where o.session_id = sess.id) agg on true
     where t.branch_id = p_branch_id and t.is_active
  ) x;

  select coalesce(jsonb_agg(jsonb_build_object(
           'id', r.id, 'kind', r.kind, 'status', r.status, 'table_id', r.table_id,
           'table_name', coalesce(t.name, r.table_name), 'created_at', r.created_at, 'note', r.note
         ) order by r.created_at), '[]'::jsonb)
    into v_requests
    from public.service_requests r
    left join public.restaurant_tables t on t.id = r.table_id
   where r.branch_id = p_branch_id and r.status in ('open', 'acknowledged');

  return jsonb_build_object('floors', v_floors, 'tables', v_tables, 'requests', v_requests);
end;
$$;

-- ----------------------------------------------------------------------------
-- Floor plan: where each table stands on its floor
--   p_positions: [{"table_id", "floor_id", "pos_x", "pos_y", "span_w", "span_h", "shape"}]
--   A null pos_x removes the table from the plan (it stays in the list view).
-- ----------------------------------------------------------------------------
create or replace function public.save_floor_layout(p_branch_id uuid, p_positions jsonb)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  v_business uuid := public.business_of_branch(p_branch_id);
  r record;
  v_table public.restaurant_tables%rowtype;
  v_floor public.floors%rowtype;
  v_x int; v_y int; v_w int; v_h int;
  v_shape text;
  v_floor_id uuid;
begin
  if v_business is null or auth.uid() is null or not public.can_manage_operations(v_business)
     or not public.can_access_branch(p_branch_id) then
    raise exception 'You do not have permission to change the floor plan';
  end if;
  if p_positions is null or jsonb_typeof(p_positions) <> 'array' then
    raise exception 'Nothing to save';
  end if;

  for r in select value from jsonb_array_elements(p_positions) loop
    select * into v_table from public.restaurant_tables
     where id = public.safe_uuid(r.value ->> 'table_id') and branch_id = p_branch_id for update;
    if not found then
      raise exception 'A table on the plan no longer exists';
    end if;
    v_floor_id := public.safe_uuid(r.value ->> 'floor_id');
    v_x := public.safe_int(r.value ->> 'pos_x');
    v_y := public.safe_int(r.value ->> 'pos_y');
    v_w := coalesce(public.safe_int(r.value ->> 'span_w'), 1);
    v_h := coalesce(public.safe_int(r.value ->> 'span_h'), 1);
    v_shape := coalesce(nullif(r.value ->> 'shape', ''), 'square');
    if v_shape not in ('square', 'round', 'wide') then
      raise exception 'Unknown table shape';
    end if;
    if v_w < 1 or v_w > 6 or v_h < 1 or v_h > 6 then
      raise exception 'A table can cover 1 to 6 cells';
    end if;
    if v_x is null or v_y is null then
      update public.restaurant_tables
         set pos_x = null, pos_y = null, span_w = v_w, span_h = v_h, shape = v_shape
       where id = v_table.id;
      continue;
    end if;
    if v_floor_id is null then
      raise exception 'Choose a floor for the table %', v_table.name;
    end if;
    select * into v_floor from public.floors where id = v_floor_id and branch_id = p_branch_id;
    if not found then
      raise exception 'That floor does not exist';
    end if;
    if v_x < 0 or v_y < 0 or v_x + v_w > v_floor.grid_cols or v_y + v_h > v_floor.grid_rows then
      raise exception 'The table % is outside the floor', v_table.name;
    end if;
    update public.restaurant_tables
       set floor_id = v_floor_id, pos_x = v_x, pos_y = v_y, span_w = v_w, span_h = v_h, shape = v_shape
     where id = v_table.id;
  end loop;

  select a.name || ' and ' || b.name into v_shape
    from public.restaurant_tables a
    join public.restaurant_tables b
      on b.floor_id = a.floor_id and b.id > a.id and b.is_active
     and a.pos_x < b.pos_x + b.span_w and b.pos_x < a.pos_x + a.span_w
     and a.pos_y < b.pos_y + b.span_h and b.pos_y < a.pos_y + a.span_h
   where a.branch_id = p_branch_id and a.is_active and a.pos_x is not null and b.pos_x is not null
   limit 1;
  if v_shape is not null then
    raise exception 'Tables overlap: %', v_shape;
  end if;

  perform public._log_activity(v_business, p_branch_id, 'floor.layout', 'branch', p_branch_id,
    'Saved the floor plan', '{}'::jsonb);
  return public.get_table_board(p_branch_id);
end;
$$;

-- ----------------------------------------------------------------------------
-- Table status by hand: available, cleaning, reserved (only when nobody sits)
-- ----------------------------------------------------------------------------
create or replace function public.set_table_status(
  p_table_id uuid,
  p_status text,
  p_note text default null,
  p_reserved_for timestamptz default null
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  t public.restaurant_tables%rowtype;
  v_business uuid;
begin
  select * into t from public.restaurant_tables where id = p_table_id for update;
  if not found then
    raise exception 'Table not found';
  end if;
  v_business := public.business_of_branch(t.branch_id);
  if auth.uid() is null or not public.can_operate_tables(v_business) or not public.can_access_branch(t.branch_id) then
    raise exception 'You do not have permission to change tables';
  end if;
  if p_status not in ('available', 'cleaning', 'reserved') then
    raise exception 'Choose available, cleaning or reserved';
  end if;
  if exists (select 1 from public.table_session_tables where table_id = t.id and is_open) then
    raise exception 'Guests are seated at this table. Close the table first';
  end if;
  update public.restaurant_tables
     set manual_status = case when p_status = 'available' then null else p_status end,
         manual_note = case when p_status = 'reserved' then nullif(left(btrim(coalesce(p_note, '')), 120), '') else null end,
         reserved_for = case when p_status = 'reserved' then p_reserved_for else null end,
         status_changed_at = now()
   where id = t.id;
  perform public._log_activity(v_business, t.branch_id, 'table.status', 'table', t.id,
    'Marked table ' || t.name || ' as ' || p_status, jsonb_build_object('status', p_status));
  return public.get_table_board(t.branch_id);
end;
$$;

create or replace function public.assign_table_waiter(p_table_id uuid, p_user_id uuid)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  t public.restaurant_tables%rowtype;
  v_business uuid;
begin
  select * into t from public.restaurant_tables where id = p_table_id for update;
  if not found then
    raise exception 'Table not found';
  end if;
  v_business := public.business_of_branch(t.branch_id);
  if auth.uid() is null or not public.can_operate_tables(v_business) or not public.can_access_branch(t.branch_id) then
    raise exception 'You do not have permission to assign waiters';
  end if;
  perform public._assert_assignable(v_business, t.branch_id, p_user_id);
  update public.restaurant_tables set assigned_waiter_id = p_user_id where id = t.id;
  update public.table_sessions set waiter_id = p_user_id
   where status = 'open' and id in (select session_id from public.table_session_tables
                                     where table_id = t.id and is_open);
  perform public._log_activity(v_business, t.branch_id, 'table.waiter', 'table', t.id,
    case when p_user_id is null then 'Removed the waiter of table ' || t.name
         else 'Assigned a waiter to table ' || t.name end,
    jsonb_build_object('waiter_id', p_user_id));
  return public.get_table_board(t.branch_id);
end;
$$;

-- ----------------------------------------------------------------------------
-- Sittings
-- ----------------------------------------------------------------------------
create or replace function public.open_table_session(p_table_id uuid, p_guests int default null, p_waiter_id uuid default null)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  t public.restaurant_tables%rowtype;
  v_business uuid;
  v_session uuid;
  v_waiter uuid;
begin
  select * into t from public.restaurant_tables where id = p_table_id for update;
  if not found or not t.is_active then
    raise exception 'Table not found';
  end if;
  v_business := public.business_of_branch(t.branch_id);
  if auth.uid() is null or not public.can_operate_tables(v_business) or not public.can_access_branch(t.branch_id) then
    raise exception 'You do not have permission to seat guests';
  end if;
  if p_guests is not null and (p_guests < 1 or p_guests > 200) then
    raise exception 'Guests must be from 1 to 200';
  end if;
  if exists (select 1 from public.table_session_tables where table_id = t.id and is_open) then
    raise exception 'This table already has guests';
  end if;
  perform public._assert_assignable(v_business, t.branch_id, p_waiter_id);
  v_waiter := coalesce(p_waiter_id, t.assigned_waiter_id,
                       case when public._is_waiter(v_business, auth.uid()) then auth.uid() end);

  insert into public.table_sessions (business_id, branch_id, table_id, table_name, guests, waiter_id, source, opened_by)
  values (v_business, t.branch_id, t.id, t.name, p_guests, v_waiter, 'staff', auth.uid())
  returning id into v_session;
  insert into public.table_session_tables (session_id, table_id) values (v_session, t.id);
  update public.restaurant_tables
     set manual_status = null, manual_note = null, reserved_for = null, status_changed_at = now()
   where id = t.id;
  perform public._log_activity(v_business, t.branch_id, 'table.opened', 'session', v_session,
    'Seated guests at table ' || t.name, jsonb_build_object('guests', p_guests));
  return public._session_view(v_session);
end;
$$;

create or replace function public.update_table_session(
  p_session_id uuid,
  p_guests int default null,
  p_waiter_id uuid default null,
  p_note text default null,
  p_clear_waiter boolean default false
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  s public.table_sessions%rowtype := public._load_session(p_session_id, true);
begin
  if not public.can_operate_tables(s.business_id) then
    raise exception 'You do not have permission to change tables';
  end if;
  if s.status <> 'open' then
    raise exception 'This table is already closed';
  end if;
  if p_guests is not null and (p_guests < 1 or p_guests > 200) then
    raise exception 'Guests must be from 1 to 200';
  end if;
  perform public._assert_assignable(s.business_id, s.branch_id, p_waiter_id);
  update public.table_sessions
     set guests = coalesce(p_guests, guests),
         waiter_id = case when p_clear_waiter then null else coalesce(p_waiter_id, waiter_id) end,
         note = case when p_note is null then note else nullif(left(btrim(p_note), 200), '') end
   where id = s.id;
  if p_waiter_id is not null or p_clear_waiter then
    perform public._log_activity(s.business_id, s.branch_id, 'table.waiter', 'session', s.id,
      'Changed the waiter of table ' || coalesce(s.table_name, ''), jsonb_build_object('waiter_id', p_waiter_id));
  end if;
  return public._session_view(s.id);
end;
$$;

create or replace function public.close_table_session(p_session_id uuid, p_reason text default null)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  s public.table_sessions%rowtype := public._load_session(p_session_id, true);
begin
  if not public.can_operate_tables(s.business_id) then
    raise exception 'You do not have permission to clear tables';
  end if;
  if s.status <> 'open' then
    raise exception 'This table is already closed';
  end if;
  if exists (select 1 from public.orders
              where session_id = s.id and status not in ('completed', 'cancelled', 'rejected')) then
    raise exception 'Finish or cancel the open orders before clearing the table';
  end if;
  perform public._session_close(s.id, auth.uid(), coalesce(nullif(btrim(p_reason), ''), 'Cleared by staff'));
  perform public._log_activity(s.business_id, s.branch_id, 'table.closed', 'session', s.id,
    'Cleared table ' || coalesce(s.table_name, ''), '{}'::jsonb);
  return public._session_view(s.id);
end;
$$;

-- Join another table to this sitting (a big party). If that table had its own sitting,
-- its orders move over and the two bills become one.
create or replace function public.merge_table_into_session(p_session_id uuid, p_table_id uuid)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  s public.table_sessions%rowtype := public._load_session(p_session_id, true);
  t public.restaurant_tables%rowtype;
  v_other uuid;
  r record;
begin
  if not public.can_operate_tables(s.business_id) then
    raise exception 'You do not have permission to merge tables';
  end if;
  if s.status <> 'open' then
    raise exception 'This table is already closed';
  end if;
  select * into t from public.restaurant_tables
   where id = p_table_id and branch_id = s.branch_id and is_active for update;
  if not found then
    raise exception 'Table not found';
  end if;
  if exists (select 1 from public.table_session_tables where session_id = s.id and table_id = t.id and is_open) then
    raise exception 'This table is already part of the sitting';
  end if;

  select st.session_id into v_other
    from public.table_session_tables st
    join public.table_sessions o on o.id = st.session_id and o.status = 'open'
   where st.table_id = t.id and st.is_open
   for update of o;
  if v_other is not null then
    update public.orders set session_id = s.id where session_id = v_other;
    update public.service_requests set session_id = s.id where session_id = v_other;
    update public.table_session_tables set is_open = false where session_id = v_other and table_id <> t.id;
    delete from public.table_session_tables where session_id = v_other and table_id = t.id;
    update public.table_sessions
       set status = 'merged', merged_into = s.id, closed_at = now(), closed_by = auth.uid(),
           close_reason = 'Merged into ' || coalesce(s.table_name, 'another table')
     where id = v_other;
    -- The other sitting may have used several tables; they all join this one.
    for r in select table_id from public.table_session_tables where session_id = v_other loop
      insert into public.table_session_tables (session_id, table_id, is_open)
      values (s.id, r.table_id, true)
      on conflict (session_id, table_id) do update set is_open = true;
    end loop;
  end if;
  insert into public.table_session_tables (session_id, table_id, is_open)
  values (s.id, t.id, true)
  on conflict (session_id, table_id) do update set is_open = true;
  update public.restaurant_tables
     set manual_status = null, manual_note = null, reserved_for = null, status_changed_at = now()
   where id = t.id;

  for r in select id, business_id from public.orders where session_id = s.id loop
    perform public._add_order_event(r.id, r.business_id, 'table', null, null, 'staff', auth.uid(),
      'Table ' || t.name || ' joined this table', '{}'::jsonb);
  end loop;
  perform public._log_activity(s.business_id, s.branch_id, 'table.merged', 'session', s.id,
    'Joined table ' || t.name || ' with ' || coalesce(s.table_name, 'a table'),
    jsonb_build_object('table_id', t.id, 'merged_session', v_other));
  return public._session_view(s.id);
end;
$$;

-- Take one table out of a sitting that uses several.
create or replace function public.release_session_table(p_session_id uuid, p_table_id uuid)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  s public.table_sessions%rowtype := public._load_session(p_session_id, true);
  t public.restaurant_tables%rowtype;
  v_next public.restaurant_tables%rowtype;
begin
  if not public.can_operate_tables(s.business_id) then
    raise exception 'You do not have permission to change tables';
  end if;
  if s.status <> 'open' then
    raise exception 'This table is already closed';
  end if;
  select * into t from public.restaurant_tables where id = p_table_id and branch_id = s.branch_id;
  if not found or not exists (select 1 from public.table_session_tables
                               where session_id = s.id and table_id = t.id and is_open) then
    raise exception 'That table is not part of the sitting';
  end if;
  if (select count(*) from public.table_session_tables where session_id = s.id and is_open) < 2 then
    raise exception 'This is the only table. Clear the table instead';
  end if;
  update public.table_session_tables set is_open = false where session_id = s.id and table_id = t.id;
  update public.restaurant_tables
     set manual_status = 'cleaning', manual_note = null, reserved_for = null, status_changed_at = now()
   where id = t.id;
  if s.table_id = t.id then
    select rt.* into v_next from public.table_session_tables st
      join public.restaurant_tables rt on rt.id = st.table_id
     where st.session_id = s.id and st.is_open order by rt.name limit 1;
    update public.table_sessions set table_id = v_next.id, table_name = v_next.name where id = s.id;
  end if;
  perform public._log_activity(s.business_id, s.branch_id, 'table.released', 'session', s.id,
    'Released table ' || t.name, jsonb_build_object('table_id', t.id));
  return public._session_view(s.id);
end;
$$;

-- Move guests to another free table.
create or replace function public.transfer_session_table(p_session_id uuid, p_from_table_id uuid, p_to_table_id uuid)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  s public.table_sessions%rowtype := public._load_session(p_session_id, true);
  v_from public.restaurant_tables%rowtype;
  v_to public.restaurant_tables%rowtype;
  r record;
begin
  if not public.can_operate_tables(s.business_id) then
    raise exception 'You do not have permission to move guests';
  end if;
  if s.status <> 'open' then
    raise exception 'This table is already closed';
  end if;
  if p_from_table_id = p_to_table_id then
    raise exception 'Choose a different table';
  end if;
  select * into v_from from public.restaurant_tables where id = p_from_table_id and branch_id = s.branch_id;
  if not found or not exists (select 1 from public.table_session_tables
                               where session_id = s.id and table_id = v_from.id and is_open) then
    raise exception 'The guests are not at that table';
  end if;
  select * into v_to from public.restaurant_tables
   where id = p_to_table_id and branch_id = s.branch_id and is_active for update;
  if not found then
    raise exception 'Table not found';
  end if;
  if exists (select 1 from public.table_session_tables where table_id = v_to.id and is_open) then
    raise exception 'The table % is not free', v_to.name;
  end if;

  update public.table_session_tables set is_open = false where session_id = s.id and table_id = v_from.id;
  insert into public.table_session_tables (session_id, table_id, is_open)
  values (s.id, v_to.id, true)
  on conflict (session_id, table_id) do update set is_open = true;
  update public.restaurant_tables
     set manual_status = 'cleaning', manual_note = null, reserved_for = null, status_changed_at = now()
   where id = v_from.id;
  update public.restaurant_tables
     set manual_status = null, manual_note = null, reserved_for = null, status_changed_at = now()
   where id = v_to.id;
  if s.table_id = v_from.id then
    update public.table_sessions set table_id = v_to.id, table_name = v_to.name where id = s.id;
  end if;
  update public.orders set table_id = v_to.id, table_name = v_to.name
   where session_id = s.id and table_id = v_from.id;
  for r in select id, business_id from public.orders where session_id = s.id loop
    perform public._add_order_event(r.id, r.business_id, 'table', null, null, 'staff', auth.uid(),
      'Moved from table ' || v_from.name || ' to ' || v_to.name, '{}'::jsonb);
  end loop;
  perform public._log_activity(s.business_id, s.branch_id, 'table.moved', 'session', s.id,
    'Moved guests from table ' || v_from.name || ' to ' || v_to.name,
    jsonb_build_object('from', v_from.id, 'to', v_to.id));
  return public._session_view(s.id);
end;
$$;

-- ----------------------------------------------------------------------------
-- Orders taken by staff
-- ----------------------------------------------------------------------------
create or replace function public.create_staff_order(
  p_branch_id uuid,
  p_order_type text,
  p_lines jsonb,
  p_table_id uuid default null,
  p_guests int default null,
  p_customer_name text default null,
  p_customer_phone text default null,
  p_note text default null,
  p_zone_id uuid default null,
  p_district text default null,
  p_thana text default null,
  p_area text default null,
  p_address text default null,
  p_delivery_instructions text default null,
  p_scheduled_for timestamptz default null,
  p_priority boolean default false,
  p_assigned_to uuid default null,
  p_client_request_id uuid default null
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  v_business uuid := public.business_of_branch(p_branch_id);
  v_set public.order_settings%rowtype;
  v_quote jsonb;
  v_blockers jsonb := '[]'::jsonb;
  v_table public.restaurant_tables%rowtype;
  v_existing public.orders%rowtype;
  v_order public.orders%rowtype;
  v_name text := nullif(left(btrim(coalesce(p_customer_name, '')), 120), '');
  v_phone text := public.normalize_bd_phone(p_customer_phone);
  v_note text := nullif(left(btrim(coalesce(p_note, '')), 500), '');
  v_address text := nullif(left(btrim(coalesce(p_address, '')), 300), '');
  v_zone_name text;
  v_line jsonb;
  v_n int := 0;
  v_eta int;
begin
  if v_business is null or auth.uid() is null or not public.can_create_orders(v_business)
     or not public.can_access_branch(p_branch_id) then
    raise exception 'You do not have permission to take orders';
  end if;

  if p_client_request_id is not null then
    select * into v_existing from public.orders
     where branch_id = p_branch_id and client_request_id = p_client_request_id;
    if found then
      return jsonb_build_object('ok', true, 'duplicate', true, 'order', jsonb_build_object(
        'id', v_existing.id, 'order_no', v_existing.order_no, 'status', v_existing.status,
        'total', v_existing.total, 'currency', v_existing.currency, 'session_id', v_existing.session_id));
    end if;
  end if;

  perform public._assert_assignable(v_business, p_branch_id, p_assigned_to);
  select * into v_set from public.order_settings where branch_id = p_branch_id;

  if p_order_type = 'dine_in' then
    if p_table_id is null then
      v_blockers := v_blockers || to_jsonb('table_required'::text);
    else
      select * into v_table from public.restaurant_tables
       where id = p_table_id and branch_id = p_branch_id and is_active;
      if not found then
        v_blockers := v_blockers || to_jsonb('table_invalid'::text);
      end if;
    end if;
    if p_scheduled_for is not null then
      v_blockers := v_blockers || to_jsonb('schedule_not_allowed'::text);
    end if;
  end if;

  v_quote := public._staff_quote(p_branch_id, p_order_type, p_lines, p_zone_id, p_scheduled_for);
  v_blockers := v_blockers || coalesce(v_quote -> 'blockers', '[]'::jsonb);

  if p_order_type = 'delivery' then
    if v_name is null then v_blockers := v_blockers || to_jsonb('name_required'::text); end if;
    if p_customer_phone is null or btrim(p_customer_phone) = '' then
      v_blockers := v_blockers || to_jsonb('phone_required'::text);
    elsif v_phone is null then
      v_blockers := v_blockers || to_jsonb('phone_invalid'::text);
    end if;
    if v_address is null then v_blockers := v_blockers || to_jsonb('address_required'::text); end if;
  elsif p_customer_phone is not null and btrim(p_customer_phone) <> '' and v_phone is null then
    v_blockers := v_blockers || to_jsonb('phone_invalid'::text);
  end if;
  if p_guests is not null and (p_guests < 1 or p_guests > 200) then
    v_blockers := v_blockers || to_jsonb('guests_invalid'::text);
  end if;

  if jsonb_array_length(v_blockers) > 0 or jsonb_array_length(coalesce(v_quote -> 'issues', '[]'::jsonb)) > 0 then
    return jsonb_build_object('ok', false,
      'blockers', (select coalesce(jsonb_agg(distinct b), '[]'::jsonb) from jsonb_array_elements(v_blockers) b),
      'issues', coalesce(v_quote -> 'issues', '[]'::jsonb), 'quote', v_quote);
  end if;

  v_zone_name := coalesce(nullif(v_quote #>> '{zone,name_en}', ''), v_quote #>> '{zone,name_bn}');
  v_eta := coalesce((v_quote ->> 'eta_min')::int, v_set.prep_time_min);

  insert into public.orders (
    business_id, branch_id, order_no, order_type, source, status,
    table_id, table_name, guests,
    customer_name, customer_phone, language, note,
    delivery_zone_id, delivery_zone_name, delivery_provider,
    delivery_district, delivery_thana, delivery_area, delivery_address, delivery_instructions,
    scheduled_for, estimated_ready_at,
    currency, subtotal, item_savings, discount_total, service_rate, service_charge,
    tax_label, tax_rate, tax_mode, tax_total, delivery_charge, total,
    payment_method, payment_status, client_request_id, confirmed_at,
    priority, assigned_to, created_by, accepted_by
  ) values (
    v_business, p_branch_id, public.next_order_no(p_branch_id), p_order_type, 'staff', 'confirmed',
    v_table.id, v_table.name, p_guests,
    v_name, v_phone, 'bn', v_note,
    nullif(v_quote #>> '{zone,id}', '')::uuid, v_zone_name,
    case when p_order_type = 'delivery' then v_set.delivery_provider else null end,
    nullif(left(btrim(coalesce(p_district, '')), 80), ''), nullif(left(btrim(coalesce(p_thana, '')), 80), ''),
    nullif(left(btrim(coalesce(p_area, '')), 120), ''), v_address,
    nullif(left(btrim(coalesce(p_delivery_instructions, '')), 300), ''),
    p_scheduled_for, coalesce(p_scheduled_for, now() + make_interval(mins => v_eta)),
    v_quote ->> 'currency', (v_quote ->> 'subtotal')::numeric, (v_quote ->> 'item_savings')::numeric, 0,
    (v_quote ->> 'service_rate')::numeric, (v_quote ->> 'service_charge')::numeric,
    v_quote ->> 'tax_label', (v_quote ->> 'tax_rate')::numeric, v_quote ->> 'tax_mode',
    (v_quote ->> 'tax_total')::numeric, (v_quote ->> 'delivery_charge')::numeric, (v_quote ->> 'total')::numeric,
    'cash', 'unpaid', p_client_request_id, now(),
    coalesce(p_priority, false), p_assigned_to, auth.uid(), auth.uid()
  ) returning * into v_order;

  for v_line in select value from jsonb_array_elements(v_quote -> 'lines') loop
    v_n := v_n + 1;
    insert into public.order_items (
      order_id, business_id, line_no, item_id, name_en, name_bn, quantity,
      unit_price, original_unit_price, line_total, options, note, prep_time_min
    ) values (
      v_order.id, v_order.business_id, v_n, (v_line ->> 'item_id')::uuid, v_line ->> 'name_en', v_line ->> 'name_bn',
      (v_line ->> 'quantity')::int, (v_line ->> 'unit_price')::numeric, (v_line ->> 'original_unit_price')::numeric,
      (v_line ->> 'line_total')::numeric, coalesce(v_line -> 'options', '[]'::jsonb), v_line ->> 'note',
      nullif(v_line ->> 'prep_time_min', '')::int
    );
  end loop;

  if v_order.session_id is not null and p_guests is not null then
    update public.table_sessions set guests = coalesce(guests, p_guests) where id = v_order.session_id;
  end if;

  perform public._add_order_event(v_order.id, v_order.business_id, 'placed', null, 'confirmed', 'staff', auth.uid(),
    'Order taken by staff', jsonb_build_object('order_type', p_order_type, 'source', 'staff'));

  return jsonb_build_object('ok', true, 'duplicate', false, 'order', jsonb_build_object(
    'id', v_order.id, 'order_no', v_order.order_no, 'status', v_order.status,
    'total', v_order.total, 'currency', v_order.currency, 'session_id', v_order.session_id));
end;
$$;

-- Add dishes to an order the kitchen has not finished. For an order that is already
-- ready, take a new order for the same table; it joins the same bill.
create or replace function public.add_order_items(p_order_id uuid, p_lines jsonb, p_note text default null)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  o public.orders%rowtype;
  v_quote jsonb;
  v_line jsonb;
  v_n int;
  v_sub numeric;
  v_orig numeric;
  v_tot record;
  v_added jsonb := '[]'::jsonb;
begin
  select * into o from public.orders where id = p_order_id for update;
  if not found or auth.uid() is null or not public.can_create_orders(o.business_id)
     or not public.can_access_branch(o.branch_id) then
    raise exception 'Order not found';
  end if;
  if o.status not in ('new', 'confirmed', 'preparing') then
    raise exception 'This order is already % . Take a new order for the same table instead', replace(o.status, '_', ' ');
  end if;

  v_quote := public._staff_quote(o.branch_id, o.order_type, p_lines, o.delivery_zone_id, null);
  if jsonb_array_length(coalesce(v_quote -> 'blockers', '[]'::jsonb)) > 0 then
    raise exception 'Choose at least one dish to add';
  end if;
  if jsonb_array_length(coalesce(v_quote -> 'issues', '[]'::jsonb)) > 0 then
    raise exception 'One of the dishes cannot be added right now. It may be sold out';
  end if;

  select coalesce(max(line_no), 0) into v_n from public.order_items where order_id = o.id;
  for v_line in select value from jsonb_array_elements(v_quote -> 'lines') loop
    v_n := v_n + 1;
    insert into public.order_items (
      order_id, business_id, line_no, item_id, name_en, name_bn, quantity,
      unit_price, original_unit_price, line_total, options, note, prep_time_min, is_addition
    ) values (
      o.id, o.business_id, v_n, (v_line ->> 'item_id')::uuid, v_line ->> 'name_en', v_line ->> 'name_bn',
      (v_line ->> 'quantity')::int, (v_line ->> 'unit_price')::numeric, (v_line ->> 'original_unit_price')::numeric,
      (v_line ->> 'line_total')::numeric, coalesce(v_line -> 'options', '[]'::jsonb), v_line ->> 'note',
      nullif(v_line ->> 'prep_time_min', '')::int, true
    );
    v_added := v_added || jsonb_build_object('name', coalesce(v_line ->> 'name_en', v_line ->> 'name_bn'),
                                             'quantity', (v_line ->> 'quantity')::int);
  end loop;

  select coalesce(sum(line_total), 0), coalesce(sum(round(original_unit_price * quantity, 2)), 0)
    into v_sub, v_orig
    from public.order_items where order_id = o.id and not is_voided;
  select * into v_tot
    from public._order_totals(v_sub, o.discount_total, o.service_rate, o.tax_rate, o.tax_mode, o.delivery_charge);
  update public.orders
     set subtotal = v_sub, item_savings = greatest(v_orig - v_sub, 0),
         service_charge = v_tot.service_charge, tax_total = v_tot.tax_total, total = v_tot.total
   where id = o.id;

  perform public._refresh_order_payment(o.id);
  perform public._add_order_event(o.id, o.business_id, 'item', null, null, 'staff', auth.uid(),
    coalesce(nullif(left(btrim(coalesce(p_note, '')), 200), ''), 'Items added'),
    jsonb_build_object('added', v_added, 'total_before', o.total, 'total_after', v_tot.total));
  return public._order_view(o.id, true);
end;
$$;

create or replace function public.assign_order(p_order_id uuid, p_user_id uuid)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  o public.orders%rowtype;
  v_name text;
begin
  select * into o from public.orders where id = p_order_id for update;
  if not found or auth.uid() is null or not public.can_operate_orders(o.business_id)
     or not public.can_access_branch(o.branch_id) then
    raise exception 'Order not found';
  end if;
  if o.status in ('completed', 'cancelled', 'rejected') then
    raise exception 'This order is closed';
  end if;
  perform public._assert_assignable(o.business_id, o.branch_id, p_user_id);
  update public.orders set assigned_to = p_user_id where id = o.id;
  select coalesce(nullif(btrim(full_name), ''), 'a team member') into v_name from public.profiles where id = p_user_id;
  perform public._add_order_event(o.id, o.business_id, 'system', null, null, 'staff', auth.uid(),
    case when p_user_id is null then 'Removed the assigned staff member'
         else 'Assigned to ' || v_name end,
    jsonb_build_object('assigned_to', p_user_id));
  return public._order_view(o.id, true);
end;
$$;

-- ----------------------------------------------------------------------------
-- Paying the table bill
-- ----------------------------------------------------------------------------

-- Spreads one amount over the orders of a sitting that still have something to pay,
-- oldest first. Returns the payments written.
create or replace function public._allocate_session_payment(
  p_session_id uuid,
  p_method text,
  p_amount numeric,
  p_reference text,
  p_tendered numeric,
  p_note text
)
returns void
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  o record;
  v_left numeric := p_amount;
  v_part numeric;
  v_tender_left numeric := p_tendered;
  v_tendered numeric;
  v_change numeric;
  v_last_id uuid;
begin
  for o in
    select id, business_id, branch_id, total - amount_paid + amount_refunded as due
      from public.orders
     where session_id = p_session_id
       and status not in ('cancelled', 'rejected', 'completed', 'pending_payment')
       and total - amount_paid + amount_refunded > 0
     order by order_no
     for update
  loop
    exit when v_left <= 0;
    v_part := least(v_left, o.due);
    v_left := v_left - v_part;
    v_tendered := null;
    v_change := null;
    if p_method = 'cash' then
      v_tendered := v_part;
      v_change := 0;
      -- Whatever was handed over beyond the bill goes on the last payment as change.
      if v_left <= 0 and p_tendered is not null then
        v_tendered := v_part + greatest(p_tendered - p_amount, 0);
        v_change := greatest(p_tendered - p_amount, 0);
      end if;
    end if;
    insert into public.payments (order_id, business_id, branch_id, kind, method, amount, status, reference,
                                 tendered, change_given, note, received_by, completed_at)
    values (o.id, o.business_id, o.branch_id, 'payment', p_method, v_part, 'succeeded', p_reference,
            v_tendered, v_change, p_note, auth.uid(), now());
    perform public._refresh_order_payment(o.id);
    perform public._add_order_event(o.id, o.business_id, 'payment', null, null, 'staff', auth.uid(),
      'Payment received with the table bill',
      jsonb_build_object('method', p_method, 'amount', v_part, 'reference', p_reference, 'table_bill', true));
    perform public._complete_if_settled(o.id, 'system', null);
  end loop;
end;
$$;

create or replace function public._check_payment_inputs(
  p_method text,
  p_amount numeric,
  p_reference text,
  p_tendered numeric
)
returns void
language plpgsql
immutable
as $$
begin
  if p_method not in ('cash', 'card', 'mfs', 'other') then
    raise exception 'Choose how the customer paid';
  end if;
  if coalesce(p_amount, 0) <= 0 then
    raise exception 'Enter the amount received';
  end if;
  if p_method in ('card', 'mfs') and nullif(btrim(coalesce(p_reference, '')), '') is null then
    raise exception 'Enter the transaction reference from the slip or message';
  end if;
  if p_method = 'cash' and p_tendered is not null and p_tendered < p_amount then
    raise exception 'The cash handed over is less than the amount';
  end if;
end;
$$;

create or replace function public.record_session_payment(
  p_session_id uuid,
  p_method text,
  p_amount numeric,
  p_reference text default null,
  p_tendered numeric default null,
  p_note text default null
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  s public.table_sessions%rowtype := public._load_session(p_session_id, true);
  v_amount numeric := round(coalesce(p_amount, 0), 2);
  v_due numeric;
begin
  if not public.can_take_payments(s.business_id) then
    raise exception 'You do not have permission to take payments';
  end if;
  if s.status <> 'open' then
    raise exception 'This table is already closed';
  end if;
  perform public._check_payment_inputs(p_method, v_amount, p_reference, p_tendered);
  select coalesce(sum(total - amount_paid + amount_refunded), 0) into v_due
    from public.orders
   where session_id = s.id
     and status not in ('cancelled', 'rejected', 'completed', 'pending_payment')
     and total - amount_paid + amount_refunded > 0;
  if v_amount > v_due then
    raise exception 'The amount is more than what is due';
  end if;
  perform public._allocate_session_payment(s.id, p_method, v_amount,
    nullif(left(btrim(coalesce(p_reference, '')), 120), ''), p_tendered,
    nullif(left(btrim(coalesce(p_note, '')), 300), ''));
  return public._session_view(s.id);
end;
$$;

-- What a guest owes for the chosen items: their price plus their share of the service
-- charge and tax. Taking the last unpaid items of an order settles it exactly.
--   Returns [{"order_id", "order_no", "amount", "line_ids": [..]}]
create or replace function public._items_share(p_session_id uuid, p_line_ids uuid[])
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  o record;
  v_chosen numeric;
  v_remaining numeric;
  v_amount numeric;
  v_ids uuid[];
  v_out jsonb := '[]'::jsonb;
begin
  for o in
    select id, order_no, subtotal, total, total - amount_paid + amount_refunded as due
      from public.orders
     where session_id = p_session_id
       and status not in ('cancelled', 'rejected', 'completed', 'pending_payment')
     order by order_no
  loop
    select coalesce(sum(i.line_total), 0), coalesce(array_agg(i.id order by i.line_no), '{}'::uuid[])
      into v_chosen, v_ids
      from public.order_items i
     where i.order_id = o.id and not i.is_voided and i.settled_payment_id is null and i.id = any (p_line_ids);
    if cardinality(v_ids) = 0 then
      continue;
    end if;
    select coalesce(sum(i.line_total), 0) into v_remaining
      from public.order_items i
     where i.order_id = o.id and not i.is_voided and i.settled_payment_id is null;
    if v_chosen >= v_remaining then
      v_amount := greatest(o.due, 0);
    elsif o.subtotal > 0 then
      v_amount := least(round(o.total * v_chosen / o.subtotal, 2), greatest(o.due, 0));
    else
      v_amount := 0;
    end if;
    v_out := v_out || jsonb_build_object('order_id', o.id, 'order_no', o.order_no,
                                         'amount', v_amount, 'line_ids', to_jsonb(v_ids));
  end loop;
  return v_out;
end;
$$;

create or replace function public.quote_items_payment(p_session_id uuid, p_line_ids uuid[])
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  s public.table_sessions%rowtype := public._load_session(p_session_id);
  v_parts jsonb := public._items_share(s.id, coalesce(p_line_ids, '{}'::uuid[]));
begin
  return jsonb_build_object(
    'parts', v_parts,
    'amount', (select coalesce(sum((p ->> 'amount')::numeric), 0) from jsonb_array_elements(v_parts) p));
end;
$$;

create or replace function public.record_items_payment(
  p_session_id uuid,
  p_line_ids uuid[],
  p_method text,
  p_reference text default null,
  p_tendered numeric default null,
  p_note text default null
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  s public.table_sessions%rowtype := public._load_session(p_session_id, true);
  v_parts jsonb;
  v_total numeric;
  p jsonb;
  v_amount numeric;
  v_left numeric;
  v_tendered numeric;
  v_change numeric;
  v_pay uuid;
  v_ref text := nullif(left(btrim(coalesce(p_reference, '')), 120), '');
  v_count int;
  v_seen int := 0;
begin
  if not public.can_take_payments(s.business_id) then
    raise exception 'You do not have permission to take payments';
  end if;
  if s.status <> 'open' then
    raise exception 'This table is already closed';
  end if;
  if p_line_ids is null or cardinality(p_line_ids) = 0 then
    raise exception 'Choose the items to pay for';
  end if;
  -- Every chosen item must belong to this sitting and still be unpaid.
  select count(*) into v_count
    from public.order_items i
    join public.orders o on o.id = i.order_id
   where i.id = any (p_line_ids) and o.session_id = s.id and not i.is_voided and i.settled_payment_id is null
     and o.status not in ('cancelled', 'rejected', 'completed', 'pending_payment');
  if v_count <> cardinality(p_line_ids) then
    raise exception 'Some of these items are already paid or no longer on the bill';
  end if;

  v_parts := public._items_share(s.id, p_line_ids);
  select coalesce(sum((x ->> 'amount')::numeric), 0) into v_total from jsonb_array_elements(v_parts) x;
  if v_total <= 0 then
    raise exception 'There is nothing to pay for these items';
  end if;
  perform public._check_payment_inputs(p_method, v_total, v_ref, p_tendered);

  v_left := v_total;
  for p in select value from jsonb_array_elements(v_parts) loop
    v_seen := v_seen + 1;
    v_amount := (p ->> 'amount')::numeric;
    v_left := v_left - v_amount;
    continue when v_amount <= 0;
    v_tendered := null;
    v_change := null;
    if p_method = 'cash' then
      v_tendered := v_amount;
      v_change := 0;
      if v_left <= 0 and p_tendered is not null then
        v_tendered := v_amount + greatest(p_tendered - v_total, 0);
        v_change := greatest(p_tendered - v_total, 0);
      end if;
    end if;
    insert into public.payments (order_id, business_id, branch_id, kind, method, amount, status, reference,
                                 tendered, change_given, note, received_by, completed_at)
    select o.id, o.business_id, o.branch_id, 'payment', p_method, v_amount, 'succeeded', v_ref,
           v_tendered, v_change, nullif(left(btrim(coalesce(p_note, '')), 300), ''), auth.uid(), now()
      from public.orders o where o.id = (p ->> 'order_id')::uuid
    returning id into v_pay;
    update public.order_items set settled_payment_id = v_pay
     where id in (select (e)::uuid from jsonb_array_elements_text(p -> 'line_ids') e);
    perform public._refresh_order_payment((p ->> 'order_id')::uuid);
    perform public._add_order_event((p ->> 'order_id')::uuid, s.business_id, 'payment', null, null, 'staff', auth.uid(),
      'Payment received for chosen items',
      jsonb_build_object('method', p_method, 'amount', v_amount, 'reference', v_ref, 'split', 'items'));
    perform public._complete_if_settled((p ->> 'order_id')::uuid, 'system', null);
  end loop;
  return public._session_view(s.id);
end;
$$;

-- The bill was asked for, or brought to the table.
create or replace function public.set_bill_requested(p_session_id uuid, p_requested boolean)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  s public.table_sessions%rowtype := public._load_session(p_session_id, true);
begin
  if not public.can_operate_tables(s.business_id) then
    raise exception 'You do not have permission to change tables';
  end if;
  if s.status <> 'open' then
    raise exception 'This table is already closed';
  end if;
  if coalesce(p_requested, false) then
    update public.table_sessions
       set bill_requested_at = coalesce(bill_requested_at, now()),
           bill_requested_by = coalesce(bill_requested_by, 'staff')
     where id = s.id;
  else
    update public.table_sessions
       set bill_requested_at = null, bill_requested_by = null, bill_presented_at = null
     where id = s.id;
    update public.service_requests set status = 'done', done_at = now(), done_by = auth.uid()
     where session_id = s.id and kind = 'request_bill' and status in ('open', 'acknowledged');
  end if;
  return public._session_view(s.id);
end;
$$;

-- ----------------------------------------------------------------------------
-- Call waiter and request bill (the customer needs no account)
-- ----------------------------------------------------------------------------
create or replace function public._resolve_service_table(p_qr_token text, p_order_token text)
returns public.restaurant_tables
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  t public.restaurant_tables%rowtype;
  q public.qr_codes%rowtype;
  o public.orders%rowtype;
begin
  if p_order_token is not null and btrim(p_order_token) <> '' then
    select * into o from public.orders where public_token = btrim(p_order_token);
    if found and o.order_type = 'dine_in' and o.table_id is not null
       and o.status not in ('cancelled', 'rejected')
       and (o.status <> 'completed' or o.completed_at > now() - interval '30 minutes') then
      select * into t from public.restaurant_tables where id = o.table_id and is_active;
    end if;
  elsif p_qr_token is not null and btrim(p_qr_token) <> '' then
    select * into q from public.qr_codes where token = btrim(p_qr_token) and is_active and kind = 'table';
    if found then
      select * into t from public.restaurant_tables where id = q.table_id and is_active;
    end if;
  end if;
  return t;
end;
$$;

create or replace function public.get_table_service(p_qr_token text default null, p_order_token text default null)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  t public.restaurant_tables := public._resolve_service_table(p_qr_token, p_order_token);
  s public.order_settings%rowtype;
begin
  if t.id is null then
    return jsonb_build_object('available', false);
  end if;
  select * into s from public.order_settings where branch_id = t.branch_id;
  return jsonb_build_object(
    'available', true,
    'table_name', t.name,
    'call_waiter', coalesce(s.call_waiter_enabled, true),
    'request_bill', coalesce(s.request_bill_enabled, true),
    'has_bill', exists (
       select 1 from public.table_session_tables st
         join public.table_sessions ts on ts.id = st.session_id and ts.status = 'open'
         join public.orders o on o.session_id = ts.id and o.status not in ('cancelled', 'rejected')
        where st.table_id = t.id and st.is_open),
    'open', (select coalesce(jsonb_agg(jsonb_build_object(
                'kind', r.kind, 'status', r.status, 'created_at', r.created_at) order by r.created_at), '[]'::jsonb)
               from public.service_requests r
              where r.table_id = t.id and r.status in ('open', 'acknowledged')));
end;
$$;

create or replace function public.create_service_request(
  p_kind text,
  p_qr_token text default null,
  p_order_token text default null,
  p_note text default null
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  t public.restaurant_tables := public._resolve_service_table(p_qr_token, p_order_token);
  s public.order_settings%rowtype;
  v_session uuid;
  v_existing public.service_requests%rowtype;
  v_row public.service_requests%rowtype;
  v_business uuid;
begin
  if p_kind not in ('call_waiter', 'request_bill') then
    return jsonb_build_object('ok', false, 'error', 'invalid');
  end if;
  if t.id is null then
    return jsonb_build_object('ok', false, 'error', 'table_not_found');
  end if;
  select * into s from public.order_settings where branch_id = t.branch_id;
  if (p_kind = 'call_waiter' and not coalesce(s.call_waiter_enabled, true))
     or (p_kind = 'request_bill' and not coalesce(s.request_bill_enabled, true)) then
    return jsonb_build_object('ok', false, 'error', 'disabled');
  end if;
  v_business := public.business_of_branch(t.branch_id);

  select ts.id into v_session
    from public.table_session_tables st
    join public.table_sessions ts on ts.id = st.session_id and ts.status = 'open'
   where st.table_id = t.id and st.is_open;
  if p_kind = 'request_bill' and (v_session is null or not exists (
       select 1 from public.orders where session_id = v_session and status not in ('cancelled', 'rejected'))) then
    return jsonb_build_object('ok', false, 'error', 'no_bill');
  end if;

  select * into v_existing from public.service_requests
   where table_id = t.id and kind = p_kind and status in ('open', 'acknowledged');
  if found then
    return jsonb_build_object('ok', true, 'duplicate', true, 'request', jsonb_build_object(
      'id', v_existing.id, 'kind', v_existing.kind, 'status', v_existing.status, 'created_at', v_existing.created_at));
  end if;
  if (select count(*) from public.service_requests
       where table_id = t.id and created_at > now() - interval '10 minutes') >= 8 then
    return jsonb_build_object('ok', false, 'error', 'too_many');
  end if;

  begin
    insert into public.service_requests (business_id, branch_id, table_id, table_name, session_id, kind, source, note)
    values (v_business, t.branch_id, t.id, t.name, v_session, p_kind, 'customer',
            nullif(left(btrim(coalesce(p_note, '')), 200), ''))
    returning * into v_row;
  exception when unique_violation then
    select * into v_row from public.service_requests
     where table_id = t.id and kind = p_kind and status in ('open', 'acknowledged');
  end;
  if p_kind = 'request_bill' and v_session is not null then
    update public.table_sessions
       set bill_requested_at = coalesce(bill_requested_at, now()),
           bill_requested_by = coalesce(bill_requested_by, 'customer')
     where id = v_session;
  end if;
  return jsonb_build_object('ok', true, 'duplicate', false, 'request', jsonb_build_object(
    'id', v_row.id, 'kind', v_row.kind, 'status', v_row.status, 'created_at', v_row.created_at));
end;
$$;

create or replace function public.update_service_request(p_id uuid, p_status text)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  r public.service_requests%rowtype;
begin
  select * into r from public.service_requests where id = p_id for update;
  if not found or auth.uid() is null or not public.can_operate_tables(r.business_id)
     or not public.can_access_branch(r.branch_id) then
    raise exception 'Request not found';
  end if;
  if p_status not in ('acknowledged', 'done', 'cancelled') then
    raise exception 'Choose a valid status';
  end if;
  if r.status in ('done', 'cancelled') then
    return jsonb_build_object('ok', true);
  end if;
  update public.service_requests
     set status = p_status,
         acknowledged_at = coalesce(acknowledged_at, now()),
         acknowledged_by = coalesce(acknowledged_by, auth.uid()),
         done_at = case when p_status in ('done', 'cancelled') then now() else done_at end,
         done_by = case when p_status in ('done', 'cancelled') then auth.uid() else done_by end
   where id = r.id;
  if r.kind = 'request_bill' and p_status = 'acknowledged' and r.session_id is not null then
    update public.table_sessions set bill_presented_at = coalesce(bill_presented_at, now()) where id = r.session_id;
  end if;
  return jsonb_build_object('ok', true);
end;
$$;

create or replace function public.list_service_requests(p_branch_id uuid)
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
    return '[]'::jsonb;
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
             'id', r.id, 'kind', r.kind, 'status', r.status, 'table_id', r.table_id,
             'table_name', coalesce(t.name, r.table_name), 'session_id', r.session_id,
             'created_at', r.created_at, 'acknowledged_at', r.acknowledged_at, 'note', r.note
           ) order by r.created_at)
      from public.service_requests r
      left join public.restaurant_tables t on t.id = r.table_id
     where r.branch_id = p_branch_id and r.status in ('open', 'acknowledged')), '[]'::jsonb);
end;
$$;

-- ----------------------------------------------------------------------------
-- Waiter: my tables, orders waiting to be served, requests
-- ----------------------------------------------------------------------------
create or replace function public.get_waiter_board(p_branch_id uuid)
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
    'me', auth.uid(),
    'my_table_ids', (select coalesce(jsonb_agg(distinct x.id), '[]'::jsonb) from (
        select t.id from public.restaurant_tables t
         where t.branch_id = p_branch_id and t.is_active and t.assigned_waiter_id = auth.uid()
        union
        select st.table_id from public.table_sessions s
          join public.table_session_tables st on st.session_id = s.id and st.is_open
         where s.branch_id = p_branch_id and s.status = 'open' and s.waiter_id = auth.uid()) x),
    'ready', (select coalesce(jsonb_agg(jsonb_build_object(
                 'order_id', o.id, 'order_no', o.order_no, 'table_id', o.table_id, 'table_name', o.table_name,
                 'session_id', o.session_id, 'ready_at', o.ready_at,
                 'item_count', (select coalesce(sum(i.quantity), 0) from public.order_items i
                                 where i.order_id = o.id and not i.is_voided),
                 'assigned_to', o.assigned_to
               ) order by o.ready_at nulls last), '[]'::jsonb)
                from public.orders o
               where o.branch_id = p_branch_id and o.order_type = 'dine_in' and o.status = 'ready'),
    'requests', public.list_service_requests(p_branch_id),
    'bills', (select coalesce(jsonb_agg(jsonb_build_object(
                 'session_id', s.id, 'table_name', s.table_name, 'requested_at', s.bill_requested_at,
                 'requested_by', s.bill_requested_by, 'presented_at', s.bill_presented_at
               ) order by s.bill_requested_at), '[]'::jsonb)
                from public.table_sessions s
               where s.branch_id = p_branch_id and s.status = 'open' and s.bill_requested_at is not null));
end;
$$;

create or replace function public.get_waiter_performance(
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
  if auth.uid() is null or not public.can_view_reports(p_business_id) then
    return jsonb_build_object('error', 'not_allowed');
  end if;
  return jsonb_build_object('rows', coalesce((
    select jsonb_agg(jsonb_build_object(
             'user_id', x.user_id,
             'name', coalesce(nullif(btrim(p.full_name), ''), 'Staff member'),
             'role', m.role,
             'orders_taken', x.taken, 'sales_taken', x.sales,
             'orders_served', x.served, 'avg_serve_minutes', x.avg_serve,
             'tables', x.tables
           ) order by x.sales desc, x.served desc)
      from (
        select u.user_id,
               count(*) filter (where u.kind = 'taken') as taken,
               coalesce(sum(u.total) filter (where u.kind = 'taken'), 0) as sales,
               count(*) filter (where u.kind = 'served') as served,
               round(avg(u.serve_min) filter (where u.kind = 'served'), 1) as avg_serve,
               count(distinct u.session_id) filter (where u.kind = 'table') as tables
          from (
            select o.created_by as user_id, 'taken'::text as kind, o.total, null::numeric as serve_min,
                   null::uuid as session_id
              from public.orders o
             where o.business_id = p_business_id and o.created_by is not null
               and o.status not in ('cancelled', 'rejected')
               and o.placed_at >= v_from and o.placed_at < v_to
               and (p_branch_id is null or o.branch_id = p_branch_id)
            union all
            select o.served_by, 'served', 0, extract(epoch from (o.served_at - o.ready_at)) / 60.0, null
              from public.orders o
             where o.business_id = p_business_id and o.served_by is not null and o.served_at is not null
               and o.ready_at is not null
               and o.served_at >= v_from and o.served_at < v_to
               and (p_branch_id is null or o.branch_id = p_branch_id)
            union all
            select s.waiter_id, 'table', 0, null, s.id
              from public.table_sessions s
             where s.business_id = p_business_id and s.waiter_id is not null
               and s.opened_at >= v_from and s.opened_at < v_to
               and (p_branch_id is null or s.branch_id = p_branch_id)
          ) u
         group by u.user_id
      ) x
      left join public.profiles p on p.id = x.user_id
      left join public.business_members m on m.business_id = p_business_id and m.user_id = x.user_id
  ), '[]'::jsonb));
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
         'get_table_session','get_table_board','save_floor_layout','set_table_status','assign_table_waiter',
         'open_table_session','update_table_session','close_table_session','merge_table_into_session',
         'release_session_table','transfer_session_table','create_staff_order','quote_staff_order','add_order_items',
         'assign_order','record_session_payment','quote_items_payment','record_items_payment',
         'set_bill_requested','update_service_request','list_service_requests','get_waiter_board',
         'get_waiter_performance'])
  loop
    execute format('revoke all on function %s from public, anon', r.sig);
    execute format('grant execute on function %s to authenticated', r.sig);
  end loop;

  -- Customers: no sign in
  for r in
    select p.oid::regprocedure as sig
      from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public'
       and p.proname = any (array['get_table_service','create_service_request'])
  loop
    execute format('revoke all on function %s from public', r.sig);
    execute format('grant execute on function %s to anon, authenticated', r.sig);
  end loop;

  -- Internal
  for r in
    select p.oid::regprocedure as sig
      from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public'
       and p.proname = any (array[
         '_floors_check_grid','_staff_quote','_load_session','_is_waiter','_assert_assignable',
         '_orders_attach_session','_session_close','_session_try_close','_orders_session_settle',
         '_session_view','_allocate_session_payment','_check_payment_inputs','_items_share',
         '_resolve_service_table'])
  loop
    execute format('revoke all on function %s from public, anon, authenticated', r.sig);
  end loop;
end;
$$;
