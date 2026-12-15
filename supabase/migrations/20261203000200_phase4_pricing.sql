-- =============================================================================
-- EZ Menu - Phase 4: Pricing with offers, combos and loyalty
--
-- One calculation prices an order wherever it is placed: the customer cart, the staff
-- order builder and an order that is edited afterwards.
--
--   _compute_order      the Phase 3 calculation, then
--                         1. combos are priced (a combo line becomes its dishes, the
--                            combo price is shared out over them),
--                         2. offers and a promo code are applied,
--                         3. a manual discount by staff,
--                         4. loyalty points spent by a signed in customer,
--                         5. service charge, tax and the total are worked out again.
--   quote_order / place_order / quote_staff_order / create_staff_order / add_order_items
--                       take the new inputs (promo code, points, customer sign in,
--                       manual discount).
--   Triggers            link an order to a customer record, give points when an order
--                       is completed, take them back when it is refunded, give spent
--                       points back when it is cancelled, and work the discount out
--                       again when dishes are added to or taken off an order.
--
-- Nothing is rewritten: the Phase 3 function is renamed and called by the new one.
-- =============================================================================

-- ----------------------------------------------------------------------------
-- Small helpers
-- ----------------------------------------------------------------------------

-- Is a date and time window open at p_eval (in the time zone of the business)?
-- Returns 'ok', 'not_started', 'expired' or 'not_valid_now'.
create or replace function public._window_status(
  p_starts timestamptz,
  p_ends timestamptz,
  p_days smallint[],
  p_from time,
  p_to time,
  p_eval timestamptz,
  p_tz text
)
returns text
language plpgsql
immutable
set search_path = public
as $$
declare
  v_local timestamp := p_eval at time zone coalesce(p_tz, 'Asia/Dhaka');
  v_t time := v_local::time;
begin
  if p_starts is not null and p_eval < p_starts then return 'not_started'; end if;
  if p_ends is not null and p_eval >= p_ends then return 'expired'; end if;
  if cardinality(coalesce(p_days, '{}'::smallint[])) > 0
     and not (extract(isodow from v_local)::smallint = any (p_days)) then
    return 'not_valid_now';
  end if;
  if p_from is not null and p_to is not null then
    if p_from <= p_to then
      if v_t < p_from or v_t >= p_to then return 'not_valid_now'; end if;
    elsif v_t < p_from and v_t >= p_to then
      return 'not_valid_now';
    end if;
  end if;
  return 'ok';
end;
$$;

-- The customer behind a sign in token of this business, or NULL.
create or replace function public._customer_from_token(p_business_id uuid, p_token text)
returns uuid
language sql
stable
security definer
set search_path = public
as $$
  select s.customer_id
    from public.customer_sessions s
   where s.business_id = p_business_id
     and s.token_hash = encode(sha256(convert_to(coalesce(p_token, ''), 'utf8')), 'hex')
     and s.revoked_at is null
     and s.expires_at > now()
   limit 1;
$$;

-- The tier a customer has reached with p_lifetime points earned in total.
create or replace function public._loyalty_tier(p_business_id uuid, p_lifetime int)
returns public.loyalty_tiers
language sql
stable
security definer
set search_path = public
as $$
  select t.*
    from public.loyalty_tiers t
   where t.business_id = p_business_id and t.min_points <= greatest(p_lifetime, 0)
   order by t.min_points desc
   limit 1;
$$;

-- Records points and keeps the balance. Returns the new balance. The same ref_key is
-- recorded only once. A reversal takes back no more than the customer still holds.
create or replace function public._loyalty_post(
  p_customer_id uuid,
  p_kind text,
  p_points int,
  p_order_id uuid,
  p_note text,
  p_ref_key text,
  p_actor uuid default null
)
returns int
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  c public.customers%rowtype;
  v_pts int := p_points;
  v_bal int;
  v_life int;
begin
  select * into c from public.customers where id = p_customer_id for update;
  if not found then
    return null;
  end if;
  if p_ref_key is not null
     and exists (select 1 from public.loyalty_transactions t where t.customer_id = c.id and t.ref_key = p_ref_key) then
    return c.loyalty_balance;
  end if;
  if p_kind = 'reverse' then
    v_pts := -least(-p_points, c.loyalty_balance);
  end if;
  if v_pts = 0 then
    return c.loyalty_balance;
  end if;
  if c.loyalty_balance + v_pts < 0 then
    raise exception 'Not enough points';
  end if;
  v_bal := c.loyalty_balance + v_pts;
  v_life := case
    when p_kind in ('earn', 'birthday') or (p_kind = 'adjust' and v_pts > 0) then c.loyalty_lifetime + v_pts
    when p_kind = 'reverse' then greatest(c.loyalty_lifetime + p_points, 0)
    else c.loyalty_lifetime end;
  update public.customers set loyalty_balance = v_bal, loyalty_lifetime = v_life where id = c.id;
  insert into public.loyalty_transactions (business_id, customer_id, order_id, kind, points, balance_after, note, ref_key, created_by)
  values (c.business_id, c.id, p_order_id, p_kind, v_pts, v_bal, left(p_note, 200), p_ref_key, p_actor);
  return v_bal;
end;
$$;

-- ----------------------------------------------------------------------------
-- The offer engine
-- ----------------------------------------------------------------------------

-- The lines an offer works on. p_lines: [{item_id, category_id, quantity, unit_price,
-- line_total, combo}]
create or replace function public._promo_lines(p public.promotions, p_lines jsonb)
returns table (price numeric, qty int, total numeric)
language sql
stable
set search_path = public
as $$
  select (e ->> 'unit_price')::numeric, (e ->> 'quantity')::int, (e ->> 'line_total')::numeric
    from jsonb_array_elements(p_lines) e
   where (p.include_combos or coalesce((e ->> 'combo')::boolean, false) = false)
     and (p.scope = 'order'
          or (p.scope = 'items' and exists (
                select 1 from public.promotion_targets t
                 where t.promotion_id = p.id and t.target_kind = 'item'
                   and t.target_id = (e ->> 'item_id')::uuid))
          or (p.scope = 'categories' and exists (
                select 1 from public.promotion_targets t
                 where t.promotion_id = p.id and t.target_kind = 'category'
                   and t.target_id = (e ->> 'category_id')::uuid)));
$$;

-- How much an offer takes off these lines (never more than they cost).
create or replace function public._promo_amount(p public.promotions, p_lines jsonb)
returns numeric
language plpgsql
stable
set search_path = public
as $$
declare
  v_base numeric;
  v_units int;
  v_amt numeric := 0;
begin
  select coalesce(sum(l.total), 0), coalesce(sum(l.qty), 0)
    into v_base, v_units
    from public._promo_lines(p, p_lines) l;
  if v_base <= 0 then
    return 0;
  end if;

  if p.kind = 'percent' then
    v_amt := round(v_base * p.value / 100, 2);
  elsif p.kind = 'fixed' then
    v_amt := least(p.value, v_base);
  elsif p.kind = 'bogo' then
    select coalesce(round(sum(u.price) * p.get_percent / 100.0, 2), 0)
      into v_amt
      from (select l.price, row_number() over (order by l.price desc, g) as rn
              from public._promo_lines(p, p_lines) l
              cross join lateral generate_series(1, l.qty) g) u
     where ((u.rn - 1) % (p.buy_qty + p.get_qty)) >= p.buy_qty
       and u.rn <= (v_units / (p.buy_qty + p.get_qty)) * (p.buy_qty + p.get_qty);
  elsif p.kind = 'bundle' then
    select coalesce(sum(greatest(x.s - p.bundle_price, 0)), 0)
      into v_amt
      from (select ((u.rn - 1) / p.bundle_qty) as grp, sum(u.price) as s
              from (select l.price, row_number() over (order by l.price desc, g) as rn
                      from public._promo_lines(p, p_lines) l
                      cross join lateral generate_series(1, l.qty) g) u
             where u.rn <= (v_units / p.bundle_qty) * p.bundle_qty
             group by 1) x;
  end if;

  if p.max_discount is not null then
    v_amt := least(v_amt, p.max_discount);
  end if;
  return round(least(v_amt, v_base), 2);
end;
$$;

-- Orders a customer (or phone number) has already placed with the business.
create or replace function public._prior_orders(
  p_business_id uuid, p_customer_id uuid, p_phone text, p_exclude_order uuid
)
returns int
language sql
stable
security definer
set search_path = public
as $$
  select count(*)::int
    from public.orders o
   where o.business_id = p_business_id
     and o.status not in ('cancelled', 'rejected', 'pending_payment')
     and (p_exclude_order is null or o.id <> p_exclude_order)
     and ((p_customer_id is not null and o.customer_id = p_customer_id)
          or (p_phone is not null and o.customer_phone = p_phone));
$$;

-- Can this offer apply to this order? 'ok' or the reason it cannot.
create or replace function public._promo_status(
  p public.promotions,
  p_branch_id uuid,
  p_order_type text,
  p_eval timestamptz,
  p_tz text,
  p_subtotal numeric,
  p_customer_id uuid,
  p_phone text,
  p_exclude_order uuid
)
returns text
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_w text;
  c public.customers%rowtype;
  v_n int;
  v_min int;
  v_month int;
begin
  if not p.is_active then return 'invalid'; end if;
  v_w := public._window_status(p.starts_at, p.ends_at, p.days_of_week, p.time_from, p.time_to, p_eval, p_tz);
  if v_w <> 'ok' then return v_w; end if;
  if exists (select 1 from public.promotion_branches b where b.promotion_id = p.id)
     and not exists (select 1 from public.promotion_branches b where b.promotion_id = p.id and b.branch_id = p_branch_id) then
    return 'wrong_branch';
  end if;
  if not (p_order_type = any (p.order_types)) then return 'wrong_type'; end if;
  if p_subtotal < p.min_order then return 'min_order'; end if;

  if p.audience <> 'all' then
    if p_customer_id is not null then
      select * into c from public.customers where id = p_customer_id;
    end if;
    if p.audience in ('new_customers', 'returning') then
      if p_customer_id is null and p_phone is null then return 'login_required'; end if;
      v_n := public._prior_orders(p.business_id, p_customer_id, p_phone, p_exclude_order);
      if p.audience = 'new_customers' and v_n > 0 then return 'not_eligible'; end if;
      if p.audience = 'returning' and v_n = 0 then return 'not_eligible'; end if;
    else
      if p_customer_id is null then return 'login_required'; end if;
      if p.audience = 'birthday_month' then
        v_month := extract(month from (p_eval at time zone p_tz))::int;
        if c.birth_month is distinct from v_month then return 'not_eligible'; end if;
      elsif p.audience = 'tier' then
        select t.min_points into v_min from public.loyalty_tiers t where t.id = p.tier_id;
        if v_min is null or c.loyalty_lifetime < v_min then return 'not_eligible'; end if;
      elsif p.audience = 'selected' then
        if not exists (select 1 from public.promotion_customers pc
                        where pc.promotion_id = p.id and pc.customer_id = p_customer_id) then
          return 'not_eligible';
        end if;
      end if;
    end if;
  end if;

  if p.usage_limit is not null then
    select count(*) into v_n from public.promotion_redemptions r
     where r.promotion_id = p.id and r.voided_at is null
       and (p_exclude_order is null or r.order_id <> p_exclude_order);
    if v_n >= p.usage_limit then return 'limit_reached'; end if;
  end if;
  if p.per_customer_limit is not null and (p_customer_id is not null or p_phone is not null) then
    select count(*) into v_n from public.promotion_redemptions r
     where r.promotion_id = p.id and r.voided_at is null
       and (p_exclude_order is null or r.order_id <> p_exclude_order)
       and ((p_customer_id is not null and r.customer_id = p_customer_id)
            or (p_phone is not null and r.phone = p_phone));
    if v_n >= p.per_customer_limit then return 'customer_limit'; end if;
  end if;
  return 'ok';
end;
$$;

-- Picks the offers for an order: the best automatic offer, and the promo code when one
-- was typed. A code that cannot be added to the automatic offer replaces it only when it
-- takes more off.
--   Returns {amount, applied: [{id, name_en, name_bn, code, kind, amount}], code_status}
create or replace function public._apply_offers(
  p_business_id uuid,
  p_branch_id uuid,
  p_order_type text,
  p_lines jsonb,
  p_subtotal numeric,
  p_eval timestamptz,
  p_tz text,
  p_customer_id uuid,
  p_phone text,
  p_code text,
  p_exclude_order uuid,
  p_apply_auto boolean
)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  p public.promotions%rowtype;
  v_auto public.promotions%rowtype;
  v_auto_amt numeric := 0;
  v_code public.promotions%rowtype;
  v_code_amt numeric := 0;
  v_code_in text := nullif(upper(btrim(coalesce(p_code, ''))), '');
  v_status text := null;
  v_amt numeric;
  v_applied jsonb := '[]'::jsonb;
  v_total numeric := 0;
begin
  if p_apply_auto then
    for p in
      select * from public.promotions
       where business_id = p_business_id and code is null and is_active
       order by created_at
    loop
      if public._promo_status(p, p_branch_id, p_order_type, p_eval, p_tz, p_subtotal, p_customer_id, p_phone, p_exclude_order) = 'ok' then
        v_amt := public._promo_amount(p, p_lines);
        if v_amt > v_auto_amt then
          v_auto := p;
          v_auto_amt := v_amt;
        end if;
      end if;
    end loop;
  end if;

  if v_code_in is not null then
    select * into v_code from public.promotions where business_id = p_business_id and code = v_code_in;
    if not found then
      v_status := 'invalid';
    else
      v_status := public._promo_status(v_code, p_branch_id, p_order_type, p_eval, p_tz, p_subtotal, p_customer_id, p_phone, p_exclude_order);
      if v_status = 'ok' then
        v_code_amt := public._promo_amount(v_code, p_lines);
        if v_code_amt <= 0 then
          v_status := 'no_items';
        end if;
      end if;
    end if;
  end if;

  if v_status = 'ok' then
    if v_auto_amt > 0 and not v_code.combinable and v_auto_amt >= v_code_amt then
      v_status := 'better_offer';
      v_code_amt := 0;
    end if;
  end if;

  if v_status = 'ok' and v_code_amt > 0 and not v_code.combinable then
    -- The code replaces the automatic offer.
    v_auto_amt := 0;
  end if;

  if v_auto_amt > 0 then
    v_applied := v_applied || jsonb_build_object(
      'id', v_auto.id, 'name_en', v_auto.name_en, 'name_bn', v_auto.name_bn,
      'code', null, 'kind', v_auto.kind, 'amount', v_auto_amt);
    v_total := v_total + v_auto_amt;
  end if;
  if v_status = 'ok' and v_code_amt > 0 then
    v_applied := v_applied || jsonb_build_object(
      'id', v_code.id, 'name_en', v_code.name_en, 'name_bn', v_code.name_bn,
      'code', v_code.code, 'kind', v_code.kind, 'amount', v_code_amt);
    v_total := v_total + v_code_amt;
  end if;

  return jsonb_build_object('amount', least(v_total, p_subtotal), 'applied', v_applied, 'code_status', v_status);
end;
$$;

-- ----------------------------------------------------------------------------
-- _compute_order: Phase 3 calculation, then combos, offers, discounts and loyalty
--   p_ctx: {promo_code, customer_id, phone, redeem_points, manual: {type, value},
--           exclude_order, apply_auto}
-- ----------------------------------------------------------------------------
alter function public._compute_order(uuid, text, jsonb, uuid, timestamptz, timestamptz)
  rename to _compute_order_slots;

create or replace function public._compute_order(
  p_branch_id uuid,
  p_order_type text,
  p_lines jsonb,
  p_zone_id uuid default null,
  p_scheduled_for timestamptz default null,
  p_now timestamptz default now(),
  p_ctx jsonb default null
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  v_branch public.branches%rowtype;
  v_biz    public.businesses%rowtype;
  v_ctx    jsonb := coalesce(p_ctx, '{}'::jsonb);
  v_eval   timestamptz := coalesce(p_scheduled_for, p_now);
  v        jsonb;
  v_in     jsonb := p_lines;
  v_has_combo boolean := false;
  v_srcmap jsonb := '{}'::jsonb;
  v_meta   jsonb := '{}'::jsonb;
  v_cprice jsonb := '{}'::jsonb;
  v_cextra jsonb := '{}'::jsonb;
  v_xissues jsonb := '[]'::jsonb;
  v_issues jsonb;
  v_blockers jsonb;
  r        record;
  sl       record;
  pk       record;
  c        public.combos%rowtype;
  si       public.combo_slot_items%rowtype;
  v_cid    uuid;
  v_qty    int;
  v_ok     boolean;
  v_n      int;
  v_cnt    int;
  v_rows   jsonb;
  v_rmeta  jsonb;
  v_rextra jsonb;
  v_first  boolean;
  v_pos    int := 0;
  v_idx    int;
  v_status text;
  v_picks  jsonb;
  v_item_line jsonb;
  -- repricing
  v_lines  jsonb := '[]'::jsonb;
  v_seen   jsonb := '{}'::jsonb;
  v_inst   jsonb;
  v_t      numeric;
  v_w      numeric;
  v_acc    numeric;
  v_alloc  numeric;
  v_i      int;
  v_cn     int;
  v_wt     numeric;
  v_sub    numeric;
  v_orig   numeric;
  v_delivery numeric;
  v_zone   public.delivery_zones%rowtype;
  v_min    numeric;
  -- discounts
  gs       public.growth_settings%rowtype;
  cu       public.customers%rowtype;
  v_norm   jsonb;
  v_offers jsonb;
  v_promo  numeric := 0;
  v_manual numeric := 0;
  v_loy    numeric := 0;
  v_after  numeric;
  v_man    jsonb := v_ctx -> 'manual';
  v_man_val numeric;
  v_points int := coalesce((v_ctx ->> 'redeem_points')::int, 0);
  v_points_used int := 0;
  v_max_pts int := 0;
  v_loy_status text := null;
  v_tier public.loyalty_tiers%rowtype;
  v_earn int := 0;
  v_tot    record;
  v_code_status text;
  v_cust   uuid := nullif(v_ctx ->> 'customer_id', '')::uuid;
  v_phone  text := nullif(v_ctx ->> 'phone', '');
begin
  select * into v_branch from public.branches where id = p_branch_id;
  if not found then
    return public._compute_order_slots(p_branch_id, p_order_type, p_lines, p_zone_id, p_scheduled_for, p_now);
  end if;
  select * into v_biz from public.businesses where id = v_branch.business_id;

  -- ---- 1. combos: a combo line becomes its dishes ------------------------------
  if p_lines is not null and jsonb_typeof(p_lines) = 'array' and jsonb_array_length(p_lines) <= 40 then
    select exists (select 1 from jsonb_array_elements(p_lines) e where e ->> 'combo_id' is not null)
      into v_has_combo;
  end if;

  if v_has_combo then
    v_in := '[]'::jsonb;
    for r in select value, ordinality from jsonb_array_elements(p_lines) with ordinality loop
      v_cid := public.safe_uuid(r.value ->> 'combo_id');
      if v_cid is null then
        v_in := v_in || jsonb_build_array(r.value);
        v_srcmap := v_srcmap || jsonb_build_object(v_pos::text, r.ordinality - 1);
        v_pos := v_pos + 1;
        continue;
      end if;

      v_qty := public.safe_int(r.value ->> 'quantity');
      if v_qty is null or v_qty < 1 or v_qty > 99 then
        v_xissues := v_xissues || jsonb_build_object('line', r.ordinality - 1, 'code', 'bad_quantity');
        continue;
      end if;

      select * into c from public.combos where id = v_cid and business_id = v_branch.business_id;
      v_status := 'ok';
      if not found or not c.is_active then
        v_status := 'combo_unavailable';
      elsif exists (select 1 from public.combo_branches b where b.combo_id = c.id)
            and not exists (select 1 from public.combo_branches b where b.combo_id = c.id and b.branch_id = p_branch_id) then
        v_status := 'combo_unavailable';
      elsif not (p_order_type = any (c.order_types)) then
        v_status := 'combo_unavailable';
      elsif public._window_status(c.starts_at, c.ends_at, c.days_of_week, c.time_from, c.time_to, v_eval, v_biz.timezone) <> 'ok' then
        v_status := 'combo_unavailable';
      end if;
      if v_status <> 'ok' then
        v_xissues := v_xissues || jsonb_build_object('line', r.ordinality - 1, 'code', v_status);
        continue;
      end if;

      v_picks := case when jsonb_typeof(r.value -> 'picks') = 'array' then r.value -> 'picks' else '[]'::jsonb end;
      v_ok := true;
      v_rows := '[]'::jsonb;
      v_rextra := '{}'::jsonb;
      v_first := true;

      if exists (select 1 from jsonb_array_elements(v_picks) x
                  where not exists (select 1 from public.combo_slots s
                                     where s.id = public.safe_uuid(x ->> 'slot_id') and s.combo_id = c.id)) then
        v_xissues := v_xissues || jsonb_build_object('line', r.ordinality - 1, 'code', 'combo_choice_invalid');
        continue;
      end if;

      for sl in select * from public.combo_slots where combo_id = c.id order by sort_order, created_at loop
        v_n := 0;
        for pk in select x as value from jsonb_array_elements(v_picks) x
                   where public.safe_uuid(x ->> 'slot_id') = sl.id loop
          select * into si from public.combo_slot_items
           where slot_id = sl.id and item_id = public.safe_uuid(pk.value ->> 'item_id');
          if not found then
            v_xissues := v_xissues || jsonb_build_object('line', r.ordinality - 1, 'code', 'combo_choice_invalid', 'slot_id', sl.id);
            v_ok := false;
            -- it still counts as a pick, so the choice is not also reported as missing
            v_n := v_n + 1;
            continue;
          end if;
          v_n := v_n + 1;
          v_item_line := jsonb_build_object(
            'item_id', si.item_id, 'quantity', si.quantity * v_qty, 'option_ids', to_jsonb(si.option_ids),
            'note', case when v_first then nullif(left(btrim(coalesce(r.value ->> 'note', '')), 300), '') end);
          v_first := false;
          v_rows := v_rows || jsonb_build_array(v_item_line || jsonb_build_object(
            '_slot', sl.id, '_slot_item', si.id, '_extra', si.extra_price));
        end loop;

        if v_n = 0 and sl.min_select >= 1 then
          select count(*) into v_cnt from public.combo_slot_items where slot_id = sl.id;
          if v_cnt = 1 and sl.min_select = 1 then
            select * into si from public.combo_slot_items where slot_id = sl.id;
            v_n := 1;
            v_item_line := jsonb_build_object(
              'item_id', si.item_id, 'quantity', si.quantity * v_qty, 'option_ids', to_jsonb(si.option_ids),
              'note', case when v_first then nullif(left(btrim(coalesce(r.value ->> 'note', '')), 300), '') end);
            v_first := false;
            v_rows := v_rows || jsonb_build_array(v_item_line || jsonb_build_object(
              '_slot', sl.id, '_slot_item', si.id, '_extra', si.extra_price));
          else
            v_xissues := v_xissues || jsonb_build_object('line', r.ordinality - 1, 'code', 'combo_choice_required', 'slot_id', sl.id);
            v_ok := false;
          end if;
        elsif v_n < sl.min_select then
          v_xissues := v_xissues || jsonb_build_object('line', r.ordinality - 1, 'code', 'combo_choice_required', 'slot_id', sl.id);
          v_ok := false;
        elsif v_n > sl.max_select then
          v_xissues := v_xissues || jsonb_build_object('line', r.ordinality - 1, 'code', 'combo_choice_too_many', 'slot_id', sl.id);
          v_ok := false;
        end if;
      end loop;

      if not v_ok then
        continue;
      end if;
      if jsonb_array_length(v_rows) = 0 then
        v_xissues := v_xissues || jsonb_build_object('line', r.ordinality - 1, 'code', 'combo_unavailable');
        continue;
      end if;

      v_cprice := v_cprice || jsonb_build_object((r.ordinality - 1)::text, c.price);
      for pk in select value as line from jsonb_array_elements(v_rows) loop
        v_in := v_in || jsonb_build_array(jsonb_build_object(
          'item_id', pk.line -> 'item_id', 'quantity', pk.line -> 'quantity',
          'option_ids', pk.line -> 'option_ids', 'note', pk.line -> 'note'));
        v_srcmap := v_srcmap || jsonb_build_object(v_pos::text, r.ordinality - 1);
        v_meta := v_meta || jsonb_build_object(v_pos::text, jsonb_build_object(
          'combo_id', c.id, 'instance', r.ordinality - 1, 'name_en', c.name_en, 'name_bn', c.name_bn,
          'quantity', v_qty, 'slot_id', pk.line -> '_slot', 'slot_item_id', pk.line -> '_slot_item'));
        v_cextra := v_cextra || jsonb_build_object(v_pos::text, pk.line -> '_extra');
        v_pos := v_pos + 1;
      end loop;
    end loop;
  end if;

  v := public._compute_order_slots(p_branch_id, p_order_type, v_in, p_zone_id, p_scheduled_for, p_now);
  v_issues := coalesce(v -> 'issues', '[]'::jsonb);
  v_blockers := coalesce(v -> 'blockers', '[]'::jsonb);

  -- ---- 2. combos: price them, then put the problems back on the cart lines ------
  if v_has_combo then
    -- Problems found by the base calculation, put on the line the customer sees.
    select coalesce(jsonb_agg(
             case when v_meta ? (i ->> 'line')
                  then jsonb_build_object('line', (v_srcmap ->> (i ->> 'line'))::int,
                                          'code', 'combo_item_unavailable', 'detail', i ->> 'code')
                  else i || jsonb_build_object('line', (v_srcmap ->> (i ->> 'line'))::int) end), '[]'::jsonb)
      into v_issues
      from jsonb_array_elements(v_issues) i;
    v_issues := v_issues || v_xissues;
    if jsonb_array_length(v_in) = 0 and jsonb_array_length(v_xissues) > 0 then
      select coalesce(jsonb_agg(b), '[]'::jsonb) into v_blockers
        from jsonb_array_elements(v_blockers) b where (b #>> '{}') <> 'empty_cart';
    end if;

    for r in select value from jsonb_array_elements(coalesce(v -> 'lines', '[]'::jsonb)) loop
      v_idx := (r.value ->> 'index')::int;
      v_pos := (v_srcmap ->> v_idx::text)::int;
      if not (v_meta ? v_idx::text) then
        v_lines := v_lines || jsonb_build_array(r.value || jsonb_build_object('index', v_pos));
      elsif not (v_seen ? v_pos::text) then
        v_seen := v_seen || jsonb_build_object(v_pos::text, true);
        select coalesce(jsonb_agg(l.value order by (l.value ->> 'index')::int), '[]'::jsonb)
          into v_inst
          from jsonb_array_elements(v -> 'lines') l
         where (v_srcmap ->> (l.value ->> 'index'))::int = v_pos and v_meta ? (l.value ->> 'index');
        v_cn := jsonb_array_length(v_inst);
        v_qty := ((v_meta -> v_idx::text) ->> 'quantity')::int;
        v_t := (v_cprice ->> v_pos::text)::numeric;
        select v_t + coalesce(sum((v_cextra ->> (l.value ->> 'index'))::numeric), 0), coalesce(sum((l.value ->> 'line_total')::numeric), 0)
          into v_t, v_w
          from jsonb_array_elements(v_inst) l;
        v_t := round(v_t * v_qty, 2);
        v_acc := 0;
        v_i := 0;
        for sl in select value from jsonb_array_elements(v_inst) loop
          v_i := v_i + 1;
          v_wt := case when v_w = 0 then 1 else (sl.value ->> 'line_total')::numeric end;
          if v_i = v_cn then
            v_alloc := v_t - v_acc;
          else
            v_alloc := round(v_t * v_wt / case when v_w = 0 then v_cn else v_w end, 2);
          end if;
          v_acc := v_acc + v_alloc;
          v_lines := v_lines || jsonb_build_array(sl.value || jsonb_build_object(
            'index', v_pos,
            'unit_price', round(v_alloc / (sl.value ->> 'quantity')::int, 2),
            'line_total', v_alloc,
            'combo', v_meta -> (sl.value ->> 'index')));
        end loop;
      end if;
    end loop;

    select coalesce(sum((l ->> 'line_total')::numeric), 0), coalesce(sum((l ->> 'original_line_total')::numeric), 0)
      into v_sub, v_orig
      from jsonb_array_elements(v_lines) l;
    v := v || jsonb_build_object('lines', v_lines, 'subtotal', v_sub, 'item_savings', greatest(v_orig - v_sub, 0));

    -- Delivery that is free over an amount, and the minimum order, follow the real subtotal.
    if p_order_type = 'delivery' and jsonb_typeof(v -> 'zone') = 'object' then
      select * into v_zone from public.delivery_zones where id = (v #>> '{zone,id}')::uuid;
      if found then
        v := v || jsonb_build_object('delivery_charge',
          case when v_zone.free_delivery_over is not null and v_sub >= v_zone.free_delivery_over then 0 else v_zone.charge end);
      end if;
    end if;
    select coalesce(jsonb_agg(b), '[]'::jsonb) into v_blockers
      from jsonb_array_elements(v_blockers) b where (b #>> '{}') <> 'min_order';
    v_min := coalesce((v ->> 'min_order')::numeric, 0);
    if v_sub < v_min and jsonb_array_length(v_lines) > 0 then
      v_blockers := v_blockers || to_jsonb('min_order'::text);
    end if;
  end if;

  v_sub := coalesce((v ->> 'subtotal')::numeric, 0);

  -- ---- 3. offers, manual discount, loyalty --------------------------------------
  select * into gs from public.growth_settings where business_id = v_branch.business_id;
  v_code_status := null;
  if jsonb_array_length(coalesce(v -> 'lines', '[]'::jsonb)) > 0 and v_sub > 0 then
    select coalesce(jsonb_agg(jsonb_build_object(
             'item_id', l ->> 'item_id', 'category_id', mi.category_id,
             'quantity', l -> 'quantity', 'unit_price', l -> 'unit_price', 'line_total', l -> 'line_total',
             'combo', (l -> 'combo') is not null)), '[]'::jsonb)
      into v_norm
      from jsonb_array_elements(v -> 'lines') l
      left join public.menu_items mi on mi.id = (l ->> 'item_id')::uuid;

    v_offers := public._apply_offers(
      v_branch.business_id, p_branch_id, p_order_type, v_norm, v_sub, v_eval, v_biz.timezone,
      v_cust, v_phone, v_ctx ->> 'promo_code', nullif(v_ctx ->> 'exclude_order', '')::uuid,
      coalesce((v_ctx ->> 'apply_auto')::boolean, true));
    v_promo := (v_offers ->> 'amount')::numeric;
    v_code_status := v_offers ->> 'code_status';

    -- Manual discount by staff (the caller checks the permission)
    if jsonb_typeof(v_man) = 'object' then
      v_man_val := coalesce((v_man ->> 'value')::numeric, 0);
      if v_man_val > 0 then
        v_manual := case when v_man ->> 'type' = 'percent'
                         then round((v_sub - v_promo) * least(v_man_val, 100) / 100, 2)
                         else v_man_val end;
        v_manual := least(v_manual, greatest(v_sub - v_promo, 0));
      end if;
    end if;
  else
    v_offers := jsonb_build_object('amount', 0, 'applied', '[]'::jsonb, 'code_status',
      case when nullif(btrim(coalesce(v_ctx ->> 'promo_code', '')), '') is not null then 'no_items' end);
    v_code_status := v_offers ->> 'code_status';
  end if;
  v_after := greatest(v_sub - v_promo - v_manual, 0);

  -- Loyalty: points the signed in customer spends on this order
  if v_cust is not null then
    select * into cu from public.customers where id = v_cust;
  end if;
  if coalesce(gs.loyalty_enabled, false) and cu.id is not null then
    v_max_pts := greatest(least(
      cu.loyalty_balance,
      floor(v_after * gs.max_redeem_percent / 100.0 / gs.redeem_value)::int), 0);
    if v_max_pts < gs.min_redeem_points then
      v_max_pts := 0;
    end if;
    if v_points > 0 then
      if v_points > cu.loyalty_balance then v_loy_status := 'not_enough_points';
      elsif v_points < gs.min_redeem_points then v_loy_status := 'below_minimum';
      elsif v_points > v_max_pts then v_loy_status := 'too_many_points';
      else
        v_loy_status := 'ok';
        v_points_used := v_points;
      end if;
    end if;
    v_tier := public._loyalty_tier(v_branch.business_id, cu.loyalty_lifetime);
  elsif v_points > 0 then
    v_loy_status := case when v_cust is null or cu.id is null then 'login_required' else 'disabled' end;
  end if;

  v_loy := round(v_points_used * coalesce(gs.redeem_value, 1), 2);
  v_after := greatest(v_sub - v_promo - v_manual - v_loy, 0);
  if coalesce(gs.loyalty_enabled, false) and cu.id is not null then
    v_earn := floor(floor(v_after / gs.earn_per) * gs.earn_points * coalesce(v_tier.earn_multiplier, 1))::int;
  end if;

  select * into v_tot
    from public._order_totals(
      v_sub, v_promo + v_manual + v_loy,
      coalesce((v ->> 'service_rate')::numeric, 0), coalesce((v ->> 'tax_rate')::numeric, 0),
      v ->> 'tax_mode', coalesce((v ->> 'delivery_charge')::numeric, 0));

  if v_code_status is not null and v_code_status not in ('ok', 'better_offer') then
    v_blockers := v_blockers || to_jsonb('promo_invalid'::text);
  end if;
  if v_loy_status is not null and v_loy_status <> 'ok' then
    v_blockers := v_blockers || to_jsonb('points_invalid'::text);
  end if;

  return v || jsonb_build_object(
    'blockers', v_blockers,
    'issues', v_issues,
    'ok', jsonb_array_length(v_blockers) = 0 and jsonb_array_length(v_issues) = 0,
    'discount_total', v_promo + v_manual + v_loy,
    'promo_discount', v_promo,
    'manual_discount', v_manual,
    'loyalty_discount', v_loy,
    'promotions', coalesce(v_offers -> 'applied', '[]'::jsonb),
    'code_status', v_code_status,
    'service_charge', v_tot.service_charge,
    'tax_total', v_tot.tax_total,
    'total', v_tot.total,
    'loyalty', case
      when coalesce(gs.loyalty_enabled, false) then jsonb_build_object(
        'enabled', true,
        'signed_in', cu.id is not null,
        'balance', coalesce(cu.loyalty_balance, 0),
        'lifetime', coalesce(cu.loyalty_lifetime, 0),
        'tier_name_en', v_tier.name_en, 'tier_name_bn', v_tier.name_bn,
        'multiplier', coalesce(v_tier.earn_multiplier, 1),
        'redeem_value', gs.redeem_value,
        'min_points', gs.min_redeem_points,
        'max_points', v_max_pts,
        'points_used', v_points_used,
        'discount', v_loy,
        'earn_estimate', v_earn,
        'status', v_loy_status)
      else jsonb_build_object('enabled', false) end);
end;
$$;

-- ----------------------------------------------------------------------------
-- Staff quote: the same calculation, without the checks that protect a guest
-- ----------------------------------------------------------------------------
drop function public._staff_quote(uuid, text, jsonb, uuid, timestamptz);

create or replace function public._staff_quote(
  p_branch_id uuid,
  p_order_type text,
  p_lines jsonb,
  p_zone_id uuid default null,
  p_scheduled_for timestamptz default null,
  p_ctx jsonb default null
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  v_q jsonb := public._compute_order(p_branch_id, p_order_type, p_lines, p_zone_id, p_scheduled_for, now(), p_ctx);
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

-- Saves the lines of a quote on an order.
create or replace function public._insert_order_lines(
  p_order_id uuid,
  p_business_id uuid,
  p_lines jsonb,
  p_start int,
  p_addition boolean
)
returns int
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  v_line jsonb;
  v_n int := p_start;
begin
  for v_line in select value from jsonb_array_elements(p_lines) loop
    v_n := v_n + 1;
    insert into public.order_items (
      order_id, business_id, line_no, item_id, name_en, name_bn, quantity,
      unit_price, original_unit_price, line_total, options, note, prep_time_min, is_addition, combo
    ) values (
      p_order_id, p_business_id, v_n, (v_line ->> 'item_id')::uuid, v_line ->> 'name_en', v_line ->> 'name_bn',
      (v_line ->> 'quantity')::int, (v_line ->> 'unit_price')::numeric, (v_line ->> 'original_unit_price')::numeric,
      (v_line ->> 'line_total')::numeric, coalesce(v_line -> 'options', '[]'::jsonb), v_line ->> 'note',
      nullif(v_line ->> 'prep_time_min', '')::int, p_addition, v_line -> 'combo'
    );
  end loop;
  return v_n;
end;
$$;

-- Records the offers an order used.
create or replace function public._record_redemptions(p_order_id uuid, p_quote jsonb)
returns void
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  o public.orders%rowtype;
  v_p jsonb;
begin
  select * into o from public.orders where id = p_order_id;
  for v_p in select value from jsonb_array_elements(coalesce(p_quote -> 'promotions', '[]'::jsonb)) loop
    insert into public.promotion_redemptions (promotion_id, business_id, order_id, customer_id, phone, amount)
    values ((v_p ->> 'id')::uuid, o.business_id, o.id, o.customer_id, o.customer_phone, (v_p ->> 'amount')::numeric)
    on conflict (promotion_id, order_id) do nothing;
  end loop;
end;
$$;

-- The name and code shown on the order for the offers it used.
create or replace function public._promo_label(p_quote jsonb)
returns text
language sql
immutable
as $$
  select nullif(string_agg(coalesce(nullif(p ->> 'name_en', ''), p ->> 'name_bn'), ' + '), '')
    from jsonb_array_elements(coalesce(p_quote -> 'promotions', '[]'::jsonb)) p;
$$;

-- ----------------------------------------------------------------------------
-- Public: quote (new inputs: promo code, sign in token, points, phone)
-- ----------------------------------------------------------------------------
drop function public.quote_order(uuid, text, jsonb, uuid, timestamptz);

create or replace function public.quote_order(
  p_branch_id uuid,
  p_order_type text,
  p_lines jsonb,
  p_zone_id uuid default null,
  p_scheduled_for timestamptz default null,
  p_promo_code text default null,
  p_customer_token text default null,
  p_redeem_points int default 0,
  p_phone text default null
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
  return public._compute_order(
    p_branch_id, p_order_type, p_lines, p_zone_id, p_scheduled_for, now(),
    jsonb_build_object(
      'promo_code', p_promo_code,
      'customer_id', public._customer_from_token(v_business, p_customer_token),
      'phone', public.normalize_bd_phone(p_phone),
      'redeem_points', greatest(coalesce(p_redeem_points, 0), 0)));
end;
$$;

-- ----------------------------------------------------------------------------
-- Public: place an order (adds promo code, sign in token and points)
-- ----------------------------------------------------------------------------
drop function public.place_order(uuid, text, jsonb, text, text, text, text, text, uuid, text, text, text, text, text, timestamptz, text, text, uuid);

create or replace function public.place_order(
  p_branch_id uuid,
  p_order_type text,
  p_lines jsonb,
  p_customer_name text default null,
  p_customer_phone text default null,
  p_customer_email text default null,
  p_qr_token text default null,
  p_note text default null,
  p_zone_id uuid default null,
  p_district text default null,
  p_thana text default null,
  p_area text default null,
  p_address text default null,
  p_delivery_instructions text default null,
  p_scheduled_for timestamptz default null,
  p_payment_method text default 'cash',
  p_language text default 'bn',
  p_client_request_id uuid default null,
  p_promo_code text default null,
  p_customer_token text default null,
  p_redeem_points int default 0
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  v_branch  public.branches%rowtype;
  v_set     public.order_settings%rowtype;
  v_quote   jsonb;
  v_blockers jsonb := '[]'::jsonb;
  v_name    text := nullif(left(btrim(coalesce(p_customer_name, '')), 120), '');
  v_phone   text := public.normalize_bd_phone(p_customer_phone);
  v_email   text := nullif(left(btrim(coalesce(p_customer_email, '')), 160), '');
  v_note    text := nullif(left(btrim(coalesce(p_note, '')), 500), '');
  v_qr      public.qr_codes%rowtype;
  v_table   public.restaurant_tables%rowtype;
  v_existing public.orders%rowtype;
  v_zone_name text;
  v_order   public.orders%rowtype;
  v_status  text;
  v_recent  int;
  v_eta     int;
  v_district text := nullif(left(btrim(coalesce(p_district, '')), 80), '');
  v_thana    text := nullif(left(btrim(coalesce(p_thana, '')), 80), '');
  v_area     text := nullif(left(btrim(coalesce(p_area, '')), 120), '');
  v_address  text := nullif(left(btrim(coalesce(p_address, '')), 300), '');
  v_instr    text := nullif(left(btrim(coalesce(p_delivery_instructions, '')), 300), '');
  v_cust     uuid;
  v_points   int := greatest(coalesce(p_redeem_points, 0), 0);
  v_promo    jsonb;
  v_pr       public.promotions%rowtype;
  v_code     text;
begin
  select * into v_branch from public.branches where id = p_branch_id;
  if not found then
    return jsonb_build_object('ok', false, 'blockers', jsonb_build_array('branch_not_found'), 'issues', '[]'::jsonb);
  end if;

  -- The same request sent twice returns the first order.
  if p_client_request_id is not null then
    select * into v_existing from public.orders
     where branch_id = p_branch_id and client_request_id = p_client_request_id;
    if found then
      return jsonb_build_object('ok', true, 'duplicate', true, 'order', jsonb_build_object(
        'id', v_existing.id, 'public_token', v_existing.public_token, 'order_no', v_existing.order_no,
        'status', v_existing.status, 'payment_status', v_existing.payment_status,
        'payment_method', v_existing.payment_method, 'total', v_existing.total, 'currency', v_existing.currency));
    end if;
  end if;

  select * into v_set from public.order_settings where branch_id = p_branch_id;
  v_cust := public._customer_from_token(v_branch.business_id, p_customer_token);

  -- Dine-in is tied to a table QR code that is still active.
  if p_order_type = 'dine_in' then
    if p_qr_token is null then
      v_blockers := v_blockers || to_jsonb('table_required'::text);
    else
      select * into v_qr from public.qr_codes
       where token = btrim(p_qr_token) and is_active and kind = 'table' and branch_id = p_branch_id;
      if not found then
        v_blockers := v_blockers || to_jsonb('table_invalid'::text);
      else
        select * into v_table from public.restaurant_tables where id = v_qr.table_id and is_active;
        if not found then
          v_blockers := v_blockers || to_jsonb('table_invalid'::text);
        end if;
      end if;
    end if;
  elsif p_qr_token is not null then
    select * into v_qr from public.qr_codes
     where token = btrim(p_qr_token) and is_active and branch_id = p_branch_id;
  end if;

  v_quote := public._compute_order(
    p_branch_id, p_order_type, p_lines, p_zone_id, p_scheduled_for, now(),
    jsonb_build_object('promo_code', p_promo_code, 'customer_id', v_cust, 'phone', v_phone, 'redeem_points', v_points));
  select * into v_set from public.order_settings where branch_id = p_branch_id;
  v_blockers := v_blockers || coalesce(v_quote -> 'blockers', '[]'::jsonb);

  -- Customer details
  if p_order_type in ('takeaway', 'delivery') then
    if v_name is null then v_blockers := v_blockers || to_jsonb('name_required'::text); end if;
    if p_customer_phone is null or btrim(p_customer_phone) = '' then
      v_blockers := v_blockers || to_jsonb('phone_required'::text);
    elsif v_phone is null then
      v_blockers := v_blockers || to_jsonb('phone_invalid'::text);
    end if;
  elsif p_order_type = 'dine_in' then
    if v_set.require_name_dine_in and v_name is null then
      v_blockers := v_blockers || to_jsonb('name_required'::text);
    end if;
    if p_customer_phone is not null and btrim(p_customer_phone) <> '' and v_phone is null then
      v_blockers := v_blockers || to_jsonb('phone_invalid'::text);
    elsif v_set.require_phone_dine_in and v_phone is null then
      v_blockers := v_blockers || to_jsonb('phone_required'::text);
    end if;
  end if;
  if p_order_type = 'delivery' and v_address is null then
    v_blockers := v_blockers || to_jsonb('address_required'::text);
  end if;
  if v_email is not null and v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
    v_email := null;
  end if;

  -- Payment choice
  if p_payment_method not in ('cash', 'online') then
    v_blockers := v_blockers || to_jsonb('payment_invalid'::text);
  elsif p_payment_method = 'cash' and not coalesce((v_quote #>> '{payment,cash}')::boolean, false) then
    v_blockers := v_blockers || to_jsonb(case when coalesce((v_quote #>> '{payment,online_required}')::boolean, false)
                                              then 'online_required' else 'payment_invalid' end);
  elsif p_payment_method = 'online' and not coalesce((v_quote #>> '{payment,online}')::boolean, false) then
    v_blockers := v_blockers || to_jsonb('online_unavailable'::text);
  end if;

  -- Simple abuse guard: too many orders from one phone or one table in ten minutes.
  select count(*) into v_recent from public.orders o
   where o.branch_id = p_branch_id
     and o.placed_at > now() - interval '10 minutes'
     and ((v_phone is not null and o.customer_phone = v_phone)
          or (v_table.id is not null and o.table_id = v_table.id));
  if v_recent >= 8 then
    v_blockers := v_blockers || to_jsonb('too_many_orders'::text);
  end if;

  if jsonb_array_length(v_blockers) > 0 or jsonb_array_length(coalesce(v_quote -> 'issues', '[]'::jsonb)) > 0 then
    return jsonb_build_object('ok', false, 'blockers', (select coalesce(jsonb_agg(distinct b), '[]'::jsonb) from jsonb_array_elements(v_blockers) b),
                              'issues', coalesce(v_quote -> 'issues', '[]'::jsonb), 'quote', v_quote);
  end if;

  -- Offers with limits are checked again while holding them, so two orders cannot both
  -- take the last use.
  for v_promo in select value from jsonb_array_elements(coalesce(v_quote -> 'promotions', '[]'::jsonb)) loop
    select * into v_pr from public.promotions where id = (v_promo ->> 'id')::uuid for update;
    if public._promo_status(v_pr, p_branch_id, p_order_type, coalesce(p_scheduled_for, now()),
                            (select timezone from public.businesses where id = v_branch.business_id),
                            (v_quote ->> 'subtotal')::numeric, v_cust, v_phone, null) <> 'ok' then
      return jsonb_build_object('ok', false, 'blockers', jsonb_build_array('promo_invalid'),
                                'issues', '[]'::jsonb, 'quote', v_quote);
    end if;
  end loop;

  v_status := case
    when p_payment_method = 'online' then 'pending_payment'
    when v_set.acceptance_mode = 'auto' then 'confirmed'
    else 'new' end;
  v_zone_name := coalesce(nullif(v_quote #>> '{zone,name_en}', ''), v_quote #>> '{zone,name_bn}');
  v_eta := coalesce((v_quote ->> 'eta_min')::int, v_set.prep_time_min);
  select p ->> 'code' into v_code
    from jsonb_array_elements(coalesce(v_quote -> 'promotions', '[]'::jsonb)) p
   where p ->> 'code' is not null limit 1;

  insert into public.orders (
    business_id, branch_id, order_no, order_type, source, status,
    qr_code_id, table_id, table_name,
    customer_name, customer_phone, customer_email, language, note,
    delivery_zone_id, delivery_zone_name, delivery_provider,
    delivery_district, delivery_thana, delivery_area, delivery_address, delivery_instructions,
    scheduled_for, estimated_ready_at,
    currency, subtotal, item_savings, discount_total, service_rate, service_charge,
    tax_label, tax_rate, tax_mode, tax_total, delivery_charge, total,
    payment_method, payment_status, client_request_id, confirmed_at,
    customer_id, promotion_id, promo_code, promo_label, promo_discount, loyalty_discount,
    manual_discount, loyalty_points_redeemed
  ) values (
    v_branch.business_id, p_branch_id, public.next_order_no(p_branch_id), p_order_type, 'customer', v_status,
    v_qr.id, v_table.id, v_table.name,
    v_name, v_phone, v_email, case when p_language = 'en' then 'en' else 'bn' end, v_note,
    nullif(v_quote #>> '{zone,id}', '')::uuid, v_zone_name,
    case when p_order_type = 'delivery' then v_set.delivery_provider else null end,
    v_district, v_thana, v_area, v_address, v_instr,
    p_scheduled_for, coalesce(p_scheduled_for, now() + make_interval(mins => v_eta)),
    v_quote ->> 'currency', (v_quote ->> 'subtotal')::numeric, (v_quote ->> 'item_savings')::numeric,
    (v_quote ->> 'discount_total')::numeric,
    (v_quote ->> 'service_rate')::numeric, (v_quote ->> 'service_charge')::numeric,
    v_quote ->> 'tax_label', (v_quote ->> 'tax_rate')::numeric, v_quote ->> 'tax_mode',
    (v_quote ->> 'tax_total')::numeric, (v_quote ->> 'delivery_charge')::numeric, (v_quote ->> 'total')::numeric,
    p_payment_method, 'unpaid', p_client_request_id,
    case when v_status = 'confirmed' then now() else null end,
    v_cust, nullif(v_quote #>> '{promotions,0,id}', '')::uuid, v_code, public._promo_label(v_quote),
    (v_quote ->> 'promo_discount')::numeric, (v_quote ->> 'loyalty_discount')::numeric,
    0, coalesce((v_quote #>> '{loyalty,points_used}')::int, 0)
  ) returning * into v_order;

  perform public._insert_order_lines(v_order.id, v_order.business_id, v_quote -> 'lines', 0, false);
  perform public._record_redemptions(v_order.id, v_quote);
  if v_order.loyalty_points_redeemed > 0 and v_order.customer_id is not null then
    perform public._loyalty_post(v_order.customer_id, 'redeem', -v_order.loyalty_points_redeemed, v_order.id,
      'Used on order #' || v_order.order_no, 'redeem:' || v_order.id);
  end if;

  perform public._add_order_event(v_order.id, v_order.business_id, 'placed', null, v_status, 'customer', null,
    case when v_status = 'pending_payment' then 'Order placed, waiting for online payment'
         else 'Order placed' end,
    jsonb_build_object('order_type', p_order_type, 'payment_method', p_payment_method));
  if v_status = 'confirmed' then
    perform public._add_order_event(v_order.id, v_order.business_id, 'status', 'new', 'confirmed', 'system', null,
      'Accepted automatically', '{}'::jsonb);
  end if;

  return jsonb_build_object('ok', true, 'duplicate', false, 'order', jsonb_build_object(
    'id', v_order.id, 'public_token', v_order.public_token, 'order_no', v_order.order_no,
    'status', v_order.status, 'payment_status', v_order.payment_status,
    'payment_method', v_order.payment_method, 'total', v_order.total, 'currency', v_order.currency));
end;
$$;

-- ----------------------------------------------------------------------------
-- Staff: quote and take orders with offers and a manual discount
-- ----------------------------------------------------------------------------

-- The customer record of a phone number, if the restaurant has one.
create or replace function public._customer_by_phone(p_business_id uuid, p_phone text)
returns uuid
language sql
stable
security definer
set search_path = public
as $$
  select c.id from public.customers c where c.business_id = p_business_id and c.phone = p_phone limit 1;
$$;

drop function public.quote_staff_order(uuid, text, jsonb, uuid, timestamptz);

create or replace function public.quote_staff_order(
  p_branch_id uuid,
  p_order_type text,
  p_lines jsonb,
  p_zone_id uuid default null,
  p_scheduled_for timestamptz default null,
  p_customer_phone text default null,
  p_promo_code text default null,
  p_manual_type text default null,
  p_manual_value numeric default null
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  v_business uuid := public.business_of_branch(p_branch_id);
  v_phone text := public.normalize_bd_phone(p_customer_phone);
begin
  if v_business is null or auth.uid() is null or not public.can_create_orders(v_business)
     or not public.can_access_branch(p_branch_id) then
    raise exception 'You do not have permission to take orders';
  end if;
  if coalesce(p_manual_value, 0) > 0 and not public.member_has_permission(v_business, 'discount.approve') then
    raise exception 'You do not have permission to give discounts';
  end if;
  return public._staff_quote(p_branch_id, p_order_type, p_lines, p_zone_id, p_scheduled_for,
    jsonb_build_object(
      'promo_code', p_promo_code,
      'phone', v_phone,
      'customer_id', case when v_phone is null then null else public._customer_by_phone(v_business, v_phone) end,
      'manual', case when coalesce(p_manual_value, 0) > 0
                     then jsonb_build_object('type', coalesce(p_manual_type, 'fixed'), 'value', p_manual_value) end));
end;
$$;

drop function public.create_staff_order(uuid, text, jsonb, uuid, int, text, text, text, uuid, text, text, text, text, text, timestamptz, boolean, uuid, uuid);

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
  p_client_request_id uuid default null,
  p_promo_code text default null,
  p_manual_type text default null,
  p_manual_value numeric default null,
  p_manual_reason text default null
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
  v_reason text := nullif(left(btrim(coalesce(p_manual_reason, '')), 200), '');
  v_zone_name text;
  v_eta int;
  v_code text;
  v_cust uuid;
begin
  if v_business is null or auth.uid() is null or not public.can_create_orders(v_business)
     or not public.can_access_branch(p_branch_id) then
    raise exception 'You do not have permission to take orders';
  end if;
  if coalesce(p_manual_value, 0) > 0 and not public.member_has_permission(v_business, 'discount.approve') then
    raise exception 'You do not have permission to give discounts';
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

  v_cust := case when v_phone is null then null else public._customer_by_phone(v_business, v_phone) end;
  v_quote := public._staff_quote(p_branch_id, p_order_type, p_lines, p_zone_id, p_scheduled_for,
    jsonb_build_object(
      'promo_code', p_promo_code, 'phone', v_phone, 'customer_id', v_cust,
      'manual', case when coalesce(p_manual_value, 0) > 0
                     then jsonb_build_object('type', coalesce(p_manual_type, 'fixed'), 'value', p_manual_value) end));
  v_blockers := v_blockers || coalesce(v_quote -> 'blockers', '[]'::jsonb);

  if coalesce((v_quote ->> 'manual_discount')::numeric, 0) > 0 and v_reason is null then
    v_blockers := v_blockers || to_jsonb('discount_reason_required'::text);
  end if;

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
  select p ->> 'code' into v_code
    from jsonb_array_elements(coalesce(v_quote -> 'promotions', '[]'::jsonb)) p
   where p ->> 'code' is not null limit 1;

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
    priority, assigned_to, created_by, accepted_by,
    customer_id, promotion_id, promo_code, promo_label, promo_discount, loyalty_discount,
    manual_discount, manual_discount_reason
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
    v_quote ->> 'currency', (v_quote ->> 'subtotal')::numeric, (v_quote ->> 'item_savings')::numeric,
    (v_quote ->> 'discount_total')::numeric,
    (v_quote ->> 'service_rate')::numeric, (v_quote ->> 'service_charge')::numeric,
    v_quote ->> 'tax_label', (v_quote ->> 'tax_rate')::numeric, v_quote ->> 'tax_mode',
    (v_quote ->> 'tax_total')::numeric, (v_quote ->> 'delivery_charge')::numeric, (v_quote ->> 'total')::numeric,
    'cash', 'unpaid', p_client_request_id, now(),
    coalesce(p_priority, false), p_assigned_to, auth.uid(), auth.uid(),
    v_cust, nullif(v_quote #>> '{promotions,0,id}', '')::uuid, v_code, public._promo_label(v_quote),
    (v_quote ->> 'promo_discount')::numeric, 0,
    (v_quote ->> 'manual_discount')::numeric, case when (v_quote ->> 'manual_discount')::numeric > 0 then v_reason end
  ) returning * into v_order;

  perform public._insert_order_lines(v_order.id, v_order.business_id, v_quote -> 'lines', 0, false);
  perform public._record_redemptions(v_order.id, v_quote);

  if v_order.session_id is not null and p_guests is not null then
    update public.table_sessions set guests = coalesce(guests, p_guests) where id = v_order.session_id;
  end if;

  perform public._add_order_event(v_order.id, v_order.business_id, 'placed', null, 'confirmed', 'staff', auth.uid(),
    'Order taken by staff', jsonb_build_object('order_type', p_order_type, 'source', 'staff'));
  if v_order.manual_discount > 0 then
    perform public._add_order_event(v_order.id, v_order.business_id, 'discount', null, null, 'staff', auth.uid(),
      'Discount given: ' || v_reason,
      jsonb_build_object('amount', v_order.manual_discount, 'reason', v_reason));
    perform public._log_activity(v_business, p_branch_id, 'order.discount', 'order', v_order.id,
      'Gave a discount of ' || v_order.manual_discount || ' on order #' || v_order.order_no,
      jsonb_build_object('amount', v_order.manual_discount, 'reason', v_reason));
  end if;

  return jsonb_build_object('ok', true, 'duplicate', false, 'order', jsonb_build_object(
    'id', v_order.id, 'order_no', v_order.order_no, 'status', v_order.status,
    'total', v_order.total, 'currency', v_order.currency, 'session_id', v_order.session_id));
end;
$$;

-- Add dishes to an order the kitchen has not finished. The discount of the order is
-- worked out again by the trigger below.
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
  v_after numeric;
begin
  select * into o from public.orders where id = p_order_id for update;
  if not found or auth.uid() is null or not public.can_create_orders(o.business_id)
     or not public.can_access_branch(o.branch_id) then
    raise exception 'Order not found';
  end if;
  if o.status not in ('new', 'confirmed', 'preparing') then
    raise exception 'This order is already % . Take a new order for the same table instead', replace(o.status, '_', ' ');
  end if;

  v_quote := public._staff_quote(o.branch_id, o.order_type, p_lines, o.delivery_zone_id, null,
    jsonb_build_object('apply_auto', false));
  if jsonb_array_length(coalesce(v_quote -> 'blockers', '[]'::jsonb)) > 0 then
    raise exception 'Choose at least one dish to add';
  end if;
  if jsonb_array_length(coalesce(v_quote -> 'issues', '[]'::jsonb)) > 0 then
    raise exception 'One of the dishes cannot be added right now. It may be sold out';
  end if;

  select coalesce(max(line_no), 0) into v_n from public.order_items where order_id = o.id;
  perform public._insert_order_lines(o.id, o.business_id, v_quote -> 'lines', v_n, true);
  for v_line in select value from jsonb_array_elements(v_quote -> 'lines') loop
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
  select total into v_after from public.orders where id = o.id;

  perform public._refresh_order_payment(o.id);
  perform public._add_order_event(o.id, o.business_id, 'item', null, null, 'staff', auth.uid(),
    coalesce(nullif(left(btrim(coalesce(p_note, '')), 200), ''), 'Items added'),
    jsonb_build_object('added', v_added, 'total_before', o.total, 'total_after', v_after));
  return public._order_view(o.id, true);
end;
$$;

-- ----------------------------------------------------------------------------
-- Triggers on orders
-- ----------------------------------------------------------------------------

-- Every order with a phone number belongs to a customer record of the business.
create or replace function public._orders_link_customer()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_id uuid;
begin
  if new.customer_id is null and new.customer_phone ~ '^01[3-9][0-9]{8}$' then
    insert into public.customers (business_id, phone, name, language)
    values (new.business_id, new.customer_phone, new.customer_name, coalesce(new.language, 'bn'))
    on conflict (business_id, phone) do update
      set name = coalesce(public.customers.name, excluded.name)
    returning id into v_id;
    new.customer_id := v_id;
  end if;
  return new;
end;
$$;

create trigger orders_link_customer
  before insert on public.orders
  for each row execute function public._orders_link_customer();

-- When dishes are added to or taken off an order, the offers it used and the discounts on
-- it are worked out again on what is left, and the total follows.
create or replace function public._orders_reprice_discount()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  rd record;
  p public.promotions%rowtype;
  v_lines jsonb;
  v_amt numeric;
  v_promo numeric := 0;
  v_manual numeric;
  v_loy numeric;
  v_val numeric;
  v_pts_new int;
  v_tot record;
begin
  if new.subtotal is not distinct from old.subtotal or old.discount_total <= 0 then
    return new;
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
           'item_id', i.item_id, 'category_id', mi.category_id, 'quantity', i.quantity,
           'unit_price', i.unit_price, 'line_total', i.line_total, 'combo', i.combo is not null)), '[]'::jsonb)
    into v_lines
    from public.order_items i
    left join public.menu_items mi on mi.id = i.item_id
   where i.order_id = new.id and not i.is_voided;

  if old.promo_discount > 0 then
    for rd in select r.id, r.promotion_id from public.promotion_redemptions r
               where r.order_id = new.id and r.voided_at is null loop
      select * into p from public.promotions where id = rd.promotion_id;
      if found then
        v_amt := public._promo_amount(p, v_lines);
        update public.promotion_redemptions set amount = v_amt where id = rd.id;
        v_promo := v_promo + v_amt;
      end if;
    end loop;
    v_promo := least(v_promo, new.subtotal);
  end if;

  v_manual := least(old.manual_discount, greatest(new.subtotal - v_promo, 0));
  v_loy := least(old.loyalty_discount, greatest(new.subtotal - v_promo - v_manual, 0));

  if v_loy < old.loyalty_discount and old.customer_id is not null and old.loyalty_points_redeemed > 0 then
    select g.redeem_value into v_val from public.growth_settings g where g.business_id = new.business_id;
    v_pts_new := case when coalesce(v_val, 0) > 0 then ceil(v_loy / v_val)::int else 0 end;
    if v_pts_new < old.loyalty_points_redeemed then
      perform public._loyalty_post(old.customer_id, 'return', old.loyalty_points_redeemed - v_pts_new, old.id,
        'Order #' || old.order_no || ' changed', 'edit-return:' || old.id || ':' || v_pts_new);
      new.loyalty_points_redeemed := v_pts_new;
    end if;
  end if;

  new.promo_discount := v_promo;
  new.manual_discount := v_manual;
  new.loyalty_discount := v_loy;
  new.discount_total := v_promo + v_manual + v_loy;

  select * into v_tot
    from public._order_totals(new.subtotal, new.discount_total, new.service_rate, new.tax_rate, new.tax_mode, new.delivery_charge);
  new.service_charge := v_tot.service_charge;
  new.tax_total := v_tot.tax_total;
  new.total := v_tot.total;
  return new;
end;
$$;

create trigger orders_reprice_discount
  before update of subtotal on public.orders
  for each row execute function public._orders_reprice_discount();

-- Points: earned when an order is completed, taken back when it is fully refunded,
-- and the points spent on an order that never happens go back to the customer.
create or replace function public._orders_loyalty()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  gs public.growth_settings%rowtype;
  c public.customers%rowtype;
  v_tier public.loyalty_tiers%rowtype;
  v_earn int;
  v_tz text;
  v_local timestamp;
begin
  -- Cancelled or declined: points spent come back and the offer is free again.
  if new.status in ('cancelled', 'rejected') and old.status not in ('cancelled', 'rejected') then
    update public.promotion_redemptions set voided_at = now()
     where order_id = new.id and voided_at is null;
    if new.loyalty_points_redeemed > 0 and new.customer_id is not null then
      perform public._loyalty_post(new.customer_id, 'return', new.loyalty_points_redeemed, new.id,
        'Order #' || new.order_no || ' was not completed', 'return:' || new.id);
    end if;
    return null;
  end if;

  -- Completed: earn points
  if new.status = 'completed' and old.status <> 'completed' and new.customer_id is not null then
    select * into gs from public.growth_settings where business_id = new.business_id;
    if found and gs.loyalty_enabled then
      select * into c from public.customers where id = new.customer_id;
      if found then
        v_tier := public._loyalty_tier(new.business_id, c.loyalty_lifetime);
        v_earn := floor(floor(greatest(new.subtotal - new.discount_total, 0) / gs.earn_per)
                        * gs.earn_points * coalesce(v_tier.earn_multiplier, 1))::int;
        if v_earn > 0 then
          perform public._loyalty_post(c.id, 'earn', v_earn, new.id, 'Order #' || new.order_no, 'earn:' || new.id);
          update public.orders set loyalty_points_earned = v_earn where id = new.id;
        end if;
        -- Birthday bonus: once a year, on the first completed order of the birthday month
        if gs.birthday_bonus_points > 0 and c.birth_month is not null then
          select timezone into v_tz from public.businesses where id = new.business_id;
          v_local := now() at time zone coalesce(v_tz, 'Asia/Dhaka');
          if c.birth_month = extract(month from v_local)::int then
            perform public._loyalty_post(c.id, 'birthday', gs.birthday_bonus_points, new.id,
              'Birthday bonus', 'birthday:' || extract(year from v_local)::int);
          end if;
        end if;
      end if;
    end if;
  end if;
  return null;
end;
$$;

create trigger orders_loyalty
  after update of status on public.orders
  for each row execute function public._orders_loyalty();

create or replace function public._orders_loyalty_refund()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.loyalty_points_earned > 0 and new.customer_id is not null
     and new.amount_paid > 0 and new.amount_refunded >= new.amount_paid
     and old.amount_refunded < new.amount_paid then
    perform public._loyalty_post(new.customer_id, 'reverse', -new.loyalty_points_earned, new.id,
      'Order #' || new.order_no || ' was refunded', 'reverse:' || new.id);
  end if;
  return null;
end;
$$;

create trigger orders_loyalty_refund
  after update of amount_refunded on public.orders
  for each row execute function public._orders_loyalty_refund();

-- ----------------------------------------------------------------------------
-- The order document: discounts, combos and feedback
-- ----------------------------------------------------------------------------
alter function public._order_view(uuid, boolean) rename to _order_view_p3;

create or replace function public._order_view(p_order_id uuid, p_staff boolean)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v jsonb := public._order_view_p3(p_order_id, p_staff);
  o public.orders%rowtype;
  gs public.growth_settings%rowtype;
  v_items jsonb;
  fb public.feedback%rowtype;
  v_open boolean;
begin
  select * into o from public.orders where id = p_order_id;
  if not found or v ? 'error' then
    return v;
  end if;
  select * into gs from public.growth_settings where business_id = o.business_id;

  select coalesce(jsonb_agg(it || jsonb_build_object('combo', oi.combo) order by (it ->> 'line_no')::int), '[]'::jsonb)
    into v_items
    from jsonb_array_elements(v -> 'items') it
    left join public.order_items oi on oi.id = (it ->> 'id')::uuid;

  select * into fb from public.feedback f where f.order_id = o.id and f.kind = 'review' limit 1;
  select exists (select 1 from public.feedback f where f.order_id = o.id and f.kind <> 'review' and f.status <> 'resolved')
    into v_open;

  v := jsonb_set(v, '{items}', v_items);
  v := jsonb_set(v, '{order}', (v -> 'order') || jsonb_build_object(
    'promo_label', o.promo_label, 'promo_code', o.promo_code, 'promo_discount', o.promo_discount,
    'loyalty_discount', o.loyalty_discount, 'loyalty_points_redeemed', o.loyalty_points_redeemed,
    'loyalty_points_earned', o.loyalty_points_earned, 'manual_discount', o.manual_discount,
    'manual_discount_reason', case when p_staff then o.manual_discount_reason end,
    'customer_id', case when p_staff then o.customer_id end));
  return v || jsonb_build_object('feedback', jsonb_build_object(
    'enabled', coalesce(gs.feedback_enabled, false),
    'can_review', coalesce(gs.feedback_enabled, false) and fb.id is null and o.status in ('served', 'completed'),
    'can_complain', coalesce(gs.feedback_enabled, false) and o.status not in ('pending_payment', 'cancelled', 'rejected'),
    'review', case when fb.id is null then null else jsonb_build_object(
        'rating', fb.rating, 'food_rating', fb.food_rating, 'service_rating', fb.service_rating,
        'comment', fb.comment, 'status', fb.status, 'reply', fb.reply) end,
    'open_complaint', v_open));
end;
$$;

-- The lines of an earlier order, ready to put on a new one (prices are looked up again).
-- A combo comes back as the combo with the same choices.
create or replace function public._reorder_lines(p_order_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(jsonb_agg(x.line order by x.pos), '[]'::jsonb)
    from (
      select i.line_no as pos,
             jsonb_build_object(
               'item_id', i.item_id, 'quantity', i.quantity, 'note', i.note,
               'name_en', i.name_en, 'name_bn', i.name_bn,
               'option_ids', (select coalesce(jsonb_agg(op ->> 'option_id'), '[]'::jsonb)
                                from jsonb_array_elements(i.options) op)) as line
        from public.order_items i
       where i.order_id = p_order_id and not i.is_voided and i.item_id is not null and i.combo is null
      union all
      select min(i.line_no),
             jsonb_build_object(
               'combo_id', i.combo ->> 'combo_id', 'quantity', (i.combo ->> 'quantity')::int,
               'name_en', i.combo ->> 'name_en', 'name_bn', i.combo ->> 'name_bn',
               'picks', jsonb_agg(jsonb_build_object('slot_id', i.combo ->> 'slot_id', 'item_id', i.item_id) order by i.line_no))
        from public.order_items i
       where i.order_id = p_order_id and not i.is_voided and i.item_id is not null and i.combo is not null
       group by i.combo ->> 'combo_id', i.combo ->> 'instance', i.combo ->> 'quantity', i.combo ->> 'name_en', i.combo ->> 'name_bn'
    ) x;
$$;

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
  return jsonb_build_object('order_type', o.order_type, 'lines', public._reorder_lines(o.id));
end;
$$;
