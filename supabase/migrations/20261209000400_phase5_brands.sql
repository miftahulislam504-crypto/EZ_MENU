-- ============================================================================
-- EZ Menu Phase 5, slice D: multi-brand management
--
--   brand_groups          a named set of businesses that one owner runs together
--   businesses.group_id   the group a business belongs to (null when it is on its own)
--
-- Principles
--   * Nothing changes for a person with one business. A group is optional, and a business is
--     in at most one group.
--   * Only the OWNER of a business can put it in a group or take it out. The owner of the group
--     is that same person, so a group never holds a business its owner does not own.
--   * Staff of a business never learn that a group exists: group names are only shown to the
--     group owner, and every group function answers 'Brand group not found' for anyone else.
--   * Groups give a combined view and nothing else. Menus, orders, staff, offers and
--     settings stay inside each business, so there is no way for one brand to see another.
--   * The combined numbers are computed by the same functions as the Phase 4 reports
--     (_report_totals), so a brand row here is identical to that brand's own Reports screen.
--   * businesses.group_id cannot be written directly (an admin may update other columns of a
--     business, but not this one). Only the functions below, which set a session flag, change it.
--
-- Permissions (no new keys): owner of the business for grouping, owner of the group for the
-- combined view. Today's figures in list_my_businesses follow 'reports.view' of each business.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- Tables
-- ----------------------------------------------------------------------------
create table public.brand_groups (
  id         uuid primary key default gen_random_uuid(),
  owner_id   uuid not null references auth.users (id) on delete cascade,
  name       text not null check (char_length(btrim(name)) between 2 and 80),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create unique index brand_groups_owner_name_idx on public.brand_groups (owner_id, lower(btrim(name)));
create index brand_groups_owner_idx on public.brand_groups (owner_id);
alter table public.brand_groups enable row level security;
create trigger brand_groups_set_updated_at before update on public.brand_groups
  for each row execute function public.set_updated_at();

alter table public.businesses add column group_id uuid references public.brand_groups (id) on delete set null;
create index businesses_group_idx on public.businesses (group_id) where group_id is not null;

revoke all on public.brand_groups from anon, authenticated;

-- ----------------------------------------------------------------------------
-- Guard: the group of a business is changed only by the functions of this file
-- ----------------------------------------------------------------------------
create or replace function public._guard_business_group()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if auth.uid() is null or coalesce(current_setting('ez.group_change', true), '') = '1' then
    return new;
  end if;
  if tg_op = 'INSERT' then
    if new.group_id is not null then
      raise exception 'The brand group of a business is changed from the brand groups screen';
    end if;
  elsif new.group_id is distinct from old.group_id then
    raise exception 'The brand group of a business is changed from the brand groups screen';
  end if;
  return new;
end;
$$;

create trigger businesses_guard_group
  before insert or update of group_id on public.businesses
  for each row execute function public._guard_business_group();

-- ----------------------------------------------------------------------------
-- Helpers
-- ----------------------------------------------------------------------------
-- True when the caller is an active owner member of the business.
create or replace function public._is_business_owner(p_business_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select auth.uid() is not null and exists (
    select 1 from public.business_members m
     where m.business_id = p_business_id and m.user_id = auth.uid() and m.is_active and m.role = 'owner');
$$;

-- Stops unless the caller owns the group. The message is the same for a group that does not exist.
create or replace function public._group_require(p_group_id uuid)
returns void
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  if auth.uid() is null then
    raise exception 'Sign in to manage brand groups';
  end if;
  if p_group_id is null or not exists (select 1 from public.brand_groups g where g.id = p_group_id and g.owner_id = auth.uid()) then
    raise exception 'Brand group not found';
  end if;
end;
$$;

-- The businesses of a group that the caller still owns.
create or replace function public._group_businesses(p_group_id uuid)
returns uuid[]
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(array_agg(b.id order by lower(coalesce(nullif(btrim(b.name_en), ''), b.name_bn, b.slug)), b.id), '{}'::uuid[])
    from public.businesses b
   where b.group_id = p_group_id and public._is_business_owner(b.id);
$$;

-- Writes the group of some businesses. This is the only place that lifts the guard.
create or replace function public._group_assign(p_business_ids uuid[], p_group_id uuid)
returns void
language plpgsql
volatile
security definer
set search_path = public
as $$
begin
  perform set_config('ez.group_change', '1', true);
  update public.businesses set group_id = p_group_id where id = any (p_business_ids);
  perform set_config('ez.group_change', '', true);
end;
$$;

create or replace function public._group_json(p_group_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = public
as $$
  select jsonb_build_object(
    'id', g.id,
    'name', g.name,
    'created_at', g.created_at,
    'business_ids', to_jsonb(public._group_businesses(g.id)),
    'brand_count', coalesce(array_length(public._group_businesses(g.id), 1), 0))
    from public.brand_groups g where g.id = p_group_id;
$$;

create or replace function public._brand_label(p_business_id uuid)
returns text
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(nullif(btrim(b.name_en), ''), nullif(btrim(b.name_bn), ''), b.slug) from public.businesses b where b.id = p_business_id;
$$;

-- Report totals plus the extra figures of the combined view. Built on _report_totals.
create or replace function public._brand_totals(p_branches uuid[], p_from timestamptz, p_to timestamptz)
returns jsonb
language sql
stable
security definer
set search_path = public
as $$
  with t as (select public._report_totals(p_branches, p_from, p_to) as j)
  select t.j || jsonb_build_object(
    'gross', t.j -> 'subtotal',
    'net', ((t.j ->> 'sales')::numeric - (t.j ->> 'tax')::numeric),
    'unique_customers', (select count(distinct o.customer_phone) from public.orders o
                          where o.branch_id = any (p_branches) and o.placed_at >= p_from and o.placed_at < p_to
                            and o.status not in ('cancelled', 'rejected', 'pending_payment')
                            and o.customer_phone is not null))
    from t;
$$;

-- ----------------------------------------------------------------------------
-- My businesses (for the switcher and the brands screen)
-- ----------------------------------------------------------------------------
create or replace function public.list_my_businesses()
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    return jsonb_build_object('businesses', '[]'::jsonb, 'groups', '[]'::jsonb);
  end if;
  return jsonb_build_object(
    'businesses', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', b.id,
               'slug', b.slug,
               'name_en', b.name_en,
               'name_bn', b.name_bn,
               'business_type', b.business_type,
               'logo_url', b.logo_url,
               'brand_color', b.brand_color,
               'timezone', b.timezone,
               'currency', b.currency,
               'role', m.role,
               'is_owner', m.role = 'owner',
               'group_id', g.id,
               'group_name', g.name,
               'onboarding_done', b.onboarding_completed_at is not null,
               'menu_published', b.menu_published,
               'branch_count', (select count(*) from public.branches br
                                 where br.business_id = b.id and br.is_active and public.can_access_branch(br.id)),
               'created_at', b.created_at,
               'today', case when public.member_has_permission(b.id, 'reports.view') then (
                          select jsonb_build_object(
                                   'orders', count(*) filter (where o.status not in ('cancelled', 'rejected', 'pending_payment')),
                                   'sales', coalesce(sum(o.total) filter (where o.status not in ('cancelled', 'rejected', 'pending_payment')), 0))
                            from public.orders o
                           where o.branch_id in (select br.id from public.branches br
                                                  where br.business_id = b.id and public.can_access_branch(br.id))
                             and o.placed_at >= (((now() at time zone b.timezone)::date)::timestamp at time zone b.timezone)
                             and o.placed_at < ((((now() at time zone b.timezone)::date + 1))::timestamp at time zone b.timezone))
                        else null end)
             order by lower(coalesce(nullif(btrim(b.name_en), ''), b.name_bn, b.slug)), b.id)
        from public.businesses b
        join public.business_members m on m.business_id = b.id and m.user_id = v_uid and m.is_active
        left join public.brand_groups g on g.id = b.group_id and g.owner_id = v_uid and m.role = 'owner'), '[]'::jsonb),
    'groups', coalesce((
      select jsonb_agg(public._group_json(g.id) order by lower(g.name), g.id)
        from public.brand_groups g where g.owner_id = v_uid), '[]'::jsonb));
end;
$$;

-- ----------------------------------------------------------------------------
-- Groups
-- ----------------------------------------------------------------------------
create or replace function public.create_brand_group(p_name text, p_business_ids uuid[] default '{}'::uuid[])
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_name text := btrim(coalesce(p_name, ''));
  v_ids uuid[];
  v_id uuid;
  v_bad uuid;
begin
  if v_uid is null then
    raise exception 'Sign in to manage brand groups';
  end if;
  if char_length(v_name) < 2 or char_length(v_name) > 80 then
    raise exception 'A group name needs 2 to 80 characters';
  end if;
  if (select count(*) from public.brand_groups g where g.owner_id = v_uid) >= 20 then
    raise exception 'You can have up to 20 brand groups';
  end if;
  if exists (select 1 from public.brand_groups g where g.owner_id = v_uid and lower(btrim(g.name)) = lower(v_name)) then
    raise exception 'You already have a group with this name';
  end if;

  select coalesce(array_agg(distinct x), '{}'::uuid[]) into v_ids from unnest(coalesce(p_business_ids, '{}'::uuid[])) x where x is not null;
  if coalesce(array_length(v_ids, 1), 0) > 50 then
    raise exception 'A group can hold up to 50 brands';
  end if;
  foreach v_bad in array v_ids loop
    if not public._is_business_owner(v_bad) then
      raise exception 'Only the owner of a business can add it to a group';
    end if;
    if exists (select 1 from public.businesses b where b.id = v_bad and b.group_id is not null) then
      raise exception '% already belongs to a group', public._brand_label(v_bad);
    end if;
  end loop;

  insert into public.brand_groups (owner_id, name) values (v_uid, v_name) returning id into v_id;
  perform public._group_assign(v_ids, v_id);
  foreach v_bad in array v_ids loop
    perform public._log_activity(v_bad, null, 'brand_group.add', 'brand_group', v_id,
      'Added to the brand group ' || v_name, jsonb_build_object('group', v_name));
  end loop;
  return public._group_json(v_id);
end;
$$;

create or replace function public.rename_brand_group(p_group_id uuid, p_name text)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  v_name text := btrim(coalesce(p_name, ''));
begin
  perform public._group_require(p_group_id);
  if char_length(v_name) < 2 or char_length(v_name) > 80 then
    raise exception 'A group name needs 2 to 80 characters';
  end if;
  if exists (select 1 from public.brand_groups g
              where g.owner_id = auth.uid() and g.id <> p_group_id and lower(btrim(g.name)) = lower(v_name)) then
    raise exception 'You already have a group with this name';
  end if;
  update public.brand_groups set name = v_name where id = p_group_id;
  return public._group_json(p_group_id);
end;
$$;

create or replace function public.add_business_to_group(p_group_id uuid, p_business_id uuid)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  v_current uuid;
  v_name text;
begin
  perform public._group_require(p_group_id);
  if p_business_id is null or not public._is_business_owner(p_business_id) then
    raise exception 'Only the owner of a business can add it to a group';
  end if;
  select group_id into v_current from public.businesses where id = p_business_id;
  if v_current = p_group_id then
    return public._group_json(p_group_id);
  end if;
  if v_current is not null then
    raise exception '% already belongs to another group. Remove it from that group first', public._brand_label(p_business_id);
  end if;
  if coalesce(array_length(public._group_businesses(p_group_id), 1), 0) >= 50 then
    raise exception 'A group can hold up to 50 brands';
  end if;
  select name into v_name from public.brand_groups where id = p_group_id;
  perform public._group_assign(array[p_business_id], p_group_id);
  perform public._log_activity(p_business_id, null, 'brand_group.add', 'brand_group', p_group_id,
    'Added to the brand group ' || v_name, jsonb_build_object('group', v_name));
  return public._group_json(p_group_id);
end;
$$;

create or replace function public.remove_business_from_group(p_business_id uuid)
returns void
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  v_group uuid;
  v_name text;
begin
  if auth.uid() is null or p_business_id is null or not public._is_business_owner(p_business_id) then
    raise exception 'Only the owner of a business can remove it from a group';
  end if;
  select group_id into v_group from public.businesses where id = p_business_id;
  if v_group is null then
    return;
  end if;
  select name into v_name from public.brand_groups where id = v_group;
  perform public._group_assign(array[p_business_id], null);
  perform public._log_activity(p_business_id, null, 'brand_group.remove', 'brand_group', v_group,
    'Removed from the brand group ' || coalesce(v_name, ''), jsonb_build_object('group', v_name));
end;
$$;

-- Deleting a group only detaches its businesses. Nothing of a business is touched.
create or replace function public.delete_brand_group(p_group_id uuid)
returns void
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  v_name text;
  v_ids uuid[];
  v_one uuid;
begin
  perform public._group_require(p_group_id);
  select name into v_name from public.brand_groups where id = p_group_id;
  select coalesce(array_agg(b.id), '{}'::uuid[]) into v_ids from public.businesses b where b.group_id = p_group_id;
  perform set_config('ez.group_change', '1', true);
  delete from public.brand_groups where id = p_group_id;
  perform set_config('ez.group_change', '', true);
  foreach v_one in array v_ids loop
    if public._is_business_owner(v_one) then
      perform public._log_activity(v_one, null, 'brand_group.remove', 'brand_group', p_group_id,
        'Removed from the brand group ' || v_name, jsonb_build_object('group', v_name));
    end if;
  end loop;
end;
$$;

-- ----------------------------------------------------------------------------
-- Combined view
-- ----------------------------------------------------------------------------
create or replace function public.get_group_overview(
  p_group_id uuid, p_from timestamptz default null, p_to timestamptz default null
)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_biz uuid[];
  v_to timestamptz := coalesce(p_to, now());
  v_from timestamptz := coalesce(p_from, v_to - interval '30 days');
  v_prev_from timestamptz;
  v_all uuid[] := '{}'::uuid[];
  v_rows jsonb := '[]'::jsonb;
  v_total jsonb;
  v_prev jsonb;
  v_sales numeric;
  v_brands jsonb;
  v_branches jsonb;
  v_currencies jsonb;
  r record;
  v_cur uuid[];
begin
  perform public._group_require(p_group_id);
  if v_to <= v_from then
    raise exception 'The period must end after it starts';
  end if;
  if v_to - v_from > interval '400 days' then
    v_from := v_to - interval '400 days';
  end if;
  v_prev_from := v_from - (v_to - v_from);
  v_biz := public._group_businesses(p_group_id);

  for r in
    select b.id, b.slug, b.name_en, b.name_bn, b.logo_url, b.brand_color, b.business_type, b.timezone, b.currency
      from public.businesses b where b.id = any (v_biz)
  loop
    v_cur := public._report_branches(r.id, null);
    v_all := v_all || v_cur;
    v_rows := v_rows || jsonb_build_array(jsonb_build_object(
      'business_id', r.id, 'slug', r.slug, 'name_en', r.name_en, 'name_bn', r.name_bn,
      'logo_url', r.logo_url, 'brand_color', r.brand_color, 'business_type', r.business_type,
      'timezone', r.timezone, 'currency', r.currency, 'branch_count', coalesce(array_length(v_cur, 1), 0),
      'totals', public._brand_totals(v_cur, v_from, v_to),
      'previous', public._brand_totals(v_cur, v_prev_from, v_from)));
  end loop;

  v_total := public._brand_totals(v_all, v_from, v_to);
  v_prev := public._brand_totals(v_all, v_prev_from, v_from);
  v_sales := (v_total ->> 'sales')::numeric;

  select coalesce(jsonb_agg(x || jsonb_build_object(
           'share_pct', case when v_sales > 0 then round((x -> 'totals' ->> 'sales')::numeric * 100 / v_sales, 1) else 0 end)
         order by (x -> 'totals' ->> 'sales')::numeric desc, lower(coalesce(nullif(btrim(x ->> 'name_en'), ''), x ->> 'name_bn', x ->> 'slug'))), '[]'::jsonb)
    into v_brands from jsonb_array_elements(v_rows) x;

  select coalesce(jsonb_agg(jsonb_build_object(
           'branch_id', br.id, 'business_id', br.business_id, 'name_en', br.name_en, 'name_bn', br.name_bn,
           'is_active', br.is_active,
           'totals', t.j,
           'share_pct', case when v_sales > 0 then round((t.j ->> 'sales')::numeric * 100 / v_sales, 1) else 0 end)
         order by (t.j ->> 'sales')::numeric desc, lower(coalesce(nullif(btrim(br.name_en), ''), br.name_bn, br.slug))), '[]'::jsonb)
    into v_branches
    from public.branches br
    cross join lateral (select public._brand_totals(array[br.id], v_from, v_to) as j) t
   where br.id = any (v_all);

  select coalesce(jsonb_agg(distinct x ->> 'currency'), '[]'::jsonb) into v_currencies from jsonb_array_elements(v_rows) x;

  return jsonb_build_object(
    'group_id', p_group_id,
    'from', v_from, 'to', v_to, 'previous_from', v_prev_from, 'previous_to', v_from,
    'brand_count', coalesce(array_length(v_biz, 1), 0),
    'currencies', v_currencies,
    'mixed_currency', jsonb_array_length(v_currencies) > 1,
    'totals', v_total,
    'previous', v_prev,
    'brands', v_brands,
    'branches', v_branches);
end;
$$;

create or replace function public.get_group_trend(
  p_group_id uuid, p_from timestamptz default null, p_to timestamptz default null
)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_to timestamptz := coalesce(p_to, now());
  v_from timestamptz := coalesce(p_from, v_to - interval '30 days');
  v_biz uuid[];
  v_br uuid[];
  v_brands jsonb := '[]'::jsonb;
  v_flat jsonb := '[]'::jsonb;
  v_series jsonb;
  v_total jsonb;
  r record;
begin
  perform public._group_require(p_group_id);
  if v_to <= v_from then
    raise exception 'The period must end after it starts';
  end if;
  if v_to - v_from > interval '400 days' then
    v_from := v_to - interval '400 days';
  end if;
  v_biz := public._group_businesses(p_group_id);

  for r in
    select b.id, b.name_en, b.name_bn, b.slug, b.brand_color, b.timezone
      from public.businesses b where b.id = any (v_biz)
     order by lower(coalesce(nullif(btrim(b.name_en), ''), b.name_bn, b.slug)), b.id
  loop
    v_br := public._report_branches(r.id, null);
    select coalesce(jsonb_agg(jsonb_build_object('date', d.day, 'orders', coalesce(x.n, 0), 'sales', coalesce(x.s, 0)) order by d.day), '[]'::jsonb)
      into v_series
      from generate_series((v_from at time zone r.timezone)::date::timestamp,
                           ((v_to - interval '1 second') at time zone r.timezone)::date::timestamp, interval '1 day') g(day_ts)
      cross join lateral (select g.day_ts::date as day) d
      left join (select (o.placed_at at time zone r.timezone)::date as day, count(*) as n, sum(o.total) as s
                   from public.orders o
                  where o.branch_id = any (v_br) and o.placed_at >= v_from and o.placed_at < v_to
                    and o.status not in ('cancelled', 'rejected', 'pending_payment') group by 1) x on x.day = d.day;
    v_flat := v_flat || v_series;
    v_brands := v_brands || jsonb_build_array(jsonb_build_object(
      'business_id', r.id, 'name_en', r.name_en, 'name_bn', r.name_bn, 'brand_color', r.brand_color, 'series', v_series));
  end loop;

  select coalesce(jsonb_agg(jsonb_build_object('date', t.d, 'orders', t.n, 'sales', t.s) order by t.d), '[]'::jsonb)
    into v_total
    from (select e ->> 'date' as d, sum((e ->> 'orders')::int) as n, sum((e ->> 'sales')::numeric) as s
            from jsonb_array_elements(v_flat) e group by 1) t;

  return jsonb_build_object('group_id', p_group_id, 'from', v_from, 'to', v_to, 'brands', v_brands, 'total', v_total);
end;
$$;

create or replace function public.get_group_best_items(
  p_group_id uuid, p_from timestamptz default null, p_to timestamptz default null, p_limit int default 10
)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_to timestamptz := coalesce(p_to, now());
  v_from timestamptz := coalesce(p_from, v_to - interval '30 days');
  v_limit int := greatest(1, least(coalesce(p_limit, 10), 50));
  v_biz uuid[];
  v_all uuid[] := '{}'::uuid[];
  v_id uuid;
  v_qty jsonb;
  v_rev jsonb;
begin
  perform public._group_require(p_group_id);
  if v_to <= v_from then
    raise exception 'The period must end after it starts';
  end if;
  if v_to - v_from > interval '400 days' then
    v_from := v_to - interval '400 days';
  end if;
  v_biz := public._group_businesses(p_group_id);
  foreach v_id in array v_biz loop
    v_all := v_all || public._report_branches(v_id, null);
  end loop;

  with s as (
    select o.business_id, i.item_id, max(i.name_en) as name_en, max(i.name_bn) as name_bn,
           sum(i.quantity)::int as quantity, sum(i.line_total) as revenue
      from public.order_items i join public.orders o on o.id = i.order_id
     where o.branch_id = any (v_all) and o.placed_at >= v_from and o.placed_at < v_to
       and o.status not in ('cancelled', 'rejected', 'pending_payment') and not i.is_voided and i.item_id is not null
     group by o.business_id, i.item_id),
  j as (
    select s.*, public._brand_label(s.business_id) as brand_name, b.brand_color
      from s join public.businesses b on b.id = s.business_id)
  select
    coalesce((select jsonb_agg(to_jsonb(x) order by x.quantity desc, x.revenue desc, x.name_en)
                from (select * from j order by quantity desc, revenue desc, name_en limit v_limit) x), '[]'::jsonb),
    coalesce((select jsonb_agg(to_jsonb(x) order by x.revenue desc, x.quantity desc, x.name_en)
                from (select * from j order by revenue desc, quantity desc, name_en limit v_limit) x), '[]'::jsonb)
    into v_qty, v_rev;

  return jsonb_build_object('group_id', p_group_id, 'from', v_from, 'to', v_to,
                            'top_by_quantity', v_qty, 'top_by_revenue', v_rev);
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
         'list_my_businesses','create_brand_group','rename_brand_group','add_business_to_group',
         'remove_business_from_group','delete_brand_group','get_group_overview','get_group_trend',
         'get_group_best_items'])
  loop
    execute format('revoke all on function %s from public, anon', r.sig);
    execute format('grant execute on function %s to authenticated', r.sig);
  end loop;

  for r in
    select p.oid::regprocedure as sig
      from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public'
       and p.proname = any (array[
         '_guard_business_group','_is_business_owner','_group_require','_group_businesses','_group_assign',
         '_group_json','_brand_label','_brand_totals'])
  loop
    execute format('revoke all on function %s from public, anon, authenticated', r.sig);
  end loop;
end;
$$;
