-- =============================================================================
-- EZ Menu - Phase 2: Customer ordering functions
--
--   Public (anon + authenticated)
--     get_order_options    what a branch accepts, payment methods, delivery zones
--     get_order_slots      times a takeaway or delivery order can be scheduled for
--     quote_order          prices, charges and problems for a cart (never trusts the client)
--     place_order          creates the order; recomputes everything on the server
--     get_order_tracking   the customer's order page, found by its secret token
--     cancel_order_customer
--
--   Internal
--     _compute_order       the ONE place prices, tax, service charge and delivery are worked out
--     _order_totals, _add_order_event, _order_view, _expire_pending_payment
--
-- Expected problems come back as data ({"ok": false, "blockers": [...]}), never as
-- exceptions, so the app can show them in the customer's language.
-- =============================================================================

create or replace function public.safe_int(p_text text)
returns int
language sql
immutable
as $$
  select case when p_text ~ '^[0-9]{1,4}$' then p_text::int else null end;
$$;

-- ----------------------------------------------------------------------------
-- Who may do what (Phase 3 adds staff; the roles already exist in business_members)
-- ----------------------------------------------------------------------------
create or replace function public.can_operate_orders(p_business_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.has_business_role(p_business_id, array['owner','admin','manager','cashier','waiter','kitchen']);
$$;

create or replace function public.can_take_payments(p_business_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.has_business_role(p_business_id, array['owner','admin','manager','cashier']);
$$;

-- Rejecting or cancelling an order is a decision about the customer's money and
-- trust, so waiters and the kitchen can move an order forward but not cancel it.
create or replace function public.can_cancel_orders(p_business_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.has_business_role(p_business_id, array['owner','admin','manager','cashier']);
$$;

create or replace function public.can_refund_orders(p_business_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.has_business_role(p_business_id, array['owner','admin','manager']);
$$;

-- ----------------------------------------------------------------------------
-- Money: service charge, tax and total from a subtotal
--   exclusive: tax is added on top of (subtotal - discount + service charge)
--   inclusive: menu prices already contain tax; it is shown, not added
-- Delivery is not taxed and not charged a service fee.
-- ----------------------------------------------------------------------------
create or replace function public._order_totals(
  p_subtotal numeric,
  p_discount numeric,
  p_service_rate numeric,
  p_tax_rate numeric,
  p_tax_mode text,
  p_delivery numeric
)
returns table (service_charge numeric, tax_total numeric, total numeric)
language plpgsql
immutable
as $$
declare
  v_base numeric := greatest(p_subtotal - coalesce(p_discount, 0), 0);
  v_service numeric := round(v_base * coalesce(p_service_rate, 0) / 100, 2);
  v_taxable numeric := v_base + v_service;
  v_tax numeric;
  v_total numeric;
begin
  if p_tax_mode = 'inclusive' then
    v_tax := round(v_taxable * coalesce(p_tax_rate, 0) / (100 + coalesce(p_tax_rate, 0)), 2);
    v_total := v_taxable + coalesce(p_delivery, 0);
  else
    v_tax := round(v_taxable * coalesce(p_tax_rate, 0) / 100, 2);
    v_total := v_taxable + v_tax + coalesce(p_delivery, 0);
  end if;
  return query select v_service, v_tax, round(v_total, 2);
end;
$$;

create or replace function public._add_order_event(
  p_order_id uuid,
  p_business_id uuid,
  p_kind text,
  p_from text,
  p_to text,
  p_actor_kind text,
  p_actor_id uuid,
  p_message text,
  p_meta jsonb default '{}'::jsonb
)
returns void
language sql
volatile
security definer
set search_path = public
as $$
  insert into public.order_events (order_id, business_id, kind, from_status, to_status, actor_kind, actor_id, message, meta)
  values (p_order_id, p_business_id, p_kind, p_from, p_to, p_actor_kind, p_actor_id, left(p_message, 500), coalesce(p_meta, '{}'::jsonb));
$$;

-- Does the business have an active gateway connected?
create or replace function public._gateway_ready(p_business_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1 from public.payment_gateway_configs c
    where c.business_id = p_business_id and c.is_active
  );
$$;

-- ----------------------------------------------------------------------------
-- _compute_order
--   p_lines: [{"item_id": uuid, "quantity": 1, "option_ids": [uuid], "note": text}]
--   Returns the priced lines, the money breakdown, `issues` (problems with a
--   line) and `blockers` (problems with the order as a whole). The order can be
--   placed only when both are empty.
-- ----------------------------------------------------------------------------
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
  v_branch   public.branches%rowtype;
  v_biz      public.businesses%rowtype;
  v_set      public.order_settings%rowtype;
  v_zone     public.delivery_zones%rowtype;
  v_eval     timestamptz := coalesce(p_scheduled_for, p_now);
  v_local    timestamp;
  v_date     date;
  v_time     time;
  v_blockers jsonb := '[]'::jsonb;
  v_issues   jsonb := '[]'::jsonb;
  v_lines    jsonb := '[]'::jsonb;
  v_now_status jsonb;
  v_at_status  jsonb;
  r          record;
  v_i        record;
  rg         record;
  ro         record;
  v_item_id  uuid;
  v_qty      int;
  v_note     text;
  v_selected uuid[];
  v_known    uuid[];
  v_bad      boolean;
  v_current  numeric;
  v_original numeric;
  v_additions numeric;
  v_abs      boolean;
  v_chosen   int;
  v_min_sel  int;
  v_max_sel  int;
  v_opts     jsonb;
  v_unit     numeric;
  v_ounit    numeric;
  v_sold     boolean;
  v_subtotal numeric := 0;
  v_original_sub numeric := 0;
  v_max_prep int := 0;
  v_service_rate numeric := 0;
  v_delivery numeric := 0;
  v_min_order numeric := 0;
  v_zones_exist boolean := false;
  v_totals   record;
  v_cash_ok  boolean;
  v_online_ok boolean;
  v_online_req boolean;
  v_eta int;
  v_line_count int := 0;
begin
  select * into v_branch from public.branches where id = p_branch_id;
  if not found then
    return jsonb_build_object('ok', false, 'blockers', jsonb_build_array('branch_not_found'), 'issues', '[]'::jsonb, 'lines', '[]'::jsonb);
  end if;
  select * into v_biz from public.businesses where id = v_branch.business_id;

  select * into v_set from public.order_settings where branch_id = p_branch_id;
  if not found then
    insert into public.order_settings (branch_id) values (p_branch_id) on conflict (branch_id) do nothing;
    select * into v_set from public.order_settings where branch_id = p_branch_id;
  end if;

  v_local := v_eval at time zone v_biz.timezone;
  v_date  := v_local::date;
  v_time  := v_local::time;

  -- ---- order level checks ------------------------------------------------
  if p_order_type not in ('dine_in','takeaway','delivery') then
    v_blockers := v_blockers || to_jsonb('type_disabled'::text);
  end if;
  if not v_branch.is_active then
    v_blockers := v_blockers || to_jsonb('branch_inactive'::text);
  end if;
  if not v_biz.menu_published then
    v_blockers := v_blockers || to_jsonb('menu_unpublished'::text);
  end if;
  if not v_set.ordering_enabled then
    v_blockers := v_blockers || to_jsonb('ordering_disabled'::text);
  end if;
  if (p_order_type = 'dine_in'  and not v_set.dine_in_enabled)
  or (p_order_type = 'takeaway' and not v_set.takeaway_enabled)
  or (p_order_type = 'delivery' and not v_set.delivery_enabled) then
    v_blockers := v_blockers || to_jsonb('type_disabled'::text);
  end if;

  -- Opening hours and scheduling
  v_now_status := public.branch_status(p_branch_id, p_now);
  if p_scheduled_for is null then
    if not coalesce((v_now_status ->> 'is_open')::boolean, false) then
      if v_branch.outside_hours_behavior = 'allow_scheduled' and p_order_type <> 'dine_in' then
        v_blockers := v_blockers || to_jsonb('schedule_required'::text);
      elsif v_now_status ->> 'status' = 'temporarily_closed' then
        v_blockers := v_blockers || to_jsonb('temporarily_closed'::text);
      else
        v_blockers := v_blockers || to_jsonb('branch_closed'::text);
      end if;
    end if;
  else
    if p_order_type = 'dine_in' then
      v_blockers := v_blockers || to_jsonb('schedule_not_allowed'::text);
    elsif p_scheduled_for < p_now + make_interval(mins => v_set.schedule_lead_min) then
      v_blockers := v_blockers || to_jsonb('schedule_too_soon'::text);
    elsif p_scheduled_for > p_now + make_interval(days => v_set.schedule_max_days) then
      v_blockers := v_blockers || to_jsonb('schedule_too_far'::text);
    else
      v_at_status := public.branch_status(p_branch_id, p_scheduled_for);
      if not coalesce((v_at_status ->> 'is_open')::boolean, false) then
        v_blockers := v_blockers || to_jsonb('closed_at_time'::text);
      elsif coalesce((v_now_status ->> 'is_open')::boolean, false) then
        if not v_set.allow_scheduled then
          v_blockers := v_blockers || to_jsonb('schedule_not_allowed'::text);
        end if;
      elsif v_branch.outside_hours_behavior <> 'allow_scheduled' then
        v_blockers := v_blockers || to_jsonb('branch_closed'::text);
      end if;
    end if;
  end if;

  -- ---- lines -----------------------------------------------------------------
  if p_lines is null or jsonb_typeof(p_lines) <> 'array' or jsonb_array_length(p_lines) = 0 then
    v_blockers := v_blockers || to_jsonb('empty_cart'::text);
  elsif jsonb_array_length(p_lines) > 40 then
    v_blockers := v_blockers || to_jsonb('too_many_lines'::text);
  else
    for r in select value, ordinality from jsonb_array_elements(p_lines) with ordinality loop
      v_line_count := v_line_count + 1;
      v_item_id := public.safe_uuid(r.value ->> 'item_id');
      v_qty := public.safe_int(r.value ->> 'quantity');
      v_note := nullif(left(btrim(coalesce(r.value ->> 'note', '')), 300), '');

      if v_qty is null or v_qty < 1 or v_qty > 99 then
        v_issues := v_issues || jsonb_build_object('line', r.ordinality - 1, 'code', 'bad_quantity');
        continue;
      end if;
      if v_item_id is null then
        v_issues := v_issues || jsonb_build_object('line', r.ordinality - 1, 'code', 'item_removed');
        continue;
      end if;

      select i.id, i.category_id, i.name_en, i.name_bn, i.price, i.discount_price, i.prep_time_min,
             i.is_active, i.deleted_at, i.is_sold_out, i.sold_out_until,
             bis.is_offered as b_offered, bis.price as b_price, bis.discount_price as b_discount,
             bis.is_sold_out as b_sold, bis.sold_out_until as b_until
        into v_i
        from public.menu_items i
        left join public.branch_item_settings bis on bis.branch_id = p_branch_id and bis.item_id = i.id
       where i.id = v_item_id and i.business_id = v_branch.business_id;

      if not found
         or v_i.deleted_at is not null
         or not v_i.is_active
         or not coalesce(v_i.b_offered, true)
         or not exists (select 1 from public.visible_menu_categories(v_branch.business_id, p_branch_id) c
                         where c.id = v_i.category_id) then
        v_issues := v_issues || jsonb_build_object('line', r.ordinality - 1, 'code', 'item_removed');
        continue;
      end if;

      v_sold := (v_i.is_sold_out and (v_i.sold_out_until is null or v_i.sold_out_until > p_now))
             or (coalesce(v_i.b_sold, false) and (v_i.b_until is null or v_i.b_until > p_now));
      if v_sold then
        v_issues := v_issues || jsonb_build_object('line', r.ordinality - 1, 'code', 'sold_out');
        continue;
      end if;
      if not public.item_in_schedule(v_i.id, v_date, v_time) then
        v_issues := v_issues || jsonb_build_object('line', r.ordinality - 1, 'code', 'not_served_now');
        continue;
      end if;

      -- Starting price for this branch (a branch price replaces both prices)
      if v_i.b_price is not null then
        v_current := coalesce(v_i.b_discount, v_i.b_price);
        v_original := v_i.b_price;
      else
        v_current := coalesce(v_i.discount_price, v_i.price);
        v_original := v_i.price;
      end if;
      v_additions := 0;
      v_abs := false;
      v_opts := '[]'::jsonb;
      v_bad := false;

      -- Chosen options
      select coalesce(array_agg(distinct x.id), '{}'::uuid[]) into v_selected
        from (select public.safe_uuid(e) as id
                from jsonb_array_elements_text(
                       case when jsonb_typeof(r.value -> 'option_ids') = 'array'
                            then r.value -> 'option_ids' else '[]'::jsonb end) e) x
       where x.id is not null;
      select coalesce(array_agg(o.id), '{}'::uuid[]) into v_known
        from public.item_options o
        join public.item_option_groups g on g.id = o.group_id
       where g.item_id = v_i.id;
      if exists (select 1 from unnest(v_selected) s where not (s = any (v_known))) then
        v_issues := v_issues || jsonb_build_object('line', r.ordinality - 1, 'code', 'unknown_option');
        continue;
      end if;

      for rg in
        select * from public.item_option_groups where item_id = v_i.id order by sort_order, created_at
      loop
        v_chosen := 0;
        for ro in
          select * from public.item_options
           where group_id = rg.id and id = any (v_selected)
           order by sort_order, created_at
        loop
          v_chosen := v_chosen + 1;
          if not ro.is_available then
            v_issues := v_issues || jsonb_build_object('line', r.ordinality - 1, 'code', 'option_unavailable', 'group_id', rg.id);
            v_bad := true;
          end if;
          if rg.price_mode = 'absolute' then
            if not v_abs then
              v_current := coalesce(ro.discount_price, ro.price);
              v_original := ro.price;
              v_abs := true;
            end if;
          else
            v_additions := v_additions + ro.price;
          end if;
          v_opts := v_opts || jsonb_build_object(
            'group_id', rg.id, 'group_name_en', rg.name_en, 'group_name_bn', rg.name_bn,
            'option_id', ro.id, 'name_en', ro.name_en, 'name_bn', ro.name_bn,
            'price', ro.price, 'mode', rg.price_mode);
        end loop;

        v_min_sel := case when rg.is_required then greatest(rg.min_select, 1) else rg.min_select end;
        v_max_sel := case when rg.select_type = 'multiple' then rg.max_select else 1 end;
        if v_chosen = 0 and rg.is_required then
          v_issues := v_issues || jsonb_build_object('line', r.ordinality - 1, 'code', 'option_required', 'group_id', rg.id);
          v_bad := true;
        elsif v_chosen < v_min_sel then
          v_issues := v_issues || jsonb_build_object('line', r.ordinality - 1, 'code', 'option_too_few', 'group_id', rg.id);
          v_bad := true;
        end if;
        if v_max_sel is not null and v_chosen > v_max_sel then
          v_issues := v_issues || jsonb_build_object('line', r.ordinality - 1, 'code', 'option_too_many', 'group_id', rg.id);
          v_bad := true;
        end if;
      end loop;

      if v_bad then
        continue;
      end if;

      v_unit  := round(v_current + v_additions, 2);
      v_ounit := round(v_original + v_additions, 2);
      v_subtotal := v_subtotal + round(v_unit * v_qty, 2);
      v_original_sub := v_original_sub + round(v_ounit * v_qty, 2);
      v_max_prep := greatest(v_max_prep, coalesce(v_i.prep_time_min, 0));

      v_lines := v_lines || jsonb_build_object(
        'index', r.ordinality - 1,
        'item_id', v_i.id,
        'name_en', v_i.name_en,
        'name_bn', v_i.name_bn,
        'quantity', v_qty,
        'unit_price', v_unit,
        'original_unit_price', v_ounit,
        'line_total', round(v_unit * v_qty, 2),
        'original_line_total', round(v_ounit * v_qty, 2),
        'options', v_opts,
        'note', v_note,
        'prep_time_min', v_i.prep_time_min);
    end loop;
  end if;

  -- ---- delivery charge and minimum order --------------------------------------
  v_min_order := v_set.min_order_amount;
  if p_order_type = 'delivery' then
    select exists (select 1 from public.delivery_zones where branch_id = p_branch_id and is_active) into v_zones_exist;
    if p_zone_id is not null then
      select * into v_zone from public.delivery_zones
       where id = p_zone_id and branch_id = p_branch_id and is_active;
      if not found then
        v_blockers := v_blockers || to_jsonb('zone_invalid'::text);
      else
        v_delivery := case when v_zone.free_delivery_over is not null and v_subtotal >= v_zone.free_delivery_over
                           then 0 else v_zone.charge end;
        v_min_order := greatest(v_min_order, v_zone.min_order);
      end if;
    elsif v_zones_exist and v_set.delivery_out_of_zone = 'block' then
      v_blockers := v_blockers || to_jsonb('zone_required'::text);
    else
      v_delivery := v_set.delivery_default_charge;
    end if;
  end if;

  if v_subtotal < v_min_order and v_line_count > 0 then
    v_blockers := v_blockers || to_jsonb('min_order'::text);
  end if;

  -- ---- payments available for this order type ---------------------------------
  v_online_ok  := v_set.online_payment_enabled and public._gateway_ready(v_branch.business_id);
  v_online_req := p_order_type = any (v_set.online_required_types);
  v_cash_ok    := (p_order_type = any (v_set.cash_types)) and not v_online_req;
  if p_order_type in ('dine_in', 'takeaway', 'delivery') and not v_cash_ok and not v_online_ok then
    v_blockers := v_blockers || to_jsonb('payment_unavailable'::text);
  end if;

  -- ---- money ---------------------------------------------------------------------
  if p_order_type = any (v_set.service_charge_types) then
    v_service_rate := v_set.service_charge_rate;
  end if;
  select * into v_totals
    from public._order_totals(v_subtotal, 0, v_service_rate, v_set.tax_rate, v_set.tax_mode, v_delivery);

  v_eta := greatest(v_set.prep_time_min, v_max_prep);
  if p_order_type = 'delivery' then
    v_eta := v_eta + coalesce(v_zone.eta_min, v_set.delivery_eta_min);
  end if;

  return jsonb_build_object(
    'ok', jsonb_array_length(v_blockers) = 0 and jsonb_array_length(v_issues) = 0,
    'blockers', v_blockers,
    'issues', v_issues,
    'order_type', p_order_type,
    'currency', v_biz.currency,
    'lines', v_lines,
    'subtotal', v_subtotal,
    'item_savings', greatest(v_original_sub - v_subtotal, 0),
    'discount_total', 0,
    'service_rate', v_service_rate,
    'service_charge', v_totals.service_charge,
    'tax_label', v_set.tax_label,
    'tax_rate', v_set.tax_rate,
    'tax_mode', v_set.tax_mode,
    'tax_total', v_totals.tax_total,
    'delivery_charge', v_delivery,
    'total', v_totals.total,
    'min_order', v_min_order,
    'eta_min', v_eta,
    'zone', case when v_zone.id is null then null
                 else jsonb_build_object('id', v_zone.id, 'name_en', v_zone.name_en, 'name_bn', v_zone.name_bn) end,
    'scheduled_for', p_scheduled_for,
    'payment', jsonb_build_object(
      'cash', v_cash_ok,
      'online', v_online_ok,
      'online_required', v_online_req and v_online_ok,
      'advance_percent', case when v_online_ok then v_set.advance_percent else 0 end)
  );
end;
$$;

-- ----------------------------------------------------------------------------
-- Public: what the branch offers (loaded with the customer menu)
-- ----------------------------------------------------------------------------
create or replace function public.get_order_options(p_branch_id uuid)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  v_branch public.branches%rowtype;
  v_biz    public.businesses%rowtype;
  v_set    public.order_settings%rowtype;
  v_online boolean;
  v_zones  jsonb;
begin
  select * into v_branch from public.branches where id = p_branch_id;
  if not found then
    return jsonb_build_object('enabled', false);
  end if;
  select * into v_biz from public.businesses where id = v_branch.business_id;
  select * into v_set from public.order_settings where branch_id = p_branch_id;
  if not found then
    insert into public.order_settings (branch_id) values (p_branch_id) on conflict (branch_id) do nothing;
    select * into v_set from public.order_settings where branch_id = p_branch_id;
  end if;

  v_online := v_set.online_payment_enabled and public._gateway_ready(v_branch.business_id);

  select coalesce(jsonb_agg(jsonb_build_object(
           'id', z.id, 'name_en', z.name_en, 'name_bn', z.name_bn,
           'charge', z.charge, 'min_order', z.min_order,
           'free_delivery_over', z.free_delivery_over, 'eta_min', z.eta_min
         ) order by z.sort_order, z.created_at), '[]'::jsonb)
    into v_zones
    from public.delivery_zones z
   where z.branch_id = p_branch_id and z.is_active;

  return jsonb_build_object(
    'enabled', v_branch.is_active and v_biz.menu_published and v_set.ordering_enabled,
    'currency', v_biz.currency,
    'types', jsonb_build_object(
      'dine_in',  v_set.dine_in_enabled  and (('dine_in'  = any (v_set.cash_types) and not ('dine_in'  = any (v_set.online_required_types))) or v_online),
      'takeaway', v_set.takeaway_enabled and (('takeaway' = any (v_set.cash_types) and not ('takeaway' = any (v_set.online_required_types))) or v_online),
      'delivery', v_set.delivery_enabled and (('delivery' = any (v_set.cash_types) and not ('delivery' = any (v_set.online_required_types))) or v_online)
    ),
    'min_order', v_set.min_order_amount,
    'prep_time_min', v_set.prep_time_min,
    'acceptance_mode', v_set.acceptance_mode,
    'require_name_dine_in', v_set.require_name_dine_in,
    'require_phone_dine_in', v_set.require_phone_dine_in,
    'payment', jsonb_build_object(
      'cash_types', to_jsonb(v_set.cash_types),
      'online', v_online,
      'online_required_types', case when v_online then to_jsonb(v_set.online_required_types) else '[]'::jsonb end,
      'advance_percent', case when v_online then v_set.advance_percent else 0 end),
    'tax', jsonb_build_object('label', v_set.tax_label, 'rate', v_set.tax_rate, 'mode', v_set.tax_mode),
    'service', jsonb_build_object('rate', v_set.service_charge_rate, 'types', to_jsonb(v_set.service_charge_types)),
    'delivery', jsonb_build_object(
      'provider', v_set.delivery_provider,
      'default_charge', v_set.delivery_default_charge,
      'out_of_zone', v_set.delivery_out_of_zone,
      'eta_min', v_set.delivery_eta_min,
      'zones', v_zones),
    'schedule', jsonb_build_object(
      'allowed', v_set.allow_scheduled,
      'lead_min', v_set.schedule_lead_min,
      'max_days', v_set.schedule_max_days,
      'when_closed', v_branch.outside_hours_behavior),
    'customer_can_cancel', v_set.customer_can_cancel
  );
end;
$$;

-- ----------------------------------------------------------------------------
-- Public: 15-minute slots when a later takeaway or delivery order can be placed
-- ----------------------------------------------------------------------------
create or replace function public.get_order_slots(p_branch_id uuid, p_from timestamptz default now())
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  v_set    public.order_settings%rowtype;
  v_start  timestamptz;
  v_end    timestamptz;
  v_t      timestamptz;
  v_slots  jsonb := '[]'::jsonb;
  v_count  int := 0;
  v_steps  int := 0;
begin
  select * into v_set from public.order_settings where branch_id = p_branch_id;
  if not found then
    return '[]'::jsonb;
  end if;
  v_start := p_from + make_interval(mins => v_set.schedule_lead_min);
  -- round up to the next quarter hour
  v_t := date_trunc('hour', v_start)
         + make_interval(mins => (ceil(extract(minute from v_start) / 15.0) * 15)::int);
  v_end := p_from + make_interval(days => v_set.schedule_max_days);
  while v_t <= v_end and v_count < 96 and v_steps < 400 loop
    v_steps := v_steps + 1;
    if coalesce((public.branch_status(p_branch_id, v_t) ->> 'is_open')::boolean, false) then
      v_slots := v_slots || to_jsonb(v_t);
      v_count := v_count + 1;
    end if;
    v_t := v_t + interval '15 minutes';
  end loop;
  return v_slots;
end;
$$;

-- ----------------------------------------------------------------------------
-- Public: quote
-- ----------------------------------------------------------------------------
create or replace function public.quote_order(
  p_branch_id uuid,
  p_order_type text,
  p_lines jsonb,
  p_zone_id uuid default null,
  p_scheduled_for timestamptz default null
)
returns jsonb
language sql
volatile
security definer
set search_path = public
as $$
  select public._compute_order(p_branch_id, p_order_type, p_lines, p_zone_id, p_scheduled_for, now());
$$;

-- ----------------------------------------------------------------------------
-- Public: place an order
-- ----------------------------------------------------------------------------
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
  p_client_request_id uuid default null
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
  v_line    jsonb;
  v_n       int := 0;
  v_recent  int;
  v_eta     int;
  v_district text := nullif(left(btrim(coalesce(p_district, '')), 80), '');
  v_thana    text := nullif(left(btrim(coalesce(p_thana, '')), 80), '');
  v_area     text := nullif(left(btrim(coalesce(p_area, '')), 120), '');
  v_address  text := nullif(left(btrim(coalesce(p_address, '')), 300), '');
  v_instr    text := nullif(left(btrim(coalesce(p_delivery_instructions, '')), 300), '');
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

  v_quote := public._compute_order(p_branch_id, p_order_type, p_lines, p_zone_id, p_scheduled_for, now());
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

  v_status := case
    when p_payment_method = 'online' then 'pending_payment'
    when v_set.acceptance_mode = 'auto' then 'confirmed'
    else 'new' end;
  v_zone_name := coalesce(nullif(v_quote #>> '{zone,name_en}', ''), v_quote #>> '{zone,name_bn}');
  v_eta := coalesce((v_quote ->> 'eta_min')::int, v_set.prep_time_min);

  insert into public.orders (
    business_id, branch_id, order_no, order_type, source, status,
    qr_code_id, table_id, table_name,
    customer_name, customer_phone, customer_email, language, note,
    delivery_zone_id, delivery_zone_name, delivery_provider,
    delivery_district, delivery_thana, delivery_area, delivery_address, delivery_instructions,
    scheduled_for, estimated_ready_at,
    currency, subtotal, item_savings, discount_total, service_rate, service_charge,
    tax_label, tax_rate, tax_mode, tax_total, delivery_charge, total,
    payment_method, payment_status, client_request_id, confirmed_at
  ) values (
    v_branch.business_id, p_branch_id, public.next_order_no(p_branch_id), p_order_type, 'customer', v_status,
    v_qr.id, v_table.id, v_table.name,
    v_name, v_phone, v_email, case when p_language = 'en' then 'en' else 'bn' end, v_note,
    nullif(v_quote #>> '{zone,id}', '')::uuid, v_zone_name,
    case when p_order_type = 'delivery' then v_set.delivery_provider else null end,
    v_district, v_thana, v_area, v_address, v_instr,
    p_scheduled_for, coalesce(p_scheduled_for, now() + make_interval(mins => v_eta)),
    v_quote ->> 'currency', (v_quote ->> 'subtotal')::numeric, (v_quote ->> 'item_savings')::numeric, 0,
    (v_quote ->> 'service_rate')::numeric, (v_quote ->> 'service_charge')::numeric,
    v_quote ->> 'tax_label', (v_quote ->> 'tax_rate')::numeric, v_quote ->> 'tax_mode',
    (v_quote ->> 'tax_total')::numeric, (v_quote ->> 'delivery_charge')::numeric, (v_quote ->> 'total')::numeric,
    p_payment_method, 'unpaid', p_client_request_id,
    case when v_status = 'confirmed' then now() else null end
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
-- Online orders that never get paid are cancelled after 30 minutes. Called
-- whenever the order is looked at, so no scheduled job is needed.
-- ----------------------------------------------------------------------------
create or replace function public._expire_pending_payment(p_order_id uuid)
returns void
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  o public.orders%rowtype;
begin
  select * into o from public.orders where id = p_order_id for update;
  if not found or o.status <> 'pending_payment' or o.placed_at > now() - interval '30 minutes' then
    return;
  end if;
  if exists (select 1 from public.payments p where p.order_id = o.id and p.kind = 'payment' and p.status = 'succeeded') then
    return;
  end if;
  update public.payments set status = 'cancelled', failure_reason = 'expired'
   where order_id = o.id and status = 'pending';
  update public.orders
     set status = 'cancelled', cancelled_at = now(), cancelled_by = 'system',
         cancel_reason = 'Online payment was not completed'
   where id = o.id;
  perform public._add_order_event(o.id, o.business_id, 'status', 'pending_payment', 'cancelled', 'system', null,
    'Cancelled: online payment was not completed', '{}'::jsonb);
  perform public._refresh_order_payment(o.id);
end;
$$;

-- ----------------------------------------------------------------------------
-- The order as one JSON document: customer page, receipt and dashboard detail
--   p_staff = true adds the audit timeline and who took each payment.
-- ----------------------------------------------------------------------------
create or replace function public._order_view(p_order_id uuid, p_staff boolean)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  o     public.orders%rowtype;
  b     public.businesses%rowtype;
  br    public.branches%rowtype;
  s     public.order_settings%rowtype;
  v_items jsonb;
  v_payments jsonb;
  v_events jsonb := '[]'::jsonb;
  v_qr text;
  v_due numeric;
  v_active boolean;
  v_online boolean;
begin
  select * into o from public.orders where id = p_order_id;
  if not found then
    return jsonb_build_object('error', 'not_found');
  end if;
  select * into b from public.businesses where id = o.business_id;
  select * into br from public.branches where id = o.branch_id;
  select * into s from public.order_settings where branch_id = o.branch_id;

  select coalesce(jsonb_agg(jsonb_build_object(
           'id', i.id, 'line_no', i.line_no, 'item_id', i.item_id,
           'name_en', i.name_en, 'name_bn', i.name_bn, 'quantity', i.quantity,
           'unit_price', i.unit_price, 'original_unit_price', i.original_unit_price,
           'line_total', i.line_total, 'options', i.options, 'note', i.note
         ) order by i.line_no), '[]'::jsonb)
    into v_items
    from public.order_items i
   where i.order_id = o.id and not i.is_voided;

  select coalesce(jsonb_agg(
           jsonb_build_object(
             'id', p.id, 'kind', p.kind, 'method', p.method, 'channel', p.channel, 'amount', p.amount,
             'status', p.status, 'created_at', p.created_at, 'completed_at', p.completed_at)
           || case when p_staff then jsonb_build_object(
                'reference', p.reference, 'tendered', p.tendered, 'change_given', p.change_given,
                'note', p.note, 'failure_reason', p.failure_reason,
                'received_by', (select pr.full_name from public.profiles pr where pr.id = p.received_by))
              else '{}'::jsonb end
           order by p.created_at), '[]'::jsonb)
    into v_payments
    from public.payments p
   where p.order_id = o.id and (p_staff or p.status = 'succeeded');

  if p_staff then
    select coalesce(jsonb_agg(jsonb_build_object(
             'id', e.id, 'kind', e.kind, 'from_status', e.from_status, 'to_status', e.to_status,
             'actor_kind', e.actor_kind, 'message', e.message, 'meta', e.meta, 'created_at', e.created_at
           ) order by e.seq), '[]'::jsonb)
      into v_events
      from public.order_events e where e.order_id = o.id;
  end if;

  select q.token into v_qr from public.qr_codes q where q.id = o.qr_code_id and q.is_active;

  v_due := greatest(o.total - o.amount_paid + o.amount_refunded, 0);
  v_active := o.status not in ('completed', 'cancelled', 'rejected');
  v_online := s.online_payment_enabled and public._gateway_ready(o.business_id);

  return jsonb_build_object(
    'order', jsonb_build_object(
      'id', o.id, 'order_no', o.order_no, 'order_type', o.order_type, 'status', o.status,
      'table_name', o.table_name, 'customer_name', o.customer_name, 'customer_phone', o.customer_phone,
      'customer_email', o.customer_email, 'language', o.language, 'note', o.note,
      'scheduled_for', o.scheduled_for, 'estimated_ready_at', o.estimated_ready_at,
      'placed_at', o.placed_at, 'confirmed_at', o.confirmed_at, 'preparing_at', o.preparing_at,
      'ready_at', o.ready_at, 'dispatched_at', o.dispatched_at, 'served_at', o.served_at,
      'completed_at', o.completed_at, 'cancelled_at', o.cancelled_at,
      'cancel_reason', o.cancel_reason, 'cancelled_by', o.cancelled_by,
      'currency', o.currency, 'subtotal', o.subtotal, 'item_savings', o.item_savings,
      'discount_total', o.discount_total, 'service_rate', o.service_rate, 'service_charge', o.service_charge,
      'tax_label', o.tax_label, 'tax_rate', o.tax_rate, 'tax_mode', o.tax_mode, 'tax_total', o.tax_total,
      'delivery_charge', o.delivery_charge, 'total', o.total,
      'payment_method', o.payment_method, 'payment_status', o.payment_status,
      'amount_paid', o.amount_paid, 'amount_refunded', o.amount_refunded, 'amount_due', v_due,
      'delivery', jsonb_build_object(
        'zone', o.delivery_zone_name, 'provider', o.delivery_provider, 'district', o.delivery_district,
        'thana', o.delivery_thana, 'area', o.delivery_area, 'address', o.delivery_address,
        'instructions', o.delivery_instructions),
      'branch_id', o.branch_id),
    'items', v_items,
    'payments', v_payments,
    'events', v_events,
    'business', jsonb_build_object(
      'id', b.id, 'slug', b.slug, 'name_en', b.name_en, 'name_bn', b.name_bn, 'logo_url', b.logo_url,
      'brand_color', b.brand_color, 'menu_theme', b.menu_theme, 'menu_layout', b.menu_layout,
      'currency', b.currency, 'default_language', b.default_language, 'phone', b.phone,
      'whatsapp_number', b.whatsapp_number, 'timezone', b.timezone),
    'branch', jsonb_build_object(
      'id', br.id, 'slug', br.slug, 'name_en', br.name_en, 'name_bn', br.name_bn,
      'address', br.address, 'area', br.area, 'phone', br.phone, 'map_url', br.map_url),
    'receipt', jsonb_build_object(
      'tax_registration_no', s.tax_registration_no,
      'header_en', s.receipt_header_en, 'header_bn', s.receipt_header_bn,
      'footer_en', s.receipt_footer_en, 'footer_bn', s.receipt_footer_bn),
    'qr_token', v_qr,
    'can', jsonb_build_object(
      'cancel', s.customer_can_cancel and o.status in ('pending_payment', 'new') and o.amount_paid = 0,
      'pay_online', v_online and v_active and o.status <> 'cancelled' and v_due > 0,
      'advance_percent', case when v_online and o.amount_paid = 0 and s.advance_percent > 0 then s.advance_percent else 0 end,
      'advance_amount', case when v_online and o.amount_paid = 0 and s.advance_percent > 0
                             then round(o.total * s.advance_percent / 100, 2) else 0 end)
  );
end;
$$;

-- ----------------------------------------------------------------------------
-- Public: the customer's order page
-- ----------------------------------------------------------------------------
create or replace function public.get_order_tracking(p_token text)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  v_id uuid;
begin
  select id into v_id from public.orders where public_token = btrim(coalesce(p_token, ''));
  if v_id is null then
    return jsonb_build_object('error', 'not_found');
  end if;
  perform public._expire_pending_payment(v_id);
  return public._order_view(v_id, false);
end;
$$;

-- ----------------------------------------------------------------------------
-- Public: the customer cancels before the restaurant accepts
-- ----------------------------------------------------------------------------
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
  select * into o from public.orders where public_token = btrim(coalesce(p_token, '')) for update;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  select * into s from public.order_settings where branch_id = o.branch_id;
  if not s.customer_can_cancel then
    return jsonb_build_object('ok', false, 'error', 'not_allowed');
  end if;
  if o.status not in ('pending_payment', 'new') then
    return jsonb_build_object('ok', false, 'error', 'already_accepted');
  end if;
  if o.amount_paid > 0 then
    return jsonb_build_object('ok', false, 'error', 'paid');
  end if;
  update public.payments set status = 'cancelled', failure_reason = 'order cancelled'
   where order_id = o.id and status = 'pending';
  update public.orders
     set status = 'cancelled', cancelled_at = now(), cancelled_by = 'customer', cancel_reason = v_reason
   where id = o.id;
  perform public._add_order_event(o.id, o.business_id, 'status', o.status, 'cancelled', 'customer', null, v_reason, '{}'::jsonb);
  perform public._refresh_order_payment(o.id);
  return jsonb_build_object('ok', true);
end;
$$;
