-- =============================================================================
-- EZ Menu - Phase 3: Staff, roles and permissions
--
-- The Phase 1 and Phase 2 helpers (can_operate_orders, can_take_payments,
-- can_cancel_orders, can_refund_orders, can_manage_operations, can_manage_business)
-- are replaced here by versions that read the permission set of the member: the
-- built-in role's defaults, or the permissions of a custom role. Every policy and
-- every function that used them follows, without being rewritten. For the six
-- built-in roles the answers are exactly what they were.
--
--   Dashboard (authenticated)
--     get_my_access          role, permissions and branches of the signed-in person
--     list_team              names and roles (any member, for pickers)
--     list_staff             staff, pending invitations and roles (staff managers)
--     invite_staff, revoke_staff_invite, update_staff_member, revoke_staff_sessions
--     save_staff_role, delete_staff_role
--     accept_staff_invites, my_staff_invites, respond_staff_invite
--     set_my_pin, verify_my_pin, clear_my_pin, reset_staff_pin
--     get_staff_activity     what staff did, newest first
--     set_dish_availability  mark a dish sold out or available (kitchen and up)
-- =============================================================================

-- ----------------------------------------------------------------------------
-- Permission lookup
-- ----------------------------------------------------------------------------
create or replace function public.member_has_permission(p_business_id uuid, p_perm text)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.business_members m
    left join public.staff_roles r on r.id = m.custom_role_id
    where m.business_id = p_business_id
      and m.user_id = auth.uid()
      and m.is_active
      and (
        m.role = 'owner'
        or (m.custom_role_id is not null and p_perm = any (coalesce(r.permissions, '{}'::text[])))
        or (m.custom_role_id is null and p_perm = any (public.role_default_permissions(m.role)))
      )
  );
$$;

-- The permissions of a role choice, whether built in or custom.
create or replace function public._permissions_of(p_role text, p_custom_role_id uuid)
returns text[]
language sql
stable
security definer
set search_path = public
as $$
  select case
    when p_custom_role_id is not null
      then coalesce((select r.permissions from public.staff_roles r where r.id = p_custom_role_id), '{}'::text[])
    else public.role_default_permissions(p_role)
  end;
$$;

create or replace function public._caller_permissions(p_business_id uuid)
returns text[]
language sql
stable
security definer
set search_path = public
as $$
  select coalesce((
    select case
             when m.role = 'owner' then public.permission_catalog()
             else public._permissions_of(m.role, m.custom_role_id)
           end
      from public.business_members m
     where m.business_id = p_business_id and m.user_id = auth.uid() and m.is_active
  ), '{}'::text[]);
$$;

-- ----------------------------------------------------------------------------
-- The helpers used by policies and functions (same names, same arguments)
-- ----------------------------------------------------------------------------
create or replace function public.can_manage_business(p_business_id uuid)
returns boolean language sql stable security definer set search_path = public
as $$ select public.member_has_permission(p_business_id, 'business.manage'); $$;

create or replace function public.can_manage_operations(p_business_id uuid)
returns boolean language sql stable security definer set search_path = public
as $$ select public.member_has_permission(p_business_id, 'operations.manage'); $$;

create or replace function public.can_operate_orders(p_business_id uuid)
returns boolean language sql stable security definer set search_path = public
as $$ select public.member_has_permission(p_business_id, 'orders.operate'); $$;

create or replace function public.can_take_payments(p_business_id uuid)
returns boolean language sql stable security definer set search_path = public
as $$ select public.member_has_permission(p_business_id, 'orders.payment'); $$;

create or replace function public.can_cancel_orders(p_business_id uuid)
returns boolean language sql stable security definer set search_path = public
as $$ select public.member_has_permission(p_business_id, 'orders.cancel'); $$;

create or replace function public.can_refund_orders(p_business_id uuid)
returns boolean language sql stable security definer set search_path = public
as $$ select public.member_has_permission(p_business_id, 'orders.refund'); $$;

-- New in Phase 3
create or replace function public.can_create_orders(p_business_id uuid)
returns boolean language sql stable security definer set search_path = public
as $$ select public.member_has_permission(p_business_id, 'orders.create'); $$;

create or replace function public.can_operate_tables(p_business_id uuid)
returns boolean language sql stable security definer set search_path = public
as $$ select public.member_has_permission(p_business_id, 'tables.operate'); $$;

create or replace function public.can_operate_kitchen(p_business_id uuid)
returns boolean language sql stable security definer set search_path = public
as $$ select public.member_has_permission(p_business_id, 'kitchen.operate'); $$;

create or replace function public.can_manage_delivery(p_business_id uuid)
returns boolean language sql stable security definer set search_path = public
as $$ select public.member_has_permission(p_business_id, 'delivery.manage'); $$;

create or replace function public.can_set_availability(p_business_id uuid)
returns boolean language sql stable security definer set search_path = public
as $$ select public.member_has_permission(p_business_id, 'menu.availability'); $$;

create or replace function public.can_edit_prices(p_business_id uuid)
returns boolean language sql stable security definer set search_path = public
as $$ select public.member_has_permission(p_business_id, 'menu.price_edit'); $$;

create or replace function public.can_manage_staff(p_business_id uuid)
returns boolean language sql stable security definer set search_path = public
as $$ select public.member_has_permission(p_business_id, 'staff.manage'); $$;

create or replace function public.can_view_reports(p_business_id uuid)
returns boolean language sql stable security definer set search_path = public
as $$ select public.member_has_permission(p_business_id, 'reports.view'); $$;

-- ----------------------------------------------------------------------------
-- Branch scope. No assignment means every branch; the owner always has every branch.
-- ----------------------------------------------------------------------------
create or replace function public.can_access_branch(p_branch_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
      from public.branches b
      join public.business_members m on m.business_id = b.business_id
     where b.id = p_branch_id
       and m.user_id = auth.uid()
       and m.is_active
       and (
         m.role = 'owner'
         or not exists (select 1 from public.member_branches mb
                         where mb.business_id = m.business_id and mb.user_id = m.user_id)
         or exists (select 1 from public.member_branches mb
                     where mb.user_id = m.user_id and mb.branch_id = p_branch_id)
       )
  );
$$;

create or replace function public.can_access_order(p_order_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1 from public.orders o
     where o.id = p_order_id and public.can_access_branch(o.branch_id)
  );
$$;

-- Orders, their lines, timeline and payments follow the branch scope.
drop policy orders_select on public.orders;
create policy orders_select on public.orders
  for select to authenticated
  using (public.is_business_member(business_id) and public.can_access_branch(branch_id));

drop policy order_items_select on public.order_items;
create policy order_items_select on public.order_items
  for select to authenticated
  using (public.is_business_member(business_id) and public.can_access_order(order_id));

drop policy order_events_select on public.order_events;
create policy order_events_select on public.order_events
  for select to authenticated
  using (public.is_business_member(business_id) and public.can_access_order(order_id));

drop policy payments_select on public.payments;
create policy payments_select on public.payments
  for select to authenticated
  using (public.is_business_member(business_id) and public.can_access_branch(branch_id));

-- A change to an order by a member who has no access to its branch is refused, whichever
-- function made it.
create or replace function public._orders_branch_guard()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if auth.uid() is not null
     and public.is_business_member(new.business_id)
     and not public.can_access_branch(new.branch_id) then
    raise exception 'You do not have access to this branch';
  end if;
  return new;
end;
$$;

create trigger orders_branch_guard
  before update on public.orders
  for each row execute function public._orders_branch_guard();

-- Who accepted, prepared and served an order.
create or replace function public._orders_track_actors()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.status is distinct from old.status and auth.uid() is not null then
    if new.status = 'confirmed' and new.accepted_by is null then
      new.accepted_by := auth.uid();
    elsif new.status = 'ready' then
      new.ready_by := auth.uid();
    elsif new.status = 'served' then
      new.served_by := auth.uid();
    end if;
  end if;
  return new;
end;
$$;

create trigger orders_track_actors
  before update on public.orders
  for each row execute function public._orders_track_actors();

-- Order level moves keep the preparation status of the lines in step, whichever
-- screen made them.
create or replace function public._orders_sync_items()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.status is distinct from old.status then
    if new.status = 'preparing' then
      -- When the kitchen starts the order by starting a dish, only that dish is under way.
      if coalesce(current_setting('ez.item_driven', true), '') <> '1' then
        update public.order_items set item_status = 'preparing', status_at = now()
         where order_id = new.id and item_status = 'pending' and not is_voided;
      end if;
    elsif new.status = 'ready' then
      update public.order_items set item_status = 'ready', status_at = now()
       where order_id = new.id and item_status in ('pending', 'preparing') and not is_voided;
    elsif new.status in ('served', 'completed', 'out_for_delivery') then
      update public.order_items set item_status = 'served', status_at = now()
       where order_id = new.id and item_status <> 'served' and not is_voided;
    end if;
  end if;
  return null;
end;
$$;

create trigger orders_sync_items
  after update on public.orders
  for each row execute function public._orders_sync_items();

-- A line that was paid in a split cannot be changed or removed afterwards.
create or replace function public._order_items_guard_settled()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if old.settled_payment_id is not null
     and (new.quantity is distinct from old.quantity or new.is_voided is distinct from old.is_voided) then
    raise exception 'This item has already been paid in a split bill';
  end if;
  return new;
end;
$$;

create trigger order_items_guard_settled
  before update on public.order_items
  for each row execute function public._order_items_guard_settled();

-- Prices are changed only by people who may change prices.
create or replace function public._guard_price_edit()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_business uuid;
begin
  if auth.uid() is null then
    return new;
  end if;
  if tg_table_name = 'menu_items' then
    v_business := new.business_id;
  elsif tg_table_name = 'branch_item_settings' then
    v_business := public.business_of_branch(new.branch_id);
  elsif tg_table_name = 'item_options' then
    v_business := public.business_of_group(new.group_id);
  end if;
  if v_business is not null and public.is_business_member(v_business)
     and not public.can_edit_prices(v_business) then
    raise exception 'You do not have permission to change prices';
  end if;
  return new;
end;
$$;

create trigger menu_items_guard_price
  before update on public.menu_items
  for each row
  when (old.price is distinct from new.price or old.discount_price is distinct from new.discount_price)
  execute function public._guard_price_edit();

create trigger branch_item_settings_guard_price
  before update on public.branch_item_settings
  for each row
  when (old.price is distinct from new.price or old.discount_price is distinct from new.discount_price)
  execute function public._guard_price_edit();

create trigger item_options_guard_price
  before update on public.item_options
  for each row
  when (old.price is distinct from new.price or old.discount_price is distinct from new.discount_price)
  execute function public._guard_price_edit();

-- ----------------------------------------------------------------------------
-- Activity log
-- ----------------------------------------------------------------------------
create or replace function public._log_activity(
  p_business_id uuid,
  p_branch_id uuid,
  p_action text,
  p_entity_type text,
  p_entity_id uuid,
  p_summary text,
  p_meta jsonb default '{}'::jsonb
)
returns void
language sql
volatile
security definer
set search_path = public
as $$
  insert into public.staff_activity (business_id, branch_id, actor_id, action, entity_type, entity_id, summary, meta)
  values (p_business_id, p_branch_id, auth.uid(), p_action, p_entity_type, p_entity_id,
          left(p_summary, 300), coalesce(p_meta, '{}'::jsonb));
$$;

-- ----------------------------------------------------------------------------
-- Policies for the new tables
-- ----------------------------------------------------------------------------
create policy business_members_select_staff on public.business_members
  for select to authenticated
  using (public.can_manage_staff(business_id));

create policy staff_roles_select on public.staff_roles
  for select to authenticated using (public.is_business_member(business_id));

create policy member_branches_select on public.member_branches
  for select to authenticated
  using (user_id = auth.uid() or public.can_manage_staff(business_id));

create policy staff_invites_select on public.staff_invites
  for select to authenticated using (public.can_manage_staff(business_id));

create policy staff_activity_select on public.staff_activity
  for select to authenticated
  using (public.can_manage_staff(business_id) or public.can_view_reports(business_id));

create policy floors_select on public.floors
  for select to authenticated
  using (public.is_business_member(public.business_of_branch(branch_id)) and public.can_access_branch(branch_id));
create policy floors_write on public.floors
  for all to authenticated
  using (public.can_manage_operations(public.business_of_branch(branch_id)))
  with check (public.can_manage_operations(public.business_of_branch(branch_id)));

create policy table_sessions_select on public.table_sessions
  for select to authenticated
  using (public.is_business_member(business_id) and public.can_access_branch(branch_id));

create policy table_session_tables_select on public.table_session_tables
  for select to authenticated
  using (exists (select 1 from public.table_sessions s where s.id = session_id));

create policy service_requests_select on public.service_requests
  for select to authenticated
  using (public.is_business_member(business_id) and public.can_access_branch(branch_id));

create policy kitchen_stations_select on public.kitchen_stations
  for select to authenticated
  using (public.is_business_member(public.business_of_branch(branch_id)) and public.can_access_branch(branch_id));
create policy kitchen_stations_write on public.kitchen_stations
  for all to authenticated
  using (public.can_manage_operations(public.business_of_branch(branch_id)))
  with check (public.can_manage_operations(public.business_of_branch(branch_id)));

create policy station_categories_select on public.station_categories
  for select to authenticated
  using (public.is_business_member(public.business_of_branch(branch_id)));

create policy delivery_riders_select on public.delivery_riders
  for select to authenticated
  using (public.is_business_member(business_id)
         and (branch_id is null or public.can_access_branch(branch_id)));
create policy delivery_riders_write on public.delivery_riders
  for all to authenticated
  using (public.can_manage_delivery(business_id))
  with check (public.can_manage_delivery(business_id));

-- Written only through functions that check the person and the state.
revoke insert, update, delete, truncate on
  public.staff_roles, public.member_branches, public.staff_invites, public.staff_activity,
  public.table_sessions, public.table_session_tables, public.service_requests,
  public.station_categories
  from authenticated;

-- Realtime (Supabase only; skipped where the publication does not exist).
do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    begin alter publication supabase_realtime add table public.service_requests;
    exception when duplicate_object then null; end;
    begin alter publication supabase_realtime add table public.table_sessions;
    exception when duplicate_object then null; end;
    begin alter publication supabase_realtime add table public.restaurant_tables;
    exception when duplicate_object then null; end;
    -- The kitchen display follows dish status changes as they happen.
    begin alter publication supabase_realtime add table public.order_items;
    exception when duplicate_object then null; end;
  end if;
end;
$$;

-- ----------------------------------------------------------------------------
-- My access
-- ----------------------------------------------------------------------------
create or replace function public.get_my_access(p_business_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  m public.business_members%rowtype;
  r public.staff_roles%rowtype;
  v_perms text[];
  v_branches uuid[];
begin
  if auth.uid() is null then
    return jsonb_build_object('active', false);
  end if;
  select * into m from public.business_members
   where business_id = p_business_id and user_id = auth.uid() and is_active;
  if not found then
    return jsonb_build_object('active', false);
  end if;
  if m.custom_role_id is not null then
    select * into r from public.staff_roles where id = m.custom_role_id;
  end if;
  v_perms := case when m.role = 'owner' then public.permission_catalog()
                  else public._permissions_of(m.role, m.custom_role_id) end;
  select coalesce(array_agg(mb.branch_id order by mb.branch_id), '{}'::uuid[]) into v_branches
    from public.member_branches mb where mb.business_id = m.business_id and mb.user_id = m.user_id;
  return jsonb_build_object(
    'active', true,
    'role', m.role,
    'custom_role_id', m.custom_role_id,
    'role_name', r.name,
    'permissions', to_jsonb(v_perms),
    'branch_ids', to_jsonb(v_branches),
    'is_owner', m.role = 'owner',
    'pin_set', m.pin_hash is not null);
end;
$$;

-- ----------------------------------------------------------------------------
-- The team, for pickers (names and roles only)
-- ----------------------------------------------------------------------------
create or replace function public.list_team(p_business_id uuid, p_include_inactive boolean default false)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  if auth.uid() is null or not public.is_business_member(p_business_id) then
    return '[]'::jsonb;
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
             'user_id', m.user_id,
             'full_name', coalesce(nullif(btrim(p.full_name), ''), 'Staff member'),
             'role', m.role,
             'role_name', r.name,
             'is_active', m.is_active,
             'branch_ids', (select coalesce(jsonb_agg(mb.branch_id), '[]'::jsonb)
                              from public.member_branches mb
                             where mb.business_id = m.business_id and mb.user_id = m.user_id)
           ) order by (m.role = 'owner') desc, coalesce(p.full_name, ''), m.created_at)
      from public.business_members m
      left join public.profiles p on p.id = m.user_id
      left join public.staff_roles r on r.id = m.custom_role_id
     where m.business_id = p_business_id
       and (p_include_inactive or m.is_active)
  ), '[]'::jsonb);
end;
$$;

-- ----------------------------------------------------------------------------
-- Staff, invitations and roles (staff managers)
-- ----------------------------------------------------------------------------
create or replace function public.list_staff(p_business_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_members jsonb;
  v_invites jsonb;
  v_roles jsonb;
begin
  if auth.uid() is null or not public.can_manage_staff(p_business_id) then
    return jsonb_build_object('error', 'not_allowed');
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
           'user_id', m.user_id,
           'full_name', p.full_name,
           'phone', p.phone,
           'email', u.email,
           'role', m.role,
           'custom_role_id', m.custom_role_id,
           'role_name', r.name,
           'is_active', m.is_active,
           'is_owner', m.role = 'owner',
           'pin_set', m.pin_hash is not null,
           'note', m.note,
           'joined_at', m.created_at,
           'deactivated_at', m.deactivated_at,
           'branch_ids', (select coalesce(jsonb_agg(mb.branch_id), '[]'::jsonb)
                            from public.member_branches mb
                           where mb.business_id = m.business_id and mb.user_id = m.user_id)
         ) order by (m.role = 'owner') desc, m.is_active desc, coalesce(p.full_name, ''), m.created_at), '[]'::jsonb)
    into v_members
    from public.business_members m
    left join public.profiles p on p.id = m.user_id
    left join auth.users u on u.id = m.user_id
    left join public.staff_roles r on r.id = m.custom_role_id
   where m.business_id = p_business_id;

  select coalesce(jsonb_agg(jsonb_build_object(
           'id', i.id, 'email', i.email, 'full_name', i.full_name, 'phone', i.phone,
           'role', i.role, 'custom_role_id', i.custom_role_id, 'role_name', r.name,
           'branch_ids', to_jsonb(i.branch_ids), 'expires_at', i.expires_at,
           'created_at', i.created_at, 'expired', i.expires_at < now()
         ) order by i.created_at desc), '[]'::jsonb)
    into v_invites
    from public.staff_invites i
    left join public.staff_roles r on r.id = i.custom_role_id
   where i.business_id = p_business_id and i.status = 'pending';

  select coalesce(jsonb_agg(jsonb_build_object(
           'id', r.id, 'name', r.name, 'description', r.description, 'base_role', r.base_role,
           'permissions', to_jsonb(r.permissions),
           'members', (select count(*) from public.business_members m where m.custom_role_id = r.id)
         ) order by r.name), '[]'::jsonb)
    into v_roles
    from public.staff_roles r where r.business_id = p_business_id;

  return jsonb_build_object('members', v_members, 'invites', v_invites, 'roles', v_roles,
                            'caller_permissions', to_jsonb(public._caller_permissions(p_business_id)));
end;
$$;

-- Everyone may be given only what the person giving it has.
create or replace function public._assert_can_grant(p_business_id uuid, p_role text, p_custom_role_id uuid)
returns void
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_wanted text[];
  v_have text[] := public._caller_permissions(p_business_id);
  v_missing text[];
begin
  if p_role = 'owner' then
    raise exception 'There can be only one owner';
  end if;
  if p_role not in ('admin', 'manager', 'cashier', 'waiter', 'kitchen') then
    raise exception 'Choose a role';
  end if;
  if p_custom_role_id is not null then
    if not exists (select 1 from public.staff_roles r
                    where r.id = p_custom_role_id and r.business_id = p_business_id and r.base_role = p_role) then
      raise exception 'That role does not exist';
    end if;
  end if;
  v_wanted := public._permissions_of(p_role, p_custom_role_id);
  select array_agg(x) into v_missing from unnest(v_wanted) x where not (x = any (v_have));
  if v_missing is not null then
    raise exception 'You cannot give a role that can do more than you can';
  end if;
end;
$$;

create or replace function public._clean_branch_ids(p_business_id uuid, p_branch_ids uuid[])
returns uuid[]
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(array_agg(distinct b.id), '{}'::uuid[])
    from public.branches b
   where b.business_id = p_business_id and b.id = any (coalesce(p_branch_ids, '{}'::uuid[]));
$$;

create or replace function public.invite_staff(
  p_business_id uuid,
  p_email text,
  p_full_name text,
  p_phone text,
  p_role text,
  p_custom_role_id uuid default null,
  p_branch_ids uuid[] default '{}'::uuid[]
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  v_email text := lower(btrim(coalesce(p_email, '')));
  v_name text := nullif(left(btrim(coalesce(p_full_name, '')), 120), '');
  v_phone text := nullif(left(btrim(coalesce(p_phone, '')), 32), '');
  v_branches uuid[];
  v_invite public.staff_invites%rowtype;
begin
  if auth.uid() is null or not public.can_manage_staff(p_business_id) then
    raise exception 'You do not have permission to add staff';
  end if;
  if v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
    raise exception 'Enter a valid email address';
  end if;
  perform public._assert_can_grant(p_business_id, p_role, p_custom_role_id);
  if exists (
       select 1 from public.business_members m
         join auth.users u on u.id = m.user_id
        where m.business_id = p_business_id and m.is_active and lower(u.email) = v_email) then
    raise exception 'This person is already on your team';
  end if;
  v_branches := public._clean_branch_ids(p_business_id, p_branch_ids);

  insert into public.staff_invites (business_id, email, full_name, phone, role, custom_role_id, branch_ids, invited_by)
  values (p_business_id, v_email, v_name, v_phone, p_role, p_custom_role_id, v_branches, auth.uid())
  on conflict (business_id, email) where status = 'pending'
  do update set full_name = excluded.full_name, phone = excluded.phone, role = excluded.role,
                custom_role_id = excluded.custom_role_id, branch_ids = excluded.branch_ids,
                invited_by = excluded.invited_by, expires_at = now() + interval '14 days',
                created_at = now()
  returning * into v_invite;

  perform public._log_activity(p_business_id, null, 'staff.invited', 'invite', v_invite.id,
    'Invited ' || v_email || ' as ' || p_role, jsonb_build_object('role', p_role, 'custom_role_id', p_custom_role_id));
  return jsonb_build_object('id', v_invite.id, 'email', v_invite.email, 'expires_at', v_invite.expires_at);
end;
$$;

create or replace function public.revoke_staff_invite(p_invite_id uuid)
returns void
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  i public.staff_invites%rowtype;
begin
  select * into i from public.staff_invites where id = p_invite_id for update;
  if not found or auth.uid() is null or not public.can_manage_staff(i.business_id) then
    raise exception 'Invitation not found';
  end if;
  if i.status <> 'pending' then
    return;
  end if;
  update public.staff_invites set status = 'revoked' where id = i.id;
  perform public._log_activity(i.business_id, null, 'staff.invite_revoked', 'invite', i.id,
    'Cancelled the invitation for ' || i.email, '{}'::jsonb);
end;
$$;

-- Turns the invitation into a membership.
create or replace function public._accept_invite(p_invite_id uuid, p_user_id uuid)
returns void
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  i public.staff_invites%rowtype;
  v_branch uuid;
begin
  select * into i from public.staff_invites where id = p_invite_id and status = 'pending' for update;
  if not found then
    return;
  end if;
  insert into public.business_members (business_id, user_id, role, custom_role_id, invited_by, is_active)
  values (i.business_id, p_user_id, i.role, i.custom_role_id, i.invited_by, true)
  on conflict (business_id, user_id) do update
    set role = case when public.business_members.role = 'owner' then 'owner' else excluded.role end,
        custom_role_id = case when public.business_members.role = 'owner' then null else excluded.custom_role_id end,
        is_active = true, deactivated_at = null;

  delete from public.member_branches where business_id = i.business_id and user_id = p_user_id;
  foreach v_branch in array i.branch_ids loop
    insert into public.member_branches (business_id, user_id, branch_id)
    select i.business_id, p_user_id, b.id from public.branches b
     where b.id = v_branch and b.business_id = i.business_id
    on conflict do nothing;
  end loop;

  update public.profiles
     set full_name = coalesce(nullif(btrim(coalesce(full_name, '')), ''), i.full_name),
         phone = coalesce(nullif(btrim(coalesce(phone, '')), ''), i.phone)
   where id = p_user_id;

  update public.staff_invites
     set status = 'accepted', accepted_by = p_user_id, accepted_at = now()
   where id = i.id;
  insert into public.staff_activity (business_id, actor_id, action, entity_type, entity_id, summary, meta)
  values (i.business_id, p_user_id, 'staff.joined', 'member', p_user_id,
          'Joined the team as ' || i.role, jsonb_build_object('invite_id', i.id));
end;
$$;

-- Called when someone signs in. A person with no team yet joins what they were invited
-- to at once. Someone who already works somewhere sees the invitation and chooses.
create or replace function public.accept_staff_invites()
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  v_email text;
  v_has_team boolean;
  v_accepted int := 0;
  i record;
begin
  if auth.uid() is null then
    return jsonb_build_object('accepted', 0, 'pending', 0);
  end if;
  select lower(btrim(email)) into v_email from auth.users where id = auth.uid();
  if v_email is null then
    return jsonb_build_object('accepted', 0, 'pending', 0);
  end if;
  update public.staff_invites set status = 'revoked'
   where status = 'pending' and email = v_email and expires_at < now();

  select exists (select 1 from public.business_members where user_id = auth.uid() and is_active) into v_has_team;
  if not v_has_team then
    for i in select id from public.staff_invites
              where status = 'pending' and email = v_email order by created_at loop
      perform public._accept_invite(i.id, auth.uid());
      v_accepted := v_accepted + 1;
    end loop;
  end if;
  return jsonb_build_object(
    'accepted', v_accepted,
    'pending', (select count(*) from public.staff_invites where status = 'pending' and email = v_email));
end;
$$;

create or replace function public.my_staff_invites()
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_email text;
begin
  if auth.uid() is null then
    return '[]'::jsonb;
  end if;
  select lower(btrim(email)) into v_email from auth.users where id = auth.uid();
  return coalesce((
    select jsonb_agg(jsonb_build_object(
             'id', i.id, 'role', i.role, 'role_name', r.name, 'created_at', i.created_at,
             'business_name_en', b.name_en, 'business_name_bn', b.name_bn
           ) order by i.created_at desc)
      from public.staff_invites i
      join public.businesses b on b.id = i.business_id
      left join public.staff_roles r on r.id = i.custom_role_id
     where i.status = 'pending' and i.email = v_email and i.expires_at >= now()
  ), '[]'::jsonb);
end;
$$;

create or replace function public.respond_staff_invite(p_invite_id uuid, p_accept boolean)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  v_email text;
  i public.staff_invites%rowtype;
begin
  if auth.uid() is null then
    raise exception 'Sign in first';
  end if;
  select lower(btrim(email)) into v_email from auth.users where id = auth.uid();
  select * into i from public.staff_invites
   where id = p_invite_id and status = 'pending' and email = v_email and expires_at >= now() for update;
  if not found then
    raise exception 'This invitation is no longer available';
  end if;
  if p_accept then
    perform public._accept_invite(i.id, auth.uid());
  else
    update public.staff_invites set status = 'declined' where id = i.id;
  end if;
  return jsonb_build_object('ok', true, 'accepted', p_accept);
end;
$$;

-- Signs a person out of every device, unless they also work for another business.
create or replace function public._end_sessions(p_user_id uuid)
returns void
language plpgsql
volatile
security definer
set search_path = public
as $$
begin
  if exists (select 1 from public.business_members where user_id = p_user_id and is_active) then
    return;
  end if;
  if to_regclass('auth.sessions') is not null then
    execute 'delete from auth.sessions where user_id = $1' using p_user_id;
  end if;
  if to_regclass('auth.refresh_tokens') is not null then
    begin
      execute 'delete from auth.refresh_tokens where user_id = $1::text' using p_user_id;
    exception when others then
      null;
    end;
  end if;
end;
$$;

create or replace function public.update_staff_member(
  p_business_id uuid,
  p_user_id uuid,
  p_role text default null,
  p_custom_role_id uuid default null,
  p_branch_ids uuid[] default null,
  p_is_active boolean default null,
  p_note text default null
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  m public.business_members%rowtype;
  v_have text[] := public._caller_permissions(p_business_id);
  v_target text[];
  v_branch uuid;
  v_clean uuid[];
  v_summary text := 'Updated a team member';
begin
  if auth.uid() is null or not public.can_manage_staff(p_business_id) then
    raise exception 'You do not have permission to manage staff';
  end if;
  select * into m from public.business_members
   where business_id = p_business_id and user_id = p_user_id for update;
  if not found then
    raise exception 'That person is not on your team';
  end if;
  if m.role = 'owner' then
    raise exception 'The owner cannot be changed';
  end if;
  if p_user_id = auth.uid() then
    raise exception 'You cannot change your own role or access';
  end if;
  -- A person with more power than you cannot be edited by you.
  select array_agg(x) into v_target
    from unnest(public._permissions_of(m.role, m.custom_role_id)) x
   where not (x = any (v_have));
  if v_target is not null then
    raise exception 'You cannot change someone who can do more than you can';
  end if;

  if p_role is not null then
    perform public._assert_can_grant(p_business_id, p_role, p_custom_role_id);
    update public.business_members
       set role = p_role, custom_role_id = p_custom_role_id
     where business_id = p_business_id and user_id = p_user_id;
    v_summary := 'Changed the role to ' || p_role;
  end if;

  if p_branch_ids is not null then
    v_clean := public._clean_branch_ids(p_business_id, p_branch_ids);
    delete from public.member_branches where business_id = p_business_id and user_id = p_user_id;
    foreach v_branch in array v_clean loop
      insert into public.member_branches (business_id, user_id, branch_id)
      values (p_business_id, p_user_id, v_branch);
    end loop;
  end if;

  if p_note is not null then
    update public.business_members
       set note = nullif(left(btrim(p_note), 200), '')
     where business_id = p_business_id and user_id = p_user_id;
  end if;

  if p_is_active is not null and p_is_active is distinct from m.is_active then
    update public.business_members
       set is_active = p_is_active,
           deactivated_at = case when p_is_active then null else now() end,
           pin_hash = case when p_is_active then pin_hash else null end,
           pin_set_at = case when p_is_active then pin_set_at else null end
     where business_id = p_business_id and user_id = p_user_id;
    v_summary := case when p_is_active then 'Gave access back' else 'Removed access' end;
    if not p_is_active then
      perform public._end_sessions(p_user_id);
    end if;
  end if;

  perform public._log_activity(p_business_id, null, 'staff.updated', 'member', p_user_id, v_summary,
    jsonb_build_object('role', p_role, 'is_active', p_is_active));
  return public.list_staff(p_business_id);
end;
$$;

create or replace function public.revoke_staff_sessions(p_business_id uuid, p_user_id uuid)
returns void
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  m public.business_members%rowtype;
begin
  if auth.uid() is null or not public.can_manage_staff(p_business_id) then
    raise exception 'You do not have permission to manage staff';
  end if;
  select * into m from public.business_members where business_id = p_business_id and user_id = p_user_id;
  if not found or m.role = 'owner' then
    raise exception 'That person cannot be signed out from here';
  end if;
  -- Takes away the PIN lock too, so the person has to sign in with their password again.
  update public.business_members set pin_hash = null, pin_set_at = null, pin_failed = 0, pin_locked_until = null
   where business_id = p_business_id and user_id = p_user_id;
  if to_regclass('auth.sessions') is not null then
    execute 'delete from auth.sessions where user_id = $1' using p_user_id;
  end if;
  perform public._log_activity(p_business_id, null, 'staff.signed_out', 'member', p_user_id,
    'Signed a team member out of every device', '{}'::jsonb);
end;
$$;

-- ----------------------------------------------------------------------------
-- Custom roles
-- ----------------------------------------------------------------------------
create or replace function public.save_staff_role(
  p_business_id uuid,
  p_id uuid,
  p_name text,
  p_description text,
  p_base_role text,
  p_permissions text[]
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  v_name text := btrim(coalesce(p_name, ''));
  v_have text[] := public._caller_permissions(p_business_id);
  v_perms text[];
  v_missing text[];
  v_row public.staff_roles%rowtype;
begin
  if auth.uid() is null or not public.can_manage_staff(p_business_id) then
    raise exception 'You do not have permission to manage roles';
  end if;
  if char_length(v_name) < 2 or char_length(v_name) > 40 then
    raise exception 'Give the role a name of 2 to 40 characters';
  end if;
  if p_base_role not in ('admin', 'manager', 'cashier', 'waiter', 'kitchen') then
    raise exception 'Choose the role this one starts from';
  end if;
  select coalesce(array_agg(distinct x), '{}'::text[]) into v_perms
    from unnest(coalesce(p_permissions, '{}'::text[])) x;
  if not (v_perms <@ public.permission_catalog()) then
    raise exception 'Unknown permission';
  end if;
  select array_agg(x) into v_missing from unnest(v_perms) x where not (x = any (v_have));
  if v_missing is not null then
    raise exception 'You cannot give a permission you do not have yourself';
  end if;
  if not ('orders.operate' = any (v_perms)) and p_base_role <> 'kitchen' then
    -- Everyone who works a shift needs to see and move orders.
    v_perms := v_perms || 'orders.operate'::text;
  end if;

  if p_id is null then
    insert into public.staff_roles (business_id, name, description, base_role, permissions)
    values (p_business_id, v_name, nullif(left(btrim(coalesce(p_description, '')), 200), ''), p_base_role, v_perms)
    returning * into v_row;
  else
    update public.staff_roles
       set name = v_name, description = nullif(left(btrim(coalesce(p_description, '')), 200), ''),
           base_role = p_base_role, permissions = v_perms
     where id = p_id and business_id = p_business_id
    returning * into v_row;
    if not found then
      raise exception 'That role does not exist';
    end if;
    -- Members keep the same base role as the role they hold.
    update public.business_members set role = p_base_role
     where custom_role_id = p_id and role <> 'owner';
  end if;
  perform public._log_activity(p_business_id, null, 'staff.role_saved', 'role', v_row.id,
    'Saved the role ' || v_row.name, jsonb_build_object('permissions', to_jsonb(v_row.permissions)));
  return jsonb_build_object('id', v_row.id, 'name', v_row.name, 'base_role', v_row.base_role,
                            'permissions', to_jsonb(v_row.permissions));
exception when unique_violation then
  raise exception 'You already have a role with this name';
end;
$$;

create or replace function public.delete_staff_role(p_id uuid)
returns void
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  r public.staff_roles%rowtype;
  v_count int;
begin
  select * into r from public.staff_roles where id = p_id;
  if not found or auth.uid() is null or not public.can_manage_staff(r.business_id) then
    raise exception 'That role does not exist';
  end if;
  select count(*) into v_count from public.business_members where custom_role_id = p_id;
  if v_count > 0 then
    raise exception 'Move the % people with this role to another role first', v_count;
  end if;
  delete from public.staff_roles where id = p_id;
  perform public._log_activity(r.business_id, null, 'staff.role_deleted', 'role', p_id,
    'Deleted the role ' || r.name, '{}'::jsonb);
end;
$$;

-- ----------------------------------------------------------------------------
-- PIN lock for shared devices. The PIN unlocks the screen of a device where the person
-- is already signed in; it is never a way to sign in.
-- ----------------------------------------------------------------------------
create or replace function public._pin_hash(p_business_id uuid, p_pin text, p_salt text)
returns text
language sql
immutable
as $$
  select p_salt || ':' || encode(sha256(convert_to(p_salt || ':' || p_business_id::text || ':' || p_pin, 'utf8')), 'hex');
$$;

create or replace function public._pin_is_weak(p_pin text)
returns boolean
language sql
immutable
as $$
  select p_pin ~ '^(.)\1+$'
      or '0123456789' like '%' || p_pin || '%'
      or '9876543210' like '%' || p_pin || '%';
$$;

create or replace function public.set_my_pin(p_business_id uuid, p_pin text)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  v_salt text := substr(md5(random()::text || clock_timestamp()::text || coalesce(auth.uid()::text, '')), 1, 16);
begin
  if auth.uid() is null or not public.is_business_member(p_business_id) then
    raise exception 'You are not part of this business';
  end if;
  if p_pin is null or p_pin !~ '^[0-9]{4,6}$' then
    raise exception 'Use 4 to 6 digits for the PIN';
  end if;
  if public._pin_is_weak(p_pin) then
    raise exception 'Choose a PIN that is not a repeat or a sequence of digits';
  end if;
  update public.business_members
     set pin_hash = public._pin_hash(p_business_id, p_pin, v_salt),
         pin_set_at = now(), pin_failed = 0, pin_locked_until = null
   where business_id = p_business_id and user_id = auth.uid();
  perform public._log_activity(p_business_id, null, 'staff.pin_set', 'member', auth.uid(), 'Set a PIN lock', '{}'::jsonb);
  return jsonb_build_object('ok', true);
end;
$$;

create or replace function public.verify_my_pin(p_business_id uuid, p_pin text)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  m public.business_members%rowtype;
  v_salt text;
  v_failed int;
begin
  if auth.uid() is null then
    return jsonb_build_object('ok', false, 'error', 'signed_out');
  end if;
  select * into m from public.business_members
   where business_id = p_business_id and user_id = auth.uid() and is_active for update;
  if not found or m.pin_hash is null then
    return jsonb_build_object('ok', false, 'error', 'no_pin');
  end if;
  if m.pin_locked_until is not null and m.pin_locked_until > now() then
    return jsonb_build_object('ok', false, 'error', 'locked', 'locked_until', m.pin_locked_until);
  end if;
  v_salt := split_part(m.pin_hash, ':', 1);
  if p_pin is not null and public._pin_hash(p_business_id, p_pin, v_salt) = m.pin_hash then
    update public.business_members set pin_failed = 0, pin_locked_until = null
     where business_id = p_business_id and user_id = auth.uid();
    return jsonb_build_object('ok', true);
  end if;
  v_failed := m.pin_failed + 1;
  if v_failed >= 5 then
    update public.business_members set pin_failed = 0, pin_locked_until = now() + interval '10 minutes'
     where business_id = p_business_id and user_id = auth.uid();
    return jsonb_build_object('ok', false, 'error', 'locked', 'locked_until', now() + interval '10 minutes');
  end if;
  update public.business_members set pin_failed = v_failed
   where business_id = p_business_id and user_id = auth.uid();
  return jsonb_build_object('ok', false, 'error', 'wrong', 'attempts_left', 5 - v_failed);
end;
$$;

create or replace function public.clear_my_pin(p_business_id uuid)
returns void
language plpgsql
volatile
security definer
set search_path = public
as $$
begin
  if auth.uid() is null or not public.is_business_member(p_business_id) then
    raise exception 'You are not part of this business';
  end if;
  update public.business_members
     set pin_hash = null, pin_set_at = null, pin_failed = 0, pin_locked_until = null
   where business_id = p_business_id and user_id = auth.uid();
end;
$$;

create or replace function public.reset_staff_pin(p_business_id uuid, p_user_id uuid)
returns void
language plpgsql
volatile
security definer
set search_path = public
as $$
begin
  if auth.uid() is null or not public.can_manage_staff(p_business_id) then
    raise exception 'You do not have permission to manage staff';
  end if;
  update public.business_members
     set pin_hash = null, pin_set_at = null, pin_failed = 0, pin_locked_until = null
   where business_id = p_business_id and user_id = p_user_id and role <> 'owner';
  perform public._log_activity(p_business_id, null, 'staff.pin_reset', 'member', p_user_id,
    'Removed a team member''s PIN', '{}'::jsonb);
end;
$$;

-- ----------------------------------------------------------------------------
-- Activity log: staff actions and order actions, newest first
-- ----------------------------------------------------------------------------
create or replace function public.get_staff_activity(
  p_business_id uuid,
  p_actor uuid default null,
  p_from timestamptz default null,
  p_to timestamptz default null,
  p_limit int default 50,
  p_offset int default 0
)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  if auth.uid() is null
     or not (public.can_manage_staff(p_business_id) or public.can_view_reports(p_business_id)) then
    return jsonb_build_object('error', 'not_allowed');
  end if;
  return jsonb_build_object('rows', coalesce((
    select jsonb_agg(jsonb_build_object(
             'at', x.at, 'actor_id', x.actor_id,
             'actor_name', (select coalesce(nullif(btrim(p.full_name), ''), 'Staff member')
                              from public.profiles p where p.id = x.actor_id),
             'source', x.source, 'action', x.action, 'summary', x.summary,
             'order_no', x.order_no, 'order_id', x.order_id, 'branch_id', x.branch_id
           ) order by x.at desc)
      from (
        select * from (
          select a.created_at as at, a.actor_id, 'staff'::text as source, a.action, a.summary,
                 null::bigint as order_no, null::uuid as order_id, a.branch_id
            from public.staff_activity a
           where a.business_id = p_business_id
          union all
          select e.created_at, e.actor_id, 'order'::text,
                 e.kind || coalesce(':' || e.to_status, ''), e.message, o.order_no, o.id, o.branch_id
            from public.order_events e
            join public.orders o on o.id = e.order_id
           where e.business_id = p_business_id and e.actor_kind = 'staff'
        ) u
         where (p_actor is null or u.actor_id = p_actor)
           and (p_from is null or u.at >= p_from)
           and (p_to is null or u.at < p_to)
           and (u.branch_id is null or public.can_access_branch(u.branch_id))
         order by u.at desc
         limit greatest(1, least(coalesce(p_limit, 50), 200))
        offset greatest(coalesce(p_offset, 0), 0)
      ) x
  ), '[]'::jsonb));
end;
$$;

-- ----------------------------------------------------------------------------
-- Quick sold out for kitchen and managers
-- ----------------------------------------------------------------------------
create or replace function public.set_dish_availability(
  p_item_id uuid,
  p_sold_out boolean,
  p_until timestamptz default null,
  p_branch_id uuid default null
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  v_business uuid := public.business_of_item(p_item_id);
  v_name text;
begin
  if v_business is null or auth.uid() is null or not public.can_set_availability(v_business) then
    raise exception 'You do not have permission to change availability';
  end if;
  select coalesce(name_en, name_bn) into v_name from public.menu_items where id = p_item_id;
  if p_branch_id is null then
    update public.menu_items
       set is_sold_out = coalesce(p_sold_out, false),
           sold_out_until = case when coalesce(p_sold_out, false) then p_until else null end
     where id = p_item_id;
  else
    if public.business_of_branch(p_branch_id) is distinct from v_business or not public.can_access_branch(p_branch_id) then
      raise exception 'Branch not found';
    end if;
    insert into public.branch_item_settings (branch_id, item_id, is_sold_out, sold_out_until)
    values (p_branch_id, p_item_id, coalesce(p_sold_out, false),
            case when coalesce(p_sold_out, false) then p_until else null end)
    on conflict (branch_id, item_id) do update
      set is_sold_out = excluded.is_sold_out, sold_out_until = excluded.sold_out_until;
  end if;
  perform public._log_activity(v_business, p_branch_id, 'menu.availability', 'item', p_item_id,
    case when coalesce(p_sold_out, false) then 'Marked ' || coalesce(v_name, 'a dish') || ' sold out'
         else 'Made ' || coalesce(v_name, 'a dish') || ' available' end,
    jsonb_build_object('until', p_until));
  return jsonb_build_object('ok', true, 'sold_out', coalesce(p_sold_out, false));
end;
$$;

-- ----------------------------------------------------------------------------
-- Privileges. Every function of this migration is closed to the public and to anonymous
-- visitors; internal ones are closed to signed-in users as well.
-- ----------------------------------------------------------------------------
do $$
declare
  r record;
begin
  for r in
    select p.oid::regprocedure as sig, p.proname
      from pg_proc p
      join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public'
       and p.proname = any (array[
         'member_has_permission','can_create_orders','can_operate_tables','can_operate_kitchen',
         'can_manage_delivery','can_set_availability','can_edit_prices','can_manage_staff',
         'can_view_reports','can_access_branch','can_access_order',
         'get_my_access','list_team','list_staff','invite_staff','revoke_staff_invite',
         'accept_staff_invites','my_staff_invites','respond_staff_invite','update_staff_member',
         'revoke_staff_sessions','save_staff_role','delete_staff_role','set_my_pin','verify_my_pin',
         'clear_my_pin','reset_staff_pin','get_staff_activity','set_dish_availability'])
  loop
    execute format('revoke all on function %s from public, anon', r.sig);
    execute format('grant execute on function %s to authenticated', r.sig);
  end loop;

  for r in
    select p.oid::regprocedure as sig
      from pg_proc p
      join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public'
       and p.proname = any (array[
         '_permissions_of','_caller_permissions','_assert_can_grant','_clean_branch_ids',
         '_accept_invite','_end_sessions','_pin_hash','_pin_is_weak','_log_activity',
         '_floor_label','_tables_sync_floor','_tables_block_delete_when_seated','_riders_fill_business',
         '_orders_branch_guard','_orders_track_actors','_orders_sync_items',
         '_order_items_guard_settled','_guard_price_edit'])
  loop
    execute format('revoke all on function %s from public, anon, authenticated', r.sig);
  end loop;
end;
$$;
