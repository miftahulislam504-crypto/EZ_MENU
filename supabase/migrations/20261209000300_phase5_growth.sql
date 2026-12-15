-- ============================================================================
-- EZ Menu Phase 5, slice C: customer segmentation and automated campaigns
--
--   customer_segments     saved audiences (rules, or a preset with extra rules)
--   campaigns             one-time sends and automations (welcome, birthday, win back, thank you)
--   campaign_messages     one row per message, with its status and the cause that triggered it
--
-- Presets and RFM groups are computed from orders, never stored.
-- A customer is only ever messaged with marketing_consent = true, never twice for the
-- same cause, and not more often than the cooldown of the campaign, across all campaigns.
-- Messages go through the existing notification_outbox and dispatcher (template 'campaign').
--
-- Permissions (no new keys): segments and campaigns need 'discount.approve';
-- seeing a full phone number needs 'customers.contact', otherwise it is masked.
-- ============================================================================

-- ----------------------------------------------------------------------------
-- Tables
-- ----------------------------------------------------------------------------
create table public.customer_segments (
  id          uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses (id) on delete cascade,
  name        text not null check (char_length(btrim(name)) between 1 and 80),
  description text check (description is null or char_length(description) <= 240),
  preset_key  text check (preset_key is null or preset_key ~ '^[a-z_]{3,30}$'),
  rules       jsonb not null default '{}'::jsonb,
  is_active   boolean not null default true,
  created_by  uuid references auth.users (id) on delete set null,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);
create unique index customer_segments_name_idx on public.customer_segments (business_id, lower(name));
alter table public.customer_segments enable row level security;
create trigger customer_segments_set_updated_at before update on public.customer_segments
  for each row execute function public.set_updated_at();

create table public.campaigns (
  id          uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses (id) on delete cascade,
  name        text not null check (char_length(btrim(name)) between 1 and 80),
  kind        text not null check (kind in ('one_time','automation')),
  automation  text check (automation in ('welcome','birthday','win_back','thank_you')),
  -- welcome and thank_you: hours after the order; win_back: days since the last order;
  -- birthday: days before the birthday (0 is on the day)
  trigger_value int check (trigger_value is null or trigger_value between 0 and 365),
  segment_id  uuid references public.customer_segments (id) on delete restrict,
  preset_key  text check (preset_key is null or preset_key ~ '^[a-z_]{3,30}$'),
  channel     text not null check (channel in ('sms','email')),
  subject_en  text check (subject_en is null or char_length(subject_en) <= 120),
  subject_bn  text check (subject_bn is null or char_length(subject_bn) <= 120),
  body_en     text check (body_en is null or char_length(body_en) <= 600),
  body_bn     text check (body_bn is null or char_length(body_bn) <= 600),
  promo_id    uuid references public.promotions (id) on delete set null,
  status      text not null default 'draft'
                check (status in ('draft','scheduled','active','paused','completed','cancelled')),
  send_at     timestamptz,
  cooldown_days int not null default 14 check (cooldown_days between 0 and 365),
  per_run_limit int not null default 500 check (per_run_limit between 1 and 5000),
  quiet_from  smallint not null default 21 check (quiet_from between 0 and 23),
  quiet_to    smallint not null default 9 check (quiet_to between 0 and 23),
  last_run_at timestamptz,
  last_note   text,
  created_by  uuid references auth.users (id) on delete set null,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  constraint campaigns_kind_automation check ((kind = 'automation') = (automation is not null)),
  constraint campaigns_automation_value check (kind = 'one_time' or trigger_value is not null)
);
create index campaigns_business_idx on public.campaigns (business_id, status);
alter table public.campaigns enable row level security;
create trigger campaigns_set_updated_at before update on public.campaigns
  for each row execute function public.set_updated_at();

create table public.campaign_messages (
  id          uuid primary key default gen_random_uuid(),
  campaign_id uuid not null references public.campaigns (id) on delete cascade,
  business_id uuid not null references public.businesses (id) on delete cascade,
  customer_id uuid references public.customers (id) on delete set null,
  channel     text not null check (channel in ('sms','email')),
  recipient   text not null,
  locale      text not null check (locale in ('bn','en')),
  trigger_key text not null default 'once',
  status      text not null default 'queued' check (status in ('queued','sent','failed')),
  error       text,
  outbox_id   uuid,
  created_at  timestamptz not null default now(),
  sent_at     timestamptz,
  constraint campaign_messages_cause unique (campaign_id, customer_id, trigger_key)
);
create index campaign_messages_customer_idx on public.campaign_messages (business_id, customer_id, created_at desc);
alter table public.campaign_messages enable row level security;

-- The outbox row knows which campaign message it carries, so the result can be copied back.
alter table public.notification_outbox add column campaign_message_id uuid;
create index notification_outbox_campaign_idx on public.notification_outbox (campaign_message_id) where campaign_message_id is not null;

create or replace function public._outbox_campaign_sync()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  update public.campaign_messages
     set status = case new.status when 'sent' then 'sent' when 'failed' then 'failed' else status end,
         sent_at = case when new.status = 'sent' then now() else sent_at end,
         error = case when new.status = 'failed' then new.last_error else error end
   where id = new.campaign_message_id;
  return new;
end;
$$;

create trigger notification_outbox_campaign_sync
  after update of status on public.notification_outbox
  for each row when (new.campaign_message_id is not null and new.status is distinct from old.status)
  execute function public._outbox_campaign_sync();

-- ----------------------------------------------------------------------------
-- Small helpers
-- ----------------------------------------------------------------------------
create or replace function public.can_manage_campaigns(p_business_id uuid)
returns boolean language sql stable security definer set search_path = public
as $$ select public.member_has_permission(p_business_id, 'discount.approve'); $$;

create or replace function public._biz_today(p_business_id uuid, p_now timestamptz default now())
returns date language sql stable security definer set search_path = public
as $$ select (p_now at time zone coalesce((select timezone from public.businesses where id = p_business_id), 'Asia/Dhaka'))::date; $$;

-- The next date on or after p_today that is the birthday (29 February counts as 28 February in other years).
create or replace function public._next_birthday(p_month int, p_day int, p_today date)
returns date
language plpgsql
immutable
as $$
declare
  y int := extract(year from p_today)::int;
  d date;
begin
  for i in 0..1 loop
    d := make_date(y + i, p_month, least(p_day, extract(day from (make_date(y + i, p_month, 1) + interval '1 month - 1 day'))::int));
    if d >= p_today then return d; end if;
  end loop;
  return make_date(y + 1, p_month, 28);
end;
$$;

create or replace function public._mask_phone(p_phone text)
returns text language sql immutable
as $$ select case when p_phone is null then null when char_length(p_phone) <= 4 then p_phone
                  else left(p_phone, 2) || repeat('*', char_length(p_phone) - 4) || right(p_phone, 2) end; $$;

create or replace function public._rule_number(p_v jsonb, p_key text, p_lo numeric, p_hi numeric, p_int boolean)
returns numeric
language plpgsql
immutable
as $$
declare n numeric;
begin
  if jsonb_typeof(p_v) <> 'number' then
    raise exception 'The rule % must be a number', p_key;
  end if;
  n := (p_v #>> '{}')::numeric;
  if p_int and n <> trunc(n) then
    raise exception 'The rule % must be a whole number', p_key;
  end if;
  if n < p_lo or n > p_hi then
    raise exception 'The rule % must be between % and %', p_key, p_lo, p_hi;
  end if;
  return n;
end;
$$;

-- Checks and tidies segment rules. Unknown keys are refused so a typo never widens an audience.
create or replace function public._segment_rules_clean(p_rules jsonb)
returns jsonb
language plpgsql
immutable
as $$
declare
  r jsonb := coalesce(p_rules, '{}'::jsonb);
  k text;
  v jsonb;
  o jsonb := '{}'::jsonb;
  el jsonb;
begin
  if jsonb_typeof(r) <> 'object' then
    raise exception 'The segment rules must be an object';
  end if;
  for k, v in select * from jsonb_each(r) loop
    if v = 'null'::jsonb then
      continue;
    end if;
    case k
      when 'min_orders', 'max_orders', 'min_points' then
        o := o || jsonb_build_object(k, public._rule_number(v, k, 0, 100000, true));
      when 'min_spend', 'max_spend' then
        o := o || jsonb_build_object(k, public._rule_number(v, k, 0, 100000000, false));
      when 'last_order_within_days', 'last_order_before_days', 'first_order_within_days' then
        o := o || jsonb_build_object(k, public._rule_number(v, k, 0, 3650, true));
      when 'birthday_in_days' then
        o := o || jsonb_build_object(k, public._rule_number(v, k, 0, 365, true));
      when 'birthday_month' then
        o := o || jsonb_build_object(k, public._rule_number(v, k, 1, 12, true));
      when 'min_rating', 'max_rating' then
        o := o || jsonb_build_object(k, public._rule_number(v, k, 1, 5, false));
      when 'never_ordered', 'has_account', 'consented_only' then
        if jsonb_typeof(v) <> 'boolean' then
          raise exception 'The rule % must be true or false', k;
        end if;
        o := o || jsonb_build_object(k, v);
      when 'branch_ids', 'tier_ids' then
        if jsonb_typeof(v) <> 'array' or jsonb_array_length(v) > 50 then
          raise exception 'The rule % must be a list of at most 50 ids', k;
        end if;
        for el in select * from jsonb_array_elements(v) loop
          if jsonb_typeof(el) <> 'string' or (el #>> '{}') !~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$' then
            raise exception 'The rule % has an id that is not valid', k;
          end if;
        end loop;
        if jsonb_array_length(v) > 0 then o := o || jsonb_build_object(k, v); end if;
      when 'order_types' then
        if jsonb_typeof(v) <> 'array' then
          raise exception 'The rule order_types must be a list';
        end if;
        for el in select * from jsonb_array_elements(v) loop
          if jsonb_typeof(el) <> 'string' or (el #>> '{}') not in ('dine_in','takeaway','delivery') then
            raise exception 'The rule order_types allows dine_in, takeaway and delivery';
          end if;
        end loop;
        if jsonb_array_length(v) > 0 then o := o || jsonb_build_object(k, v); end if;
      else
        raise exception 'Unknown segment rule: %', k;
    end case;
  end loop;
  if o ? 'min_orders' and o ? 'max_orders' and (o->>'min_orders')::int > (o->>'max_orders')::int then
    raise exception 'The least orders cannot be more than the most orders';
  end if;
  if o ? 'min_spend' and o ? 'max_spend' and (o->>'min_spend')::numeric > (o->>'max_spend')::numeric then
    raise exception 'The least spend cannot be more than the most spend';
  end if;
  if o ? 'min_rating' and o ? 'max_rating' and (o->>'min_rating')::numeric > (o->>'max_rating')::numeric then
    raise exception 'The lowest rating cannot be more than the highest rating';
  end if;
  return o;
end;
$$;

-- Presets as rules. big_spenders depends on the business: the top tenth by spend when there are at
-- least 5 customers with orders, otherwise twice the average spend.
create or replace function public._preset_rules(p_business_id uuid, p_preset text)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  cnt int;
  p90 numeric;
  av numeric;
begin
  case p_preset
    when 'new' then return '{"first_order_within_days":30}'::jsonb;
    when 'returning' then return '{"min_orders":2}'::jsonb;
    when 'loyal' then return '{"min_orders":5,"last_order_within_days":60}'::jsonb;
    when 'at_risk' then return '{"min_orders":3,"last_order_before_days":45,"last_order_within_days":90}'::jsonb;
    when 'lapsed' then return '{"min_orders":1,"last_order_before_days":90}'::jsonb;
    when 'never_ordered' then return '{"never_ordered":true,"has_account":true}'::jsonb;
    when 'detractors' then return '{"max_rating":3}'::jsonb;
    when 'birthday_month' then
      return jsonb_build_object('birthday_month', extract(month from public._biz_today(p_business_id))::int);
    when 'big_spenders' then
      select count(*), percentile_cont(0.9) within group (order by x.spend), coalesce(avg(x.spend), 0)
        into cnt, p90, av
        from (select sum(o.total) as spend from public.orders o
               where o.business_id = p_business_id and o.status = 'completed' and o.customer_id is not null
               group by o.customer_id) x;
      if cnt = 0 then
        return '{"min_spend":100000000}'::jsonb;
      elsif cnt >= 5 then
        return jsonb_build_object('min_spend', ceil(p90));
      else
        return jsonb_build_object('min_spend', ceil(av * 2));
      end if;
    else
      return null;
  end case;
end;
$$;

-- RFM groups from fixed thresholds (so a small business gets the same meaning as a large one).
--   Recency by days since the last order: 14 -> 5, 30 -> 4, 60 -> 3, 90 -> 2, older -> 1.
--   Frequency by completed orders: 10+ -> 5, 6+ -> 4, 3+ -> 3, 2 -> 2, 1 -> 1.
--   Monetary by spend against the business average: 4x -> 5, 2x -> 4, 1x -> 3, half -> 2, less -> 1.
--   champions: R 4 or 5 and F 4 or 5.   loyal: R 3 and F 4 or 5.   new: one order and R 3 or more.
--   lost: one order and R 1 or 2.   potential_loyalists: 2 or more orders, R 3 or more, F 2 or 3.
--   at_risk: R 1 or 2 and F 3 or more.   hibernating: the rest with 2 or more orders.
create or replace function public._rfm_groups(p_business_id uuid)
returns table (cid uuid, grp text, rs int, fs int, ms int)
language sql
stable
security definer
set search_path = public
as $$
  with s as (
    select o.customer_id as cid, count(*)::int as orders, sum(o.total) as spend,
           max(coalesce(o.completed_at, o.placed_at)) as last_at
      from public.orders o
     where o.business_id = p_business_id and o.status = 'completed' and o.customer_id is not null
     group by o.customer_id
  ), a as (select coalesce(avg(spend), 0) as av from s),
  sc as (
    select s.cid, s.orders,
           case when now() - s.last_at <= interval '14 days' then 5
                when now() - s.last_at <= interval '30 days' then 4
                when now() - s.last_at <= interval '60 days' then 3
                when now() - s.last_at <= interval '90 days' then 2 else 1 end as r,
           case when s.orders >= 10 then 5 when s.orders >= 6 then 4 when s.orders >= 3 then 3
                when s.orders = 2 then 2 else 1 end as f,
           case when a.av = 0 then 3 when s.spend >= a.av * 4 then 5 when s.spend >= a.av * 2 then 4
                when s.spend >= a.av then 3 when s.spend >= a.av * 0.5 then 2 else 1 end as m
      from s cross join a
  )
  select sc.cid,
         case when sc.r >= 4 and sc.f >= 4 then 'champions'
              when sc.r >= 3 and sc.f >= 4 then 'loyal'
              when sc.orders = 1 and sc.r >= 3 then 'new'
              when sc.orders = 1 then 'lost'
              when sc.r >= 3 then 'potential_loyalists'
              when sc.f >= 3 then 'at_risk'
              else 'hibernating' end,
         sc.r, sc.f, sc.m
    from sc;
$$;

-- The customers of an audience: a preset (or rfm_<group>) plus extra rules, all ANDed.
-- Spend is the sum of the total of completed orders. A customer with no completed order has 0 orders.
create or replace function public._segment_customers(p_business_id uuid, p_rules jsonb, p_preset text default null)
returns table (cid uuid)
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  r jsonb;
  v_today date := public._biz_today(p_business_id);
  v_now timestamptz := now();
  v_rfm text;
  v_min_orders int; v_max_orders int; v_min_spend numeric; v_max_spend numeric;
  v_last_within int; v_last_before int; v_first_within int; v_never boolean;
  v_bday_days int; v_bday_month int; v_min_rating numeric; v_max_rating numeric;
  v_has_account boolean; v_min_points int; v_consented boolean;
  v_branches uuid[]; v_tiers uuid[]; v_types text[];
begin
  r := public._segment_rules_clean(p_rules);
  if p_preset is not null then
    if p_preset like 'rfm\_%' escape '\' then
      v_rfm := substr(p_preset, 5);
      if v_rfm not in ('champions','loyal','potential_loyalists','new','at_risk','hibernating','lost') then
        raise exception 'Unknown customer group: %', p_preset;
      end if;
    else
      if public._preset_rules(p_business_id, p_preset) is null then
        raise exception 'Unknown customer group: %', p_preset;
      end if;
      r := public._preset_rules(p_business_id, p_preset) || r;
    end if;
  end if;
  v_min_orders := (r->>'min_orders')::int;     v_max_orders := (r->>'max_orders')::int;
  v_min_spend := (r->>'min_spend')::numeric;   v_max_spend := (r->>'max_spend')::numeric;
  v_last_within := (r->>'last_order_within_days')::int;
  v_last_before := (r->>'last_order_before_days')::int;
  v_first_within := (r->>'first_order_within_days')::int;
  v_never := (r->>'never_ordered')::boolean;
  v_bday_days := (r->>'birthday_in_days')::int; v_bday_month := (r->>'birthday_month')::int;
  v_min_rating := (r->>'min_rating')::numeric;  v_max_rating := (r->>'max_rating')::numeric;
  v_has_account := (r->>'has_account')::boolean; v_min_points := (r->>'min_points')::int;
  v_consented := coalesce((r->>'consented_only')::boolean, false);
  v_branches := case when r ? 'branch_ids' then array(select jsonb_array_elements_text(r->'branch_ids'))::uuid[] end;
  v_tiers := case when r ? 'tier_ids' then array(select jsonb_array_elements_text(r->'tier_ids'))::uuid[] end;
  v_types := case when r ? 'order_types' then array(select jsonb_array_elements_text(r->'order_types')) end;

  return query
  with st as (
    select c.id, c.marketing_consent, c.verified_at, c.loyalty_balance, c.loyalty_lifetime, c.birth_month, c.birth_day,
           coalesce(o.orders, 0) as orders, coalesce(o.spend, 0) as spend, o.first_at, o.last_at, rv.avg_rating
      from public.customers c
      left join lateral (
        select count(*)::int as orders, sum(x.total) as spend,
               min(coalesce(x.completed_at, x.placed_at)) as first_at, max(coalesce(x.completed_at, x.placed_at)) as last_at
          from public.orders x
         where x.business_id = c.business_id and x.customer_id = c.id and x.status = 'completed'
      ) o on true
      left join lateral (
        select avg(f.rating)::numeric as avg_rating
          from public.feedback f
         where f.business_id = c.business_id and f.customer_id = c.id and f.kind = 'review' and f.rating is not null
      ) rv on true
     where c.business_id = p_business_id
  )
  select st.id
    from st
   where (v_rfm is null or st.id in (select g.cid from public._rfm_groups(p_business_id) g where g.grp = v_rfm))
     and (v_min_orders is null or st.orders >= v_min_orders)
     and (v_max_orders is null or st.orders <= v_max_orders)
     and (v_min_spend is null or st.spend >= v_min_spend)
     and (v_max_spend is null or st.spend <= v_max_spend)
     and (v_last_within is null or (st.last_at is not null and st.last_at >= v_now - make_interval(days => v_last_within)))
     and (v_last_before is null or (st.last_at is not null and st.last_at < v_now - make_interval(days => v_last_before)))
     and (v_first_within is null or (st.first_at is not null and st.first_at >= v_now - make_interval(days => v_first_within)))
     and (v_never is null or v_never = (st.orders = 0))
     and (v_bday_days is null or (st.birth_month is not null
            and public._next_birthday(st.birth_month, st.birth_day, v_today) <= v_today + v_bday_days))
     and (v_bday_month is null or st.birth_month = v_bday_month)
     and (v_min_rating is null or (st.avg_rating is not null and st.avg_rating >= v_min_rating))
     and (v_max_rating is null or (st.avg_rating is not null and st.avg_rating <= v_max_rating))
     and (v_has_account is null or v_has_account = (st.verified_at is not null))
     and (v_min_points is null or st.loyalty_balance >= v_min_points)
     and (not v_consented or st.marketing_consent)
     and (v_tiers is null or (select t.id from public.loyalty_tiers t
                               where t.business_id = p_business_id and t.min_points <= st.loyalty_lifetime
                               order by t.min_points desc limit 1) = any (v_tiers))
     and ((v_branches is null and v_types is null) or exists (
            select 1 from public.orders x
             where x.business_id = p_business_id and x.customer_id = st.id and x.status = 'completed'
               and (v_branches is null or x.branch_id = any (v_branches))
               and (v_types is null or x.order_type = any (v_types))));
end;
$$;

-- ----------------------------------------------------------------------------
-- Segments: staff functions
-- ----------------------------------------------------------------------------
create or replace function public._segment_preset_ok(p_preset text)
returns boolean language sql immutable
as $$ select p_preset in ('new','returning','loyal','big_spenders','at_risk','lapsed','birthday_month','never_ordered','detractors',
  'rfm_champions','rfm_loyal','rfm_potential_loyalists','rfm_new','rfm_at_risk','rfm_hibernating','rfm_lost'); $$;

create or replace function public.get_segment_overview(p_business_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  k text;
  cnt int; cons int;
  presets jsonb := '[]'::jsonb;
  rfm jsonb := '[]'::jsonb;
begin
  if auth.uid() is null or not public.can_manage_campaigns(p_business_id) then
    return jsonb_build_object('error', 'not_allowed');
  end if;
  foreach k in array array['new','returning','loyal','big_spenders','at_risk','lapsed','birthday_month','never_ordered','detractors'] loop
    select count(*), count(*) filter (where c.marketing_consent) into cnt, cons
      from public._segment_customers(p_business_id, '{}'::jsonb, k) s join public.customers c on c.id = s.cid;
    presets := presets || jsonb_build_array(jsonb_build_object('key', k, 'count', cnt, 'consented', cons));
  end loop;
  foreach k in array array['champions','loyal','potential_loyalists','new','at_risk','hibernating','lost'] loop
    select count(*), count(*) filter (where c.marketing_consent) into cnt, cons
      from public._rfm_groups(p_business_id) g join public.customers c on c.id = g.cid where g.grp = k;
    rfm := rfm || jsonb_build_array(jsonb_build_object('key', k, 'count', cnt, 'consented', cons));
  end loop;
  return jsonb_build_object(
    'total', (select count(*) from public.customers where business_id = p_business_id),
    'consented', (select count(*) from public.customers where business_id = p_business_id and marketing_consent),
    'with_orders', (select count(distinct o.customer_id) from public.orders o
                     where o.business_id = p_business_id and o.status = 'completed' and o.customer_id is not null),
    'presets', presets,
    'rfm', rfm);
end;
$$;

create or replace function public.list_segments(p_business_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare out jsonb;
begin
  if auth.uid() is null or not public.can_manage_campaigns(p_business_id) then
    return jsonb_build_object('error', 'not_allowed');
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
           'id', s.id, 'name', s.name, 'description', s.description, 'preset_key', s.preset_key, 'rules', s.rules,
           'is_active', s.is_active, 'updated_at', s.updated_at,
           'members', (select count(*) from public._segment_customers(s.business_id, s.rules, s.preset_key)),
           'consented', (select count(*) from public._segment_customers(s.business_id, s.rules, s.preset_key) m
                          join public.customers c on c.id = m.cid where c.marketing_consent),
           'campaigns', (select count(*) from public.campaigns k where k.segment_id = s.id)
         ) order by lower(s.name)), '[]'::jsonb)
    into out
    from public.customer_segments s where s.business_id = p_business_id;
  return jsonb_build_object('segments', out);
end;
$$;

create or replace function public.save_segment(
  p_business_id uuid, p_name text, p_rules jsonb default '{}'::jsonb, p_description text default null,
  p_preset_key text default null, p_segment_id uuid default null, p_is_active boolean default true)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  v_rules jsonb;
  v_name text := btrim(coalesce(p_name, ''));
  v_id uuid;
begin
  if auth.uid() is null or not public.can_manage_campaigns(p_business_id) then
    raise exception 'You do not have permission to manage segments';
  end if;
  if v_name = '' then raise exception 'Give the segment a name'; end if;
  if p_preset_key is not null and not public._segment_preset_ok(p_preset_key) then
    raise exception 'Unknown customer group: %', p_preset_key;
  end if;
  v_rules := public._segment_rules_clean(p_rules);
  if v_rules = '{}'::jsonb and p_preset_key is null then
    raise exception 'Add at least one rule, or start from a group';
  end if;
  if exists (select 1 from public.customer_segments where business_id = p_business_id and lower(name) = lower(v_name)
                and id is distinct from p_segment_id) then
    raise exception 'A segment with this name already exists';
  end if;
  if p_segment_id is null then
    insert into public.customer_segments (business_id, name, description, preset_key, rules, is_active, created_by)
    values (p_business_id, v_name, nullif(btrim(coalesce(p_description, '')), ''), p_preset_key, v_rules, coalesce(p_is_active, true), auth.uid())
    returning id into v_id;
  else
    update public.customer_segments
       set name = v_name, description = nullif(btrim(coalesce(p_description, '')), ''), preset_key = p_preset_key,
           rules = v_rules, is_active = coalesce(p_is_active, true)
     where id = p_segment_id and business_id = p_business_id
     returning id into v_id;
    if v_id is null then raise exception 'Segment not found'; end if;
  end if;
  perform public._log_activity(p_business_id, null, 'segment.save', 'segment', v_id, 'Saved the segment ' || v_name, '{}'::jsonb);
  return jsonb_build_object('id', v_id, 'name', v_name, 'rules', v_rules, 'preset_key', p_preset_key);
end;
$$;

create or replace function public.delete_segment(p_segment_id uuid)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare s public.customer_segments%rowtype;
begin
  select * into s from public.customer_segments where id = p_segment_id;
  if not found then raise exception 'Segment not found'; end if;
  if auth.uid() is null or not public.can_manage_campaigns(s.business_id) then
    raise exception 'You do not have permission to manage segments';
  end if;
  if exists (select 1 from public.campaigns where segment_id = s.id) then
    raise exception 'This segment is used by a campaign. Delete or change the campaign first.';
  end if;
  delete from public.customer_segments where id = s.id;
  perform public._log_activity(s.business_id, null, 'segment.delete', 'segment', s.id, 'Deleted the segment ' || s.name, '{}'::jsonb);
  return jsonb_build_object('deleted', true, 'id', s.id);
end;
$$;

create or replace function public.preview_segment(p_business_id uuid, p_rules jsonb default '{}'::jsonb, p_preset text default null)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_contact boolean;
  v_total int; v_cons int; v_avg_spend numeric; v_avg_orders numeric;
  v_sample jsonb;
begin
  if auth.uid() is null or not public.can_manage_campaigns(p_business_id) then
    return jsonb_build_object('error', 'not_allowed');
  end if;
  v_contact := public.member_has_permission(p_business_id, 'customers.contact');
  select count(*), count(*) filter (where c.marketing_consent) into v_total, v_cons
    from public._segment_customers(p_business_id, p_rules, p_preset) s join public.customers c on c.id = s.cid;
  select coalesce(avg(x.spend), 0), coalesce(avg(x.orders), 0) into v_avg_spend, v_avg_orders
    from (select count(o.id) as orders, coalesce(sum(o.total), 0) as spend
            from public._segment_customers(p_business_id, p_rules, p_preset) s
            left join public.orders o on o.customer_id = s.cid and o.status = 'completed'
           group by s.cid) x;
  select coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name,
           'phone', case when v_contact then m.phone else public._mask_phone(m.phone) end,
           'consent', m.marketing_consent)), '[]'::jsonb)
    into v_sample
    from (select c.id, c.name, c.phone, c.marketing_consent
            from public._segment_customers(p_business_id, p_rules, p_preset) s join public.customers c on c.id = s.cid
           order by c.created_at desc limit 10) m;
  return jsonb_build_object('count', v_total, 'consented', v_cons, 'not_consented', v_total - v_cons,
    'average_spend', round(v_avg_spend, 2), 'average_orders', round(v_avg_orders, 2), 'sample', v_sample);
end;
$$;

create or replace function public.get_segment_members(
  p_business_id uuid, p_rules jsonb default '{}'::jsonb, p_preset text default null,
  p_limit int default 50, p_offset int default 0)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_contact boolean;
  v_total int;
  v_rows jsonb;
begin
  if auth.uid() is null or not public.can_manage_campaigns(p_business_id) then
    return jsonb_build_object('error', 'not_allowed');
  end if;
  v_contact := public.member_has_permission(p_business_id, 'customers.contact');
  select count(*) into v_total from public._segment_customers(p_business_id, p_rules, p_preset);
  select coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'name', m.name,
           'phone', case when v_contact then m.phone else public._mask_phone(m.phone) end,
           'consent', m.marketing_consent, 'orders', m.orders, 'spend', m.spend, 'last_order_at', m.last_at)
           order by m.last_at desc nulls last, m.id), '[]'::jsonb)
    into v_rows
    from (select c.id, c.name, c.phone, c.marketing_consent,
                 (select count(*) from public.orders o where o.customer_id = c.id and o.status = 'completed') as orders,
                 (select coalesce(sum(o.total), 0) from public.orders o where o.customer_id = c.id and o.status = 'completed') as spend,
                 (select max(coalesce(o.completed_at, o.placed_at)) from public.orders o where o.customer_id = c.id and o.status = 'completed') as last_at
            from public._segment_customers(p_business_id, p_rules, p_preset) s join public.customers c on c.id = s.cid
           order by 6 desc nulls last, c.id
           limit greatest(1, least(coalesce(p_limit, 50), 200)) offset greatest(coalesce(p_offset, 0), 0)) m;
  return jsonb_build_object('total', v_total, 'members', v_rows);
end;
$$;

-- ----------------------------------------------------------------------------
-- Campaigns: audience, sending
-- ----------------------------------------------------------------------------
-- Who is due now (before consent, recipient, cooldown and audience filters).
create or replace function public._campaign_due(p_campaign_id uuid, p_now timestamptz)
returns table (cid uuid, trigger_key text)
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  c public.campaigns%rowtype;
  v_today date;
  v_rules jsonb := '{}'::jsonb;
  v_preset text;
begin
  select * into c from public.campaigns where id = p_campaign_id;
  if not found then return; end if;
  v_today := public._biz_today(c.business_id, p_now);
  if c.kind = 'one_time' then
    if c.segment_id is not null then
      select s.rules, s.preset_key into v_rules, v_preset from public.customer_segments s where s.id = c.segment_id;
    else
      v_preset := c.preset_key;
    end if;
    if c.segment_id is null and v_preset is null then return; end if;
    return query select s.cid, 'once'::text from public._segment_customers(c.business_id, v_rules, v_preset) s;
  elsif c.automation = 'welcome' then
    return query
      select o.customer_id, 'welcome'::text
        from public.orders o
       where o.business_id = c.business_id and o.status = 'completed' and o.customer_id is not null
       group by o.customer_id
      having min(coalesce(o.completed_at, o.placed_at)) + make_interval(hours => c.trigger_value) <= p_now
         and min(coalesce(o.completed_at, o.placed_at)) + make_interval(hours => c.trigger_value) > p_now - interval '7 days';
  elsif c.automation = 'thank_you' then
    return query
      select distinct on (o.customer_id) o.customer_id, o.id::text
        from public.orders o
       where o.business_id = c.business_id and o.status = 'completed' and o.customer_id is not null
         and coalesce(o.completed_at, o.placed_at) + make_interval(hours => c.trigger_value) <= p_now
         and coalesce(o.completed_at, o.placed_at) + make_interval(hours => c.trigger_value) > p_now - interval '7 days'
       order by o.customer_id, coalesce(o.completed_at, o.placed_at) desc;
  elsif c.automation = 'win_back' then
    return query
      select x.customer_id, x.order_id::text
        from (select distinct on (o.customer_id) o.customer_id, o.id as order_id, coalesce(o.completed_at, o.placed_at) as at
                from public.orders o
               where o.business_id = c.business_id and o.status = 'completed' and o.customer_id is not null
               order by o.customer_id, coalesce(o.completed_at, o.placed_at) desc) x
       where x.at + make_interval(days => c.trigger_value) <= p_now
         and x.at + make_interval(days => c.trigger_value) > p_now - interval '7 days';
  elsif c.automation = 'birthday' then
    return query
      select cu.id, extract(year from public._next_birthday(cu.birth_month, cu.birth_day, v_today))::int::text
        from public.customers cu
       where cu.business_id = c.business_id and cu.birth_month is not null
         and public._next_birthday(cu.birth_month, cu.birth_day, v_today) - c.trigger_value <= v_today
         and public._next_birthday(cu.birth_month, cu.birth_day, v_today) - c.trigger_value >= v_today - 2;
  end if;
end;
$$;

-- Who may really be messaged now: consent, a way to reach them, not in cooldown, not already sent for this cause.
create or replace function public._campaign_audience(p_campaign_id uuid, p_now timestamptz)
returns table (cid uuid, phone text, email text, cname text, lang text, trigger_key text)
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  c public.campaigns%rowtype;
  v_rules jsonb := '{}'::jsonb;
  v_preset text;
  v_restrict boolean := false;
begin
  select * into c from public.campaigns where id = p_campaign_id;
  if not found then return; end if;
  if c.kind = 'automation' and (c.segment_id is not null or c.preset_key is not null) then
    v_restrict := true;
    if c.segment_id is not null then
      select s.rules, s.preset_key into v_rules, v_preset from public.customer_segments s where s.id = c.segment_id;
    else
      v_preset := c.preset_key;
    end if;
  end if;
  return query
  select cu.id, cu.phone, cu.email, cu.name, cu.language, d.trigger_key
    from public._campaign_due(c.id, p_now) d
    join public.customers cu on cu.id = d.cid
   where cu.business_id = c.business_id
     and cu.marketing_consent
     and (c.channel = 'sms' or (cu.email is not null and btrim(cu.email) <> ''))
     and not exists (select 1 from public.campaign_messages m
                      where m.campaign_id = c.id and m.customer_id = cu.id and m.trigger_key = d.trigger_key)
     and not exists (select 1 from public.campaign_messages m
                      where m.business_id = c.business_id and m.customer_id = cu.id and m.status in ('queued','sent')
                        and m.created_at > p_now - make_interval(days => c.cooldown_days))
     and (not v_restrict or cu.id in (select s.cid from public._segment_customers(c.business_id, v_rules, v_preset) s))
   order by cu.id;
end;
$$;

create or replace function public._campaign_render(p_text text, p_name text, p_restaurant text, p_code text, p_locale text)
returns text
language sql
immutable
as $$
  select replace(replace(replace(coalesce(p_text, ''),
           '{name}', coalesce(nullif(btrim(coalesce(p_name, '')), ''), case when p_locale = 'en' then 'there' else 'বন্ধু' end)),
           '{restaurant}', coalesce(p_restaurant, '')),
           '{code}', coalesce(p_code, ''));
$$;

create or replace function public._campaign_text_check(p_text text)
returns void
language plpgsql
immutable
as $$
declare m text;
begin
  if p_text is null then return; end if;
  for m in select (regexp_matches(p_text, '\{([^{}]*)\}', 'g'))[1] loop
    if m not in ('name','restaurant','code','link') then
      raise exception 'The message uses {%} which is not a known placeholder. Use name, restaurant, code or link.', m;
    end if;
  end loop;
end;
$$;

create or replace function public._campaign_quiet(c public.campaigns, p_now timestamptz)
returns boolean
language sql
stable
as $$
  select case
    when c.quiet_from = c.quiet_to then false
    when c.quiet_from > c.quiet_to then (h >= c.quiet_from or h < c.quiet_to)
    else (h >= c.quiet_from and h < c.quiet_to) end
  from (select extract(hour from (p_now at time zone coalesce(
          (select b.timezone from public.businesses b where b.id = c.business_id), 'Asia/Dhaka')))::int as h) x;
$$;

-- Works through one campaign: queues the messages that are due now. Returns what happened.
create or replace function public._campaign_process(p_campaign_id uuid, p_now timestamptz)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  c public.campaigns%rowtype;
  a record;
  v_code text;
  v_biz public.businesses%rowtype;
  v_locale text;
  v_body text; v_subject text;
  v_cm uuid; v_ob uuid;
  v_queued int := 0;
  v_more boolean;
  v_note text;
begin
  select * into c from public.campaigns where id = p_campaign_id for update;
  if not found then return jsonb_build_object('error', 'not_found'); end if;
  if not ((c.kind = 'one_time' and c.status = 'scheduled') or (c.kind = 'automation' and c.status = 'active')) then
    return jsonb_build_object('campaign_id', c.id, 'queued', 0, 'note', 'not_running');
  end if;
  if public._campaign_quiet(c, p_now) then
    update public.campaigns set last_run_at = p_now, last_note = 'Waiting for quiet hours to end' where id = c.id;
    return jsonb_build_object('campaign_id', c.id, 'queued', 0, 'note', 'quiet_hours');
  end if;
  if c.promo_id is not null then
    select p.code into v_code from public.promotions p where p.id = c.promo_id and p.is_active;
    if v_code is null then
      update public.campaigns set last_run_at = p_now, last_note = 'The offer is turned off or has no code, so nothing was sent' where id = c.id;
      return jsonb_build_object('campaign_id', c.id, 'queued', 0, 'note', 'promo_inactive');
    end if;
  end if;
  select * into v_biz from public.businesses where id = c.business_id;
  for a in select * from public._campaign_audience(c.id, p_now) limit c.per_run_limit loop
    v_locale := case when a.lang = 'en' then 'en' else 'bn' end;
    v_body := case when v_locale = 'en' then coalesce(nullif(btrim(c.body_en), ''), c.body_bn)
                   else coalesce(nullif(btrim(c.body_bn), ''), c.body_en) end;
    v_subject := case when v_locale = 'en' then coalesce(nullif(btrim(c.subject_en), ''), c.subject_bn, coalesce(v_biz.name_en, v_biz.name_bn))
                      else coalesce(nullif(btrim(c.subject_bn), ''), c.subject_en, coalesce(v_biz.name_bn, v_biz.name_en)) end;
    v_body := public._campaign_render(v_body, a.cname, case when v_locale = 'en' then coalesce(v_biz.name_en, v_biz.name_bn) else coalesce(v_biz.name_bn, v_biz.name_en) end, v_code, v_locale);
    v_subject := public._campaign_render(v_subject, a.cname, case when v_locale = 'en' then coalesce(v_biz.name_en, v_biz.name_bn) else coalesce(v_biz.name_bn, v_biz.name_en) end, v_code, v_locale);
    v_cm := null;
    insert into public.campaign_messages (campaign_id, business_id, customer_id, channel, recipient, locale, trigger_key)
    values (c.id, c.business_id, a.cid, c.channel, case when c.channel = 'sms' then a.phone else a.email end, v_locale, a.trigger_key)
    on conflict (campaign_id, customer_id, trigger_key) do nothing
    returning id into v_cm;
    if v_cm is not null then
      insert into public.notification_outbox (business_id, order_id, channel, recipient, template, locale, payload, campaign_message_id)
      values (c.business_id, null, c.channel, case when c.channel = 'sms' then a.phone else a.email end, 'campaign', v_locale,
              jsonb_build_object('subject', v_subject, 'body', v_body, 'campaign_id', c.id, 'slug', v_biz.slug,
                                 'business_name_en', v_biz.name_en, 'business_name_bn', v_biz.name_bn), v_cm)
      returning id into v_ob;
      update public.campaign_messages set outbox_id = v_ob where id = v_cm;
      v_queued := v_queued + 1;
    end if;
  end loop;
  v_note := case when v_queued = 0 then 'Nobody was due' else v_queued || ' messages queued' end;
  if c.kind = 'one_time' then
    select exists (select 1 from public._campaign_audience(c.id, p_now)) into v_more;
    if not v_more then
      update public.campaigns set status = 'completed', last_run_at = p_now, last_note = v_note where id = c.id;
    else
      update public.campaigns set last_run_at = p_now, last_note = v_note || ', more will follow' where id = c.id;
    end if;
  else
    update public.campaigns set last_run_at = p_now, last_note = v_note where id = c.id;
  end if;
  return jsonb_build_object('campaign_id', c.id, 'queued', v_queued, 'note', v_note);
end;
$$;

-- For the scheduler (service role only): every due one-time campaign and every active automation.
create or replace function public.run_due_campaigns(p_now timestamptz default now())
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  c record;
  res jsonb := '[]'::jsonb;
  total int := 0;
  one jsonb;
begin
  for c in select id from public.campaigns
            where (kind = 'one_time' and status = 'scheduled' and send_at <= p_now) or (kind = 'automation' and status = 'active')
            order by created_at loop
    one := public._campaign_process(c.id, p_now);
    total := total + coalesce((one->>'queued')::int, 0);
    res := res || jsonb_build_array(one);
  end loop;
  return jsonb_build_object('queued', total, 'campaigns', res);
end;
$$;

-- ----------------------------------------------------------------------------
-- Campaigns: staff functions
-- ----------------------------------------------------------------------------
create or replace function public._campaign_json(c public.campaigns)
returns jsonb
language sql
stable
security definer
set search_path = public
as $$
  select jsonb_build_object(
    'id', c.id, 'name', c.name, 'kind', c.kind, 'automation', c.automation, 'trigger_value', c.trigger_value,
    'segment_id', c.segment_id, 'segment_name', (select s.name from public.customer_segments s where s.id = c.segment_id),
    'preset_key', c.preset_key, 'channel', c.channel,
    'subject_en', c.subject_en, 'subject_bn', c.subject_bn, 'body_en', c.body_en, 'body_bn', c.body_bn,
    'promo_id', c.promo_id, 'promo_code', (select p.code from public.promotions p where p.id = c.promo_id),
    'promo_active', (select p.is_active from public.promotions p where p.id = c.promo_id),
    'status', c.status, 'send_at', c.send_at, 'cooldown_days', c.cooldown_days, 'per_run_limit', c.per_run_limit,
    'quiet_from', c.quiet_from, 'quiet_to', c.quiet_to, 'last_run_at', c.last_run_at, 'last_note', c.last_note,
    'created_at', c.created_at, 'updated_at', c.updated_at,
    'queued', (select count(*) from public.campaign_messages m where m.campaign_id = c.id and m.status = 'queued'),
    'sent', (select count(*) from public.campaign_messages m where m.campaign_id = c.id and m.status = 'sent'),
    'failed', (select count(*) from public.campaign_messages m where m.campaign_id = c.id and m.status = 'failed'));
$$;

create or replace function public.list_campaigns(p_business_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare out jsonb;
begin
  if auth.uid() is null or not public.can_manage_campaigns(p_business_id) then
    return jsonb_build_object('error', 'not_allowed');
  end if;
  select coalesce(jsonb_agg(public._campaign_json(c) order by c.created_at desc), '[]'::jsonb) into out
    from public.campaigns c where c.business_id = p_business_id;
  return jsonb_build_object('campaigns', out);
end;
$$;

create or replace function public.get_campaign(p_campaign_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare c public.campaigns%rowtype;
begin
  select * into c from public.campaigns where id = p_campaign_id;
  if not found or auth.uid() is null or not public.can_manage_campaigns(c.business_id) then
    return jsonb_build_object('error', 'not_allowed');
  end if;
  return public._campaign_json(c);
end;
$$;

create or replace function public.save_campaign(
  p_business_id uuid, p_name text, p_kind text, p_channel text,
  p_automation text default null, p_trigger_value int default null,
  p_segment_id uuid default null, p_preset_key text default null,
  p_subject_en text default null, p_subject_bn text default null, p_body_en text default null, p_body_bn text default null,
  p_promo_id uuid default null, p_send_at timestamptz default null,
  p_cooldown_days int default 14, p_per_run_limit int default 500,
  p_quiet_from int default 21, p_quiet_to int default 9, p_campaign_id uuid default null)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  v_name text := btrim(coalesce(p_name, ''));
  v_id uuid;
  v_status text;
  v_be text := nullif(btrim(coalesce(p_body_en, '')), '');
  v_bb text := nullif(btrim(coalesce(p_body_bn, '')), '');
  v_se text := nullif(btrim(coalesce(p_subject_en, '')), '');
  v_sb text := nullif(btrim(coalesce(p_subject_bn, '')), '');
begin
  if auth.uid() is null or not public.can_manage_campaigns(p_business_id) then
    raise exception 'You do not have permission to manage campaigns';
  end if;
  if v_name = '' then raise exception 'Give the campaign a name'; end if;
  if p_kind not in ('one_time','automation') then raise exception 'Choose one-time or automation'; end if;
  if p_channel not in ('sms','email') then raise exception 'Choose SMS or email'; end if;
  if p_kind = 'automation' then
    if p_automation is null or p_automation not in ('welcome','birthday','win_back','thank_you') then
      raise exception 'Choose which automation this is';
    end if;
    if p_trigger_value is null or p_trigger_value < 0 or p_trigger_value > 365 then
      raise exception 'Set when the automation sends (0 to 365)';
    end if;
    if p_automation = 'win_back' and p_trigger_value < 1 then
      raise exception 'A win back message needs at least 1 day since the last order';
    end if;
  else
    if p_automation is not null then raise exception 'A one-time campaign has no automation'; end if;
  end if;
  if p_segment_id is not null and not exists (select 1 from public.customer_segments where id = p_segment_id and business_id = p_business_id) then
    raise exception 'The audience segment was not found';
  end if;
  if p_preset_key is not null and not public._segment_preset_ok(p_preset_key) then
    raise exception 'Unknown customer group: %', p_preset_key;
  end if;
  if p_segment_id is not null and p_preset_key is not null then
    raise exception 'Choose a saved segment or a group, not both';
  end if;
  if p_kind = 'one_time' and p_segment_id is null and p_preset_key is null then
    raise exception 'Choose who receives this campaign';
  end if;
  if p_promo_id is not null and not exists (select 1 from public.promotions where id = p_promo_id and business_id = p_business_id) then
    raise exception 'The offer was not found';
  end if;
  if v_be is null and v_bb is null then raise exception 'Write the message in English or Bangla'; end if;
  if p_channel = 'email' and v_se is null and v_sb is null then raise exception 'An email needs a subject'; end if;
  perform public._campaign_text_check(v_be); perform public._campaign_text_check(v_bb);
  perform public._campaign_text_check(v_se); perform public._campaign_text_check(v_sb);
  if (coalesce(v_be, '') || coalesce(v_bb, '') || coalesce(v_se, '') || coalesce(v_sb, '')) like '%{code}%' and p_promo_id is null then
    raise exception 'The message uses {code}. Choose an offer with a code.';
  end if;
  if p_cooldown_days is null or p_cooldown_days < 0 or p_cooldown_days > 365 then raise exception 'Cooldown must be 0 to 365 days'; end if;
  if p_per_run_limit is null or p_per_run_limit < 1 or p_per_run_limit > 5000 then raise exception 'Messages per run must be 1 to 5000'; end if;
  if p_quiet_from is null or p_quiet_to is null or p_quiet_from not between 0 and 23 or p_quiet_to not between 0 and 23 then
    raise exception 'Quiet hours must be between 0 and 23';
  end if;

  if p_campaign_id is null then
    insert into public.campaigns (business_id, name, kind, automation, trigger_value, segment_id, preset_key, channel,
        subject_en, subject_bn, body_en, body_bn, promo_id, send_at, cooldown_days, per_run_limit, quiet_from, quiet_to, created_by)
    values (p_business_id, v_name, p_kind, p_automation, case when p_kind = 'automation' then p_trigger_value end,
        p_segment_id, p_preset_key, p_channel, v_se, v_sb, v_be, v_bb, p_promo_id, p_send_at, p_cooldown_days, p_per_run_limit,
        p_quiet_from, p_quiet_to, auth.uid())
    returning id into v_id;
  else
    select status into v_status from public.campaigns where id = p_campaign_id and business_id = p_business_id for update;
    if v_status is null then raise exception 'Campaign not found'; end if;
    if v_status in ('active','completed','cancelled') then
      raise exception 'Pause or reopen the campaign before changing it';
    end if;
    update public.campaigns
       set name = v_name, kind = p_kind, automation = p_automation,
           trigger_value = case when p_kind = 'automation' then p_trigger_value end,
           segment_id = p_segment_id, preset_key = p_preset_key, channel = p_channel,
           subject_en = v_se, subject_bn = v_sb, body_en = v_be, body_bn = v_bb, promo_id = p_promo_id,
           send_at = p_send_at, cooldown_days = p_cooldown_days, per_run_limit = p_per_run_limit,
           quiet_from = p_quiet_from, quiet_to = p_quiet_to,
           status = case when status = 'scheduled' then 'draft' else status end
     where id = p_campaign_id
     returning id into v_id;
  end if;
  perform public._log_activity(p_business_id, null, 'campaign.save', 'campaign', v_id, 'Saved the campaign ' || v_name, '{}'::jsonb);
  return public._campaign_json((select c from public.campaigns c where c.id = v_id));
end;
$$;

-- draft -> scheduled (one-time) or active (automation); scheduled -> draft; active <-> paused; anything open -> cancelled.
create or replace function public.set_campaign_status(p_campaign_id uuid, p_status text, p_send_now boolean default false)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  c public.campaigns%rowtype;
  v_new text;
  v_ok boolean := false;
begin
  select * into c from public.campaigns where id = p_campaign_id for update;
  if not found then raise exception 'Campaign not found'; end if;
  if auth.uid() is null or not public.can_manage_campaigns(c.business_id) then
    raise exception 'You do not have permission to manage campaigns';
  end if;
  v_new := p_status;
  if v_new = 'launch' then
    v_new := case when c.kind = 'one_time' then 'scheduled' else 'active' end;
  end if;
  if v_new = 'cancelled' then
    v_ok := c.status in ('draft','scheduled','active','paused');
  elsif v_new = 'scheduled' then
    v_ok := c.kind = 'one_time' and c.status = 'draft';
  elsif v_new = 'active' then
    v_ok := (c.kind = 'automation' and c.status in ('draft','paused')) or (c.kind = 'one_time' and false);
  elsif v_new = 'paused' then
    v_ok := c.kind = 'automation' and c.status = 'active';
  elsif v_new = 'draft' then
    v_ok := c.status = 'scheduled';
  end if;
  if not v_ok then
    raise exception 'A % campaign cannot go from % to %', c.kind, c.status, p_status;
  end if;
  if v_new in ('scheduled','active') then
    if c.kind = 'one_time' and c.segment_id is null and c.preset_key is null then raise exception 'Choose who receives this campaign'; end if;
    if c.promo_id is not null and not exists (select 1 from public.promotions where id = c.promo_id and is_active and code is not null) then
      raise exception 'The offer of this campaign is turned off or has no code';
    end if;
  end if;
  update public.campaigns
     set status = v_new,
         send_at = case when v_new = 'scheduled' and (p_send_now or send_at is null or send_at < now()) then now() else send_at end
   where id = c.id;
  perform public._log_activity(c.business_id, null, 'campaign.status', 'campaign', c.id,
    'Set the campaign ' || c.name || ' to ' || v_new, '{}'::jsonb);
  return public._campaign_json((select k from public.campaigns k where k.id = c.id));
end;
$$;

-- Starts a scheduled one-time campaign right now instead of waiting for the scheduler.
create or replace function public.run_campaign_now(p_campaign_id uuid)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare c public.campaigns%rowtype;
begin
  select * into c from public.campaigns where id = p_campaign_id;
  if not found then raise exception 'Campaign not found'; end if;
  if auth.uid() is null or not public.can_manage_campaigns(c.business_id) then
    raise exception 'You do not have permission to manage campaigns';
  end if;
  if c.kind <> 'one_time' or c.status <> 'scheduled' then
    raise exception 'Only a scheduled one-time campaign can be sent now';
  end if;
  return public._campaign_process(c.id, now());
end;
$$;

create or replace function public.delete_campaign(p_campaign_id uuid)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare c public.campaigns%rowtype;
begin
  select * into c from public.campaigns where id = p_campaign_id;
  if not found then raise exception 'Campaign not found'; end if;
  if auth.uid() is null or not public.can_manage_campaigns(c.business_id) then
    raise exception 'You do not have permission to manage campaigns';
  end if;
  if c.status not in ('draft','cancelled') then
    raise exception 'Only a draft or cancelled campaign can be deleted';
  end if;
  delete from public.campaigns where id = c.id;
  perform public._log_activity(c.business_id, null, 'campaign.delete', 'campaign', c.id, 'Deleted the campaign ' || c.name, '{}'::jsonb);
  return jsonb_build_object('deleted', true, 'id', c.id);
end;
$$;

-- Who would get it, who is left out and why, and what the message looks like.
create or replace function public.preview_campaign(p_campaign_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  c public.campaigns%rowtype;
  v_rules jsonb := '{}'::jsonb;
  v_preset text;
  v_members int := 0; v_consented int := 0; v_no_email int := 0; v_cooldown int := 0; v_due int := 0; v_eligible int := 0;
  v_biz public.businesses%rowtype;
  v_code text;
  v_name text;
begin
  select * into c from public.campaigns where id = p_campaign_id;
  if not found or auth.uid() is null or not public.can_manage_campaigns(c.business_id) then
    return jsonb_build_object('error', 'not_allowed');
  end if;
  select * into v_biz from public.businesses where id = c.business_id;
  if c.segment_id is not null then
    select s.rules, s.preset_key into v_rules, v_preset from public.customer_segments s where s.id = c.segment_id;
  else
    v_preset := c.preset_key;
  end if;
  if c.segment_id is not null or c.preset_key is not null then
    select count(*), count(*) filter (where cu.marketing_consent),
           count(*) filter (where cu.marketing_consent and c.channel = 'email' and (cu.email is null or btrim(cu.email) = '')),
           count(*) filter (where cu.marketing_consent and exists (
              select 1 from public.campaign_messages m
               where m.business_id = c.business_id and m.customer_id = cu.id and m.status in ('queued','sent')
                 and m.created_at > now() - make_interval(days => c.cooldown_days)))
      into v_members, v_consented, v_no_email, v_cooldown
      from public._segment_customers(c.business_id, v_rules, v_preset) s join public.customers cu on cu.id = s.cid;
  end if;
  select count(*) into v_eligible from public._campaign_audience(c.id, now());
  select count(*) into v_due from public._campaign_due(c.id, now());
  if c.promo_id is not null then select p.code into v_code from public.promotions p where p.id = c.promo_id; end if;
  select cu.name into v_name from public.customers cu where cu.business_id = c.business_id and cu.name is not null limit 1;
  return jsonb_build_object(
    'audience_known', (c.segment_id is not null or c.preset_key is not null),
    'members', v_members, 'consented', v_consented, 'not_consented', v_members - v_consented,
    'no_email', v_no_email, 'in_cooldown', v_cooldown,
    'due_now', v_due, 'eligible_now', v_eligible,
    'example_en', jsonb_build_object(
       'subject', public._campaign_render(coalesce(nullif(c.subject_en, ''), c.subject_bn, coalesce(v_biz.name_en, v_biz.name_bn)), v_name, coalesce(v_biz.name_en, v_biz.name_bn), v_code, 'en'),
       'body', public._campaign_render(coalesce(nullif(c.body_en, ''), c.body_bn), v_name, coalesce(v_biz.name_en, v_biz.name_bn), v_code, 'en')),
    'example_bn', jsonb_build_object(
       'subject', public._campaign_render(coalesce(nullif(c.subject_bn, ''), c.subject_en, coalesce(v_biz.name_bn, v_biz.name_en)), v_name, coalesce(v_biz.name_bn, v_biz.name_en), v_code, 'bn'),
       'body', public._campaign_render(coalesce(nullif(c.body_bn, ''), c.body_en), v_name, coalesce(v_biz.name_bn, v_biz.name_en), v_code, 'bn')));
end;
$$;

-- Counts by status, orders in the 14 days after a message, and the latest messages.
create or replace function public.get_campaign_results(p_campaign_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  c public.campaigns%rowtype;
  v_contact boolean;
  v_ordered int; v_orders int; v_revenue numeric; v_used int; v_used_revenue numeric;
  v_recent jsonb;
begin
  select * into c from public.campaigns where id = p_campaign_id;
  if not found or auth.uid() is null or not public.can_manage_campaigns(c.business_id) then
    return jsonb_build_object('error', 'not_allowed');
  end if;
  v_contact := public.member_has_permission(c.business_id, 'customers.contact');
  with m as (
    select cm.customer_id, min(cm.created_at) as first_at
      from public.campaign_messages cm
     where cm.campaign_id = c.id and cm.status <> 'failed' and cm.customer_id is not null
     group by cm.customer_id
  ), o as (
    select x.id, x.total, x.customer_id, x.promotion_id
      from m join public.orders x on x.customer_id = m.customer_id and x.business_id = c.business_id
       and x.status = 'completed' and x.placed_at > m.first_at and x.placed_at <= m.first_at + interval '14 days'
  )
  select count(distinct o.customer_id), count(*), coalesce(sum(o.total), 0),
         count(*) filter (where c.promo_id is not null and o.promotion_id = c.promo_id),
         coalesce(sum(o.total) filter (where c.promo_id is not null and o.promotion_id = c.promo_id), 0)
    into v_ordered, v_orders, v_revenue, v_used, v_used_revenue
    from o;
  select coalesce(jsonb_agg(jsonb_build_object('id', r.id, 'name', r.name, 'recipient', case when v_contact then r.recipient else public._mask_phone(r.recipient) end,
            'status', r.status, 'error', r.error, 'created_at', r.created_at, 'sent_at', r.sent_at) order by r.created_at desc), '[]'::jsonb)
    into v_recent
    from (select cm.id, cu.name, cm.recipient, cm.status, cm.error, cm.created_at, cm.sent_at
            from public.campaign_messages cm left join public.customers cu on cu.id = cm.customer_id
           where cm.campaign_id = c.id order by cm.created_at desc limit 50) r;
  return jsonb_build_object(
    'campaign', public._campaign_json(c),
    'total', (select count(*) from public.campaign_messages where campaign_id = c.id),
    'queued', (select count(*) from public.campaign_messages where campaign_id = c.id and status = 'queued'),
    'sent', (select count(*) from public.campaign_messages where campaign_id = c.id and status = 'sent'),
    'failed', (select count(*) from public.campaign_messages where campaign_id = c.id and status = 'failed'),
    'customers_ordered', v_ordered, 'orders_after', v_orders, 'revenue_after', v_revenue,
    'orders_with_code', v_used, 'revenue_with_code', v_used_revenue,
    'window_days', 14,
    'recent', v_recent);
end;
$$;

-- ----------------------------------------------------------------------------
-- Privileges
-- ----------------------------------------------------------------------------
-- These tables hold marketing data and phone numbers: staff reach them only through the functions above.
revoke all on public.customer_segments, public.campaigns, public.campaign_messages from anon, authenticated;

do $$
declare r record;
begin
  for r in
    select p.oid::regprocedure as sig
      from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public'
       and p.proname = any (array[
         'can_manage_campaigns','get_segment_overview','list_segments','save_segment','delete_segment','preview_segment',
         'get_segment_members','list_campaigns','get_campaign','save_campaign','set_campaign_status','run_campaign_now',
         'delete_campaign','preview_campaign','get_campaign_results'])
  loop
    execute format('revoke all on function %s from public, anon', r.sig);
    execute format('grant execute on function %s to authenticated', r.sig);
  end loop;

  for r in
    select p.oid::regprocedure as sig
      from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public' and p.proname = 'run_due_campaigns'
  loop
    execute format('revoke all on function %s from public, anon, authenticated', r.sig);
    execute format('grant execute on function %s to service_role', r.sig);
  end loop;

  for r in
    select p.oid::regprocedure as sig
      from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public'
       and p.proname = any (array[
         '_outbox_campaign_sync','_biz_today','_next_birthday','_mask_phone','_rule_number','_segment_rules_clean',
         '_preset_rules','_rfm_groups','_segment_customers','_segment_preset_ok','_campaign_due','_campaign_audience',
         '_campaign_render','_campaign_text_check','_campaign_quiet','_campaign_process','_campaign_json'])
  loop
    execute format('revoke all on function %s from public, anon, authenticated', r.sig);
  end loop;
end;
$$;
