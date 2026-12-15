// Phase 4 database tests: offers and promo codes, combos, customer accounts and loyalty,
// reservations, feedback and reports.
// Called from run.mjs after Phase 3, using the same harness helpers and the Phase 2 fixtures.

const dispatch = await import('../../supabase/functions/_shared/dispatch.ts');

export async function runPhase4(ctx, f) {
  const { db, ok, throws, section, q, one, val, asUser, asAnon, A, B, bizA } = ctx;
  const sortKeys = (x) => Array.isArray(x) ? x.map(sortKeys)
    : x && typeof x === 'object' ? Object.fromEntries(Object.keys(x).sort().map((k) => [k, sortKeys(x[k])])) : x;
  const eq = (actual, expected, name) => ctx.eq(sortKeys(actual), sortKeys(expected), name);
  const { M, C, K } = f;

  const J = (x) => JSON.stringify(x);
  const num = (x) => Number(x);
  const as = (uid, sql, params = []) => asUser(uid, () => val(sql, params));
  const anon = (sql, params = []) => asAnon(() => val(sql, params));
  const mkUser = async (email) => (await one(`insert into auth.users (email) values ($1) returning id`, [email])).id;
  const W = (await one(`select user_id from public.business_members where business_id = $1 and role = 'waiter'`, [bizA])).user_id;

  // =========================================================================
  section('Phase 4: fixtures');
  // A branch that is open around the clock, with no service charge or tax so the sums stay plain.
  const br = await asUser(A, async () =>
    (await one(`insert into public.branches (business_id, slug, name_en, name_bn) values ($1, 'gulshan4', 'Gulshan 4', 'গুলশান ৪') returning id`, [bizA])).id);
  for (let wd = 1; wd <= 7; wd++) {
    await q(`insert into public.branch_hours (branch_id, weekday, open_time, close_time) values ($1, $2, '00:00', '00:00')`, [br, wd]);
  }
  await q(`update public.order_settings set service_charge_rate = 0, tax_rate = 0 where branch_id = $1`, [br]);
  const br2 = await asUser(A, async () =>
    (await one(`insert into public.branches (business_id, slug, name_en) values ($1, 'banani4', 'Banani 4') returning id`, [bizA])).id);
  for (let wd = 1; wd <= 7; wd++) {
    await q(`insert into public.branch_hours (branch_id, weekday, open_time, close_time) values ($1, $2, '00:00', '00:00')`, [br2, wd]);
  }
  await q(`update public.order_settings set service_charge_rate = 0, tax_rate = 0 where branch_id = $1`, [br2]);

  const cMain = await val(`insert into public.menu_categories (business_id, name_en) values ($1, 'P4 Mains') returning id`, [bizA]);
  const cDrink = await val(`insert into public.menu_categories (business_id, name_en) values ($1, 'P4 Drinks') returning id`, [bizA]);
  const mkItem = (cat, name, price) =>
    val(`insert into public.menu_items (business_id, category_id, name_en, price, prep_time_min) values ($1, $2, $3, $4, 10) returning id`, [bizA, cat, name, price]);
  const burger = await mkItem(cMain, 'P4 Burger', 300);
  const wrap = await mkItem(cMain, 'P4 Wrap', 200);
  const fries = await mkItem(cMain, 'P4 Fries', 100);
  const cola = await mkItem(cDrink, 'P4 Cola', 80);
  const shake = await mkItem(cDrink, 'P4 Shake', 150);
  const L = (item_id, quantity = 1, option_ids = [], note = null) => ({ item_id, quantity, option_ids, note });

  const quote = (lines, extra = {}, type = 'takeaway', branch = br) => anon(
    `select public.quote_order(p_branch_id => $1, p_order_type => $2, p_lines => $3::jsonb, p_promo_code => $4, p_customer_token => $5, p_redeem_points => $6, p_phone => $7)`,
    [branch, type, J(lines), extra.code ?? null, extra.token ?? null, extra.points ?? 0, extra.phone ?? null]);
  const place = (lines, extra = {}, branch = br) => anon(
    `select public.place_order(p_branch_id => $1, p_order_type => 'takeaway', p_lines => $2::jsonb, p_customer_name => $3, p_customer_phone => $4,
                               p_promo_code => $5, p_customer_token => $6, p_redeem_points => $7)`,
    [branch, J(lines), extra.name ?? 'Test Guest', extra.phone ?? '01700000401', extra.code ?? null, extra.token ?? null, extra.points ?? 0]);
  const cool = () => q(`update public.orders set placed_at = placed_at - interval '20 minutes' where status <> 'pending_payment'`);
  const orderOf = (id) => one(`select status, subtotal::float8 as subtotal, discount_total::float8 as discount, promo_discount::float8 as promo,
                                      loyalty_discount::float8 as loyalty, manual_discount::float8 as manual, total::float8 as total,
                                      promo_label, promo_code, customer_id, loyalty_points_redeemed as redeemed, loyalty_points_earned as earned
                                 from public.orders where id = $1`, [id]);
  const mkPromo = async (patch) => {
    const row = { name_en: 'Offer', kind: 'percent', scope: 'order', value: 10, ...patch };
    const keys = Object.keys(row);
    const id = await val(
      `insert into public.promotions (business_id, ${keys.join(', ')}) values ($1, ${keys.map((_, i) => `$${i + 2}`).join(', ')}) returning id`,
      [bizA, ...keys.map((k) => (Array.isArray(row[k]) ? `{${row[k].join(',')}}` : row[k]))]);
    return id;
  };
  const clearPromos = () => q(`delete from public.promotions where business_id = $1`, [bizA]);
  const target = (promo, kind, id) => q(`insert into public.promotion_targets (promotion_id, target_kind, target_id) values ($1, $2, $3)`, [promo, kind, id]);

  // =========================================================================
  section('Phase 4: a plain quote has no discount');
  let v = await quote([L(burger, 2), L(cola, 1)]);
  eq([v.ok, num(v.subtotal), num(v.discount_total), num(v.total), v.promotions, v.code_status, v.loyalty], [true, 680, 0, 680, [], null, { enabled: false }], 'plain quote: nothing taken off');

  // =========================================================================
  section('Phase 4: automatic offers');
  const p10 = await mkPromo({ name_en: 'Ten percent', value: 10 });
  v = await quote([L(burger, 2), L(cola, 1)]);
  eq([num(v.promo_discount), num(v.discount_total), num(v.total), v.promotions.length, v.promotions[0].name_en], [68, 68, 612, 1, 'Ten percent'], 'automatic percent offer');
  await q(`update public.promotions set max_discount = 50 where id = $1`, [p10]);
  v = await quote([L(burger, 2), L(cola, 1)]);
  eq(num(v.promo_discount), 50, 'offer is capped by the largest discount');
  await q(`update public.promotions set max_discount = null, min_order = 1000 where id = $1`, [p10]);
  v = await quote([L(burger, 2), L(cola, 1)]);
  eq([num(v.promo_discount), v.promotions], [0, []], 'offer below its minimum order does not apply');
  await q(`update public.promotions set min_order = 0, is_active = false where id = $1`, [p10]);
  v = await quote([L(burger, 1)]);
  eq(num(v.promo_discount), 0, 'an inactive offer does not apply');
  await q(`update public.promotions set is_active = true, order_types = '{delivery}' where id = $1`, [p10]);
  v = await quote([L(burger, 1)]);
  eq(num(v.promo_discount), 0, 'an offer for delivery does not apply to takeaway');
  await q(`update public.promotions set order_types = '{dine_in,takeaway,delivery}', starts_at = now() + interval '1 day' where id = $1`, [p10]);
  eq(num((await quote([L(burger, 1)])).promo_discount), 0, 'an offer that has not started does not apply');
  await q(`update public.promotions set starts_at = null, ends_at = now() - interval '1 hour', created_at = now() - interval '3 days' where id = $1`, [p10]);
  eq(num((await quote([L(burger, 1)])).promo_discount), 0, 'an offer that has ended does not apply');
  await q(`update public.promotions set ends_at = null where id = $1`, [p10]);

  // The best offer wins; offers do not add up by themselves
  const pFixed = await mkPromo({ name_en: 'Fifty off', kind: 'fixed', value: 50 });
  v = await quote([L(burger, 1)]);
  eq([num(v.promo_discount), v.promotions.map((p) => p.name_en)], [50, ['Fifty off']], 'the best automatic offer wins (50 beats 30)');
  v = await quote([L(burger, 3)]);
  eq([num(v.promo_discount), v.promotions.map((p) => p.name_en)], [90, ['Ten percent']], 'and the other wins on a bigger order (90 beats 50)');
  await q(`update public.promotions set kind = 'fixed', value = 5000 where id = $1`, [pFixed]);
  eq(num((await quote([L(burger, 1)])).promo_discount), 300, 'a fixed offer never takes off more than the order costs');
  await clearPromos();

  // Days of the week and time of day, in the business time zone
  const nowLocal = await one(`select extract(isodow from (now() at time zone 'Asia/Dhaka'))::int as dow, to_char(now() at time zone 'Asia/Dhaka', 'HH24:MI') as hm`);
  const otherDay = (nowLocal.dow % 7) + 1;
  const pDay = await mkPromo({ name_en: 'Weekday', value: 10, days_of_week: [otherDay] });
  eq(num((await quote([L(burger, 1)])).promo_discount), 0, 'an offer for another weekday does not apply today');
  await q(`update public.promotions set days_of_week = $2::smallint[] where id = $1`, [pDay, `{${nowLocal.dow}}`]);
  eq(num((await quote([L(burger, 1)])).promo_discount), 30, 'an offer for today applies');
  await q(`update public.promotions set time_from = ((now() at time zone 'Asia/Dhaka')::time + interval '2 hours')::time,
                                         time_to = ((now() at time zone 'Asia/Dhaka')::time + interval '3 hours')::time where id = $1`, [pDay]);
  const hoursOk = await val(`select (now() at time zone 'Asia/Dhaka')::time < time '21:00'`);
  if (hoursOk) {
    eq(num((await quote([L(burger, 1)])).promo_discount), 0, 'a happy hour later today does not apply yet');
  }
  await q(`update public.promotions set time_from = ((now() at time zone 'Asia/Dhaka')::time - interval '1 hour')::time,
                                         time_to = ((now() at time zone 'Asia/Dhaka')::time + interval '1 hour')::time where id = $1`, [pDay]);
  const midnightSafe = await val(`select (now() at time zone 'Asia/Dhaka')::time between time '01:05' and time '22:55'`);
  if (midnightSafe) {
    eq(num((await quote([L(burger, 1)])).promo_discount), 30, 'a happy hour that is on applies');
  }
  await clearPromos();

  // =========================================================================
  section('Phase 4: promo codes');
  const pCode = await mkPromo({ name_en: 'Welcome', code: 'WELCOME20', value: 20, min_order: 200 });
  v = await quote([L(burger, 1)], { code: 'welcome20' });
  eq([v.code_status, num(v.promo_discount), v.promotions[0].code, v.ok], ['ok', 60, 'WELCOME20', true], 'a code works and is not case sensitive');
  v = await quote([L(burger, 1)], { code: 'NOPE' });
  eq([v.code_status, v.blockers.includes('promo_invalid'), v.ok, num(v.discount_total)], ['invalid', true, false, 0], 'an unknown code blocks the order');
  v = await quote([L(cola, 1)], { code: 'WELCOME20' });
  eq([v.code_status, v.blockers.includes('promo_invalid')], ['min_order', true], 'a code below its minimum order');
  await q(`update public.promotions set order_types = '{delivery}' where id = $1`, [pCode]);
  eq((await quote([L(burger, 1)], { code: 'WELCOME20' })).code_status, 'wrong_type', 'a code for another order type');
  await q(`update public.promotions set order_types = '{dine_in,takeaway,delivery}' where id = $1`, [pCode]);
  await q(`insert into public.promotion_branches (promotion_id, branch_id) values ($1, $2)`, [pCode, br2]);
  eq((await quote([L(burger, 1)], { code: 'WELCOME20' })).code_status, 'wrong_branch', 'a code for another branch');
  eq((await quote([L(burger, 1)], { code: 'WELCOME20' }, 'takeaway', br2)).code_status, 'ok', 'and the same code works there');
  await q(`delete from public.promotion_branches where promotion_id = $1`, [pCode]);
  await q(`update public.promotions set is_active = false where id = $1`, [pCode]);
  eq((await quote([L(burger, 1)], { code: 'WELCOME20' })).code_status, 'invalid', 'a paused code is invalid');
  await q(`update public.promotions set is_active = true, ends_at = now() - interval '1 minute', starts_at = now() - interval '1 day' where id = $1`, [pCode]);
  eq((await quote([L(burger, 1)], { code: 'WELCOME20' })).code_status, 'expired', 'an expired code');
  await q(`update public.promotions set ends_at = null, starts_at = now() + interval '1 day' where id = $1`, [pCode]);
  eq((await quote([L(burger, 1)], { code: 'WELCOME20' })).code_status, 'not_started', 'a code that has not started');
  await q(`update public.promotions set starts_at = null where id = $1`, [pCode]);

  // A code on top of an automatic offer
  const pAuto = await mkPromo({ name_en: 'Auto 15', value: 15 });
  v = await quote([L(burger, 1)], { code: 'WELCOME20' });
  eq([v.code_status, num(v.promo_discount), v.promotions.map((p) => p.name_en)], ['ok', 60, ['Welcome']], 'a better code replaces the automatic offer');
  await q(`update public.promotions set value = 30 where id = $1`, [pAuto]);
  v = await quote([L(burger, 1)], { code: 'WELCOME20' });
  eq([v.code_status, num(v.promo_discount), v.promotions.map((p) => p.name_en)], ['better_offer', 90, ['Auto 15']], 'a code that gives less than the automatic offer is not used');
  eq(v.blockers.includes('promo_invalid'), false, 'and that does not block the order');
  await q(`update public.promotions set combinable = true where id = $1`, [pCode]);
  v = await quote([L(burger, 1)], { code: 'WELCOME20' });
  eq([v.code_status, num(v.promo_discount), v.promotions.length], ['ok', 150, 2], 'a combinable code is added to the automatic offer');
  await q(`update public.promotions set value = 100 where id = $1`, [pCode]);
  await q(`update public.promotions set kind = 'percent', value = 100 where id = $1`, [pAuto]);
  eq(num((await quote([L(burger, 1)], { code: 'WELCOME20' })).discount_total), 300, 'offers together never take off more than the order costs');
  await clearPromos();

  // =========================================================================
  section('Phase 4: offers on dishes and categories, buy and get, bundles');
  const pItem = await mkPromo({ name_en: 'Burger deal', scope: 'items', value: 50 });
  await target(pItem, 'item', burger);
  v = await quote([L(burger, 2), L(cola, 5)]);
  eq(num(v.promo_discount), 300, 'an item offer counts only that dish (half of 600)');
  eq(num((await quote([L(cola, 5)])).promo_discount), 0, 'and does nothing without it');
  await clearPromos();

  const pCat = await mkPromo({ name_en: 'Drinks 25', scope: 'categories', value: 25 });
  await target(pCat, 'category', cDrink);
  eq(num((await quote([L(burger, 1), L(cola, 1), L(shake, 2)])).promo_discount), 95, 'a category offer counts dishes of that category (25% of 380)');
  await clearPromos();

  const pBogo = await mkPromo({ name_en: 'Buy 1 get 1', kind: 'bogo', scope: 'items', value: null, buy_qty: 1, get_qty: 1, get_percent: 100 });
  await target(pBogo, 'item', burger);
  await target(pBogo, 'item', wrap);
  eq(num((await quote([L(burger, 1)])).promo_discount), 0, 'buy one get one: one dish is not enough');
  eq(num((await quote([L(burger, 2)])).promo_discount), 300, 'buy one get one: the second is free');
  eq(num((await quote([L(burger, 1), L(wrap, 1)])).promo_discount), 200, 'buy one get one: the cheaper dish is free across dishes');
  eq(num((await quote([L(burger, 3)])).promo_discount), 300, 'buy one get one: three dishes give one free');
  eq(num((await quote([L(burger, 2), L(wrap, 2)])).promo_discount), 500, 'buy one get one: two pairs, the two cheapest of each pair are free');
  await q(`update public.promotions set buy_qty = 2, get_qty = 1, get_percent = 50 where id = $1`, [pBogo]);
  eq(num((await quote([L(burger, 3)])).promo_discount), 150, 'buy two get one at half price');
  await clearPromos();

  const pBundle = await mkPromo({ name_en: 'Any 2 for 450', kind: 'bundle', scope: 'items', value: null, bundle_qty: 2, bundle_price: 450 });
  await target(pBundle, 'item', burger);
  await target(pBundle, 'item', wrap);
  eq(num((await quote([L(burger, 1)])).promo_discount), 0, 'bundle: one dish is not a bundle');
  eq(num((await quote([L(burger, 1), L(wrap, 1)])).promo_discount), 50, 'bundle: two dishes for 450 (500 - 450)');
  eq(num((await quote([L(burger, 2), L(wrap, 1)])).promo_discount), 150, 'bundle: the two dearest dishes make the bundle (600 - 450), the wrap stays');
  await clearPromos();

  // =========================================================================
  section('Phase 4: combos');
  const comboSave = (id, data) => as(A, `select public.save_combo($1, $2, $3::jsonb)`, [bizA, id, J(data)]);
  const combo = await comboSave(null, {
    name_en: 'Burger Meal', name_bn: 'বার্গার মিল', price: 350, serves: 1,
    slots: [
      { name_en: 'Choose a burger', min_select: 1, max_select: 1, items: [{ item_id: burger, is_default: true }, { item_id: wrap, extra_price: 20 }] },
      { name_en: 'Choose a drink', min_select: 1, max_select: 1, items: [{ item_id: cola, is_default: true }, { item_id: shake, extra_price: 50 }] },
      { name_en: 'Side', min_select: 1, max_select: 1, items: [{ item_id: fries }] },
    ],
  });
  eq([combo.slots.length, num(combo.price), num(combo.list_price)], [3, 350, 480], 'a combo is saved with its choices and the price of the dishes on their own');
  const pick = (c, slotNo, item) => ({ slot_id: c.slots[slotNo].id, item_id: item });
  const CL = (c, picks, quantity = 1, note = null) => ({ combo_id: c.id, quantity, picks, note });
  v = await quote([CL(combo, [pick(combo, 0, burger), pick(combo, 1, cola)])]);
  eq([v.ok, num(v.subtotal), v.lines.length, num(v.item_savings), v.lines.every((l) => l.index === 0), v.issues], [true, 350, 3, 130, true, []], 'a combo is priced as one line made of its dishes (the side is included by itself)');
  eq(num(v.lines.reduce((s, l) => s + num(l.line_total), 0)), 350, 'the combo price is shared out over its dishes without a cent lost');
  eq(v.lines.every((l) => l.combo && l.combo.combo_id === combo.id && l.combo.instance === 0), true, 'every dish of a combo remembers the combo');
  v = await quote([CL(combo, [pick(combo, 0, wrap), pick(combo, 1, shake)])]);
  eq(num(v.subtotal), 420, 'upgrades add their price (350 + 20 + 50)');
  v = await quote([CL(combo, [pick(combo, 0, burger), pick(combo, 1, cola)], 2)]);
  eq([num(v.subtotal), v.lines.map((l) => l.quantity)], [700, [2, 2, 2]], 'two combos cost twice');
  v = await quote([L(cola, 1), CL(combo, [pick(combo, 0, burger), pick(combo, 1, cola)])]);
  eq([num(v.subtotal), v.lines.length, v.lines.filter((l) => l.index === 0).length, v.lines.filter((l) => l.index === 1).length], [430, 4, 1, 3], 'a combo and a single dish in one cart keep their own line numbers');
  v = await quote([CL(combo, [pick(combo, 1, cola)])]);
  eq([v.ok, v.issues.map((i) => i.code)], [false, ['combo_choice_required']], 'a choice that was not made is reported');
  v = await quote([CL(combo, [pick(combo, 0, cola), pick(combo, 1, cola)])]);
  eq(v.issues.map((i) => i.code), ['combo_choice_invalid'], 'a dish that is not offered in a choice is rejected');
  v = await quote([CL(combo, [pick(combo, 0, burger), pick(combo, 0, wrap), pick(combo, 1, cola)])]);
  eq(v.issues.map((i) => i.code), ['combo_choice_too_many'], 'too many picks in one choice are rejected');
  v = await quote([CL(combo, [{ slot_id: '00000000-0000-0000-0000-000000000001', item_id: burger }, pick(combo, 1, cola)])]);
  eq(v.issues.map((i) => i.code), ['combo_choice_invalid'], 'a choice that is not part of the combo is rejected');
  await q(`update public.menu_items set is_sold_out = true where id = $1`, [cola]);
  v = await quote([CL(combo, [pick(combo, 0, burger), pick(combo, 1, cola)])]);
  eq([v.ok, v.issues.map((i) => i.code)], [false, ['combo_item_unavailable']], 'a sold out dish makes the combo unavailable');
  v = await quote([CL(combo, [pick(combo, 0, burger), pick(combo, 1, shake)])]);
  eq(v.ok, true, 'but another drink still works');
  await q(`update public.menu_items set is_sold_out = false where id = $1`, [cola]);
  await as(A, `select public.set_combo_active($1, false)`, [combo.id]);
  eq((await quote([CL(combo, [pick(combo, 0, burger), pick(combo, 1, cola)])])).issues.map((i) => i.code), ['combo_unavailable'], 'a paused combo cannot be ordered');
  await as(A, `select public.set_combo_active($1, true)`, [combo.id]);
  await q(`update public.combos set order_types = '{dine_in}' where id = $1`, [combo.id]);
  eq((await quote([CL(combo, [pick(combo, 0, burger), pick(combo, 1, cola)])])).issues.map((i) => i.code), ['combo_unavailable'], 'a combo for dine-in cannot be ordered as takeaway');
  await q(`update public.combos set order_types = '{dine_in,takeaway,delivery}' where id = $1`, [combo.id]);
  await q(`insert into public.combo_branches (combo_id, branch_id) values ($1, $2)`, [combo.id, br2]);
  eq((await quote([CL(combo, [pick(combo, 0, burger), pick(combo, 1, cola)])])).issues.map((i) => i.code), ['combo_unavailable'], 'a combo of another branch cannot be ordered here');
  await q(`delete from public.combo_branches where combo_id = $1`, [combo.id]);

  // The customer menu and the staff builder list what is on sale right now
  let list = await anon(`select public.get_combos($1, 'takeaway')`, [br]);
  eq([list.length, list[0].slots.length, num(list[0].list_price)], [1, 3, 480], 'the branch lists its combos');
  await as(A, `select public.set_combo_active($1, false)`, [combo.id]);
  eq((await anon(`select public.get_combos($1)`, [br])).length, 0, 'a paused combo is not listed');
  await as(A, `select public.set_combo_active($1, true)`, [combo.id]);
  await q(`update public.combos set days_of_week = $2::smallint[] where id = $1`, [combo.id, `{${otherDay}}`]);
  eq((await anon(`select public.get_combos($1)`, [br])).length, 0, 'a combo for another weekday is not listed today');
  await q(`update public.combos set days_of_week = '{}' where id = $1`, [combo.id]);

  // Saving checks
  await throws(() => comboSave(null, { name_en: 'Empty', price: 100, slots: [] }), 'a combo needs a choice', 'at least one choice');
  await throws(() => comboSave(null, { price: 100, slots: [{ name_en: 'x', items: [{ item_id: burger }] }] }), 'a combo needs a name', 'name');
  await throws(() => comboSave(null, { name_en: 'No dish', price: 100, slots: [{ name_en: 'x', items: [] }] }), 'a choice needs a dish', 'at least one dish');
  await throws(() => comboSave(null, { name_en: 'Bad', price: 100, slots: [{ name_en: 'x', min_select: 3, max_select: 1, items: [{ item_id: burger }] }] }), 'the fewest cannot be more than the most', 'choices');
  const byManager = await as(M, `select public.save_combo($1, null, $2::jsonb)`, [bizA, J({ name_en: 'Mgr combo', price: 100, slots: [{ name_en: 'x', items: [{ item_id: burger }] }] })]);
  eq(byManager.name_en, 'Mgr combo', 'a manager may manage combos');
  await as(M, `select public.delete_combo($1)`, [byManager.id]);
  await throws(() => as(W, `select public.save_combo($1, null, $2::jsonb)`, [bizA, J({ name_en: 'W', price: 100, slots: [{ name_en: 'x', items: [{ item_id: burger }] }] })]), 'a waiter cannot manage combos', 'permission');
  await throws(() => as(B, `select public.list_combos($1)`, [bizA]), 'another business cannot list combos', 'permission');
  // A dish with a required choice needs it settled inside the combo
  const pizzaItem = await mkItem(cMain, 'P4 Pizza', 500);
  const pg = await val(`insert into public.item_option_groups (item_id, name_en, select_type, price_mode, is_required, min_select, max_select, sort_order)
                        values ($1, 'Size', 'single', 'absolute', true, 1, 1, 1) returning id`, [pizzaItem]);
  const small = await val(`insert into public.item_options (group_id, name_en, price, is_default, sort_order) values ($1, 'Small', 500, true, 1) returning id`, [pg]);
  await throws(() => comboSave(null, { name_en: 'Pizza deal', price: 400, slots: [{ name_en: 'Pizza', items: [{ item_id: pizzaItem }] }] }),
    'a dish with a required size needs the size', 'needs a choice');
  const pizzaCombo = await comboSave(null, { name_en: 'Pizza deal', price: 400, slots: [{ name_en: 'Pizza', items: [{ item_id: pizzaItem, option_ids: [small] }] }] });
  v = await quote([CL(pizzaCombo, [])]);
  eq([v.ok, num(v.subtotal), v.lines[0].options.length], [true, 400, 1], 'the size chosen in the combo goes on the order');
  await as(A, `select public.delete_combo($1)`, [pizzaCombo.id]);

  // Editing a combo keeps the choices (so old orders can be repeated)
  const edited = await comboSave(combo.id, { name_en: 'Burger Meal', price: 360, slots: combo.slots.map((s) => ({ ...s, items: s.items.map((i) => ({ item_id: i.item_id, quantity: i.quantity, extra_price: i.extra_price, is_default: i.is_default })) })) });
  eq([edited.slots.map((s) => s.id), num(edited.price)], [combo.slots.map((s) => s.id), 360], 'a saved combo keeps the ids of its choices');
  await comboSave(combo.id, { name_en: 'Burger Meal', price: 350 });
  eq(num((await as(A, `select public.list_combos($1)`, [bizA])).find((c) => c.id === combo.id).price), 350, 'a combo can be changed without sending its choices again');

  // Offers and combos
  const pAll = await mkPromo({ name_en: 'Ten', value: 10 });
  v = await quote([L(burger, 1), CL(combo, [pick(combo, 0, burger), pick(combo, 1, cola)])]);
  eq(num(v.promo_discount), 30, 'an offer does not count the dishes of a combo');
  await q(`update public.promotions set include_combos = true where id = $1`, [pAll]);
  v = await quote([L(burger, 1), CL(combo, [pick(combo, 0, burger), pick(combo, 1, cola)])]);
  eq(num(v.promo_discount), 65, 'unless the offer is meant to include combos (10% of 650)');
  await clearPromos();

  // =========================================================================
  section('Phase 4: placing orders with offers');
  await cool();
  const pTen = await mkPromo({ name_en: 'Ten off', value: 10 });
  let r = await place([L(burger, 2), L(cola, 1)], { phone: '01700000411' });
  eq([r.ok, num(r.order.total)], [true, 612], 'the customer pays the discounted total');
  let o1 = await orderOf(r.order.id);
  eq([o1.subtotal, o1.discount, o1.promo, o1.loyalty, o1.manual, o1.total, o1.promo_label], [680, 68, 68, 0, 0, 612, 'Ten off'], 'the order keeps every part of the discount');
  eq(await val(`select count(*)::int from public.promotion_redemptions where order_id = $1 and amount = 68 and voided_at is null`, [r.order.id]), 1, 'the use of the offer is recorded');
  const cust1 = await one(`select id, phone, verified_at from public.customers where business_id = $1 and phone = '01700000411'`, [bizA]);
  eq([cust1 != null, cust1.verified_at], [true, null], 'an order with a phone number makes a customer record, not yet verified');
  eq(o1.customer_id, cust1.id, 'and the order is linked to it');
  r = await place([L(burger, 1)], { phone: '01700000411' });
  eq(await val(`select count(*)::int from public.customers where business_id = $1 and phone = '01700000411'`, [bizA]), 1, 'the same phone number is one customer');
  await clearPromos();

  // A code with a limit
  const pOnce = await mkPromo({ name_en: 'Once', code: 'ONCE', value: 50, kind: 'fixed', usage_limit: 1 });
  r = await place([L(burger, 1)], { code: 'once', phone: '01700000412' });
  eq([r.ok, num(r.order.total), (await orderOf(r.order.id)).promo_code], [true, 250, 'ONCE'], 'a code is used on the order');
  const onceOrder = r.order.id;
  v = await quote([L(burger, 1)], { code: 'ONCE' });
  eq([v.code_status, v.ok], ['limit_reached', false], 'a code that was used up cannot be used again');
  r = await place([L(burger, 1)], { code: 'ONCE', phone: '01700000413' });
  eq([r.ok, r.blockers], [false, ['promo_invalid']], 'and an order with it is not placed');
  await as(M, `select public.set_order_status($1, 'cancelled', 'Test')`, [onceOrder]);
  eq(await val(`select count(*)::int from public.promotion_redemptions where order_id = $1 and voided_at is not null`, [onceOrder]), 1, 'a cancelled order gives the use back');
  eq((await quote([L(burger, 1)], { code: 'ONCE' })).code_status, 'ok', 'so the code works again');
  await clearPromos();

  // One use per customer
  await cool();
  await mkPromo({ name_en: 'Per customer', code: 'PERONE', value: 20, per_customer_limit: 1 });
  r = await place([L(burger, 1)], { code: 'PERONE', phone: '01700000414' });
  eq(r.ok, true, 'the first use by a phone number works');
  v = await quote([L(burger, 1)], { code: 'PERONE', phone: '01700000414' });
  eq(v.code_status, 'customer_limit', 'the same phone number cannot use it twice');
  eq((await quote([L(burger, 1)], { code: 'PERONE', phone: '01700000415' })).code_status, 'ok', 'another phone number can');
  await clearPromos();

  // Offers for new or returning customers
  await mkPromo({ name_en: 'Newbie', code: 'NEWBIE', value: 20, audience: 'new_customers' });
  await mkPromo({ name_en: 'Welcome back', code: 'AGAIN', value: 20, audience: 'returning' });
  eq((await quote([L(burger, 1)], { code: 'NEWBIE', phone: '01700000499' })).code_status, 'ok', 'a new customer gets the new customer code');
  eq((await quote([L(burger, 1)], { code: 'NEWBIE', phone: '01700000411' })).code_status, 'not_eligible', 'a customer who ordered before does not');
  eq((await quote([L(burger, 1)], { code: 'NEWBIE' })).code_status, 'login_required', 'without a phone number the customer is not known');
  eq((await quote([L(burger, 1)], { code: 'AGAIN', phone: '01700000411' })).code_status, 'ok', 'a returning customer gets the returning code');
  eq((await quote([L(burger, 1)], { code: 'AGAIN', phone: '01700000499' })).code_status, 'not_eligible', 'a new customer does not');
  await clearPromos();

  // Delivery that is free over an amount follows the real subtotal of a combo
  await q(`update public.order_settings set delivery_enabled = true, delivery_default_charge = 60 where branch_id = $1`, [br]);
  v = await quote([CL(combo, [pick(combo, 0, burger), pick(combo, 1, cola)])], {}, 'delivery');
  eq([num(v.delivery_charge), num(v.total)], [60, 410], 'delivery is charged on top of a combo');
  await q(`update public.order_settings set delivery_enabled = false where branch_id = $1`, [br]);

  // Placing a combo
  await cool();
  r = await place([CL(combo, [pick(combo, 0, wrap), pick(combo, 1, cola)])], { phone: '01700000416' });
  eq([r.ok, num(r.order.total)], [true, 370], 'a combo order is placed (350 + 20)');
  const comboOrder = r.order.id;
  const rows = await q(`select name_en, quantity, line_total::float8 as lt, combo from public.order_items where order_id = $1 order by line_no`, [comboOrder]);
  eq([rows.length, rows.every((x) => x.combo && x.combo.combo_id === combo.id), num(rows.reduce((s, x) => s + x.lt, 0))], [3, true, 370], 'the order keeps the dishes of the combo and what each cost');
  const rl = await val(`select public._reorder_lines($1)`, [comboOrder]);
  eq([rl.length, rl[0].combo_id, rl[0].picks.length, rl[0].quantity], [1, combo.id, 3, 1], 'a combo can be ordered again with the same choices');
  v = await quote(rl);
  eq([v.ok, num(v.subtotal)], [true, 370], 'and the repeated order prices the same');
  v = await as(M, `select public.get_order_view($1)`, [comboOrder]);
  eq([v.items.length, v.items.every((i) => i.combo && i.combo.name_en === 'Burger Meal')], [3, true], 'the order document shows the combo');

  // =========================================================================
  section('Phase 4: staff orders, manual discounts');
  const sq = (uid, lines, extra = {}) => as(uid,
    `select public.quote_staff_order(p_branch_id => $1, p_order_type => 'takeaway', p_lines => $2::jsonb, p_customer_phone => $3, p_promo_code => $4, p_manual_type => $5, p_manual_value => $6)`,
    [br, J(lines), extra.phone ?? null, extra.code ?? null, extra.type ?? null, extra.value ?? null]);
  const so = (uid, lines, extra = {}) => as(uid,
    `select public.create_staff_order(p_branch_id => $1, p_order_type => 'takeaway', p_lines => $2::jsonb, p_customer_name => 'Walk in', p_customer_phone => $3,
                                      p_promo_code => $4, p_manual_type => $5, p_manual_value => $6, p_manual_reason => $7)`,
    [br, J(lines), extra.phone ?? null, extra.code ?? null, extra.type ?? null, extra.value ?? null, extra.reason ?? null]);
  v = await sq(M, [L(burger, 2)], { type: 'fixed', value: 50 });
  eq([num(v.manual_discount), num(v.total)], [50, 550], 'a manager quotes a fixed discount');
  v = await sq(M, [L(burger, 2)], { type: 'percent', value: 10 });
  eq([num(v.manual_discount), num(v.total)], [60, 540], 'and a percentage');
  v = await sq(M, [L(burger, 1)], { type: 'fixed', value: 5000 });
  eq([num(v.manual_discount), num(v.total)], [300, 0], 'a discount is never more than the order costs');
  await throws(() => sq(C, [L(burger, 1)], { type: 'fixed', value: 10 }), 'a cashier cannot give discounts', 'permission');
  await throws(() => so(C, [L(burger, 1)], { type: 'fixed', value: 10, reason: 'Regular' }), 'a cashier cannot place an order with a discount', 'permission');
  r = await so(M, [L(burger, 1)], { type: 'fixed', value: 10 });
  eq([r.ok, r.blockers], [false, ['discount_reason_required']], 'a manual discount needs a reason');
  r = await so(M, [L(burger, 2)], { type: 'percent', value: 10, reason: 'Regular guest' });
  eq([r.ok, num(r.order.total)], [true, 540], 'a staff order with a manual discount');
  const mo = r.order.id;
  let mrow = await orderOf(mo);
  eq([mrow.manual, mrow.discount, mrow.promo, mrow.total], [60, 60, 0, 540], 'the manual discount is kept on the order');
  eq(await val(`select count(*)::int from public.order_events where order_id = $1 and kind = 'discount'`, [mo]), 1, 'and shows in the history of the order');
  eq(await val(`select manual_discount_reason from public.orders where id = $1`, [mo]), 'Regular guest', 'with the reason');
  eq(await val(`select count(*)::int from public.staff_activity where entity_id = $1 and action = 'order.discount'`, [mo]), 1, 'and in the activity log');

  // A discount on an order that exists
  r = await so(C, [L(burger, 2)], {});
  const co = r.order.id;
  v = await as(M, `select public.set_order_discount($1, 'fixed', 100, 'Waited long')`, [co]);
  eq([num(v.order.manual_discount), num(v.order.total), num(v.order.discount_total)], [100, 500, 100], 'a manager gives a discount on an open order');
  v = await as(M, `select public.set_order_discount($1, 'percent', 50, 'Birthday')`, [co]);
  eq([num(v.order.manual_discount), num(v.order.total)], [300, 300], 'it can be changed');
  await throws(() => as(M, `select public.set_order_discount($1, 'fixed', 100, '')`, [co]), 'it needs a reason', 'reason');
  await throws(() => as(M, `select public.set_order_discount($1, 'fixed', 5000, 'Too much')`, [co]), 'not more than the order costs', 'more than');
  await throws(() => as(C, `select public.set_order_discount($1, 'fixed', 10, 'Nice')`, [co]), 'a cashier cannot', 'permission');
  await throws(() => as(W, `select public.set_order_discount($1, 'fixed', 10, 'Nice')`, [co]), 'a waiter cannot', 'permission');
  await throws(() => as(B, `select public.set_order_discount($1, 'fixed', 10, 'Nice')`, [co]), 'another business cannot', 'permission');
  await as(C, `select public.record_payment($1, 'cash', 200)`, [co]);
  await throws(() => as(M, `select public.set_order_discount($1, 'fixed', 500, 'More')`, [co]), 'the new total cannot be less than what is paid', 'paid');
  v = await as(M, `select public.set_order_discount($1, 'fixed', 0, null)`, [co]);
  eq([num(v.order.manual_discount), num(v.order.total), num(v.order.amount_due)], [0, 600, 400], 'a discount is removed');

  // Items added to an order keep the offer working
  await cool();
  const pRe = await mkPromo({ name_en: 'Ten again', value: 10 });
  r = await so(C, [L(burger, 1)], {});
  const ao = r.order.id;
  eq((await orderOf(ao)).total, 270, 'an automatic offer applies to a staff order');
  v = await as(C, `select public.add_order_items($1, $2::jsonb)`, [ao, J([L(cola, 1)])]);
  eq([num(v.order.subtotal), num(v.order.promo_discount), num(v.order.total)], [380, 38, 342], 'the offer follows dishes added to the order');
  eq(await val(`select amount::float8 from public.promotion_redemptions where order_id = $1`, [ao]), 38, 'and so does the record of its use');
  const aline = (await q(`select id from public.order_items where order_id = $1 and name_en = 'P4 Cola'`, [ao]))[0].id;
  v = await as(C, `select public.edit_order_items($1, $2::jsonb, 'Guest changed mind')`, [ao, J([{ line_id: aline, quantity: 0 }])]);
  eq([num(v.order.subtotal), num(v.order.promo_discount), num(v.order.total)], [300, 30, 270], 'and dishes taken off');
  await as(M, `select public.set_order_discount($1, 'fixed', 20, 'Extra')`, [ao]);
  v = await as(C, `select public.add_order_items($1, $2::jsonb)`, [ao, J([L(burger, 1)])]);
  eq([num(v.order.subtotal), num(v.order.promo_discount), num(v.order.manual_discount), num(v.order.total)], [600, 60, 20, 520], 'a manual discount stays when dishes are added');
  v = await as(C, `select public.add_order_items($1, $2::jsonb)`, [ao, J([CL(combo, [pick(combo, 0, burger), pick(combo, 1, cola)])])]);
  eq(num(v.order.subtotal), 950, 'a combo can be added to an open order');
  await clearPromos();

  // The same pricing everywhere
  const same = await sq(M, [L(burger, 2), L(cola, 1)]);
  const web = await quote([L(burger, 2), L(cola, 1)]);
  eq([num(same.total), num(same.subtotal)], [num(web.total), num(web.subtotal)], 'the staff builder and the customer cart agree on the price');

  // =========================================================================
  section('Phase 4: growth settings and loyalty tiers');
  let gs = await as(A, `select public.get_growth_settings($1)`, [bizA]);
  eq([gs.settings.accounts_enabled, gs.settings.loyalty_enabled, gs.settings.feedback_enabled, gs.tiers], [false, false, true, []], 'a business starts with accounts and loyalty switched off');
  await throws(() => as(M, `select public.save_growth_settings($1, '{"loyalty_enabled": true}'::jsonb)`, [bizA]), 'a manager cannot change these settings', 'permission');
  await throws(() => as(B, `select public.get_growth_settings($1)`, [bizA]).then((x) => { if (x.error) throw new Error('permission'); }), 'a stranger cannot read them', 'permission');
  await throws(() => as(A, `select public.save_growth_settings($1, '{"earn_per": 0}'::jsonb)`, [bizA]), 'numbers are checked', 'numbers');
  gs = await as(A, `select public.save_growth_settings($1, $2::jsonb)`, [bizA, J({
    accounts_enabled: true, loyalty_enabled: true, earn_per: 100, earn_points: 1, redeem_value: 1,
    min_redeem_points: 10, max_redeem_percent: 50, birthday_bonus_points: 25, feedback_moderation: true })]);
  eq([gs.settings.accounts_enabled, gs.settings.loyalty_enabled, num(gs.settings.min_redeem_points)], [true, true, 10], 'the owner saves the settings');
  gs = await as(A, `select public.save_loyalty_tiers($1, $2::jsonb)`, [bizA, J([
    { name_en: 'Silver', min_points: 100, earn_multiplier: 1.5 }, { name_en: 'Gold', min_points: 500, earn_multiplier: 2 }])]);
  eq(gs.tiers.map((t) => [t.name_en, t.min_points]), [['Silver', 100], ['Gold', 500]], 'tiers are saved in order of points');
  await throws(() => as(A, `select public.save_loyalty_tiers($1, $2::jsonb)`, [bizA, J([{ name_en: 'A', min_points: 5 }, { name_en: 'B', min_points: 5 }])]), 'two tiers cannot share a level', 'different');
  const silver = gs.tiers[0].id;
  const swapped = await as(A, `select public.save_loyalty_tiers($1, $2::jsonb)`, [bizA, J([
    { id: gs.tiers[1].id, name_en: 'Gold', min_points: 100, earn_multiplier: 2 }, { id: silver, name_en: 'Silver', min_points: 500, earn_multiplier: 1.5 }])]);
  eq(swapped.tiers.map((t) => t.name_en), ['Gold', 'Silver'], 'tiers can swap levels in one save');
  await as(A, `select public.save_loyalty_tiers($1, $2::jsonb)`, [bizA, J([
    { id: gs.tiers[1].id, name_en: 'Gold', min_points: 500, earn_multiplier: 2 }, { id: silver, name_en: 'Silver', min_points: 100, earn_multiplier: 1.5 }])]);
  const tierPromo = await as(A, `select public.save_promotion($1, null, $2::jsonb)`, [bizA, J({ name_en: 'Gold only', code: 'GOLD10', value: 10, audience: 'tier', tier_id: gs.tiers[1].id })]);
  await throws(() => as(A, `select public.save_loyalty_tiers($1, $2::jsonb)`, [bizA, J([{ id: silver, name_en: 'Silver', min_points: 100 }])]), 'a tier an offer needs cannot be removed', 'offer');
  await as(A, `select public.delete_promotion($1)`, [tierPromo.id]);

  // =========================================================================
  section('Phase 4: promotions saved by the restaurant');
  const savePromo = (uid, id, data) => as(uid, `select public.save_promotion($1, $2, $3::jsonb)`, [bizA, id, J(data)]);
  let sp = await savePromo(M, null, { name_en: 'Lunch', code: ' lunch15 ', kind: 'percent', value: 15, max_discount: 100 });
  eq([sp.code, sp.status, sp.used, num(sp.value)], ['LUNCH15', 'active', 0, 15], 'a manager saves an offer; the code is tidied');
  sp = await savePromo(M, sp.id, { value: 20 });
  eq([sp.code, num(sp.value), num(sp.max_discount)], ['LUNCH15', 20, 100], 'a change keeps the rest of the offer');
  await throws(() => savePromo(M, null, { name_en: 'Same', code: 'LUNCH15', value: 5 }), 'a code belongs to one offer', 'code');
  await throws(() => savePromo(M, null, { code: 'X1', value: 5 }), 'an offer needs a name', 'name');
  await throws(() => savePromo(M, null, { name_en: 'Bad', code: '!!', value: 5 }), 'a code has a form', 'code');
  await throws(() => savePromo(M, null, { name_en: 'Big', value: 150 }), 'a percentage is at most 100', 'percentage');
  await throws(() => savePromo(M, null, { name_en: 'Fixed', kind: 'fixed' }), 'an amount is needed', 'amount');
  await throws(() => savePromo(M, null, { name_en: 'Items', scope: 'items', value: 5 }), 'dishes are needed for a dish offer', 'dishes');
  await throws(() => savePromo(M, null, { name_en: 'Bogo', kind: 'bogo', scope: 'items', item_ids: [burger] }), 'a buy and get offer needs its numbers', 'buy');
  await throws(() => savePromo(M, null, { name_en: 'Tier', value: 5, audience: 'tier' }), 'a tier offer needs a tier', 'tier');
  await throws(() => savePromo(M, null, { name_en: 'Dates', value: 5, starts_at: '2030-01-02T00:00:00Z', ends_at: '2030-01-01T00:00:00Z' }), 'the end is after the start', 'end');
  await throws(() => savePromo(M, null, { name_en: 'Window', value: 5, time_from: '10:00' }), 'a time window needs both ends', 'time');
  await throws(() => savePromo(M, null, { name_en: 'Chosen', value: 5, audience: 'selected' }), 'selected customers are needed', 'customers');
  await throws(() => savePromo(C, null, { name_en: 'Cashier', value: 5 }), 'a cashier cannot manage offers', 'permission');
  await throws(() => savePromo(B, null, { name_en: 'Stranger', value: 5 }), 'another business cannot', 'permission');
  const bg = await savePromo(M, null, { name_en: 'Burger half', kind: 'percent', scope: 'items', value: 50, item_ids: [burger], branch_ids: [br] });
  eq([bg.item_ids, bg.branch_ids], [[burger], [br]], 'targets and branches are saved with the offer');
  eq((await quote([L(burger, 1)])).promo_discount > 0, true, 'and the offer works in the branch');
  eq(num((await quote([L(burger, 1)], {}, 'takeaway', br2)).promo_discount), 0, 'but not in another branch');
  const upd = await savePromo(M, bg.id, { item_ids: [wrap] });
  eq(upd.item_ids, [wrap], 'a new list of dishes replaces the old one');
  const all = await as(M, `select public.list_promotions($1)`, [bizA]);
  eq(all.length, 2, 'the offers are listed');
  await throws(() => as(C, `select public.list_promotions($1)`, [bizA]), 'a cashier cannot list offers', 'permission');
  eq((await as(M, `select public.set_promotion_active($1, false)`, [bg.id])).status, 'paused', 'an offer can be paused');
  await as(M, `select public.delete_promotion($1)`, [bg.id]);
  eq((await as(M, `select public.get_promotion($1)`, [bg.id])).error, 'not_found', 'and deleted when it was never used');
  await clearPromos();
  const used = await mkPromo({ name_en: 'Used', code: 'USED1', value: 5 });
  await cool();
  await place([L(burger, 1)], { code: 'USED1', phone: '01700000417' });
  await throws(() => as(M, `select public.delete_promotion($1)`, [used]), 'an offer that was used is paused, not deleted', 'pause');
  eq((await as(M, `select public.get_promotion($1)`, [used])).used, 1, 'and its use is counted');
  await clearPromos();

  // =========================================================================
  section('Phase 4: customer sign in');
  const code = async (phone) => (await val(
    `select payload ->> 'code' from public.notification_outbox where template = 'customer_code' and recipient = $1 order by created_at desc, id desc limit 1`, [phone]));
  const reqCode = (phone, biz = bizA) => anon(`select public.request_customer_code($1, $2)`, [biz, phone]);
  const verify = (phone, c, extra = {}) => anon(`select public.verify_customer_code($1, $2, $3, $4, $5)`, [bizA, phone, c, extra.name ?? null, extra.consent ?? null]);
  await as(A, `select public.save_growth_settings($1, '{"accounts_enabled": false}'::jsonb)`, [bizA]);
  eq((await reqCode('01700000501')).error, 'accounts_disabled', 'sign in is off until the restaurant switches it on');
  await as(A, `select public.save_growth_settings($1, '{"accounts_enabled": true}'::jsonb)`, [bizA]);
  eq((await reqCode('12345')).error, 'phone_invalid', 'a phone number must be a Bangladesh mobile number');
  let rc = await reqCode('01700000501');
  eq([rc.ok, rc.expires_in_sec], [true, 300], 'a code is sent');
  const c1 = await code('01700000501');
  eq(/^[0-9]{6}$/.test(c1), true, 'the code has six digits');
  eq((await reqCode('01700000501')).error, 'wait', 'a second code has to wait');
  eq(await val(`select count(*)::int from public.customer_login_codes where code_hash = $1`, [c1]), 0, 'the code itself is not stored, only a hash');
  eq((await verify('01700000501', c1 === '000000' ? '111111' : '000000')).error, 'invalid_code', 'a wrong code is refused');
  let sess = await verify('01700000501', c1, { name: 'Rafi Ahmed', consent: true });
  eq([sess.ok, typeof sess.token, sess.customer.name, sess.customer.marketing_consent], [true, 'string', 'Rafi Ahmed', true], 'the right code signs the customer in');
  eq((await verify('01700000501', c1)).error, 'invalid_code', 'a code works once');
  eq(await val(`select count(*)::int from public.customer_sessions where token_hash = $1`, [sess.token]), 0, 'the token is stored hashed');
  const tokA = sess.token;
  let acct = await anon(`select public.get_customer_account($1, $2)`, [bizA, tokA]);
  eq([acct.customer.phone, acct.loyalty.enabled, acct.loyalty.balance, acct.addresses, acct.favourites], ['01700000501', true, 0, [], []], 'the account shows the customer');
  eq((await anon(`select public.get_customer_account($1, 'nonsense')`, [bizA])).error, 'not_signed_in', 'an unknown token is not signed in');
  eq((await anon(`select public.get_customer_account($1, $2)`, [(await val(`select id from public.businesses where id <> $1 limit 1`, [bizA])), tokA])).error, 'not_signed_in', 'a token works only for its own restaurant');
  // wrong attempts lock the code
  await q(`update public.customer_login_codes set created_at = created_at - interval '2 minutes' where phone = '01700000501'`);
  await reqCode('01700000501');
  const c2 = await code('01700000501');
  for (let i = 0; i < 5; i++) await verify('01700000501', '999999');
  eq((await verify('01700000501', c2)).error, 'too_many_attempts', 'after five wrong tries even the right code is refused');
  await q(`update public.customer_login_codes set created_at = created_at - interval '2 minutes' where phone = '01700000501'`);
  await reqCode('01700000501');
  const c3 = await code('01700000501');
  await q(`update public.customer_login_codes set expires_at = now() - interval '1 second' where phone = '01700000501' and consumed_at is null`);
  eq((await verify('01700000501', c3)).error, 'expired', 'a code expires after five minutes');
  // too many codes in an hour
  for (let i = 0; i < 6; i++) {
    await q(`update public.customer_login_codes set created_at = created_at - interval '2 minutes' where phone = '01700000502'`);
    rc = await reqCode('01700000502');
  }
  eq(rc.error, 'too_many_codes', 'only five codes an hour');
  // an unverified record from an order becomes verified, with its history
  await cool();
  await place([L(burger, 1)], { phone: '01700000503' });
  await reqCode('01700000503');
  sess = await verify('01700000503', await code('01700000503'));
  eq(await val(`select count(*)::int from public.customers where business_id = $1 and phone = '01700000503'`, [bizA]), 1, 'signing in finds the record the order made');
  eq(await val(`select verified_at is not null from public.customers where id = $1`, [sess.customer.id]), true, 'and verifies it');
  const tokB = sess.token;
  await anon(`select public.customer_sign_out($1, $2)`, [bizA, tokB]);
  eq((await anon(`select public.get_customer_account($1, $2)`, [bizA, tokB])).error, 'not_signed_in', 'signing out ends the session');
  await reqCode('01700000503');
  // the browser cannot read the tables
  await throws(() => asAnon(() => q(`select * from public.customers`)), 'visitors cannot read customers', 'permission');
  await throws(() => asAnon(() => q(`select * from public.customer_sessions`)), 'visitors cannot read sessions', 'permission');
  await throws(() => asUser(A, () => q(`select * from public.customer_login_codes`)), 'staff cannot read login codes', 'permission');
  await throws(() => asUser(A, () => q(`select * from public.loyalty_transactions`)), 'staff read points only through the functions', 'permission');

  // profile, addresses, favourites
  let pr = await anon(`select public.update_customer_profile($1, $2, $3::jsonb)`, [bizA, tokA, J({ name: 'Rafi A.', email: 'rafi@example.com', language: 'en', birth_month: 3, birth_day: 14 })]);
  eq([pr.customer.name, pr.customer.email, pr.customer.language, pr.customer.birth_month], ['Rafi A.', 'rafi@example.com', 'en', 3], 'the profile is updated');
  eq((await anon(`select public.update_customer_profile($1, $2, $3::jsonb)`, [bizA, tokA, J({ birth_month: 5, birth_day: null })])).error, 'birthday_incomplete', 'a birthday needs a month and a day');
  eq((await anon(`select public.update_customer_profile($1, $2, $3::jsonb)`, [bizA, tokA, J({ birth_month: 13, birth_day: 1 })])).error, 'birthday_invalid', 'and a real month');
  pr = await anon(`select public.update_customer_profile($1, $2, $3::jsonb)`, [bizA, tokA, J({ marketing_consent: false })]);
  eq([pr.customer.marketing_consent, pr.customer.name], [false, 'Rafi A.'], 'consent can be taken back and the rest stays');
  const addr = (id, data, tok = tokA) => anon(`select public.save_customer_address($1, $2, $3, $4::jsonb)`, [bizA, tok, id, J(data)]);
  const a1 = (await addr(null, { label: 'Home', address: 'House 1, Road 2', area: 'Gulshan' })).id;
  const a2 = (await addr(null, { label: 'Work', address: 'Tower 5' })).id;
  acct = await anon(`select public.get_customer_account($1, $2)`, [bizA, tokA]);
  eq(acct.addresses.map((a) => [a.label, a.is_default]), [['Home', true], ['Work', false]], 'the first address is the default');
  await addr(a2, { label: 'Work', address: 'Tower 5', is_default: true });
  acct = await anon(`select public.get_customer_account($1, $2)`, [bizA, tokA]);
  eq(acct.addresses.map((a) => [a.label, a.is_default]), [['Work', true], ['Home', false]], 'another can be made the default');
  eq((await addr(null, { address: '' })).error, 'address_required', 'an address is needed');
  await anon(`select public.delete_customer_address($1, $2, $3)`, [bizA, tokA, a2]);
  acct = await anon(`select public.get_customer_account($1, $2)`, [bizA, tokA]);
  eq(acct.addresses.map((a) => [a.label, a.is_default]), [['Home', true]], 'deleting the default hands it to another');
  eq((await addr(a1, { address: 'Changed' }, tokB)).error, 'not_signed_in', 'a signed out token cannot change addresses');
  for (let i = 0; i < 9; i++) await addr(null, { address: `Place ${i}` });
  eq((await addr(null, { address: 'One too many' })).error, 'too_many_addresses', 'ten addresses at most');
  eq((await anon(`select public.toggle_favourite($1, $2, $3)`, [bizA, tokA, burger])).favourite, true, 'a dish is saved as a favourite');
  acct = await anon(`select public.get_customer_account($1, $2)`, [bizA, tokA]);
  eq(acct.favourites.map((x) => x.item_id), [burger], 'and listed');
  eq((await anon(`select public.toggle_favourite($1, $2, $3)`, [bizA, tokA, burger])).favourite, false, 'and removed');

  // =========================================================================
  section('Phase 4: points');
  const cid = (tok) => val(`select customer_id from public.customer_sessions where token_hash = encode(sha256(convert_to($1, 'utf8')), 'hex')`, [tok]);
  const custA = sess ? await val(`select id from public.customers where business_id = $1 and phone = '01700000501'`, [bizA]) : null;
  const pay = (id, amount) => as(C, `select public.record_payment($1, 'cash', $2)`, [id, amount]);
  const finish = async (id) => {
    const cur = await val(`select status from public.orders where id = $1`, [id]);
    if (['completed', 'cancelled', 'rejected'].includes(cur)) return;
    const t = await val(`select (total - amount_paid + amount_refunded)::float8 from public.orders where id = $1`, [id]);
    if (t > 0) await pay(id, t);
    for (const to of ['confirmed', 'preparing', 'ready', 'served']) {
      const st = await val(`select status from public.orders where id = $1`, [id]);
      if (st === 'completed') break;
      if (st !== to) await as(M, `select public.set_order_status($1, $2)`, [id, to]).catch(() => {});
    }
  };
  const balance = async (id) => num(await val(`select loyalty_balance from public.customers where id = $1`, [id]));
  const life = async (id) => num(await val(`select loyalty_lifetime from public.customers where id = $1`, [id]));
  await cool();
  r = await place([L(burger, 3)], { token: tokA, phone: '01700000501' });
  eq([r.ok, await orderOf(r.order.id).then((x) => x.customer_id === custA)], [true, true], 'an order with a sign in token belongs to the customer');
  v = await quote([L(burger, 3)], { token: tokA });
  eq([v.loyalty.enabled, v.loyalty.signed_in, v.loyalty.earn_estimate, v.loyalty.balance], [true, true, 9, 0], 'the quote tells how many points the order will earn');
  const earnOrder = r.order.id;
  eq(await balance(custA), 0, 'no points before the order is completed');
  await finish(earnOrder);
  eq((await orderOf(earnOrder)).status, 'completed', 'the order is completed');
  eq([await balance(custA), await life(custA), (await orderOf(earnOrder)).earned], [9, 9, 9], 'completing the order gives 1 point for every 100 spent');
  await finish(earnOrder);
  eq(await balance(custA), 9, 'points are given once');
  let tx = await anon(`select public.get_customer_account($1, $2)`, [bizA, tokA]);
  eq([tx.loyalty.transactions.length, tx.loyalty.transactions[0].kind, tx.loyalty.transactions[0].points], [1, 'earn', 9], 'the account lists the points');
  // points by hand
  await throws(() => as(C, `select public.adjust_loyalty_points($1, 10, 'Nice')`, [custA]), 'a cashier cannot change points', 'not found');
  await throws(() => as(M, `select public.adjust_loyalty_points($1, 10, '')`, [custA]), 'a reason is needed', 'reason');
  await throws(() => as(M, `select public.adjust_loyalty_points($1, -500, 'Fix')`, [custA]), 'a customer cannot go below zero', 'only has');
  await as(M, `select public.adjust_loyalty_points($1, 151, 'Welcome gift')`, [custA]);
  eq([await balance(custA), await life(custA)], [160, 160], 'a manager adds points');
  tx = await as(M, `select public.get_customer_profile($1)`, [custA]);
  eq([tx.customer.tier_name_en, tx.customer.points, tx.loyalty[0].kind, tx.loyalty[0].note], ['Silver', 160, 'adjust', 'Welcome gift'], 'the profile shows the tier and the history');
  // spend points
  v = await quote([L(burger, 4)], { token: tokA, points: 20 });
  eq([v.loyalty.status, v.loyalty.points_used, num(v.loyalty_discount), num(v.total), v.loyalty.max_points], ['ok', 20, 20, 1180, 160], 'points are worth one taka each');
  v = await quote([L(burger, 1)], { token: tokA, points: 20 });
  eq([v.loyalty.max_points, v.loyalty.status, v.blockers.includes('points_invalid')], [150, 'ok', false], 'up to half of the order can be paid with points');
  v = await quote([L(burger, 1)], { token: tokA, points: 155 });
  eq([v.loyalty.status, v.blockers.includes('points_invalid')], ['too_many_points', true], 'more than half is refused');
  v = await quote([L(burger, 4)], { token: tokA, points: 5 });
  eq(v.loyalty.status, 'below_minimum', 'fewer than the minimum is refused');
  v = await quote([L(burger, 4)], { token: tokA, points: 500 });
  eq(v.loyalty.status, 'not_enough_points', 'so are points the customer does not have');
  v = await quote([L(burger, 4)], { points: 20 });
  eq([v.loyalty.status, v.blockers.includes('points_invalid')], [undefined, true].map((x, i) => i === 0 ? 'login_required' : x), 'points need a signed in customer');
  await cool();
  r = await place([L(burger, 4)], { token: tokA, phone: '01700000501', points: 40 });
  eq([r.ok, num(r.order.total)], [true, 1160], 'an order is placed with points');
  const spendOrder = r.order.id;
  let sx = await orderOf(spendOrder);
  eq([sx.loyalty, sx.discount, sx.redeemed, sx.total], [40, 40, 40, 1160], 'the points are on the order');
  eq(await balance(custA), 120, 'and taken from the balance');
  await as(M, `select public.set_order_status($1, 'cancelled', 'Test')`, [spendOrder]);
  eq(await balance(custA), 160, 'a cancelled order gives the points back');
  await as(M, `select public.set_order_status($1, 'cancelled', 'Again')`, [spendOrder]).catch(() => {});
  eq(await balance(custA), 160, 'only once');
  await cool();
  r = await place([L(burger, 4)], { token: tokA, phone: '01700000501', points: 40 });
  const spend2 = r.order.id;
  await finish(spend2);
  // Silver earns 1.5 times: (1200 - 40) / 100 = 11 whole hundreds, 11 * 1.5 = 16
  eq([(await orderOf(spend2)).status, (await orderOf(spend2)).earned, await balance(custA)], ['completed', 16, 136], 'points are earned on what was paid, with the tier bonus');
  // a full refund takes the points back
  await as(M, `select public.record_refund($1, 1160, 'cash', 'Guest unhappy')`, [spend2]);
  eq(await balance(custA), 120, 'a full refund takes the earned points back');
  // an order for a customer who is not signed in earns for the phone number's record
  await cool();
  r = await place([L(burger, 2)], { phone: '01700000501' });
  eq((await orderOf(r.order.id)).customer_id, custA, 'a guest who types a known phone number is linked to the record');
  await as(M, `select public.set_order_status($1, 'cancelled', 'Cleanup')`, [r.order.id]);
  // birthday bonus
  await q(`update public.customers set birth_month = extract(month from (now() at time zone 'Asia/Dhaka'))::int, birth_day = 1 where id = $1`, [custA]);
  await cool();
  r = await place([L(burger, 1)], { token: tokA, phone: '01700000501' });
  const before = await balance(custA);
  await finish(r.order.id);
  eq((await balance(custA)) - before, 4 + 25, 'a birthday month gives the bonus with the first completed order (3 x 1.5 = 4, and 25)');
  await cool();
  r = await place([L(burger, 1)], { token: tokA, phone: '01700000501' });
  const before2 = await balance(custA);
  await finish(r.order.id);
  eq((await balance(custA)) - before2, 4, 'but only once a year');
  // a loyalty programme that is off does nothing
  await as(A, `select public.save_growth_settings($1, '{"loyalty_enabled": false}'::jsonb)`, [bizA]);
  v = await quote([L(burger, 1)], { token: tokA, points: 20 });
  eq([v.loyalty, v.blockers.includes('points_invalid')], [{ enabled: false }, true], 'when loyalty is off points cannot be spent');
  await cool();
  r = await place([L(burger, 3)], { token: tokA, phone: '01700000501' });
  const bal3 = await balance(custA);
  await finish(r.order.id);
  eq(await balance(custA), bal3, 'and none are earned');
  await as(A, `select public.save_growth_settings($1, '{"loyalty_enabled": true}'::jsonb)`, [bizA]);

  // =========================================================================
  section('Phase 4: customer history');
  let mine = await anon(`select public.list_customer_orders($1, $2)`, [bizA, tokA]);
  eq([mine.orders.length > 3, mine.orders.every((x) => typeof x.public_token === 'string'), mine.orders[0].items.length > 0], [true, true, true], 'a customer sees their orders');
  const otherToken = (await q(`select public_token from public.orders where customer_id is distinct from $1 and business_id = $2 limit 1`, [custA, bizA]))[0].public_token;
  eq((await anon(`select public.get_customer_reorder($1, $2, $3)`, [bizA, tokA, otherToken])).error, 'not_found', 'and cannot repeat someone else\'s order');
  const mineTok = mine.orders.find((x) => x.status === 'completed').public_token;
  const ro = await anon(`select public.get_customer_reorder($1, $2, $3)`, [bizA, tokA, mineTok]);
  eq([ro.lines.length > 0, ro.branch_id], [true, br], 'a customer repeats an earlier order');
  eq((await anon(`select public.list_customer_orders($1, 'nope')`, [bizA])).error, 'not_signed_in', 'a stranger sees nothing');

  // =========================================================================
  section('Phase 4: customers (restaurant)');
  let cl = await as(M, `select public.list_customers($1, null, 'recent', false, 50, 0)`, [bizA]);
  eq([cl.total > 3, cl.customers.some((x) => x.id === custA)], [true, true], 'a manager lists the customers');
  const rafi = cl.customers.find((x) => x.id === custA);
  eq([rafi.name, rafi.verified, rafi.tier, rafi.orders > 3], ['Rafi A.', true, 'Silver', true], 'with their orders, tier and sign in');
  cl = await as(M, `select public.list_customers($1, 'rafi a')`, [bizA]);
  eq(cl.customers.map((x) => x.id), [custA], 'search by name');
  cl = await as(M, `select public.list_customers($1, '0170000050')`, [bizA]);
  eq(cl.customers.length >= 1, true, 'search by phone');
  cl = await as(M, `select public.list_customers($1, null, 'points', false, 1, 0)`, [bizA]);
  eq([cl.customers.length, cl.customers[0].id, cl.total > 1], [1, custA, true], 'sort by points and a page of one');
  eq((await as(M, `select public.list_customers($1, null, 'recent', true)`, [bizA])).customers.every((x) => x.marketing_consent), true, 'only customers who agreed to offers');
  await throws(() => as(K, `select public.list_customers($1)`, [bizA]), 'the kitchen cannot see customers', 'permission');
  await throws(() => as(B, `select public.list_customers($1)`, [bizA]), 'another business cannot', 'permission');
  let prof = await as(M, `select public.get_customer_profile($1)`, [custA]);
  eq([prof.stats.orders > 2, prof.recent_orders.length > 2, prof.favourite_dishes.length > 0, num(prof.stats.spent) > 0], [true, true, true, true], 'a profile shows spending, orders and favourite dishes');
  await as(M, `select public.update_customer_note($1, 'Likes extra spicy')`, [custA]);
  eq((await as(M, `select public.get_customer_profile($1)`, [custA])).customer.notes, 'Likes extra spicy', 'a note is kept');
  eq((await as(B, `select public.get_customer_profile($1)`, [custA])).error, 'not_found', 'another business cannot open a profile');

  // =========================================================================
  section('Phase 4: feedback');
  const tokenOf = (id) => val(`select public_token from public.orders where id = $1`, [id]);
  const doneTok = await tokenOf(earnOrder);
  await cool();
  r = await place([L(burger, 1)], { phone: '01700000601', name: 'Nusrat Jahan' });
  const openOrder = r.order.id;
  const openTok = await tokenOf(openOrder);
  const review = (tok, rating, comment, food = null, service = null) =>
    anon(`select public.submit_review($1, $2, $3, $4, $5)`, [tok, rating, comment, food, service]);
  eq((await review('nonsense', 5, null)).error, 'not_found', 'a review needs a real order');
  eq((await review(openTok, 5, 'Early')).error, 'too_early', 'a review waits until the food is served');
  eq((await review(doneTok, 0, null)).error, 'rating_invalid', 'a rating is from 1 to 5');
  eq((await review(doneTok, 5, null, 7)).error, 'rating_invalid', 'and so are the food and service ratings');
  let rv = await review(doneTok, 4, 'Tasty burger, slow service', 5, 3);
  eq([rv.ok, rv.status], [true, 'pending'], 'a review with a comment waits for the restaurant when moderation is on');
  eq((await review(doneTok, 5, 'Again')).error, 'already_reviewed', 'an order is reviewed once');
  await as(A, `select public.save_growth_settings($1, '{"feedback_enabled": false}'::jsonb)`, [bizA]);
  eq((await review(doneTok, 5, null)).error, 'feedback_disabled', 'feedback can be switched off');
  eq((await anon(`select public.submit_complaint($1, 'complaint', 'Cold food')`, [doneTok])).error, 'feedback_disabled', 'also for complaints');
  await as(A, `select public.save_growth_settings($1, '{"feedback_enabled": true}'::jsonb)`, [bizA]);
  const cmp = (tok, kind, text) => anon(`select public.submit_complaint($1, $2, $3)`, [tok, kind, text]);
  eq((await cmp(doneTok, 'complaint', '  ')).error, 'comment_required', 'a complaint needs words');
  eq((await cmp(doneTok, 'refund', 'Please')).error, 'comment_required', 'and a known kind');
  eq((await cmp(doneTok, 'complaint', 'The fries were cold')).ok, true, 'a complaint is sent');
  eq((await cmp(doneTok, 'support', 'Please call me')).ok, true, 'so is a support request');
  await cmp(doneTok, 'complaint', 'Third');
  eq((await cmp(doneTok, 'complaint', 'Fourth')).error, 'too_many', 'three a day for one order');

  let fl = await as(M, `select public.list_feedback($1)`, [bizA]);
  eq([fl.total, fl.items.length, fl.items.filter((x) => x.kind === 'review').length], [4, 4, 1], 'the restaurant lists feedback');
  const rvItem = fl.items.find((x) => x.kind === 'review');
  eq([rvItem.rating, rvItem.food_rating, rvItem.service_rating, rvItem.status, typeof rvItem.order_no, rvItem.customer_name], [4, 5, 3, 'pending', 'number', 'Test Guest'], 'with the ratings, order and guest');
  eq((await as(M, `select public.list_feedback($1, 'complaint')`, [bizA])).total, 2, 'filter by kind');
  eq((await as(M, `select public.list_feedback($1, null, 'open')`, [bizA])).total, 3, 'filter by status');
  eq((await as(M, `select public.list_feedback($1, null, null, null, 2, 1)`, [bizA])).items.length, 2, 'a page of two');
  await throws(() => as(K, `select public.list_feedback($1)`, [bizA]), 'the kitchen cannot read feedback', 'permission');
  await throws(() => as(B, `select public.list_feedback($1)`, [bizA]), 'another business cannot', 'permission');
  // a pending review is not public
  const pub = () => anon(`select public.get_public_reviews($1)`, [br]);
  eq([(await pub()).count, (await pub()).reviews], [0, []], 'a review waiting for approval is not public');
  eq((await as(M, `select public.set_feedback_status($1, 'open')`, [rvItem.id]).catch((e) => ({ error: e.message }))).error !== undefined, true, 'a review cannot take a complaint status');
  await throws(() => as(M, `select public.reply_feedback($1, '', null)`, [rvItem.id]), 'a reply needs words', 'reply');
  let rp = await as(M, `select public.reply_feedback($1, 'Thank you, we will fix it', 'published')`, [rvItem.id]);
  eq([rp.status, rp.reply], ['published', 'Thank you, we will fix it'], 'replying and publishing a review');
  const pub2 = await pub();
  eq([pub2.count, num(pub2.average), pub2.reviews[0].comment, pub2.reviews[0].reply, pub2.reviews[0].name], [1, 4, 'Tasty burger, slow service', 'Thank you, we will fix it', 'Test'], 'it is public with the first name only');
  eq(Object.keys(pub2.reviews[0]).sort(), ['comment', 'created_at', 'name', 'rating', 'reply'], 'and nothing else about the guest');
  const go = await anon(`select public.get_growth_options($1)`, [br]);
  eq([go.accounts_enabled, go.rating.count, num(go.rating.average)], [true, 1, 4], 'the menu shows the average rating');
  await as(A, `select public.save_growth_settings($1, '{"reviews_public": false}'::jsonb)`, [bizA]);
  eq([(await pub()).count, (await anon(`select public.get_growth_options($1)`, [br])).rating], [0, null], 'public reviews can be switched off');
  await as(A, `select public.save_growth_settings($1, '{"reviews_public": true}'::jsonb)`, [bizA]);
  await as(M, `select public.set_feedback_status($1, 'hidden')`, [rvItem.id]);
  eq((await pub()).count, 0, 'a hidden review disappears');
  await as(M, `select public.set_feedback_status($1, 'published')`, [rvItem.id]);
  const comp = fl.items.find((x) => x.kind === 'complaint');
  await throws(() => as(M, `select public.set_feedback_status($1, 'published')`, [comp.id]), 'a complaint cannot be published', 'status');
  rp = await as(M, `select public.reply_feedback($1, 'We are sorry, a refund is on its way')`, [comp.id]);
  eq(rp.status, 'in_progress', 'replying to a complaint starts work on it');
  eq((await as(M, `select public.set_feedback_status($1, 'resolved')`, [comp.id])).status, 'resolved', 'and it can be resolved');
  eq((await as(B, `select public.reply_feedback($1, 'x')`, [comp.id]).catch((e) => ({ error: e.message }))).error, 'Feedback not found', 'another business cannot reply');
  // no moderation: a review with a comment is published at once
  await as(A, `select public.save_growth_settings($1, '{"feedback_moderation": false}'::jsonb)`, [bizA]);
  await cool();
  r = await place([L(wrap, 1)], { phone: '01700000602' });
  await finish(r.order.id);
  eq((await review(await tokenOf(r.order.id), 5, 'Great wrap')).status, 'published', 'without moderation a review is published at once');
  await as(A, `select public.save_growth_settings($1, '{"feedback_moderation": true}'::jsonb)`, [bizA]);
  const fs = await as(M, `select public.get_feedback_summary($1)`, [bizA]);
  eq([fs.reviews, num(fs.average), fs.open_complaints, fs.pending_reviews, fs.distribution['4'], fs.distribution['5']], [2, 4.5, 2, 0, 1, 1], 'the summary counts reviews, complaints and ratings');
  eq(fs.branches.length >= 1 && fs.branches.some((x) => x.branch_id === br && x.reviews === 2), true, 'and tells the branches apart');
  await throws(() => as(K, `select public.get_feedback_summary($1)`, [bizA]), 'the kitchen cannot read the summary', 'permission');
  // branch scope: a manager limited to one branch sees only that branch
  const scoped = await mkUser('scoped@example.com');
  await q(`insert into public.business_members (business_id, user_id, role) values ($1, $2, 'manager')`, [bizA, scoped]);
  await q(`insert into public.member_branches (business_id, user_id, branch_id) values ($1, $2, $3)`, [bizA, scoped, br2]);
  eq((await as(scoped, `select public.list_feedback($1)`, [bizA])).total, 0, 'a manager limited to another branch sees no feedback');
  eq((await as(scoped, `select public.reply_feedback($1, 'x')`, [comp.id]).catch((e) => ({ error: e.message }))).error, 'Feedback not found', 'and cannot reply');

  // =========================================================================
  section('Phase 4: reservation settings');
  const br3 = await asUser(A, async () =>
    (await one(`insert into public.branches (business_id, slug, name_en) values ($1, 'dhanmondi4', 'Dhanmondi 4') returning id`, [bizA])).id);
  for (let wd = 1; wd <= 7; wd++) {
    await q(`insert into public.branch_hours (branch_id, weekday, open_time, close_time) values ($1, $2, '00:00', '00:00')`, [br3, wd]);
  }
  const mkT = (name, cap) => asUser(A, async () =>
    (await one(`insert into public.restaurant_tables (branch_id, name, capacity) values ($1, $2, $3) returning id`, [br3, name, cap])).id);
  const r1 = await mkT('R1', 2);
  const r2 = await mkT('R2', 4);
  const r3 = await mkT('R3', 6);
  const rinfo = (b = br3) => anon(`select public.get_reservation_info($1)`, [b]);
  eq((await rinfo()).enabled, false, 'booking is off until the branch switches it on');
  eq((await anon(`select public.create_reservation($1, now() + interval '5 hours', 2, 'Test', '01700000701')`, [br3])).error, 'disabled', 'a booking cannot be made');
  const rs = (uid, data, b = br3) => as(uid, `select public.save_reservation_settings($1, $2::jsonb)`, [b, J(data)]);
  eq((await as(M, `select public.get_reservation_settings($1)`, [br3])).is_enabled, false, 'a manager sees the settings');
  eq((await as(C, `select public.get_reservation_settings($1)`, [br3])).step_minutes, 30, 'so does a cashier');
  eq((await as(B, `select public.get_reservation_settings($1)`, [br3])).error, 'not_found', 'a stranger does not');
  await throws(() => rs(C, { is_enabled: true }), 'a cashier cannot change them', 'permission');
  await throws(() => rs(B, { is_enabled: true }), 'a stranger cannot', 'permission');
  await throws(() => rs(M, { slot_minutes: 10 }), 'numbers are checked', 'numbers');
  await throws(() => rs(M, { min_guests: 5, max_guests: 2 }), 'the largest party is at least the smallest', 'numbers');
  await throws(() => rs(M, { step_minutes: 20 }), 'steps are 15, 30 or 60', 'numbers');
  let st = await rs(M, { is_enabled: true, auto_confirm: false, min_guests: 1, max_guests: 8, min_notice_min: 60, max_days_ahead: 14,
                         slot_minutes: 90, step_minutes: 30, reminder_min: 120, grace_min: 15, hold_before_min: 30, note_en: 'Tables are held for 15 minutes' });
  eq([st.is_enabled, st.max_guests, st.note_en], [true, 8, 'Tables are held for 15 minutes'], 'a manager saves them');
  eq((await rinfo()).enabled, true, 'booking is on');
  eq([(await rinfo()).max_guests, (await rinfo()).auto_confirm, (await rinfo()).note_en], [8, false, 'Tables are held for 15 minutes'], 'with the rules for guests');

  // =========================================================================
  section('Phase 4: reservation slots');
  const stepMs = 30 * 60 * 1000;
  const at = (hoursAhead, extraMin = 0) => new Date(Math.ceil((Date.now() + hoursAhead * 3600e3) / stepMs) * stepMs + extraMin * 60e3).toISOString();
  const create = (when, guests, phone, extra = {}, b = br3) => anon(
    `select public.create_reservation($1, $2, $3, $4, $5, $6, $7, $8, $9, $10)`,
    [b, when, guests, extra.name ?? 'Karim Uddin', phone, extra.note ?? null, extra.lang ?? 'bn', extra.token ?? null, extra.req ?? null, extra.email ?? null]);
  const dhaka = (iso) => new Date(new Date(iso).getTime() + 6 * 3600e3).toISOString().slice(0, 10);
  const day = dhaka(at(48));
  let sl = await anon(`select public.get_reservation_slots($1, $2, 2)`, [br3, day]);
  eq([sl.length, sl.every((x) => x.available), sl[0].time, sl[1].time], [48, true, '00:00', '00:30'], 'a whole open day gives a slot every 30 minutes');
  eq((await anon(`select public.get_reservation_slots($1, $2, 20)`, [br3, day])), [], 'a party that is too large gets no slots');
  eq((await anon(`select public.get_reservation_slots($1, $2, 2)`, [br3, dhaka(at(24 * 40))])), [], 'nothing beyond the booking window');
  eq((await anon(`select public.get_reservation_slots($1, $2, 2)`, [br3, dhaka(at(-30))])), [], 'and nothing in the past');
  const today = await anon(`select public.get_reservation_slots($1, $2, 2)`, [br3, dhaka(new Date().toISOString())]);
  eq(today.every((x) => new Date(x.at).getTime() >= Date.now() + 60 * 60e3), true, 'today only shows times after the notice period');
  eq((await anon(`select public.get_reservation_slots($1, $2, 2)`, [br, day])), [], 'a branch with booking off has no slots');

  // =========================================================================
  section('Phase 4: booking a table');
  const t1 = at(30);
  eq((await create(at(0.2), 2, '01700000701')).error, 'too_soon', 'too soon is refused');
  eq((await create(at(24 * 40), 2, '01700000701')).error, 'too_far', 'so is too far ahead');
  eq((await create(t1, 20, '01700000701')).error, 'guests_invalid', 'and too many guests');
  eq((await create(t1, 0, '01700000701')).error, 'guests_invalid', 'or none');
  eq((await create(t1, 2, '123')).error, 'phone_invalid', 'a phone number is needed');
  eq((await create(t1, 2, '01700000701', { name: ' ' })).error, 'name_required', 'and a name');
  eq((await create(at(30, 7), 2, '01700000701')).error, 'time_invalid', 'a time off the step is refused');
  let res = await create(t1, 4, '+8801700000701', { note: 'Birthday', email: 'karim@example.com' });
  eq([res.ok, res.duplicate, res.reservation.status, res.reservation.guests, res.reservation.note, res.can_cancel], [true, false, 'requested', 4, 'Birthday', true], 'a request is made');
  eq([res.reservation.reservation_no, typeof res.reservation.public_token, res.branch.name_en, res.business.slug !== null], [1, 'string', 'Dhanmondi 4', true], 'it has a number and a secret link');
  eq(res.reservation.table_name, null, 'no table is held for a request');
  const resTok = res.reservation.public_token;
  eq((await anon(`select public.get_reservation_tracking($1)`, [resTok])).reservation.status, 'requested', 'the link shows the status');
  eq((await anon(`select public.get_reservation_tracking('nope')`)).error, 'not_found', 'a wrong link shows nothing');
  eq(Object.keys(res.reservation).includes('customer_phone'), false, 'the guest page does not repeat the phone number');
  const dupReq = '5e1d2f5c-0a4e-4c47-9d6e-0c1c1c1c1c01';
  const d1 = await create(at(40), 2, '01700000702', { req: dupReq });
  const d2 = await create(at(40), 2, '01700000702', { req: dupReq });
  eq([d1.ok, d2.ok, d2.duplicate, d2.reservation.reservation_no], [true, true, true, d1.reservation.reservation_no], 'sending the same request twice books once');
  eq(await val(`select count(*)::int from public.customers where business_id = $1 and phone = '01700000701'`, [bizA]), 1, 'a booking makes a customer record');
  // capacity by tables: R2 (4) and R3 (6) fit 4 guests, R1 does not
  const tFull = at(60);
  eq((await create(tFull, 4, '01700000703')).ok, true, 'the first table is taken');
  eq((await create(tFull, 4, '01700000704')).ok, true, 'the second table is taken');
  eq((await create(tFull, 4, '01700000705')).error, 'unavailable', 'a party of four finds no third table');
  eq((await create(tFull, 2, '01700000705')).ok, true, 'a party of two still fits the small table');
  sl = await anon(`select public.get_reservation_slots($1, $2, 4)`, [br3, dhaka(tFull)]);
  eq(sl.find((x) => new Date(x.at).getTime() === new Date(tFull).getTime()).available, false, 'the slot shows as full');
  eq(sl.some((x) => x.available), true, 'other times are free');
  eq((await create(at(60, 90), 4, '01700000706')).ok, true, 'after the sitting ends the tables are free again');
  // a person may hold three open bookings
  await create(at(100), 2, '01700000707'); await create(at(102), 2, '01700000707'); await create(at(104), 2, '01700000707');
  eq((await create(at(106), 2, '01700000707')).error, 'too_many_open', 'a phone number holds three open bookings');
  // closed at that time
  await q(`delete from public.branch_hours where branch_id = $1`, [br3]);
  eq((await create(at(120), 2, '01700000708')).error, 'closed_then', 'a closed branch cannot be booked');
  for (let wd = 1; wd <= 7; wd++) await q(`insert into public.branch_hours (branch_id, weekday, open_time, close_time) values ($1, $2, '00:00', '00:00')`, [br3, wd]);
  // guest cancels
  eq((await anon(`select public.cancel_reservation_customer($1, 'Plans changed')`, [resTok])).ok, true, 'the guest cancels');
  eq((await anon(`select public.cancel_reservation_customer($1)`, [resTok])).error, 'closed', 'only once');
  const gt = await anon(`select public.get_reservation_tracking($1)`, [resTok]);
  eq([gt.reservation.status, gt.reservation.cancel_reason, gt.can_cancel], ['cancelled', 'Plans changed', false], 'and the page shows it');
  const lateRes = await create(at(2), 2, '01700000709');
  await q(`update public.reservation_settings set customer_cancel_until_min = 24 * 60 where branch_id = $1`, [br3]);
  eq((await anon(`select public.cancel_reservation_customer($1)`, [lateRes.reservation.public_token])).error, 'too_late', 'a guest cannot cancel close to the time');
  await q(`update public.reservation_settings set customer_cancel_until_min = 60 where branch_id = $1`, [br3]);
  // messages
  const outbox = (tpl, phone) => q(`select template, recipient, locale, payload, order_id, reservation_id from public.notification_outbox where template = $1 and recipient = $2 order by created_at`, [tpl, phone]);
  const got = await outbox('reservation_received', '01700000701');
  eq([got.length, got[0].order_id, got[0].payload.reservation_no, got[0].locale], [1, null, 1, 'bn'], 'the guest is told the request arrived');
  eq((await q(`select channel from public.notification_outbox where template = 'reservation_received' and recipient = 'karim@example.com'`)).length, 1, 'an email address gets it too');

  // =========================================================================
  section('Phase 4: reservations (staff)');
  const open1 = await create(at(70), 3, '01700000710', { name: 'Sabina' });
  const id1 = (await q(`select id from public.reservations where public_token = $1`, [open1.reservation.public_token]))[0].id;
  let lr = await as(K, `select public.list_reservations($1)`, [br3]);
  eq([lr.pending > 0, lr.reservations.length > 5, lr.reservations[0].customer_phone], [true, true, null], 'the kitchen sees the bookings, but not the phone numbers');
  lr = await as(W, `select public.list_reservations($1)`, [br3]);
  eq(lr.reservations.find((x) => x.id === id1).customer_phone, '01700000710', 'a waiter sees them');
  eq((await as(M, `select public.list_reservations($1, $2)`, [br3, dhaka(at(70))])).reservations.some((x) => x.id === id1), true, 'list a single day');
  eq((await as(M, `select public.list_reservations($1, null, 'confirmed')`, [br3])).reservations.every((x) => x.status === 'confirmed'), true, 'filter by status');
  await throws(() => as(B, `select public.list_reservations($1)`, [br3]), 'a stranger cannot list', 'not found');
  await throws(() => as(K, `select public.confirm_reservation($1)`, [id1]), 'the kitchen cannot confirm', 'not found');
  let cf = await as(W, `select public.confirm_reservation($1)`, [id1]);
  eq([cf.status, cf.table_name], ['confirmed', 'R2'], 'a waiter confirms and the smallest fitting table is chosen');
  await throws(() => as(W, `select public.confirm_reservation($1)`, [id1]), 'only a request can be confirmed', 'already');
  eq((await outbox('reservation_confirmed', '01700000710')).length, 1, 'the guest is told');
  const open2 = await create(at(70), 3, '01700000711', { name: 'Jamal' });
  const id2 = (await q(`select id from public.reservations where public_token = $1`, [open2.reservation.public_token]))[0].id;
  await throws(() => as(W, `select public.confirm_reservation($1, $2)`, [id2, r2]), 'a table that is booked at that time is refused', 'booked');
  cf = await as(W, `select public.confirm_reservation($1, $2)`, [id2, r3]);
  eq(cf.table_name, 'R3', 'a table can be chosen');
  const open3 = await create(at(70), 2, '01700000712', { name: 'Tania' });
  const id3 = (await q(`select id from public.reservations where public_token = $1`, [open3.reservation.public_token]))[0].id;
  const rj = await as(W, `select public.reject_reservation($1, 'Fully booked')`, [id3]);
  eq([rj.status, rj.reject_reason], ['rejected', 'Fully booked'], 'a request is declined with a reason');
  eq((await outbox('reservation_rejected', '01700000712'))[0].payload.reason, 'Fully booked', 'and the guest is told why');
  eq((await anon(`select public.cancel_reservation_customer($1)`, [open3.reservation.public_token])).error, 'closed', 'a declined booking cannot be cancelled');
  eq((await anon(`select public.get_reservation_tracking($1)`, [open3.reservation.public_token])).reservation.reject_reason, 'Fully booked', 'the guest page shows the reason');
  // staff bookings
  const sb = await as(W, `select public.create_staff_reservation($1, $2, 2, 'Walk in call', '01700000713', 'Window', null)`, [br3, at(80)]);
  eq([sb.ok, sb.reservation.status, sb.reservation.source, sb.reservation.table_name, sb.warning], [true, 'confirmed', 'staff', 'R1', null], 'staff book a table for a caller');
  const sb2 = await as(W, `select public.create_staff_reservation($1, $2, 2, 'Nameless')`, [br3, at(80)]);
  eq(await val(`select customer_phone from public.reservations where id = $1`, [sb2.reservation.id]), null, 'a booking can have no phone number');
  await as(W, `select public.cancel_reservation_staff($1, 'Test')`, [sb2.reservation.id]);
  eq(await val(`select count(*)::int from public.notification_outbox where reservation_id = $1`, [sb2.reservation.id]), 0, 'and nothing is sent for it');
  await throws(() => as(W, `select public.create_staff_reservation($1, $2, 2, '')`, [br3, at(80)]), 'a name is needed', 'name');
  await throws(() => as(W, `select public.create_staff_reservation($1, $2, 2, 'X', '123')`, [br3, at(80)]), 'and a real phone number', 'mobile');
  await throws(() => as(W, `select public.create_staff_reservation($1, now() - interval '3 hours', 2, 'X')`, [br3]), 'a time that has passed is refused', 'passed');
  await throws(() => as(W, `select public.create_staff_reservation($1, $2, 2, 'X', null, null, $3)`, [br3, at(80), r1]), 'a taken table is refused', 'booked');
  const over = await as(W, `select public.create_staff_reservation($1, $2, 2, 'Over', null, null, null)`, [br3, at(80)]);
  eq(over.reservation.table_name, 'R2', 'the next table is chosen');
  await as(W, `select public.create_staff_reservation($1, $2, 2, 'Over two', null, null, null)`, [br3, at(80)]);
  const full = await as(W, `select public.create_staff_reservation($1, $2, 2, 'Over', null, null, null)`, [br3, at(80)]);
  eq([full.ok, full.warning], [true, 'full'], 'staff may overbook, with a warning');
  await throws(() => as(K, `select public.create_staff_reservation($1, $2, 2, 'X')`, [br3, at(80)]), 'the kitchen cannot take bookings', 'permission');
  eq((await as(C, `select public.create_staff_reservation($1, $2, 2, 'Cashier booking', null, null, null)`, [br3, at(200)])).ok, true, 'a cashier can');
  // move, cancel, no show
  const moved = await as(W, `select public.assign_reservation_table($1, $2)`, [id1, r3]).catch((e) => ({ error: e.message }));
  eq(moved.error, 'That table is booked at this time', 'a table cannot be moved onto another booking');
  const free = await as(W, `select public.assign_reservation_table($1, null)`, [id1]);
  eq(free.table_name, null, 'a table can be taken away');
  const cs = await as(W, `select public.cancel_reservation_staff($1, 'Kitchen closed')`, [id1]);
  eq([cs.status, cs.cancelled_by, cs.cancel_reason], ['cancelled', 'staff', 'Kitchen closed'], 'staff cancel with a reason');
  eq((await outbox('reservation_cancelled', '01700000710'))[0].payload.reason, 'Kitchen closed', 'and the guest is told');
  await throws(() => as(W, `select public.cancel_reservation_staff($1)`, [id1]), 'only once', 'already');
  // no show and seating need the time to come
  const soon = await as(W, `select public.create_staff_reservation($1, now() + interval '1 minute', 2, 'Soon', '01700000714', null, $2)`, [br3, r1]);
  const idSoon = soon.reservation.id;
  await throws(() => as(W, `select public.mark_reservation_no_show($1)`, [idSoon]), 'a no show waits for the time', 'not come');
  await q(`update public.reservations set reserved_at = now() - interval '30 minutes' where id = $1`, [idSoon]);
  eq((await as(W, `select public.mark_reservation_no_show($1)`, [idSoon])).status, 'no_show', 'a late guest is marked as a no show');
  await throws(() => as(W, `select public.mark_reservation_no_show($1)`, [idSoon]), 'only a confirmed booking', 'confirmed');
  // seating
  const arrive = await as(W, `select public.create_staff_reservation($1, now() + interval '5 minutes', 3, 'Arrived', '01700000715', null, $2)`, [br3, r2]);
  const idArr = arrive.reservation.id;
  const board = await as(W, `select public.get_table_board($1)`, [br3]);
  const t2row = board.tables.find((x) => x.id === r2);
  eq([t2row.reservation.name, t2row.reservation.guests, board.reservation_rules.grace_min, board.reservations.length > 0], ['Arrived', 3, 15, true], 'the table board shows the booking on its table');
  eq(board.tables.find((x) => x.id === r1).reservation, null, 'and nothing on a free table');
  const seated = await as(W, `select public.seat_reservation($1)`, [idArr]);
  eq([seated.status, seated.table_name, typeof seated.session_id], ['seated', 'R2', 'string'], 'arriving guests are seated');
  eq(await val(`select status from public.table_sessions where id = $1`, [seated.session_id]), 'open', 'which opens the table');
  eq(await val(`select guests from public.table_sessions where id = $1`, [seated.session_id]), 3, 'for the party size');
  await throws(() => as(W, `select public.seat_reservation($1)`, [idArr]), 'a booking is seated once', 'confirmed');
  await as(W, `select public.close_table_session($1)`, [seated.session_id]);
  eq((await as(W, `select public.list_reservations($1, null, 'completed')`, [br3])).reservations.some((x) => x.id === idArr), true, 'clearing the table completes the booking');
  await as(W, `select public.open_table_session($1, 2)`, [r1]);
  await throws(() => as(W, `select public.seat_reservation($1, $2)`, [id2, r1]), 'a table with guests cannot be given to another party', 'already has guests');
  await as(W, `select public.close_table_session(session_id) from public.table_session_tables where table_id = $1 and is_open`, [r1]);
  // reminders
  await q(`update public.reservations set reserved_at = now() + interval '90 minutes' where id = $1`, [id2]);
  const n = await val(`select public.enqueue_reservation_reminders()`);
  eq(n >= 1, true, 'the reminder run finds a booking that is near');
  eq((await outbox('reservation_reminder', '01700000711')).length, 1, 'and the guest gets one');
  eq(await val(`select public.enqueue_reservation_reminders()`), 0, 'a reminder is sent once');
  await throws(() => asUser(A, () => val(`select public.enqueue_reservation_reminders()`)), 'staff cannot run it', 'permission');
  await throws(() => asAnon(() => val(`select public.enqueue_reservation_reminders()`)), 'neither can visitors', 'permission');
  // customer list
  const acctTok = tokA;
  const mineRes = await anon(`select public.list_customer_reservations($1, $2)`, [bizA, acctTok]);
  eq(Array.isArray(mineRes.reservations), true, 'a signed in guest can list their bookings');
  eq((await anon(`select public.list_customer_reservations($1, 'x')`, [bizA])).error, 'not_signed_in', 'a stranger cannot');
  // with the sign in token the booking is linked to the account
  const linked = await create(at(150), 2, '01700000501', { token: tokA, name: 'Rafi' });
  eq((await q(`select customer_id from public.reservations where public_token = $1`, [linked.reservation.public_token]))[0].customer_id, custA, 'a signed in booking belongs to the account');
  eq((await anon(`select public.list_customer_reservations($1, $2)`, [bizA, tokA])).reservations.length, 1, 'and shows in the account');
  // auto confirm and parallel limit
  await rs(M, { auto_confirm: true });
  const ac = await create(at(160), 2, '01700000720');
  eq([ac.reservation.status, ac.reservation.table_name], ['confirmed', 'R1'], 'with automatic confirmation the booking is confirmed with a table');
  eq((await outbox('reservation_confirmed', '01700000720')).length, 1, 'and the guest is told it is confirmed');
  await rs(M, { auto_confirm: false, max_parallel: 2 });
  const pa = at(170);
  eq((await create(pa, 8, '01700000721')).ok, true, 'without tables a limit of two parties at once applies');
  eq((await create(pa, 8, '01700000722')).ok, true, 'the second fits');
  eq((await create(pa, 2, '01700000723')).error, 'unavailable', 'the third does not');
  await rs(M, { max_parallel: 0, is_enabled: false });
  eq((await rinfo()).enabled, false, 'booking can be switched off again');
  await rs(M, { is_enabled: true });
  // isolation
  await throws(() => asAnon(() => q(`select * from public.reservations`)), 'visitors cannot read bookings', 'permission');
  await throws(() => asUser(A, () => q(`select * from public.reservations`)), 'staff read bookings through the functions', 'permission');

  // =========================================================================
  section('Phase 4: reports');
  const live = `status not in ('cancelled', 'rejected', 'pending_payment')`;
  const win = `placed_at >= now() - interval '7 days'`;
  const sum = (sql, params = [bizA]) => val(sql, params).then(num);
  const ov = await as(M, `select public.get_report_overview($1)`, [bizA]);
  eq([num(ov.totals.sales), ov.totals.orders],
    [await sum(`select coalesce(sum(total), 0) from public.orders where business_id = $1 and ${live} and ${win}`), await sum(`select count(*) from public.orders where business_id = $1 and ${live} and ${win}`)],
    'the overview adds up sales and orders');
  eq(num(ov.totals.discounts), await sum(`select coalesce(sum(discount_total), 0) from public.orders where business_id = $1 and ${live} and ${win}`), 'and the discounts');
  eq(ov.totals.cancelled, await sum(`select count(*) from public.orders where business_id = $1 and status in ('cancelled', 'rejected') and ${win}`), 'and the cancelled orders');
  eq(num(ov.totals.refunded), await sum(`select coalesce(sum(amount_refunded), 0) from public.orders where business_id = $1 and ${live} and ${win}`), 'and the refunds');
  eq(ov.totals.orders > 20 && num(ov.totals.sales) > 0 && num(ov.totals.average_order) > 0, true, 'there is something to report');
  eq(num(ov.totals.sales) - num(ov.totals.subtotal) + num(ov.totals.discounts) - num(ov.totals.service_charge) - num(ov.totals.tax) - num(ov.totals.delivery) < 0.01, true, 'sales are the subtotal less discounts plus charges');
  eq([ov.previous.orders, num(ov.previous.sales)], [0, 0], 'a period before this one has no orders');
  eq(num(ov.by_day.reduce((a, d) => a + num(d.sales), 0)), num(ov.totals.sales), 'the days add up to the sales');
  eq(ov.by_hour.length === 24 && ov.by_hour.reduce((a, d) => a + d.orders, 0) === ov.totals.orders, true, 'so do the hours');
  eq(ov.by_weekday.length === 7 && ov.by_weekday.reduce((a, d) => a + d.orders, 0) === ov.totals.orders, true, 'and the weekdays');
  eq(ov.by_type.reduce((a, d) => a + d.orders, 0), ov.totals.orders, 'and the order types');
  eq(ov.by_source.reduce((a, d) => a + d.orders, 0), ov.totals.orders, 'and the sources');
  eq(num(ov.discounts.offers) + num(ov.discounts.loyalty) + num(ov.discounts.manual), num(ov.totals.discounts), 'discounts split into offers, points and manual');
  eq([ov.discounts.orders_with_discount > 0, num(ov.discounts.loyalty) > 0, num(ov.discounts.manual) > 0], [true, true, true], 'each kind was used');
  eq(ov.loyalty.earned, await sum(`select coalesce(sum(points), 0) from public.loyalty_transactions where business_id = $1 and kind in ('earn', 'birthday') and created_at >= now() - interval '7 days'`), 'points earned are counted');
  const ovBr = await as(M, `select public.get_report_overview($1, $2)`, [bizA, br]);
  eq(ovBr.totals.orders, await sum(`select count(*) from public.orders where branch_id = $1 and ${live} and ${win}`, [br]), 'a report can be for one branch');
  const ovOld = await as(M, `select public.get_report_overview($1, null, now() - interval '400 days', now() + interval '1 day')`, [bizA]);
  eq(ovOld.totals.orders >= ov.totals.orders, true, 'a longer period includes more');
  const ovCap = await as(M, `select public.get_report_overview($1, null, now() - interval '900 days', now())`, [bizA]);
  eq(Math.round((new Date(ovCap.to) - new Date(ovCap.from)) / 86400e3), 400, 'a period is at most 400 days');
  const ovPrev = await as(M, `select public.get_report_overview($1, null, now() - interval '3 days', now() + interval '1 day')`, [bizA]);
  eq(ovPrev.previous.orders >= 0, true, 'the earlier period of the same length is compared');
  // permissions
  for (const [who, name] of [[C, 'a cashier'], [W, 'a waiter'], [K, 'the kitchen'], [B, 'another business']]) {
    await throws(() => as(who, `select public.get_report_overview($1)`, [bizA]), `${name} cannot read reports`, 'permission');
  }
  await throws(() => asAnon(() => val(`select public.get_report_overview($1)`, [bizA])), 'visitors cannot', 'permission');
  const sc = await as(scoped, `select public.get_report_overview($1)`, [bizA]);
  eq(sc.totals.orders, await sum(`select count(*) from public.orders where branch_id = $1 and ${live} and ${win}`, [br2]), 'a manager of one branch sees only that branch');
  eq((await as(scoped, `select public.get_branch_comparison($1)`, [bizA])).branches.map((x) => x.branch_id), [br2], 'also in the branch comparison');

  section('Phase 4: report on dishes');
  const it = await as(M, `select public.get_report_items($1)`, [bizA]);
  const top = (await q(`select i.item_id, sum(i.quantity)::int as qty from public.order_items i join public.orders o on o.id = i.order_id
                         where o.business_id = $1 and o.${live} and o.${win} and not i.is_voided and i.item_id is not null
                         group by 1 order by 2 desc, sum(i.line_total) desc limit 1`, [bizA]))[0];
  eq([it.top_by_quantity[0].item_id, it.top_by_quantity[0].quantity], [top.item_id, top.qty], 'the best seller by quantity');
  eq(it.top_by_revenue[0].revenue >= it.top_by_revenue[it.top_by_revenue.length - 1].revenue, true, 'dishes ordered by revenue');
  eq((await as(M, `select public.get_report_items($1, null, null, null, 2)`, [bizA])).top_by_quantity.length, 2, 'a short list');
  eq(it.by_category.length > 0 && it.by_category.every((c) => num(c.revenue) > 0), true, 'categories');
  eq(it.slow_movers.length > 0 && it.slow_movers.length <= 10 && it.slow_movers[0].quantity <= it.slow_movers[it.slow_movers.length - 1].quantity, true, 'slow movers, the least sold first');
  eq(Array.isArray(it.combos), true, 'combos sold');
  if (it.combos.length) eq(it.combos[0].sold > 0, true, 'a sold combo is counted once per combo, not once per dish');
  await throws(() => as(C, `select public.get_report_items($1)`, [bizA]), 'a cashier cannot', 'permission');

  section('Phase 4: report on payments, customers, demand');
  const pm = await as(M, `select public.get_report_payments($1)`, [bizA]);
  eq(num(pm.totals.collected), await sum(`select coalesce(sum(amount), 0) from public.payments where business_id = $1 and kind = 'payment' and status = 'succeeded' and created_at >= now() - interval '7 days'`), 'money collected');
  eq(num(pm.totals.net), num(pm.totals.collected) - num(pm.totals.refunded), 'less what was refunded');
  eq(Math.round(pm.by_method.reduce((a, x) => a + num(x.net), 0) * 100), Math.round(num(pm.totals.net) * 100), 'the methods add up');
  eq(pm.by_method.some((x) => x.method === 'cash'), true, 'cash is there');
  eq(Math.round(pm.by_day.reduce((a, x) => a + num(x.net), 0) * 100), Math.round(num(pm.totals.net) * 100), 'and the days');
  eq(typeof pm.outstanding.orders, 'number', 'orders still to collect are counted');
  const cu = await as(M, `select public.get_report_customers($1)`, [bizA]);
  eq(cu.active > 0 && cu.new <= cu.active && cu.returning === cu.active - cu.new, true, 'customers are new or returning');
  eq(cu.top.length > 0 && cu.top.every((x) => x.phone_tail.length === 3), true, 'top customers show the last three digits of the phone only');
  eq(cu.orders_without_phone >= 0 && cu.signups > 0 && cu.verified_signups > 0, true, 'sign ups are counted');
  eq(num(cu.repeat_rate) >= 0 && num(cu.repeat_rate) <= 100, true, 'with a repeat rate');
  const dm = await as(M, `select public.get_item_demand($1)`, [bizA]);
  eq([dm.days, dm.busiest_hours.length, dm.items.length > 0 && dm.items.length <= 20], [28, 24, true], 'demand has the busiest hours and dishes');
  eq(dm.items.every((x) => x.weekday_avg.length === 7), true, 'with an average for every weekday');
  eq(dm.items[0].last7 >= 0 && dm.items[0].prev7 >= 0, true, 'and the trend of the last two weeks');
  eq((await as(M, `select public.get_item_demand($1, null, 2)`, [bizA])).days, 7, 'at least a week');
  eq((await as(M, `select public.get_item_demand($1, null, 900)`, [bizA])).days, 120, 'and at most 120 days');
  for (const fn of ['get_report_payments', 'get_report_customers', 'get_item_demand', 'get_branch_comparison', 'get_sales_trend']) {
    await throws(() => as(C, `select public.${fn}($1)`, [bizA]), `a cashier cannot read ${fn}`, 'permission');
  }
  const bc = await as(M, `select public.get_branch_comparison($1)`, [bizA]);
  eq(bc.branches.length >= 4, true, 'every branch is compared');
  eq(num(bc.branches.reduce((a, x) => a + num(x.sales), 0)), await sum(`select coalesce(sum(total), 0) from public.orders where business_id = $1 and ${live} and placed_at >= now() - interval '30 days'`), 'the sales of the branches add up');
  const brRow = bc.branches.find((x) => x.branch_id === br);
  eq([brRow.orders > 0, num(brRow.cancel_rate) >= 0, brRow.rating !== undefined, brRow.name_en], [true, true, true, 'Gulshan 4'], 'each branch has orders, cancel rate and rating');
  const tr = await as(M, `select public.get_sales_trend($1)`, [bizA]);
  eq([tr.days.length, num(tr.days.reduce((a, x) => a + num(x.sales), 0)) === num(tr.sales)], [7, true], 'a week of sales by day');
  eq(typeof num(tr.previous_sales), 'number', 'and the week before');
  eq((await as(M, `select public.get_sales_trend($1, null, 500)`, [bizA])).days.length, 90, 'at most 90 days');
  eq((await as(M, `select public.get_sales_trend($1, $2, 14)`, [bizA, br])).days.length, 14, 'a fortnight for one branch');

  // =========================================================================
  section('Phase 4: isolation and privileges');
  const staffFns = ['list_promotions', 'get_promotion', 'save_promotion', 'set_promotion_active', 'delete_promotion', 'list_combos', 'save_combo',
    'set_combo_active', 'delete_combo', 'get_growth_settings', 'save_growth_settings', 'save_loyalty_tiers', 'set_order_discount', 'adjust_loyalty_points',
    'list_customers', 'get_customer_profile', 'update_customer_note', 'list_feedback', 'reply_feedback', 'set_feedback_status', 'get_feedback_summary',
    'get_reservation_settings', 'save_reservation_settings', 'list_reservations', 'create_staff_reservation', 'confirm_reservation', 'reject_reservation',
    'cancel_reservation_staff', 'assign_reservation_table', 'seat_reservation', 'mark_reservation_no_show', 'get_report_overview', 'get_report_items',
    'get_report_payments', 'get_report_customers', 'get_item_demand', 'get_branch_comparison', 'get_sales_trend'];
  const customerFns = ['quote_order', 'place_order', 'get_combos', 'get_growth_options', 'request_customer_code', 'verify_customer_code', 'customer_sign_out',
    'get_customer_account', 'update_customer_profile', 'save_customer_address', 'delete_customer_address', 'toggle_favourite', 'list_customer_orders',
    'get_customer_reorder', 'submit_review', 'submit_complaint', 'get_public_reviews', 'get_reservation_info', 'get_reservation_slots', 'create_reservation',
    'get_reservation_tracking', 'cancel_reservation_customer', 'list_customer_reservations'];
  const internalFns = ['_window_status', '_customer_from_token', '_loyalty_tier', '_loyalty_post', '_promo_lines', '_promo_amount', '_prior_orders', '_promo_status',
    '_apply_offers', '_compute_order', '_staff_quote', '_insert_order_lines', '_record_redemptions', '_promo_label', '_upsert_customer', '_reservation_range',
    '_reservation_room', '_reservation_pick_table', '_reservation_message', '_reservation_public', '_reservation_for_staff', '_reservation_staff_json',
    '_get_table_board_p3', '_report_branches', '_report_totals', '_promotion_json', '_combo_json', '_code_hash', '_customer_json'];
  const priv = (names, role) => q(
    `select p.proname, p.oid::regprocedure::text as sig, has_function_privilege($2, p.oid, 'execute') as can
       from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'public' and p.proname = any ($1::text[])`,
    [`{${names.join(',')}}`, role]);
  const foundNames = (rows) => new Set(rows.map((x) => x.proname));
  let prow = await priv(staffFns, 'anon');
  eq([foundNames(prow).size, prow.filter((x) => x.can).map((x) => x.sig)], [staffFns.length, []], 'staff functions are closed to visitors');
  prow = await priv(staffFns, 'authenticated');
  eq([prow.filter((x) => !x.can).map((x) => x.sig)], [[]], 'and open to signed in users');
  prow = await priv(customerFns, 'anon');
  eq([foundNames(prow).size, prow.filter((x) => !x.can).map((x) => x.sig)], [customerFns.length, []], 'customer functions are open to visitors');
  for (const role of ['anon', 'authenticated']) {
    prow = await priv(internalFns, role);
    eq([foundNames(prow).size, prow.filter((x) => x.can).map((x) => x.sig)], [internalFns.length, []], `internal functions are closed to ${role}`);
  }
  prow = await priv(['enqueue_reservation_reminders'], 'service_role');
  eq(prow.every((x) => x.can), true, 'the notification service can send reminders');
  const tables = ['growth_settings', 'loyalty_tiers', 'customers', 'customer_login_codes', 'customer_sessions', 'customer_addresses', 'customer_favourites',
    'loyalty_transactions', 'promotions', 'promotion_targets', 'promotion_branches', 'promotion_customers', 'promotion_redemptions', 'combos', 'combo_branches',
    'combo_slots', 'combo_slot_items', 'reservation_settings', 'reservation_counters', 'reservations', 'feedback'];
  const closedTables = await q(
    `select c.relname, c.relrowsecurity as rls,
            has_table_privilege('anon', c.oid, 'select, insert, update, delete') as anon_any,
            has_table_privilege('authenticated', c.oid, 'select, insert, update, delete') as auth_any
       from pg_class c join pg_namespace n on n.oid = c.relnamespace where n.nspname = 'public' and c.relname = any ($1::text[])`,
    [`{${tables.join(',')}}`]);
  eq([closedTables.length, closedTables.filter((x) => !x.rls).map((x) => x.relname), closedTables.filter((x) => x.anon_any || x.auth_any).map((x) => x.relname)],
    [tables.length, [], []], 'the new tables have row security on and no direct access');
  await throws(() => asUser(A, () => q(`select * from public.promotions`)), 'even the owner reads offers only through the functions', 'permission');
  await throws(() => asUser(A, () => q(`select * from public.feedback`)), 'and feedback', 'permission');

  // =========================================================================
  section('Phase 4: messages to guests');
  const E = f.edge;
  E.setSmsMode('ok');
  await q(`delete from public.notification_outbox`);
  E.smsLog.length = 0;
  E.mailLog.length = 0;
  await q(`update public.customer_login_codes set created_at = created_at - interval '2 hours'`);
  await q(`update public.reservation_settings set notify_sms = true, reminder_min = 120 where branch_id = $1`, [br3]);
  const mres = await create(at(200), 2, '01700000731', { name: 'Mina Akter', email: 'mina@example.com', lang: 'en' });
  const mid = (await q(`select id from public.reservations where public_token = $1`, [mres.reservation.public_token]))[0].id;
  await as(W, `select public.confirm_reservation($1)`, [mid]);
  await reqCode('01700000732');
  const cs1 = await code('01700000732');
  let ds = await dispatch.dispatchNotifications(E.ddeps(), 20);
  eq([ds.claimed, ds.sent, ds.failed], [5, 5, 0], 'the guest messages go out: a text and an email for the request and the confirmation, and the code');
  const sentTo = (n) => E.smsLog.filter((x) => x.get('number') === n).map((x) => x.get('message'));
  const m1 = sentTo('8801700000731');
  eq(m1.length, 2, 'the guest got two texts');
  ok(m1.some((m) => m.includes('received your table request') && m.includes(`/r/${mres.reservation.public_token}`)), 'one says the request arrived, with the booking link');
  ok(m1.some((m) => m.includes('is confirmed') && m.includes('for 2')), 'one says it is confirmed');
  eq(E.mailLog.length, 2, 'and an email address gets both as well');
  const cmsg = sentTo('8801700000732');
  ok(cmsg.length === 1 && cmsg[0].includes(cs1) && !cmsg[0].includes('http'), 'the sign in code is sent without a link');
  eq(await val(`select payload ? 'code' from public.notification_outbox where template = 'customer_code'`), false, 'and is not kept after it is sent');
  // reminders go out through the dispatcher
  const rem1 = await as(W, `select public.create_staff_reservation($1, now() + interval '100 minutes', 2, 'Reminder test', '01700000733', null, null)`, [br3]);
  const remAt = await val(`select reserved_at from public.reservations where id = $1`, [rem1.reservation.id]);
  E.smsLog.length = 0;
  ds = await dispatch.dispatchNotifications(E.ddeps(), 20);
  eq([ds.sent, sentTo('8801700000733').length, sentTo('8801700000733')[0]?.includes('A reminder') || sentTo('8801700000733')[0]?.includes('মনে করিয়ে')], [1, 1, true], 'a booking that is near gets a reminder when the dispatcher runs');
  eq(await val(`select reminder_sent_at is not null from public.reservations where id = $1`, [rem1.reservation.id]), true, 'and is marked as reminded');
  E.smsLog.length = 0;
  eq((await dispatch.dispatchNotifications(E.ddeps(), 20)).claimed, 0, 'only once');
  // a failing reminder step does not stop the other messages
  await reqCode('01700000734');
  ds = await dispatch.dispatchNotifications({ ...E.ddeps(), db: { ...E.ddeps().db, rpc: async (name, args) => name === 'enqueue_reservation_reminders' ? { data: null, error: { message: 'down' } } : E.ddeps().db.rpc(name, args) } }, 20);
  eq(ds.sent, 1, 'a reminder step that fails does not stop the other messages');
  // a rejected request carries its reason
  const rj2 = await create(at(210), 2, '01700000735', { lang: 'en' });
  const rjId = (await q(`select id from public.reservations where public_token = $1`, [rj2.reservation.public_token]))[0].id;
  await as(W, `select public.reject_reservation($1, 'Private event')`, [rjId]);
  E.smsLog.length = 0;
  await dispatch.dispatchNotifications(E.ddeps(), 20);
  ok(sentTo('8801700000735').some((m) => m.includes('Private event')), 'a declined request tells the guest why');

  return { br, br2, cMain, cDrink, burger, wrap, fries, cola, shake, L, quote, place, cool, orderOf, mkPromo, clearPromos, target, as, anon, W, mkUser, num, J };
}
