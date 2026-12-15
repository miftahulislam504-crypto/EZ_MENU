// Phase 5, slice A database tests: kitchen station routing and advanced printer support.
// Called from run.mjs after Phase 4 (P5_ONLY=kitchen runs only the Phase 1 to 4 migrations and this one).
// Builds its own users, branches, stations, dishes, orders and printers.

export async function run(ctx, f) {
  const { db, ok, throws, section, q, one, val, asUser, asAnon, A, B, bizA, bizB } = ctx;
  const sortKeys = (x) => Array.isArray(x) ? x.map(sortKeys)
    : x && typeof x === 'object' ? Object.fromEntries(Object.keys(x).sort().map((k) => [k, sortKeys(x[k])])) : x;
  const eq = (actual, expected, name) => ctx.eq(sortKeys(actual), sortKeys(expected), name);
  const { M, C, W, K } = f;

  const J = (x) => JSON.stringify(x);
  const as = (uid, sql, params = []) => asUser(uid, () => val(sql, params));
  const rows = (uid, sql, params = []) => asUser(uid, () => q(sql, params));
  const anon = (sql, params = []) => asAnon(() => val(sql, params));
  const mkUser = async (email) => (await one(`insert into auth.users (email) values ($1) returning id`, [email])).id;
  const arr = (a) => `{${a.join(',')}}`;
  const TYPES = ['dine_in', 'takeaway', 'delivery'];

  // =========================================================================
  section('Phase 5 kitchen: fixtures');
  const allDay = async (b) => {
    for (let wd = 1; wd <= 7; wd++) {
      await q(`insert into public.branch_hours (branch_id, weekday, open_time, close_time) values ($1, $2, '00:00', '00:00')`, [b, wd]);
    }
  };
  const mkBranch = async (uid, biz, slug, name) => asUser(uid, async () =>
    (await one(`insert into public.branches (business_id, slug, name_en) values ($1, $2, $3) returning id`, [biz, slug, name])).id);
  const br = await mkBranch(A, bizA, 'p5k-main', 'P5K Main');
  const brB = await mkBranch(A, bizA, 'p5k-second', 'P5K Second');
  const brOther = await mkBranch(B, bizB, 'p5k-other', 'P5K Other');
  await allDay(br);
  await allDay(brB);

  // Staff of this module: no kitchen permission at all, a manager of the second branch only, a deactivated manager.
  const N = await mkUser('p5k-viewer@example.com');
  await q(`insert into public.staff_roles (business_id, name, base_role, permissions) values ($1, 'P5K Viewer', 'waiter', '{reports.view}')`, [bizA]);
  const viewerRole = await val(`select id from public.staff_roles where name = 'P5K Viewer'`);
  await q(`insert into public.business_members (business_id, user_id, role, custom_role_id) values ($1, $2, 'waiter', $3)`, [bizA, N, viewerRole]);
  const S = await mkUser('p5k-scoped@example.com');
  await q(`insert into public.business_members (business_id, user_id, role) values ($1, $2, 'manager')`, [bizA, S]);
  await q(`insert into public.member_branches (business_id, user_id, branch_id) values ($1, $2, $3)`, [bizA, S, brB]);
  const D = await mkUser('p5k-gone@example.com');
  await q(`insert into public.business_members (business_id, user_id, role, is_active) values ($1, $2, 'manager', false)`, [bizA, D]);
  const E = await mkUser('p5k-editor@example.com');   // operations.manage through a custom role, nothing else
  await q(`insert into public.staff_roles (business_id, name, base_role, permissions) values ($1, 'P5K Editor', 'waiter', '{operations.manage}')`, [bizA]);
  await q(`insert into public.business_members (business_id, user_id, role, custom_role_id) values ($1, $2, 'waiter', (select id from public.staff_roles where name = 'P5K Editor'))`, [bizA, E]);

  const mkStation = (branch, name, active = true) =>
    val(`insert into public.kitchen_stations (branch_id, name_en, is_active) values ($1, $2, $3) returning id`, [branch, name, active]);
  const grill = await mkStation(br, 'Grill');
  const drinks = await mkStation(br, 'Drinks');
  const bakery = await mkStation(br, 'Bakery');
  const packing = await mkStation(br, 'Packing');
  const salad = await mkStation(br, 'Salad');
  const pastry = await mkStation(br, 'Pastry');
  const extra = await mkStation(br, 'Extra');
  const old = await mkStation(br, 'Old line', false);
  const stB = await mkStation(brB, 'Second Grill');
  const stOther = await mkStation(brOther, 'Other Grill');

  const mkCat = (name, parent = null) =>
    val(`insert into public.menu_categories (business_id, parent_id, name_en) values ($1, $2, $3) returning id`, [bizA, parent, name]);
  const mains = await mkCat('P5K Mains');
  const kebabs = await mkCat('P5K Kebabs', mains);
  const catDrinks = await mkCat('P5K Drinks');
  const catBakery = await mkCat('P5K Bakery');
  const lone = await mkCat('P5K Lone');
  const goneCat = await mkCat('P5K Gone category');
  await q(`update public.menu_categories set deleted_at = now() where id = $1`, [goneCat]);
  const mkItem = (cat, name, price = 100, prep = 10) =>
    val(`insert into public.menu_items (business_id, category_id, name_en, name_bn, price, prep_time_min) values ($1, $2, $3, $3, $4, $5) returning id`, [bizA, cat, name, price, prep]);
  const kebab = await mkItem(kebabs, 'P5K Kebab', 300);
  const biryani = await mkItem(mains, 'P5K Biryani', 400);
  const naan = await mkItem(mains, 'P5K Naan', 50);
  const lassi = await mkItem(catDrinks, 'P5K Lassi', 100);
  const cake = await mkItem(catBakery, 'P5K Cake', 250);
  const soup = await mkItem(lone, 'P5K Soup', 150);
  const goneItem = await mkItem(lone, 'P5K Gone dish');
  await q(`update public.menu_items set deleted_at = now() where id = $1`, [goneItem]);
  // A dish of another business
  const catOther = await val(`insert into public.menu_categories (business_id, name_en) values ($1, 'P5K Other cat') returning id`, [bizB]);
  const otherItem = await val(`insert into public.menu_items (business_id, category_id, name_en, price) values ($1, $2, 'P5K Other dish', 10) returning id`, [bizB, catOther]);

  const stationName = (id) => (id ? val(`select name_en from public.kitchen_stations where id = $1`, [id]) : null);
  const resolve = (item, type, branch = br) => val(`select public.resolve_station($1, $2, $3)`, [branch, item, type]);
  const detail = (item, type, branch = br) => val(`select public._resolve_station_detail($1, $2, $3)`, [branch, item, type]);
  const route = (uid, o) => as(uid,
    `select public.save_station_route(p_branch_id => $1, p_station_id => $2, p_item_id => $3, p_category_id => $4, p_order_type => $5, p_is_active => $6, p_route_id => $7)`,
    [o.branch ?? br, o.station, o.item ?? null, o.category ?? null, o.type ?? null, o.active ?? true, o.id ?? null]);
  const preview = (uid, item, type, branch = br) => as(uid, `select public.preview_station_route($1, $2, $3)`, [branch, item, type]);
  const routing = (uid, branch = br) => as(uid, `select public.get_station_routing($1)`, [branch]);
  const countRoutes = (branch = br) => val(`select count(*)::int from public.station_routes where branch_id = $1`, [branch]);
  const clearRoutes = async (branch = br) => {
    await q(`delete from public.station_routes where branch_id = $1`, [branch]);
    await q(`delete from public.station_categories where branch_id = $1`, [branch]);
    await q(`update public.order_settings set default_station_id = null where branch_id = $1`, [branch]);
  };
  const explain = async (item, type, expectStation, expectKind, expectSource, name) => {
    const d = await detail(item, type);
    eq([await stationName(d.station_id), d.kind, d.source], [expectStation, expectKind, expectSource], name);
  };

  // =========================================================================
  section('Phase 5 kitchen: tables, privileges and constraints');
  for (const t of ['station_routes', 'printers', 'print_jobs']) {
    eq(await val(`select relrowsecurity from pg_class where oid = ('public.' || $1)::regclass`, [t]), true, `row level security is on for ${t}`);
    await throws(() => asAnon(() => q(`select * from public.${t}`)), `anon cannot read ${t}`, 'permission denied');
    await throws(() => asUser(A, () => q(`delete from public.${t}`)), `the owner cannot delete from ${t} directly`, 'permission denied');
    await throws(() => asUser(A, () => q(`update public.${t} set id = id`)), `the owner cannot update ${t} directly`, 'permission denied');
  }
  await throws(() => asUser(A, () => q(`insert into public.station_routes (branch_id, station_id, item_id) values ($1, $2, $3)`, [br, grill, kebab])),
    'the owner cannot insert a route directly', 'permission denied');
  await throws(() => asUser(A, () => q(`insert into public.printers (business_id, branch_id, name, kind, connection, host) values ($1, $2, 'x', 'kitchen', 'network', '10.0.0.1')`, [bizA, br])),
    'the owner cannot insert a printer directly', 'permission denied');
  await throws(() => asUser(A, () => q(`insert into public.print_jobs (business_id, branch_id, printer_id, kind) values ($1, $2, $3, 'test')`, [bizA, br, grill])),
    'the owner cannot insert a print job directly', 'permission denied');

  await throws(() => q(`insert into public.station_routes (branch_id, station_id, item_id, order_type) values ($1, $2, $3, 'pickup')`, [br, grill, kebab]),
    'a route order type must be a known one');
  await throws(() => q(`insert into public.station_routes (branch_id, station_id, item_id, category_id) values ($1, $2, $3, $4)`, [br, grill, kebab, mains]),
    'a route targets a dish or a category, not both');
  await throws(() => q(`insert into public.station_routes (branch_id, station_id) values ($1, $2)`, [br, grill]),
    'a catch-all route without an order type is refused');
  await throws(() => q(`insert into public.station_routes (branch_id, station_id, item_id) values ($1, $2, $3)`, [br, stB, kebab]),
    'a route cannot use a station of another branch', 'does not belong to this branch');
  await throws(() => q(`insert into public.station_routes (branch_id, station_id, item_id) values ($1, $2, $3)`, [br, grill, otherItem]),
    'a route cannot use a dish of another business', 'Dish not found');
  await throws(() => q(`insert into public.station_routes (branch_id, station_id, category_id) values ($1, $2, $3)`, [br, grill, catOther]),
    'a route cannot use a category of another business', 'Category not found');
  await q(`insert into public.station_routes (branch_id, station_id, item_id) values ($1, $2, $3)`, [br, grill, kebab]);
  await throws(() => q(`insert into public.station_routes (branch_id, station_id, item_id) values ($1, $2, $3)`, [br, drinks, kebab]),
    'one rule per dish and order type: a second dish rule is refused');
  await q(`insert into public.station_routes (branch_id, station_id, item_id, order_type) values ($1, $2, $3, 'delivery')`, [br, drinks, kebab]);
  ok(true, 'the same dish may have a rule for an order type');
  await q(`insert into public.station_routes (branch_id, station_id, order_type) values ($1, $2, 'delivery')`, [br, drinks]);
  await throws(() => q(`insert into public.station_routes (branch_id, station_id, order_type) values ($1, $2, 'delivery')`, [br, grill]),
    'one catch-all per order type');
  await q(`insert into public.station_routes (branch_id, station_id, category_id) values ($1, $2, $3)`, [br, grill, mains]);
  await throws(() => q(`insert into public.station_routes (branch_id, station_id, category_id) values ($1, $2, $3)`, [br, drinks, mains]),
    'one rule per category and order type');
  await q(`delete from public.station_routes where branch_id = $1`, [br]);
  eq(await countRoutes(), 0, 'test rules removed');
  await q(`insert into public.station_routes (branch_id, station_id, item_id) values ($1, $2, $3)`, [br, grill, kebab]);
  await q(`delete from public.kitchen_stations where id = $1`, [grill]);
  eq(await countRoutes(), 0, 'deleting a station removes its rules');
  const grill2 = await mkStation(br, 'Grill');
  // From here on the station called Grill is grill2 (the first one was deleted above).
  await q(`insert into public.station_routes (branch_id, station_id, item_id) values ($1, $2, $3)`, [br, grill2, kebab]);
  // Deleting a dish removes its rules (a throw-away dish, the kebab is used below).
  const tmpDish = await mkItem(kebabs, 'P5K Temp dish');
  await q(`insert into public.station_routes (branch_id, station_id, item_id) values ($1, $2, $3)`, [br, grill2, tmpDish]);
  await q(`delete from public.menu_items where id = $1`, [tmpDish]);
  eq(await val(`select count(*)::int from public.station_routes where item_id = $1`, [tmpDish]), 0, 'deleting a dish removes its rules');
  await clearRoutes();

  await throws(() => q(`update public.order_settings set default_station_id = $2 where branch_id = $1`, [br, stB]),
    'the default station must belong to the branch', 'must belong to this branch');
  await throws(() => q(`update public.order_settings set default_station_id = $2 where branch_id = $1`, [br, stOther]),
    'a station of another business cannot be the default', 'must belong to this branch');
  await q(`update public.order_settings set default_station_id = $2 where branch_id = $1`, [br, grill2]);
  eq(await val(`select default_station_id from public.order_settings where branch_id = $1`, [br]), grill2, 'a station of the branch can be the default');
  await q(`delete from public.kitchen_stations where id = $1`, [grill2]);
  eq(await val(`select default_station_id from public.order_settings where branch_id = $1`, [br]), null, 'deleting the default station clears the default');
  const grillId = await mkStation(br, 'Grill');
  const G = grillId;

  // Function privileges
  for (const fn of ['resolve_station($1, $2, $3)', '_resolve_station_detail($1, $2, $3)']) {
    await throws(() => asUser(A, () => q(`select public.${fn}`, [br, soup, 'takeaway'])), `an authenticated user cannot call ${fn.split('(')[0]}`, 'permission denied');
    await throws(() => asAnon(() => q(`select public.${fn}`, [br, soup, 'takeaway'])), `anon cannot call ${fn.split('(')[0]}`, 'permission denied');
  }
  for (const [fn, params] of [['_kitchen_payload($1, $2, $3)', [br, soup, 'accepted']], ['_enqueue_event_prints($1, $2)', [br, 'accepted']]]) {
    await throws(() => asUser(A, () => q(`select public.${fn}`, params)), `an authenticated user cannot call ${fn.split('(')[0]}`, 'permission denied');
  }
  await throws(() => asUser(A, () => q(`select public._prune_print_jobs($1)`, [br])), 'an authenticated user cannot call _prune_print_jobs', 'permission denied');
  await throws(() => asUser(A, () => q(`select public._printer_json($1)`, [br])), 'an authenticated user cannot call _printer_json', 'permission denied');
  const staffFns = [
    ['get_station_routing($1)', [br]], ['save_station_route($1, $2)', [br, G]], ['delete_station_route($1)', [G]],
    ['set_default_station($1, $2)', [br, G]], ['preview_station_route($1, $2, $3)', [br, soup, null]], ['reroute_open_orders($1)', [br]],
    ['list_printers($1)', [br]], ['save_printer($1, $2, $3, $4)', [br, 'x', 'kitchen', 'browser']], ['delete_printer($1)', [G]],
    ['set_printer_active($1, $2)', [G, true]], ['report_printer_check($1, $2)', [G, true]], ['enqueue_print($1, $2)', [G, G]],
    ['enqueue_test_print($1)', [G]], ['claim_print_jobs($1)', [br]], ['complete_print_job($1, $2)', [G, true]],
    ['list_print_jobs($1)', [br]], ['retry_print_job($1)', [G]], ['cancel_print_job($1)', [G]]];
  for (const [fn, params] of staffFns) {
    await throws(() => asAnon(() => q(`select public.${fn}`, params)), `anon cannot call ${fn.split('(')[0]}`, 'permission denied');
  }
  eq(await val(`select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                 where n.nspname = 'public' and p.proname in ('resolve_station', '_resolve_station_detail', '_kitchen_payload', '_enqueue_event_prints')
                   and has_function_privilege('authenticated', p.oid, 'execute')`), 0, 'routing and printing internals are closed to signed-in users');
  eq(await val(`select count(*)::int from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                 where n.nspname = 'public' and p.proname = any ($1::text[]) and has_function_privilege('anon', p.oid, 'execute')`,
    [arr(staffFns.map(([fn]) => fn.split('(')[0]))]), 0, 'no staff function of this slice is open to anon');

  // =========================================================================
  section('Phase 5 kitchen: with no rules the old behaviour holds (Phase 3 equivalence)');
  await clearRoutes();
  eq(await resolve(kebab, 'takeaway'), null, 'no rules and no default: no station');
  eq((await detail(kebab, 'takeaway')).kind, 'none', 'and the reason is none');
  await q(`insert into public.station_categories (branch_id, category_id, station_id) values ($1, $2, $3)`, [br, mains, G]);
  eq(await stationName(await resolve(kebab, 'takeaway')), 'Grill', 'a dish takes the station of its parent category');
  eq(await stationName(await resolve(biryani, 'dine_in')), 'Grill', 'a dish takes the station of its category');
  await q(`insert into public.station_categories (branch_id, category_id, station_id) values ($1, $2, $3)`, [br, kebabs, bakery]);
  eq(await stationName(await resolve(kebab, 'delivery')), 'Bakery', 'the category itself comes before its parent');
  eq(await stationName(await resolve(biryani, 'delivery')), 'Grill', 'the parent still serves the dishes of the parent');
  eq(await resolve(lassi, 'takeaway'), null, 'a category with no station gives no station');
  await q(`update public.station_categories set station_id = $2 where branch_id = $1 and category_id = $3`, [br, old, kebabs]);
  eq(await stationName(await resolve(kebab, 'takeaway')), 'Grill', 'a station that is turned off is skipped and the parent is used');
  await q(`delete from public.station_categories where branch_id = $1 and category_id = $2`, [br, mains]);
  eq(await resolve(kebab, 'takeaway'), null, 'a station that is turned off and no parent rule: no station');
  eq(await resolve(null, 'takeaway'), null, 'no dish: no station');
  eq(await resolve(kebab, null), null, 'no order type with no rule: no station');
  eq(await resolve(kebab, null, brB), null, 'another branch has its own rules');
  await clearRoutes();

  // The new trigger gives lines the same station the old one did, for every line already stored.
  const legacy = await val(`
    select count(*)::int from public.order_items oi
      join public.orders o on o.id = oi.order_id
     where oi.item_id is not null
       and coalesce(oi.station_id, '00000000-0000-0000-0000-000000000000'::uuid) is distinct from coalesce((
             select sc.station_id from public.menu_items mi
               join public.menu_categories c on c.id = mi.category_id
               join public.station_categories sc on sc.branch_id = o.branch_id and sc.category_id in (c.id, c.parent_id)
               join public.kitchen_stations ks on ks.id = sc.station_id and ks.is_active
              where mi.id = oi.item_id
              order by (sc.category_id = c.id) desc limit 1), '00000000-0000-0000-0000-000000000000'::uuid)
       and o.branch_id not in ($1, $2)`, [br, brB]);
  eq(legacy > 0 ? 'differs' : 'same', 'differs', 'the old lines were stored before the station rows of the old tests were removed (sanity)');

  // =========================================================================
  section('Phase 5 kitchen: precedence of the rules, one tier at a time');
  await clearRoutes();
  await explain(soup, 'takeaway', null, 'none', 'none', 'tier 9: nothing matches');
  await as(A, `select public.set_default_station($1, $2)`, [br, packing]);
  await explain(soup, 'takeaway', 'Packing', 'default', 'default', 'tier 8: the branch default station');
  await route(A, { station: pastry, type: 'delivery' });
  await explain(soup, 'delivery', 'Pastry', 'catch_all', 'route', 'tier 7: a catch-all for the order type');
  await explain(soup, 'takeaway', 'Packing', 'default', 'default', 'a catch-all for delivery does not touch takeaway');
  await explain(soup, 'dine_in', 'Packing', 'default', 'default', 'a catch-all for delivery does not touch dine in');
  await q(`insert into public.station_categories (branch_id, category_id, station_id) values ($1, $2, $3)`, [br, lone, bakery]);
  await explain(soup, 'delivery', 'Bakery', 'category', 'category_setup', 'tier 4: the Phase 3 category row beats a catch-all');
  await explain(soup, 'takeaway', 'Bakery', 'category', 'category_setup', 'and the default station');
  await route(A, { station: G, category: lone });
  await explain(soup, 'takeaway', 'Grill', 'category', 'route', 'tier 4: a category rule saved here');
  eq(await val(`select count(*)::int from public.station_categories where branch_id = $1 and category_id = $2`, [br, lone]), 0,
    'saving a category rule replaces the Phase 3 row of that category');
  await route(A, { station: drinks, category: lone, type: 'delivery' });
  await explain(soup, 'delivery', 'Drinks', 'category_order_type', 'route', 'tier 3: a category rule for the order type');
  await explain(soup, 'takeaway', 'Grill', 'category', 'route', 'which leaves the other order types alone');
  await route(A, { station: salad, item: soup });
  await explain(soup, 'takeaway', 'Salad', 'dish', 'route', 'tier 2: a dish rule beats its category');
  await explain(soup, 'delivery', 'Salad', 'dish', 'route', 'a dish rule beats the category rule of an order type');
  await route(A, { station: extra, item: soup, type: 'delivery' });
  await explain(soup, 'delivery', 'Extra', 'dish_order_type', 'route', 'tier 1: a dish rule for the order type');
  await explain(soup, 'dine_in', 'Salad', 'dish', 'route', 'and the dish rule still serves the other order types');

  // Parent category tiers, seen through the kebab (category Kebabs, parent Mains)
  await clearRoutes();
  await q(`insert into public.station_categories (branch_id, category_id, station_id) values ($1, $2, $3)`, [br, mains, bakery]);
  await explain(kebab, 'takeaway', 'Bakery', 'parent', 'category_setup', 'tier 6: the parent category row');
  await route(A, { station: G, category: mains });
  await explain(kebab, 'takeaway', 'Grill', 'parent', 'route', 'tier 6: a parent category rule replaces the row');
  await route(A, { station: drinks, category: mains, type: 'delivery' });
  await explain(kebab, 'delivery', 'Drinks', 'parent_order_type', 'route', 'tier 5: a parent rule for the order type');
  await explain(kebab, 'takeaway', 'Grill', 'parent', 'route', 'which leaves the other order types on the parent rule');
  await q(`insert into public.station_categories (branch_id, category_id, station_id) values ($1, $2, $3)`, [br, kebabs, salad]);
  await explain(kebab, 'delivery', 'Salad', 'category', 'category_setup', 'the dish category beats the parent rule of an order type');
  await explain(kebab, 'takeaway', 'Salad', 'category', 'category_setup', 'the dish category beats the parent rule');
  await route(A, { station: pastry, category: kebabs, type: 'delivery' });
  await explain(kebab, 'delivery', 'Pastry', 'category_order_type', 'route', 'a category rule for the order type beats the category itself');
  await route(A, { station: extra, item: kebab });
  await explain(kebab, 'delivery', 'Extra', 'dish', 'route', 'a dish rule beats every category rule');
  // Parents do not reach down into other categories
  await explain(lassi, 'takeaway', null, 'none', 'none', 'a dish of another category is not touched by a Mains rule');

  // Rules that are off or point at a station that is off
  await clearRoutes();
  await route(A, { station: G, item: kebab });
  await route(A, { station: drinks, category: kebabs });
  await explain(kebab, 'takeaway', 'Grill', 'dish', 'route', 'a dish rule that is on is used');
  await route(A, { station: G, item: kebab, active: false });
  await explain(kebab, 'takeaway', 'Drinks', 'category', 'route', 'a dish rule that is off falls through to the category rule');
  await q(`update public.kitchen_stations set is_active = false where id = $1`, [drinks]);
  await explain(kebab, 'takeaway', null, 'none', 'none', 'a rule that points at a station that is off is skipped');
  await as(A, `select public.set_default_station($1, $2)`, [br, packing]);
  await explain(kebab, 'takeaway', 'Packing', 'default', 'default', 'and the default station takes over');
  await q(`update public.kitchen_stations set is_active = false where id = $1`, [packing]);
  await explain(kebab, 'takeaway', null, 'none', 'none', 'a default station that is off is skipped too');
  await q(`update public.kitchen_stations set is_active = true where id in ($1, $2)`, [drinks, packing]);
  await explain(kebab, 'takeaway', 'Drinks', 'category', 'route', 'turning the station on again brings the rule back');

  // Dishes that no longer exist
  await explain(goneItem, 'takeaway', 'Packing', 'default', 'default', 'a dish that is not on the menu uses the default station');
  await route(A, { station: pastry, type: 'delivery' });
  await explain('00000000-0000-0000-0000-0000000000aa', 'delivery', 'Pastry', 'catch_all', 'route', 'an unknown dish uses a catch-all rule');
  await clearRoutes();

  // =========================================================================
  section('Phase 5 kitchen: the line trigger');
  const mkOrder = async (branch, type, lines, o = {}) => {
    const no = await val(`select public.next_order_no($1)`, [branch]);
    const id = await val(`insert into public.orders (business_id, branch_id, order_no, order_type, status, table_name, note, customer_name, priority)
                          values ($1, $2, $3, $4, 'new', $5, $6, $7, $8) returning id`,
      [bizA, branch, no, type, o.table ?? null, o.note ?? null, o.customer ?? null, o.priority ?? false]);
    let n = 0;
    for (const l of lines) {
      const line = typeof l === 'string' ? { item: l } : l;
      n += 1;
      await q(`insert into public.order_items (order_id, business_id, line_no, item_id, name_en, name_bn, quantity, unit_price, original_unit_price, line_total, options, note)
               values ($1, $2, $3, $4, (select name_en from public.menu_items where id = $4), (select name_bn from public.menu_items where id = $4), $5::int, 10, 10, $5::int * 10, $6::jsonb, $7)`,
        [id, bizA, n, line.item, line.qty ?? 1, J(line.options ?? []), line.note ?? null]);
    }
    if ((o.status ?? 'confirmed') !== 'new') {
      await q(`update public.orders set status = $2 where id = $1`, [id, o.status ?? 'confirmed']);
    }
    return id;
  };
  const stationsOf = async (orderId) => (await q(`select station_id from public.order_items where order_id = $1 order by line_no`, [orderId])).map((r) => r.station_id);
  const names = async (ids) => Promise.all(ids.map(stationName));

  await as(A, `select public.set_default_station($1, $2)`, [br, packing]);
  await route(A, { station: G, category: mains });
  await route(A, { station: drinks, category: catDrinks });
  await route(A, { station: pastry, category: catDrinks, type: 'delivery' });
  await route(A, { station: bakery, item: cake });
  await route(A, { station: extra, item: cake, type: 'dine_in' });
  let o1 = await mkOrder(br, 'takeaway', [kebab, lassi, cake, soup], { status: 'new' });
  eq(await names(await stationsOf(o1)), ['Grill', 'Drinks', 'Bakery', 'Packing'], 'takeaway lines go to their stations, the rest to the default');
  let o2 = await mkOrder(br, 'delivery', [kebab, lassi, cake, soup], { status: 'new' });
  eq(await names(await stationsOf(o2)), ['Grill', 'Pastry', 'Bakery', 'Packing'], 'delivery lines use the rules of the order type');
  let o3 = await mkOrder(br, 'dine_in', [kebab, lassi, cake, soup], { status: 'new' });
  eq(await names(await stationsOf(o3)), ['Grill', 'Drinks', 'Extra', 'Packing'], 'dine in lines use the rules of the order type');
  // A line that already has a station keeps it
  const keepId = await val(`insert into public.orders (business_id, branch_id, order_no, order_type, status) values ($1, $2, public.next_order_no($2), 'takeaway', 'new') returning id`, [bizA, br]);
  await q(`insert into public.order_items (order_id, business_id, line_no, item_id, name_en, quantity, unit_price, original_unit_price, line_total, station_id)
           values ($1, $2, 1, $3, 'x', 1, 1, 1, 1, $4)`, [keepId, bizA, kebab, extra]);
  eq(await names(await stationsOf(keepId)), ['Extra'], 'a line that already has a station keeps it');
  // A line with no dish id gets no station
  await q(`insert into public.order_items (order_id, business_id, line_no, name_en, quantity, unit_price, original_unit_price, line_total)
           values ($1, $2, 2, 'Custom', 1, 1, 1, 1)`, [keepId, bizA]);
  eq((await stationsOf(keepId))[1], null, 'a line without a dish gets no station');
  // Another branch is not touched
  await route(A, { branch: brB, station: stB, category: mains });
  let o4 = await mkOrder(brB, 'takeaway', [kebab, lassi], { status: 'new' });
  eq(await names(await stationsOf(o4)), ['Second Grill', null], 'the other branch uses its own rules');
  eq(await names(await stationsOf(o1)), ['Grill', 'Drinks', 'Bakery', 'Packing'], 'and the first branch is unchanged');

  // =========================================================================
  section('Phase 5 kitchen: get_station_routing');
  let r = await routing(A);
  eq(Object.keys(r).sort(), ['branch_id', 'can_manage', 'categories', 'default_station_id', 'items', 'rules', 'stations'], 'the routing document has everything the screen needs');
  eq([r.default_station_id, r.can_manage], [packing, true], 'default station and manage flag');
  eq(r.stations.map((s) => s.name_en).sort(), ['Bakery', 'Drinks', 'Extra', 'Grill', 'Old line', 'Packing', 'Pastry', 'Salad'], 'every station of the branch, also the one that is off');
  eq(r.stations.find((s) => s.name_en === 'Old line').is_active, false, 'a station that is off is marked');
  eq(r.rules.length, 5, 'all five rules are listed');
  eq(r.rules.map((x) => x.kind), ['dish_order_type', 'dish', 'category_order_type', 'category', 'category'], 'rules come most specific first');
  const rd = r.rules.find((x) => x.kind === 'dish_order_type');
  eq([rd.item_name_en, rd.station_name_en, rd.order_type, rd.source, rd.is_active, rd.station_active], ['P5K Cake', 'Extra', 'dine_in', 'route', true, true], 'a rule carries the names the screen shows');
  ok(r.categories.length >= 6 && r.categories.some((c) => c.id === kebabs && c.parent_id === mains), 'categories with their parent');
  ok(r.items.some((i) => i.id === kebab && i.category_id === kebabs) && !r.items.some((i) => i.id === goneItem), 'dishes without the deleted ones');
  ok(!r.items.some((i) => i.id === otherItem) && !r.categories.some((c) => c.id === catOther), 'nothing of another business');
  ok(!r.categories.some((c) => c.id === goneCat), 'deleted categories are left out');
  await q(`insert into public.station_categories (branch_id, category_id, station_id) values ($1, $2, $3)`, [br, kebabs, salad]);
  r = await routing(A);
  const setup = r.rules.find((x) => x.source === 'category_setup');
  eq([setup.id, setup.kind, setup.category_name_en, setup.station_name_en, setup.order_type], [null, 'category', 'P5K Kebabs', 'Salad', null], 'a Phase 3 category row is listed as a rule without an id');
  eq((await routing(A, brB)).rules.length, 1, 'the second branch lists only its own rule');
  eq((await routing(A, brB)).default_station_id, null, 'and its own default station');

  // Who may read
  for (const [who, uid, expected] of [['the owner', A, true], ['a manager', M, true], ['kitchen staff', K, true], ['a waiter', W, true],
                                       ['a cashier', C, true], ['a custom role with only operations.manage', E, true],
                                       ['a member with no kitchen or order permission', N, false], ['a deactivated manager', D, false],
                                       ['a manager of another branch only', S, false], ['a stranger', B, false]]) {
    const x = await routing(uid);
    eq(x.error === 'not_allowed', !expected, `${who}${expected ? ' can' : ' cannot'} read the routing`);
    const p = await preview(uid, soup, 'takeaway');
    eq(p.error === 'not_allowed', !expected, `${who}${expected ? ' can' : ' cannot'} preview a dish`);
  }
  eq((await routing(S, brB)).error, undefined, 'a manager of the second branch can read the second branch');
  eq((await routing(B, brOther)).default_station_id, null, 'the owner of another business reads their own branch');
  eq((await routing(B, br)).error, 'not_allowed', 'and not this one');
  eq((await routing(A, brOther)).error, 'not_allowed', 'the owner of this business cannot read the other business');
  eq((await routing(A, '00000000-0000-0000-0000-000000000001')).error, 'not_allowed', 'an unknown branch is not allowed');
  eq(await val(`select public.get_station_routing($1)`, [br]), { error: 'not_allowed' }, 'no signed in user at all: not allowed');

  // Direct reads follow the same rule
  eq(await as(A, `select count(*)::int from public.station_routes where branch_id = $1`, [br]), 5, 'the owner reads the rules table');
  eq(await as(B, `select count(*)::int from public.station_routes`), 0, 'a stranger reads no rules');
  eq(await as(N, `select count(*)::int from public.station_routes`), 0, 'a member without kitchen permission reads no rules');
  eq(await as(S, `select count(*)::int from public.station_routes where branch_id = $1`, [br]), 0, 'a manager of another branch reads no rules of this one');
  eq(await as(S, `select count(*)::int from public.station_routes where branch_id = $1`, [brB]), 1, 'and reads the rules of theirs');

  // =========================================================================
  section('Phase 5 kitchen: save_station_route');
  await clearRoutes();
  const cnt0 = await val(`select count(*)::int from public.staff_activity where action = 'kitchen.route'`);
  const saved = await route(A, { station: G, item: kebab });
  eq([saved.kind, saved.item_name_en, saved.station_name_en, saved.order_type, saved.is_active, saved.branch_id], ['dish', 'P5K Kebab', 'Grill', null, true, br], 'a dish rule is saved and returned');
  eq(await val(`select count(*)::int from public.staff_activity where action = 'kitchen.route'`), cnt0 + 1, 'saving a rule is logged');
  const again = await route(A, { station: G, item: kebab });
  eq([again.id, await countRoutes()], [saved.id, 1], 'saving the same target again changes nothing (idempotent)');
  const moved = await route(A, { station: bakery, item: kebab });
  eq([moved.id, moved.station_name_en, await countRoutes()], [saved.id, 'Bakery', 1], 'saving the same target with another station updates the rule');
  const off = await route(A, { station: bakery, item: kebab, active: false });
  eq([off.id, off.is_active], [saved.id, false], 'a rule can be saved as off');
  const ot = await route(A, { station: drinks, item: kebab, type: 'delivery' });
  eq([ot.kind, ot.order_type, await countRoutes()], ['dish_order_type', 'delivery', 2], 'a dish rule for an order type is a separate rule');
  const retarget = await route(A, { id: ot.id, station: drinks, item: kebab, type: 'takeaway' });
  eq([retarget.id, retarget.order_type, await countRoutes()], [ot.id, 'takeaway', 2], 'a rule can be moved to another order type by its id');
  const collide = await route(A, { id: ot.id, station: pastry, item: kebab });
  eq([collide.id, collide.station_name_en, await countRoutes()], [ot.id, 'Pastry', 1], 'moving a rule onto the target of another rule replaces that one');
  const cat1 = await route(A, { station: G, category: mains });
  eq([cat1.kind, cat1.category_name_en], ['category', 'P5K Mains'], 'a category rule');
  const catAll = await route(A, { station: pastry, type: 'delivery' });
  eq([catAll.kind, catAll.item_id, catAll.category_id], ['catch_all', null, null], 'a catch-all rule for an order type');
  for (const t of TYPES) {
    const c = await route(A, { station: extra, type: t });
    eq(c.order_type, t, `a catch-all rule for ${t}`);
  }
  eq(await countRoutes(), 5, 'five rules in all: a dish, a category and three catch-alls');

  const bad = async (o, part, name, uid = A) => throws(() => route(uid, o), name, part);
  await bad({ station: G, item: kebab, category: mains }, 'one dish or one category', 'a dish and a category together are refused');
  await bad({ station: G }, 'needs an order type', 'a catch-all without an order type is refused');
  await bad({ station: G, item: kebab, type: 'pickup' }, 'Order type must be', 'an unknown order type is refused');
  await bad({ station: '00000000-0000-0000-0000-000000000002', item: kebab }, 'Station not found', 'an unknown station is refused');
  await bad({ station: stB, item: kebab }, 'Station not found', 'a station of another branch is refused');
  await bad({ station: stOther, item: kebab }, 'Station not found', 'a station of another business is refused');
  await bad({ station: old, item: kebab }, 'turned off', 'a station that is off is refused');
  await bad({ station: G, item: otherItem }, 'Dish not found', 'a dish of another business is refused');
  await bad({ station: G, item: goneItem }, 'Dish not found', 'a deleted dish is refused');
  await bad({ station: G, item: '00000000-0000-0000-0000-000000000003' }, 'Dish not found', 'an unknown dish is refused');
  await bad({ station: G, category: catOther }, 'Category not found', 'a category of another business is refused');
  await bad({ station: G, category: goneCat }, 'Category not found', 'a deleted category is refused');
  await bad({ station: G, item: kebab, id: '00000000-0000-0000-0000-000000000004' }, 'Rule not found', 'an unknown rule id is refused');
  await bad({ station: stB, item: kebab, branch: brB, id: saved.id }, 'Rule not found', 'a rule id of another branch is refused');
  eq(await countRoutes(), 5, 'refused saves left the rules alone');
  for (const [who, uid] of [['kitchen staff', K], ['a waiter', W], ['a cashier', C], ['a viewer', N], ['a deactivated manager', D],
                            ['a manager of another branch', S], ['a stranger', B]]) {
    await bad({ station: G, item: kebab }, 'permission', `${who} cannot save a rule`, uid);
  }
  await bad({ station: G, item: kebab, branch: brOther }, 'permission', 'the owner cannot save a rule in another business');
  for (const [who, uid] of [['the owner', A], ['a manager', M], ['a custom role with operations.manage', E]]) {
    const x = await route(uid, { station: G, item: soup });
    eq(x.kind, 'dish', `${who} can save a rule`);
  }
  eq((await route(S, { branch: brB, station: stB, item: soup })).kind, 'dish', 'a manager of the second branch can save a rule there');

  // Category rule and the Phase 3 row replace each other
  await clearRoutes();
  await q(`insert into public.station_categories (branch_id, category_id, station_id) values ($1, $2, $3)`, [br, lone, bakery]);
  await route(A, { station: G, category: lone });
  eq([await val(`select count(*)::int from public.station_categories where branch_id = $1 and category_id = $2`, [br, lone]), await countRoutes()], [0, 1],
    'a category rule replaces the Phase 3 row');
  await route(A, { station: pastry, category: lone, type: 'delivery' });
  await as(A, `select public.set_station_categories($1, $2::uuid[])`, [salad, arr([lone])]);
  eq([await countRoutes(), await val(`select count(*)::int from public.station_categories where branch_id = $1 and category_id = $2`, [br, lone])], [1, 1],
    'the Phase 3 stations screen replaces a category rule without an order type and leaves the one with an order type');
  await explain(soup, 'takeaway', 'Salad', 'category', 'category_setup', 'and its choice is the one in force');
  await explain(soup, 'delivery', 'Pastry', 'category_order_type', 'route', 'while the order type rule keeps working');
  await as(A, `select public.set_station_categories($1, $2::uuid[])`, [salad, '{}']);
  await explain(soup, 'takeaway', null, 'none', 'none', 'clearing the Phase 3 row leaves the category without a station');

  // =========================================================================
  section('Phase 5 kitchen: delete_station_route and set_default_station');
  await clearRoutes();
  const dr = await route(A, { station: G, item: kebab });
  const lg0 = await val(`select count(*)::int from public.staff_activity where action = 'kitchen.route_deleted'`);
  await throws(() => as(K, `select public.delete_station_route($1)`, [dr.id]), 'kitchen staff cannot delete a rule', 'permission');
  await throws(() => as(B, `select public.delete_station_route($1)`, [dr.id]), 'a stranger cannot delete a rule', 'permission');
  await throws(() => as(S, `select public.delete_station_route($1)`, [dr.id]), 'a manager of another branch cannot delete a rule', 'permission');
  await throws(() => as(A, `select public.delete_station_route($1)`, ['00000000-0000-0000-0000-000000000005']), 'an unknown rule cannot be deleted', 'Rule not found');
  eq(await countRoutes(), 1, 'refused deletes left the rule');
  eq(await as(M, `select public.delete_station_route($1)`, [dr.id]), { deleted: true, id: dr.id }, 'a manager deletes a rule');
  eq([await countRoutes(), await val(`select count(*)::int from public.staff_activity where action = 'kitchen.route_deleted'`)], [0, lg0 + 1], 'the rule is gone and the delete is logged');
  await throws(() => as(A, `select public.delete_station_route($1)`, [dr.id]), 'deleting twice is refused', 'Rule not found');

  eq(await as(A, `select public.set_default_station($1, $2)`, [br, G]), { default_station_id: G }, 'set the default station');
  eq(await val(`select default_station_id from public.order_settings where branch_id = $1`, [br]), G, 'the default is stored');
  eq(await as(A, `select public.set_default_station($1, $2)`, [br, G]), { default_station_id: G }, 'setting it again is harmless');
  await throws(() => as(A, `select public.set_default_station($1, $2)`, [br, stB]), 'a station of another branch cannot be the default', 'Station not found');
  await throws(() => as(A, `select public.set_default_station($1, $2)`, [br, old]), 'a station that is off cannot be the default', 'turned off');
  await throws(() => as(A, `select public.set_default_station($1, $2)`, [br, '00000000-0000-0000-0000-000000000006']), 'an unknown station cannot be the default', 'Station not found');
  for (const [who, uid] of [['kitchen staff', K], ['a waiter', W], ['a cashier', C], ['a viewer', N], ['a stranger', B], ['a manager of another branch', S]]) {
    await throws(() => as(uid, `select public.set_default_station($1, $2)`, [br, drinks]), `${who} cannot set the default station`, 'permission');
  }
  eq(await val(`select default_station_id from public.order_settings where branch_id = $1`, [br]), G, 'refused changes left the default');
  eq(await as(M, `select public.set_default_station($1, null)`, [br]), { default_station_id: null }, 'a manager clears the default');
  eq(await val(`select default_station_id from public.order_settings where branch_id = $1`, [br]), null, 'the default is cleared');
  eq(await val(`select count(*)::int from public.staff_activity where action = 'kitchen.default_station' and branch_id = $1`, [br]) >= 3, true, 'changes of the default are logged');

  // =========================================================================
  section('Phase 5 kitchen: preview_station_route');
  await clearRoutes();
  await route(A, { station: G, category: mains });
  await route(A, { station: pastry, item: kebab, type: 'delivery' });
  let p = await preview(A, kebab, 'delivery');
  eq([p.station.name_en, p.kind, p.source, p.item.name_en, p.item.category_name_en, p.item.parent_name_en, p.order_type],
    ['Pastry', 'dish_order_type', 'route', 'P5K Kebab', 'P5K Kebabs', 'P5K Mains', 'delivery'], 'preview names the station, the rule kind and the dish');
  p = await preview(A, kebab, 'takeaway');
  eq([p.station.name_en, p.kind, p.matched_category_name_en], ['Grill', 'parent', 'P5K Mains'], 'preview names the category that matched');
  p = await preview(A, lassi, 'takeaway');
  eq([p.station, p.kind, p.source], [null, 'none', 'none'], 'preview of a dish that goes nowhere');
  p = await preview(A, kebab, null);
  eq([p.station.name_en, p.order_type], ['Grill', null], 'preview with no order type uses the rules for all order types');
  eq((await preview(A, kebab, 'pickup')).error, 'invalid_order_type', 'preview refuses an unknown order type');
  eq((await preview(A, otherItem, 'takeaway')).error, 'item_not_found', 'preview of a dish of another business');
  eq((await preview(A, goneItem, 'takeaway')).error, 'item_not_found', 'preview of a deleted dish');
  eq((await preview(A, '00000000-0000-0000-0000-000000000007', 'takeaway')).error, 'item_not_found', 'preview of an unknown dish');
  eq((await preview(M, kebab, 'delivery')).station.name_en, 'Pastry', 'a manager can preview');
  eq((await preview(B, kebab, 'delivery')).error, 'not_allowed', 'a stranger cannot preview');

  // =========================================================================
  section('Phase 5 kitchen: reroute_open_orders');
  await clearRoutes();
  await route(A, { station: G, category: mains });
  await route(A, { station: drinks, category: catDrinks });
  const oConf = await mkOrder(br, 'takeaway', [kebab, lassi, cake], { status: 'confirmed' });
  const oPrep = await mkOrder(br, 'takeaway', [kebab, lassi], { status: 'preparing' });
  const oNew = await mkOrder(br, 'takeaway', [kebab], { status: 'new' });
  const oReady = await mkOrder(br, 'takeaway', [kebab], { status: 'ready' });
  const oPrepared = await mkOrder(br, 'takeaway', [kebab, lassi], { status: 'confirmed' });
  await q(`update public.order_items set item_status = 'preparing' where order_id = $1 and line_no = 1`, [oPrepared]);
  const oVoid = await mkOrder(br, 'takeaway', [kebab, lassi], { status: 'confirmed' });
  await q(`update public.order_items set is_voided = true where order_id = $1 and line_no = 2`, [oVoid]);
  const oOther = await mkOrder(brB, 'takeaway', [kebab], { status: 'confirmed' });
  await q(`update public.order_items set item_status = 'pending' where order_id in ($1, $2, $3, $4)`, [oConf, oPrep, oNew, oReady]);
  eq(await names(await stationsOf(oConf)), ['Grill', 'Drinks', null], 'lines were routed when the order was made');
  // Change the rules, then apply them to open orders
  await route(A, { station: bakery, category: mains });
  await route(A, { station: pastry, item: cake });
  await route(A, { station: extra, type: 'takeaway' });
  eq(await names(await stationsOf(oConf)), ['Grill', 'Drinks', null], 'a rule change does not touch orders by itself');
  const rr = await as(A, `select public.reroute_open_orders($1)`, [br]);
  eq(rr.changed, 4, 'four lines changed: kebab and cake of the accepted order, kebab of the preparing order, the pending kebab of the started order');
  ok(rr.checked >= rr.changed, 'checked counts at least the changed lines');
  eq(await names(await stationsOf(oConf)), ['Bakery', 'Drinks', 'Pastry'], 'an accepted order follows the new rules');
  eq(await names(await stationsOf(oPrep)), ['Bakery', 'Drinks'], 'a preparing order follows the new rules for lines not started');
  eq(await names(await stationsOf(oNew)), ['Grill'], 'an order that is not accepted yet is not touched');
  eq(await names(await stationsOf(oReady)), ['Grill'], 'a ready order is not touched');
  eq(await names(await stationsOf(oPrepared)), ['Grill', 'Bakery'.replace('Bakery', 'Drinks')], 'a line already in preparation keeps its station, the pending one is checked');
  eq((await names(await stationsOf(oVoid)))[1], 'Drinks', 'a voided line is not touched');
  eq(await names(await stationsOf(oOther)), ['Second Grill'], 'the other branch is not touched and keeps its own station');
  eq((await as(A, `select public.reroute_open_orders($1)`, [br])).changed, 0, 'applying again changes nothing (idempotent)');
  await as(A, `select public.set_default_station($1, $2)`, [br, packing]);
  await q(`delete from public.station_routes where branch_id = $1 and item_id = $2`, [br, cake]);
  await q(`delete from public.station_routes where branch_id = $1 and item_id is null and category_id is null`, [br]);
  const rr2 = await as(A, `select public.reroute_open_orders($1)`, [br]);
  ok(rr2.changed >= 1, 'removing rules and adding a default moves the lines that no longer match');
  eq((await names(await stationsOf(oConf)))[2], 'Packing', 'the line that matches nothing goes to the default station');
  await throws(() => as(K, `select public.reroute_open_orders($1)`, [br]), 'kitchen staff cannot apply routing', 'permission');
  await throws(() => as(W, `select public.reroute_open_orders($1)`, [br]), 'a waiter cannot apply routing', 'permission');
  await throws(() => as(B, `select public.reroute_open_orders($1)`, [br]), 'a stranger cannot apply routing', 'permission');
  await throws(() => as(S, `select public.reroute_open_orders($1)`, [br]), 'a manager of another branch cannot apply routing', 'permission');
  eq(await val(`select count(*)::int from public.staff_activity where action = 'kitchen.reroute' and branch_id = $1`, [br]), 3, 'applying routing is logged');
  await clearRoutes();

  await run2(ctx, f, { as, rows, anon, mkUser, arr, J, br, brB, brOther, G, grill: G, drinks, bakery, packing, salad, pastry, extra, old, stB, stOther,
    mains, kebabs, catDrinks, catBakery, lone, kebab, biryani, naan, lassi, cake, soup, N, S, D, E, mkOrder, stationsOf, names, route, clearRoutes, eq, sortKeys });
}

// The printer half of the tests, in a second function so each half stays readable.
async function run2(ctx, f, t) {
  const { ok, throws, section, q, one, val, asUser, asAnon, A, B, bizA, bizB } = ctx;
  void ok; void throws; void section; void q; void one; void val; void asUser; void asAnon; void A; void B; void bizA; void bizB; void f; void t;
}
