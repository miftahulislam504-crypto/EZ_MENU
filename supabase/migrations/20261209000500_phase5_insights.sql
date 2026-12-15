-- ============================================================================
-- EZ Menu Phase 5, slice E: advanced exports and insights
--
--   get_insights             plain language cards about the period (what changed, what to do)
--   get_sales_heatmap        orders and sales by weekday and hour
--   get_menu_engineering     stars, workhorses, puzzles and dogs
--   get_variant_popularity   which options and add-ons guests choose
--   get_tax_summary          VAT, service charge and discounts by day, branch and tax rate
--   get_orders_ledger        one row per order, paged, for the accountant
--   get_order_lines_ledger   one row per order line, paged
--   report_schedules         daily, weekly or monthly digests by email
--   run_due_report_schedules the job that queues the digests (service role only)
--
-- Principles
--   * Every number comes from the same definitions as the Phase 4 reports (an order counts when
--     its status is not cancelled, rejected or pending_payment; days and hours are in the time
--     zone of the business), so this file never disagrees with the Reports screen.
--   * Permission: 'reports.view' for everything here, and the branches a person may open
--     (can_access_branch). A phone number appears in the ledger only with 'customers.contact'.
--   * Nothing is invented. An insight is left out when there is too little data, and the list
--     of left out insights is returned so the screen can say so.
--   * Dish cost is not stored anywhere, so menu engineering classifies by popularity and by
--     average selling price. It says nothing about profit margin.
--   * A schedule can only be created by someone who may see every branch it covers, because the
--     digest is sent later without a person signed in.
--
-- Minimum data for an insight (orders are counted orders of the period):
--   all insights                 at least 5 orders in the period
--   sales, orders, average       at least 5 orders in the previous period of the same length
--   best day, best hour          period of 7 days or more and 14 orders
--   dish rising or falling       5 or 8 units in the previous period, 30 percent movement
--   dishes selling almost none   20 orders, 7 days, 8 active dishes
--   cancellations                20 orders including cancelled ones
--   slow preparation             10 orders with a confirmed and a ready time
--   discount share               10 orders
--   customers coming back        10 identified guests
--   peak hours                   30 orders
--   sold out top sellers         10 orders
--   rating change                5 reviews now and 5 before
-- ============================================================================

-- ----------------------------------------------------------------------------
-- Scheduled digests
-- ----------------------------------------------------------------------------
create table public.report_schedules (
  id           uuid primary key default gen_random_uuid(),
  business_id  uuid not null references public.businesses (id) on delete cascade,
  -- Null means every branch of the business.
  branch_id    uuid references public.branches (id) on delete cascade,
  name         text not null check (char_length(btrim(name)) between 2 and 80),
  frequency    text not null check (frequency in ('daily','weekly','monthly')),
  -- Local time of the business.
  send_hour    smallint not null check (send_hour between 0 and 23),
  -- Monday is 1 and Sunday is 7. Weekly only.
  weekday      smallint check (weekday is null or weekday between 1 and 7),
  -- 1 to 28, so every month has the day. Monthly only.
  day_of_month smallint check (day_of_month is null or day_of_month between 1 and 28),
  recipients   text[] not null check (cardinality(recipients) between 1 and 5),
  -- Section names: sales, top_items, payments, cancellations, customers, insights.
  include      jsonb not null default '["sales"]'::jsonb,
  is_active    boolean not null default true,
  last_sent_at timestamptz,
  -- A slot earlier than this is never sent. It moves to now when the timing is edited or the
  -- schedule is switched back on, so a change never sends a digest for a time that has passed.
  starts_after timestamptz not null default now(),
  created_by   uuid references auth.users (id) on delete set null,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now(),
  constraint report_schedules_frequency_fields check (
    (frequency = 'daily'   and weekday is null and day_of_month is null)
    or (frequency = 'weekly'  and weekday is not null and day_of_month is null)
    or (frequency = 'monthly' and weekday is null and day_of_month is not null)),
  constraint report_schedules_include_array check (jsonb_typeof(include) = 'array')
);

create index report_schedules_business_idx on public.report_schedules (business_id);
create index report_schedules_active_idx on public.report_schedules (is_active) where is_active;

alter table public.report_schedules enable row level security;
revoke all on public.report_schedules from anon, authenticated;

create trigger report_schedules_set_updated_at
  before update on public.report_schedules
  for each row execute function public.set_updated_at();

-- ----------------------------------------------------------------------------
-- Small text helpers (internal)
-- ----------------------------------------------------------------------------
create or replace function public._ins_money(p_amount numeric, p_currency text)
returns text
language sql
immutable
set search_path = public
as $$
  select case when upper(coalesce(p_currency, 'BDT')) = 'BDT' then 'Tk ' else upper(p_currency) || ' ' end
         || trim(to_char(round(coalesce(p_amount, 0)), 'FM999,999,999,990'));
$$;

create or replace function public._ins_pct(p_value numeric)
returns text
language sql
immutable
set search_path = public
as $$
  select case when abs(coalesce(p_value, 0)) >= 10 then round(abs(coalesce(p_value, 0)))::text
              else trim_scale(round(abs(coalesce(p_value, 0)), 1))::text end;
$$;

create or replace function public._ins_hour(p_hour int)
returns text
language sql
immutable
set search_path = public
as $$
  select case when p_hour = 0 then '12 AM'
              when p_hour < 12 then p_hour || ' AM'
              when p_hour = 12 then '12 PM'
              else (p_hour - 12) || ' PM' end;
$$;

create or replace function public._ins_weekday(p_isodow int)
returns text
language sql
immutable
set search_path = public
as $$
  select (array['Monday','Tuesday','Wednesday','Thursday','Friday','Saturday','Sunday'])[p_isodow];
$$;

-- "A", "A and B", "A, B and C", "A, B, C and 4 more"
create or replace function public._ins_names(p_names text[], p_total int)
returns text
language plpgsql
immutable
set search_path = public
as $$
declare
  v_shown int := least(coalesce(cardinality(p_names), 0), 3);
  v_rest int := greatest(coalesce(p_total, 0) - least(coalesce(cardinality(p_names), 0), 3), 0);
begin
  if v_shown = 0 then
    return '';
  end if;
  if v_rest > 0 then
    return array_to_string(p_names[1:v_shown], ', ') || ' and ' || v_rest || ' more';
  end if;
  if v_shown = 1 then
    return p_names[1];
  end if;
  return array_to_string(p_names[1:v_shown - 1], ', ') || ' and ' || p_names[v_shown];
end;
$$;

-- One insight card. rank sorts warnings first, then good news, then plain information.
create or replace function public._ins_card(
  p_key text, p_severity text, p_title text, p_detail text,
  p_metric text, p_unit text, p_value numeric, p_change numeric, p_hint text,
  p_extra jsonb default '{}'::jsonb
)
returns jsonb
language sql
immutable
set search_path = public
as $$
  select jsonb_build_object(
           'key', p_key, 'severity', p_severity, 'title', p_title, 'detail', p_detail,
           'metric', p_metric, 'unit', p_unit, 'value', p_value, 'change', p_change,
           'action_hint', p_hint,
           'rank', (case p_severity when 'warning' then 0 when 'good' then 100 else 200 end)
                   + coalesce(array_position(array[
                       'sales_change','orders_change','average_order','best_day','best_hour','dish_rising',
                       'dish_falling','slow_dishes','cancellations','slow_preparation','unpaid_orders',
                       'discount_share','customer_mix','peak_load','soldout_top_sellers','rating_change'], p_key), 50))
         || coalesce(p_extra, '{}'::jsonb);
$$;

-- ----------------------------------------------------------------------------
-- The orders and the order lines that count, in one place
-- ----------------------------------------------------------------------------
create or replace function public._ins_orders(p_branches uuid[], p_from timestamptz, p_to timestamptz)
returns setof public.orders
language sql
stable
security definer
set search_path = public
as $$
  select o.*
    from public.orders o
   where o.branch_id = any (p_branches) and o.placed_at >= p_from and o.placed_at < p_to
     and o.status not in ('cancelled', 'rejected', 'pending_payment');
$$;

create or replace function public._ins_lines(p_branches uuid[], p_from timestamptz, p_to timestamptz)
returns table (
  order_id uuid, placed_at timestamptz, branch_id uuid, item_id uuid, name_en text, name_bn text,
  quantity int, unit_price numeric, line_total numeric, options jsonb
)
language sql
stable
security definer
set search_path = public
as $$
  select i.order_id, o.placed_at, o.branch_id, i.item_id, i.name_en, i.name_bn,
         i.quantity::int, i.unit_price::numeric, i.line_total::numeric, i.options
    from public.order_items i
    join public.orders o on o.id = i.order_id
   where o.branch_id = any (p_branches) and o.placed_at >= p_from and o.placed_at < p_to
     and o.status not in ('cancelled', 'rejected', 'pending_payment')
     and not i.is_voided;
$$;

-- ----------------------------------------------------------------------------
-- Insights
-- ----------------------------------------------------------------------------
create or replace function public._insights_core(
  p_business_id uuid, p_branches uuid[], p_from timestamptz, p_to timestamptz
)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  c_min constant int := 5;
  v_tz text;
  v_cur text;
  v_days numeric := extract(epoch from (p_to - p_from)) / 86400.0;
  v_prev_from timestamptz := p_from - (p_to - p_from);
  v_t jsonb;
  v_p jsonb;
  v_orders int;
  v_p_orders int;
  v_sales numeric;
  v_p_sales numeric;
  v_avg numeric;
  v_p_avg numeric;
  v_cards jsonb := '[]'::jsonb;
  v_skipped text[] := '{}'::text[];
  v_pct numeric;
  v_sev text;
  v_r record;
  v_n int;
  v_m int;
  v_names text[];
  v_amount numeric;
  v_now timestamptz := now();
begin
  select timezone, currency into v_tz, v_cur from public.businesses where id = p_business_id;
  v_t := public._report_totals(p_branches, p_from, p_to);
  v_p := public._report_totals(p_branches, v_prev_from, p_from);
  v_orders := (v_t ->> 'orders')::int;
  v_p_orders := (v_p ->> 'orders')::int;
  v_sales := (v_t ->> 'sales')::numeric;
  v_p_sales := (v_p ->> 'sales')::numeric;
  v_avg := (v_t ->> 'average_order')::numeric;
  v_p_avg := (v_p ->> 'average_order')::numeric;

  if v_orders < c_min then
    return jsonb_build_object('from', p_from, 'to', p_to, 'previous_from', v_prev_from, 'timezone', v_tz,
                              'currency', v_cur, 'orders', v_orders, 'enough_data', false,
                              'minimum_orders', c_min, 'cards', '[]'::jsonb, 'skipped', '[]'::jsonb);
  end if;

  -- Sales against the previous period
  if v_p_orders >= c_min and v_p_sales > 0 then
    v_pct := round((v_sales - v_p_sales) * 100 / v_p_sales, 1);
    v_sev := case when v_pct >= 5 then 'good' when v_pct <= -5 then 'warning' else 'info' end;
    v_cards := v_cards || public._ins_card('sales_change', v_sev,
      case when v_pct >= 5 then 'Sales are up ' || public._ins_pct(v_pct) || ' percent'
           when v_pct <= -5 then 'Sales are down ' || public._ins_pct(v_pct) || ' percent'
           else 'Sales are steady' end,
      'You made ' || public._ins_money(v_sales, v_cur) || ' from ' || v_orders || ' orders, against '
        || public._ins_money(v_p_sales, v_cur) || ' in the period before.',
      'sales', 'money', v_sales, v_pct,
      case v_sev when 'warning' then 'Check the busiest days and the top dishes below to see where the drop came from.'
                 when 'good' then 'Note which dishes and hours grew, and keep doing the same.'
                 else 'Try a small offer in your quietest hours to lift sales.' end);
  else
    v_skipped := v_skipped || array['sales_change']::text[];
  end if;

  -- Orders against the previous period
  if v_p_orders >= c_min then
    v_pct := round((v_orders - v_p_orders) * 100.0 / v_p_orders, 1);
    v_sev := case when v_pct >= 5 then 'good' when v_pct <= -5 then 'warning' else 'info' end;
    v_cards := v_cards || public._ins_card('orders_change', v_sev,
      case when v_pct >= 5 then 'Orders are up ' || public._ins_pct(v_pct) || ' percent'
           when v_pct <= -5 then 'Orders are down ' || public._ins_pct(v_pct) || ' percent'
           else 'Order count is steady' end,
      v_orders || ' orders against ' || v_p_orders || ' in the period before.',
      'orders', 'count', v_orders, v_pct,
      case v_sev when 'warning' then 'Fewer guests are ordering. Look at opening hours, sold out dishes and offers.'
                 when 'good' then 'More guests are ordering. Make sure the kitchen keeps up at peak hours.'
                 else 'Share your menu link or QR codes again to bring in new guests.' end);
  else
    v_skipped := v_skipped || array['orders_change']::text[];
  end if;

  -- Average order value, shown only when it moved
  if v_p_orders >= c_min and v_p_avg > 0 then
    v_pct := round((v_avg - v_p_avg) * 100 / v_p_avg, 1);
    if abs(v_pct) >= 3 then
      v_sev := case when v_pct >= 3 then 'good' when v_pct <= -5 then 'warning' else 'info' end;
      v_cards := v_cards || public._ins_card('average_order', v_sev,
        case when v_pct > 0 then 'Guests spend ' || public._ins_pct(v_pct) || ' percent more per order'
             else 'Guests spend ' || public._ins_pct(v_pct) || ' percent less per order' end,
        'The average order is ' || public._ins_money(v_avg, v_cur) || ', it was ' || public._ins_money(v_p_avg, v_cur) || '.',
        'average_order', 'money', v_avg, v_pct,
        case when v_pct > 0 then 'Keep suggesting add-ons and combos, they seem to work.'
             else 'Suggest drinks, sides or combos at checkout to bring the average back up.' end);
    end if;
  else
    v_skipped := v_skipped || array['average_order']::text[];
  end if;

  -- Best day and best hour
  if v_days >= 7 and v_orders >= 14 then
    select count(distinct extract(isodow from (o.placed_at at time zone v_tz))::int) into v_n
      from public._ins_orders(p_branches, p_from, p_to) o;
    if v_n >= 3 then
      select x.wd, x.n, x.s, x.d into v_r
        from (select extract(isodow from (o.placed_at at time zone v_tz))::int as wd, count(*) as n, sum(o.total) as s,
                     count(distinct (o.placed_at at time zone v_tz)::date) as d
                from public._ins_orders(p_branches, p_from, p_to) o group by 1) x
       order by x.s desc, x.wd limit 1;
      v_cards := v_cards || public._ins_card('best_day', 'info',
        public._ins_weekday(v_r.wd) || ' is your strongest day',
        public._ins_money(v_r.s, v_cur) || ' from ' || v_r.n || ' orders, about '
          || public._ins_money(v_r.s / greatest(v_r.d, 1), v_cur) || ' on a typical ' || public._ins_weekday(v_r.wd) || '.',
        'best_day_sales', 'money', v_r.s, null,
        'Plan prep and staff for ' || public._ins_weekday(v_r.wd) || ' first.',
        jsonb_build_object('weekday', v_r.wd));
    end if;
    select x.hr, x.n, x.s into v_r
      from (select extract(hour from (o.placed_at at time zone v_tz))::int as hr, count(*) as n, sum(o.total) as s
              from public._ins_orders(p_branches, p_from, p_to) o group by 1) x
     order by x.n desc, x.s desc, x.hr limit 1;
    v_cards := v_cards || public._ins_card('best_hour', 'info',
      'Your busiest hour starts at ' || public._ins_hour(v_r.hr),
      v_r.n || ' orders arrive in that hour, ' || public._ins_pct(v_r.n * 100.0 / v_orders) || ' percent of the period.',
      'best_hour_orders', 'count', v_r.n, null,
      'Have the kitchen ready and prepped before ' || public._ins_hour(v_r.hr) || '.',
      jsonb_build_object('hour', v_r.hr));
  else
    v_skipped := v_skipped || array['best_day', 'best_hour']::text[];
  end if;

  -- Dishes rising or falling fast (units against the previous period)
  if v_p_orders >= c_min then
    select i.item_id, coalesce(nullif(btrim(mi.name_en), ''), mi.name_bn, 'A dish') as nm,
           i.q as cur_q, i.pq as prev_q
      into v_r
      from (select c.item_id, c.q, p.q as pq
              from (select l.item_id, sum(l.quantity) as q from public._ins_lines(p_branches, p_from, p_to) l
                     where l.item_id is not null group by 1) c
              join (select l.item_id, sum(l.quantity) as q from public._ins_lines(p_branches, v_prev_from, p_from) l
                     where l.item_id is not null group by 1) p on p.item_id = c.item_id
             where p.q >= 5 and c.q >= 8 and c.q >= p.q * 1.3) i
      join public.menu_items mi on mi.id = i.item_id and mi.is_active and mi.deleted_at is null
     order by i.q - i.pq desc, 2 limit 1;
    if found then
      v_pct := round((v_r.cur_q - v_r.prev_q) * 100.0 / v_r.prev_q, 1);
      v_cards := v_cards || public._ins_card('dish_rising', 'good',
        v_r.nm || ' is selling much faster',
        v_r.cur_q || ' sold, up from ' || v_r.prev_q || ' in the period before.',
        'dish_units', 'count', v_r.cur_q, v_pct,
        'Feature it on the menu and check that you have enough stock.',
        jsonb_build_object('item_id', v_r.item_id));
    end if;
    select i.item_id, coalesce(nullif(btrim(mi.name_en), ''), mi.name_bn, 'A dish') as nm,
           coalesce(i.q, 0) as cur_q, i.pq as prev_q
      into v_r
      from (select p.item_id, c.q, p.q as pq
              from (select l.item_id, sum(l.quantity) as q from public._ins_lines(p_branches, v_prev_from, p_from) l
                     where l.item_id is not null group by 1) p
              left join (select l.item_id, sum(l.quantity) as q from public._ins_lines(p_branches, p_from, p_to) l
                          where l.item_id is not null group by 1) c on c.item_id = p.item_id
             where p.q >= 8 and coalesce(c.q, 0) <= p.q * 0.7) i
      join public.menu_items mi on mi.id = i.item_id and mi.is_active and mi.deleted_at is null
     order by i.pq - coalesce(i.q, 0) desc, 2 limit 1;
    if found then
      v_pct := round((v_r.cur_q - v_r.prev_q) * 100.0 / v_r.prev_q, 1);
      v_cards := v_cards || public._ins_card('dish_falling', 'warning',
        v_r.nm || ' is selling less',
        v_r.cur_q || ' sold, down from ' || v_r.prev_q || ' in the period before.',
        'dish_units', 'count', v_r.cur_q, v_pct,
        'Check that it was available, still looks good in the photo and is priced fairly.',
        jsonb_build_object('item_id', v_r.item_id));
    end if;
  else
    v_skipped := v_skipped || array['dish_rising', 'dish_falling']::text[];
  end if;

  -- Dishes that sell almost nothing
  select count(*) into v_m from public.menu_items mi
   where mi.business_id = p_business_id and mi.is_active and mi.deleted_at is null;
  if v_days >= 7 and v_orders >= 20 and v_m >= 8 then
    select count(*), coalesce(array_agg(x.nm order by x.u, x.nm), '{}'::text[]) into v_n, v_names
      from (select coalesce(nullif(btrim(mi.name_en), ''), mi.name_bn, 'A dish') as nm, coalesce(s.u, 0) as u
              from public.menu_items mi
              left join (select l.item_id, sum(l.quantity) as u from public._ins_lines(p_branches, p_from, p_to) l
                          where l.item_id is not null group by 1) s on s.item_id = mi.id
             where mi.business_id = p_business_id and mi.is_active and mi.deleted_at is null
               and not mi.is_sold_out and mi.created_at < p_to - interval '14 days') x
     where x.u <= 1;
    if v_n >= 1 then
      v_cards := v_cards || public._ins_card('slow_dishes', case when v_n >= 3 then 'warning' else 'info' end,
        case when v_n = 1 then 'One dish is selling almost nothing' else v_n || ' dishes are selling almost nothing' end,
        'Sold one or none in the period: ' || public._ins_names(v_names, v_n) || '.',
        'dish_count', 'count', v_n, null,
        'Look at the photo, price and position, or take them off the menu.');
    end if;
  else
    v_skipped := v_skipped || array['slow_dishes']::text[];
  end if;

  -- Cancellations
  v_n := (v_t ->> 'cancelled')::int;
  if v_orders + v_n >= 20 then
    v_pct := round(v_n * 100.0 / (v_orders + v_n), 1);
    if v_pct >= 8 or (v_pct <= 2 and v_orders + v_n >= 30) then
      select o.cancel_reason into v_r
        from public.orders o
       where o.branch_id = any (p_branches) and o.placed_at >= p_from and o.placed_at < p_to
         and o.status in ('cancelled', 'rejected') and nullif(btrim(o.cancel_reason), '') is not null
       group by o.cancel_reason order by count(*) desc, o.cancel_reason limit 1;
      v_amount := null;
      if (v_p ->> 'orders')::int + (v_p ->> 'cancelled')::int >= 20 then
        v_amount := round(v_pct - (v_p ->> 'cancelled')::numeric * 100.0
                          / ((v_p ->> 'orders')::int + (v_p ->> 'cancelled')::int), 1);
      end if;
      v_cards := v_cards || public._ins_card('cancellations', case when v_pct >= 8 then 'warning' else 'good' end,
        case when v_pct >= 8 then public._ins_pct(v_pct) || ' percent of orders were cancelled'
             else 'Very few orders were cancelled' end,
        v_n || ' of ' || (v_orders + v_n) || ' orders were cancelled or rejected'
          || case when v_r.cancel_reason is not null then '. The most common reason: ' || left(v_r.cancel_reason, 80) else '' end || '.',
        'cancel_rate_pct', 'percent', v_pct, v_amount,
        case when v_pct >= 8 then 'Read the reasons in Orders. Sold out dishes and slow kitchens are the usual causes.'
             else 'Keep it up. Dishes are available and orders are being served.' end);
    end if;
  else
    v_skipped := v_skipped || array['cancellations']::text[];
  end if;

  -- Preparation time against the branch target
  select count(*), round(avg(extract(epoch from (o.ready_at - o.confirmed_at)) / 60.0), 1),
         round(avg(coalesce(s.prep_time_min, 20)), 1)
    into v_n, v_pct, v_amount
    from public._ins_orders(p_branches, p_from, p_to) o
    left join public.order_settings s on s.branch_id = o.branch_id
   where o.ready_at is not null and o.confirmed_at is not null and o.ready_at >= o.confirmed_at;
  if v_n >= 10 then
    v_sev := case when v_pct > v_amount * 1.2 and v_pct - v_amount >= 2 then 'warning'
                  when v_pct <= v_amount then 'good' else 'info' end;
    v_cards := v_cards || public._ins_card('slow_preparation', v_sev,
      case v_sev when 'warning' then 'The kitchen is slower than your target'
                 when 'good' then 'The kitchen is on target' else 'The kitchen is a little over target' end,
      'Orders take ' || trim_scale(v_pct) || ' minutes on average from confirmation to ready, against a target of '
        || trim_scale(v_amount) || ' minutes.',
      'prep_minutes', 'minutes', v_pct, round(v_pct - v_amount, 1),
      case v_sev when 'warning' then 'Look for stuck orders at busy hours, or raise the target in order settings if it is unrealistic.'
                 when 'good' then 'Customers see accurate waiting times. Keep the target as it is.'
                 else 'Watch the busiest hours. A second cook at peak time may close the gap.' end);
  else
    v_skipped := v_skipped || array['slow_preparation']::text[];
  end if;

  -- Finished orders that are still unpaid
  select count(*), coalesce(sum(o.total - o.amount_paid + o.amount_refunded), 0) into v_n, v_amount
    from public._ins_orders(p_branches, p_from, p_to) o
   where o.status in ('served', 'completed') and o.total - o.amount_paid + o.amount_refunded > 0;
  if v_n >= 1 then
    v_cards := v_cards || public._ins_card('unpaid_orders', 'warning',
      case when v_n = 1 then 'One finished order is still unpaid' else v_n || ' finished orders are still unpaid' end,
      public._ins_money(v_amount, v_cur) || ' is waiting to be collected on orders that are already served or completed.',
      'outstanding_amount', 'money', v_amount, null,
      'Open Orders, find the unpaid ones and collect or record the payment.');
  end if;

  -- Discounts as a share of the menu value sold
  if v_orders >= 10 and (v_t ->> 'subtotal')::numeric > 0 then
    v_pct := round((v_t ->> 'discounts')::numeric * 100 / (v_t ->> 'subtotal')::numeric, 1);
    if v_pct >= 5 then
      select coalesce(sum(o.promo_discount), 0) as promo, coalesce(sum(o.loyalty_discount), 0) as loyalty,
             coalesce(sum(o.manual_discount), 0) as manual
        into v_r from public._ins_orders(p_branches, p_from, p_to) o;
      v_amount := null;
      if (v_p ->> 'orders')::int >= c_min and (v_p ->> 'subtotal')::numeric > 0 then
        v_amount := round(v_pct - (v_p ->> 'discounts')::numeric * 100 / (v_p ->> 'subtotal')::numeric, 1);
      end if;
      v_cards := v_cards || public._ins_card('discount_share', case when v_pct >= 15 then 'warning' else 'info' end,
        'Discounts are ' || public._ins_pct(v_pct) || ' percent of menu sales',
        'You gave ' || public._ins_money((v_t ->> 'discounts')::numeric, v_cur) || ' off '
          || public._ins_money((v_t ->> 'subtotal')::numeric, v_cur) || ': offers ' || public._ins_money(v_r.promo, v_cur)
          || ', loyalty ' || public._ins_money(v_r.loyalty, v_cur) || ', manual ' || public._ins_money(v_r.manual, v_cur) || '.',
        'discount_share_pct', 'percent', v_pct, v_amount,
        case when v_pct >= 15 then 'Review manual discounts and offer limits. Keep deep discounts for quiet hours.'
             else 'Check that your offers bring extra orders and not just cheaper ones.' end);
    end if;
  else
    v_skipped := v_skipped || array['discount_share']::text[];
  end if;

  -- New and returning guests (identified by phone number, like the customers report)
  select count(*), count(*) filter (where not exists (
           select 1 from public.orders e where e.customer_id = x.customer_id and e.placed_at < p_from
              and e.status not in ('cancelled', 'rejected', 'pending_payment')))
    into v_n, v_m
    from (select distinct o.customer_id from public._ins_orders(p_branches, p_from, p_to) o
           where o.customer_id is not null) x;
  if v_n >= 10 then
    v_pct := round((v_n - v_m) * 100.0 / v_n, 1);
    v_sev := case when v_pct >= 40 then 'good' when v_pct < 15 and v_n >= 20 then 'warning' else 'info' end;
    v_cards := v_cards || public._ins_card('customer_mix', v_sev,
      public._ins_pct(v_pct) || ' percent of identified guests came back',
      v_n || ' guests ordered with a phone number: ' || (v_n - v_m) || ' returning and ' || v_m || ' new.',
      'repeat_rate_pct', 'percent', v_pct, null,
      case v_sev when 'good' then 'Reward your regulars with a loyalty offer so they keep coming.'
                 when 'warning' then 'Ask for a phone number at checkout and send a thank you offer to bring guests back.'
                 else 'Invite new guests back with a small offer on their next visit.' end,
      jsonb_build_object('new', v_m, 'returning', v_n - v_m));
  else
    v_skipped := v_skipped || array['customer_mix']::text[];
  end if;

  -- Orders bunched into the three busiest hours
  if v_orders >= 30 then
    select sum(x.n), array_agg(x.hr::text order by x.hr) into v_amount, v_names
      from (select extract(hour from (o.placed_at at time zone v_tz))::int as hr, count(*) as n
              from public._ins_orders(p_branches, p_from, p_to) o group by 1 order by 2 desc, 1 limit 3) x;
    v_pct := round(v_amount * 100.0 / v_orders, 1);
    if v_pct >= 40 then
      v_cards := v_cards || public._ins_card('peak_load', case when v_pct >= 55 then 'warning' else 'info' end,
        public._ins_pct(v_pct) || ' percent of orders arrive in three hours',
        'The busiest hours are ' || public._ins_names(
            (select array_agg(public._ins_hour(h::int) order by h::int) from unnest(v_names) h),
            cardinality(v_names)) || '.',
        'peak_share_pct', 'percent', v_pct, null,
        'Prepare popular dishes ahead and put extra staff on these hours.');
    end if;
  else
    v_skipped := v_skipped || array['peak_load']::text[];
  end if;

  -- Top sellers that are sold out right now
  if v_orders >= 10 then
    select count(*), coalesce(array_agg(x.nm order by x.u desc, x.nm), '{}'::text[]) into v_n, v_names
      from (select t.item_id, t.u, coalesce(nullif(btrim(mi.name_en), ''), mi.name_bn, 'A dish') as nm
              from (select l.item_id, sum(l.quantity) as u from public._ins_lines(p_branches, p_from, p_to) l
                     where l.item_id is not null group by 1 order by 2 desc limit 10) t
              join public.menu_items mi on mi.id = t.item_id and mi.is_active and mi.deleted_at is null
             where (mi.is_sold_out and (mi.sold_out_until is null or mi.sold_out_until > v_now))
                or exists (select 1 from public.branch_item_settings b
                            where b.item_id = mi.id and b.branch_id = any (p_branches) and b.is_sold_out
                              and (b.sold_out_until is null or b.sold_out_until > v_now))) x;
    if v_n >= 1 then
      v_cards := v_cards || public._ins_card('soldout_top_sellers', 'warning',
        case when v_n = 1 then 'A top seller is sold out' else v_n || ' top sellers are sold out' end,
        public._ins_names(v_names, v_n) || case when v_n = 1 then ' is' else ' are' end
          || ' among your ten best sellers and ' || case when v_n = 1 then 'is' else 'are' end || ' sold out right now.',
        'dish_count', 'count', v_n, null,
        'Restock and mark them available as soon as you can, or offer a close substitute.');
    end if;
  else
    v_skipped := v_skipped || array['soldout_top_sellers']::text[];
  end if;

  -- Guest rating against the previous period
  select count(*) filter (where f.created_at >= p_from) as cur_n,
         round(avg(f.rating) filter (where f.created_at >= p_from), 2) as cur_avg,
         count(*) filter (where f.created_at < p_from) as prev_n,
         round(avg(f.rating) filter (where f.created_at < p_from), 2) as prev_avg
    into v_r
    from public.feedback f
   where f.business_id = p_business_id and f.branch_id = any (p_branches) and f.kind = 'review'
     and f.status <> 'hidden' and f.created_at >= v_prev_from and f.created_at < p_to;
  if v_r.cur_n >= 5 and v_r.prev_n >= 5 then
    v_amount := round(v_r.cur_avg - v_r.prev_avg, 2);
    v_sev := case when v_amount >= 0.2 then 'good' when v_amount <= -0.2 then 'warning' else 'info' end;
    v_cards := v_cards || public._ins_card('rating_change', v_sev,
      case v_sev when 'good' then 'Guests rate you higher'
                 when 'warning' then 'Guests rate you lower'
                 else 'Your rating is steady' end,
      'The average rating is ' || trim_scale(v_r.cur_avg) || ' from ' || v_r.cur_n || ' reviews, against '
        || trim_scale(v_r.prev_avg) || ' before.',
      'rating', 'rating', v_r.cur_avg, v_amount,
      case v_sev when 'warning' then 'Read the latest reviews and complaints and reply to them this week.'
                 when 'good' then 'Thank your team and reply to the good reviews.'
                 else 'Reply to reviews to keep guests engaged.' end);
  else
    v_skipped := v_skipped || array['rating_change']::text[];
  end if;

  return jsonb_build_object(
    'from', p_from, 'to', p_to, 'previous_from', v_prev_from, 'timezone', v_tz, 'currency', v_cur,
    'orders', v_orders, 'enough_data', true, 'minimum_orders', c_min,
    'cards', coalesce((select jsonb_agg(c order by (c ->> 'rank')::int) from jsonb_array_elements(v_cards) c), '[]'::jsonb),
    'skipped', to_jsonb(v_skipped));
end;
$$;

create or replace function public.get_insights(
  p_business_id uuid, p_branch_id uuid default null, p_from timestamptz default null, p_to timestamptz default null
)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_br uuid[] := public._report_branches(p_business_id, p_branch_id);
  v_to timestamptz := coalesce(p_to, now());
  v_from timestamptz := coalesce(p_from, v_to - interval '7 days');
begin
  if v_from >= v_to then
    raise exception 'Choose a period that ends after it starts';
  end if;
  if v_to - v_from > interval '400 days' then
    v_from := v_to - interval '400 days';
  end if;
  return public._insights_core(p_business_id, v_br, v_from, v_to);
end;
$$;

comment on function public.get_insights(uuid, uuid, timestamptz, timestamptz) is
  'Plain language insight cards for a period. Cards are left out when there is too little data; the keys left out are in skipped.';

-- ----------------------------------------------------------------------------
-- Sales heatmap: orders and sales by weekday (Monday is 1) and hour, in business time
-- ----------------------------------------------------------------------------
create or replace function public.get_sales_heatmap(
  p_business_id uuid, p_branch_id uuid default null, p_from timestamptz default null, p_to timestamptz default null
)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_br uuid[] := public._report_branches(p_business_id, p_branch_id);
  v_tz text;
  v_to timestamptz := coalesce(p_to, now());
  v_from timestamptz := coalesce(p_from, v_to - interval '28 days');
begin
  if v_from >= v_to then
    raise exception 'Choose a period that ends after it starts';
  end if;
  if v_to - v_from > interval '400 days' then
    v_from := v_to - interval '400 days';
  end if;
  select timezone into v_tz from public.businesses where id = p_business_id;

  return (
    with t as (
      select extract(isodow from (o.placed_at at time zone v_tz))::int as wd,
             extract(hour from (o.placed_at at time zone v_tz))::int as hr,
             count(*) as n, sum(o.total) as s
        from public._ins_orders(v_br, v_from, v_to) o
       group by 1, 2
    ),
    best as (
      select * from t order by n desc, s desc, wd, hr limit 1
    )
    select jsonb_build_object(
      'from', v_from, 'to', v_to, 'timezone', v_tz,
      'cells', coalesce((select jsonb_agg(jsonb_build_object(
                  'weekday', w.wd, 'hour', h.hr, 'orders', coalesce(c.n, 0), 'sales', coalesce(c.s, 0)) order by w.wd, h.hr)
                from generate_series(1, 7) w(wd) cross join generate_series(0, 23) h(hr)
                left join t c on c.wd = w.wd and c.hr = h.hr), '[]'::jsonb),
      -- How many of each weekday the period holds, so a screen can show averages per day
      'weekday_days', coalesce((select jsonb_agg(coalesce(d.n, 0) order by w.wd)
                from generate_series(1, 7) w(wd)
                left join (select extract(isodow from g.d)::int as wd, count(*) as n
                             from generate_series((v_from at time zone v_tz)::date::timestamp,
                                                  ((v_to - interval '1 second') at time zone v_tz)::date::timestamp,
                                                  interval '1 day') g(d) group by 1) d on d.wd = w.wd), '[]'::jsonb),
      'total_orders', coalesce((select sum(n) from t), 0),
      'total_sales', coalesce((select sum(s) from t), 0),
      'max_orders', coalesce((select max(n) from t), 0),
      'max_sales', coalesce((select max(s) from t), 0),
      'best', (select jsonb_build_object('weekday', b.wd, 'hour', b.hr, 'orders', b.n, 'sales', b.s) from best b))
  );
end;
$$;

-- ----------------------------------------------------------------------------
-- Menu engineering
--
-- Each dish sold in the period is placed in one of four groups:
--   star       liked and priced above the menu average
--   workhorse  liked, priced at or below the menu average
--   puzzle     not liked enough yet, priced above the menu average
--   dog        not liked enough, priced at or below the menu average
-- "Liked" means the dish sells at least 70 percent of an equal share of all units (the usual
-- rule of thumb). Price is the average price paid per unit including options, compared with
-- the unweighted average of the dishes sold.
--
-- Dish cost is not stored, so this is NOT a profit analysis. A star here sells well at a
-- higher price; it may still have a thin margin. enough_data is false with fewer than four
-- dishes sold, because the groups mean little then.
-- ----------------------------------------------------------------------------
create or replace function public.get_menu_engineering(
  p_business_id uuid, p_branch_id uuid default null, p_from timestamptz default null, p_to timestamptz default null
)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_br uuid[] := public._report_branches(p_business_id, p_branch_id);
  v_to timestamptz := coalesce(p_to, now());
  v_from timestamptz := coalesce(p_from, v_to - interval '30 days');
begin
  if v_from >= v_to then
    raise exception 'Choose a period that ends after it starts';
  end if;
  if v_to - v_from > interval '400 days' then
    v_from := v_to - interval '400 days';
  end if;

  return (
    with base as (
      select l.item_id, coalesce(max(nullif(btrim(mi.name_en), '')), max(l.name_en)) as name_en,
             coalesce(max(nullif(btrim(mi.name_bn), '')), max(l.name_bn)) as name_bn,
             max(c.name_en) as category_en, max(c.name_bn) as category_bn,
             sum(l.quantity) as units, sum(l.line_total) as revenue,
             round(sum(l.line_total) / nullif(sum(l.quantity), 0), 2) as avg_price
        from public._ins_lines(v_br, v_from, v_to) l
        left join public.menu_items mi on mi.id = l.item_id
        left join public.menu_categories c on c.id = mi.category_id
       where l.item_id is not null
       group by l.item_id
    ),
    stat as (
      select count(*) as dishes, coalesce(sum(units), 0) as units, coalesce(sum(revenue), 0) as revenue,
             avg(avg_price) as avg_price,
             case when count(*) = 0 then 0 else 70.0 / count(*) end as threshold
        from base
    ),
    cls as (
      select b.*, round(b.units * 100.0 / nullif(s.units, 0), 2) as units_share,
             round(b.revenue * 100.0 / nullif(s.revenue, 0), 2) as revenue_share,
             case when b.units * 100.0 / nullif(s.units, 0) >= s.threshold and b.avg_price > s.avg_price then 'star'
                  when b.units * 100.0 / nullif(s.units, 0) >= s.threshold then 'workhorse'
                  when b.avg_price > s.avg_price then 'puzzle'
                  else 'dog' end as quadrant
        from base b cross join stat s
    ),
    unsold as (
      select mi.id, mi.name_en, mi.name_bn from public.menu_items mi
       where mi.business_id = p_business_id and mi.is_active and mi.deleted_at is null
         and not exists (select 1 from base x where x.item_id = mi.id)
    )
    select jsonb_build_object(
      'from', v_from, 'to', v_to,
      'enough_data', (select dishes from stat) >= 4,
      'minimum_dishes', 4,
      'summary', (select jsonb_build_object(
                    'dishes', s.dishes, 'units', s.units, 'revenue', s.revenue,
                    'average_price', coalesce(round(s.avg_price, 2), 0),
                    'popularity_threshold_pct', round(s.threshold, 2),
                    'star', (select count(*) from cls where quadrant = 'star'),
                    'workhorse', (select count(*) from cls where quadrant = 'workhorse'),
                    'puzzle', (select count(*) from cls where quadrant = 'puzzle'),
                    'dog', (select count(*) from cls where quadrant = 'dog')) from stat s),
      'items', coalesce((select jsonb_agg(jsonb_build_object(
                  'item_id', t.item_id, 'name_en', t.name_en, 'name_bn', t.name_bn,
                  'category_en', t.category_en, 'category_bn', t.category_bn,
                  'units', t.units, 'revenue', t.revenue, 'avg_price', t.avg_price,
                  'units_share', t.units_share, 'revenue_share', t.revenue_share, 'quadrant', t.quadrant)
                  order by t.revenue desc, t.units desc, t.name_en)
                from (select * from cls order by revenue desc, units desc, name_en limit 300) t), '[]'::jsonb),
      -- Active dishes that sold nothing at all in the period
      'unsold_count', (select count(*) from unsold),
      'unsold', coalesce((select jsonb_agg(jsonb_build_object('item_id', u.id, 'name_en', u.name_en, 'name_bn', u.name_bn)
                                           order by u.name_en)
                from (select * from unsold order by name_en limit 30) u), '[]'::jsonb))
  );
end;
$$;

comment on function public.get_menu_engineering(uuid, uuid, timestamptz, timestamptz) is
  'Groups dishes by popularity and average selling price. Dish cost is not stored, so this is not a profit analysis.';

-- ----------------------------------------------------------------------------
-- Option and add-on popularity per dish
--
-- chosen         units sold with the option (the line quantity)
-- extra_revenue  price of the option times units, for options that add to the price
--                (options in absolute mode replace the dish price and are not counted here)
-- line_revenue   total of the order lines the option was chosen on
-- ----------------------------------------------------------------------------
create or replace function public.get_variant_popularity(
  p_business_id uuid, p_branch_id uuid default null, p_from timestamptz default null, p_to timestamptz default null,
  p_limit int default 30
)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_br uuid[] := public._report_branches(p_business_id, p_branch_id);
  v_to timestamptz := coalesce(p_to, now());
  v_from timestamptz := coalesce(p_from, v_to - interval '30 days');
  v_limit int := greatest(1, least(coalesce(p_limit, 30), 100));
begin
  if v_from >= v_to then
    raise exception 'Choose a period that ends after it starts';
  end if;
  if v_to - v_from > interval '400 days' then
    v_from := v_to - interval '400 days';
  end if;

  return (
    with opt as (
      select l.item_id, l.quantity, l.line_total, l.name_en as item_en, l.name_bn as item_bn,
             e ->> 'group_id' as group_id, e ->> 'group_name_en' as group_en, e ->> 'group_name_bn' as group_bn,
             e ->> 'option_id' as option_id, e ->> 'name_en' as option_en, e ->> 'name_bn' as option_bn,
             case when (e ->> 'price') ~ '^-?[0-9]+(\.[0-9]+)?$' then (e ->> 'price')::numeric else 0 end as price,
             coalesce(e ->> 'mode', 'additional') as mode
        from public._ins_lines(v_br, v_from, v_to) l
        cross join lateral jsonb_array_elements(
          case when jsonb_typeof(l.options) = 'array' then l.options else '[]'::jsonb end) e
       where l.item_id is not null
    ),
    per_option as (
      select o.item_id, max(o.item_en) as item_en, max(o.item_bn) as item_bn,
             coalesce(o.group_id, o.group_en, '') as gkey, max(o.group_id) as group_id,
             max(o.group_en) as group_en, max(o.group_bn) as group_bn,
             max(o.option_id) as option_id, max(o.option_en) as option_en, max(o.option_bn) as option_bn,
             sum(o.quantity) as chosen,
             coalesce(sum(o.price * o.quantity) filter (where o.mode <> 'absolute'), 0) as extra_revenue,
             sum(o.line_total) as line_revenue
        from opt o
       group by o.item_id, coalesce(o.group_id, o.group_en, ''), coalesce(o.option_id, o.option_en, '')
    ),
    with_share as (
      select p.*, round(p.chosen * 100.0 / nullif(sum(p.chosen) over (partition by p.item_id, p.gkey), 0), 1) as share_pct
        from per_option p
    ),
    per_group as (
      select w.item_id, max(w.item_en) as item_en, max(w.item_bn) as item_bn, w.gkey,
             max(w.group_id) as group_id, max(w.group_en) as group_en, max(w.group_bn) as group_bn,
             sum(w.chosen) as total_chosen,
             jsonb_agg(jsonb_build_object(
               'option_id', w.option_id, 'name_en', w.option_en, 'name_bn', w.option_bn,
               'chosen', w.chosen, 'share_pct', w.share_pct,
               'extra_revenue', w.extra_revenue, 'line_revenue', w.line_revenue)
               order by w.chosen desc, w.option_en) as options
        from with_share w
       group by w.item_id, w.gkey
    )
    select jsonb_build_object(
      'from', v_from, 'to', v_to,
      'total_choices', coalesce((select sum(total_chosen) from per_group), 0),
      'groups', coalesce((select jsonb_agg(jsonb_build_object(
                  'item_id', g.item_id, 'item_name_en', g.item_en, 'item_name_bn', g.item_bn,
                  'group_id', g.group_id, 'group_name_en', g.group_en, 'group_name_bn', g.group_bn,
                  'total_chosen', g.total_chosen, 'options', g.options)
                  order by g.total_chosen desc, g.item_en, g.group_en)
                from (select * from per_group order by total_chosen desc, item_en, group_en limit v_limit) g), '[]'::jsonb))
  );
end;
$$;

-- ----------------------------------------------------------------------------
-- Tax summary: what VAT, service charge and discounts came to
--
-- taxable_sales  the amount tax is worked out on: subtotal minus discounts plus service charge
--                (delivery is not taxed), the same rule the order totals use
-- net_after_refunds  total sales minus money given back
-- net_excl_vat       net_after_refunds minus VAT
-- ----------------------------------------------------------------------------
create or replace function public.get_tax_summary(
  p_business_id uuid, p_branch_id uuid default null, p_from timestamptz default null, p_to timestamptz default null
)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_br uuid[] := public._report_branches(p_business_id, p_branch_id);
  v_tz text;
  v_to timestamptz := coalesce(p_to, now());
  v_from timestamptz := coalesce(p_from, v_to - interval '30 days');
begin
  if v_from >= v_to then
    raise exception 'Choose a period that ends after it starts';
  end if;
  if v_to - v_from > interval '400 days' then
    v_from := v_to - interval '400 days';
  end if;
  select timezone into v_tz from public.businesses where id = p_business_id;

  return (
    with o as (
      select x.*, greatest(x.subtotal - x.discount_total, 0) + x.service_charge as taxable
        from public._ins_orders(v_br, v_from, v_to) x
    )
    select jsonb_build_object(
      'from', v_from, 'to', v_to, 'timezone', v_tz,
      'totals', (select jsonb_build_object(
                   'orders', count(*), 'subtotal', coalesce(sum(subtotal), 0), 'discounts', coalesce(sum(discount_total), 0),
                   'service_charge', coalesce(sum(service_charge), 0), 'taxable_sales', coalesce(sum(taxable), 0),
                   'vat', coalesce(sum(tax_total), 0), 'delivery', coalesce(sum(delivery_charge), 0),
                   'sales', coalesce(sum(total), 0), 'refunded', coalesce(sum(amount_refunded), 0),
                   'net_after_refunds', coalesce(sum(total - amount_refunded), 0),
                   'net_excl_vat', coalesce(sum(total - amount_refunded - tax_total), 0))
                   from o),
      'by_day', coalesce((select jsonb_agg(to_jsonb(d) order by d."date") from (
                   select (o.placed_at at time zone v_tz)::date as "date", count(*) as orders,
                          coalesce(sum(o.taxable), 0) as taxable_sales, coalesce(sum(o.tax_total), 0) as vat,
                          coalesce(sum(o.service_charge), 0) as service_charge, coalesce(sum(o.discount_total), 0) as discounts,
                          coalesce(sum(o.delivery_charge), 0) as delivery, coalesce(sum(o.total), 0) as sales,
                          coalesce(sum(o.amount_refunded), 0) as refunded
                     from o group by 1) d), '[]'::jsonb),
      'by_branch', coalesce((select jsonb_agg(to_jsonb(b) order by b.sales desc, b.name_en) from (
                   select br.id as branch_id, br.name_en, br.name_bn, count(*) as orders,
                          coalesce(sum(o.taxable), 0) as taxable_sales, coalesce(sum(o.tax_total), 0) as vat,
                          coalesce(sum(o.service_charge), 0) as service_charge, coalesce(sum(o.discount_total), 0) as discounts,
                          coalesce(sum(o.delivery_charge), 0) as delivery, coalesce(sum(o.total), 0) as sales,
                          coalesce(sum(o.amount_refunded), 0) as refunded
                     from o join public.branches br on br.id = o.branch_id group by br.id, br.name_en, br.name_bn) b), '[]'::jsonb),
      'by_rate', coalesce((select jsonb_agg(to_jsonb(r) order by r.vat desc, r.tax_label) from (
                   select coalesce(o.tax_label, 'VAT') as tax_label, coalesce(o.tax_rate, 0) as tax_rate,
                          coalesce(o.tax_mode, 'exclusive') as tax_mode, count(*) as orders,
                          coalesce(sum(o.taxable), 0) as taxable_sales, coalesce(sum(o.tax_total), 0) as vat
                     from o group by 1, 2, 3) r), '[]'::jsonb))
  );
end;
$$;

-- ----------------------------------------------------------------------------
-- Ledgers: one row per order, one row per order line. Paged, 1000 rows at most per call.
-- Orders that never left pending_payment are not listed. Cancelled and rejected orders are.
-- ----------------------------------------------------------------------------
create or replace function public.get_orders_ledger(
  p_business_id uuid, p_branch_id uuid default null, p_from timestamptz default null, p_to timestamptz default null,
  p_limit int default 500, p_offset int default 0
)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_br uuid[] := public._report_branches(p_business_id, p_branch_id);
  v_tz text;
  v_to timestamptz := coalesce(p_to, now());
  v_from timestamptz := coalesce(p_from, v_to - interval '30 days');
  v_limit int := greatest(1, least(coalesce(p_limit, 500), 1000));
  v_offset int := greatest(coalesce(p_offset, 0), 0);
  v_contact boolean := public.member_has_permission(p_business_id, 'customers.contact');
  v_total int;
begin
  if v_from >= v_to then
    raise exception 'Choose a period that ends after it starts';
  end if;
  if v_to - v_from > interval '400 days' then
    v_from := v_to - interval '400 days';
  end if;
  select timezone into v_tz from public.businesses where id = p_business_id;

  select count(*) into v_total from public.orders o
   where o.branch_id = any (v_br) and o.placed_at >= v_from and o.placed_at < v_to and o.status <> 'pending_payment';

  return jsonb_build_object(
    'from', v_from, 'to', v_to, 'timezone', v_tz,
    'total_count', v_total, 'limit', v_limit, 'offset', v_offset,
    'has_more', v_offset + v_limit < v_total,
    'phone_included', v_contact,
    'rows', coalesce((
      select jsonb_agg(to_jsonb(r) order by r.placed_at, r.order_id)
        from (
          select o.id as order_id, o.order_no, o.placed_at,
                 to_char(o.placed_at at time zone v_tz, 'YYYY-MM-DD') as local_date,
                 to_char(o.placed_at at time zone v_tz, 'HH24:MI') as local_time,
                 o.branch_id, b.name_en as branch_name_en, b.name_bn as branch_name_bn,
                 o.order_type, o.source, o.status, o.table_name,
                 o.customer_name,
                 case when v_contact then o.customer_phone else null end as customer_phone,
                 o.subtotal, o.discount_total, o.delivery_charge, o.service_charge, o.tax_label, o.tax_total,
                 o.total, o.amount_paid, o.amount_refunded, o.payment_status,
                 coalesce((select string_agg(distinct p.method, ', ' order by p.method) from public.payments p
                            where p.order_id = o.id and p.kind = 'payment' and p.status = 'succeeded'), '') as payment_methods,
                 coalesce((select string_agg(distinct coalesce(p.reference, p.tran_id), ', ') from public.payments p
                            where p.order_id = o.id and p.kind = 'payment' and p.status = 'succeeded'
                              and coalesce(p.reference, p.tran_id) is not null), '') as gateway_refs,
                 coalesce((select string_agg(distinct pr.full_name, ', ') from public.payments p
                            join public.profiles pr on pr.id = p.received_by
                           where p.order_id = o.id and p.kind = 'payment' and p.status = 'succeeded'
                             and pr.full_name is not null), '') as cashier,
                 o.cancel_reason
            from public.orders o
            join public.branches b on b.id = o.branch_id
           where o.branch_id = any (v_br) and o.placed_at >= v_from and o.placed_at < v_to and o.status <> 'pending_payment'
           order by o.placed_at, o.id
           limit v_limit offset v_offset) r), '[]'::jsonb));
end;
$$;

create or replace function public.get_order_lines_ledger(
  p_business_id uuid, p_branch_id uuid default null, p_from timestamptz default null, p_to timestamptz default null,
  p_limit int default 500, p_offset int default 0
)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_br uuid[] := public._report_branches(p_business_id, p_branch_id);
  v_tz text;
  v_to timestamptz := coalesce(p_to, now());
  v_from timestamptz := coalesce(p_from, v_to - interval '30 days');
  v_limit int := greatest(1, least(coalesce(p_limit, 500), 1000));
  v_offset int := greatest(coalesce(p_offset, 0), 0);
  v_total int;
begin
  if v_from >= v_to then
    raise exception 'Choose a period that ends after it starts';
  end if;
  if v_to - v_from > interval '400 days' then
    v_from := v_to - interval '400 days';
  end if;
  select timezone into v_tz from public.businesses where id = p_business_id;

  select count(*) into v_total
    from public.order_items i join public.orders o on o.id = i.order_id
   where o.branch_id = any (v_br) and o.placed_at >= v_from and o.placed_at < v_to and o.status <> 'pending_payment';

  return jsonb_build_object(
    'from', v_from, 'to', v_to, 'timezone', v_tz,
    'total_count', v_total, 'limit', v_limit, 'offset', v_offset,
    'has_more', v_offset + v_limit < v_total,
    'rows', coalesce((
      select jsonb_agg(to_jsonb(r) order by r.placed_at, r.order_id, r.line_no)
        from (
          select o.id as order_id, o.order_no, o.placed_at,
                 to_char(o.placed_at at time zone v_tz, 'YYYY-MM-DD') as local_date,
                 to_char(o.placed_at at time zone v_tz, 'HH24:MI') as local_time,
                 b.name_en as branch_name_en, o.status, i.line_no, i.item_id, i.name_en, i.name_bn,
                 i.quantity, i.unit_price, i.line_total,
                 coalesce((select string_agg(
                             coalesce(nullif(e ->> 'group_name_en', ''), 'Option') || ': '
                               || coalesce(nullif(e ->> 'name_en', ''), e ->> 'name_bn', ''), '; ' order by ord)
                             from jsonb_array_elements(case when jsonb_typeof(i.options) = 'array' then i.options else '[]'::jsonb end)
                                  with ordinality as t(e, ord)), '') as options_text,
                 i.note, i.is_voided, i.combo ->> 'name_en' as combo_name
            from public.order_items i
            join public.orders o on o.id = i.order_id
            join public.branches b on b.id = o.branch_id
           where o.branch_id = any (v_br) and o.placed_at >= v_from and o.placed_at < v_to and o.status <> 'pending_payment'
           order by o.placed_at, o.id, i.line_no
           limit v_limit offset v_offset) r), '[]'::jsonb));
end;
$$;

-- ----------------------------------------------------------------------------
-- Schedules: timing helpers (internal)
-- ----------------------------------------------------------------------------

-- The latest moment at or before p_now that the schedule was meant to fire, in business time.
create or replace function public._schedule_slot(
  p_frequency text, p_hour int, p_weekday int, p_day_of_month int, p_tz text, p_now timestamptz
)
returns timestamptz
language plpgsql
stable
set search_path = public
as $$
declare
  v_local timestamp := p_now at time zone p_tz;
  v_day timestamp := date_trunc('day', p_now at time zone p_tz);
  v_slot timestamp;
begin
  if p_frequency = 'daily' then
    v_slot := v_day + make_interval(hours => p_hour);
    if v_slot > v_local then
      v_slot := v_slot - interval '1 day';
    end if;
  elsif p_frequency = 'weekly' then
    v_slot := v_day - make_interval(days => ((extract(isodow from v_local)::int - p_weekday + 7) % 7))
              + make_interval(hours => p_hour);
    if v_slot > v_local then
      v_slot := v_slot - interval '7 days';
    end if;
  else
    v_slot := date_trunc('month', v_local) + make_interval(days => p_day_of_month - 1, hours => p_hour);
    if v_slot > v_local then
      v_slot := date_trunc('month', v_local) - interval '1 month' + make_interval(days => p_day_of_month - 1, hours => p_hour);
    end if;
  end if;
  return v_slot at time zone p_tz;
end;
$$;

-- The first moment after p_now that the schedule fires.
create or replace function public._schedule_next(
  p_frequency text, p_hour int, p_weekday int, p_day_of_month int, p_tz text, p_now timestamptz
)
returns timestamptz
language sql
stable
set search_path = public
as $$
  select (((public._schedule_slot(p_frequency, p_hour, p_weekday, p_day_of_month, p_tz, p_now) at time zone p_tz)
           + case p_frequency when 'daily' then interval '1 day' when 'weekly' then interval '7 days' else interval '1 month' end)
          at time zone p_tz);
$$;

-- Can the signed in person see this schedule? A schedule for the whole business is only visible
-- to someone who may open every branch, because its digest covers all of them.
create or replace function public._schedule_visible(p_business_id uuid, p_branch_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select case when p_branch_id is null
              then not exists (select 1 from public.branches b
                                where b.business_id = p_business_id and not public.can_access_branch(b.id))
              else public.can_access_branch(p_branch_id) end;
$$;

create or replace function public._schedule_json(p_schedule_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = public
as $$
  select jsonb_build_object(
    'id', s.id, 'business_id', s.business_id, 'branch_id', s.branch_id,
    'branch_name_en', b.name_en, 'branch_name_bn', b.name_bn,
    'name', s.name, 'frequency', s.frequency, 'send_hour', s.send_hour,
    'weekday', s.weekday, 'day_of_month', s.day_of_month,
    'recipients', to_jsonb(s.recipients), 'include', s.include, 'is_active', s.is_active,
    'last_sent_at', s.last_sent_at, 'created_at', s.created_at,
    'next_run_at', case when s.is_active then
        public._schedule_next(s.frequency, s.send_hour, s.weekday, s.day_of_month, biz.timezone, now()) else null end)
    from public.report_schedules s
    join public.businesses biz on biz.id = s.business_id
    left join public.branches b on b.id = s.branch_id
   where s.id = p_schedule_id;
$$;

-- ----------------------------------------------------------------------------
-- The numbers of one digest (internal, no person signed in)
-- ----------------------------------------------------------------------------
create or replace function public._report_digest(
  p_business_id uuid, p_branches uuid[], p_from timestamptz, p_to timestamptz, p_prev_from timestamptz,
  p_include jsonb
)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_t jsonb := public._report_totals(p_branches, p_from, p_to);
  v_p jsonb := public._report_totals(p_branches, p_prev_from, p_from);
  v_out jsonb;
  v_active int;
  v_new int;
  v_ins jsonb;
begin
  v_out := jsonb_build_object(
    'totals', jsonb_build_object(
      'orders', v_t -> 'orders', 'sales', v_t -> 'sales', 'average_order', v_t -> 'average_order',
      'discounts', v_t -> 'discounts', 'tax', v_t -> 'tax', 'cancelled', v_t -> 'cancelled',
      'refunded', v_t -> 'refunded'),
    'previous', jsonb_build_object(
      'orders', v_p -> 'orders', 'sales', v_p -> 'sales', 'average_order', v_p -> 'average_order'));

  if p_include @> '["top_items"]'::jsonb then
    v_out := v_out || jsonb_build_object('top_items', coalesce((
      select jsonb_agg(jsonb_build_object('name_en', x.name_en, 'name_bn', x.name_bn, 'quantity', x.q, 'revenue', x.r)
                       order by x.q desc, x.r desc, x.name_en)
        from (select l.item_id, max(l.name_en) as name_en, max(l.name_bn) as name_bn,
                     sum(l.quantity)::int as q, sum(l.line_total) as r
                from public._ins_lines(p_branches, p_from, p_to) l where l.item_id is not null
               group by l.item_id order by sum(l.quantity) desc, sum(l.line_total) desc, max(l.name_en) limit 5) x), '[]'::jsonb));
  end if;

  if p_include @> '["payments"]'::jsonb then
    v_out := v_out || jsonb_build_object('payments', coalesce((
      select jsonb_agg(jsonb_build_object('method', x.method, 'collected', x.collected, 'refunded', x.refunded)
                       order by x.collected desc, x.method)
        from (select p.method,
                     coalesce(sum(p.amount) filter (where p.kind = 'payment'), 0) as collected,
                     coalesce(sum(p.amount) filter (where p.kind = 'refund'), 0) as refunded
                from public.payments p
               where p.business_id = p_business_id and p.branch_id = any (p_branches) and p.status = 'succeeded'
                 and p.created_at >= p_from and p.created_at < p_to
               group by p.method) x), '[]'::jsonb));
  end if;

  if p_include @> '["cancellations"]'::jsonb then
    v_out := v_out || jsonb_build_object('cancellations', jsonb_build_object(
      'cancelled', v_t -> 'cancelled', 'cancelled_value', v_t -> 'cancelled_value',
      'top_reason', (select left(o.cancel_reason, 80) from public.orders o
                      where o.branch_id = any (p_branches) and o.placed_at >= p_from and o.placed_at < p_to
                        and o.status in ('cancelled', 'rejected') and nullif(btrim(o.cancel_reason), '') is not null
                      group by o.cancel_reason order by count(*) desc, o.cancel_reason limit 1)));
  end if;

  if p_include @> '["customers"]'::jsonb then
    select count(*), count(*) filter (where not exists (
             select 1 from public.orders e where e.customer_id = x.customer_id and e.placed_at < p_from
                and e.status not in ('cancelled', 'rejected', 'pending_payment')))
      into v_active, v_new
      from (select distinct o.customer_id from public._ins_orders(p_branches, p_from, p_to) o
             where o.customer_id is not null) x;
    v_out := v_out || jsonb_build_object('customers', jsonb_build_object(
      'active', v_active, 'new', v_new, 'returning', v_active - v_new));
  end if;

  if p_include @> '["insights"]'::jsonb then
    v_ins := public._insights_core(p_business_id, p_branches, p_from, p_to);
    v_out := v_out || jsonb_build_object('insights', coalesce((
      select jsonb_agg(jsonb_build_object('severity', c ->> 'severity', 'title', c ->> 'title', 'detail', c ->> 'detail'))
        from (select c from jsonb_array_elements(v_ins -> 'cards') c limit 3) y(c)), '[]'::jsonb));
  end if;

  return v_out;
end;
$$;

-- ----------------------------------------------------------------------------
-- Schedules: the functions people use
-- ----------------------------------------------------------------------------
create or replace function public.list_report_schedules(p_business_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_br uuid[] := public._report_branches(p_business_id, null);
begin
  return coalesce((
    select jsonb_agg(public._schedule_json(s.id) order by s.created_at, s.id)
      from public.report_schedules s
     where s.business_id = p_business_id and public._schedule_visible(s.business_id, s.branch_id)), '[]'::jsonb);
end;
$$;

create or replace function public.save_report_schedule(
  p_business_id uuid,
  p_schedule_id uuid,
  p_name text,
  p_frequency text,
  p_send_hour int,
  p_weekday int,
  p_day_of_month int,
  p_recipients text[],
  p_include jsonb default '["sales"]'::jsonb,
  p_branch_id uuid default null,
  p_is_active boolean default true
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  v_br uuid[] := public._report_branches(p_business_id, p_branch_id);
  v_name text := btrim(coalesce(p_name, ''));
  v_recipients text[] := '{}'::text[];
  v_email text;
  v_include jsonb := '[]'::jsonb;
  v_section text;
  v_old public.report_schedules;
  v_id uuid;
  v_weekday smallint;
  v_dom smallint;
  v_timing_changed boolean := false;
  c_sections constant text[] := array['sales','top_items','payments','cancellations','customers','insights'];
begin
  if p_branch_id is not null and not (p_branch_id = any (v_br)) then
    raise exception 'Branch not found';
  end if;
  if p_branch_id is null and not public._schedule_visible(p_business_id, null) then
    raise exception 'Choose one branch. A digest for the whole business needs access to every branch';
  end if;
  if char_length(v_name) not between 2 and 80 then
    raise exception 'Give the schedule a name of 2 to 80 characters';
  end if;
  if p_frequency is null or p_frequency not in ('daily', 'weekly', 'monthly') then
    raise exception 'Choose daily, weekly or monthly';
  end if;
  if p_send_hour is null or p_send_hour not between 0 and 23 then
    raise exception 'Choose an hour from 0 to 23';
  end if;
  if p_frequency = 'weekly' then
    if p_weekday is null or p_weekday not between 1 and 7 then
      raise exception 'Choose a weekday for a weekly digest';
    end if;
    v_weekday := p_weekday;
  elsif p_frequency = 'monthly' then
    if p_day_of_month is null or p_day_of_month not between 1 and 28 then
      raise exception 'Choose a day of the month from 1 to 28';
    end if;
    v_dom := p_day_of_month;
  end if;

  foreach v_email in array coalesce(p_recipients, '{}'::text[]) loop
    v_email := lower(btrim(v_email));
    if v_email = '' then
      continue;
    end if;
    if char_length(v_email) > 160 or v_email !~ '^[a-z0-9._%+-]+@[a-z0-9-]+(\.[a-z0-9-]+)*\.[a-z]{2,}$' then
      raise exception 'Check the email address %', left(v_email, 60);
    end if;
    if not (v_email = any (v_recipients)) then
      v_recipients := v_recipients || v_email;
    end if;
  end loop;
  if cardinality(v_recipients) = 0 then
    raise exception 'Add at least one email address';
  end if;
  if cardinality(v_recipients) > 5 then
    raise exception 'A digest can go to 5 people at most';
  end if;

  if p_include is null or jsonb_typeof(p_include) <> 'array' then
    raise exception 'Choose what the digest should include';
  end if;
  for v_section in select distinct jsonb_array_elements_text(p_include) loop
    if not (v_section = any (c_sections)) then
      raise exception 'Unknown report section %', left(v_section, 40);
    end if;
  end loop;
  select coalesce(jsonb_agg(sec order by array_position(c_sections, sec)), '[]'::jsonb) into v_include
    from (select distinct jsonb_array_elements_text(p_include) as sec) x;
  if jsonb_array_length(v_include) = 0 then
    v_include := '["sales"]'::jsonb;
  end if;

  if p_schedule_id is null then
    if (select count(*) from public.report_schedules where business_id = p_business_id) >= 20 then
      raise exception 'A business can have up to 20 report schedules';
    end if;
    insert into public.report_schedules
      (business_id, branch_id, name, frequency, send_hour, weekday, day_of_month, recipients, include, is_active, created_by)
    values (p_business_id, p_branch_id, v_name, p_frequency, p_send_hour, v_weekday, v_dom, v_recipients, v_include,
            coalesce(p_is_active, true), auth.uid())
    returning id into v_id;
  else
    select * into v_old from public.report_schedules s where s.id = p_schedule_id and s.business_id = p_business_id for update;
    if not found or not public._schedule_visible(v_old.business_id, v_old.branch_id) then
      raise exception 'Schedule not found';
    end if;
    v_timing_changed := v_old.frequency is distinct from p_frequency or v_old.send_hour is distinct from p_send_hour::smallint
                        or v_old.weekday is distinct from v_weekday or v_old.day_of_month is distinct from v_dom
                        or (coalesce(p_is_active, true) and not v_old.is_active);
    update public.report_schedules
       set branch_id = p_branch_id, name = v_name, frequency = p_frequency, send_hour = p_send_hour,
           weekday = v_weekday, day_of_month = v_dom, recipients = v_recipients, include = v_include,
           is_active = coalesce(p_is_active, true),
           starts_after = case when v_timing_changed then now() else starts_after end
     where id = p_schedule_id;
    v_id := p_schedule_id;
  end if;

  perform public._log_activity(p_business_id, p_branch_id, 'report_schedule.save', 'report_schedule', v_id,
                               'Saved report schedule ' || v_name);
  return public._schedule_json(v_id);
end;
$$;

create or replace function public.set_report_schedule_active(p_business_id uuid, p_schedule_id uuid, p_active boolean)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  v_br uuid[] := public._report_branches(p_business_id, null);
  v_row public.report_schedules;
begin
  select * into v_row from public.report_schedules s where s.id = p_schedule_id and s.business_id = p_business_id for update;
  if not found or not public._schedule_visible(v_row.business_id, v_row.branch_id) then
    raise exception 'Schedule not found';
  end if;
  update public.report_schedules
     set is_active = coalesce(p_active, false),
         starts_after = case when coalesce(p_active, false) and not is_active then now() else starts_after end
   where id = p_schedule_id;
  perform public._log_activity(p_business_id, v_row.branch_id, 'report_schedule.toggle', 'report_schedule', p_schedule_id,
                               case when coalesce(p_active, false) then 'Turned on report schedule ' else 'Turned off report schedule ' end || v_row.name);
  return public._schedule_json(p_schedule_id);
end;
$$;

create or replace function public.delete_report_schedule(p_business_id uuid, p_schedule_id uuid)
returns void
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  v_br uuid[] := public._report_branches(p_business_id, null);
  v_row public.report_schedules;
begin
  select * into v_row from public.report_schedules s where s.id = p_schedule_id and s.business_id = p_business_id for update;
  if not found or not public._schedule_visible(v_row.business_id, v_row.branch_id) then
    raise exception 'Schedule not found';
  end if;
  delete from public.report_schedules where id = p_schedule_id;
  perform public._log_activity(p_business_id, v_row.branch_id, 'report_schedule.delete', 'report_schedule', p_schedule_id,
                               'Deleted report schedule ' || v_row.name);
end;
$$;

-- ----------------------------------------------------------------------------
-- The job: queue the digests that are due (service role only)
--
-- Run it every 15 minutes or so. A schedule is due when its latest slot is newer than both its
-- last send and its starts_after, so a missed run sends one digest, never a pile, and running
-- the job twice sends nothing the second time.
--
-- Period of a digest: daily is yesterday, weekly is the seven days before the slot day, monthly
-- is the previous calendar month; all in business time. The comparison period is the one before.
-- ----------------------------------------------------------------------------
create or replace function public.run_due_report_schedules(p_now timestamptz default now())
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  r record;
  v_slot timestamptz;
  v_slot_local timestamp;
  v_to_local timestamp;
  v_from_local timestamp;
  v_prev_local timestamp;
  v_from timestamptz;
  v_to timestamptz;
  v_prev timestamptz;
  v_br uuid[];
  v_payload jsonb;
  v_email text;
  v_checked int := 0;
  v_due int := 0;
  v_queued int := 0;
  v_ids jsonb := '[]'::jsonb;
begin
  for r in
    select s.*, b.name_en as biz_en, b.name_bn as biz_bn, b.timezone as tz, b.currency as cur,
           b.default_language as lang, br.name_en as branch_en, br.name_bn as branch_bn
      from public.report_schedules s
      join public.businesses b on b.id = s.business_id
      left join public.branches br on br.id = s.branch_id
     where s.is_active
     order by s.created_at, s.id
       for update of s skip locked
  loop
    v_checked := v_checked + 1;
    v_slot := public._schedule_slot(r.frequency, r.send_hour, r.weekday, r.day_of_month, r.tz, p_now);
    if v_slot <= greatest(coalesce(r.last_sent_at, '-infinity'::timestamptz), r.starts_after) then
      continue;
    end if;
    v_due := v_due + 1;

    v_slot_local := v_slot at time zone r.tz;
    if r.frequency = 'monthly' then
      v_to_local := date_trunc('month', v_slot_local);
      v_from_local := v_to_local - interval '1 month';
      v_prev_local := v_from_local - interval '1 month';
    else
      v_to_local := date_trunc('day', v_slot_local);
      v_from_local := v_to_local - case r.frequency when 'weekly' then interval '7 days' else interval '1 day' end;
      v_prev_local := v_from_local - case r.frequency when 'weekly' then interval '7 days' else interval '1 day' end;
    end if;
    v_to := v_to_local at time zone r.tz;
    v_from := v_from_local at time zone r.tz;
    v_prev := v_prev_local at time zone r.tz;

    if r.branch_id is null then
      select coalesce(array_agg(b.id), '{}'::uuid[]) into v_br from public.branches b where b.business_id = r.business_id;
    else
      v_br := array[r.branch_id];
    end if;

    v_payload := jsonb_build_object(
      'kind', r.frequency, 'schedule_id', r.id, 'schedule_name', r.name,
      'business_name', coalesce(nullif(btrim(r.biz_en), ''), r.biz_bn),
      'business_name_bn', coalesce(nullif(btrim(r.biz_bn), ''), r.biz_en),
      'branch_name', case when r.branch_id is null then null else coalesce(nullif(btrim(r.branch_en), ''), r.branch_bn) end,
      'currency', r.cur, 'timezone', r.tz,
      'from', v_from, 'to', v_to,
      'period_from', to_char(v_from_local, 'YYYY-MM-DD'),
      'period_to', to_char(v_to_local - interval '1 day', 'YYYY-MM-DD'),
      'sections', r.include)
      || public._report_digest(r.business_id, v_br, v_from, v_to, v_prev, r.include);

    foreach v_email in array r.recipients loop
      insert into public.notification_outbox (business_id, order_id, channel, recipient, template, locale, payload)
      values (r.business_id, null, 'email', v_email, 'report_digest', coalesce(r.lang, 'en'), v_payload);
      v_queued := v_queued + 1;
    end loop;

    update public.report_schedules set last_sent_at = p_now where id = r.id;
    v_ids := v_ids || to_jsonb(r.id);
  end loop;

  return jsonb_build_object('checked', v_checked, 'due', v_due, 'queued', v_queued, 'schedules', v_ids);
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
         'get_insights','get_sales_heatmap','get_menu_engineering','get_variant_popularity','get_tax_summary',
         'get_orders_ledger','get_order_lines_ledger','list_report_schedules','save_report_schedule',
         'set_report_schedule_active','delete_report_schedule'])
  loop
    execute format('revoke all on function %s from public, anon', r.sig);
    execute format('grant execute on function %s to authenticated', r.sig);
  end loop;

  for r in
    select p.oid::regprocedure as sig
      from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public'
       and p.proname = any (array[
         '_ins_money','_ins_pct','_ins_hour','_ins_weekday','_ins_names','_ins_card','_ins_orders','_ins_lines',
         '_insights_core','_schedule_slot','_schedule_next','_schedule_visible','_schedule_json','_report_digest'])
  loop
    execute format('revoke all on function %s from public, anon, authenticated', r.sig);
  end loop;

  for r in
    select p.oid::regprocedure as sig
      from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public' and p.proname = 'run_due_report_schedules'
  loop
    execute format('revoke all on function %s from public, anon, authenticated', r.sig);
    execute format('grant execute on function %s to service_role', r.sig);
  end loop;
end;
$$;
