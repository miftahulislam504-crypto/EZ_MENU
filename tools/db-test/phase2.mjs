// Phase 2 database tests: ordering, pricing, payments, notifications and access.
// Called from run.mjs after the Phase 1 checks, using the same harness helpers.

export async function runPhase2(ctx) {
  const { db, ok, throws, section, q, one, val, asUser, asAnon, A, B, bizA, branch2 } = ctx;
  // jsonb returns object keys in its own order, so compare with sorted keys.
  const sortKeys = (x) => Array.isArray(x) ? x.map(sortKeys)
    : x && typeof x === 'object' ? Object.fromEntries(Object.keys(x).sort().map((k) => [k, sortKeys(x[k])])) : x;
  const eq = (actual, expected, name) => ctx.eq(sortKeys(actual), sortKeys(expected), name);

  const asService = async (fn) => {
    await db.exec('reset role');
    await db.exec('set role service_role');
    try {
      return await fn();
    } finally {
      await db.exec('reset role');
    }
  };
  const mkUser = async (email) => (await one(`insert into auth.users (email) values ($1) returning id`, [email])).id;
  const num = (x) => Number(x);

  // -------------------------------------------------------------------------
  section('Phase 2: staff, branch, tables and menu fixtures');
  const M = await mkUser('manager@example.com');   // manager
  const C = await mkUser('cashier@example.com');   // cashier
  const W = await mkUser('waiter@example.com');    // waiter
  const K = await mkUser('kitchen@example.com');   // kitchen
  for (const [uid, role] of [[M, 'manager'], [C, 'cashier'], [W, 'waiter'], [K, 'kitchen']]) {
    await q(`insert into public.business_members (business_id, user_id, role) values ($1, $2, $3)`, [bizA, uid, role]);
  }

  // A branch that is open around the clock, so tests do not depend on the clock.
  const shop = await asUser(A, async () =>
    (await one(`insert into public.branches (business_id, slug, name_en, name_bn, address) values ($1, 'dhanmondi', 'Dhanmondi', 'ধানমন্ডি', 'Road 27, Dhanmondi') returning id`, [bizA])).id);
  for (let wd = 1; wd <= 7; wd++) {
    await q(`insert into public.branch_hours (branch_id, weekday, open_time, close_time) values ($1, $2, '00:00', '00:00')`, [shop, wd]);
  }
  eq((await val(`select public.branch_status($1)`, [shop])).is_open, true, 'around-the-clock branch is open');
  eq(await val(`select count(*)::int from public.order_settings where branch_id = $1`, [shop]), 1, 'new branch gets its order settings automatically');
  eq(await val(`select count(*)::int from public.order_settings`), await val(`select count(*)::int from public.branches`), 'every branch has an order settings row');

  // A branch that is closed now but open all day tomorrow (a special day).
  const later = await asUser(A, async () =>
    (await one(`insert into public.branches (business_id, slug, name_en) values ($1, 'uttara', 'Uttara') returning id`, [bizA])).id);
  const tomorrow = await val(`select ((now() at time zone 'Asia/Dhaka')::date + 1)::text`);
  await q(`insert into public.branch_hours (branch_id, special_date, open_time, close_time) values ($1, $2, '00:00', '00:00')`, [later, tomorrow]);
  eq((await val(`select public.branch_status($1)`, [later])).is_open, false, 'branch with only a future special day is closed now');
  const tomorrowNoon = await val(`select (($1::date + time '12:00') at time zone 'Asia/Dhaka')::text`, [tomorrow]);

  const d1 = await asUser(A, async () => (await one(`insert into public.restaurant_tables (branch_id, name, capacity) values ($1, 'D-01', 4) returning id`, [shop])).id);
  const d2 = await asUser(A, async () => (await one(`insert into public.restaurant_tables (branch_id, name, capacity) values ($1, 'D-02', 2) returning id`, [shop])).id);
  const tok1 = await val(`select token from public.qr_codes where table_id = $1 and is_active`, [d1]);
  const tok2 = await val(`select token from public.qr_codes where table_id = $1 and is_active`, [d2]);
  const branchQr = await val(`select token from public.qr_codes where branch_id = $1 and kind = 'branch' and is_active`, [shop]);

  const ccat = await val(`insert into public.menu_categories (business_id, name_en, name_bn) values ($1, 'P2 Orders', 'অর্ডার পরীক্ষা') returning id`, [bizA]);
  const mkItem = (name, price, discount, prep) =>
    val(`insert into public.menu_items (business_id, category_id, name_en, name_bn, price, discount_price, prep_time_min)
         values ($1, $2, $3, $3, $4, $5, $6) returning id`, [bizA, ccat, name, price, discount, prep]);
  const rice = await mkItem('P2 Plain Rice', 100, null, 10);
  const curry = await mkItem('P2 Curry', 250, 200, 25);
  const pizza = await mkItem('P2 Pizza', 500, null, 30);
  const soup = await mkItem('P2 Soup', 60, null, 5);
  const odd = await mkItem('P2 Odd Price', 33.33, null, 5);

  const sizeG = await val(`insert into public.item_option_groups (item_id, name_en, select_type, price_mode, is_required, min_select, max_select, sort_order)
                           values ($1, 'Size', 'single', 'absolute', true, 1, 1, 1) returning id`, [pizza]);
  const small = await val(`insert into public.item_options (group_id, name_en, price, is_default, sort_order) values ($1, 'Small', 500, true, 1) returning id`, [sizeG]);
  const large = await val(`insert into public.item_options (group_id, name_en, price, discount_price, sort_order) values ($1, 'Large', 700, 650, 2) returning id`, [sizeG]);
  const topG = await val(`insert into public.item_option_groups (item_id, name_en, select_type, price_mode, is_required, min_select, max_select, sort_order)
                          values ($1, 'Toppings', 'multiple', 'additional', false, 0, 2, 2) returning id`, [pizza]);
  const cheese = await val(`insert into public.item_options (group_id, name_en, price, sort_order) values ($1, 'Cheese', 50, 1) returning id`, [topG]);
  const olives = await val(`insert into public.item_options (group_id, name_en, price, sort_order) values ($1, 'Olives', 30, 2) returning id`, [topG]);
  const mushroom = await val(`insert into public.item_options (group_id, name_en, price, is_available, sort_order) values ($1, 'Mushroom', 40, false, 3) returning id`, [topG]);
  const jalapeno = await val(`insert into public.item_options (group_id, name_en, price, sort_order) values ($1, 'Jalapeno', 20, 4) returning id`, [topG]);

  // ---- helpers -----------------------------------------------------------
  const L = (item_id, quantity = 1, option_ids = [], note = null) => ({ item_id, quantity, option_ids, note });
  const quote = (branchId, type, lines, zone = null, at = null) =>
    asAnon(() => val(`select public.quote_order($1, $2, $3::jsonb, $4, $5)`, [branchId, type, JSON.stringify(lines), zone, at]));
  const place = (branchId, type, lines, extra = {}) => {
    const params = [branchId, type, JSON.stringify(lines)];
    let sql = 'select public.place_order(p_branch_id => $1, p_order_type => $2, p_lines => $3::jsonb';
    for (const [k, v] of Object.entries(extra)) {
      params.push(v);
      sql += `, p_${k} => $${params.length}`;
    }
    return asAnon(() => val(`${sql})`, params));
  };
  const setSet = (bid, patch) => asUser(A, async () => {
    const keys = Object.keys(patch);
    const sets = keys.map((k, i) => `${k} = $${i + 2}${Array.isArray(patch[k]) ? '::text[]' : ''}`);
    await q(`update public.order_settings set ${sets.join(', ')} where branch_id = $1`, [bid, ...keys.map((k) => patch[k])]);
  });
  const resetSet = async (bid) => {
    await q(`delete from public.order_settings where branch_id = $1`, [bid]);
    await q(`insert into public.order_settings (branch_id) values ($1)`, [bid]);
  };
  // Old orders must not trip the "too many orders from one table or phone" guard.
  const cool = () => q(`update public.orders set placed_at = placed_at - interval '20 minutes' where status <> 'pending_payment'`);
  const orderRow = (id) => one(`select status, payment_status, payment_method, total::float8 as total, amount_paid::float8 as paid,
                                       amount_refunded::float8 as refunded, cancelled_by, cancel_reason, customer_phone, customer_email,
                                       table_name, order_no, placed_at, confirmed_at
                                  from public.orders where id = $1`, [id]);
  const byToken = (t) => one(`select id, status from public.orders where public_token = $1`, [t]);
  const cart = [L(rice, 2), L(curry, 1)];       // subtotal 400, item savings 50
  const mk = async (type, extra = {}, lines = cart) => {
    const defaults = type === 'dine_in' ? { qr_token: tok2 }
      : type === 'takeaway' ? { customer_name: 'Nadia', customer_phone: '01711000001' }
      : { customer_name: 'Nadia', customer_phone: '01711000001', address: 'House 5, Road 3' };
    const r = await place(shop, type, lines, { ...defaults, ...extra });
    if (!r.ok) throw new Error(`mk(${type}) failed: ${JSON.stringify(r)}`);
    return { id: r.order.id, token: r.order.public_token, no: Number(r.order.order_no), total: Number(r.order.total) };
  };
  const status = (uid, id, to, reason = null) => asUser(uid, () => val(`select public.set_order_status($1, $2, $3)`, [id, to, reason]));

  // -------------------------------------------------------------------------
  section('Phase 2: what a branch accepts');
  let opt = await asAnon(() => val(`select public.get_order_options($1)`, [shop]));
  eq([opt.enabled, opt.currency], [true, 'BDT'], 'options: ordering enabled, currency from the business');
  eq(opt.types, { dine_in: true, takeaway: true, delivery: false }, 'options: delivery is off by default');
  eq([opt.payment.online, opt.payment.advance_percent], [false, 0], 'options: no online payment without a gateway');
  eq((await asAnon(() => val(`select public.get_order_options($1)`, ['00000000-0000-0000-0000-000000000000']))).enabled, false, 'options: unknown branch is not enabled');
  await asUser(A, () => q(`update public.businesses set menu_published = false where id = $1`, [bizA]));
  eq((await asAnon(() => val(`select public.get_order_options($1)`, [shop]))).enabled, false, 'options: an unpublished menu cannot take orders');
  await asUser(A, () => q(`update public.businesses set menu_published = true where id = $1`, [bizA]));

  let slots = await asAnon(() => val(`select public.get_order_slots($1)`, [shop]));
  ok(Array.isArray(slots) && slots.length === 96, 'slots: an open branch offers up to 96 quarter-hour slots');
  ok(slots.every((s) => new Date(s).getUTCMinutes() % 15 === 0), 'slots: all start on a quarter hour');
  ok(new Date(slots[0]).getTime() >= Date.now() + 29 * 60 * 1000, 'slots: first slot respects the lead time');
  slots = await asAnon(() => val(`select public.get_order_slots($1)`, [later]));
  ok(slots.length > 0 && slots.every((s) => new Date(s).getTime() >= new Date(`${tomorrow}T00:00:00+06:00`).getTime()
    && new Date(s).getTime() < new Date(`${tomorrow}T00:00:00+06:00`).getTime() + 86400000), 'slots: only the hours the branch is open');
  eq(await asAnon(() => val(`select public.get_order_slots($1)`, ['00000000-0000-0000-0000-000000000000'])), [], 'slots: unknown branch has none');

  // -------------------------------------------------------------------------
  section('Phase 2: quote, money and rounding');
  await resetSet(shop);
  let r = await quote(shop, 'dine_in', cart);
  eq([r.ok, num(r.subtotal), num(r.total), num(r.item_savings)], [true, 400, 400, 50], 'quote: plain subtotal, savings from the discounted dish');
  eq(r.lines.map((l) => [l.name_en, l.quantity, num(l.unit_price), num(l.line_total)]),
    [['P2 Plain Rice', 2, 100, 200], ['P2 Curry', 1, 200, 200]], 'quote: lines use the discounted price');

  await setSet(shop, { tax_rate: 5, service_charge_rate: 10 });
  r = await quote(shop, 'dine_in', cart);
  eq([num(r.service_charge), num(r.tax_total), num(r.total)], [40, 22, 462], 'quote: dine-in service charge first, VAT on subtotal plus service');
  r = await quote(shop, 'takeaway', cart);
  eq([num(r.service_charge), num(r.tax_total), num(r.total)], [0, 20, 420], 'quote: takeaway has no service charge by default');
  await setSet(shop, { service_charge_types: ['dine_in', 'takeaway'] });
  r = await quote(shop, 'takeaway', cart);
  eq(num(r.total), 462, 'quote: service charge can apply to takeaway too');
  await setSet(shop, { tax_mode: 'inclusive', tax_rate: 15, service_charge_types: ['dine_in'] });
  r = await quote(shop, 'dine_in', cart);
  eq([num(r.service_charge), num(r.tax_total), num(r.total)], [40, 57.39, 440], 'quote: inclusive VAT is extracted, not added');
  r = await quote(shop, 'takeaway', cart);
  eq([num(r.tax_total), num(r.total)], [52.17, 400], 'quote: inclusive VAT on takeaway');
  await setSet(shop, { tax_mode: 'exclusive', tax_rate: 5 });
  r = await quote(shop, 'dine_in', [L(odd, 3)]);
  eq([num(r.subtotal), num(r.service_charge), num(r.tax_total), num(r.total)], [99.99, 10, 5.5, 115.49], 'quote: odd amounts round to paisa');

  // Options
  await resetSet(shop);
  r = await quote(shop, 'takeaway', [L(pizza, 1, [small])]);
  eq([r.ok, num(r.subtotal)], [true, 500], 'options: small pizza');
  r = await quote(shop, 'takeaway', [L(pizza, 1, [large])]);
  eq([num(r.subtotal), num(r.item_savings)], [650, 50], 'options: absolute option replaces the price and keeps its discount');
  r = await quote(shop, 'takeaway', [L(pizza, 1, [large, cheese, olives])]);
  eq([num(r.subtotal), num(r.item_savings)], [730, 50], 'options: additions are added on top');
  r = await quote(shop, 'takeaway', [L(pizza, 2, [large, cheese])]);
  eq([num(r.subtotal), num(r.lines[0].unit_price), num(r.lines[0].line_total)], [1400, 700, 1400], 'options: quantity multiplies the unit price');
  eq(r.lines[0].options.map((o) => o.name_en), ['Large', 'Cheese'], 'options: chosen options are recorded on the line');
  r = await quote(shop, 'takeaway', [L(pizza, 1, [])]);
  eq([r.ok, r.issues.map((i) => i.code)], [false, ['option_required']], 'options: required group must be chosen');
  r = await quote(shop, 'takeaway', [L(pizza, 1, [small, large])]);
  eq(r.issues.map((i) => i.code), ['option_too_many'], 'options: a single-choice group takes one option');
  r = await quote(shop, 'takeaway', [L(pizza, 1, [large, cheese, olives, jalapeno])]);
  eq(r.issues.map((i) => i.code), ['option_too_many'], 'options: multiple-choice group respects its maximum');
  r = await quote(shop, 'takeaway', [L(pizza, 1, [large, mushroom])]);
  eq(r.issues.map((i) => i.code), ['option_unavailable'], 'options: unavailable option is refused');
  r = await quote(shop, 'takeaway', [L(rice, 1, [cheese])]);
  eq(r.issues.map((i) => i.code), ['unknown_option'], 'options: an option of another dish is refused');
  r = await quote(shop, 'takeaway', [L(pizza, 1, [large, large, cheese])]);
  eq(num(r.subtotal), 700, 'options: a repeated option id counts once');

  // Lines
  r = await quote(shop, 'takeaway', [L(rice, 0)]);
  eq(r.issues.map((i) => i.code), ['bad_quantity'], 'lines: zero quantity');
  r = await quote(shop, 'takeaway', [L(rice, 100)]);
  eq(r.issues.map((i) => i.code), ['bad_quantity'], 'lines: quantity above 99');
  r = await quote(shop, 'takeaway', [{ item_id: rice, quantity: 'abc' }]);
  eq(r.issues.map((i) => i.code), ['bad_quantity'], 'lines: quantity must be a number');
  r = await quote(shop, 'takeaway', [L('11111111-1111-1111-1111-111111111111', 1)]);
  eq(r.issues.map((i) => i.code), ['item_removed'], 'lines: unknown dish');
  r = await quote(shop, 'takeaway', [{ item_id: 'not-a-uuid', quantity: 1 }]);
  eq(r.issues.map((i) => i.code), ['item_removed'], 'lines: malformed dish id does not crash');
  r = await quote(shop, 'takeaway', [L(rice, 1), L(curry, 0), L(soup, 1)]);
  eq([r.issues, num(r.subtotal)], [[{ line: 1, code: 'bad_quantity' }], 160], 'lines: issues point at the line, good lines are still priced');

  await q(`update public.menu_items set is_sold_out = true where id = $1`, [soup]);
  r = await quote(shop, 'takeaway', [L(soup, 1)]);
  eq(r.issues.map((i) => i.code), ['sold_out'], 'lines: sold-out dish');
  await q(`update public.menu_items set sold_out_until = now() - interval '1 minute' where id = $1`, [soup]);
  eq((await quote(shop, 'takeaway', [L(soup, 1)])).ok, true, 'lines: timed sold-out has expired');
  await q(`update public.menu_items set is_sold_out = false, sold_out_until = null where id = $1`, [soup]);
  await q(`insert into public.branch_item_settings (branch_id, item_id, is_sold_out) values ($1, $2, true)`, [shop, soup]);
  eq((await quote(shop, 'takeaway', [L(soup, 1)])).issues.map((i) => i.code), ['sold_out'], 'lines: sold out at this branch only');
  await q(`update public.branch_item_settings set is_sold_out = false, is_offered = false where branch_id = $1 and item_id = $2`, [shop, soup]);
  eq((await quote(shop, 'takeaway', [L(soup, 1)])).issues.map((i) => i.code), ['item_removed'], 'lines: dish not offered at this branch');
  await q(`update public.branch_item_settings set is_offered = true, price = 45, discount_price = null where branch_id = $1 and item_id = $2`, [shop, soup]);
  eq(num((await quote(shop, 'takeaway', [L(soup, 1)])).subtotal), 45, 'lines: branch price is used');
  await q(`delete from public.branch_item_settings where branch_id = $1`, [shop]);
  const todayIso = await val(`select extract(isodow from (now() at time zone 'Asia/Dhaka'))::int`);
  await q(`insert into public.item_schedules (item_id, weekdays) values ($1, $2)`, [soup, [todayIso === 1 ? 2 : 1]]);
  eq((await quote(shop, 'takeaway', [L(soup, 1)])).issues.map((i) => i.code), ['not_served_now'], 'lines: dish outside its serving schedule');
  await q(`delete from public.item_schedules where item_id = $1`, [soup]);
  await q(`update public.menu_items set is_active = false where id = $1`, [soup]);
  eq((await quote(shop, 'takeaway', [L(soup, 1)])).issues.map((i) => i.code), ['item_removed'], 'lines: hidden dish');
  await q(`update public.menu_items set is_active = true where id = $1`, [soup]);
  await q(`update public.menu_items set deleted_at = now() where id = $1`, [soup]);
  eq((await quote(shop, 'takeaway', [L(soup, 1)])).issues.map((i) => i.code), ['item_removed'], 'lines: deleted dish');
  await q(`update public.menu_items set deleted_at = null where id = $1`, [soup]);

  // Whole-order blockers
  const blockers = async (type, lines = cart, zone = null, at = null, branchId = shop) => (await quote(branchId, type, lines, zone, at)).blockers;
  eq(await blockers('takeaway', []), ['empty_cart'], 'blockers: empty cart');
  eq(await blockers('takeaway', null), ['empty_cart'], 'blockers: missing cart');
  eq(await blockers('takeaway', Array.from({ length: 41 }, () => L(rice, 1))), ['too_many_lines'], 'blockers: oversized cart');
  eq(await blockers('pickup'), ['type_disabled'], 'blockers: unknown order type');
  eq(await blockers('delivery'), ['type_disabled'], 'blockers: delivery is off by default');
  eq((await quote('00000000-0000-0000-0000-000000000000', 'takeaway', cart)).blockers, ['branch_not_found'], 'blockers: unknown branch');
  await setSet(shop, { ordering_enabled: false });
  eq(await blockers('takeaway'), ['ordering_disabled'], 'blockers: ordering switched off');
  await resetSet(shop);
  await setSet(shop, { takeaway_enabled: false });
  eq(await blockers('takeaway'), ['type_disabled'], 'blockers: order type switched off');
  eq((await blockers('dine_in')).length, 0, 'blockers: other types still work');
  await resetSet(shop);
  await asUser(A, () => q(`update public.businesses set menu_published = false where id = $1`, [bizA]));
  eq(await blockers('takeaway'), ['menu_unpublished'], 'blockers: unpublished menu');
  await asUser(A, () => q(`update public.businesses set menu_published = true where id = $1`, [bizA]));
  await asUser(A, () => q(`update public.branches set is_active = false where id = $1`, [shop]));
  eq(await blockers('takeaway'), ['branch_inactive'], 'blockers: inactive branch');
  await asUser(A, () => q(`update public.branches set is_active = true where id = $1`, [shop]));
  await asUser(A, () => q(`update public.branches set temp_closed = true where id = $1`, [shop]));
  eq(await blockers('takeaway'), ['temporarily_closed'], 'blockers: temporary closure');
  await asUser(A, () => q(`update public.branches set temp_closed = false where id = $1`, [shop]));

  eq(await blockers('dine_in', cart, null, null, later), ['branch_closed'], 'hours: closed branch refuses dine-in');
  eq(await blockers('takeaway', cart, null, null, later), ['branch_closed'], 'hours: closed branch refuses takeaway when it does not allow scheduling');
  eq(await blockers('takeaway', cart, null, tomorrowNoon, later), ['branch_closed'], 'hours: a scheduled order is also refused while the branch blocks orders');
  await asUser(A, () => q(`update public.branches set outside_hours_behavior = 'allow_scheduled' where id = $1`, [later]));
  eq(await blockers('takeaway', cart, null, null, later), ['schedule_required'], 'hours: closed branch asks the customer to choose a time');
  eq(await blockers('dine_in', cart, null, null, later), ['branch_closed'], 'hours: dine-in cannot be scheduled');
  eq(await blockers('takeaway', cart, null, tomorrowNoon, later), [], 'hours: a time when the branch is open is accepted');
  await q(`update public.order_settings set schedule_max_days = 1 where branch_id = $1`, [later]);
  const dayAfter = await val(`select (($1::date + time '12:00' + interval '1 day') at time zone 'Asia/Dhaka')::text`, [tomorrow]);
  eq(await blockers('takeaway', cart, null, dayAfter, later), ['schedule_too_far'], 'hours: too far ahead');
  const todayLater = await val(`select (now() + interval '10 minutes')::text`);
  eq(await blockers('takeaway', cart, null, todayLater, later), ['schedule_too_soon'], 'hours: sooner than the lead time');
  await q(`update public.order_settings set schedule_max_days = 2 where branch_id = $1`, [later]);
  const tomorrowAt3 = await val(`select (($1::date + time '03:00') at time zone 'Asia/Dhaka')::text`, [tomorrow]);
  await q(`delete from public.branch_hours where branch_id = $1`, [later]);
  await q(`insert into public.branch_hours (branch_id, special_date, open_time, close_time) values ($1, $2, '10:00', '22:00')`, [later, tomorrow]);
  eq(await blockers('takeaway', cart, null, tomorrowAt3, later), ['closed_at_time'], 'hours: the chosen time is outside opening hours');

  // Scheduling on an open branch
  const in2h = await val(`select (now() + interval '2 hours')::text`);
  eq(await blockers('takeaway', cart, null, in2h), [], 'schedule: open branch accepts a later time');
  eq(await blockers('dine_in', cart, null, in2h), ['schedule_not_allowed'], 'schedule: dine-in cannot be scheduled');
  await setSet(shop, { allow_scheduled: false });
  eq(await blockers('takeaway', cart, null, in2h), ['schedule_not_allowed'], 'schedule: branch can switch scheduling off while open');
  await setSet(shop, { allow_scheduled: true, schedule_lead_min: 60 });
  eq(await blockers('takeaway', cart, null, await val(`select (now() + interval '45 minutes')::text`)), ['schedule_too_soon'], 'schedule: lead time comes from the settings');

  // Minimum order, delivery, payment availability
  await resetSet(shop);
  await setSet(shop, { min_order_amount: 500 });
  eq(await blockers('takeaway'), ['min_order'], 'min order: below the branch minimum');
  eq(await blockers('takeaway', [L(rice, 6)]), [], 'min order: at or above the minimum is fine');
  await resetSet(shop);
  await setSet(shop, { cash_types: [] });
  eq(await blockers('takeaway'), ['payment_unavailable'], 'payment: no way to pay is a blocker');
  await resetSet(shop);

  await setSet(shop, { delivery_enabled: true, tax_rate: 5, delivery_default_charge: 80 });
  const z1 = await asUser(M, async () => (await one(`insert into public.delivery_zones (branch_id, name_en, name_bn, charge, min_order, free_delivery_over, eta_min, sort_order)
    values ($1, 'Dhanmondi', 'ধানমন্ডি', 60, 300, 1000, 30, 1) returning id`, [shop])).id);
  const z2 = await asUser(M, async () => (await one(`insert into public.delivery_zones (branch_id, name_bn, charge, sort_order) values ($1, 'মিরপুর', 100, 2) returning id`, [shop])).id);
  const zOff = await asUser(M, async () => (await one(`insert into public.delivery_zones (branch_id, name_en, charge, is_active) values ($1, 'Closed Zone', 10, false) returning id`, [shop])).id);
  const zOther = await asUser(A, async () => (await one(`insert into public.delivery_zones (branch_id, name_en, charge) values ($1, 'Elsewhere', 10) returning id`, [branch2])).id);
  r = await quote(shop, 'delivery', cart, z1);
  eq([num(r.delivery_charge), num(r.tax_total), num(r.total), r.zone.name_en], [60, 20, 480, 'Dhanmondi'], 'delivery: zone charge added, delivery is not taxed');
  eq(r.eta_min, 55, 'delivery: estimate is preparation time plus the zone time');
  r = await quote(shop, 'delivery', cart, z2);
  eq([num(r.delivery_charge), num(r.total), r.eta_min], [100, 520, 70], 'delivery: second zone, default delivery time');
  r = await quote(shop, 'delivery', [L(curry, 5)], z1);
  eq([num(r.delivery_charge), num(r.tax_total), num(r.total)], [0, 50, 1050], 'delivery: free above the zone threshold');
  eq(await blockers('delivery', [L(rice, 2)], z1), ['min_order'], 'delivery: zone minimum order applies');
  eq(await blockers('delivery', cart, null), ['zone_required'], 'delivery: a zone is required when zones exist');
  eq(await blockers('delivery', cart, '22222222-2222-2222-2222-222222222222'), ['zone_invalid'], 'delivery: unknown zone');
  eq(await blockers('delivery', cart, zOff), ['zone_invalid'], 'delivery: inactive zone');
  eq(await blockers('delivery', cart, zOther), ['zone_invalid'], 'delivery: zone of another branch');
  await setSet(shop, { delivery_out_of_zone: 'default_charge' });
  r = await quote(shop, 'delivery', cart, null);
  eq([r.ok, num(r.delivery_charge), num(r.total)], [true, 80, 500], 'delivery: outside the zones the default charge applies');
  await q(`delete from public.delivery_zones where branch_id = $1`, [shop]);
  r = await quote(shop, 'delivery', cart, null);
  eq(num(r.delivery_charge), 80, 'delivery: no zones at all uses the default charge');

  // Role rules on settings and zones
  await resetSet(shop);
  eq(await asUser(M, async () => { await q(`update public.order_settings set tax_rate = 99 where branch_id = $1`, [shop]); return num(await val(`select tax_rate from public.order_settings where branch_id = $1`, [shop])); }), 0, 'access: a manager cannot change order settings');
  eq(await asUser(B, async () => (await q(`select * from public.order_settings where branch_id = $1`, [shop])).length), 0, 'access: another business cannot read order settings');
  await throws(() => asUser(W, () => q(`insert into public.delivery_zones (branch_id, name_en) values ($1, 'Nope')`, [shop])), 'access: a waiter cannot add delivery zones');
  await throws(() => asUser(B, () => q(`insert into public.delivery_zones (branch_id, name_en) values ($1, 'Nope')`, [shop])), 'access: another business cannot add delivery zones');
  await throws(() => asUser(A, () => q(`update public.order_settings set tax_rate = 101 where branch_id = $1`, [shop])), 'settings: tax rate is limited to 100');
  await throws(() => asUser(A, () => q(`update public.order_settings set cash_types = array['drive_thru'] where branch_id = $1`, [shop])), 'settings: unknown order type rejected');

  // -------------------------------------------------------------------------
  section('Phase 2: placing orders');
  await resetSet(shop);
  await setSet(shop, { tax_rate: 5, service_charge_rate: 10 });
  let p = await place(shop, 'dine_in', [{ item_id: rice, quantity: 2, unit_price: 1, price: 1, line_total: 1 }, L(curry, 1, [], 'less spicy')],
    { qr_token: tok1, customer_name: 'Karim', note: 'No onion' });
  eq([p.ok, p.duplicate, Number(p.order.order_no), p.order.status, num(p.order.total)], [true, false, 1001, 'new', 462], 'place: dine-in order accepted with server prices');
  ok(typeof p.order.public_token === 'string' && p.order.public_token.length >= 24, 'place: order gets a long secret tracking token');
  const o1 = p.order.id;
  let row = await orderRow(o1);
  eq([row.table_name, row.payment_method, row.payment_status, row.total], ['D-01', 'cash', 'unpaid', 462], 'place: table, payment method and status recorded');
  eq((await q(`select line_no, name_en, quantity, unit_price::float8 as unit, line_total::float8 as total, note from public.order_items where order_id = $1 order by line_no`, [o1])),
    [{ line_no: 1, name_en: 'P2 Plain Rice', quantity: 2, unit: 100, total: 200, note: null }, { line_no: 2, name_en: 'P2 Curry', quantity: 1, unit: 200, total: 200, note: 'less spicy' }],
    'place: prices in the order come from the menu, not from the client');
  eq(await q(`select kind, to_status, actor_kind from public.order_events where order_id = $1`, [o1]), [{ kind: 'placed', to_status: 'new', actor_kind: 'customer' }], 'place: a placed event is recorded');
  p = await place(shop, 'dine_in', cart, { qr_token: tok1 });
  eq(Number(p.order.order_no), 1002, 'place: order numbers count up per branch');
  p = await place(branch2, 'dine_in', cart, { qr_token: tok1 });
  ok(!p.ok, 'place: a QR code of another branch is not accepted');

  // Table rules
  r = await place(shop, 'dine_in', cart, {});
  eq([r.ok, r.blockers], [false, ['table_required']], 'place: dine-in needs a table code');
  r = await place(shop, 'dine_in', cart, { qr_token: 'doesnotexist' });
  eq(r.blockers, ['table_invalid'], 'place: unknown table code');
  r = await place(shop, 'dine_in', cart, { qr_token: branchQr });
  eq(r.blockers, ['table_invalid'], 'place: a branch code is not a table code');
  await asUser(A, () => q(`update public.restaurant_tables set is_active = false where id = $1`, [d2]));
  r = await place(shop, 'dine_in', cart, { qr_token: tok2 });
  eq(r.blockers, ['table_invalid'], 'place: inactive table');
  await asUser(A, () => q(`update public.restaurant_tables set is_active = true where id = $1`, [d2]));

  // Customer details
  r = await place(shop, 'takeaway', cart, {});
  eq(r.blockers, ['name_required', 'phone_required'], 'place: takeaway needs name and phone');
  r = await place(shop, 'takeaway', cart, { customer_name: 'Nadia', customer_phone: '123' });
  eq(r.blockers, ['phone_invalid'], 'place: phone must be a Bangladesh mobile number');
  r = await place(shop, 'takeaway', cart, { customer_name: 'Nadia', customer_phone: '+880 1711-000001', customer_email: 'not-an-email' });
  eq(r.ok, true, 'place: +880 phone with spaces and dashes accepted');
  row = await orderRow(r.order.id);
  eq([row.customer_phone, row.customer_email], ['01711000001', null], 'place: phone is stored normalised, a bad email is dropped');
  r = await place(shop, 'takeaway', cart, { customer_name: 'Nadia', customer_phone: '01711000002', customer_email: 'nadia@example.com', language: 'en' });
  eq((await orderRow(r.order.id)).customer_email, 'nadia@example.com', 'place: a valid email is kept');
  eq(await val(`select language from public.orders where id = $1`, [r.order.id]), 'en', 'place: the customer language is kept');
  await setSet(shop, { require_name_dine_in: true });
  eq((await place(shop, 'dine_in', cart, { qr_token: tok2 })).blockers, ['name_required'], 'place: dine-in can require a name');
  await setSet(shop, { require_name_dine_in: false, require_phone_dine_in: true });
  eq((await place(shop, 'dine_in', cart, { qr_token: tok2 })).blockers, ['phone_required'], 'place: dine-in can require a phone');
  eq((await place(shop, 'dine_in', cart, { qr_token: tok2, customer_phone: '12' })).blockers, ['phone_invalid'], 'place: a given dine-in phone must be valid');
  await setSet(shop, { require_phone_dine_in: false });
  eq((await place(shop, 'dine_in', cart, { qr_token: tok2, customer_phone: '12' })).blockers, ['phone_invalid'], 'place: an invalid optional phone is still rejected');

  // Delivery
  await setSet(shop, { delivery_enabled: true });
  const dz = await asUser(M, async () => (await one(`insert into public.delivery_zones (branch_id, name_en, charge, eta_min) values ($1, 'Dhanmondi', 60, 30) returning id`, [shop])).id);
  r = await place(shop, 'delivery', cart, { customer_name: 'Nadia', customer_phone: '01711000003', zone_id: dz });
  eq(r.blockers, ['address_required'], 'place: delivery needs an address');
  r = await place(shop, 'delivery', cart, { customer_name: 'Nadia', customer_phone: '01711000003', zone_id: dz,
    district: 'Dhaka', thana: 'Dhanmondi', area: 'Road 27', address: 'House 5, Road 27', delivery_instructions: 'Call at the gate' });
  eq([r.ok, num(r.order.total)], [true, 480], 'place: delivery total includes the zone charge, with no service charge');
  const odel = r.order.id;
  eq(await one(`select delivery_zone_name, delivery_charge::float8 as charge, delivery_provider, delivery_district, delivery_thana, delivery_area, delivery_address, delivery_instructions
                  from public.orders where id = $1`, [odel]),
    { delivery_zone_name: 'Dhanmondi', charge: 60, delivery_provider: 'restaurant', delivery_district: 'Dhaka', delivery_thana: 'Dhanmondi', delivery_area: 'Road 27', delivery_address: 'House 5, Road 27', delivery_instructions: 'Call at the gate' },
    'place: delivery address, zone and provider are stored');
  eq(await val(`select estimated_ready_at is not null from public.orders where id = $1`, [odel]), true, 'place: an estimated ready time is set');

  // Payment choice
  r = await place(shop, 'takeaway', cart, { customer_name: 'Nadia', customer_phone: '01711000004', payment_method: 'bitcoin' });
  eq(r.blockers, ['payment_invalid'], 'place: unknown payment method');
  r = await place(shop, 'takeaway', cart, { customer_name: 'Nadia', customer_phone: '01711000004', payment_method: 'online' });
  eq(r.blockers, ['online_unavailable'], 'place: online payment needs a connected gateway');

  // Idempotency and forged input
  const reqId = '33333333-3333-3333-3333-333333333333';
  const first = await place(shop, 'takeaway', cart, { customer_name: 'Rafi', customer_phone: '01711000005', client_request_id: reqId });
  const again = await place(shop, 'takeaway', cart, { customer_name: 'Rafi', customer_phone: '01711000005', client_request_id: reqId });
  eq([first.ok, first.duplicate, again.ok, again.duplicate, again.order.id === first.order.id], [true, false, true, true, true], 'place: the same request id returns the same order');
  eq(await val(`select count(*)::int from public.orders where client_request_id = $1`, [reqId]), 1, 'place: a repeated request creates no second order');

  // Automatic acceptance
  await setSet(shop, { acceptance_mode: 'auto' });
  r = await place(shop, 'takeaway', cart, { customer_name: 'Auto', customer_phone: '01711000006' });
  eq([r.order.status], ['confirmed'], 'place: auto acceptance confirms straight away');
  row = await orderRow(r.order.id);
  ok(row.confirmed_at !== null, 'place: confirmed time is set for auto accepted orders');
  eq((await q(`select to_status, actor_kind from public.order_events where order_id = $1 order by created_at, kind`, [r.order.id])).map((e) => e.to_status).sort(), ['confirmed', 'confirmed'], 'place: auto acceptance is on the timeline');
  await setSet(shop, { acceptance_mode: 'manual' });

  // Abuse guard
  for (let i = 0; i < 8; i++) {
    const x = await place(shop, 'takeaway', [L(rice, 1)], { customer_name: 'Spam', customer_phone: '01899999999' });
    if (!x.ok) throw new Error(`guard setup failed at ${i}: ${JSON.stringify(x)}`);
  }
  r = await place(shop, 'takeaway', [L(rice, 1)], { customer_name: 'Spam', customer_phone: '01899999999' });
  eq(r.blockers, ['too_many_orders'], 'place: too many orders from one phone in ten minutes');
  await cool();
  eq((await place(shop, 'takeaway', [L(rice, 1)], { customer_name: 'Spam', customer_phone: '01899999999' })).ok, true, 'place: the guard lifts after ten minutes');

  // Direct table access is closed
  await throws(() => asAnon(() => q(`select * from public.orders`)), 'access: anon cannot read orders', 'permission denied');
  await throws(() => asUser(A, () => q(`insert into public.orders (business_id, branch_id, order_no, order_type) values ($1, $2, 999, 'takeaway')`, [bizA, shop])), 'access: nobody inserts orders directly', 'permission denied');
  await throws(() => asUser(A, () => q(`update public.orders set total = 1 where id = $1`, [o1])), 'access: nobody edits orders directly', 'permission denied');
  await throws(() => asUser(A, () => q(`delete from public.orders where id = $1`, [o1])), 'access: nobody deletes orders directly', 'permission denied');
  await throws(() => asUser(A, () => q(`insert into public.payments (order_id, business_id, branch_id, method, amount) values ($1, $2, $3, 'cash', 10)`, [o1, bizA, shop])), 'access: nobody inserts payments directly', 'permission denied');

  // -------------------------------------------------------------------------
  section('Phase 2: customer tracking and cancelling');
  await cool();
  const tok = await val(`select public_token from public.orders where id = $1`, [o1]);
  let t = await asAnon(() => val(`select public.get_order_tracking($1)`, [tok]));
  eq([t.order.order_no, t.order.status, t.order.table_name, num(t.order.total), num(t.order.amount_due)], [1001, 'new', 'D-01', 462, 462], 'tracking: the customer sees status, table and amount due');
  eq([t.items.length, t.business.name_en, t.branch.name_en], [2, 'Spice Garden', 'Dhanmondi'], 'tracking: items, business and branch included');
  eq([t.events, t.can.cancel], [[], true], 'tracking: no staff timeline for the customer, cancel allowed while new');
  ok(t.business.owner_id === undefined && t.order.business_id === undefined, 'tracking: internal ids are not exposed');
  eq((await asAnon(() => val(`select public.get_order_tracking($1)`, ['nope']))).error, 'not_found', 'tracking: unknown token');
  eq((await asAnon(() => val(`select public.get_order_tracking($1)`, [null]))).error, 'not_found', 'tracking: missing token');
  eq((await asAnon(() => val(`select public.get_order_tracking($1)`, [`  ${tok}  `]))).order.order_no, 1001, 'tracking: token is trimmed');

  const c1 = await mk('takeaway');
  eq(await asAnon(() => val(`select public.cancel_order_customer($1, 'changed my mind')`, [c1.token])), { ok: true }, 'cancel: customer cancels a new order');
  row = await orderRow(c1.id);
  eq([row.status, row.cancelled_by, row.cancel_reason], ['cancelled', 'customer', 'changed my mind'], 'cancel: reason and who cancelled are recorded');
  eq((await asAnon(() => val(`select public.cancel_order_customer($1)`, [c1.token]))).error, 'already_accepted', 'cancel: cancelling twice is refused');
  eq((await asAnon(() => val(`select public.cancel_order_customer($1)`, ['nope']))).error, 'not_found', 'cancel: unknown token');
  const c2 = await mk('takeaway', { customer_phone: '01711000011' });
  await status(W, c2.id, 'confirmed');
  eq((await asAnon(() => val(`select public.cancel_order_customer($1)`, [c2.token]))).error, 'already_accepted', 'cancel: not after the restaurant accepted');
  const c3 = await mk('takeaway', { customer_phone: '01711000012' });
  await asUser(C, () => q(`select public.record_payment($1, 'cash', 100)`, [c3.id]));
  eq((await asAnon(() => val(`select public.cancel_order_customer($1)`, [c3.token]))).error, 'paid', 'cancel: not once money has been taken');
  await setSet(shop, { customer_can_cancel: false });
  const c4 = await mk('takeaway', { customer_phone: '01711000013' });
  eq((await asAnon(() => val(`select public.cancel_order_customer($1)`, [c4.token]))).error, 'not_allowed', 'cancel: the branch can switch customer cancelling off');
  eq((await asAnon(() => val(`select public.get_order_tracking($1)`, [c4.token]))).can.cancel, false, 'tracking: cancel button hidden when not allowed');
  await setSet(shop, { customer_can_cancel: true });

  // -------------------------------------------------------------------------
  section('Phase 2: status flow and roles');
  await cool();
  const f1 = await mk('dine_in', { qr_token: tok1 });
  await throws(() => asUser(B, () => q(`select public.set_order_status($1, 'confirmed')`, [f1.id])), 'flow: another business cannot change the order', 'Order not found');
  await throws(() => asAnon(() => q(`select public.set_order_status($1, 'confirmed')`, [f1.id])), 'flow: anon cannot change the order', 'permission denied');
  await throws(() => status(W, f1.id, 'preparing'), 'flow: a new order cannot jump to preparing', 'cannot move');
  let v = await status(W, f1.id, 'confirmed');
  eq(v.order.status, 'confirmed', 'flow: a waiter accepts the order');
  row = await orderRow(f1.id);
  ok(row.confirmed_at !== null, 'flow: confirmed time recorded');
  await throws(() => status(W, f1.id, 'cancelled', 'x'), 'flow: a waiter cannot cancel', 'permission');
  await throws(() => status(K, f1.id, 'cancelled', 'x'), 'flow: the kitchen cannot cancel', 'permission');
  v = await status(K, f1.id, 'preparing');
  eq(v.order.status, 'preparing', 'flow: the kitchen starts preparing');
  v = await status(K, f1.id, 'ready');
  eq(v.order.status, 'ready', 'flow: the kitchen marks it ready');
  await throws(() => status(K, f1.id, 'out_for_delivery'), 'flow: a dine-in order cannot go out for delivery', 'cannot move');
  v = await status(W, f1.id, 'served');
  eq([v.order.status, num(v.order.amount_due)], ['served', 462], 'flow: served but unpaid stays open');
  await throws(() => status(A, f1.id, 'completed'), 'flow: an unpaid order cannot be completed', 'Collect the payment');
  await throws(() => status(A, f1.id, 'preparing'), 'flow: no way back from served', 'cannot move');
  v = await asUser(C, () => val(`select public.record_payment($1, 'cash', 462, null, 500)`, [f1.id]));
  eq([v.order.status, v.order.payment_status, num(v.order.amount_paid), num(v.order.amount_due)], ['completed', 'paid', 462, 0], 'flow: paying a served order completes it');
  eq(v.events.map((e) => e.to_status ?? e.kind).filter(Boolean), ['new', 'confirmed', 'preparing', 'ready', 'served', 'payment', 'completed'], 'flow: the staff timeline lists every step');
  ok(v.events.some((e) => e.actor_kind === 'staff') && v.events.some((e) => e.actor_kind === 'system'), 'flow: timeline tells staff and system actions apart');
  await throws(() => status(A, f1.id, 'cancelled', 'late'), 'flow: a completed order is final', 'cannot move');
  eq(await one(`select tendered::float8 as tendered, change_given::float8 as change, amount::float8 as amount from public.payments where order_id = $1`, [f1.id]),
    { tendered: 500, change: 38, amount: 462 }, 'flow: cash change is worked out');

  // Takeaway: ready -> served; delivery: ready -> out_for_delivery -> served
  const f2 = await mk('takeaway', { customer_phone: '01711000021' });
  for (const to of ['confirmed', 'preparing', 'ready']) await status(M, f2.id, to);
  await throws(() => status(M, f2.id, 'out_for_delivery'), 'flow: a takeaway order is not delivered', 'cannot move');
  eq((await status(M, f2.id, 'served')).order.status, 'served', 'flow: takeaway is handed over');
  const f3 = await mk('delivery', { customer_phone: '01711000022', zone_id: dz });
  for (const to of ['confirmed', 'preparing', 'ready']) await status(M, f3.id, to);
  await throws(() => status(M, f3.id, 'served'), 'flow: a delivery order must go out first', 'cannot move');
  v = await status(M, f3.id, 'out_for_delivery');
  eq(v.order.status, 'out_for_delivery', 'flow: delivery goes out');
  ok((await orderRow(f3.id)) && (await val(`select dispatched_at is not null from public.orders where id = $1`, [f3.id])), 'flow: dispatch time recorded');
  eq((await status(M, f3.id, 'served')).order.status, 'served', 'flow: delivery is delivered');

  // Reject and cancel
  const g1 = await mk('takeaway', { customer_phone: '01711000031' });
  await throws(() => status(C, g1.id, 'rejected'), 'reject: a reason is required', 'reason');
  await throws(() => status(C, g1.id, 'rejected', '   '), 'reject: a blank reason is not a reason', 'reason');
  await throws(() => status(K, g1.id, 'rejected', 'No stock'), 'reject: the kitchen cannot reject', 'permission');
  v = await status(C, g1.id, 'rejected', 'Out of stock');
  eq([v.order.status, v.order.cancel_reason, v.order.cancelled_by], ['rejected', 'Out of stock', 'staff'], 'reject: a cashier rejects a new order with a reason');
  const g2 = await mk('takeaway', { customer_phone: '01711000032' });
  await status(M, g2.id, 'confirmed');
  await throws(() => status(M, g2.id, 'rejected', 'Too late'), 'reject: only a new order can be rejected', 'cannot move');
  v = await status(M, g2.id, 'cancelled', 'Customer called to cancel');
  eq(v.order.status, 'cancelled', 'cancel: staff cancel an accepted order');
  eq((await asAnon(() => val(`select public.get_order_tracking($1)`, [g2.token]))).order.cancel_reason, 'Customer called to cancel', 'cancel: the customer sees the reason');

  // Views
  v = await asUser(W, () => val(`select public.get_order_view($1)`, [f1.id]));
  eq([v.order.order_no, Array.isArray(v.events), v.events.length > 0], [f1.no, true, true], 'view: staff see the order with its timeline');
  eq((await asUser(B, () => val(`select public.get_order_view($1)`, [f1.id]))).error, 'not_found', 'view: another business sees nothing');
  eq((await asUser(A, () => val(`select public.get_order_view($1)`, ['44444444-4444-4444-4444-444444444444']))).error, 'not_found', 'view: unknown order');
  await throws(() => asAnon(() => q(`select public.get_order_view($1)`, [f1.id])), 'view: anon cannot call it', 'permission denied');

  // -------------------------------------------------------------------------
  section('Phase 2: payments, refunds and corrections');
  await cool();
  const h1 = await mk('dine_in', { qr_token: tok1 });
  await status(W, h1.id, 'confirmed');
  await throws(() => asUser(K, () => q(`select public.record_payment($1, 'cash', 100)`, [h1.id])), 'pay: the kitchen cannot take payments', 'permission');
  await throws(() => asUser(W, () => q(`select public.record_payment($1, 'cash', 100)`, [h1.id])), 'pay: a waiter cannot take payments', 'permission');
  await throws(() => asUser(B, () => q(`select public.record_payment($1, 'cash', 100)`, [h1.id])), 'pay: another business cannot take payments', 'permission');
  await throws(() => asUser(C, () => q(`select public.record_payment($1, 'crypto', 100)`, [h1.id])), 'pay: unknown method', 'how the customer paid');
  await throws(() => asUser(C, () => q(`select public.record_payment($1, 'cash', 0)`, [h1.id])), 'pay: amount must be positive', 'amount received');
  await throws(() => asUser(C, () => q(`select public.record_payment($1, 'cash', 5000)`, [h1.id])), 'pay: cannot take more than is due', 'more than what is due');
  await throws(() => asUser(C, () => q(`select public.record_payment($1, 'card', 100)`, [h1.id])), 'pay: a card payment needs the slip reference', 'reference');
  await throws(() => asUser(C, () => q(`select public.record_payment($1, 'mfs', 100)`, [h1.id])), 'pay: a mobile banking payment needs the transaction id', 'reference');
  await throws(() => asUser(C, () => q(`select public.record_payment($1, 'cash', 100, null, 50)`, [h1.id])), 'pay: handed-over cash cannot be less than the amount', 'less than');
  v = await asUser(C, () => val(`select public.record_payment($1, 'cash', 100)`, [h1.id]));
  eq([v.order.payment_status, num(v.order.amount_paid), num(v.order.amount_due)], ['partially_paid', 100, 362], 'pay: a part payment leaves the rest due');
  v = await asUser(M, () => val(`select public.record_payment($1, 'mfs', 162, 'BKASH-TX-1', null, 'bKash')`, [h1.id]));
  eq([v.order.payment_status, num(v.order.amount_due)], ['partially_paid', 200], 'pay: a mobile banking payment with its reference');
  ok(v.payments.some((x) => x.method === 'mfs' && x.reference === 'BKASH-TX-1' && x.note === 'bKash'), 'pay: reference and note are kept for staff');
  const custView = await asAnon(() => val(`select public.get_order_tracking($1)`, [h1.token]));
  ok(custView.payments.length === 2 && custView.payments.every((x) => x.reference === undefined && x.received_by === undefined), 'pay: the customer view hides references and who took the money');
  v = await asUser(A, () => val(`select public.record_payment($1, 'card', 200, 'SLIP-77')`, [h1.id]));
  eq([v.order.payment_status, num(v.order.amount_due), v.order.status], ['paid', 0, 'confirmed'], 'pay: fully paid, order still being prepared');
  await throws(() => asUser(C, () => q(`select public.record_payment($1, 'cash', 1)`, [h1.id])), 'pay: nothing more can be taken', 'more than what is due');

  // Refunds
  await throws(() => asUser(C, () => q(`select public.record_refund($1, 50, 'cash', 'Wrong dish')`, [h1.id])), 'refund: a cashier cannot refund', 'permission');
  await throws(() => asUser(M, () => q(`select public.record_refund($1, 50, 'cash', '')`, [h1.id])), 'refund: a reason is required', 'reason');
  await throws(() => asUser(M, () => q(`select public.record_refund($1, 5000, 'cash', 'Too much')`, [h1.id])), 'refund: not more than was paid', 'more than what was paid');
  await throws(() => asUser(M, () => q(`select public.record_refund($1, 50, 'gold', 'Odd')`, [h1.id])), 'refund: unknown method', 'money was returned');
  v = await asUser(M, () => val(`select public.record_refund($1, 62, 'cash', 'Dish was cold')`, [h1.id]));
  eq([v.order.payment_status, num(v.order.amount_refunded), num(v.order.amount_due)], ['partially_paid', 62, 62], 'refund: part refund reopens the amount due');
  v = await asUser(A, () => val(`select public.record_refund($1, 400, 'cash', 'Cancelled by guest')`, [h1.id]));
  eq([v.order.payment_status, num(v.order.amount_refunded)], ['refunded', 462], 'refund: refunding everything marks the order refunded');
  await throws(() => asUser(A, () => q(`select public.record_refund($1, 1, 'cash', 'Again')`, [h1.id])), 'refund: nothing left to refund', 'more than what was paid');

  // Edit items
  await cool();
  const e1 = await mk('dine_in', { qr_token: tok1 });
  const lines = await q(`select id, line_no from public.order_items where order_id = $1 order by line_no`, [e1.id]);
  await throws(() => asUser(K, () => q(`select public.edit_order_items($1, $2::jsonb, 'x')`, [e1.id, JSON.stringify([{ line_id: lines[0].id, quantity: 1 }])])), 'edit: the kitchen cannot change items', 'permission');
  await throws(() => asUser(C, () => q(`select public.edit_order_items($1, $2::jsonb, '')`, [e1.id, JSON.stringify([{ line_id: lines[0].id, quantity: 1 }])])), 'edit: a reason is required', 'reason');
  await throws(() => asUser(C, () => q(`select public.edit_order_items($1, '[]'::jsonb, 'x')`, [e1.id])), 'edit: nothing to change', 'Nothing to change');
  await throws(() => asUser(C, () => q(`select public.edit_order_items($1, $2::jsonb, 'x')`, [e1.id, JSON.stringify([{ line_id: '55555555-5555-5555-5555-555555555555', quantity: 1 }])])), 'edit: a line from elsewhere is refused', 'no longer on the order');
  await throws(() => asUser(C, () => q(`select public.edit_order_items($1, $2::jsonb, 'x')`, [e1.id, JSON.stringify([{ line_id: lines[0].id, quantity: 100 }])])), 'edit: quantity limit', 'from 0 to 99');
  v = await asUser(C, () => val(`select public.edit_order_items($1, $2::jsonb, 'Guest wanted one rice')`, [e1.id, JSON.stringify([{ line_id: lines[0].id, quantity: 1 }])]));
  eq([num(v.order.subtotal), num(v.order.service_charge), num(v.order.tax_total), num(v.order.total)], [300, 30, 16.5, 346.5], 'edit: totals, service charge and VAT are worked out again');
  eq(v.items.map((i) => i.quantity), [1, 1], 'edit: quantity changed');
  const evt = v.events.find((e) => e.kind === 'edit');
  eq([evt.meta.total_before, evt.meta.total_after, evt.message], [462, 346.5, 'Guest wanted one rice'], 'edit: the change is on the timeline with before and after');
  v = await asUser(C, () => val(`select public.edit_order_items($1, $2::jsonb, 'Out of curry')`, [e1.id, JSON.stringify([{ line_id: lines[1].id, quantity: 0 }])]));
  eq([v.items.length, num(v.order.subtotal)], [1, 100], 'edit: quantity 0 removes the line');
  eq(await val(`select is_voided from public.order_items where id = $1`, [lines[1].id]), true, 'edit: a removed line stays on record');
  await throws(() => asUser(C, () => q(`select public.edit_order_items($1, $2::jsonb, 'All gone')`, [e1.id, JSON.stringify([{ line_id: lines[0].id, quantity: 0 }])])), 'edit: an order needs one item', 'at least one item');
  eq((await asAnon(() => val(`select public.get_order_tracking($1)`, [e1.token]))).items.length, 1, 'edit: the customer sees the corrected order');
  for (const to of ['confirmed', 'preparing', 'ready']) await status(M, e1.id, to);
  await throws(() => asUser(C, () => q(`select public.edit_order_items($1, $2::jsonb, 'Late')`, [e1.id, JSON.stringify([{ line_id: lines[0].id, quantity: 2 }])])), 'edit: not once the order is ready', 'before the order is ready');
  // Paying then reducing leaves an overpayment that can be refunded
  const e2 = await mk('takeaway', { customer_phone: '01711000041' });
  await asUser(C, () => q(`select public.record_payment($1, 'cash', 420)`, [e2.id]));
  const l2 = await q(`select id from public.order_items where order_id = $1 order by line_no`, [e2.id]);
  v = await asUser(C, () => val(`select public.edit_order_items($1, $2::jsonb, 'Removed rice')`, [e2.id, JSON.stringify([{ line_id: l2[0].id, quantity: 0 }])]));
  eq([v.order.payment_status, num(v.order.total), num(v.order.amount_due)], ['paid', 210, 0], 'edit: an order paid in full stays paid after it gets cheaper');
  v = await asUser(M, () => val(`select public.record_refund($1, 210, 'cash', 'Difference after change')`, [e2.id]));
  eq(num(v.order.amount_refunded), 210, 'edit: the difference can then be refunded');

  // Closed orders take no payment
  await throws(() => asUser(C, () => q(`select public.record_payment($1, 'cash', 10)`, [g1.id])), 'pay: a rejected order takes no payment', 'closed');
  await throws(() => asUser(C, () => q(`select public.record_payment($1, 'cash', 10)`, [f1.id])), 'pay: a completed order takes no payment', 'closed');

  // -------------------------------------------------------------------------
  section('Phase 2: gateway credentials');
  eq(await asUser(A, () => val(`select public.get_gateway_status($1)`, [bizA])), { configured: false }, 'gateway: nothing connected at first');
  await throws(() => asUser(M, () => q(`select public.save_gateway_credentials($1, 'sslcommerz', 'sandbox', 'store1', 'secret1')`, [bizA])), 'gateway: a manager cannot connect a gateway', 'Only the owner');
  await throws(() => asUser(B, () => q(`select public.save_gateway_credentials($1, 'sslcommerz', 'sandbox', 'store1', 'secret1')`, [bizA])), 'gateway: another business cannot connect one', 'Only the owner');
  await throws(() => asUser(A, () => q(`select public.save_gateway_credentials($1, 'stripe', 'sandbox', 'store1', 'secret1')`, [bizA])), 'gateway: unsupported provider', 'not supported');
  await throws(() => asUser(A, () => q(`select public.save_gateway_credentials($1, 'sslcommerz', 'test', 'store1', 'secret1')`, [bizA])), 'gateway: mode must be sandbox or live', 'sandbox or live');
  await throws(() => asUser(A, () => q(`select public.save_gateway_credentials($1, 'sslcommerz', 'sandbox', '', 'secret1')`, [bizA])), 'gateway: store id required', 'store ID');
  await throws(() => asUser(A, () => q(`select public.save_gateway_credentials($1, 'sslcommerz', 'sandbox', 'store1', '')`, [bizA])), 'gateway: password required the first time', 'store password');
  const gs = await asUser(A, () => val(`select public.save_gateway_credentials($1, 'sslcommerz', 'sandbox', 'store1', 'secret1')`, [bizA]));
  eq([gs.configured, gs.mode, gs.store_id, gs.is_active], [true, 'sandbox', 'store1', true], 'gateway: owner connects the gateway');
  ok(!JSON.stringify(gs).includes('secret1'), 'gateway: the password is never sent back');
  await asUser(A, () => q(`select public.save_gateway_credentials($1, 'sslcommerz', 'live', 'store2', null)`, [bizA]));
  eq(await one(`select mode, store_id, secret from public.payment_gateway_configs where business_id = $1`, [bizA]), { mode: 'live', store_id: 'store2', secret: 'secret1' }, 'gateway: leaving the password blank keeps the saved one');
  await asUser(A, () => q(`select public.save_gateway_credentials($1, 'sslcommerz', 'sandbox', 'store1', 'secret3')`, [bizA]));
  eq(await val(`select secret from public.payment_gateway_configs where business_id = $1`, [bizA]), 'secret3', 'gateway: a new password replaces the old one');
  eq((await asUser(B, () => val(`select public.get_gateway_status($1)`, [bizA]))).configured, false, 'gateway: another business sees nothing');
  eq((await asUser(W, () => val(`select public.get_gateway_status($1)`, [bizA]))).configured, true, 'gateway: staff can see that it is connected');
  await throws(() => asUser(A, () => q(`select secret from public.payment_gateway_configs`)), 'gateway: the saved password cannot be read through the API', 'permission denied');
  await throws(() => asAnon(() => q(`select public.save_gateway_credentials($1, 'sslcommerz', 'sandbox', 's', 'p')`, [bizA])), 'gateway: anon cannot call it', 'permission denied');

  // -------------------------------------------------------------------------
  section('Phase 2: online payment');
  await resetSet(shop);
  eq((await asAnon(() => val(`select public.get_order_options($1)`, [shop]))).payment.online, false, 'online: not offered until the branch switches it on');
  await setSet(shop, { online_payment_enabled: true, advance_percent: 30 });
  opt = await asAnon(() => val(`select public.get_order_options($1)`, [shop]));
  eq([opt.payment.online, opt.payment.advance_percent], [true, 30], 'online: offered once enabled and connected');
  r = await quote(shop, 'takeaway', cart);
  eq(r.payment, { cash: true, online: true, online_required: false, advance_percent: 30 }, 'online: the quote says what can be chosen');

  await cool();
  const on1 = await place(shop, 'takeaway', cart, { customer_name: 'Online', customer_phone: '01711000051', payment_method: 'online' });
  eq([on1.ok, on1.order.status, on1.order.payment_method], [true, 'pending_payment', 'online'], 'online: the order waits for payment');
  const on1id = on1.order.id;
  const on1tok = on1.order.public_token;
  eq(await val(`select count(*)::int from public.notification_outbox where order_id = $1`, [on1id]), 0, 'online: nothing is sent while the payment is open');
  ok((await asUser(A, () => val(`select public.get_order_stats($1, $2)`, [bizA, shop]))).recent.every((x) => x.id !== on1id), 'online: an unpaid online order is not on the live list');
  await throws(() => asUser(C, () => q(`select public.record_payment($1, 'cash', 10)`, [on1id])), 'online: staff cannot take cash on an unpaid online order', 'waiting for the online payment');
  await throws(() => status(M, on1id, 'confirmed'), 'online: staff cannot accept it before it is paid', 'cannot move');

  await throws(() => asAnon(() => q(`select public.prepare_online_payment($1, 'full')`, [on1tok])), 'online: a customer cannot start a payment directly', 'permission denied');
  await throws(() => asUser(A, () => q(`select public.prepare_online_payment($1, 'full')`, [on1tok])), 'online: nor can a signed-in user', 'permission denied');
  await throws(() => asUser(A, () => q(`select public.confirm_gateway_payment('sslcommerz', 'x', 1, 'BDT', 'r', 'c', 'e')`)), 'online: nobody but the server confirms a payment', 'permission denied');
  await throws(() => asAnon(() => q(`select public.confirm_gateway_payment('sslcommerz', 'x', 1, 'BDT', 'r', 'c', 'e')`)), 'online: anon cannot confirm a payment', 'permission denied');
  await throws(() => asUser(A, () => q(`select public.fail_gateway_payment('sslcommerz', 'x', 'failed')`)), 'online: nor mark one failed', 'permission denied');

  const prepare = (token, choice = 'full') => asService(() => val(`select public.prepare_online_payment($1, $2)`, [token, choice]));
  eq((await prepare('nope')).error, 'not_found', 'online: unknown order');
  let pr = await prepare(on1tok, 'advance');
  eq([pr.ok, num(pr.payment.amount), pr.gateway.store_id, pr.gateway.secret, pr.order.currency], [true, 120, 'store1', 'secret3', 'BDT'], 'online: advance is the chosen share of the total');
  ok(/^EZ\d+X[0-9a-f]{10}$/.test(pr.payment.tran_id), 'online: transaction id has the expected shape');
  eq((await orderRow(on1id)).payment_status, 'pending', 'online: payment status shows a payment in progress');
  const pr2 = await prepare(on1tok, 'full');
  eq(pr2.ok, true, 'online: a second attempt is allowed');
  eq(num(pr2.payment.amount), num(on1.order.total), 'online: a full payment is everything due');
  eq(await val(`select count(*)::int from public.payments where order_id = $1 and status = 'pending'`, [on1id]), 1, 'online: only one open attempt at a time');
  eq(await val(`select status from public.payments where tran_id = $1`, [pr.payment.tran_id]), 'cancelled', 'online: the earlier attempt is cancelled');

  const confirm = (tran, amount, currency = 'BDT', reference = 'BANK-1', event = null, channel = 'bKash') =>
    asService(() => val(`select public.confirm_gateway_payment('sslcommerz', $1, $2, $3, $4, $5, $6, '{"raw":true}'::jsonb)`, [tran, amount, currency, reference, channel, event ?? `evt-${tran}-${amount}-${reference}`]));
  const total1 = num(on1.order.total);
  eq((await confirm('EXUNKNOWN', 10)).error, 'unknown_transaction', 'online: unknown transaction');
  let cf = await confirm(pr2.payment.tran_id, total1 - 1);
  eq([cf.ok, cf.error], [false, 'amount_mismatch'], 'online: a different amount from the gateway is refused');
  row = await orderRow(on1id);
  eq([row.status, row.paid], ['pending_payment', 0], 'online: nothing is credited on a mismatch');
  eq(await val(`select status || ':' || failure_reason from public.payments where tran_id = $1`, [pr2.payment.tran_id]), 'failed:amount_mismatch', 'online: the payment is marked failed with the reason');
  eq(await val(`select result from public.payment_webhook_events where tran_id = $1 limit 1`, [pr2.payment.tran_id]), 'amount_mismatch', 'online: the callback is logged');
  const pr3 = await prepare(on1tok, 'full');
  cf = await confirm(pr3.payment.tran_id, total1, 'USD');
  eq(cf.error, 'amount_mismatch', 'online: a different currency is refused');
  const pr4 = await prepare(on1tok, 'full');
  cf = await confirm(pr4.payment.tran_id, total1, 'bdt', 'BANK-1');
  eq([cf.ok, cf.duplicate], [true, false], 'online: matching amount and currency is accepted');
  row = await orderRow(on1id);
  eq([row.status, row.payment_status, row.paid], ['new', 'paid', total1], 'online: a paid order enters the live list');
  ok(row.placed_at !== null, 'online: placed time is when it was paid');
  eq(await one(`select reference, channel, status from public.payments where tran_id = $1`, [pr4.payment.tran_id]), { reference: 'BANK-1', channel: 'bKash', status: 'succeeded' }, 'online: reference and channel are saved');
  cf = await confirm(pr4.payment.tran_id, total1, 'BDT', 'BANK-1');
  eq([cf.ok, cf.duplicate], [true, true], 'online: the same confirmation twice changes nothing');
  cf = await confirm(pr4.payment.tran_id, total1, 'BDT', 'BANK-1', 'another-event-key');
  eq(cf.duplicate, true, 'online: a replayed callback with a new key changes nothing either');
  eq((await orderRow(on1id)).paid, total1, 'online: money is credited exactly once');
  ok((await asUser(A, () => val(`select public.get_order_stats($1, $2)`, [bizA, shop]))).recent.some((x) => x.id === on1id), 'online: it shows on the live list now');
  eq((await asAnon(() => val(`select public.get_order_tracking($1)`, [on1tok]))).payments.map((x) => [x.method, x.status]), [['online', 'succeeded']], 'online: the customer sees only the successful payment');

  // One bank transaction cannot pay two orders
  const on2 = await place(shop, 'takeaway', cart, { customer_name: 'Online', customer_phone: '01711000052', payment_method: 'online' });
  const pr5 = await prepare(on2.order.public_token, 'full');
  cf = await confirm(pr5.payment.tran_id, num(on2.order.total), 'BDT', 'BANK-1', 'evt-dup-ref');
  eq([cf.ok, cf.error], [false, 'duplicate_reference'], 'online: a bank reference cannot be used twice');
  eq(await val(`select status || ':' || failure_reason from public.payments where tran_id = $1`, [pr5.payment.tran_id]), 'failed:duplicate_reference', 'online: the second payment is marked failed');
  eq((await orderRow(on2.order.id)).status, 'pending_payment', 'online: the second order stays unpaid');

  // Failed and cancelled at the gateway
  const pr6 = await prepare(on2.order.public_token, 'full');
  let ff = await asService(() => val(`select public.fail_gateway_payment('sslcommerz', $1, 'failed', 'Card declined')`, [pr6.payment.tran_id]));
  eq([ff.ok, ff.duplicate], [true, false], 'online: a failed payment is recorded');
  eq((await orderRow(on2.order.id)).payment_status, 'failed', 'online: payment status shows the failure');
  ff = await asService(() => val(`select public.fail_gateway_payment('sslcommerz', $1, 'failed')`, [pr6.payment.tran_id]));
  eq(ff.duplicate, true, 'online: failing twice changes nothing');
  eq((await asService(() => val(`select public.fail_gateway_payment('sslcommerz', 'EZNOPE', 'failed')`))).error, 'unknown_transaction', 'online: unknown failed transaction');
  const pr7 = await prepare(on2.order.public_token, 'full');
  await asService(() => q(`select public.fail_gateway_payment('sslcommerz', $1, 'cancelled', 'Customer left')`, [pr7.payment.tran_id]));
  eq(await val(`select status from public.payments where tran_id = $1`, [pr7.payment.tran_id]), 'cancelled', 'online: a payment the customer walked away from is cancelled');
  ok((await asAnon(() => val(`select public.get_order_tracking($1)`, [on2.order.public_token]))).can.pay_online, 'online: the customer may try again');

  // A customer can cancel an order that was never paid
  eq(await asAnon(() => val(`select public.cancel_order_customer($1)`, [on2.order.public_token])), { ok: true }, 'online: an unpaid online order can be cancelled');
  eq(await val(`select count(*)::int from public.payments where order_id = $1 and status = 'pending'`, [on2.order.id]), 0, 'online: cancelling closes any open payment');

  // Advance, then the rest
  await cool();
  const on3 = await place(shop, 'takeaway', cart, { customer_name: 'Advance', customer_phone: '01711000053', payment_method: 'online' });
  const adv = await prepare(on3.order.public_token, 'advance');
  cf = await confirm(adv.payment.tran_id, num(adv.payment.amount), 'BDT', 'BANK-ADV');
  row = await orderRow(on3.order.id);
  eq([cf.ok, row.status, row.payment_status, row.paid], [true, 'new', 'partially_paid', num(adv.payment.amount)], 'online: an advance moves the order to the live list, part paid');
  eq((await prepare(on3.order.public_token, 'advance')).error, 'advance_unavailable', 'online: the advance can be paid only once');
  let tr = await asAnon(() => val(`select public.get_order_tracking($1)`, [on3.order.public_token]));
  eq([tr.can.pay_online, tr.can.advance_percent, num(tr.order.amount_due)], [true, 0, num(on3.order.total) - num(adv.payment.amount)], 'online: the customer can pay what is left');
  const rest = await prepare(on3.order.public_token, 'full');
  eq(num(rest.payment.amount), num(on3.order.total) - num(adv.payment.amount), 'online: the rest is exactly what is due');
  cf = await confirm(rest.payment.tran_id, num(rest.payment.amount), 'BDT', 'BANK-REST');
  row = await orderRow(on3.order.id);
  eq([row.payment_status, row.status], ['paid', 'new'], 'online: paying the rest settles the order');
  eq((await prepare(on3.order.public_token, 'full')).error, 'nothing_due', 'online: nothing more to pay');

  // Auto acceptance after paying
  await setSet(shop, { acceptance_mode: 'auto' });
  const on4 = await place(shop, 'takeaway', cart, { customer_name: 'Auto', customer_phone: '01711000054', payment_method: 'online' });
  const pr8 = await prepare(on4.order.public_token, 'full');
  await confirm(pr8.payment.tran_id, num(on4.order.total), 'BDT', 'BANK-AUTO');
  eq((await orderRow(on4.order.id)).status, 'confirmed', 'online: auto acceptance applies once paid');
  await setSet(shop, { acceptance_mode: 'manual' });

  // Abandoned payments expire; a late payment revives the order
  const on5 = await place(shop, 'takeaway', cart, { customer_name: 'Late', customer_phone: '01711000055', payment_method: 'online' });
  const pr9 = await prepare(on5.order.public_token, 'full');
  await q(`update public.orders set placed_at = now() - interval '31 minutes' where id = $1`, [on5.order.id]);
  tr = await asAnon(() => val(`select public.get_order_tracking($1)`, [on5.order.public_token]));
  eq([tr.order.status, tr.order.cancelled_by], ['cancelled', 'system'], 'expiry: an unpaid online order is cancelled after 30 minutes');
  eq(await val(`select status from public.payments where tran_id = $1`, [pr9.payment.tran_id]), 'cancelled', 'expiry: its open payment is closed');
  eq((await prepare(on5.order.public_token, 'full')).error, 'order_closed', 'expiry: a cancelled order cannot start a payment');
  cf = await confirm(pr9.payment.tran_id, num(on5.order.total), 'BDT', 'BANK-LATE');
  row = await orderRow(on5.order.id);
  eq([cf.ok, row.status, row.cancelled_by, row.cancel_reason, row.payment_status], [true, 'new', null, null, 'paid'], 'expiry: a payment that arrives late brings the order back');
  const on6 = await place(shop, 'takeaway', cart, { customer_name: 'Fresh', customer_phone: '01711000056', payment_method: 'online' });
  await q(`update public.orders set placed_at = now() - interval '10 minutes' where id = $1`, [on6.order.id]);
  eq((await asAnon(() => val(`select public.get_order_tracking($1)`, [on6.order.public_token]))).order.status, 'pending_payment', 'expiry: a recent unpaid order is still waiting');
  const on7 = await mk('takeaway', { customer_phone: '01711000057' });
  await q(`update public.orders set placed_at = now() - interval '2 hours' where id = $1`, [on7.id]);
  eq((await asAnon(() => val(`select public.get_order_tracking($1)`, [on7.token]))).order.status, 'new', 'expiry: a cash order never expires');

  // Online required for some types
  await setSet(shop, { online_required_types: ['delivery'], delivery_enabled: true });
  r = await quote(shop, 'delivery', cart, dz);
  eq(r.payment, { cash: false, online: true, online_required: true, advance_percent: 30 }, 'online required: delivery cannot be paid in cash');
  r = await place(shop, 'delivery', cart, { customer_name: 'Req', customer_phone: '01711000058', zone_id: dz, address: 'House 1', payment_method: 'cash' });
  eq(r.blockers, ['online_required'], 'online required: choosing cash is refused');
  eq((await place(shop, 'takeaway', cart, { customer_name: 'Req', customer_phone: '01711000059' })).ok, true, 'online required: other types still pay in cash');
  opt = await asAnon(() => val(`select public.get_order_options($1)`, [shop]));
  eq(opt.payment.online_required_types, ['delivery'], 'online required: options list the types');

  // Gateway removed while an order waits
  await setSet(shop, { online_required_types: [] });
  const on8 = await place(shop, 'takeaway', cart, { customer_name: 'Gone', customer_phone: '01711000060', payment_method: 'online' });
  await throws(() => asUser(M, () => q(`select public.disconnect_gateway($1)`, [bizA])), 'gateway: a manager cannot disconnect it', 'Only the owner');
  await asUser(A, () => q(`select public.disconnect_gateway($1)`, [bizA]));
  eq((await prepare(on8.order.public_token, 'full')).error, 'gateway_not_ready', 'gateway: a disconnected gateway cannot take payments');
  eq((await asAnon(() => val(`select public.get_order_options($1)`, [shop]))).payment.online, false, 'gateway: options stop offering online payment');
  eq((await place(shop, 'takeaway', cart, { customer_name: 'Gone', customer_phone: '01711000061', payment_method: 'online' })).blockers, ['online_unavailable'], 'gateway: online orders are refused');
  await asUser(A, () => q(`select public.save_gateway_credentials($1, 'sslcommerz', 'sandbox', 'store1', 'secret3')`, [bizA]));

  // -------------------------------------------------------------------------
  section('Phase 2: customer notifications');
  await resetSet(shop);
  await setSet(shop, { delivery_enabled: true });
  await q(`delete from public.notification_outbox`);
  await cool();
  let n = await mk('takeaway', { customer_phone: '01711000071' });
  eq(await val(`select count(*)::int from public.notification_outbox where order_id = $1`, [n.id]), 0, 'notify: nothing is queued when messages are switched off');
  await setSet(shop, { notify_sms: true, notify_email: true });
  const nRows = (id) => q(`select channel, template, recipient, locale, status from public.notification_outbox where order_id = $1 order by created_at, channel`, [id]);
  n = await mk('takeaway', { customer_phone: '01711000072', customer_email: 'cust@example.com', language: 'en' });
  eq(await nRows(n.id), [
    { channel: 'email', template: 'order_placed', recipient: 'cust@example.com', locale: 'en', status: 'pending' },
    { channel: 'sms', template: 'order_placed', recipient: '01711000072', locale: 'en', status: 'pending' }],
  'notify: placing an order queues an SMS and an email');
  const payload = await val(`select payload from public.notification_outbox where order_id = $1 and channel = 'sms'`, [n.id]);
  eq([payload.order_no, payload.token === n.token, payload.business_name_en, payload.branch_name_en, num(payload.total)], [n.no, true, 'Spice Garden', 'Dhanmondi', 400], 'notify: the message payload carries what the template needs');
  const dn = await mk('dine_in', { qr_token: tok1 });
  eq(await nRows(dn.id), [], 'notify: a dine-in guest with no phone gets nothing');
  await q(`delete from public.notification_outbox`);
  await status(M, n.id, 'confirmed');
  eq((await nRows(n.id)).map((x) => x.template), ['order_confirmed', 'order_confirmed'], 'notify: accepting queues a confirmation');
  await status(M, n.id, 'preparing');
  eq((await nRows(n.id)).length, 2, 'notify: preparing sends nothing');
  await q(`delete from public.notification_outbox`);
  await status(M, n.id, 'ready');
  eq((await nRows(n.id)).map((x) => x.template), ['order_ready', 'order_ready'], 'notify: a takeaway order that is ready queues a message');
  await q(`delete from public.notification_outbox`);
  await status(M, dn.id, 'confirmed'); await status(M, dn.id, 'preparing'); await status(M, dn.id, 'ready');
  eq(await val(`select count(*)::int from public.notification_outbox where order_id = $1 and template = 'order_ready'`, [dn.id]), 0, 'notify: dine-in ready sends nothing');
  const nd = await mk('delivery', { customer_phone: '01711000073', zone_id: dz });
  await q(`delete from public.notification_outbox`);
  for (const to of ['confirmed', 'preparing', 'ready']) await status(M, nd.id, to);
  eq((await nRows(nd.id)).map((x) => x.template), ['order_confirmed', 'order_ready'], 'notify: a delivery that is ready queues a message');
  await q(`delete from public.notification_outbox`);
  await status(M, nd.id, 'out_for_delivery');
  eq((await nRows(nd.id)).map((x) => x.template), ['order_dispatched'], 'notify: going out for delivery queues a message');
  await q(`delete from public.notification_outbox`);
  const nr = await mk('takeaway', { customer_phone: '01711000074' });
  await q(`delete from public.notification_outbox`);
  await status(C, nr.id, 'rejected', 'Closed early');
  const rej = await q(`select template, payload from public.notification_outbox where order_id = $1 and channel = 'sms'`, [nr.id]);
  eq([rej.length, rej[0].template, rej[0].payload.reason], [1, 'order_rejected', 'Closed early'], 'notify: a rejection carries the reason');
  await q(`delete from public.notification_outbox`);
  await asUser(C, () => q(`select public.record_payment($1, 'cash', 100)`, [n.id]));
  eq(await val(`select count(*)::int from public.notification_outbox where order_id = $1`, [n.id]), 0, 'notify: a cash payment sends nothing');
  await asUser(M, () => q(`select public.record_refund($1, 50, 'cash', 'Goodwill')`, [n.id]));
  eq((await nRows(n.id)).map((x) => x.template), ['refund_issued', 'refund_issued'], 'notify: a refund queues a message');
  await setSet(shop, { notify_email: false });
  await q(`delete from public.notification_outbox`);
  const ns = await mk('takeaway', { customer_phone: '01711000075', customer_email: 'x@example.com' });
  eq((await nRows(ns.id)).map((x) => x.channel), ['sms'], 'notify: each channel can be switched off on its own');
  await setSet(shop, { notify_email: true });

  // Online order: the first message is sent when it is paid, not when it is placed
  await setSet(shop, { online_payment_enabled: true });
  await q(`delete from public.notification_outbox`);
  const no = await place(shop, 'takeaway', cart, { customer_name: 'Pay', customer_phone: '01711000076', customer_email: 'pay@example.com', payment_method: 'online' });
  eq(await val(`select count(*)::int from public.notification_outbox where order_id = $1`, [no.order.id]), 0, 'notify: nothing while the online payment is open');
  const prn = await prepare(no.order.public_token, 'full');
  await confirm(prn.payment.tran_id, num(no.order.total), 'BDT', 'BANK-NOTIFY');
  eq((await nRows(no.order.id)).map((x) => x.template), ['order_placed', 'order_placed'], 'notify: paying online queues the order message');

  // Queue processing
  await q(`delete from public.notification_outbox`);
  for (let i = 0; i < 3; i++) await q(`insert into public.notification_outbox (business_id, order_id, channel, recipient, template) values ($1, $2, 'sms', '0171100000${i}', 'order_placed')`, [bizA, n.id]);
  await throws(() => asAnon(() => q(`select public.claim_notifications(5)`)), 'queue: anon cannot claim', 'permission denied');
  await throws(() => asUser(A, () => q(`select public.claim_notifications(5)`)), 'queue: a signed-in user cannot claim', 'permission denied');
  await throws(() => asUser(A, () => q(`select * from public.notification_outbox`)), 'queue: the outbox cannot be read through the API', 'permission denied');
  let claimed = await asService(() => val(`select public.claim_notifications(2)`));
  eq([claimed.length, claimed.every((c) => c.status === 'sending' && c.attempts === 1)], [2, true], 'queue: a batch is claimed and marked sending');
  const claimed2 = await asService(() => val(`select public.claim_notifications(10)`));
  eq(claimed2.length, 1, 'queue: already claimed messages are not handed out again');
  eq((await asService(() => val(`select public.claim_notifications(10)`))).length, 0, 'queue: nothing left to claim');
  await asService(() => q(`select public.complete_notification($1, true)`, [claimed[0].id]));
  eq(await val(`select status from public.notification_outbox where id = $1`, [claimed[0].id]), 'sent', 'queue: a delivered message is marked sent');
  ok(await val(`select sent_at is not null from public.notification_outbox where id = $1`, [claimed[0].id]), 'queue: sent time recorded');
  await asService(() => q(`select public.complete_notification($1, false, 'gateway timeout')`, [claimed[1].id]));
  eq(await one(`select status, last_error from public.notification_outbox where id = $1`, [claimed[1].id]), { status: 'pending', last_error: 'gateway timeout' }, 'queue: a failure is retried');
  await q(`update public.notification_outbox set status = 'sending', attempts = 3 where id = $1`, [claimed[1].id]);
  await asService(() => q(`select public.complete_notification($1, false, 'still failing')`, [claimed[1].id]));
  eq(await val(`select status from public.notification_outbox where id = $1`, [claimed[1].id]), 'failed', 'queue: gives up after three attempts');
  await q(`update public.notification_outbox set locked_at = now() - interval '11 minutes' where id = $1`, [claimed2[0].id]);
  eq((await asService(() => val(`select public.claim_notifications(10)`))).map((c) => c.id), [claimed2[0].id], 'queue: a message stuck in sending is picked up again');

  // -------------------------------------------------------------------------
  section('Phase 2: Home numbers');
  await resetSet(shop);
  await q(`delete from public.notification_outbox`);
  let st = await asUser(A, () => val(`select public.get_order_stats($1, $2)`, [bizA, shop]));
  const liveCount = (s) => num(s.live.new) + num(s.live.confirmed) + num(s.live.preparing) + num(s.live.ready) + num(s.live.out_for_delivery) + num(s.live.served);
  eq(liveCount(st), await val(`select count(*)::int from public.orders where branch_id = $1 and status in ('new','confirmed','preparing','ready','out_for_delivery','served')`, [shop]), 'stats: live counts add up');
  const today = `(placed_at at time zone 'Asia/Dhaka')::date = (now() at time zone 'Asia/Dhaka')::date`;
  eq(st.today.orders, await val(`select count(*)::int from public.orders where branch_id = $1 and status not in ('cancelled','rejected','pending_payment') and ${today}`, [shop]), 'stats: today order count');
  const salesNow = num(await val(`select coalesce(sum(total),0)::float8 from public.orders where branch_id = $1 and status not in ('cancelled','rejected','pending_payment') and ${today}`, [shop]));
  eq(num(st.today.sales), salesNow, 'stats: today sales are the sum of valid orders');
  eq(num(st.today.average_order), st.today.orders > 0 ? Math.round(salesNow / st.today.orders * 100) / 100 : 0, 'stats: average order value');
  eq(st.today.by_type.dine_in + st.today.by_type.takeaway + st.today.by_type.delivery, st.today.orders, 'stats: order types add up');
  const netCollected = num(await val(`select coalesce(sum(case when kind = 'payment' then amount else -amount end),0)::float8 from public.payments where branch_id = $1 and status = 'succeeded'`, [shop]));
  eq(num(st.today.collected.total), netCollected, 'stats: collections are payments minus refunds');
  eq(num(st.today.collected.cash) + num(st.today.collected.card) + num(st.today.collected.mfs) + num(st.today.collected.online) + num(st.today.collected.other), num(st.today.collected.total), 'stats: collections by method add up');
  ok(num(st.today.collected.online) > 0 && num(st.today.collected.mfs) > 0 && num(st.today.collected.card) > 0, 'stats: methods are reported separately');
  ok(st.best_sellers.length > 0 && st.best_sellers.length <= 5 && num(st.best_sellers[0].quantity) >= num(st.best_sellers[st.best_sellers.length - 1].quantity), 'stats: best sellers are ordered by quantity');
  ok(st.recent.length <= 6 && st.recent.every((x) => x.status !== 'pending_payment'), 'stats: recent orders skip unpaid online orders');
  eq(num(st.today.cancelled), await val(`select count(*)::int from public.orders where branch_id = $1 and status in ('cancelled','rejected') and ${today}`, [shop]), 'stats: cancelled count');
  eq(num(st.unpaid), await val(`select count(*)::int from public.orders where branch_id = $1 and status in ('new','confirmed','preparing','ready','out_for_delivery','served') and total - amount_paid + amount_refunded > 0`, [shop]), 'stats: orders still to collect');
  const waitingBefore = num(st.waiting_too_long);
  const w1 = await mk('takeaway', { customer_phone: '01711000081' });
  await q(`update public.orders set placed_at = now() - interval '10 minutes' where id = $1`, [w1.id]);
  st = await asUser(A, () => val(`select public.get_order_stats($1, $2)`, [bizA, shop]));
  eq(num(st.waiting_too_long), waitingBefore + 1, 'stats: a new order waiting beyond the alert time is counted');
  const all = await asUser(A, () => val(`select public.get_order_stats($1)`, [bizA]));
  ok(num(all.today.orders) >= num(st.today.orders), 'stats: without a branch it covers the whole business');
  eq((await asUser(B, () => val(`select public.get_order_stats($1)`, [bizA]))).error, 'not_found', 'stats: another business sees nothing');
  await throws(() => asAnon(() => q(`select public.get_order_stats($1)`, [bizA])), 'stats: anon cannot call it', 'permission denied');

  // -------------------------------------------------------------------------
  section('Phase 2: isolation and privileges');
  eq(await asUser(B, () => val(`select count(*)::int from public.orders`)), 0, 'isolation: another business sees no orders');
  eq(await asUser(B, () => val(`select count(*)::int from public.order_items`)), 0, 'isolation: nor their items');
  eq(await asUser(B, () => val(`select count(*)::int from public.payments`)), 0, 'isolation: nor their payments');
  eq(await asUser(B, () => val(`select count(*)::int from public.order_events`)), 0, 'isolation: nor their timeline');
  ok((await asUser(K, () => val(`select count(*)::int from public.orders`))) > 0, 'isolation: kitchen staff see the orders of their business');
  await throws(() => asAnon(() => q(`select * from public.payments`)), 'privileges: anon cannot read payments', 'permission denied');
  await throws(() => asAnon(() => q(`select * from public.payment_gateway_configs`)), 'privileges: anon cannot read gateway settings', 'permission denied');
  await throws(() => asUser(A, () => q(`select * from public.payment_webhook_events`)), 'privileges: callbacks log is closed', 'permission denied');
  await throws(() => asUser(A, () => q(`select * from public.order_counters`)), 'privileges: counters are closed', 'permission denied');
  await throws(() => asUser(A, () => q(`select public._compute_order($1, 'takeaway', '[]'::jsonb)`, [shop])), 'privileges: internal pricing function is closed', 'permission denied');
  await throws(() => asUser(A, () => q(`select public._refresh_order_payment($1)`, [o1])), 'privileges: internal payment function is closed', 'permission denied');
  await throws(() => asUser(A, () => q(`select public.next_order_no($1)`, [shop])), 'privileges: order numbers cannot be burned from outside', 'permission denied');
  ok((await asAnon(() => val(`select public.get_order_options($1)`, [shop]))).enabled !== undefined, 'privileges: anon can read what a branch accepts');
  ok((await asAnon(() => val(`select public.quote_order($1, 'takeaway', $2::jsonb)`, [shop, JSON.stringify(cart)]))).total !== undefined, 'privileges: anon can get a quote');
  await throws(() => asAnon(() => q(`select public.record_payment($1, 'cash', 1)`, [o1])), 'privileges: anon cannot record payments', 'permission denied');
  await throws(() => asAnon(() => q(`select public.record_refund($1, 1, 'cash', 'x')`, [o1])), 'privileges: anon cannot refund', 'permission denied');
  await throws(() => asAnon(() => q(`select public.edit_order_items($1, '[]'::jsonb, 'x')`, [o1])), 'privileges: anon cannot edit orders', 'permission denied');
  await throws(() => asAnon(() => q(`select public.fail_gateway_payment('sslcommerz', 'x', 'failed')`)), 'privileges: anon cannot fail payments', 'permission denied');
  for (const [uid, role] of [[A, 'owner'], [M, 'manager'], [C, 'cashier'], [W, 'waiter'], [K, 'kitchen']]) {
    ok(await asUser(uid, () => val(`select public.can_operate_orders($1)`, [bizA])), `roles: ${role} can work on orders`);
  }
  eq(await asUser(B, () => val(`select public.can_operate_orders($1)`, [bizA])), false, 'roles: a stranger cannot work on orders');

  return { shop, cart, L, rice, curry, tok2, place, mk, setSet, resetSet, cool, orderRow, asService, status, M, C, K, W };
}
