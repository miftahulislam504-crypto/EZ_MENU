-- =============================================================================
-- EZ Menu - Phase 4: Offers, combos, customers, loyalty and feedback
--
-- Restaurant side (signed in staff, checked by permission)
--   list_promotions, get_promotion, save_promotion, set_promotion_active, delete_promotion
--   list_combos, save_combo, set_combo_active, delete_combo
--   get_growth_settings, save_growth_settings, save_loyalty_tiers
--   set_order_discount           a discount on an order that already exists
--   adjust_loyalty_points
--   list_customers, get_customer_profile, update_customer_note
--   list_feedback, reply_feedback, set_feedback_status, get_feedback_summary
--
-- Customer side (no staff sign in; a customer proves a phone number with an SMS code)
--   get_growth_options           offers, loyalty rules and the rating of the branch
--   get_combos                   the combos a branch sells right now
--   request_customer_code, verify_customer_code, customer_sign_out
--   get_customer_account, update_customer_profile
--   save_customer_address, delete_customer_address, toggle_favourite
--   list_customer_orders, get_customer_reorder
--   submit_review, submit_complaint, get_public_reviews
-- =============================================================================

-- ----------------------------------------------------------------------------
-- Promotions
-- ----------------------------------------------------------------------------
create or replace function public._promotion_json(p_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = public
as $$
  select to_jsonb(p) - 'created_by' || jsonb_build_object(
    'item_ids', coalesce((select jsonb_agg(t.target_id) from public.promotion_targets t
                           where t.promotion_id = p.id and t.target_kind = 'item'), '[]'::jsonb),
    'category_ids', coalesce((select jsonb_agg(t.target_id) from public.promotion_targets t
                               where t.promotion_id = p.id and t.target_kind = 'category'), '[]'::jsonb),
    'branch_ids', coalesce((select jsonb_agg(b.branch_id) from public.promotion_branches b
                             where b.promotion_id = p.id), '[]'::jsonb),
    'customers', coalesce((select jsonb_agg(jsonb_build_object('id', c.id, 'name', c.name, 'phone', c.phone))
                             from public.promotion_customers pc join public.customers c on c.id = pc.customer_id
                            where pc.promotion_id = p.id), '[]'::jsonb),
    'used', (select count(*) from public.promotion_redemptions r where r.promotion_id = p.id and r.voided_at is null),
    'discount_given', coalesce((select sum(r.amount) from public.promotion_redemptions r
                                 where r.promotion_id = p.id and r.voided_at is null), 0),
    'status', case
      when not p.is_active then 'paused'
      when p.ends_at is not null and p.ends_at <= now() then 'expired'
      when p.starts_at is not null and p.starts_at > now() then 'scheduled'
      when p.usage_limit is not null
           and (select count(*) from public.promotion_redemptions r where r.promotion_id = p.id and r.voided_at is null) >= p.usage_limit
        then 'used_up'
      else 'active' end)
  from public.promotions p
  where p.id = p_id;
$$;

create or replace function public.list_promotions(p_business_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  if auth.uid() is null or not public.member_has_permission(p_business_id, 'discount.approve') then
    raise exception 'You do not have permission to manage offers';
  end if;
  return coalesce((select jsonb_agg(public._promotion_json(p.id) order by p.created_at desc)
                     from public.promotions p where p.business_id = p_business_id), '[]'::jsonb);
end;
$$;

create or replace function public.get_promotion(p_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_business uuid;
begin
  select business_id into v_business from public.promotions where id = p_id;
  if v_business is null or auth.uid() is null or not public.member_has_permission(v_business, 'discount.approve') then
    return jsonb_build_object('error', 'not_found');
  end if;
  return public._promotion_json(p_id);
end;
$$;

create or replace function public.save_promotion(p_business_id uuid, p_id uuid, p_data jsonb)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  ex public.promotions%rowtype;
  r public.promotions%rowtype;
  v_defaults constant jsonb := '{"kind":"percent","scope":"order","audience":"all","min_order":0,"is_active":true,
    "combinable":false,"include_combos":false,"days_of_week":[],
    "order_types":["dine_in","takeaway","delivery"]}'::jsonb;
  v_ids uuid[];
  v_n int;
begin
  if auth.uid() is null or not public.member_has_permission(p_business_id, 'discount.approve') then
    raise exception 'You do not have permission to manage offers';
  end if;
  if p_data is null or jsonb_typeof(p_data) <> 'object' then
    raise exception 'Nothing to save';
  end if;

  if p_id is not null then
    select * into ex from public.promotions where id = p_id and business_id = p_business_id for update;
    if not found then
      raise exception 'Offer not found';
    end if;
    r := jsonb_populate_record(ex, p_data);
  else
    r := jsonb_populate_record(null::public.promotions, v_defaults || p_data);
  end if;

  r.business_id := p_business_id;
  r.id := coalesce(p_id, gen_random_uuid());
  r.created_at := coalesce(r.created_at, now());
  r.updated_at := now();
  r.code := nullif(upper(btrim(coalesce(r.code, ''))), '');
  r.name_en := nullif(btrim(coalesce(r.name_en, '')), '');
  r.name_bn := nullif(btrim(coalesce(r.name_bn, '')), '');
  r.description_en := nullif(btrim(coalesce(r.description_en, '')), '');
  r.description_bn := nullif(btrim(coalesce(r.description_bn, '')), '');
  if r.kind = 'percent' then r.buy_qty := null; r.get_qty := null; r.get_percent := null; r.bundle_qty := null; r.bundle_price := null; end if;
  if r.kind = 'fixed' then r.buy_qty := null; r.get_qty := null; r.get_percent := null; r.bundle_qty := null; r.bundle_price := null; end if;
  if r.kind = 'bogo' then r.value := null; r.bundle_qty := null; r.bundle_price := null; end if;
  if r.kind = 'bundle' then r.value := null; r.buy_qty := null; r.get_qty := null; r.get_percent := null; end if;
  if r.audience <> 'tier' then r.tier_id := null; end if;

  if r.name_en is null and r.name_bn is null then raise exception 'Give the offer a name'; end if;
  if r.kind not in ('percent', 'fixed', 'bogo', 'bundle') then raise exception 'Choose what the offer does'; end if;
  if r.kind = 'percent' and not (coalesce(r.value, 0) between 1 and 100) then raise exception 'A percentage must be between 1 and 100'; end if;
  if r.kind = 'fixed' and coalesce(r.value, 0) <= 0 then raise exception 'Enter the amount to take off'; end if;
  if r.kind = 'bogo' and (r.buy_qty is null or r.get_qty is null or r.get_percent is null) then
    raise exception 'Enter how many to buy, how many to get and the discount on them';
  end if;
  if r.kind = 'bundle' and (r.bundle_qty is null or r.bundle_price is null) then
    raise exception 'Enter how many dishes make a bundle and the bundle price';
  end if;
  if r.code is not null and r.code !~ '^[A-Z0-9][A-Z0-9_-]{2,23}$' then
    raise exception 'A code has 3 to 24 letters, numbers, dashes or underscores';
  end if;
  if r.starts_at is not null and r.ends_at is not null and r.ends_at <= r.starts_at then
    raise exception 'The end of the offer must be after its start';
  end if;
  if (r.time_from is null) <> (r.time_to is null) then
    raise exception 'Set both the start and the end of the time window';
  end if;
  if r.audience = 'tier' and r.tier_id is null then raise exception 'Choose the loyalty tier'; end if;
  if r.tier_id is not null and not exists (select 1 from public.loyalty_tiers t where t.id = r.tier_id and t.business_id = p_business_id) then
    raise exception 'That loyalty tier does not exist';
  end if;
  if r.kind in ('bogo', 'bundle') and r.scope = 'order' then r.scope := 'items'; end if;

  -- Targets, branches and customers: the lists in p_data replace the saved ones.
  if p_data ? 'item_ids' or p_data ? 'category_ids' or p_id is null then
    if r.scope = 'items' and coalesce(jsonb_array_length(p_data -> 'item_ids'), 0) = 0 and p_id is null then
      raise exception 'Choose the dishes this offer applies to';
    end if;
    if r.scope = 'categories' and coalesce(jsonb_array_length(p_data -> 'category_ids'), 0) = 0 and p_id is null then
      raise exception 'Choose the categories this offer applies to';
    end if;
  end if;

  begin
    insert into public.promotions select r.*
    on conflict (id) do update set
      name_en = excluded.name_en, name_bn = excluded.name_bn,
      description_en = excluded.description_en, description_bn = excluded.description_bn,
      code = excluded.code, is_active = excluded.is_active, kind = excluded.kind, scope = excluded.scope,
      value = excluded.value, max_discount = excluded.max_discount, min_order = excluded.min_order,
      buy_qty = excluded.buy_qty, get_qty = excluded.get_qty, get_percent = excluded.get_percent,
      bundle_qty = excluded.bundle_qty, bundle_price = excluded.bundle_price,
      audience = excluded.audience, tier_id = excluded.tier_id, order_types = excluded.order_types,
      starts_at = excluded.starts_at, ends_at = excluded.ends_at, days_of_week = excluded.days_of_week,
      time_from = excluded.time_from, time_to = excluded.time_to,
      usage_limit = excluded.usage_limit, per_customer_limit = excluded.per_customer_limit,
      combinable = excluded.combinable, include_combos = excluded.include_combos;
  exception
    when unique_violation then
      raise exception 'Another offer already uses this code';
    when check_violation then
      raise exception 'Check the offer details: %', sqlerrm;
  end;
  if p_id is null then
    update public.promotions set created_by = auth.uid() where id = r.id;
  end if;

  if p_data ? 'item_ids' or p_data ? 'category_ids' or p_id is null then
    delete from public.promotion_targets where promotion_id = r.id;
    if r.scope = 'items' then
      select coalesce(array_agg(distinct x), '{}'::uuid[]) into v_ids
        from (select public.safe_uuid(e) as x from jsonb_array_elements_text(coalesce(p_data -> 'item_ids', '[]'::jsonb)) e) s where x is not null;
      insert into public.promotion_targets (promotion_id, target_kind, target_id)
      select r.id, 'item', i.id from public.menu_items i where i.id = any (v_ids) and i.business_id = p_business_id;
    elsif r.scope = 'categories' then
      select coalesce(array_agg(distinct x), '{}'::uuid[]) into v_ids
        from (select public.safe_uuid(e) as x from jsonb_array_elements_text(coalesce(p_data -> 'category_ids', '[]'::jsonb)) e) s where x is not null;
      insert into public.promotion_targets (promotion_id, target_kind, target_id)
      select r.id, 'category', c.id from public.menu_categories c where c.id = any (v_ids) and c.business_id = p_business_id;
    end if;
    select count(*) into v_n from public.promotion_targets where promotion_id = r.id;
    if r.scope in ('items', 'categories') and v_n = 0 then
      raise exception 'Choose what this offer applies to';
    end if;
  end if;
  if p_data ? 'branch_ids' then
    delete from public.promotion_branches where promotion_id = r.id;
    select coalesce(array_agg(distinct x), '{}'::uuid[]) into v_ids
      from (select public.safe_uuid(e) as x from jsonb_array_elements_text(p_data -> 'branch_ids') e) s where x is not null;
    insert into public.promotion_branches (promotion_id, branch_id)
    select r.id, b.id from public.branches b where b.id = any (v_ids) and b.business_id = p_business_id;
  end if;
  if p_data ? 'customer_ids' then
    delete from public.promotion_customers where promotion_id = r.id;
    select coalesce(array_agg(distinct x), '{}'::uuid[]) into v_ids
      from (select public.safe_uuid(e) as x from jsonb_array_elements_text(p_data -> 'customer_ids') e) s where x is not null;
    insert into public.promotion_customers (promotion_id, customer_id)
    select r.id, c.id from public.customers c where c.id = any (v_ids) and c.business_id = p_business_id;
  end if;
  if r.audience = 'selected' and not exists (select 1 from public.promotion_customers where promotion_id = r.id) then
    raise exception 'Choose the customers this offer is for';
  end if;

  perform public._log_activity(p_business_id, null, case when p_id is null then 'promotion.created' else 'promotion.updated' end,
    'promotion', r.id, (case when p_id is null then 'Created the offer ' else 'Changed the offer ' end) || coalesce(r.name_en, r.name_bn), '{}'::jsonb);
  return public._promotion_json(r.id);
end;
$$;

create or replace function public.set_promotion_active(p_id uuid, p_active boolean)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  p public.promotions%rowtype;
begin
  select * into p from public.promotions where id = p_id for update;
  if not found or auth.uid() is null or not public.member_has_permission(p.business_id, 'discount.approve') then
    raise exception 'Offer not found';
  end if;
  update public.promotions set is_active = coalesce(p_active, false) where id = p.id;
  perform public._log_activity(p.business_id, null, 'promotion.updated', 'promotion', p.id,
    (case when p_active then 'Resumed the offer ' else 'Paused the offer ' end) || coalesce(p.name_en, p.name_bn), '{}'::jsonb);
  return public._promotion_json(p.id);
end;
$$;

create or replace function public.delete_promotion(p_id uuid)
returns void
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  p public.promotions%rowtype;
begin
  select * into p from public.promotions where id = p_id for update;
  if not found or auth.uid() is null or not public.member_has_permission(p.business_id, 'discount.approve') then
    raise exception 'Offer not found';
  end if;
  if exists (select 1 from public.promotion_redemptions r where r.promotion_id = p.id) then
    raise exception 'This offer was used on orders. Pause it instead, so the reports keep it';
  end if;
  delete from public.promotions where id = p.id;
  perform public._log_activity(p.business_id, null, 'promotion.deleted', 'promotion', p.id,
    'Deleted the offer ' || coalesce(p.name_en, p.name_bn), '{}'::jsonb);
end;
$$;

-- ----------------------------------------------------------------------------
-- Combos
-- ----------------------------------------------------------------------------
create or replace function public._combo_json(p_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = public
as $$
  select to_jsonb(c) || jsonb_build_object(
    'branch_ids', coalesce((select jsonb_agg(b.branch_id) from public.combo_branches b where b.combo_id = c.id), '[]'::jsonb),
    'slots', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', s.id, 'name_en', s.name_en, 'name_bn', s.name_bn,
               'min_select', s.min_select, 'max_select', s.max_select, 'sort_order', s.sort_order,
               'items', coalesce((
                 select jsonb_agg(jsonb_build_object(
                          'id', si.id, 'item_id', si.item_id, 'quantity', si.quantity,
                          'extra_price', si.extra_price, 'option_ids', to_jsonb(si.option_ids),
                          'is_default', si.is_default, 'name_en', i.name_en, 'name_bn', i.name_bn,
                          'price', i.price, 'image_url', i.image_urls[1],
                          'is_available', i.is_active and i.deleted_at is null
                                          and not (i.is_sold_out and (i.sold_out_until is null or i.sold_out_until > now())))
                          order by si.sort_order, si.id)
                   from public.combo_slot_items si join public.menu_items i on i.id = si.item_id
                  where si.slot_id = s.id), '[]'::jsonb))
             order by s.sort_order, s.created_at)
        from public.combo_slots s where s.combo_id = c.id), '[]'::jsonb),
    -- What the same dishes cost on their own (the usual choices), to show the saving.
    'list_price', coalesce((
      select sum(x.p) from (
        select (select coalesce(sum(pick.price * pick.quantity), 0) from (
                  select i.price, si.quantity,
                         row_number() over (order by si.is_default desc, si.sort_order, si.id) as rn
                    from public.combo_slot_items si join public.menu_items i on i.id = si.item_id
                   where si.slot_id = s.id) pick
                 where pick.rn <= greatest(s.min_select, 1)) as p
          from public.combo_slots s where s.combo_id = c.id and s.min_select >= 1) x), 0))
  from public.combos c
  where c.id = p_id;
$$;

create or replace function public.list_combos(p_business_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  if auth.uid() is null or not public.member_has_permission(p_business_id, 'operations.manage') then
    raise exception 'You do not have permission to manage combos';
  end if;
  return coalesce((select jsonb_agg(public._combo_json(c.id) order by c.sort_order, c.created_at)
                     from public.combos c where c.business_id = p_business_id), '[]'::jsonb);
end;
$$;

-- p_data: combo fields, branch_ids and
--   slots: [{id?, name_en, name_bn, min_select, max_select,
--            items: [{item_id, quantity, extra_price, option_ids, is_default}]}]
create or replace function public.save_combo(p_business_id uuid, p_id uuid, p_data jsonb)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  ex public.combos%rowtype;
  r public.combos%rowtype;
  v_defaults constant jsonb := '{"kind":"combo","is_active":true,"sort_order":0,"days_of_week":[],
    "order_types":["dine_in","takeaway","delivery"]}'::jsonb;
  v_slot jsonb;
  v_item jsonb;
  v_slot_id uuid;
  v_keep uuid[] := '{}';
  v_pos int := 0;
  v_ipos int;
  v_item_id uuid;
  v_opts uuid[];
  v_ids uuid[];
  v_slots jsonb;
  v_mi public.menu_items%rowtype;
  v_missing text;
begin
  if auth.uid() is null or not public.member_has_permission(p_business_id, 'operations.manage') then
    raise exception 'You do not have permission to manage combos';
  end if;
  if p_data is null or jsonb_typeof(p_data) <> 'object' then
    raise exception 'Nothing to save';
  end if;
  v_slots := p_data -> 'slots';
  if v_slots is null and p_id is null then
    raise exception 'Add at least one choice to the combo';
  end if;
  if v_slots is not null and (jsonb_typeof(v_slots) <> 'array' or jsonb_array_length(v_slots) = 0) then
    raise exception 'Add at least one choice to the combo';
  end if;

  if p_id is not null then
    select * into ex from public.combos where id = p_id and business_id = p_business_id for update;
    if not found then
      raise exception 'Combo not found';
    end if;
    r := jsonb_populate_record(ex, p_data - 'slots');
  else
    r := jsonb_populate_record(null::public.combos, v_defaults || (p_data - 'slots'));
  end if;
  r.business_id := p_business_id;
  r.id := coalesce(p_id, gen_random_uuid());
  r.created_at := coalesce(r.created_at, now());
  r.updated_at := now();
  r.name_en := nullif(btrim(coalesce(r.name_en, '')), '');
  r.name_bn := nullif(btrim(coalesce(r.name_bn, '')), '');
  r.description_en := nullif(btrim(coalesce(r.description_en, '')), '');
  r.description_bn := nullif(btrim(coalesce(r.description_bn, '')), '');
  if r.name_en is null and r.name_bn is null then raise exception 'Give the combo a name'; end if;
  if r.price is null or r.price < 0 then raise exception 'Enter the price of the combo'; end if;
  if r.starts_at is not null and r.ends_at is not null and r.ends_at <= r.starts_at then
    raise exception 'The end of the combo must be after its start';
  end if;
  if (r.time_from is null) <> (r.time_to is null) then
    raise exception 'Set both the start and the end of the time window';
  end if;

  begin
    insert into public.combos select r.*
    on conflict (id) do update set
      name_en = excluded.name_en, name_bn = excluded.name_bn,
      description_en = excluded.description_en, description_bn = excluded.description_bn,
      image_url = excluded.image_url, kind = excluded.kind, price = excluded.price, serves = excluded.serves,
      is_active = excluded.is_active, sort_order = excluded.sort_order, order_types = excluded.order_types,
      starts_at = excluded.starts_at, ends_at = excluded.ends_at, days_of_week = excluded.days_of_week,
      time_from = excluded.time_from, time_to = excluded.time_to;
  exception when check_violation then
    raise exception 'Check the combo details: %', sqlerrm;
  end;

  if v_slots is not null then
    for v_slot in select value from jsonb_array_elements(v_slots) loop
      v_pos := v_pos + 1;
      if coalesce(btrim(v_slot ->> 'name_en'), '') = '' and coalesce(btrim(v_slot ->> 'name_bn'), '') = '' then
        raise exception 'Give each choice a name, for example "Choose a drink"';
      end if;
      if jsonb_typeof(v_slot -> 'items') <> 'array' or jsonb_array_length(v_slot -> 'items') = 0 then
        raise exception 'Add at least one dish to each choice';
      end if;
      v_slot_id := public.safe_uuid(v_slot ->> 'id');
      if v_slot_id is not null and not exists (select 1 from public.combo_slots where id = v_slot_id and combo_id = r.id) then
        v_slot_id := null;
      end if;
      begin
        if v_slot_id is null then
          insert into public.combo_slots (combo_id, name_en, name_bn, min_select, max_select, sort_order)
          values (r.id, nullif(btrim(v_slot ->> 'name_en'), ''), nullif(btrim(v_slot ->> 'name_bn'), ''),
                  coalesce(public.safe_int(v_slot ->> 'min_select'), 1), coalesce(public.safe_int(v_slot ->> 'max_select'), 1), v_pos)
          returning id into v_slot_id;
        else
          update public.combo_slots
             set name_en = nullif(btrim(v_slot ->> 'name_en'), ''), name_bn = nullif(btrim(v_slot ->> 'name_bn'), ''),
                 min_select = coalesce(public.safe_int(v_slot ->> 'min_select'), 1),
                 max_select = coalesce(public.safe_int(v_slot ->> 'max_select'), 1), sort_order = v_pos
           where id = v_slot_id;
        end if;
      exception when check_violation then
        raise exception 'Check the choices: the most a guest can pick must not be less than the fewest';
      end;
      v_keep := v_keep || v_slot_id;

      delete from public.combo_slot_items where slot_id = v_slot_id;
      v_ipos := 0;
      for v_item in select value from jsonb_array_elements(v_slot -> 'items') loop
        v_ipos := v_ipos + 1;
        v_item_id := public.safe_uuid(v_item ->> 'item_id');
        select * into v_mi from public.menu_items where id = v_item_id and business_id = p_business_id and deleted_at is null;
        if not found then
          raise exception 'A dish in this combo no longer exists';
        end if;
        select coalesce(array_agg(distinct o.id), '{}'::uuid[]) into v_opts
          from (select public.safe_uuid(e) as id from jsonb_array_elements_text(
                  case when jsonb_typeof(v_item -> 'option_ids') = 'array' then v_item -> 'option_ids' else '[]'::jsonb end) e) x
          join public.item_options o on o.id = x.id
          join public.item_option_groups g on g.id = o.group_id and g.item_id = v_mi.id;
        -- A dish with a required choice (a size) needs that choice settled inside the combo.
        select string_agg(coalesce(g.name_en, g.name_bn), ', ') into v_missing
          from public.item_option_groups g
         where g.item_id = v_mi.id and (g.is_required or g.min_select > 0)
           and not exists (select 1 from public.item_options o where o.group_id = g.id and o.id = any (v_opts));
        if v_missing is not null then
          raise exception '% needs a choice for: %', coalesce(v_mi.name_en, v_mi.name_bn), v_missing;
        end if;
        begin
          insert into public.combo_slot_items (slot_id, item_id, quantity, extra_price, option_ids, is_default, sort_order)
          values (v_slot_id, v_mi.id, coalesce(public.safe_int(v_item ->> 'quantity'), 1),
                  coalesce(nullif(v_item ->> 'extra_price', '')::numeric, 0), v_opts,
                  coalesce((v_item ->> 'is_default')::boolean, false), v_ipos);
        exception
          when unique_violation then raise exception 'A dish appears twice in the same choice';
          when check_violation then raise exception 'Check the quantity and the extra price of the dishes';
        end;
      end loop;
    end loop;
    delete from public.combo_slots where combo_id = r.id and not (id = any (v_keep));
  end if;

  if p_data ? 'branch_ids' then
    delete from public.combo_branches where combo_id = r.id;
    select coalesce(array_agg(distinct x), '{}'::uuid[]) into v_ids
      from (select public.safe_uuid(e) as x from jsonb_array_elements_text(p_data -> 'branch_ids') e) s where x is not null;
    insert into public.combo_branches (combo_id, branch_id)
    select r.id, b.id from public.branches b where b.id = any (v_ids) and b.business_id = p_business_id;
  end if;

  perform public._log_activity(p_business_id, null, case when p_id is null then 'combo.created' else 'combo.updated' end,
    'combo', r.id, (case when p_id is null then 'Created the combo ' else 'Changed the combo ' end) || coalesce(r.name_en, r.name_bn), '{}'::jsonb);
  return public._combo_json(r.id);
end;
$$;

create or replace function public.set_combo_active(p_id uuid, p_active boolean)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  c public.combos%rowtype;
begin
  select * into c from public.combos where id = p_id for update;
  if not found or auth.uid() is null or not public.member_has_permission(c.business_id, 'operations.manage') then
    raise exception 'Combo not found';
  end if;
  update public.combos set is_active = coalesce(p_active, false) where id = c.id;
  return public._combo_json(c.id);
end;
$$;

create or replace function public.delete_combo(p_id uuid)
returns void
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  c public.combos%rowtype;
begin
  select * into c from public.combos where id = p_id for update;
  if not found or auth.uid() is null or not public.member_has_permission(c.business_id, 'operations.manage') then
    raise exception 'Combo not found';
  end if;
  delete from public.combos where id = c.id;
  perform public._log_activity(c.business_id, null, 'combo.deleted', 'combo', c.id,
    'Deleted the combo ' || coalesce(c.name_en, c.name_bn), '{}'::jsonb);
end;
$$;

-- The combos a branch sells right now, for the customer menu and the staff order builder.
create or replace function public.get_combos(p_branch_id uuid, p_order_type text default null)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_business uuid := public.business_of_branch(p_branch_id);
  v_tz text;
begin
  if v_business is null then
    return '[]'::jsonb;
  end if;
  select timezone into v_tz from public.businesses where id = v_business;
  return coalesce((
    select jsonb_agg(public._combo_json(c.id) order by c.sort_order, c.created_at)
      from public.combos c
     where c.business_id = v_business and c.is_active
       and (not exists (select 1 from public.combo_branches b where b.combo_id = c.id)
            or exists (select 1 from public.combo_branches b where b.combo_id = c.id and b.branch_id = p_branch_id))
       and (p_order_type is null or p_order_type = any (c.order_types))
       and public._window_status(c.starts_at, c.ends_at, c.days_of_week, c.time_from, c.time_to, now(), v_tz) = 'ok'
       and exists (select 1 from public.combo_slots s where s.combo_id = c.id)), '[]'::jsonb);
end;
$$;

-- ----------------------------------------------------------------------------
-- Growth settings and loyalty tiers
-- ----------------------------------------------------------------------------
create or replace function public.get_growth_settings(p_business_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  if auth.uid() is null or not public.is_business_member(p_business_id) then
    return jsonb_build_object('error', 'not_found');
  end if;
  return jsonb_build_object(
    'settings', (select to_jsonb(g) - 'created_at' - 'updated_at' from public.growth_settings g where g.business_id = p_business_id),
    'tiers', coalesce((select jsonb_agg(to_jsonb(t) - 'created_at' order by t.min_points)
                         from public.loyalty_tiers t where t.business_id = p_business_id), '[]'::jsonb),
    'members', (select count(*) from public.customers c where c.business_id = p_business_id and c.verified_at is not null),
    'points_outstanding', (select coalesce(sum(c.loyalty_balance), 0) from public.customers c where c.business_id = p_business_id));
end;
$$;

create or replace function public.save_growth_settings(p_business_id uuid, p_data jsonb)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  g public.growth_settings%rowtype;
  r public.growth_settings%rowtype;
begin
  if auth.uid() is null or not public.member_has_permission(p_business_id, 'business.manage') then
    raise exception 'You do not have permission to change these settings';
  end if;
  select * into g from public.growth_settings where business_id = p_business_id for update;
  if not found then
    insert into public.growth_settings (business_id) values (p_business_id);
    select * into g from public.growth_settings where business_id = p_business_id for update;
  end if;
  r := jsonb_populate_record(g, coalesce(p_data, '{}'::jsonb));
  begin
    update public.growth_settings set
      accounts_enabled = r.accounts_enabled, feedback_enabled = r.feedback_enabled,
      feedback_moderation = r.feedback_moderation, reviews_public = r.reviews_public,
      loyalty_enabled = r.loyalty_enabled, earn_per = r.earn_per, earn_points = r.earn_points,
      redeem_value = r.redeem_value, min_redeem_points = r.min_redeem_points,
      max_redeem_percent = r.max_redeem_percent, birthday_bonus_points = r.birthday_bonus_points
     where business_id = p_business_id;
  exception when check_violation then
    raise exception 'Check the numbers: %', sqlerrm;
  end;
  perform public._log_activity(p_business_id, null, 'growth.settings', 'business', p_business_id,
    'Changed customer account, feedback or loyalty settings', '{}'::jsonb);
  return public.get_growth_settings(p_business_id);
end;
$$;

-- p_tiers: [{id?, name_en, name_bn, min_points, earn_multiplier, perk_en, perk_bn}] replaces the list
create or replace function public.save_loyalty_tiers(p_business_id uuid, p_tiers jsonb)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  v_t jsonb;
  v_id uuid;
  v_keep uuid[] := '{}';
begin
  if auth.uid() is null or not public.member_has_permission(p_business_id, 'business.manage') then
    raise exception 'You do not have permission to change these settings';
  end if;
  if p_tiers is null or jsonb_typeof(p_tiers) <> 'array' or jsonb_array_length(p_tiers) > 8 then
    raise exception 'A business can have up to 8 tiers';
  end if;
  -- Move the minimums out of the way so tiers can swap places inside one save.
  update public.loyalty_tiers set min_points = min_points + 1000000000 where business_id = p_business_id;
  begin
    for v_t in select value from jsonb_array_elements(p_tiers) loop
      v_id := public.safe_uuid(v_t ->> 'id');
      if v_id is not null and not exists (select 1 from public.loyalty_tiers where id = v_id and business_id = p_business_id) then
        v_id := null;
      end if;
      if v_id is null then
        insert into public.loyalty_tiers (business_id, name_en, name_bn, min_points, earn_multiplier, perk_en, perk_bn)
        values (p_business_id, nullif(btrim(v_t ->> 'name_en'), ''), nullif(btrim(v_t ->> 'name_bn'), ''),
                coalesce(public.safe_int(v_t ->> 'min_points'), 0), coalesce(nullif(v_t ->> 'earn_multiplier', '')::numeric, 1),
                nullif(btrim(v_t ->> 'perk_en'), ''), nullif(btrim(v_t ->> 'perk_bn'), ''))
        returning id into v_id;
      else
        update public.loyalty_tiers
           set name_en = nullif(btrim(v_t ->> 'name_en'), ''), name_bn = nullif(btrim(v_t ->> 'name_bn'), ''),
               min_points = coalesce(public.safe_int(v_t ->> 'min_points'), 0),
               earn_multiplier = coalesce(nullif(v_t ->> 'earn_multiplier', '')::numeric, 1),
               perk_en = nullif(btrim(v_t ->> 'perk_en'), ''), perk_bn = nullif(btrim(v_t ->> 'perk_bn'), '')
         where id = v_id;
      end if;
      v_keep := v_keep || v_id;
    end loop;
  exception
    when unique_violation then raise exception 'Two tiers need different point levels';
    when check_violation then raise exception 'Check the tiers: each needs a name and at least 1 point';
  end;
  if exists (select 1 from public.promotions p
              where p.business_id = p_business_id and p.tier_id is not null and not (p.tier_id = any (v_keep))) then
    raise exception 'An offer is meant for a tier you removed. Change the offer first';
  end if;
  delete from public.loyalty_tiers where business_id = p_business_id and not (id = any (v_keep));
  return public.get_growth_settings(p_business_id);
end;
$$;

-- ----------------------------------------------------------------------------
-- A discount on an order that already exists (at the counter, when the bill is asked for)
--   p_type 'percent' or 'fixed'; a value of 0 removes the discount.
-- ----------------------------------------------------------------------------
create or replace function public.set_order_discount(
  p_order_id uuid, p_type text, p_value numeric, p_reason text
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  o public.orders%rowtype;
  v_reason text := nullif(left(btrim(coalesce(p_reason, '')), 200), '');
  v_amount numeric := 0;
  v_room numeric;
  v_disc numeric;
  v_tot record;
begin
  select * into o from public.orders where id = p_order_id for update;
  if not found or auth.uid() is null or not public.member_has_permission(o.business_id, 'discount.approve')
     or not public.can_access_branch(o.branch_id) then
    raise exception 'You do not have permission to give discounts';
  end if;
  if o.status in ('completed', 'cancelled', 'rejected') then
    raise exception 'This order is closed';
  end if;
  if coalesce(p_value, 0) < 0 then
    raise exception 'The discount cannot be negative';
  end if;
  if coalesce(p_value, 0) > 0 then
    if p_type not in ('percent', 'fixed') then
      raise exception 'Choose a percentage or an amount';
    end if;
    if v_reason is null then
      raise exception 'Give a reason for the discount';
    end if;
    v_room := greatest(o.subtotal - o.promo_discount - o.loyalty_discount, 0);
    v_amount := case when p_type = 'percent' then round(v_room * least(p_value, 100) / 100, 2) else p_value end;
    if v_amount > v_room then
      raise exception 'The discount is more than the order costs';
    end if;
  end if;
  v_disc := o.promo_discount + o.loyalty_discount + v_amount;
  select * into v_tot
    from public._order_totals(o.subtotal, v_disc, o.service_rate, o.tax_rate, o.tax_mode, o.delivery_charge);
  if v_tot.total < o.amount_paid - o.amount_refunded then
    raise exception 'The guest has already paid more than the new total. Refund first';
  end if;
  update public.orders
     set manual_discount = v_amount, manual_discount_reason = case when v_amount > 0 then v_reason end,
         discount_total = v_disc, service_charge = v_tot.service_charge, tax_total = v_tot.tax_total, total = v_tot.total
   where id = o.id;
  perform public._refresh_order_payment(o.id);
  perform public._add_order_event(o.id, o.business_id, 'discount', null, null, 'staff', auth.uid(),
    case when v_amount > 0 then 'Discount given: ' || v_reason else 'Discount removed' end,
    jsonb_build_object('amount', v_amount, 'reason', v_reason, 'total_before', o.total, 'total_after', v_tot.total));
  perform public._log_activity(o.business_id, o.branch_id, 'order.discount', 'order', o.id,
    case when v_amount > 0 then 'Gave a discount of ' || v_amount || ' on order #' || o.order_no
         else 'Removed the discount on order #' || o.order_no end,
    jsonb_build_object('amount', v_amount, 'reason', v_reason));
  return public._order_view(o.id, true);
end;
$$;

-- ----------------------------------------------------------------------------
-- Customers (staff)
-- ----------------------------------------------------------------------------
create or replace function public.adjust_loyalty_points(p_customer_id uuid, p_points int, p_note text)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  c public.customers%rowtype;
  v_note text := nullif(left(btrim(coalesce(p_note, '')), 200), '');
  v_bal int;
begin
  select * into c from public.customers where id = p_customer_id;
  if not found or auth.uid() is null or not public.member_has_permission(c.business_id, 'discount.approve') then
    raise exception 'Customer not found';
  end if;
  if coalesce(p_points, 0) = 0 or abs(p_points) > 100000 then
    raise exception 'Enter the points to add or take off';
  end if;
  if v_note is null then
    raise exception 'Give a reason';
  end if;
  if c.loyalty_balance + p_points < 0 then
    raise exception 'The customer only has % points', c.loyalty_balance;
  end if;
  v_bal := public._loyalty_post(c.id, 'adjust', p_points, null, v_note, null, auth.uid());
  perform public._log_activity(c.business_id, null, 'loyalty.adjusted', 'customer', c.id,
    'Changed the points of a customer by ' || p_points, jsonb_build_object('points', p_points, 'note', v_note));
  return jsonb_build_object('balance', v_bal);
end;
$$;

create or replace function public.list_customers(
  p_business_id uuid,
  p_search text default null,
  p_sort text default 'recent',
  p_consent_only boolean default false,
  p_limit int default 50,
  p_offset int default 0
)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_search text := nullif(btrim(coalesce(p_search, '')), '');
  v_limit int := greatest(1, least(coalesce(p_limit, 50), 200));
  v_total int;
  v_rows jsonb;
begin
  if auth.uid() is null or not public.member_has_permission(p_business_id, 'customers.contact') then
    raise exception 'You do not have permission to see customers';
  end if;
  with stats as (
    select c.*,
           (select count(*) from public.orders o where o.customer_id = c.id
               and o.status not in ('cancelled', 'rejected', 'pending_payment') and public.can_access_branch(o.branch_id)) as orders_count,
           (select coalesce(sum(o.total), 0) from public.orders o where o.customer_id = c.id
               and o.status not in ('cancelled', 'rejected', 'pending_payment') and public.can_access_branch(o.branch_id)) as total_spent,
           (select max(o.placed_at) from public.orders o where o.customer_id = c.id
               and o.status not in ('cancelled', 'rejected', 'pending_payment') and public.can_access_branch(o.branch_id)) as last_order_at
      from public.customers c
     where c.business_id = p_business_id
       and (not p_consent_only or c.marketing_consent)
       and (v_search is null or c.phone like '%' || regexp_replace(v_search, '[^0-9]', '', 'g') || '%' and regexp_replace(v_search, '[^0-9]', '', 'g') <> ''
            or lower(coalesce(c.name, '')) like '%' || lower(v_search) || '%')
  ), numbered as (
    select s.*, count(*) over () as full_count
      from stats s
     order by
       case when p_sort = 'spent' then s.total_spent end desc nulls last,
       case when p_sort = 'orders' then s.orders_count end desc nulls last,
       case when p_sort = 'points' then s.loyalty_balance end desc nulls last,
       case when p_sort = 'name' then lower(coalesce(s.name, '')) end asc nulls last,
       s.last_order_at desc nulls last, s.created_at desc
     limit v_limit offset greatest(coalesce(p_offset, 0), 0)
  )
  select coalesce(max(n.full_count), 0)::int,
         coalesce(jsonb_agg(jsonb_build_object(
           'id', n.id, 'name', n.name, 'phone', n.phone, 'email', n.email,
           'orders', n.orders_count, 'spent', n.total_spent, 'last_order_at', n.last_order_at,
           'points', n.loyalty_balance, 'lifetime_points', n.loyalty_lifetime,
           'tier', (select coalesce(t.name_en, t.name_bn) from public._loyalty_tier(n.business_id, n.loyalty_lifetime) t),
           'verified', n.verified_at is not null, 'marketing_consent', n.marketing_consent,
           'joined_at', n.created_at)), '[]'::jsonb)
    into v_total, v_rows
    from numbered n;
  return jsonb_build_object('total', v_total, 'customers', v_rows);
end;
$$;

create or replace function public.get_customer_profile(p_customer_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  c public.customers%rowtype;
  v_tier public.loyalty_tiers%rowtype;
begin
  select * into c from public.customers where id = p_customer_id;
  if not found or auth.uid() is null or not public.member_has_permission(c.business_id, 'customers.contact') then
    return jsonb_build_object('error', 'not_found');
  end if;
  v_tier := public._loyalty_tier(c.business_id, c.loyalty_lifetime);
  return jsonb_build_object(
    'customer', jsonb_build_object(
      'id', c.id, 'name', c.name, 'phone', c.phone, 'email', c.email, 'language', c.language,
      'birth_month', c.birth_month, 'birth_day', c.birth_day, 'marketing_consent', c.marketing_consent,
      'verified', c.verified_at is not null, 'notes', c.notes, 'joined_at', c.created_at,
      'points', c.loyalty_balance, 'lifetime_points', c.loyalty_lifetime,
      'tier_name_en', v_tier.name_en, 'tier_name_bn', v_tier.name_bn),
    'stats', (select jsonb_build_object(
                'orders', count(*) filter (where o.status not in ('cancelled', 'rejected', 'pending_payment')),
                'cancelled', count(*) filter (where o.status in ('cancelled', 'rejected')),
                'spent', coalesce(sum(o.total) filter (where o.status not in ('cancelled', 'rejected', 'pending_payment')), 0),
                'average', coalesce(round(avg(o.total) filter (where o.status not in ('cancelled', 'rejected', 'pending_payment')), 2), 0),
                'first_order_at', min(o.placed_at) filter (where o.status not in ('cancelled', 'rejected', 'pending_payment')),
                'last_order_at', max(o.placed_at) filter (where o.status not in ('cancelled', 'rejected', 'pending_payment')))
                from public.orders o where o.customer_id = c.id and public.can_access_branch(o.branch_id)),
    'favourite_dishes', coalesce((
      select jsonb_agg(jsonb_build_object('item_id', x.item_id, 'name_en', x.name_en, 'name_bn', x.name_bn, 'quantity', x.q) order by x.q desc)
        from (select i.item_id, max(i.name_en) as name_en, max(i.name_bn) as name_bn, sum(i.quantity)::int as q
                from public.order_items i join public.orders o on o.id = i.order_id
               where o.customer_id = c.id and not i.is_voided and i.item_id is not null
                 and o.status not in ('cancelled', 'rejected', 'pending_payment') and public.can_access_branch(o.branch_id)
               group by i.item_id order by sum(i.quantity) desc limit 5) x), '[]'::jsonb),
    'recent_orders', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', o.id, 'order_no', o.order_no, 'status', o.status, 'order_type', o.order_type,
               'total', o.total, 'placed_at', o.placed_at, 'branch_id', o.branch_id,
               'branch_name_en', br.name_en, 'branch_name_bn', br.name_bn) order by o.placed_at desc)
        from (select * from public.orders o2 where o2.customer_id = c.id and public.can_access_branch(o2.branch_id)
               order by o2.placed_at desc limit 20) o
        join public.branches br on br.id = o.branch_id), '[]'::jsonb),
    'loyalty', coalesce((
      select jsonb_agg(jsonb_build_object('kind', t.kind, 'points', t.points, 'balance_after', t.balance_after,
                                          'note', t.note, 'order_id', t.order_id, 'created_at', t.created_at) order by t.seq desc)
        from (select * from public.loyalty_transactions lt where lt.customer_id = c.id order by lt.seq desc limit 30) t), '[]'::jsonb),
    'feedback', coalesce((
      select jsonb_agg(jsonb_build_object('id', f.id, 'kind', f.kind, 'rating', f.rating, 'comment', f.comment,
                                          'status', f.status, 'created_at', f.created_at) order by f.created_at desc)
        from (select * from public.feedback fb where fb.customer_id = c.id order by fb.created_at desc limit 10) f), '[]'::jsonb));
end;
$$;

create or replace function public.update_customer_note(p_customer_id uuid, p_notes text)
returns void
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  c public.customers%rowtype;
begin
  select * into c from public.customers where id = p_customer_id;
  if not found or auth.uid() is null or not public.member_has_permission(c.business_id, 'customers.contact') then
    raise exception 'Customer not found';
  end if;
  update public.customers set notes = nullif(left(btrim(coalesce(p_notes, '')), 500), '') where id = c.id;
end;
$$;

-- ----------------------------------------------------------------------------
-- Feedback (staff)
-- ----------------------------------------------------------------------------
create or replace function public.list_feedback(
  p_business_id uuid,
  p_kind text default null,
  p_status text default null,
  p_branch_id uuid default null,
  p_limit int default 50,
  p_offset int default 0
)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_limit int := greatest(1, least(coalesce(p_limit, 50), 200));
begin
  if auth.uid() is null or not public.member_has_permission(p_business_id, 'customers.contact') then
    raise exception 'You do not have permission to see feedback';
  end if;
  return jsonb_build_object(
    'total', (select count(*) from public.feedback f
               where f.business_id = p_business_id and (p_kind is null or f.kind = p_kind)
                 and (p_status is null or f.status = p_status) and (p_branch_id is null or f.branch_id = p_branch_id)
                 and (f.branch_id is null or public.can_access_branch(f.branch_id))),
    'items', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', x.id, 'kind', x.kind, 'rating', x.rating, 'food_rating', x.food_rating,
               'service_rating', x.service_rating, 'comment', x.comment, 'status', x.status,
               'reply', x.reply, 'replied_at', x.replied_at, 'created_at', x.created_at,
               'customer_name', x.customer_name, 'customer_phone', x.customer_phone,
               'order_id', x.order_id, 'order_no', o.order_no, 'branch_id', x.branch_id,
               'branch_name_en', br.name_en, 'branch_name_bn', br.name_bn) order by x.created_at desc)
        from (select * from public.feedback f
               where f.business_id = p_business_id and (p_kind is null or f.kind = p_kind)
                 and (p_status is null or f.status = p_status) and (p_branch_id is null or f.branch_id = p_branch_id)
                 and (f.branch_id is null or public.can_access_branch(f.branch_id))
               order by f.created_at desc limit v_limit offset greatest(coalesce(p_offset, 0), 0)) x
        left join public.orders o on o.id = x.order_id
        left join public.branches br on br.id = x.branch_id), '[]'::jsonb));
end;
$$;

create or replace function public.reply_feedback(p_id uuid, p_reply text, p_status text default null)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  f public.feedback%rowtype;
  v_reply text := nullif(left(btrim(coalesce(p_reply, '')), 1000), '');
  v_status text;
begin
  select * into f from public.feedback where id = p_id for update;
  if not found or auth.uid() is null or not public.member_has_permission(f.business_id, 'customers.contact')
     or (f.branch_id is not null and not public.can_access_branch(f.branch_id)) then
    raise exception 'Feedback not found';
  end if;
  if v_reply is null then
    raise exception 'Write a reply';
  end if;
  v_status := coalesce(p_status, case when f.kind = 'review' then f.status else 'in_progress' end);
  if (f.kind = 'review' and v_status not in ('pending', 'published', 'hidden'))
     or (f.kind <> 'review' and v_status not in ('open', 'in_progress', 'resolved')) then
    raise exception 'That status does not fit this feedback';
  end if;
  update public.feedback
     set reply = v_reply, replied_at = now(), replied_by = auth.uid(), status = v_status
   where id = f.id;
  return jsonb_build_object('id', f.id, 'status', v_status, 'reply', v_reply);
end;
$$;

create or replace function public.set_feedback_status(p_id uuid, p_status text)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  f public.feedback%rowtype;
begin
  select * into f from public.feedback where id = p_id for update;
  if not found or auth.uid() is null or not public.member_has_permission(f.business_id, 'customers.contact')
     or (f.branch_id is not null and not public.can_access_branch(f.branch_id)) then
    raise exception 'Feedback not found';
  end if;
  if (f.kind = 'review' and p_status not in ('pending', 'published', 'hidden'))
     or (f.kind <> 'review' and p_status not in ('open', 'in_progress', 'resolved')) then
    raise exception 'That status does not fit this feedback';
  end if;
  update public.feedback set status = p_status where id = f.id;
  return jsonb_build_object('id', f.id, 'status', p_status);
end;
$$;

create or replace function public.get_feedback_summary(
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
  v_from timestamptz := coalesce(p_from, now() - interval '30 days');
  v_to timestamptz := coalesce(p_to, now() + interval '1 day');
begin
  if auth.uid() is null or not public.member_has_permission(p_business_id, 'customers.contact') then
    raise exception 'You do not have permission to see feedback';
  end if;
  return jsonb_build_object(
    'reviews', (select count(*) from public.feedback f where f.business_id = p_business_id and f.kind = 'review'
                   and f.status <> 'hidden' and f.created_at >= v_from and f.created_at < v_to
                   and (p_branch_id is null or f.branch_id = p_branch_id) and (f.branch_id is null or public.can_access_branch(f.branch_id))),
    'average', (select round(avg(f.rating), 2) from public.feedback f where f.business_id = p_business_id and f.kind = 'review'
                   and f.status <> 'hidden' and f.created_at >= v_from and f.created_at < v_to
                   and (p_branch_id is null or f.branch_id = p_branch_id) and (f.branch_id is null or public.can_access_branch(f.branch_id))),
    'food_average', (select round(avg(f.food_rating), 2) from public.feedback f where f.business_id = p_business_id and f.kind = 'review'
                   and f.status <> 'hidden' and f.created_at >= v_from and f.created_at < v_to
                   and (p_branch_id is null or f.branch_id = p_branch_id) and (f.branch_id is null or public.can_access_branch(f.branch_id))),
    'service_average', (select round(avg(f.service_rating), 2) from public.feedback f where f.business_id = p_business_id and f.kind = 'review'
                   and f.status <> 'hidden' and f.created_at >= v_from and f.created_at < v_to
                   and (p_branch_id is null or f.branch_id = p_branch_id) and (f.branch_id is null or public.can_access_branch(f.branch_id))),
    'distribution', (select jsonb_build_object(
                       '1', count(*) filter (where f.rating = 1), '2', count(*) filter (where f.rating = 2),
                       '3', count(*) filter (where f.rating = 3), '4', count(*) filter (where f.rating = 4),
                       '5', count(*) filter (where f.rating = 5))
                       from public.feedback f where f.business_id = p_business_id and f.kind = 'review'
                        and f.status <> 'hidden' and f.created_at >= v_from and f.created_at < v_to
                        and (p_branch_id is null or f.branch_id = p_branch_id) and (f.branch_id is null or public.can_access_branch(f.branch_id))),
    'pending_reviews', (select count(*) from public.feedback f where f.business_id = p_business_id and f.kind = 'review'
                          and f.status = 'pending' and (f.branch_id is null or public.can_access_branch(f.branch_id))),
    'open_complaints', (select count(*) from public.feedback f where f.business_id = p_business_id and f.kind <> 'review'
                          and f.status in ('open', 'in_progress') and (f.branch_id is null or public.can_access_branch(f.branch_id))),
    'branches', coalesce((
      select jsonb_agg(jsonb_build_object('branch_id', x.branch_id, 'name_en', x.name_en, 'name_bn', x.name_bn,
                                          'reviews', x.n, 'average', x.avg_rating) order by x.avg_rating desc nulls last)
        from (select br.id as branch_id, br.name_en, br.name_bn, count(f.id) as n, round(avg(f.rating), 2) as avg_rating
                from public.branches br
                left join public.feedback f on f.branch_id = br.id and f.kind = 'review' and f.status <> 'hidden'
                                            and f.created_at >= v_from and f.created_at < v_to
               where br.business_id = p_business_id and public.can_access_branch(br.id)
               group by br.id, br.name_en, br.name_bn) x), '[]'::jsonb));
end;
$$;

-- ----------------------------------------------------------------------------
-- Customers: what a branch offers (public)
-- ----------------------------------------------------------------------------
create or replace function public.get_growth_options(p_branch_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_business uuid := public.business_of_branch(p_branch_id);
  g public.growth_settings%rowtype;
  v_tz text;
begin
  if v_business is null then
    return jsonb_build_object('accounts_enabled', false);
  end if;
  select * into g from public.growth_settings where business_id = v_business;
  select timezone into v_tz from public.businesses where id = v_business;
  return jsonb_build_object(
    'business_id', v_business,
    'accounts_enabled', coalesce(g.accounts_enabled, false),
    'feedback_enabled', coalesce(g.feedback_enabled, false),
    'loyalty', case when coalesce(g.loyalty_enabled, false) then jsonb_build_object(
        'enabled', true, 'earn_per', g.earn_per, 'earn_points', g.earn_points, 'redeem_value', g.redeem_value,
        'min_redeem_points', g.min_redeem_points, 'max_redeem_percent', g.max_redeem_percent,
        'birthday_bonus_points', g.birthday_bonus_points,
        'tiers', coalesce((select jsonb_agg(jsonb_build_object(
                   'name_en', t.name_en, 'name_bn', t.name_bn, 'min_points', t.min_points,
                   'earn_multiplier', t.earn_multiplier, 'perk_en', t.perk_en, 'perk_bn', t.perk_bn) order by t.min_points)
                   from public.loyalty_tiers t where t.business_id = v_business), '[]'::jsonb))
      else jsonb_build_object('enabled', false) end,
    -- Offers that apply by themselves are shown to everyone. Codes stay secret.
    'offers', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', p.id, 'name_en', p.name_en, 'name_bn', p.name_bn,
               'description_en', p.description_en, 'description_bn', p.description_bn,
               'kind', p.kind, 'value', p.value, 'min_order', p.min_order, 'audience', p.audience,
               'order_types', to_jsonb(p.order_types), 'ends_at', p.ends_at) order by p.created_at)
        from public.promotions p
       where p.business_id = v_business and p.is_active and p.code is null
         and (not exists (select 1 from public.promotion_branches b where b.promotion_id = p.id)
              or exists (select 1 from public.promotion_branches b where b.promotion_id = p.id and b.branch_id = p_branch_id))
         and public._window_status(p.starts_at, p.ends_at, p.days_of_week, p.time_from, p.time_to, now(), v_tz) = 'ok'
         and (p.usage_limit is null or (select count(*) from public.promotion_redemptions r
                                         where r.promotion_id = p.id and r.voided_at is null) < p.usage_limit)), '[]'::jsonb),
    'rating', case when coalesce(g.reviews_public, false) then (
        select jsonb_build_object('average', round(avg(f.rating), 1), 'count', count(*))
          from public.feedback f
         where f.business_id = v_business and f.kind = 'review' and f.status = 'published'
           and (f.branch_id is null or f.branch_id = p_branch_id)) end);
end;
$$;

-- ----------------------------------------------------------------------------
-- Customers: sign in with a phone number and an SMS code
-- ----------------------------------------------------------------------------
create or replace function public._code_hash(p_business_id uuid, p_phone text, p_code text)
returns text
language sql
immutable
as $$
  select encode(sha256(convert_to(p_business_id::text || ':' || p_phone || ':' || p_code, 'utf8')), 'hex');
$$;

create or replace function public.request_customer_code(p_business_id uuid, p_phone text, p_language text default 'bn')
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  g public.growth_settings%rowtype;
  v_phone text := public.normalize_bd_phone(p_phone);
  v_code text;
  b public.businesses%rowtype;
  v_last timestamptz;
  v_recent int;
begin
  select * into g from public.growth_settings where business_id = p_business_id;
  if not found or not g.accounts_enabled then
    return jsonb_build_object('ok', false, 'error', 'accounts_disabled');
  end if;
  if v_phone is null then
    return jsonb_build_object('ok', false, 'error', 'phone_invalid');
  end if;
  select max(created_at), count(*) filter (where created_at > now() - interval '1 hour')
    into v_last, v_recent
    from public.customer_login_codes where business_id = p_business_id and phone = v_phone;
  if v_last is not null and v_last > now() - interval '30 seconds' then
    return jsonb_build_object('ok', false, 'error', 'wait', 'retry_after_sec',
      ceil(extract(epoch from (v_last + interval '30 seconds' - now())))::int);
  end if;
  if v_recent >= 5 then
    return jsonb_build_object('ok', false, 'error', 'too_many_codes');
  end if;
  v_code := lpad(((('x' || substr(replace(gen_random_uuid()::text, '-', ''), 1, 8))::bit(32)::bigint) % 1000000)::text, 6, '0');
  update public.customer_login_codes set consumed_at = now()
   where business_id = p_business_id and phone = v_phone and consumed_at is null;
  insert into public.customer_login_codes (business_id, phone, code_hash, expires_at)
  values (p_business_id, v_phone, public._code_hash(p_business_id, v_phone, v_code), now() + interval '5 minutes');
  select * into b from public.businesses where id = p_business_id;
  insert into public.notification_outbox (business_id, order_id, channel, recipient, template, locale, payload)
  values (p_business_id, null, 'sms', v_phone, 'customer_code', case when p_language = 'en' then 'en' else 'bn' end,
          jsonb_build_object('code', v_code, 'minutes', 5, 'business_name_en', b.name_en, 'business_name_bn', b.name_bn));
  return jsonb_build_object('ok', true, 'expires_in_sec', 300, 'resend_after_sec', 30);
end;
$$;

create or replace function public._customer_json(p_customer_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = public
as $$
  select jsonb_build_object(
    'id', c.id, 'name', c.name, 'phone', c.phone, 'email', c.email, 'language', c.language,
    'birth_month', c.birth_month, 'birth_day', c.birth_day, 'marketing_consent', c.marketing_consent)
    from public.customers c where c.id = p_customer_id;
$$;

create or replace function public.verify_customer_code(
  p_business_id uuid,
  p_phone text,
  p_code text,
  p_name text default null,
  p_marketing_consent boolean default null
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  v_phone text := public.normalize_bd_phone(p_phone);
  lc public.customer_login_codes%rowtype;
  v_cust uuid;
  v_token text;
  v_name text := nullif(left(btrim(coalesce(p_name, '')), 120), '');
begin
  if v_phone is null or p_code is null then
    return jsonb_build_object('ok', false, 'error', 'invalid_code');
  end if;
  select * into lc from public.customer_login_codes
   where business_id = p_business_id and phone = v_phone and consumed_at is null
   order by created_at desc limit 1 for update;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'invalid_code');
  end if;
  if lc.expires_at <= now() then
    return jsonb_build_object('ok', false, 'error', 'expired');
  end if;
  if lc.attempts >= 5 then
    return jsonb_build_object('ok', false, 'error', 'too_many_attempts');
  end if;
  if lc.code_hash <> public._code_hash(p_business_id, v_phone, btrim(p_code)) then
    update public.customer_login_codes set attempts = attempts + 1 where id = lc.id;
    return jsonb_build_object('ok', false, 'error', 'invalid_code');
  end if;
  update public.customer_login_codes set consumed_at = now() where id = lc.id;

  insert into public.customers (business_id, phone, name, verified_at)
  values (p_business_id, v_phone, v_name, now())
  on conflict (business_id, phone) do update
    set verified_at = coalesce(public.customers.verified_at, now()),
        name = coalesce(public.customers.name, excluded.name)
  returning id into v_cust;
  if p_marketing_consent is not null then
    update public.customers
       set marketing_consent = p_marketing_consent, consent_at = now()
     where id = v_cust and marketing_consent is distinct from p_marketing_consent;
  end if;

  v_token := replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');
  insert into public.customer_sessions (business_id, customer_id, token_hash)
  values (p_business_id, v_cust, encode(sha256(convert_to(v_token, 'utf8')), 'hex'));
  return jsonb_build_object('ok', true, 'token', v_token, 'customer', public._customer_json(v_cust));
end;
$$;

create or replace function public.customer_sign_out(p_business_id uuid, p_token text)
returns void
language sql
volatile
security definer
set search_path = public
as $$
  update public.customer_sessions
     set revoked_at = now()
   where business_id = p_business_id and revoked_at is null
     and token_hash = encode(sha256(convert_to(coalesce(p_token, ''), 'utf8')), 'hex');
$$;

create or replace function public.get_customer_account(p_business_id uuid, p_token text)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  v_id uuid := public._customer_from_token(p_business_id, p_token);
  c public.customers%rowtype;
  v_tier public.loyalty_tiers%rowtype;
  v_next public.loyalty_tiers%rowtype;
  g public.growth_settings%rowtype;
begin
  if v_id is null then
    return jsonb_build_object('error', 'not_signed_in');
  end if;
  select * into c from public.customers where id = v_id;
  select * into g from public.growth_settings where business_id = p_business_id;
  update public.customer_sessions set last_seen_at = now()
   where token_hash = encode(sha256(convert_to(p_token, 'utf8')), 'hex');
  v_tier := public._loyalty_tier(p_business_id, c.loyalty_lifetime);
  select * into v_next from public.loyalty_tiers
   where business_id = p_business_id and min_points > c.loyalty_lifetime order by min_points limit 1;
  return jsonb_build_object(
    'customer', public._customer_json(v_id),
    'loyalty', jsonb_build_object(
      'enabled', coalesce(g.loyalty_enabled, false), 'balance', c.loyalty_balance, 'lifetime', c.loyalty_lifetime,
      'tier_name_en', v_tier.name_en, 'tier_name_bn', v_tier.name_bn,
      'next_tier_name_en', v_next.name_en, 'next_tier_name_bn', v_next.name_bn,
      'next_tier_points', case when v_next.id is null then null else v_next.min_points - c.loyalty_lifetime end,
      'transactions', coalesce((
        select jsonb_agg(jsonb_build_object('kind', t.kind, 'points', t.points, 'balance_after', t.balance_after,
                                            'note', t.note, 'created_at', t.created_at) order by t.seq desc)
          from (select * from public.loyalty_transactions lt where lt.customer_id = v_id order by lt.seq desc limit 20) t), '[]'::jsonb)),
    'addresses', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', a.id, 'label', a.label, 'district', a.district, 'thana', a.thana, 'area', a.area,
               'address', a.address, 'instructions', a.instructions, 'is_default', a.is_default)
               order by a.is_default desc, a.created_at)
        from public.customer_addresses a where a.customer_id = v_id), '[]'::jsonb),
    'favourites', coalesce((
      select jsonb_agg(jsonb_build_object('item_id', i.id, 'name_en', i.name_en, 'name_bn', i.name_bn, 'price', i.price)
                       order by f.created_at desc)
        from public.customer_favourites f join public.menu_items i on i.id = f.item_id
       where f.customer_id = v_id and i.deleted_at is null and i.is_active), '[]'::jsonb));
end;
$$;

create or replace function public.update_customer_profile(p_business_id uuid, p_token text, p_data jsonb)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  v_id uuid := public._customer_from_token(p_business_id, p_token);
  c public.customers%rowtype;
  v_month int;
  v_day int;
  v_consent boolean;
begin
  if v_id is null then
    return jsonb_build_object('error', 'not_signed_in');
  end if;
  select * into c from public.customers where id = v_id for update;
  v_month := case when p_data ? 'birth_month' then public.safe_int(p_data ->> 'birth_month') else c.birth_month end;
  v_day := case when p_data ? 'birth_day' then public.safe_int(p_data ->> 'birth_day') else c.birth_day end;
  v_consent := case when p_data ? 'marketing_consent' then coalesce((p_data ->> 'marketing_consent')::boolean, false) else c.marketing_consent end;
  if (v_month is null) <> (v_day is null) then
    return jsonb_build_object('error', 'birthday_incomplete');
  end if;
  if v_month is not null and (v_month not between 1 and 12 or v_day not between 1 and 31) then
    return jsonb_build_object('error', 'birthday_invalid');
  end if;
  update public.customers set
    name = case when p_data ? 'name' then nullif(left(btrim(coalesce(p_data ->> 'name', '')), 120), '') else name end,
    email = case when p_data ? 'email' then nullif(left(btrim(coalesce(p_data ->> 'email', '')), 160), '') else email end,
    language = case when p_data ->> 'language' in ('bn', 'en') then p_data ->> 'language' else language end,
    birth_month = v_month, birth_day = v_day,
    marketing_consent = v_consent,
    consent_at = case when v_consent is distinct from c.marketing_consent then now() else consent_at end
   where id = v_id;
  return jsonb_build_object('customer', public._customer_json(v_id));
end;
$$;

create or replace function public.save_customer_address(p_business_id uuid, p_token text, p_id uuid, p_data jsonb)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  v_cust uuid := public._customer_from_token(p_business_id, p_token);
  v_address text := nullif(left(btrim(coalesce(p_data ->> 'address', '')), 300), '');
  v_default boolean := coalesce((p_data ->> 'is_default')::boolean, false);
  v_id uuid := p_id;
  v_n int;
begin
  if v_cust is null then
    return jsonb_build_object('error', 'not_signed_in');
  end if;
  if v_address is null then
    return jsonb_build_object('error', 'address_required');
  end if;
  if v_id is null then
    select count(*) into v_n from public.customer_addresses where customer_id = v_cust;
    if v_n >= 10 then
      return jsonb_build_object('error', 'too_many_addresses');
    end if;
    -- The first address is the default.
    v_default := v_default or v_n = 0;
  elsif not exists (select 1 from public.customer_addresses where id = v_id and customer_id = v_cust) then
    return jsonb_build_object('error', 'not_found');
  end if;
  if v_default then
    update public.customer_addresses set is_default = false where customer_id = v_cust and is_default and id is distinct from v_id;
  end if;
  if v_id is null then
    insert into public.customer_addresses (customer_id, label, district, thana, area, address, instructions, is_default)
    values (v_cust, nullif(left(btrim(coalesce(p_data ->> 'label', '')), 40), ''),
            nullif(left(btrim(coalesce(p_data ->> 'district', '')), 80), ''),
            nullif(left(btrim(coalesce(p_data ->> 'thana', '')), 80), ''),
            nullif(left(btrim(coalesce(p_data ->> 'area', '')), 120), ''), v_address,
            nullif(left(btrim(coalesce(p_data ->> 'instructions', '')), 300), ''), v_default)
    returning id into v_id;
  else
    update public.customer_addresses set
      label = nullif(left(btrim(coalesce(p_data ->> 'label', '')), 40), ''),
      district = nullif(left(btrim(coalesce(p_data ->> 'district', '')), 80), ''),
      thana = nullif(left(btrim(coalesce(p_data ->> 'thana', '')), 80), ''),
      area = nullif(left(btrim(coalesce(p_data ->> 'area', '')), 120), ''),
      address = v_address,
      instructions = nullif(left(btrim(coalesce(p_data ->> 'instructions', '')), 300), ''),
      is_default = v_default or is_default
     where id = v_id;
  end if;
  return jsonb_build_object('id', v_id);
end;
$$;

create or replace function public.delete_customer_address(p_business_id uuid, p_token text, p_id uuid)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  v_cust uuid := public._customer_from_token(p_business_id, p_token);
  v_was boolean;
begin
  if v_cust is null then
    return jsonb_build_object('error', 'not_signed_in');
  end if;
  delete from public.customer_addresses where id = p_id and customer_id = v_cust returning is_default into v_was;
  if v_was then
    update public.customer_addresses set is_default = true
     where id = (select id from public.customer_addresses where customer_id = v_cust order by created_at limit 1);
  end if;
  return jsonb_build_object('ok', true);
end;
$$;

create or replace function public.toggle_favourite(p_business_id uuid, p_token text, p_item_id uuid)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  v_cust uuid := public._customer_from_token(p_business_id, p_token);
begin
  if v_cust is null then
    return jsonb_build_object('error', 'not_signed_in');
  end if;
  if not exists (select 1 from public.menu_items where id = p_item_id and business_id = p_business_id and deleted_at is null) then
    return jsonb_build_object('error', 'not_found');
  end if;
  if exists (select 1 from public.customer_favourites where customer_id = v_cust and item_id = p_item_id) then
    delete from public.customer_favourites where customer_id = v_cust and item_id = p_item_id;
    return jsonb_build_object('favourite', false);
  end if;
  insert into public.customer_favourites (customer_id, item_id) values (v_cust, p_item_id);
  return jsonb_build_object('favourite', true);
end;
$$;

create or replace function public.list_customer_orders(p_business_id uuid, p_token text, p_limit int default 20)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_cust uuid := public._customer_from_token(p_business_id, p_token);
begin
  if v_cust is null then
    return jsonb_build_object('error', 'not_signed_in');
  end if;
  return jsonb_build_object('orders', coalesce((
    select jsonb_agg(jsonb_build_object(
             'order_no', o.order_no, 'public_token', o.public_token, 'status', o.status, 'order_type', o.order_type,
             'total', o.total, 'currency', o.currency, 'placed_at', o.placed_at,
             'branch_name_en', br.name_en, 'branch_name_bn', br.name_bn, 'branch_slug', br.slug,
             'items', (select coalesce(jsonb_agg(coalesce(i.name_en, i.name_bn) order by i.line_no), '[]'::jsonb)
                         from public.order_items i where i.order_id = o.id and not i.is_voided),
             'reviewed', exists (select 1 from public.feedback f where f.order_id = o.id and f.kind = 'review'))
             order by o.placed_at desc)
      from (select * from public.orders o2 where o2.customer_id = v_cust and o2.business_id = p_business_id
             order by o2.placed_at desc limit greatest(1, least(coalesce(p_limit, 20), 50))) o
      join public.branches br on br.id = o.branch_id), '[]'::jsonb));
end;
$$;

-- The lines of one of the customer's own orders, to order the same again
create or replace function public.get_customer_reorder(p_business_id uuid, p_token text, p_order_token text)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_cust uuid := public._customer_from_token(p_business_id, p_token);
  o public.orders%rowtype;
begin
  if v_cust is null then
    return jsonb_build_object('error', 'not_signed_in');
  end if;
  select * into o from public.orders
   where public_token = btrim(coalesce(p_order_token, '')) and customer_id = v_cust and business_id = p_business_id;
  if not found then
    return jsonb_build_object('error', 'not_found');
  end if;
  return jsonb_build_object('order_type', o.order_type, 'branch_id', o.branch_id, 'lines', public._reorder_lines(o.id));
end;
$$;

-- ----------------------------------------------------------------------------
-- Customers: reviews and complaints (by the secret link of the order)
-- ----------------------------------------------------------------------------
create or replace function public.submit_review(
  p_order_token text,
  p_rating int,
  p_comment text default null,
  p_food_rating int default null,
  p_service_rating int default null
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  o public.orders%rowtype;
  g public.growth_settings%rowtype;
  v_comment text := nullif(left(btrim(coalesce(p_comment, '')), 1000), '');
begin
  select * into o from public.orders where public_token = btrim(coalesce(p_order_token, ''));
  if not found then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  select * into g from public.growth_settings where business_id = o.business_id;
  if not coalesce(g.feedback_enabled, false) then
    return jsonb_build_object('ok', false, 'error', 'feedback_disabled');
  end if;
  if o.status not in ('served', 'completed') then
    return jsonb_build_object('ok', false, 'error', 'too_early');
  end if;
  if p_rating is null or p_rating not between 1 and 5
     or (p_food_rating is not null and p_food_rating not between 1 and 5)
     or (p_service_rating is not null and p_service_rating not between 1 and 5) then
    return jsonb_build_object('ok', false, 'error', 'rating_invalid');
  end if;
  if exists (select 1 from public.feedback where order_id = o.id and kind = 'review') then
    return jsonb_build_object('ok', false, 'error', 'already_reviewed');
  end if;
  insert into public.feedback (business_id, branch_id, order_id, customer_id, kind, rating, food_rating, service_rating,
                               comment, customer_name, customer_phone, status)
  values (o.business_id, o.branch_id, o.id, o.customer_id, 'review', p_rating, p_food_rating, p_service_rating,
          v_comment, o.customer_name, o.customer_phone,
          case when g.feedback_moderation and v_comment is not null then 'pending' else 'published' end);
  return jsonb_build_object('ok', true,
    'status', case when g.feedback_moderation and v_comment is not null then 'pending' else 'published' end);
end;
$$;

create or replace function public.submit_complaint(p_order_token text, p_kind text, p_comment text)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  o public.orders%rowtype;
  g public.growth_settings%rowtype;
  v_comment text := nullif(left(btrim(coalesce(p_comment, '')), 1000), '');
begin
  select * into o from public.orders where public_token = btrim(coalesce(p_order_token, ''));
  if not found then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  select * into g from public.growth_settings where business_id = o.business_id;
  if not coalesce(g.feedback_enabled, false) then
    return jsonb_build_object('ok', false, 'error', 'feedback_disabled');
  end if;
  if p_kind not in ('complaint', 'support') or v_comment is null then
    return jsonb_build_object('ok', false, 'error', 'comment_required');
  end if;
  if (select count(*) from public.feedback f where f.order_id = o.id and f.kind <> 'review'
        and f.created_at > now() - interval '1 day') >= 3 then
    return jsonb_build_object('ok', false, 'error', 'too_many');
  end if;
  insert into public.feedback (business_id, branch_id, order_id, customer_id, kind, comment, customer_name, customer_phone, status)
  values (o.business_id, o.branch_id, o.id, o.customer_id, p_kind, v_comment, o.customer_name, o.customer_phone, 'open');
  return jsonb_build_object('ok', true);
end;
$$;

create or replace function public.get_public_reviews(p_branch_id uuid, p_limit int default 10)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_business uuid := public.business_of_branch(p_branch_id);
  g public.growth_settings%rowtype;
begin
  select * into g from public.growth_settings where business_id = v_business;
  if v_business is null or not coalesce(g.reviews_public, false) or not coalesce(g.feedback_enabled, false) then
    return jsonb_build_object('count', 0, 'average', null, 'reviews', '[]'::jsonb);
  end if;
  return jsonb_build_object(
    'count', (select count(*) from public.feedback f where f.business_id = v_business and f.kind = 'review'
                and f.status = 'published' and (f.branch_id is null or f.branch_id = p_branch_id)),
    'average', (select round(avg(f.rating), 1) from public.feedback f where f.business_id = v_business and f.kind = 'review'
                and f.status = 'published' and (f.branch_id is null or f.branch_id = p_branch_id)),
    'reviews', coalesce((
      select jsonb_agg(jsonb_build_object(
               'rating', x.rating, 'comment', x.comment, 'reply', x.reply, 'created_at', x.created_at,
               -- only the first name is public
               'name', nullif(split_part(btrim(coalesce(x.customer_name, '')), ' ', 1), ''))
               order by x.created_at desc)
        from (select * from public.feedback f
               where f.business_id = v_business and f.kind = 'review' and f.status = 'published'
                 and coalesce(btrim(f.comment), '') <> '' and (f.branch_id is null or f.branch_id = p_branch_id)
               order by f.created_at desc limit greatest(1, least(coalesce(p_limit, 10), 30))) x), '[]'::jsonb));
end;
$$;
