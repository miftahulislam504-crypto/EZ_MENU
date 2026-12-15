// Phase 5, slice D database tests: multi-brand management (brand groups and the combined view).
// Called from run.mjs after Phase 4 (P5_ONLY=brands runs only the Phase 1 to 4 migrations and this one).
// Builds its own owners, businesses, staff, dishes and orders, so counts do not depend on other modules.

export async function run(ctx, f) {
  const { db, ok, throws, section, q, one, val, asUser, asAnon } = ctx;
  const sortKeys = (x) => Array.isArray(x) ? x.map(sortKeys)
    : x && typeof x === 'object' ? Object.fromEntries(Object.keys(x).sort().map((k) => [k, sortKeys(x[k])])) : x;
  const eq = (actual, expected, name) => ctx.eq(sortKeys(actual), sortKeys(expected), name);
  const { asService } = f;

  const as = (uid, sql, params = []) => asUser(uid, () => val(sql, params));
  const anon = (sql, params = []) => asAnon(() => val(sql, params));
  // Service role calls carry no user, like a real edge function call.
  const svc = async (fn) => {
    await db.query(`select set_config('request.jwt.claim.sub', '', false)`);
    return asService(fn);
  };
  const mkUser = async (email) => (await one(`insert into auth.users (email) values ($1) returning id`, [email])).id;

  // =========================================================================
  section('Phase 5 brands: fixtures');
  const O = await mkUser('p5d-owner@example.com');
  const mkBiz = (uid, slug, name, tz = 'Asia/Dhaka') => asUser(uid, async () =>
    (await one(`insert into public.businesses (owner_id, slug, name_en, timezone) values ($1, $2, $3, $4) returning id`, [uid, slug, name, tz])).id);
  const mkBranch = (uid, biz, slug, name) => asUser(uid, async () =>
    (await one(`insert into public.branches (business_id, slug, name_en) values ($1, $2, $3) returning id`, [biz, slug, name])).id);

  const bizA = await mkBiz(O, 'p5d-cafe', 'P5D Cafe');
  const bizB = await mkBiz(O, 'p5d-bakery', 'P5D Bakery', 'America/New_York');
  const bizC = await mkBiz(O, 'p5d-kitchen', 'P5D Kitchen');
  const brA1 = await mkBranch(O, bizA, 'p5d-cafe-main', 'Cafe Main');
  const brA2 = await mkBranch(O, bizA, 'p5d-cafe-second', 'Cafe Second');
  const brB1 = await mkBranch(O, bizB, 'p5d-bakery-main', 'Bakery Main');
  const brC1 = await mkBranch(O, bizC, 'p5d-kitchen-main', 'Kitchen Main');

  const AD = await mkUser('p5d-admin@example.com');
  await q(`insert into public.business_members (business_id, user_id, role) values ($1, $2, 'admin')`, [bizA, AD]);
  const MG = await mkUser('p5d-manager@example.com');
  await q(`insert into public.business_members (business_id, user_id, role) values ($1, $2, 'manager')`, [bizA, MG]);
  const WT = await mkUser('p5d-waiter@example.com');
  await q(`insert into public.business_members (business_id, user_id, role) values ($1, $2, 'waiter')`, [bizA, WT]);
  // A manager who runs two of the brands but owns none.
  const MG2 = await mkUser('p5d-manager2@example.com');
  await q(`insert into public.business_members (business_id, user_id, role) values ($1, $2, 'manager'), ($3, $2, 'manager')`, [bizA, MG2, bizB]);
  // A second owner with a business of their own and a group.
  const O2 = await mkUser('p5d-owner2@example.com');
  const bizD = await mkBiz(O2, 'p5d-other', 'P5D Other');
  const bizE = await mkBiz(O2, 'p5d-other-two', 'P5D Other Two');
  const brD1 = await mkBranch(O2, bizD, 'p5d-other-main', 'Other Main');
  await mkBranch(O2, bizE, 'p5d-other-two-main', 'Other Two Main');
  const ST = await mkUser('p5d-stranger@example.com');

  // Dishes
  const cat = (biz, name) => val(`insert into public.menu_categories (business_id, name_en) values ($1, $2) returning id`, [biz, name]);
  const catA = await cat(bizA, 'Cafe Mains');
  const catB = await cat(bizB, 'Bakes');
  const dish = (biz, c, name, price) => val(`insert into public.menu_items (business_id, category_id, name_en, name_bn, price) values ($1, $2, $3, $3, $4) returning id`, [biz, c, name, price]);
  const dLatte = await dish(bizA, catA, 'Latte', 100);
  const dBurger = await dish(bizA, catA, 'Burger', 250);
  const dCroissant = await dish(bizB, catB, 'Croissant', 140);

  // Orders. T is an instant that falls on different calendar days in Dhaka and in New York.
  const T = await val(`select (date_trunc('day', now() at time zone 'UTC') - interval '2 days' + interval '2 hours') at time zone 'UTC'`);
  let orderNo = 810000;
  const mkOrder = async (o) => {
    orderNo += 1;
    const id = await val(`insert into public.orders
        (business_id, branch_id, order_no, order_type, status, subtotal, discount_total, manual_discount, tax_label, tax_rate, tax_total,
         delivery_charge, total, customer_phone, placed_at)
        values ($1, $2, $3, 'dine_in', $4, $5, $6, $6, 'VAT', 5, $7, 0, $8, $9, $10) returning id`,
      [o.biz, o.branch, orderNo, o.status ?? 'completed', o.subtotal, o.discount ?? 0, o.tax ?? 0, o.total, o.phone ?? null, o.at]);
    let ln = 0;
    for (const l of o.lines ?? []) {
      ln += 1;
      await q(`insert into public.order_items (order_id, business_id, line_no, item_id, name_en, quantity, unit_price, original_unit_price, line_total, is_voided)
               values ($1, $2, $3, $4, $5, $6, $7, $7, $8, $9)`, [id, o.biz, ln, l.item, l.name, l.qty, l.price, l.qty * l.price, l.void ?? false]);
    }
    return id;
  };
  const ago = (days) => val(`select now() - make_interval(days => $1::int)`, [days]);
  const P1 = '01711000001', P2 = '01711000002', P3 = '01711000003';
  // Cafe: 500 + 270 + 600 sold, one cancelled, one in the previous period.
  await mkOrder({ biz: bizA, branch: brA1, at: T, subtotal: 450, tax: 50, total: 500, phone: P1,
    lines: [{ item: dLatte, name: 'Latte', qty: 2, price: 100 }, { item: dBurger, name: 'Burger', qty: 1, price: 250 }] });
  await mkOrder({ biz: bizA, branch: brA1, at: await ago(5), subtotal: 300, discount: 30, total: 270, phone: P2,
    lines: [{ item: dLatte, name: 'Latte', qty: 3, price: 100 }, { item: dBurger, name: 'Burger', qty: 9, price: 50, void: true }] });
  await mkOrder({ biz: bizA, branch: brA1, at: await ago(1), status: 'cancelled', subtotal: 900, total: 900, phone: P3 });
  await mkOrder({ biz: bizA, branch: brA2, at: await ago(3), subtotal: 600, total: 600, phone: P1,
    lines: [{ item: dBurger, name: 'Burger', qty: 1, price: 600 }] });
  await mkOrder({ biz: bizA, branch: brA1, at: await ago(45), subtotal: 1000, total: 1000, phone: P3 });
  // Bakery: 700 + 100 sold, one waiting for payment.
  await mkOrder({ biz: bizB, branch: brB1, at: T, subtotal: 680, tax: 20, total: 700, phone: P1,
    lines: [{ item: dCroissant, name: 'Croissant', qty: 5, price: 136 }] });
  await mkOrder({ biz: bizB, branch: brB1, at: await ago(6), subtotal: 100, total: 100, phone: null,
    lines: [{ item: dCroissant, name: 'Croissant', qty: 1, price: 100 }] });
  await mkOrder({ biz: bizB, branch: brB1, at: await ago(5), status: 'pending_payment', subtotal: 5000, total: 5000, phone: P2 });
  // Kitchen: one order today.
  await mkOrder({ biz: bizC, branch: brC1, at: await ago(0), subtotal: 90, total: 90, phone: P3 });
  // The other owner: one order that no group of the first owner may ever count.
  await mkOrder({ biz: bizD, branch: brD1, at: await ago(2), subtotal: 4000, total: 4000, phone: P1 });
  ok(!!bizA && !!bizB && !!bizC && !!bizD && !!bizE && !!brC1 && !!ST, 'fixtures are in place');

  const to = new Date(Date.now() + 3600e3).toISOString();
  const from = new Date(Date.now() - 30 * 86400e3 + 3600e3).toISOString();

  // =========================================================================
  section('Phase 5 brands: my businesses');
  const mine = await as(O, `select public.list_my_businesses()`);
  eq(mine.businesses.map((b) => b.name_en), ['P5D Bakery', 'P5D Cafe', 'P5D Kitchen'], 'the owner sees all three, sorted by name');
  eq(mine.groups, [], 'no groups yet');
  const cafe = mine.businesses.find((b) => b.id === bizA);
  eq([cafe.role, cafe.is_owner, cafe.group_id, cafe.branch_count, cafe.onboarding_done, cafe.menu_published],
    ['owner', true, null, 2, false, true], 'a business card carries role, ownership, group, branches and onboarding');
  eq(cafe.today, { orders: 0, sales: 0 }, 'today is empty for a business with no order today');
  const kitchen = mine.businesses.find((b) => b.id === bizC);
  eq(kitchen.today, { orders: 1, sales: 90 }, 'today counts the order placed now');
  const mgList = await as(MG, `select public.list_my_businesses()`);
  eq(mgList.businesses.map((b) => b.id), [bizA], 'a manager sees only the business they work in');
  eq([mgList.businesses[0].role, mgList.businesses[0].is_owner], ['manager', false], 'and their own role');
  ok(mgList.businesses[0].today !== null, 'a manager may see today figures');
  const wtList = await as(WT, `select public.list_my_businesses()`);
  eq(wtList.businesses[0].today, null, 'a waiter gets no sales figures');
  const mg2List = await as(MG2, `select public.list_my_businesses()`);
  eq(mg2List.businesses.length, 2, 'a manager of two brands sees both');
  eq(await as(ST, `select public.list_my_businesses()`), { businesses: [], groups: [] }, 'a person with no business gets empty lists');
  await throws(() => anon(`select public.list_my_businesses()`), 'anon cannot call it', 'permission denied');
  await q(`update public.business_members set is_active = false where business_id = $1 and user_id = $2`, [bizA, WT]);
  eq((await as(WT, `select public.list_my_businesses()`)).businesses, [], 'a deactivated member sees nothing');
  await q(`update public.business_members set is_active = true where business_id = $1 and user_id = $2`, [bizA, WT]);

  // =========================================================================
  section('Phase 5 brands: creating a group');
  await throws(() => as(O, `select public.create_brand_group('X', $1::uuid[])`, [[bizA]]), 'a one letter name is refused', '2 to 80');
  await throws(() => as(O, `select public.create_brand_group($1, $2::uuid[])`, ['x'.repeat(81), [bizA]]), 'a name over 80 characters is refused', '2 to 80');
  await throws(() => as(O, `select public.create_brand_group('Mixed', $1::uuid[])`, [[bizA, bizD]]), 'a business of someone else cannot be put in', 'Only the owner');
  await throws(() => as(MG, `select public.create_brand_group('Manager group', $1::uuid[])`, [[bizA]]), 'a manager cannot group the business they run', 'Only the owner');
  await throws(() => as(AD, `select public.create_brand_group('Admin group', $1::uuid[])`, [[bizA]]), 'an admin cannot either', 'Only the owner');
  await throws(() => asAnon(() => val(`select public.create_brand_group('Anon', '{}')`)), 'anon cannot call it', 'permission denied');
  await throws(() => as(O, `select count(*)::int from public.brand_groups`), 'the table cannot be read directly', 'permission denied');
  const g1 = await as(O, `select public.create_brand_group('  P5D Family  ', $1::uuid[])`, [[bizA, bizB, bizA]]);
  eq([g1.name, g1.brand_count], ['P5D Family', 2], 'a group is created, trimmed, with a repeated id counted once');
  eq(g1.business_ids.slice().sort(), [bizA, bizB].sort(), 'it holds the two businesses');
  eq(await val(`select group_id from public.businesses where id = $1`, [bizA]), g1.id, 'the business row points at the group');
  await throws(() => as(O, `select public.create_brand_group('p5d family', $1::uuid[])`, [[]]), 'a group name is unique per owner, ignoring case', 'already have a group');
  await throws(() => as(O, `select public.create_brand_group('Another', $1::uuid[])`, [[bizB]]), 'a business is in at most one group', 'already belongs to a group');
  eq(await val(`select count(*)::int from public.brand_groups where owner_id = $1`, [O]), 1, 'a refused create leaves no group behind');
  const empty = await as(O, `select public.create_brand_group('P5D Empty')`);
  eq([empty.brand_count, empty.business_ids], [0, []], 'a group can start empty');
  eq(await val(`select count(*)::int from public.staff_activity where action = 'brand_group.add' and business_id = $1`, [bizA]), 1, 'joining a group is written to the activity log');

  const after = await as(O, `select public.list_my_businesses()`);
  eq(after.groups.map((g) => g.name), ['P5D Empty', 'P5D Family'], 'the owner sees both groups, sorted by name');
  eq(after.businesses.find((b) => b.id === bizA).group_name, 'P5D Family', 'and the group name on each brand');
  eq(after.businesses.find((b) => b.id === bizC).group_id, null, 'a business outside a group has none');
  const mgAfter = await as(MG, `select public.list_my_businesses()`);
  eq([mgAfter.businesses[0].group_id, mgAfter.businesses[0].group_name, mgAfter.groups], [null, null, []], 'staff never see a group or its name');
  eq((await as(AD, `select public.list_my_businesses()`)).businesses[0].group_id, null, 'not even an admin');

  // =========================================================================
  section('Phase 5 brands: the group column is guarded');
  await throws(() => as(AD, `update public.businesses set group_id = null where id = $1`, [bizA]), 'an admin cannot detach a business directly', 'brand groups screen');
  await throws(() => as(O, `update public.businesses set group_id = $2 where id = $1`, [bizC, g1.id]), 'not even the owner can write the column directly', 'brand groups screen');
  await throws(() => as(O2, `insert into public.businesses (owner_id, slug, name_en, group_id) values ($1, 'p5d-sneaky', 'Sneaky', $2)`, [O2, g1.id]),
    'a new business cannot be created inside a group', 'brand groups screen');
  await as(AD, `update public.businesses set name_en = 'P5D Cafe Renamed' where id = $1`, [bizA]);
  eq(await val(`select name_en from public.businesses where id = $1`, [bizA]), 'P5D Cafe Renamed', 'an admin still edits other columns of the business');
  await as(AD, `update public.businesses set name_en = 'P5D Cafe' where id = $1`, [bizA]);
  eq(await val(`select group_id from public.businesses where id = $1`, [bizA]), g1.id, 'and the group stays');
  await svc(() => q(`update public.businesses set updated_at = now() where id = $1`, [bizA]));
  ok(true, 'updates that do not touch the group are never blocked');
  eq(await val(`select coalesce(current_setting('ez.group_change', true), '')`), '', 'the guard flag is not left on');

  // =========================================================================
  section('Phase 5 brands: renaming, adding and removing');
  await throws(() => as(MG, `select public.rename_brand_group($1, 'Hacked')`, [g1.id]), 'staff cannot rename a group', 'Brand group not found');
  await throws(() => as(O2, `select public.rename_brand_group($1, 'Hacked')`, [g1.id]), 'another owner cannot either', 'Brand group not found');
  await throws(() => as(O, `select public.rename_brand_group($1, 'p5d empty')`, [g1.id]), 'a rename cannot take another group name', 'already have a group');
  await throws(() => as(O, `select public.rename_brand_group($1, 'A')`, [g1.id]), 'a rename is checked for length', '2 to 80');
  eq((await as(O, `select public.rename_brand_group($1, 'P5D Group One')`, [g1.id])).name, 'P5D Group One', 'the owner renames a group');
  eq((await as(O, `select public.rename_brand_group($1, 'P5D GROUP ONE')`, [g1.id])).name, 'P5D GROUP ONE', 'a group may change only the case of its own name');
  await as(O, `select public.rename_brand_group($1, 'P5D Group One')`, [g1.id]);

  await throws(() => as(AD, `select public.add_business_to_group($1, $2)`, [g1.id, bizC]), 'an admin cannot add a business', 'Brand group not found');
  await throws(() => as(O, `select public.add_business_to_group($1, $2)`, [g1.id, bizD]), 'a business of someone else cannot be added', 'Only the owner');
  await throws(() => as(O, `select public.add_business_to_group(gen_random_uuid(), $1)`, [bizC]), 'an unknown group is refused', 'Brand group not found');
  await throws(() => as(O, `select public.add_business_to_group($1, $2)`, [empty.id, bizA]), 'a business already in a group is not moved silently', 'another group');
  const g1b = await as(O, `select public.add_business_to_group($1, $2)`, [g1.id, bizC]);
  eq(g1b.brand_count, 3, 'the owner adds a business');
  const g1c = await as(O, `select public.add_business_to_group($1, $2)`, [g1.id, bizC]);
  eq(g1c.brand_count, 3, 'adding it again changes nothing');
  eq(await val(`select count(*)::int from public.staff_activity where action = 'brand_group.add' and business_id = $1`, [bizC]), 1, 'and logs once');

  await throws(() => as(AD, `select public.remove_business_from_group($1)`, [bizC]), 'an admin cannot remove a business', 'Only the owner');
  await throws(() => as(MG, `select public.remove_business_from_group($1)`, [bizC]), 'a manager cannot', 'Only the owner');
  await throws(() => as(O2, `select public.remove_business_from_group($1)`, [bizC]), 'another owner cannot', 'Only the owner');
  await as(O, `select public.remove_business_from_group($1)`, [bizC]);
  eq(await val(`select group_id from public.businesses where id = $1`, [bizC]), null, 'the owner removes a business');
  await as(O, `select public.remove_business_from_group($1)`, [bizC]);
  ok(true, 'removing a business that is in no group does nothing');
  eq(await val(`select count(*)::int from public.staff_activity where action = 'brand_group.remove' and business_id = $1`, [bizC]), 1, 'and only the real removal is logged');

  // =========================================================================
  section('Phase 5 brands: the other owner');
  const g2 = await as(O2, `select public.create_brand_group('P5D Other Group', $1::uuid[])`, [[bizD, bizE]]);
  eq(g2.brand_count, 2, 'another owner has a group of their own');
  eq((await as(O, `select public.list_my_businesses()`)).groups.length, 2, 'it does not show up for the first owner');
  await throws(() => as(O, `select public.get_group_overview($1, $2, $3)`, [g2.id, from, to]), 'the first owner cannot read it', 'Brand group not found');
  await throws(() => as(O, `select public.get_group_trend($1, $2, $3)`, [g2.id, from, to]), 'nor its trend', 'Brand group not found');
  await throws(() => as(O, `select public.get_group_best_items($1, $2, $3, 5)`, [g2.id, from, to]), 'nor its best dishes', 'Brand group not found');
  await throws(() => as(O, `select public.delete_brand_group($1)`, [g2.id]), 'nor delete it', 'Brand group not found');
  await throws(() => as(O, `select public.add_business_to_group($1, $2)`, [g2.id, bizC]), 'nor add to it', 'Brand group not found');
  for (const [uid, who] of [[MG, 'a manager'], [AD, 'an admin'], [WT, 'a waiter'], [MG2, 'a manager of two brands'], [ST, 'a stranger']]) {
    await throws(() => as(uid, `select public.get_group_overview($1, $2, $3)`, [g1.id, from, to]), `${who} cannot read the combined view`, 'Brand group not found');
    await throws(() => as(uid, `select public.get_group_trend($1, $2, $3)`, [g1.id, from, to]), `${who} cannot read the trend`, 'Brand group not found');
    await throws(() => as(uid, `select public.get_group_best_items($1, $2, $3, 5)`, [g1.id, from, to]), `${who} cannot read the best dishes`, 'Brand group not found');
    await throws(() => as(uid, `select public.delete_brand_group($1)`, [g1.id]), `${who} cannot delete the group`, 'Brand group not found');
  }
  await throws(() => asAnon(() => val(`select public.get_group_overview($1)`, [g1.id])), 'anon cannot read the combined view', 'permission denied');
  await throws(() => as(O, `select public._is_business_owner($1)`, [bizA]), 'internal helpers are not callable', 'permission denied');
  await throws(() => as(O, `select public._brand_totals($1::uuid[], now() - interval '1 day', now())`, [[brD1]]), 'and cannot be used to read another business', 'permission denied');
  eq((await as(O2, `select public.list_my_businesses()`)).groups.map((g) => g.name), ['P5D Other Group'], 'each owner sees only their own groups');

  // =========================================================================
  section('Phase 5 brands: the combined overview');
  const ov = await as(O, `select public.get_group_overview($1, $2, $3)`, [g1.id, from, to]);
  eq(ov.brand_count, 2, 'two brands are in the group');
  eq(ov.brands.map((b) => b.name_en), ['P5D Cafe', 'P5D Bakery'], 'brands are ranked by sales');
  const brandCafe = ov.brands.find((b) => b.business_id === bizA);
  const brandBakery = ov.brands.find((b) => b.business_id === bizB);
  eq([brandCafe.totals.orders, brandCafe.totals.sales], [3, 1370], 'cafe: orders and sales, cancelled and old orders left out');
  eq([brandBakery.totals.orders, brandBakery.totals.sales], [2, 800], 'bakery: a payment that is still pending does not count');
  eq([ov.totals.orders, ov.totals.sales], [5, 2170], 'group: orders and sales are the sum of the brands');
  eq([ov.totals.gross, ov.totals.net, ov.totals.discounts, ov.totals.tax], [2130, 2100, 30, 70], 'group: gross, net, discounts and tax');
  eq([ov.totals.cancelled, ov.totals.cancelled_value], [1, 900], 'group: cancelled orders are listed on their own');
  eq(ov.totals.average_order, 434, 'group: the average is over all orders, not an average of averages');
  eq(brandCafe.totals.unique_customers, 2, 'cafe: unique customers');
  eq(brandBakery.totals.unique_customers, 1, 'bakery: unique customers');
  eq(ov.totals.unique_customers, 2, 'group: a customer who ordered in both brands counts once');
  eq([ov.previous.orders, ov.previous.sales], [1, 1000], 'the period before is returned for comparison');
  eq([brandCafe.previous.orders, brandBakery.previous.orders], [1, 0], 'and per brand');
  eq([brandCafe.share_pct, brandBakery.share_pct], [63.1, 36.9], 'each brand has its share of the sales');
  eq(Math.round((brandCafe.share_pct + brandBakery.share_pct) * 10) / 10, 100, 'shares add up');
  eq(ov.branches.map((b) => b.name_en), ['Bakery Main', 'Cafe Main', 'Cafe Second'], 'branches are listed across brands, best first');
  eq(ov.branches.map((b) => b.totals.sales), [800, 770, 600], 'branch sales');
  eq(ov.branches.reduce((s, b) => s + b.totals.sales, 0), ov.totals.sales, 'branch sales add up to the group');
  eq(ov.branches.reduce((s, b) => s + b.totals.orders, 0), ov.totals.orders, 'branch orders add up to the group');
  ok(!ov.branches.some((b) => b.business_id === bizD), 'no branch of another owner is ever in the view');
  eq(ov.mixed_currency, false, 'one currency, no warning');
  eq(ov.currencies, ['BDT'], 'the currency is listed');

  // The numbers must be the ones the Reports screen of each brand shows.
  const keys = ['orders', 'sales', 'subtotal', 'discounts', 'service_charge', 'tax', 'delivery', 'average_order', 'cancelled', 'cancelled_value', 'refunded'];
  const pick = (t) => Object.fromEntries(keys.map((k) => [k, t[k]]));
  const repA = await as(O, `select public.get_report_overview($1, null, $2, $3)`, [bizA, ov.from, ov.to]);
  const repB = await as(O, `select public.get_report_overview($1, null, $2, $3)`, [bizB, ov.from, ov.to]);
  eq(pick(brandCafe.totals), pick(repA.totals), 'cafe totals equal its own Reports screen');
  eq(pick(brandBakery.totals), pick(repB.totals), 'bakery totals equal its own Reports screen');
  eq(pick(brandCafe.previous), pick(repA.previous), 'cafe previous period equals its own Reports screen');
  eq(pick(brandBakery.previous), pick(repB.previous), 'bakery previous period equals its own Reports screen');
  eq(ov.totals.sales, repA.totals.sales + repB.totals.sales, 'group sales are the sum of the two Reports screens');

  // Period handling
  const ovDefault = await as(O, `select public.get_group_overview($1)`, [g1.id]);
  eq(Math.round((new Date(ovDefault.to) - new Date(ovDefault.from)) / 86400e3), 30, 'the default period is 30 days');
  const ovLong = await as(O, `select public.get_group_overview($1, now() - interval '900 days', now())`, [g1.id]);
  eq(Math.round((new Date(ovLong.to) - new Date(ovLong.from)) / 86400e3), 400, 'a period is capped at 400 days');
  await throws(() => as(O, `select public.get_group_overview($1, now(), now() - interval '1 day')`, [g1.id]), 'a period that ends before it starts is refused', 'must end after');
  const ovNarrow = await as(O, `select public.get_group_overview($1, now() - interval '4 days', now() + interval '1 hour')`, [g1.id]);
  eq([ovNarrow.totals.orders, ovNarrow.totals.sales], [3, 1800], 'a narrow period only counts its own days');

  // Mixed currency is flagged, not silently added up.
  await q(`update public.businesses set currency = 'USD' where id = $1`, [bizB]);
  const ovMixed = await as(O, `select public.get_group_overview($1, $2, $3)`, [g1.id, from, to]);
  eq([ovMixed.mixed_currency, ovMixed.currencies.slice().sort()], [true, ['BDT', 'USD']], 'two currencies raise the mixed currency flag');
  await q(`update public.businesses set currency = 'BDT' where id = $1`, [bizB]);

  // A brand the owner no longer owns drops out of the view.
  await q(`update public.business_members set is_active = false where business_id = $1 and user_id = $2`, [bizB, O]);
  const ovLost = await as(O, `select public.get_group_overview($1, $2, $3)`, [g1.id, from, to]);
  eq([ovLost.brand_count, ovLost.totals.sales], [1, 1370], 'a brand the owner lost access to is left out');
  eq((await as(O, `select public.list_my_businesses()`)).groups.find((g) => g.id === g1.id).business_ids, [bizA], 'and out of the group list');
  await q(`update public.business_members set is_active = true where business_id = $1 and user_id = $2`, [bizB, O]);

  // An empty group and a group of one brand work too.
  const ovEmpty = await as(O, `select public.get_group_overview($1, $2, $3)`, [empty.id, from, to]);
  eq([ovEmpty.brand_count, ovEmpty.totals.orders, ovEmpty.totals.sales, ovEmpty.brands, ovEmpty.branches], [0, 0, 0, [], []], 'an empty group has an empty view');
  await as(O, `select public.add_business_to_group($1, $2)`, [empty.id, bizC]);
  const ovOne = await as(O, `select public.get_group_overview($1, $2, $3)`, [empty.id, from, to]);
  eq([ovOne.brand_count, ovOne.totals.orders, ovOne.totals.sales, ovOne.brands[0].share_pct], [1, 1, 90, 100], 'a group of one brand shows that brand with all of the share');
  await as(O, `select public.remove_business_from_group($1)`, [bizC]);

  // =========================================================================
  section('Phase 5 brands: trend');
  const tr = await as(O, `select public.get_group_trend($1, $2, $3)`, [g1.id, from, to]);
  eq(tr.brands.map((b) => b.name_en), ['P5D Bakery', 'P5D Cafe'], 'one series per brand');
  const serCafe = tr.brands.find((b) => b.business_id === bizA).series;
  const serBakery = tr.brands.find((b) => b.business_id === bizB).series;
  ok(serCafe.length >= 30 && serCafe.length <= 32, 'a day for every day of the period, with empty days included');
  eq(serCafe.reduce((s, d) => s + d.sales, 0), 1370, 'cafe: the series adds up to the brand sales');
  eq(serBakery.reduce((s, d) => s + d.sales, 0), 800, 'bakery: the series adds up to the brand sales');
  eq(serCafe.reduce((s, d) => s + d.orders, 0), 3, 'cafe: the series adds up to the brand orders');
  eq(tr.total.reduce((s, d) => s + d.sales, 0), 2170, 'the total line adds up to the group sales');
  const dhakaDay = await val(`select ($1::timestamptz at time zone 'Asia/Dhaka')::date::text`, [T]);
  const nyDay = await val(`select ($1::timestamptz at time zone 'America/New_York')::date::text`, [T]);
  ok(dhakaDay !== nyDay, 'the test instant falls on different days in the two time zones');
  eq(serCafe.find((d) => d.date === dhakaDay).sales >= 500, true, 'the cafe order is on its Dhaka day');
  eq(serBakery.find((d) => d.date === nyDay).sales, 700, 'the bakery order is on its New York day');
  eq(serBakery.find((d) => d.date === dhakaDay)?.sales ?? 0, 0, 'and not on the Dhaka day');
  eq(tr.total.map((d) => d.date), [...new Set(tr.total.map((d) => d.date))].sort(), 'the total line is sorted by day with each day once');
  const trEmpty = await as(O, `select public.get_group_trend($1, $2, $3)`, [empty.id, from, to]);
  eq([trEmpty.brands, trEmpty.total], [[], []], 'an empty group has an empty trend');
  await throws(() => as(O, `select public.get_group_trend($1, now(), now() - interval '1 day')`, [g1.id]), 'a bad period is refused', 'must end after');

  // =========================================================================
  section('Phase 5 brands: best dishes');
  const best = await as(O, `select public.get_group_best_items($1, $2, $3, 10)`, [g1.id, from, to]);
  eq(best.top_by_quantity.map((x) => [x.name_en, x.quantity]), [['Croissant', 6], ['Latte', 5], ['Burger', 2]], 'by quantity, voided lines left out');
  eq(best.top_by_revenue.map((x) => [x.name_en, x.revenue]), [['Burger', 850], ['Croissant', 780], ['Latte', 500]], 'by revenue');
  eq(best.top_by_quantity[0].brand_name, 'P5D Bakery', 'each dish says which brand sold it');
  eq(best.top_by_revenue[0].business_id, bizA, 'and carries the business id');
  const best1 = await as(O, `select public.get_group_best_items($1, $2, $3, 1)`, [g1.id, from, to]);
  eq([best1.top_by_quantity.length, best1.top_by_revenue.length], [1, 1], 'the limit applies to both lists');
  const bestMany = await as(O, `select public.get_group_best_items($1, $2, $3, 9999)`, [g1.id, from, to]);
  eq(bestMany.top_by_quantity.length, 3, 'a large limit is capped and returns what exists');
  const bestLow = await as(O, `select public.get_group_best_items($1, $2, $3, 0)`, [g1.id, from, to]);
  eq(bestLow.top_by_quantity.length, 1, 'a limit below one becomes one');
  const bestEmpty = await as(O, `select public.get_group_best_items($1, $2, $3)`, [empty.id, from, to]);
  eq([bestEmpty.top_by_quantity, bestEmpty.top_by_revenue], [[], []], 'an empty group has no dishes');
  const repItems = await as(O, `select public.get_report_items($1, null, $2, $3, 15)`, [bizA, ov.from, ov.to]);
  eq(repItems.top_by_revenue.find((x) => x.name_en === 'Burger').revenue, best.top_by_revenue.find((x) => x.name_en === 'Burger').revenue,
    'a dish revenue equals the Reports screen of its brand');

  // =========================================================================
  section('Phase 5 brands: deleting a group');
  await throws(() => as(AD, `select public.delete_brand_group($1)`, [g1.id]), 'an admin cannot delete a group', 'Brand group not found');
  await as(O, `select public.delete_brand_group($1)`, [g1.id]);
  eq(await val(`select count(*)::int from public.businesses where id = any ($1::uuid[]) and group_id is not null`, [[bizA, bizB, bizC]]), 0, 'deleting a group detaches its businesses');
  eq(await val(`select count(*)::int from public.businesses where id = any ($1::uuid[])`, [[bizA, bizB, bizC]]), 3, 'and never deletes one');
  eq(await val(`select count(*)::int from public.orders where business_id = any ($1::uuid[])`, [[bizA, bizB, bizC]]), 9, 'orders are untouched');
  eq(await val(`select count(*)::int from public.branches where business_id = any ($1::uuid[])`, [[bizA, bizB, bizC]]), 4, 'branches are untouched');
  eq(await val(`select count(*)::int from public.business_members where business_id = $1`, [bizA]), 5, 'staff are untouched');
  eq(await val(`select count(*)::int from public.brand_groups where id = $1`, [g1.id]), 0, 'the group is gone');
  eq(await val(`select count(*)::int from public.staff_activity where action = 'brand_group.remove' and business_id = $1`, [bizA]), 1, 'leaving is logged for each brand');
  await throws(() => as(O, `select public.get_group_overview($1, $2, $3)`, [g1.id, from, to]), 'a deleted group answers like an unknown one', 'Brand group not found');
  eq((await as(O, `select public.list_my_businesses()`)).businesses.every((b) => b.group_id === null), true, 'every brand is on its own again');
  eq(await val(`select count(*)::int from public.brand_groups where id = $1`, [g2.id]), 1, 'the other owner group is untouched');
  eq(await val(`select count(*)::int from public.businesses where group_id = $1`, [g2.id]), 2, 'and its businesses too');

  // The limits
  for (let i = 0; i < 19; i += 1) await as(O, `select public.create_brand_group($1)`, [`P5D Limit ${i}`]);
  eq(await val(`select count(*)::int from public.brand_groups where owner_id = $1`, [O]), 20, 'an owner can have 20 groups');
  await throws(() => as(O, `select public.create_brand_group('P5D Limit over')`), 'the 21st is refused', 'up to 20');

  // Deleting a user group row directly (an operator) detaches without the guard getting in the way.
  await svc(() => q(`delete from public.brand_groups where id = $1`, [g2.id]));
  eq(await val(`select count(*)::int from public.businesses where group_id is not null and id = any ($1::uuid[])`, [[bizD, bizE]]), 0, 'an operator deleting a group row detaches its businesses');

  // Phase 1 behaviour for a person with one business is unchanged.
  eq((await as(O2, `select public.list_my_businesses()`)).businesses.length, 2, 'a person with businesses and no group still lists them');
  eq(await as(O2, `select count(*)::int from public.businesses`), 2, 'and still reads them directly');
}
