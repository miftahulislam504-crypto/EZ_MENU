// Phase 3 database tests: roles and permissions, floors and tables, table sittings and
// bills, staff orders, kitchen, delivery and scheduled orders.
// Called from run.mjs after Phase 2, using the same harness helpers and Phase 2 fixtures.

export async function runPhase3(ctx, f) {
  const { db, ok, throws, section, q, one, val, asUser, asAnon, A, B, bizA } = ctx;
  const sortKeys = (x) => Array.isArray(x) ? x.map(sortKeys)
    : x && typeof x === 'object' ? Object.fromEntries(Object.keys(x).sort().map((k) => [k, sortKeys(x[k])])) : x;
  const eq = (actual, expected, name) => ctx.eq(sortKeys(actual), sortKeys(expected), name);
  const { M, C, asService } = f;

  const mkUser = async (email) => (await one(`insert into auth.users (email) values ($1) returning id`, [email])).id;
  const J = (x) => JSON.stringify(x);
  const as = (uid, sql, params = []) => asUser(uid, () => val(sql, params));
  const rows = (uid, sql, params = []) => asUser(uid, () => q(sql, params));
  const num = (x) => Number(x);
  const sorted = (a) => [...a].sort();

  // =========================================================================
  section('Phase 3: fixtures');
  const W = (await one(`select user_id from public.business_members where business_id = $1 and role = 'waiter'`, [bizA])).user_id;
  const K = (await one(`select user_id from public.business_members where business_id = $1 and role = 'kitchen'`, [bizA])).user_id;
  const W2 = await mkUser('waiter2@example.com');
  const X = await mkUser('lead@example.com');
  await q(`insert into public.business_members (business_id, user_id, role) values ($1, $2, 'waiter')`, [bizA, W2]);
  await q(`update public.profiles set full_name = 'Wasim Waiter' where id = $1`, [W2]);

  // A branch that is open around the clock, so nothing depends on the clock.
  const br = await asUser(A, async () =>
    (await one(`insert into public.branches (business_id, slug, name_en, name_bn) values ($1, 'mirpur', 'Mirpur', 'মিরপুর') returning id`, [bizA])).id);
  for (let wd = 1; wd <= 7; wd++) {
    await q(`insert into public.branch_hours (branch_id, weekday, open_time, close_time) values ($1, $2, '00:00', '00:00')`, [br, wd]);
  }
  // A second branch for branch scope, closed now (it has no hours at all).
  const br2 = await asUser(A, async () =>
    (await one(`insert into public.branches (business_id, slug, name_en) values ($1, 'savar', 'Savar') returning id`, [bizA])).id);

  const mkTable = (branchId, name, zone = null, cap = 4) => asUser(A, async () =>
    (await one(`insert into public.restaurant_tables (branch_id, name, capacity, zone) values ($1, $2, $3, $4) returning id`, [branchId, name, cap, zone])).id);
  const t1 = await mkTable(br, 'P3-01', 'Ground');
  const t2 = await mkTable(br, 'P3-02', 'Ground');
  const t3 = await mkTable(br, 'P3-03', 'Ground');
  const t4 = await mkTable(br, 'P3-04', 'Rooftop');
  const t5 = await mkTable(br, 'P3-05', null);
  const tokOf = (t) => val(`select token from public.qr_codes where table_id = $1 and is_active`, [t]);

  const cat = await val(`insert into public.menu_categories (business_id, name_en) values ($1, 'P3 Mains') returning id`, [bizA]);
  const subcat = await val(`insert into public.menu_categories (business_id, parent_id, name_en) values ($1, $2, 'P3 Grill') returning id`, [bizA, cat]);
  const drinks = await val(`insert into public.menu_categories (business_id, name_en) values ($1, 'P3 Drinks') returning id`, [bizA]);
  const mkItem = (c, name, price, prep = 10) =>
    val(`insert into public.menu_items (business_id, category_id, name_en, price, prep_time_min) values ($1, $2, $3, $4, $5) returning id`, [bizA, c, name, price, prep]);
  const kebab = await mkItem(subcat, 'P3 Kebab', 300, 20);
  const biryani = await mkItem(cat, 'P3 Biryani', 400, 25);
  const lassi = await mkItem(drinks, 'P3 Lassi', 100, 3);
  const naan = await mkItem(cat, 'P3 Naan', 50, 5);
  const L = (item_id, quantity = 1, option_ids = [], note = null) => ({ item_id, quantity, option_ids, note });

  const staffOrder = (uid, type, lines, extra = {}) => {
    const params = [br, type, J(lines)];
    let sql = 'select public.create_staff_order(p_branch_id => $1, p_order_type => $2, p_lines => $3::jsonb';
    for (const [k, v] of Object.entries(extra)) {
      params.push(v);
      sql += `, p_${k} => $${params.length}`;
    }
    return as(uid, `${sql})`, params);
  };
  const mkStaff = async (uid, type, lines, extra = {}) => {
    const r = await staffOrder(uid, type, lines, extra);
    if (!r.ok) throw new Error(`staff order failed: ${J(r)}`);
    return { id: r.order.id, no: num(r.order.order_no), total: num(r.order.total), session: r.order.session_id };
  };
  const status = (uid, id, to, reason = null) => as(uid, `select public.set_order_status($1, $2, $3)`, [id, to, reason]);
  const board = (uid, branchId = br) => as(uid, `select public.get_table_board($1)`, [branchId]);
  const tableOn = (b, id) => b.tables.find((t) => t.id === id);
  const sessionOf = (uid, id) => as(uid, `select public.get_table_session($1)`, [id]);
  // Order settings with no charges so the arithmetic stays simple.
  const setSet = (bid, patch) => asUser(A, async () => {
    const keys = Object.keys(patch);
    const sets = keys.map((k, i) => `${k} = $${i + 2}`);
    await q(`update public.order_settings set ${sets.join(', ')} where branch_id = $1`, [bid, ...keys.map((k) => patch[k])]);
  });

  // =========================================================================
  section('Phase 3: permission catalog and role defaults');
  const catalog = await val(`select public.permission_catalog()`);
  eq(catalog.length, 16, 'catalog has 16 permissions');
  const defaults = async (r) => sorted(await val(`select public.role_default_permissions($1)`, [r]));
  eq(await defaults('owner'), sorted(catalog), 'owner has every permission');
  eq(await defaults('admin'), sorted(catalog), 'admin has every permission');
  eq(await defaults('manager'), sorted(catalog.filter((p) => !['business.manage', 'staff.manage'].includes(p))), 'manager has everything except business and staff');
  eq(await defaults('cashier'), sorted(['orders.operate', 'orders.create', 'orders.payment', 'orders.cancel', 'tables.operate', 'delivery.manage', 'customers.contact']), 'cashier defaults');
  eq(await defaults('waiter'), sorted(['orders.operate', 'orders.create', 'tables.operate', 'customers.contact']), 'waiter defaults');
  eq(await defaults('kitchen'), sorted(['orders.operate', 'kitchen.operate', 'menu.availability']), 'kitchen defaults');
  eq(await defaults('nobody'), [], 'unknown role has nothing');

  // The helpers answer exactly as they did in Phase 2 for the built-in roles.
  const matrix = {
    can_operate_orders: { owner: 1, manager: 1, cashier: 1, waiter: 1, kitchen: 1 },
    can_take_payments: { owner: 1, manager: 1, cashier: 1, waiter: 0, kitchen: 0 },
    can_cancel_orders: { owner: 1, manager: 1, cashier: 1, waiter: 0, kitchen: 0 },
    can_refund_orders: { owner: 1, manager: 1, cashier: 0, waiter: 0, kitchen: 0 },
    can_manage_operations: { owner: 1, manager: 1, cashier: 0, waiter: 0, kitchen: 0 },
    can_manage_business: { owner: 1, manager: 0, cashier: 0, waiter: 0, kitchen: 0 },
    can_manage_staff: { owner: 1, manager: 0, cashier: 0, waiter: 0, kitchen: 0 },
    can_create_orders: { owner: 1, manager: 1, cashier: 1, waiter: 1, kitchen: 0 },
    can_operate_tables: { owner: 1, manager: 1, cashier: 1, waiter: 1, kitchen: 0 },
    can_operate_kitchen: { owner: 1, manager: 1, cashier: 0, waiter: 0, kitchen: 1 },
    can_manage_delivery: { owner: 1, manager: 1, cashier: 1, waiter: 0, kitchen: 0 },
    can_set_availability: { owner: 1, manager: 1, cashier: 0, waiter: 0, kitchen: 1 },
    can_edit_prices: { owner: 1, manager: 1, cashier: 0, waiter: 0, kitchen: 0 },
    can_view_reports: { owner: 1, manager: 1, cashier: 0, waiter: 0, kitchen: 0 },
  };
  const who = { owner: A, manager: M, cashier: C, waiter: W, kitchen: K };
  for (const [fn, roles] of Object.entries(matrix)) {
    for (const [role, expected] of Object.entries(roles)) {
      eq(await as(who[role], `select public.${fn}($1)`, [bizA]), !!expected, `${fn}: ${role}`);
    }
    eq(await as(B, `select public.${fn}($1)`, [bizA]), false, `${fn}: a stranger`);
  }
  eq(await as(A, `select public.get_my_access($1)`, [bizA]).then((a) => [a.role, a.is_owner, a.permissions.length, a.branch_ids]), ['owner', true, 16, []], 'my access: owner');
  eq(await as(W, `select public.get_my_access($1)`, [bizA]).then((a) => [a.role, sorted(a.permissions), a.pin_set]),
    ['waiter', sorted(['orders.operate', 'orders.create', 'tables.operate', 'customers.contact']), false], 'my access: waiter');
  eq(await as(B, `select public.get_my_access($1)`, [bizA]), { active: false }, 'my access: stranger');

  // =========================================================================
  section('Phase 3: custom roles');
  const roleParams = (name, base, perms, id = null) => [bizA, id, name, 'A custom role', base, `{${perms.join(',')}}`];
  const saveRole = (uid, ...a) => as(uid, `select public.save_staff_role($1, $2, $3, $4, $5, $6::text[])`, roleParams(...a));
  await throws(() => saveRole(M, 'Floor lead', 'waiter', ['orders.operate']), 'a manager cannot manage roles', 'permission');
  await throws(() => saveRole(A, 'X', 'waiter', ['orders.operate']), 'role name needs 2 characters or more', 'name');
  await throws(() => saveRole(A, 'Floor lead', 'owner', ['orders.operate']), 'a role cannot start from owner', 'role');
  await throws(() => saveRole(A, 'Floor lead', 'waiter', ['orders.fly']), 'unknown permission is refused', 'unknown');
  const lead = await saveRole(A, 'Floor lead', 'waiter', ['orders.create', 'tables.operate', 'orders.payment', 'customers.contact']);
  eq(lead.permissions.includes('orders.operate'), true, 'every role can move orders (added automatically)');
  eq(lead.base_role, 'waiter', 'role keeps its base');
  await throws(() => saveRole(A, 'floor lead', 'waiter', ['orders.create']), 'role names are unique per business', 'already');
  await q(`insert into public.business_members (business_id, user_id, role, custom_role_id) values ($1, $2, 'waiter', $3)`, [bizA, X, lead.id]);
  eq(await as(X, `select public.can_take_payments($1)`, [bizA]), true, 'a custom role gives its permissions');
  eq(await as(X, `select public.can_cancel_orders($1)`, [bizA]), false, 'a custom role gives nothing else');
  eq(await as(X, `select public.get_my_access($1)`, [bizA]).then((a) => [a.role, a.role_name]), ['waiter', 'Floor lead'], 'my access shows the role name');
  eq(await rows(X, `select count(*)::int as n from public.staff_roles`).then((r) => r[0].n), 1, 'members can read the roles of their business');
  eq(await rows(B, `select count(*)::int as n from public.staff_roles`).then((r) => r[0].n), 0, 'strangers cannot');
  await throws(() => as(A, `select public.delete_staff_role($1)`, [lead.id]), 'a role in use cannot be deleted', 'move');
  const updated = await saveRole(A, 'Floor lead', 'waiter', ['orders.create', 'tables.operate'], lead.id);
  eq(sorted(updated.permissions), sorted(['orders.operate', 'orders.create', 'tables.operate']), 'a role can be edited');
  eq(await as(X, `select public.can_take_payments($1)`, [bizA]), false, 'editing a role changes its members at once');
  // Nobody can hand out more than they have.
  await q(`update public.business_members set role = 'admin' where business_id = $1 and user_id = $2`, [bizA, M]);
  await q(`update public.business_members set role = 'manager' where business_id = $1 and user_id = $2`, [bizA, M]);
  await q(`insert into public.staff_roles (business_id, name, base_role, permissions) values ($1, 'Staff admin', 'manager', '{staff.manage,orders.operate}')`, [bizA]);
  const staffAdmin = await val(`select id from public.staff_roles where name = 'Staff admin'`);
  const Z = await mkUser('staffadmin@example.com');
  await q(`insert into public.business_members (business_id, user_id, role, custom_role_id) values ($1, $2, 'manager', $3)`, [bizA, Z, staffAdmin]);
  eq(await as(Z, `select public.can_manage_staff($1)`, [bizA]), true, 'a custom role can include staff management');
  await throws(() => saveRole(Z, 'Sneaky', 'manager', ['orders.refund']), 'cannot give a permission you do not have', 'yourself');
  const okRole = await saveRole(Z, 'Helper', 'waiter', ['orders.operate']);
  ok(!!okRole.id, 'can give a permission you do have');

  // =========================================================================
  section('Phase 3: staff list, invitations and access');
  await throws(() => as(M, `select public.list_staff($1)`, [bizA]).then((r) => { if (r.error) throw new Error(r.error); }), 'a manager cannot open the staff list', 'not_allowed');
  const ls = await as(A, `select public.list_staff($1)`, [bizA]);
  ok(ls.members.length >= 7, 'staff list shows the team');
  eq(ls.members[0].is_owner, true, 'the owner is first');
  ok(ls.members.every((m) => m.email), 'staff list shows emails');
  eq(ls.roles.map((r) => r.name).sort(), ['Floor lead', 'Helper', 'Staff admin'], 'staff list shows the roles');
  const team = await as(W, `select public.list_team($1)`, [bizA]);
  ok(team.length >= 7 && team.every((m) => m.user_id && m.full_name), 'every member can list the team for pickers');
  eq(await as(B, `select public.list_team($1)`, [bizA]), [], 'a stranger gets an empty team');

  const invite = (uid, email, role = 'waiter', custom = null, branches = []) =>
    as(uid, `select public.invite_staff($1, $2, 'New Hire', '01711111111', $3, $4, $5::uuid[])`, [bizA, email, role, custom, `{${branches.join(',')}}`]);
  await throws(() => invite(W, 'x@example.com'), 'a waiter cannot invite', 'permission');
  await throws(() => invite(A, 'not-an-email'), 'invitation needs a valid email', 'email');
  await throws(() => invite(A, 'x@example.com', 'owner'), 'nobody can be invited as owner', 'owner');
  await throws(() => invite(A, 'waiter2@example.com'), 'a person on the team cannot be invited again', 'already');
  const inv = await invite(A, 'NewHire@Example.com', 'cashier', null, [br]);
  ok(!!inv.id, 'owner invites a cashier');
  eq(inv.email, 'newhire@example.com', 'emails are stored in lower case');
  const inv2 = await invite(A, 'newhire@example.com', 'waiter', null, [br, br2]);
  eq(inv2.id, inv.id, 'inviting the same email again updates the invitation');
  eq((await as(A, `select public.list_staff($1)`, [bizA])).invites.map((i) => i.role), ['waiter'], 'one pending invitation with the new role');
  await invite(A, 'gone@example.com');
  const goneId = (await as(A, `select public.list_staff($1)`, [bizA])).invites.find((i) => i.email === 'gone@example.com').id;
  await as(A, `select public.revoke_staff_invite($1)`, [goneId]);
  eq((await as(A, `select public.list_staff($1)`, [bizA])).invites.some((i) => i.email === 'gone@example.com'), false, 'a revoked invitation disappears');

  const N = await mkUser('newhire@example.com');
  eq(await as(N, `select public.can_operate_orders($1)`, [bizA]), false, 'an invited person has no access until they sign in');
  const acc = await as(N, `select public.accept_staff_invites()`);
  eq([acc.accepted, acc.pending], [1, 0], 'signing in accepts the invitation of a person with no team');
  eq(await as(N, `select public.get_my_access($1)`, [bizA]).then((a) => [a.role, a.branch_ids]), ['waiter', sorted([br, br2])], 'the new member has the invited role and branches');
  eq(await val(`select status from public.staff_invites where id = $1`, [inv.id]), 'accepted', 'invitation is marked accepted');

  // A person who already works elsewhere chooses.
  const bizB2 = ctx.bizB;
  await as(A, `select public.invite_staff($1, 'b@example.com', 'Bee', null, 'kitchen', null, '{}'::uuid[])`, [bizA]);
  const accB = await as(B, `select public.accept_staff_invites()`);
  eq([accB.accepted, accB.pending], [0, 1], 'a person who already has a team is asked first');
  const mine = await as(B, `select public.my_staff_invites()`);
  eq([mine.length, mine[0].role, mine[0].business_name_en], [1, 'kitchen', 'Spice Garden'], 'the invitation is listed with the business');
  await as(B, `select public.respond_staff_invite($1, false)`, [mine[0].id]);
  eq(await as(B, `select public.my_staff_invites()`), [], 'a declined invitation is gone');
  eq(await as(B, `select public.can_operate_orders($1)`, [bizA]), false, 'declining gives no access');
  await throws(() => as(W, `select public.respond_staff_invite($1, true)`, [mine[0].id]), 'someone else cannot answer the invitation', 'no longer');
  await as(A, `select public.invite_staff($1, 'b@example.com', 'Bee', null, 'kitchen', null, '{}'::uuid[])`, [bizA]);
  const mine2 = await as(B, `select public.my_staff_invites()`);
  await as(B, `select public.respond_staff_invite($1, true)`, [mine2[0].id]);
  eq(await as(B, `select public.can_operate_kitchen($1)`, [bizA]), true, 'accepting gives access');
  eq(await as(B, `select public.get_my_access($1)`, [bizB2]).then((a) => a.role), 'owner', 'and the other business is untouched');
  await q(`delete from public.business_members where business_id = $1 and user_id = $2`, [bizA, B]);

  // Expired invitations do nothing.
  await as(A, `select public.invite_staff($1, 'late@example.com', null, null, 'waiter', null, '{}'::uuid[])`, [bizA]);
  await q(`update public.staff_invites set expires_at = now() - interval '1 day' where email = 'late@example.com'`);
  const LATE = await mkUser('late@example.com');
  eq((await as(LATE, `select public.accept_staff_invites()`)).accepted, 0, 'an expired invitation is not accepted');

  // Changing and removing staff
  await throws(() => as(M, `select public.update_staff_member($1, $2, 'cashier')`, [bizA, W]), 'a manager cannot change staff', 'permission');
  await throws(() => as(A, `select public.update_staff_member($1, $2, 'cashier')`, [bizA, A]), 'the owner cannot be changed', 'owner');
  await throws(() => as(Z, `select public.update_staff_member($1, $2, 'cashier')`, [bizA, Z]), 'you cannot change yourself', 'your own');
  await throws(() => as(Z, `select public.update_staff_member($1, $2, null, null, null, false)`, [bizA, M]), 'you cannot change someone who can do more than you', 'more than');
  await as(A, `select public.update_staff_member($1, $2, 'cashier')`, [bizA, W2]);
  eq(await val(`select role from public.business_members where business_id = $1 and user_id = $2`, [bizA, W2]), 'cashier', 'role changed');
  await as(A, `select public.update_staff_member($1, $2, 'waiter')`, [bizA, W2]);
  await as(A, `select public.update_staff_member($1, $2, null, null, null, null, 'Weekend shift')`, [bizA, W2]);
  eq(await val(`select note from public.business_members where business_id = $1 and user_id = $2`, [bizA, W2]), 'Weekend shift', 'note saved');
  await as(A, `select public.update_staff_member($1, $2, null, null, null, false)`, [bizA, W2]);
  eq(await as(W2, `select public.can_operate_orders($1)`, [bizA]), false, 'a removed member loses access at once');
  eq(await as(W2, `select public.is_business_member($1)`, [bizA]), false, 'and is no longer a member');
  eq(await as(A, `select public.list_staff($1)`, [bizA]).then((l) => l.members.find((m) => m.user_id === W2).is_active), false, 'the list shows them as removed');
  await as(A, `select public.update_staff_member($1, $2, null, null, null, true)`, [bizA, W2]);
  eq(await as(W2, `select public.can_operate_orders($1)`, [bizA]), true, 'access can be given back');

  // =========================================================================
  section('Phase 3: branch scope');
  const bo1 = await val(`insert into public.orders (business_id, branch_id, order_no, order_type, status, subtotal, total)
                         values ($1, $2, 9001, 'takeaway', 'new', 10, 10) returning id`, [bizA, br]);
  const bo2 = await val(`insert into public.orders (business_id, branch_id, order_no, order_type, status, subtotal, total)
                         values ($1, $2, 9002, 'takeaway', 'new', 10, 10) returning id`, [bizA, br2]);
  eq(await rows(W, `select count(*)::int as n from public.orders where id in ($1, $2)`, [bo1, bo2]).then((r) => r[0].n), 2, 'a member with no assignment sees every branch');
  eq(await rows(N, `select count(*)::int as n from public.orders where id in ($1, $2)`, [bo1, bo2]).then((r) => r[0].n), 2, 'a member assigned to both branches sees both');
  await as(A, `select public.update_staff_member($1, $2, null, null, $3::uuid[])`, [bizA, N, `{${br2}}`]);
  eq(await rows(N, `select id from public.orders where id in ($1, $2)`, [bo1, bo2]).then((r) => r.map((x) => x.id)), [bo2], 'an assigned member sees only that branch');
  eq(await as(N, `select public.can_access_branch($1)`, [br]), false, 'no access to the other branch');
  eq(await as(N, `select public.can_access_branch($1)`, [br2]), true, 'access to the assigned branch');
  eq(await as(A, `select public.can_access_branch($1)`, [br]), true, 'the owner reaches every branch');
  eq((await as(N, `select public.get_table_board($1)`, [br])).error, 'not_allowed', 'the table board of another branch is closed');
  await throws(() => as(N, `select public.set_order_status($1, 'confirmed')`, [bo1]), 'cannot move an order of another branch', 'access to this branch');
  await as(N, `select public.set_order_status($1, 'confirmed')`, [bo2]);
  eq(await val(`select status from public.orders where id = $1`, [bo2]), 'confirmed', 'can move an order of the own branch');
  await as(A, `select public.update_staff_member($1, $2, null, null, '{}'::uuid[])`, [bizA, N]);
  eq(await rows(N, `select count(*)::int as n from public.orders where id in ($1, $2)`, [bo1, bo2]).then((r) => r[0].n), 2, 'clearing the assignment gives every branch again');
  await q(`delete from public.orders where id in ($1, $2)`, [bo1, bo2]);

  // =========================================================================
  section('Phase 3: PIN lock');
  await throws(() => as(W, `select public.set_my_pin($1, '12')`, [bizA]), 'PIN must be 4 to 6 digits', 'digits');
  await throws(() => as(W, `select public.set_my_pin($1, 'abcd')`, [bizA]), 'PIN must be digits', 'digits');
  await throws(() => as(W, `select public.set_my_pin($1, '1111')`, [bizA]), 'a repeated PIN is refused', 'repeat');
  await throws(() => as(W, `select public.set_my_pin($1, '1234')`, [bizA]), 'a sequence is refused', 'sequence');
  await throws(() => as(B, `select public.set_my_pin($1, '4821')`, [bizA]), 'a stranger cannot set a PIN here', 'not part');
  await as(W, `select public.set_my_pin($1, '4821')`, [bizA]);
  eq(await as(W, `select public.get_my_access($1)`, [bizA]).then((a) => a.pin_set), true, 'PIN is set');
  const hash = await val(`select pin_hash from public.business_members where business_id = $1 and user_id = $2`, [bizA, W]);
  ok(!hash.includes('4821'), 'the PIN is not stored in clear');
  eq((await as(W, `select public.verify_my_pin($1, '4821')`, [bizA])).ok, true, 'right PIN unlocks');
  eq(await as(W, `select public.verify_my_pin($1, '0000')`, [bizA]).then((r) => [r.ok, r.error, r.attempts_left]), [false, 'wrong', 4], 'wrong PIN counts attempts');
  eq((await as(W, `select public.verify_my_pin($1, '4821')`, [bizA])).ok, true, 'a right PIN resets the count');
  for (let i = 0; i < 4; i++) await as(W, `select public.verify_my_pin($1, '0000')`, [bizA]);
  const lockedNow = await as(W, `select public.verify_my_pin($1, '0000')`, [bizA]);
  eq([lockedNow.ok, lockedNow.error], [false, 'locked'], 'five wrong tries lock the PIN');
  eq((await as(W, `select public.verify_my_pin($1, '4821')`, [bizA])).error, 'locked', 'even the right PIN waits while locked');
  await q(`update public.business_members set pin_locked_until = now() - interval '1 minute' where user_id = $1`, [W]);
  eq((await as(W, `select public.verify_my_pin($1, '4821')`, [bizA])).ok, true, 'after the wait the PIN works again');
  eq((await as(W, `select public.verify_my_pin($1, '4821')`, [bizB2])).error, 'no_pin', 'PINs belong to one business');
  await throws(() => as(M, `select public.reset_staff_pin($1, $2)`, [bizA, W]), 'a manager cannot reset a PIN', 'permission');
  await as(A, `select public.reset_staff_pin($1, $2)`, [bizA, W]);
  eq(await as(W, `select public.get_my_access($1)`, [bizA]).then((a) => a.pin_set), false, 'the owner can remove a PIN');
  await as(W, `select public.set_my_pin($1, '4821')`, [bizA]);
  await as(W, `select public.clear_my_pin($1)`, [bizA]);
  eq(await as(W, `select public.get_my_access($1)`, [bizA]).then((a) => a.pin_set), false, 'a member can remove their own PIN');
  await as(W, `select public.set_my_pin($1, '4821')`, [bizA]);
  await as(A, `select public.revoke_staff_sessions($1, $2)`, [bizA, W]);
  eq(await as(W, `select public.get_my_access($1)`, [bizA]).then((a) => [a.active, a.pin_set]), [true, false], 'signing a member out clears the PIN lock');
  await throws(() => as(A, `select public.revoke_staff_sessions($1, $2)`, [bizA, A]), 'the owner cannot be signed out from here', 'cannot');

  // =========================================================================
  section('Phase 3: activity log');
  const act = await as(A, `select public.get_staff_activity($1)`, [bizA]);
  ok(act.rows.length > 5, 'the activity log has entries');
  ok(act.rows.some((r) => r.action === 'staff.invited'), 'it records invitations');
  ok(act.rows.some((r) => r.action === 'staff.role_saved'), 'it records role changes');
  ok(act.rows.some((r) => r.action === 'staff.joined'), 'it records people joining');
  ok(act.rows.every((r, i, a) => i === 0 || a[i - 1].at >= r.at), 'newest first');
  eq((await as(W, `select public.get_staff_activity($1)`, [bizA])).error, 'not_allowed', 'a waiter cannot read the activity log');
  eq((await as(M, `select public.get_staff_activity($1)`, [bizA])).rows.length > 0, true, 'a manager can read it through reports');
  const byActor = await as(A, `select public.get_staff_activity($1, $2)`, [bizA, Z]);
  ok(byActor.rows.length > 0 && byActor.rows.every((r) => r.actor_id === Z), 'filter by person');
  eq((await as(A, `select public.get_staff_activity($1, null, null, null, 2, 0)`, [bizA])).rows.length, 2, 'paging limits the rows');
  eq(await rows(A, `select count(*)::int as n from public.staff_activity`).then((r) => r[0].n) > 0, true, 'the owner can read the table');
  eq(await rows(W, `select count(*)::int as n from public.staff_activity`).then((r) => r[0].n), 0, 'a waiter cannot read the table');
  await throws(() => rows(A, `insert into public.staff_activity (business_id, action) values ($1, 'x')`, [bizA]), 'nobody writes the activity log directly', 'permission');

  // =========================================================================
  section('Phase 3: prices and quick sold out');
  await rows(X, `update public.menu_items set price = 1 where id = $1`, [kebab]);
  eq(await val(`select price::float8 from public.menu_items where id = $1`, [kebab]), 300, 'price unchanged');
  await q(`insert into public.staff_roles (business_id, name, base_role, permissions) values ($1, 'Menu editor', 'manager', '{orders.operate,operations.manage}')`, [bizA]);
  const editorRole = await val(`select id from public.staff_roles where name = 'Menu editor'`);
  const E = await mkUser('editor@example.com');
  await q(`insert into public.business_members (business_id, user_id, role, custom_role_id) values ($1, $2, 'manager', $3)`, [bizA, E, editorRole]);
  await throws(() => rows(E, `update public.menu_items set price = 301 where id = $1`, [kebab]), 'a menu editor without price rights cannot change a price', 'price');
  await rows(E, `update public.menu_items set name_en = 'P3 Kebab' where id = $1`, [kebab]);
  await rows(M, `update public.menu_items set price = 310 where id = $1`, [kebab]);
  eq(await val(`select price::float8 from public.menu_items where id = $1`, [kebab]), 310, 'a manager can change a price');
  await rows(M, `update public.menu_items set price = 300 where id = $1`, [kebab]);
  await throws(() => rows(E, `update public.branch_item_settings set price = 5 where item_id = $1`, [kebab]).then(async () => {
    await q(`insert into public.branch_item_settings (branch_id, item_id, price) values ($1, $2, 290)`, [br, kebab]);
    await rows(E, `update public.branch_item_settings set price = 5 where item_id = $1 and branch_id = $2`, [kebab, br]);
  }), 'branch prices are guarded too', 'price');
  await q(`delete from public.branch_item_settings where item_id = $1`, [kebab]);

  eq(await as(K, `select public.set_dish_availability($1, true)`, [lassi]).then((r) => r.sold_out), true, 'the kitchen marks a dish sold out');
  const soldQuote = await asAnon(() => val(`select public.quote_order($1, 'takeaway', $2::jsonb)`, [br, J([L(lassi)])]));
  eq(soldQuote.issues.map((i) => i.code), ['sold_out'], 'customers cannot order it');
  const soldBoard = await as(K, `select public.get_availability_board($1)`, [br]);
  eq(soldBoard.items.find((i) => i.id === lassi).sold_out, true, 'the board shows it');
  eq(soldBoard.items.find((i) => i.id === biryani).sold_out, false, 'and other dishes as available');
  await as(K, `select public.set_dish_availability($1, true, now() + interval '2 hours', $2)`, [kebab, br]);
  eq((await as(K, `select public.get_availability_board($1)`, [br])).items.find((i) => i.id === kebab).branch_override, true, 'a branch only switch is separate');
  await as(K, `select public.set_dish_availability($1, false, null, $2)`, [kebab, br]);
  await throws(() => as(W, `select public.set_dish_availability($1, true)`, [naan]), 'a waiter cannot mark a dish sold out', 'permission');
  await as(K, `select public.set_dish_availability($1, false)`, [lassi]);
  eq((await asAnon(() => val(`select public.quote_order($1, 'takeaway', $2::jsonb)`, [br, J([L(lassi)])]))).ok, true, 'available again');
  ok((await as(A, `select public.get_staff_activity($1)`, [bizA])).rows.some((r) => r.action === 'menu.availability'), 'availability changes are logged');

  // =========================================================================
  section('Phase 3: floors and tables');
  const floorNames = await val(`select jsonb_agg(name_en order by name_en) from public.floors where branch_id = $1`, [br]);
  eq(floorNames, ['Ground', 'Rooftop'], 'zones typed on tables became floors');
  eq(await val(`select floor_id is not null from public.restaurant_tables where id = $1`, [t1]), true, 'the table points at its floor');
  eq(await val(`select floor_id is null from public.restaurant_tables where id = $1`, [t5]), true, 'a table with no zone has no floor');
  const ground = await val(`select id from public.floors where branch_id = $1 and name_en = 'Ground'`, [br]);
  const roof = await val(`select id from public.floors where branch_id = $1 and name_en = 'Rooftop'`, [br]);
  await rows(A, `update public.restaurant_tables set zone = 'Rooftop' where id = $1`, [t3]);
  eq(await val(`select floor_id from public.restaurant_tables where id = $1`, [t3]), roof, 'changing the zone moves the table to that floor');
  await rows(A, `update public.restaurant_tables set zone = 'Garden' where id = $1`, [t3]);
  eq(await val(`select name_en from public.floors where branch_id = $1 and name_en = 'Garden'`, [br]), 'Garden', 'a new zone creates a floor');
  await rows(A, `update public.restaurant_tables set floor_id = $2 where id = $1`, [t3, ground]);
  eq(await val(`select zone from public.restaurant_tables where id = $1`, [t3]), 'Ground', 'choosing a floor fills the zone text');
  await rows(A, `update public.restaurant_tables set zone = null where id = $1`, [t5]);
  const garden = await val(`select id from public.floors where branch_id = $1 and name_en = 'Garden'`, [br]);
  await rows(M, `insert into public.floors (branch_id, name_en, grid_cols, grid_rows) values ($1, 'Terrace', 10, 6)`, [br]);
  eq(await val(`select grid_cols from public.floors where name_en = 'Terrace'`), 10, 'a manager can add a floor');
  await throws(() => rows(W, `insert into public.floors (branch_id, name_en) values ($1, 'Nope')`, [br]), 'a waiter cannot add a floor', 'row-level security');
  await throws(() => rows(M, `insert into public.floors (branch_id, name_en) values ($1, 'terrace')`, [br]), 'floor names are unique per branch', 'duplicate');
  await throws(() => rows(M, `insert into public.floors (branch_id) values ($1)`, [br]), 'a floor needs a name', 'name');
  await throws(() => rows(M, `insert into public.floors (branch_id, name_en, grid_cols) values ($1, 'Tiny', 2)`, [br]), 'a grid cannot be tiny', 'check');
  eq(await rows(W, `select count(*)::int as n from public.floors where branch_id = $1`, [br]).then((r) => r[0].n) >= 4, true, 'staff can read the floors');
  eq(await rows(B, `select count(*)::int as n from public.floors`).then((r) => r[0].n), 0, 'strangers cannot');
  await rows(A, `delete from public.floors where id = $1`, [garden]);
  eq(await val(`select zone from public.restaurant_tables where id = $1`, [t3]), 'Ground', 'deleting an empty floor changes nothing');

  const terrace = await val(`select id from public.floors where name_en = 'Terrace'`);
  const lay = (items) => as(M, `select public.save_floor_layout($1, $2::jsonb)`, [br, J(items)]);
  await throws(() => as(W, `select public.save_floor_layout($1, '[]'::jsonb)`, [br]), 'a waiter cannot arrange the floor', 'permission');
  await lay([{ table_id: t1, floor_id: ground, pos_x: 0, pos_y: 0 }, { table_id: t2, floor_id: ground, pos_x: 2, pos_y: 0, shape: 'round' }, { table_id: t3, floor_id: ground, pos_x: 4, pos_y: 0, span_w: 2 }]);
  const planned = await rows(M, `select pos_x, pos_y, span_w, shape from public.restaurant_tables where id in ($1, $2, $3) order by name`, [t1, t2, t3]);
  eq(planned.map((p) => [p.pos_x, p.pos_y, p.span_w, p.shape]), [[0, 0, 1, 'square'], [2, 0, 1, 'round'], [4, 0, 2, 'square']], 'positions are saved');
  await throws(() => lay([{ table_id: t4, floor_id: ground, pos_x: 4, pos_y: 0 }]), 'tables cannot overlap', 'overlap');
  await throws(() => lay([{ table_id: t4, floor_id: ground, pos_x: 11, pos_y: 0, span_w: 2 }]), 'a table cannot stick out of the floor', 'outside');
  await throws(() => lay([{ table_id: t4, floor_id: terrace, pos_x: 9, pos_y: 5, span_h: 2 }]), 'nor below it', 'outside');
  await throws(() => lay([{ table_id: t4, pos_x: 1, pos_y: 1 }]), 'a placed table needs a floor', 'floor');
  await throws(() => lay([{ table_id: t4, floor_id: ground, pos_x: 1, pos_y: 1, shape: 'star' }]), 'unknown shape', 'shape');
  await throws(() => lay([{ table_id: t4, floor_id: ground, pos_x: 1, pos_y: 1, span_w: 9 }]), 'a table covers at most six cells', 'cells');
  await throws(() => lay([{ table_id: '00000000-0000-0000-0000-000000000000', floor_id: ground, pos_x: 1, pos_y: 1 }]), 'an unknown table is refused', 'no longer exists');
  eq(await val(`select pos_x from public.restaurant_tables where id = $1`, [t4]), null, 'a refused layout saves nothing');
  await lay([{ table_id: t4, floor_id: terrace, pos_x: 8, pos_y: 4 }]);
  await throws(() => rows(A, `update public.floors set grid_cols = 8 where id = $1`, [terrace]), 'a floor cannot shrink under its tables', 'inside');
  await rows(A, `update public.floors set grid_cols = 9, grid_rows = 5 where id = $1`, [terrace]);
  eq(await val(`select grid_cols from public.floors where id = $1`, [terrace]), 9, 'a floor can shrink to fit');
  await lay([{ table_id: t4, pos_x: null, pos_y: null }]);
  eq(await val(`select pos_x from public.restaurant_tables where id = $1`, [t4]), null, 'a table can leave the plan');
  await lay([{ table_id: t4, floor_id: roof, pos_x: 0, pos_y: 0 }]);

  // =========================================================================
  section('Phase 3: table board');
  let b = await board(W);
  eq(b.tables.length, 5, 'the board lists the active tables');
  ok(b.tables.every((t) => t.status === 'available'), 'every table starts available');
  eq(b.floors.map((x) => x.name_en).sort(), ['Ground', 'Rooftop', 'Terrace'], 'the board lists the floors');
  eq(tableOn(b, t1).pos_x, 0, 'the board carries the plan position');
  eq((await board(B)).error, 'not_allowed', 'a stranger gets nothing');
  eq((await asAnon(() => q(`select 1 as x`).then(() => 'ok'))), 'ok', 'anon session works');
  await throws(() => asAnon(() => q(`select public.get_table_board($1)`, [br])), 'anon cannot read the board', 'permission denied');

  await as(W, `select public.set_table_status($1, 'cleaning')`, [t1]);
  eq(tableOn(await board(W), t1).status, 'cleaning', 'a table can be marked as cleaning');
  await as(W, `select public.set_table_status($1, 'reserved', 'Rahman family', now() + interval '2 hours')`, [t1]);
  let t1row = tableOn(await board(W), t1);
  eq([t1row.status, t1row.manual_note], ['reserved', 'Rahman family'], 'or reserved with a note');
  ok(!!t1row.reserved_for, 'with the time');
  await as(W, `select public.set_table_status($1, 'available')`, [t1]);
  t1row = tableOn(await board(W), t1);
  eq([t1row.status, t1row.manual_note, t1row.reserved_for], ['available', null, null], 'available again clears the note');
  await throws(() => as(W, `select public.set_table_status($1, 'broken')`, [t1]), 'unknown status', 'choose');
  await throws(() => as(K, `select public.set_table_status($1, 'cleaning')`, [t1]), 'the kitchen cannot change tables', 'permission');
  await throws(() => as(B, `select public.set_table_status($1, 'cleaning')`, [t1]), 'a stranger cannot', 'permission');

  await throws(() => as(W, `select public.assign_table_waiter($1, $2)`, [t1, A]).then(() => null).then(() => as(W, `select public.assign_table_waiter($1, $2)`, [t1, B])), 'a waiter cannot be someone outside the team', 'team');
  await as(W, `select public.assign_table_waiter($1, $2)`, [t1, W2]);
  eq(tableOn(await board(W), t1).assigned_waiter_id, W2, 'a table has a default waiter');
  await as(W, `select public.assign_table_waiter($1, null)`, [t1]);
  eq(tableOn(await board(W), t1).assigned_waiter_id, null, 'and it can be cleared');
  await as(A, `select public.assign_table_waiter($1, $2)`, [t1, W2]);

  // =========================================================================
  section('Phase 3: staff orders');
  const uuid = (n) => `00000000-0000-4000-8000-${String(n).padStart(12, '0')}`;
  await throws(() => staffOrder(K, 'dine_in', [L(biryani)], { table_id: t1 }), 'the kitchen cannot take orders', 'permission');
  await throws(() => staffOrder(B, 'dine_in', [L(biryani)], { table_id: t1 }), 'a stranger cannot take orders', 'permission');
  let r = await staffOrder(W, 'dine_in', [L(biryani)]);
  eq([r.ok, r.blockers], [false, ['table_required']], 'dine-in needs a table');
  r = await staffOrder(W, 'dine_in', [L(biryani)], { table_id: uuid(1) });
  eq(r.blockers, ['table_invalid'], 'an unknown table is refused');
  r = await staffOrder(W, 'dine_in', [], { table_id: t1 });
  eq(r.blockers, ['empty_cart'], 'an empty order is refused');
  r = await staffOrder(W, 'dine_in', [L(uuid(2))], { table_id: t1 });
  eq(r.issues.map((i) => i.code), ['item_removed'], 'an unknown dish is refused');
  await as(K, `select public.set_dish_availability($1, true)`, [lassi]);
  r = await staffOrder(W, 'dine_in', [L(lassi)], { table_id: t1 });
  eq(r.issues.map((i) => i.code), ['sold_out'], 'a sold out dish is refused for staff too');
  await as(K, `select public.set_dish_availability($1, false)`, [lassi]);
  r = await staffOrder(W, 'dine_in', [L(biryani)], { table_id: t1, guests: 0 });
  eq(r.blockers, ['guests_invalid'], 'guests must make sense');
  r = await staffOrder(W, 'dine_in', [L(biryani)], { table_id: t1, scheduled_for: '2030-01-01T10:00:00Z' });
  ok(r.blockers.includes('schedule_not_allowed'), 'dine-in cannot be scheduled');
  r = await staffOrder(W, 'delivery', [L(biryani)]);
  ok(['type_disabled', 'name_required', 'phone_required', 'address_required'].every((c) => r.blockers.includes(c)), 'delivery needs the customer details and an enabled branch');
  r = await staffOrder(W, 'takeaway', [L(biryani)], { customer_phone: '123' });
  eq(r.blockers, ['phone_invalid'], 'a bad phone number is refused');

  // The quote the builder shows is the one the order is saved with.
  const quote = await as(W, `select public.quote_staff_order($1, 'dine_in', $2::jsonb)`, [br, J([L(biryani, 2), L(naan)])]);
  eq([quote.ok, quote.total, quote.blockers], [true, 850, []], 'the builder quote matches the saved order total');
  const quoteBad = await as(W, `select public.quote_staff_order($1, 'dine_in', $2::jsonb)`, [br, J([])]);
  eq([quoteBad.ok, quoteBad.blockers], [false, ['empty_cart']], 'an empty quote says so');
  await throws(() => as(K, `select public.quote_staff_order($1, 'dine_in', $2::jsonb)`, [br, J([L(biryani)])]), 'the kitchen cannot quote staff orders', 'permission');
  await throws(() => as(B, `select public.quote_staff_order($1, 'dine_in', $2::jsonb)`, [br, J([L(biryani)])]), 'a stranger cannot quote staff orders', 'permission');

  const rid = '11111111-1111-4111-8111-111111111111';
  const o1 = await mkStaff(W, 'dine_in', [L(biryani, 2), L(naan)], { table_id: t1, guests: 3, note: 'Less spicy', client_request_id: rid });
  eq(o1.total, 850, 'a staff order is priced like any other');
  const dup = await staffOrder(W, 'dine_in', [L(biryani, 2), L(naan)], { table_id: t1, client_request_id: rid });
  eq([dup.ok, dup.duplicate, dup.order.id], [true, true, o1.id], 'the same request twice gives the same order');
  const ro1 = await one(`select status, source, created_by, accepted_by, confirmed_at is not null as confirmed, session_id, guests, table_name, payment_status from public.orders where id = $1`, [o1.id]);
  eq([ro1.status, ro1.source, ro1.created_by, ro1.accepted_by, ro1.confirmed, ro1.guests, ro1.table_name, ro1.payment_status],
    ['confirmed', 'staff', W, W, true, 3, 'P3-01', 'unpaid'], 'it starts accepted, with who took it');
  ok(!!ro1.session_id && ro1.session_id === o1.session, 'it opened a sitting at the table');
  eq(await val(`select kind from public.order_events where order_id = $1 order by seq limit 1`, [o1.id]), 'placed', 'the timeline starts with the order being taken');
  let s1 = await sessionOf(W, o1.session);
  eq([s1.session.status, s1.session.guests, s1.session.waiter_id, s1.session.source, s1.money.total, s1.money.due], ['open', 3, W2, 'staff', 850, 850], 'the sitting carries guests, the table default waiter and the bill');
  b = await board(W);
  eq(tableOn(b, t1).status, 'occupied', 'the table is occupied');
  eq([tableOn(b, t1).session.order_count, tableOn(b, t1).session.due, tableOn(b, t1).session.waiter_name !== undefined], [1, 850, true], 'the board shows the bill');
  // Another order for the same table joins the same sitting, even from the customer's phone.
  const tokT1 = await tokOf(t1);
  const tokT5 = await tokOf(t5);
  const cust = await asAnon(() => val(`select public.place_order(p_branch_id => $1, p_order_type => 'dine_in', p_lines => $2::jsonb, p_qr_token => $3)`, [br, J([L(lassi, 2)]), tokT1]));
  ok(cust.ok, 'a customer can order from the same table');
  eq(await val(`select session_id from public.orders where id = $1`, [cust.order.id]), o1.session, 'and joins the same sitting');
  const cust2 = await asAnon(() => val(`select public.place_order(p_branch_id => $1, p_order_type => 'dine_in', p_lines => $2::jsonb, p_qr_token => $3)`, [br, J([L(naan)]), tokT5]));
  const s5 = await val(`select session_id from public.orders where id = $1`, [cust2.order.id]);
  ok(!!s5 && s5 !== o1.session, 'another table gets its own sitting');
  eq(await val(`select source from public.table_sessions where id = $1`, [s5]), 'customer', 'a sitting opened by a customer order says so');
  eq(await val(`select waiter_id from public.table_sessions where id = $1`, [s5]), null, 'and has no waiter yet');
  s1 = await sessionOf(W, o1.session);
  eq([s1.orders.length, s1.money.total], [2, 850 + num(cust.order.total)], 'the bill adds both orders');

  // Add dishes
  await throws(() => as(K, `select public.add_order_items($1, $2::jsonb)`, [o1.id, J([L(lassi)])]), 'the kitchen cannot add items', 'not found');
  await throws(() => as(W, `select public.add_order_items($1, $2::jsonb)`, [o1.id, J([])]), 'adding nothing is refused', 'at least one');
  await as(K, `select public.set_dish_availability($1, true)`, [lassi]);
  await throws(() => as(W, `select public.add_order_items($1, $2::jsonb)`, [o1.id, J([L(lassi)])]), 'a sold out dish cannot be added', 'sold out');
  await as(K, `select public.set_dish_availability($1, false)`, [lassi]);
  const added = await as(W, `select public.add_order_items($1, $2::jsonb, 'Guest asked for a drink')`, [o1.id, J([L(lassi, 1, [], 'No sugar')])]);
  eq([num(added.order.total), added.items.length, added.items[2].is_addition, added.items[2].note, added.items[0].is_addition], [950, 3, true, 'No sugar', false], 'the new dish joins the order and the total follows');
  eq(await val(`select kind from public.order_events where order_id = $1 order by seq desc limit 1`, [o1.id]), 'item', 'the timeline shows it');
  eq(await val(`select amount_paid::float8 from public.orders where id = $1`, [o1.id]), 0, 'nothing was paid by adding');
  await status(C, o1.id, 'preparing');
  await as(C, `select public.add_order_items($1, $2::jsonb)`, [o1.id, J([L(naan)])]);
  eq(await val(`select total::float8 from public.orders where id = $1`, [o1.id]), 1000, 'a dish can still be added while it is being prepared');
  await status(K, o1.id, 'ready');
  await throws(() => as(W, `select public.add_order_items($1, $2::jsonb)`, [o1.id, J([L(naan)])]), 'a ready order takes no more dishes', 'new order');

  // Who looks after the order
  await throws(() => as(W, `select public.assign_order($1, $2)`, [o1.id, B]), 'only the team can be assigned', 'team');
  const asg = await as(W, `select public.assign_order($1, $2)`, [o1.id, W2]);
  eq(asg.order.assigned_to, W2, 'an order can be assigned');
  eq(typeof asg.order.assigned_to_name, 'string', 'with the name');
  const un = await as(W, `select public.assign_order($1, null)`, [o1.id]);
  eq(un.order.assigned_to, null, 'and unassigned');
  await as(W, `select public.assign_order($1, $2)`, [o1.id, W2]);
  await throws(() => as(B, `select public.assign_order($1, $2)`, [o1.id, W]), 'a stranger cannot assign', 'not found');

  // =========================================================================
  section('Phase 3: paying the table bill');
  // Fresh table for clean numbers.
  const oA = await mkStaff(W, 'dine_in', [L(biryani), L(naan, 2)], { table_id: t2 });           // 500
  const oB = await mkStaff(W, 'dine_in', [L(kebab)], { table_id: t2 });                          // 300
  eq(oB.session, oA.session, 'two orders for one table share the bill');
  const S2 = oA.session;
  await throws(() => as(W, `select public.record_session_payment($1, 'cash', 100)`, [S2]), 'a waiter cannot take payments', 'permission');
  await throws(() => as(B, `select public.record_session_payment($1, 'cash', 100)`, [S2]), 'a stranger cannot', 'not found');
  await throws(() => as(C, `select public.record_session_payment($1, 'cash', 0)`, [S2]), 'an amount is needed', 'amount');
  await throws(() => as(C, `select public.record_session_payment($1, 'bitcoin', 100)`, [S2]), 'unknown method', 'how');
  await throws(() => as(C, `select public.record_session_payment($1, 'card', 100)`, [S2]), 'card needs a reference', 'reference');
  await throws(() => as(C, `select public.record_session_payment($1, 'cash', 100, null, 50)`, [S2]), 'cash handed over cannot be less', 'less');
  await throws(() => as(C, `select public.record_session_payment($1, 'cash', 801)`, [S2]), 'more than the bill is refused', 'more than');
  let sv = await as(C, `select public.record_session_payment($1, 'cash', 200, null, 500)`, [S2]);
  eq([sv.money.paid, sv.money.due, sv.payments.length], [200, 600, 1], 'a part payment lands on the oldest order');
  const p1 = await one(`select amount::float8 as amount, tendered::float8 as tendered, change_given::float8 as change, received_by, order_id from public.payments where order_id = $1`, [oA.id]);
  eq([p1.amount, p1.tendered, p1.change, p1.received_by], [200, 500, 300, C], 'cash handed over and change are recorded');
  eq(await val(`select payment_status from public.orders where id = $1`, [oA.id]), 'partially_paid', 'the order shows part paid');
  eq(await val(`select payment_status from public.orders where id = $1`, [oB.id]), 'unpaid', 'the next one is untouched');
  sv = await as(C, `select public.record_session_payment($1, 'card', 400, 'TX-1')`, [S2]);
  eq([sv.money.paid, sv.money.due, sv.payments.length], [600, 200, 3], 'one payment can settle one order and start the next');
  eq(await val(`select payment_status from public.orders where id = $1`, [oA.id]), 'paid', 'the first order is paid');
  eq(await val(`select amount_paid::float8 from public.orders where id = $1`, [oB.id]), 100, 'the second has its share');
  sv = await as(M, `select public.record_session_payment($1, 'mfs', 200, 'BKASH-9')`, [S2]);
  eq([sv.money.paid, sv.money.due], [800, 0], 'a manager settles the rest');
  eq(await val(`select count(*)::int from public.payments where order_id in ($1, $2) and status = 'succeeded'`, [oA.id, oB.id]), 4, 'every payment is on an order');
  eq(await val(`select sum(amount)::float8 from public.payments where order_id in ($1, $2)`, [oA.id, oB.id]), 800, 'and they add up to the bill');
  await throws(() => as(C, `select public.record_session_payment($1, 'cash', 1)`, [S2]), 'nothing is left to pay', 'more than');
  eq((await sessionOf(C, S2)).orders.every((o) => o.payment_status === 'paid'), true, 'both orders are paid');
  // Finishing the orders clears the table by itself.
  for (const to of ['preparing', 'ready']) { await status(K, oA.id, to); await status(K, oB.id, to); }
  await status(W, oA.id, 'served');
  eq(await val(`select status from public.orders where id = $1`, [oA.id]), 'completed', 'a served and paid order is completed');
  eq(await val(`select status from public.table_sessions where id = $1`, [S2]), 'open', 'the sitting stays open while an order is still going');
  await status(W, oB.id, 'served');
  const closed2 = await sessionOf(C, S2);
  eq([closed2.session.status, closed2.session.close_reason], ['closed', 'Bill settled'], 'the last order settled closes the sitting');
  eq(tableOn(await board(W), t2).status, 'cleaning', 'and the table waits to be cleaned');
  await throws(() => as(C, `select public.record_session_payment($1, 'cash', 1)`, [S2]), 'a closed sitting takes no payment', 'closed');
  await as(W, `select public.set_table_status($1, 'available')`, [t2]);
  eq(tableOn(await board(W), t2).status, 'available', 'the table is free after cleaning');
  eq(await val(`select count(*)::int from public.table_session_tables where session_id = $1 and is_open`, [S2]), 0, 'the sitting holds no table any more');

  // =========================================================================
  section('Phase 3: split the bill by item');
  await setSet(br, { tax_rate: 7.5, service_charge_rate: 5 });
  const oC = await mkStaff(W, 'dine_in', [L(lassi), L(naan), L(naan)], { table_id: t2 });
  eq(oC.total, 225.75, 'service charge and tax are on the order');
  const S3 = oC.session;
  const lines = (await sessionOf(W, S3)).orders[0].items;
  const [lL, lN1, lN2] = lines.map((x) => x.id);
  await throws(() => as(W, `select public.record_items_payment($1, $2::uuid[], 'cash')`, [S3, `{${lL}}`]), 'a waiter cannot take payments', 'permission');
  await throws(() => as(C, `select public.record_items_payment($1, '{}'::uuid[], 'cash')`, [S3]), 'choose items', 'choose');
  const qt = await as(C, `select public.quote_items_payment($1, $2::uuid[])`, [S3, `{${lL}}`]);
  eq(qt.amount, 112.88, 'a guest pays the dish plus a share of charge and tax');
  const qt2 = await as(C, `select public.quote_items_payment($1, $2::uuid[])`, [S3, `{${lL},${lN1}}`]);
  eq(qt2.amount, 169.31, 'a quote for two dishes is worked out on both together');
  sv = await as(C, `select public.record_items_payment($1, $2::uuid[], 'cash', null, 120)`, [S3, `{${lL}}`]);
  eq([sv.money.paid, sv.money.due], [112.88, 112.87], 'the first guest pays');
  eq(await val(`select change_given::float8 from public.payments where order_id = $1`, [oC.id]), 7.12, 'with change');
  eq(sv.orders[0].items.map((x) => x.settled), [true, false, false], 'the paid dish is marked');
  await throws(() => as(C, `select public.record_items_payment($1, $2::uuid[], 'cash')`, [S3, `{${lL}}`]), 'a dish cannot be paid twice', 'already paid');
  await throws(() => as(C, `select public.edit_order_items($1, $2::jsonb, 'oops')`, [oC.id, J([{ line_id: lL, quantity: 0 }])]), 'a paid dish cannot be removed', 'already been paid');
  await throws(() => as(C, `select public.record_items_payment($1, $2::uuid[], 'card')`, [S3, `{${lN1}}`]), 'card needs a reference', 'reference');
  sv = await as(C, `select public.record_items_payment($1, $2::uuid[], 'card', 'POS-7')`, [S3, `{${lN1}}`]);
  eq([sv.money.paid, sv.money.due], [169.32, 56.43], 'the second guest pays');
  const last = await as(C, `select public.quote_items_payment($1, $2::uuid[])`, [S3, `{${lN2}}`]);
  eq(last.amount, 56.43, 'the last dish takes exactly what is left, so the bill closes to the cent');
  sv = await as(C, `select public.record_items_payment($1, $2::uuid[], 'mfs', 'NAGAD-3')`, [S3, `{${lN2}}`]);
  eq([sv.money.paid, sv.money.due], [225.75, 0], 'the third guest pays and nothing is left');
  eq(await val(`select payment_status from public.orders where id = $1`, [oC.id]), 'paid', 'the order is paid');
  eq(await val(`select count(*)::int from public.payments where order_id = $1`, [oC.id]), 3, 'one payment per guest');
  eq(await val(`select count(*)::int from public.order_items where order_id = $1 and settled_payment_id is not null`, [oC.id]), 3, 'every dish points at the payment that settled it');
  // A split across two orders at once
  const oD = await mkStaff(W, 'dine_in', [L(kebab)], { table_id: t3 });
  const oE = await mkStaff(W, 'dine_in', [L(biryani)], { table_id: t3 });
  const S4 = oD.session;
  const lines4 = (await sessionOf(W, S4)).orders.flatMap((x) => x.items.map((i) => i.id));
  const both = await as(C, `select public.quote_items_payment($1, $2::uuid[])`, [S4, `{${lines4.join(',')}}`]);
  eq([both.parts.length, both.amount], [2, oD.total + oE.total], 'chosen dishes from two orders are paid together');
  sv = await as(C, `select public.record_items_payment($1, $2::uuid[], 'cash')`, [S4, `{${lines4.join(',')}}`]);
  eq(sv.money.due, 0, 'one payment settles both');
  eq(await val(`select count(*)::int from public.payments where order_id in ($1, $2)`, [oD.id, oE.id]), 2, 'each order has its own payment row');
  await setSet(br, { tax_rate: 0, service_charge_rate: 0 });

  // Clean up the tables used so far.
  const cancelAll = async (session) => {
    for (const o of (await sessionOf(A, session)).orders) {
      if (!['completed', 'cancelled'].includes(o.status)) {
        await status(C, o.id, 'cancelled', 'Test cleanup').catch(async () => {
          // A served order is finished instead.
          for (const to of ['served']) await status(C, o.id, to).catch(() => null);
        });
      }
    }
  };
  for (const to of ['preparing', 'ready']) { await status(K, oD.id, to); await status(K, oE.id, to); }
  await status(W, oD.id, 'served');
  await status(W, oE.id, 'served');
  eq(await val(`select status from public.table_sessions where id = $1`, [S4]), 'closed', 'a paid sitting closes when its orders end');
  await as(W, `select public.set_table_status($1, 'available')`, [t3]);

  // =========================================================================
  section('Phase 3: seating, merging and moving tables');
  const t6 = await mkTable(br, 'P3-06', 'Ground');
  await throws(() => as(K, `select public.open_table_session($1, 2)`, [t6]), 'the kitchen cannot seat guests', 'permission');
  await throws(() => as(W, `select public.open_table_session($1, 0)`, [t6]), 'guests must make sense', 'guests');
  await throws(() => as(W, `select public.open_table_session($1, 2, $2)`, [t6, B]), 'the waiter must be on the team', 'team');
  const seat = await as(W, `select public.open_table_session($1, 2)`, [t6]);
  eq([seat.session.status, seat.session.guests, seat.session.waiter_id, seat.session.source], ['open', 2, W, 'staff'], 'seating guests opens a sitting; a waiter who seats them looks after them');
  eq(tableOn(await board(W), t6).status, 'occupied', 'the table shows as occupied with no orders yet');
  await throws(() => as(W, `select public.open_table_session($1, 2)`, [t6]), 'a seated table cannot be seated again', 'already');
  await throws(() => as(W, `select public.set_table_status($1, 'cleaning')`, [t6]), 'a seated table cannot be marked cleaning', 'seated');
  await throws(() => rows(A, `delete from public.restaurant_tables where id = $1`, [t6]), 'a table with guests cannot be deleted', 'seated');
  const upd = await as(W, `select public.update_table_session($1, 4, $2, 'Birthday')`, [seat.session.id, W2]);
  eq([upd.session.guests, upd.session.waiter_id, upd.session.note], [4, W2, 'Birthday'], 'guests, waiter and note can change');
  const clr = await as(W, `select public.update_table_session($1, null, null, null, true)`, [seat.session.id]);
  eq(clr.session.waiter_id, null, 'the waiter can be removed');
  await as(W, `select public.close_table_session($1, 'Guests left')`, [seat.session.id]);
  eq(tableOn(await board(W), t6).status, 'cleaning', 'clearing a table leaves it to be cleaned');
  await throws(() => as(W, `select public.update_table_session($1, 3)`, [seat.session.id]), 'a closed sitting cannot change', 'closed');
  await rows(A, `delete from public.restaurant_tables where id = $1`, [t6]);
  eq(await val(`select table_id is null and table_name = 'P3-06' from public.table_sessions where id = $1`, [seat.session.id]), true, 'history keeps the table name after the table is deleted');

  // Merge a free table, and a table with its own bill
  const oF = await mkStaff(W, 'dine_in', [L(kebab)], { table_id: t4 });                         // own sitting on t4
  const Sa = o1.session;                                                                        // t1 (several orders)
  await throws(() => as(K, `select public.merge_table_into_session($1, $2)`, [Sa, t4]), 'the kitchen cannot merge', 'permission');
  await throws(() => as(W, `select public.merge_table_into_session($1, $2)`, [Sa, t1]), 'a table cannot join itself twice', 'already');
  let mg = await as(W, `select public.merge_table_into_session($1, $2)`, [Sa, t4]);
  eq(mg.tables.filter((x) => x.is_open).map((x) => x.name).sort(), ['P3-01', 'P3-04'], 'tables are joined into one sitting');
  eq(mg.orders.some((x) => x.id === oF.id), true, 'the other bill moved over');
  eq(await val(`select status from public.table_sessions where id = $1`, [oF.session]), 'merged', 'the other sitting is marked merged');
  eq(await val(`select merged_into from public.table_sessions where id = $1`, [oF.session]), Sa, 'and points to the new one');
  eq(await val(`select session_id from public.orders where id = $1`, [oF.id]), Sa, 'the order follows');
  b = await board(W);
  eq([tableOn(b, t4).status, tableOn(b, t4).session.id], ['occupied', Sa], 'both tables show the same sitting');
  eq(tableOn(b, t4).session.tables.sort(), ['P3-01', 'P3-04'], 'the board lists the tables of the sitting');
  mg = await as(W, `select public.merge_table_into_session($1, $2)`, [Sa, t6 === t1 ? t2 : t2]);
  eq(mg.tables.filter((x) => x.is_open).length, 3, 'a free table can join too');
  ok((await as(A, `select public.get_table_session($1)`, [Sa])).orders.length >= 3, 'the bill holds every order');
  await throws(() => as(W, `select public.release_session_table($1, $2)`, [Sa, t5]), 'a table that is not in the sitting cannot be released', 'not part');
  const rel = await as(W, `select public.release_session_table($1, $2)`, [Sa, t4]);
  eq(rel.tables.filter((x) => x.is_open).map((x) => x.name).sort(), ['P3-01', 'P3-02'], 'a table can leave the sitting');
  eq(tableOn(await board(W), t4).status, 'cleaning', 'and waits to be cleaned');
  await as(W, `select public.set_table_status($1, 'available')`, [t4]);
  await throws(() => as(W, `select public.transfer_session_table($1, $2, $3)`, [Sa, t1, t1]), 'moving to the same table is refused', 'different');
  await throws(() => as(W, `select public.transfer_session_table($1, $2, $3)`, [Sa, t1, t5]), 'moving to an occupied table is refused', 'not free');
  await throws(() => as(W, `select public.transfer_session_table($1, $2, $3)`, [Sa, t4, t3]), 'the guests must be at the table they leave', 'not at');
  await throws(() => as(K, `select public.transfer_session_table($1, $2, $3)`, [Sa, t1, t3]), 'the kitchen cannot move guests', 'permission');
  const mv = await as(W, `select public.transfer_session_table($1, $2, $3)`, [Sa, t1, t3]);
  eq(mv.tables.filter((x) => x.is_open).map((x) => x.name).sort(), ['P3-02', 'P3-03'], 'guests move to another free table');
  eq(await val(`select table_name from public.orders where id = $1`, [o1.id]), 'P3-03', 'their orders follow the table');
  eq(await val(`select table_name from public.table_sessions where id = $1`, [Sa]), 'P3-03', 'the sitting follows the table');
  eq(tableOn(await board(W), t1).status, 'cleaning', 'the old table waits to be cleaned');
  ok((await as(A, `select jsonb_agg(message) from public.order_events where order_id = $1 and kind = 'table'`, [o1.id])).some((m) => m.includes('Moved from table P3-01 to P3-03')), 'the timeline says where they went');
  await as(W, `select public.set_table_status($1, 'available')`, [t1]);
  // release the main table of a sitting
  await as(W, `select public.release_session_table($1, $2)`, [Sa, t3]);
  eq(await val(`select table_name from public.table_sessions where id = $1`, [Sa]), 'P3-02', 'the sitting moves its main table when that one leaves');
  await throws(() => as(W, `select public.release_session_table($1, $2)`, [Sa, t2]), 'the last table cannot be released', 'only table');
  await as(W, `select public.set_table_status($1, 'available')`, [t3]);
  await throws(() => as(W, `select public.close_table_session($1)`, [Sa]), 'a table with open orders cannot be cleared', 'open orders');
  await cancelAll(Sa);
  eq(await val(`select status from public.table_sessions where id = $1`, [Sa]), 'open', 'cancelled orders alone do not close a sitting');
  await as(W, `select public.close_table_session($1)`, [Sa]);
  eq(await val(`select status from public.table_sessions where id = $1`, [Sa]), 'closed', 'it can then be cleared');
  await as(W, `select public.set_table_status($1, 'available')`, [t2]);
  // the customer's sitting on t5
  await cancelAll(s5);
  await as(W, `select public.close_table_session($1)`, [s5]);
  await as(W, `select public.set_table_status($1, 'available')`, [t5]);
  ok((await board(W)).tables.every((t) => t.status === 'available'), 'every table is free again');

  // =========================================================================
  section('Phase 3: call waiter and request bill');
  const tokT4 = await tokOf(t4);
  const tokT3 = await tokOf(t3);
  const svc = (qr = null, ord = null) => asAnon(() => val(`select public.get_table_service($1, $2)`, [qr, ord]));
  const ask = (kind, qr = null, ord = null) => asAnon(() => val(`select public.create_service_request($1, $2, $3)`, [kind, qr, ord]));
  let sv0 = await svc(tokT4);
  eq([sv0.available, sv0.call_waiter, sv0.request_bill, sv0.has_bill, sv0.open, sv0.table_name], [true, true, true, false, [], 'P3-04'], 'a table QR can call the waiter');
  eq(await svc('nope'), { available: false }, 'an unknown code has no service');
  eq(await svc(), { available: false }, 'and so does nothing at all');
  const call1 = await ask('call_waiter', tokT4);
  eq([call1.ok, call1.duplicate, call1.request.status], [true, false, 'open'], 'the customer calls the waiter');
  const call2 = await ask('call_waiter', tokT4);
  eq([call2.ok, call2.duplicate, call2.request.id], [true, true, call1.request.id], 'asking twice keeps one request');
  eq((await svc(tokT4)).open.map((x) => x.kind), ['call_waiter'], 'the customer sees that the waiter was called');
  eq((await ask('request_bill', tokT4)).error, 'no_bill', 'there is no bill to ask for yet');
  eq((await ask('dance', tokT4)).error, 'invalid', 'unknown request');
  eq((await ask('call_waiter', 'nope')).error, 'table_not_found', 'unknown table code');
  eq((await ask('call_waiter')).error, 'table_not_found', 'no code at all');
  const lst = await as(W, `select public.list_service_requests($1)`, [br]);
  eq([lst.length, lst[0].table_name, lst[0].kind], [1, 'P3-04', 'call_waiter'], 'staff see the request');
  eq(tableOn(await board(W), t4).requests.length, 1, 'and the table shows it');
  eq(await as(B, `select public.list_service_requests($1)`, [br]), [], 'a stranger sees nothing');
  await setSet(br, { call_waiter_enabled: false });
  await as(W, `select public.update_service_request($1, 'done')`, [call1.request.id]);
  eq((await ask('call_waiter', tokT4)).error, 'disabled', 'the restaurant can switch calling off');
  await setSet(br, { call_waiter_enabled: true });
  await setSet(br, { request_bill_enabled: false });
  eq((await ask('request_bill', tokT4)).error, 'disabled', 'and asking for the bill');
  await setSet(br, { request_bill_enabled: true });

  const oBill = await asAnon(() => val(`select public.place_order(p_branch_id => $1, p_order_type => 'dine_in', p_lines => $2::jsonb, p_qr_token => $3)`, [br, J([L(biryani)]), tokT4]));
  const billSession = await val(`select session_id from public.orders where id = $1`, [oBill.order.id]);
  eq((await svc(tokT4)).has_bill, true, 'a table with an order has a bill');
  const rb = await ask('request_bill', null, oBill.order.public_token);
  eq([rb.ok, rb.request.kind], [true, 'request_bill'], 'the customer asks for the bill from their order page');
  const bs = await sessionOf(W, billSession);
  eq([bs.session.bill_requested_by, !!bs.session.bill_requested_at, bs.requests.length], ['customer', true, 1], 'the sitting remembers it');
  eq(tableOn(await board(W), t4).status, 'bill_requested', 'the table shows that the bill was asked for');
  const wb = await as(W, `select public.get_waiter_board($1)`, [br]);
  eq([wb.bills.length, wb.bills[0].requested_by, wb.requests.length], [1, 'customer', 1], 'the waiter board lists the bill');
  await throws(() => as(K, `select public.update_service_request($1, 'acknowledged')`, [rb.request.id]), 'the kitchen cannot answer requests', 'not found');
  await throws(() => as(B, `select public.update_service_request($1, 'acknowledged')`, [rb.request.id]), 'a stranger cannot', 'not found');
  await throws(() => as(W, `select public.update_service_request($1, 'weird')`, [rb.request.id]), 'unknown status', 'valid');
  await as(W, `select public.update_service_request($1, 'acknowledged')`, [rb.request.id]);
  eq(await val(`select status from public.service_requests where id = $1`, [rb.request.id]), 'acknowledged', 'staff acknowledge a request');
  eq(await val(`select bill_presented_at is not null from public.table_sessions where id = $1`, [billSession]), true, 'acknowledging a bill request marks the bill as brought');
  await as(W, `select public.update_service_request($1, 'done')`, [rb.request.id]);
  eq(await as(W, `select public.update_service_request($1, 'cancelled')`, [rb.request.id]), { ok: true }, 'answering a finished request is harmless');
  eq(await val(`select status from public.service_requests where id = $1`, [rb.request.id]), 'done', 'and changes nothing');
  await as(W, `select public.set_bill_requested($1, false)`, [billSession]);
  eq(tableOn(await board(W), t4).status, 'occupied', 'clearing the bill request frees the status');
  const sb = await as(W, `select public.set_bill_requested($1, true)`, [billSession]);
  eq(sb.session.bill_requested_by, 'staff', 'staff can mark the bill as asked for');
  await throws(() => as(K, `select public.set_bill_requested($1, true)`, [billSession]), 'the kitchen cannot', 'permission');
  // Too many requests in a short time
  for (let i = 0; i < 8; i++) {
    const x = await ask('call_waiter', tokT3);
    if (!x.ok) throw new Error(`request ${i} failed: ${J(x)}`);
    await as(W, `select public.update_service_request($1, 'done')`, [x.request.id]);
  }
  eq((await ask('call_waiter', tokT3)).error, 'too_many', 'a table cannot flood the waiters');
  await q(`delete from public.service_requests where table_id = $1`, [t3]);

  // Waiter board and performance
  const oW2 = await mkStaff(W2, 'dine_in', [L(naan)], { table_id: t5 });
  eq(await val(`select waiter_id from public.table_sessions where id = $1`, [oW2.session]), W2, 'a waiter who takes the first order looks after the table');
  let wb2 = await as(W2, `select public.get_waiter_board($1)`, [br]);
  eq([wb2.me, wb2.my_table_ids.includes(t5), wb2.ready], [W2, true, []], 'the waiter board lists my tables');
  await status(K, oW2.id, 'preparing');
  await status(K, oW2.id, 'ready');
  wb2 = await as(W2, `select public.get_waiter_board($1)`, [br]);
  eq([wb2.ready.length, wb2.ready[0].table_name, wb2.ready[0].item_count], [1, 'P3-05', 1], 'ready orders wait to be served');
  eq((await as(W, `select public.get_waiter_board($1)`, [br])).ready.length, 1, 'every waiter sees them');
  eq((await as(W, `select public.get_waiter_board($1)`, [br])).my_table_ids.includes(t5), false, 'but only my tables are mine');
  await status(W2, oW2.id, 'served');
  eq((await as(W2, `select public.get_waiter_board($1)`, [br])).ready, [], 'served orders leave the list');
  eq((await as(B, `select public.get_waiter_board($1)`, [br])).error, 'not_allowed', 'a stranger gets nothing');
  const perf = await as(A, `select public.get_waiter_performance($1)`, [bizA]);
  const pw = perf.rows.find((x) => x.user_id === W);
  ok(pw && pw.orders_taken >= 3 && pw.sales_taken > 0, 'performance counts orders taken');
  ok(pw.orders_served >= 2 && pw.avg_serve_minutes !== null, 'and orders served with the time it took');
  ok(perf.rows.find((x) => x.user_id === W2).tables >= 1, 'and tables looked after');
  eq((await as(M, `select public.get_waiter_performance($1)`, [bizA])).rows.length > 0, true, 'a manager can read it');
  eq((await as(W, `select public.get_waiter_performance($1)`, [bizA])).error, 'not_allowed', 'a waiter cannot');
  // clean up
  await cancelAll(billSession);
  await as(W, `select public.close_table_session($1)`, [billSession]);
  await as(W, `select public.set_table_status($1, 'available')`, [t4]);

  // =========================================================================
  section('Phase 3: kitchen stations');
  const mkStation = (uid, name) => rows(uid, `insert into public.kitchen_stations (branch_id, name_en, color) values ($1, $2, '#C2410C') returning id`, [br, name]).then((r) => r[0].id);
  await throws(() => mkStation(W, 'Nope'), 'a waiter cannot add a station', 'row-level security');
  const grill = await mkStation(M, 'Grill');
  const main = await mkStation(M, 'Main kitchen');
  const bar = await mkStation(M, 'Bar');
  await throws(() => mkStation(M, 'grill'), 'station names are unique per branch', 'duplicate');
  const setStation = (uid, id, cats) => as(uid, `select public.set_station_categories($1, $2::uuid[])`, [id, `{${cats.join(',')}}`]);
  await throws(() => setStation(W, grill, [subcat]), 'a waiter cannot set what a station makes', 'permission');
  await setStation(M, grill, [subcat]);
  await setStation(M, main, [cat]);
  await setStation(M, bar, [drinks, uuid(9)]);
  let setup = await as(W, `select public.get_kitchen_setup($1)`, [br]);
  eq(setup.stations.map((x) => [x.name_en, x.category_ids.length]).sort(), [['Bar', 1], ['Grill', 1], ['Main kitchen', 1]], 'every member can read the setup; unknown categories are ignored');
  ok(setup.categories.some((c) => c.id === subcat && c.parent_id === cat), 'the setup lists the categories');
  eq((await as(B, `select public.get_kitchen_setup($1)`, [br])).error, 'not_allowed', 'a stranger cannot');

  const stationOf = async (orderId) => (await rows(A, `select i.name_en, i.station_id from public.order_items i where i.order_id = $1 order by i.line_no`, [orderId])).map((x) => [x.name_en, x.station_id]);
  const oS = await mkStaff(W, 'takeaway', [L(kebab), L(biryani), L(lassi), L(naan)]);
  eq(await stationOf(oS.id), [['P3 Kebab', grill], ['P3 Biryani', main], ['P3 Lassi', bar], ['P3 Naan', main]], 'each dish goes to the station of its category; the category itself wins over its parent');
  await setStation(M, bar, [drinks, subcat]);
  setup = await as(M, `select public.get_kitchen_setup($1)`, [br]);
  eq(setup.stations.find((x) => x.id === grill).category_ids, [], 'a category belongs to one station: taking it removes it from the other');
  await setStation(M, grill, [subcat]);
  setup = await as(M, `select public.get_kitchen_setup($1)`, [br]);
  eq(setup.stations.find((x) => x.id === bar).category_ids, [drinks], 'and the old station keeps the rest');

  // =========================================================================
  section('Phase 3: kitchen board');
  let kb = await as(K, `select public.get_kitchen_board($1)`, [br]);
  const kbIds = kb.orders.map((x) => x.id);
  ok(kbIds.includes(oS.id), 'accepted orders are on the board');
  const oSrow = kb.orders.find((x) => x.id === oS.id);
  eq([oSrow.status, oSrow.items.length, oSrow.threshold_min, !!oSrow.due_at], ['confirmed', 4, 25, true], 'a ticket carries its dishes and when it becomes late');
  eq(kb.can, { operate: true, availability: true }, 'the kitchen can work the board');
  eq((await as(W, `select public.get_kitchen_board($1)`, [br])).can.operate, false, 'a waiter can look but not work');
  eq((await as(B, `select public.get_kitchen_board($1)`, [br])).error, 'not_allowed', 'a stranger cannot look');
  await as(A, `select public.update_staff_member($1, $2, null, null, $3::uuid[])`, [bizA, N, `{${br2}}`]);
  eq((await as(N, `select public.get_kitchen_board($1)`, [br])).error, 'not_allowed', 'nor a member of another branch only');
  await as(A, `select public.update_staff_member($1, $2, null, null, '{}'::uuid[])`, [bizA, N]);
  eq(kb.stations.map((x) => x.name_en), ['Grill', 'Main kitchen', 'Bar'], 'the board lists the stations in order');
  const kbGrill = await as(K, `select public.get_kitchen_board($1, $2)`, [br, grill]);
  eq(kbGrill.orders.find((x) => x.id === oS.id).items.map((x) => x.name_en), ['P3 Kebab'], 'a station sees only its own dishes');
  ok(kbGrill.orders.every((x) => x.items.length > 0), 'and only the orders that have some');
  // New orders wait for acceptance and do not show
  const cNew = await asAnon(() => val(`select public.place_order(p_branch_id => $1, p_order_type => 'takeaway', p_lines => $2::jsonb, p_customer_name => 'Tina', p_customer_phone => '01711000009')`, [br, J([L(naan)])]));
  kb = await as(K, `select public.get_kitchen_board($1)`, [br]);
  eq(kb.orders.some((x) => x.id === cNew.order.id), false, 'an order still waiting for acceptance is not on the board');
  // Priority
  const oP = await mkStaff(W, 'takeaway', [L(naan)]);
  kb = await as(K, `select public.get_kitchen_board($1)`, [br]);
  ok(kb.orders.findIndex((x) => x.id === oP.id) > kb.orders.findIndex((x) => x.id === oS.id), 'the oldest ticket comes first');
  const pr = await as(W, `select public.set_order_priority($1, true)`, [oP.id]);
  eq(pr.order.priority, true, 'a ticket can be marked priority');
  kb = await as(K, `select public.get_kitchen_board($1)`, [br]);
  eq(kb.orders[0].id, oP.id, 'and moves to the top');
  eq(await val(`select message from public.order_events where order_id = $1 order by seq desc limit 1`, [oP.id]), 'Marked as priority', 'the timeline says so');
  await as(W, `select public.set_order_priority($1, false)`, [oP.id]);
  await throws(() => as(B, `select public.set_order_priority($1, true)`, [oP.id]), 'a stranger cannot', 'not found');
  // Scheduled orders appear shortly before they are due
  const later5 = await val(`select (now() + interval '5 hours')::text`);
  const oSch = await mkStaff(W, 'takeaway', [L(naan)], { scheduled_for: later5 });
  kb = await as(K, `select public.get_kitchen_board($1)`, [br]);
  eq([kb.orders.some((x) => x.id === oSch.id), kb.upcoming_scheduled], [false, 1], 'a scheduled order stays off the board until its time comes close');
  await setSet(br, { kds_scheduled_lead_min: 400 });
  kb = await as(K, `select public.get_kitchen_board($1)`, [br]);
  const schRow = kb.orders.find((x) => x.id === oSch.id);
  ok(!!schRow && !!schRow.scheduled_for, 'and then shows with its time');
  ok(new Date(schRow.due_at) > new Date(), 'it is not late before its time');
  await setSet(br, { kds_scheduled_lead_min: 60 });
  await setSet(br, { kds_delay_after_min: 7 });
  eq((await as(K, `select public.get_kitchen_board($1)`, [br])).orders.find((x) => x.id === oS.id).threshold_min, 7, 'the late threshold can be set by the restaurant');
  await setSet(br, { kds_delay_after_min: 0 });
  await status(C, oSch.id, 'cancelled', 'Test cleanup');

  // =========================================================================
  section('Phase 3: item by item');
  const oI = await mkStaff(W, 'dine_in', [L(kebab), L(lassi), L(naan)], { table_id: t1 });
  const itemsOf = async (id) => (await rows(A, `select id, name_en, item_status from public.order_items where order_id = $1 order by line_no`, [id]));
  let it = await itemsOf(oI.id);
  const [iK, iL, iN] = it.map((x) => x.id);
  eq(it.map((x) => x.item_status), ['pending', 'pending', 'pending'], 'dishes start as pending');
  await throws(() => as(W, `select public.set_item_status($1::uuid[], 'preparing')`, [`{${iK}}`]), 'a waiter cannot start a dish', 'kitchen');
  await throws(() => as(B, `select public.set_item_status($1::uuid[], 'preparing')`, [`{${iK}}`]), 'a stranger cannot', 'not found');
  await throws(() => as(K, `select public.set_item_status('{}'::uuid[], 'preparing')`), 'choose items', 'choose');
  await throws(() => as(K, `select public.set_item_status($1::uuid[], 'burnt')`, [`{${iK}}`]), 'unknown status', 'valid');
  await throws(() => as(K, `select public.set_item_status($1::uuid[], 'preparing')`, [`{${uuid(5)}}`]), 'unknown dish', 'no longer');
  const cItems = await itemsOf(cNew.order.id);
  await throws(() => as(K, `select public.set_item_status($1::uuid[], 'preparing')`, [`{${cItems[0].id}}`]), 'an order that is not accepted has nothing to prepare', 'accept');
  let res = await as(K, `select public.set_item_status($1::uuid[], 'preparing')`, [`{${iK}}`]);
  eq(res.orders[0].status, 'preparing', 'starting the first dish starts the order');
  it = await itemsOf(oI.id);
  eq(it.map((x) => x.item_status), ['preparing', 'pending', 'pending'], 'and only that dish');
  eq(await val(`select preparing_at is not null from public.orders where id = $1`, [oI.id]), true, 'the order records when preparation started');
  await as(K, `select public.set_item_status($1::uuid[], 'ready')`, [`{${iK},${iN}}`]);
  eq((await itemsOf(oI.id)).map((x) => x.item_status), ['ready', 'pending', 'ready'], 'dishes are ready one by one');
  eq(await val(`select status from public.orders where id = $1`, [oI.id]), 'preparing', 'the order waits for the last dish');
  res = await as(K, `select public.set_item_status($1::uuid[], 'ready')`, [`{${iL}}`]);
  eq(res.orders[0].status, 'ready', 'the last dish ready makes the order ready');
  eq(await val(`select ready_by from public.orders where id = $1`, [oI.id]), K, 'and records who finished it');
  const wb3 = await as(W, `select public.get_waiter_board($1)`, [br]);
  eq(wb3.ready.map((x) => x.order_id), [oI.id], 'the waiter is told it is ready');
  await throws(() => as(B, `select public.set_item_status($1::uuid[], 'served')`, [`{${iK}}`]), 'a stranger cannot serve', 'not found');
  await as(W, `select public.set_item_status($1::uuid[], 'served')`, [`{${iK},${iL}}`]);
  eq(await val(`select status from public.orders where id = $1`, [oI.id]), 'ready', 'the order waits until every dish is served');
  await as(W, `select public.set_item_status($1::uuid[], 'served')`, [`{${iN}}`]);
  eq(await val(`select status from public.orders where id = $1`, [oI.id]), 'served', 'serving the last dish serves the order');
  eq(await val(`select served_by from public.orders where id = $1`, [oI.id]), W, 'and records who served it');
  // Moving the whole order moves every dish
  const oAll = await mkStaff(W, 'takeaway', [L(kebab), L(naan)]);
  await status(K, oAll.id, 'preparing');
  eq((await itemsOf(oAll.id)).map((x) => x.item_status), ['preparing', 'preparing'], 'starting the order starts every dish');
  await status(K, oAll.id, 'ready');
  eq((await itemsOf(oAll.id)).map((x) => x.item_status), ['ready', 'ready'], 'finishing the order finishes every dish');
  await status(K, oAll.id, 'served');
  eq((await itemsOf(oAll.id)).map((x) => x.item_status), ['served', 'served'], 'serving the order serves every dish');
  // A dish added later is pending
  const oAdd = await mkStaff(W, 'takeaway', [L(naan)]);
  await status(K, oAdd.id, 'preparing');
  await as(W, `select public.add_order_items($1, $2::jsonb)`, [oAdd.id, J([L(lassi)])]);
  eq((await itemsOf(oAdd.id)).map((x) => x.item_status), ['preparing', 'pending'], 'a dish added to a running order waits its turn');
  const kbAdd = (await as(K, `select public.get_kitchen_board($1)`, [br])).orders.find((x) => x.id === oAdd.id);
  eq(kbAdd.items.map((x) => x.is_addition), [false, true], 'the kitchen sees which dish was added');
  // Late ticket
  await q(`update public.orders set confirmed_at = now() - interval '40 minutes' where id = $1`, [oAdd.id]);
  const lateRow = (await as(K, `select public.get_kitchen_board($1)`, [br])).orders.find((x) => x.id === oAdd.id);
  ok(new Date(lateRow.due_at) < new Date(), 'a ticket past its time is late');

  // Performance and the quick switch
  // Only two tickets with known times count: 5 minutes waiting, 20 preparing.
  await q(`update public.orders set ready_at = null where branch_id = $1 and id not in ($2, $3)`, [br, oAll.id, oI.id]);
  await q(`update public.orders set confirmed_at = now() - interval '30 minutes', preparing_at = now() - interval '25 minutes', ready_at = now() - interval '5 minutes' where id in ($1, $2)`, [oAll.id, oI.id]);
  const kp = await as(K, `select public.get_kitchen_performance($1, $2)`, [bizA, br]);
  eq([kp.summary.orders, kp.summary.avg_wait_min, kp.summary.avg_prep_min, kp.summary.avg_total_min], [2, 5, 20, 25], 'performance counts finished tickets with waiting and preparation time');
  eq(kp.summary.late, 2, 'and the late ones');
  ok(kp.by_hour.length >= 1, 'by hour');
  ok(kp.slowest.length >= 1, 'and the slowest dishes');
  eq((await as(W, `select public.get_kitchen_performance($1)`, [bizA])).error, 'not_allowed', 'a waiter cannot read it');
  eq((await as(M, `select public.get_kitchen_performance($1)`, [bizA])).summary.orders >= 2, true, 'a manager can');

  // =========================================================================
  section('Phase 3: delivery');
  await setSet(br, { delivery_enabled: true, delivery_default_charge: 40 });
  const placeDel = (lines = [L(biryani)]) => asAnon(() => val(`select public.place_order(p_branch_id => $1, p_order_type => 'delivery', p_lines => $2::jsonb, p_customer_name => 'Dina', p_customer_phone => '01711000020', p_address => 'House 7, Road 2, Mirpur')`, [br, J(lines)]));
  const mkRider = (uid, name, branchId = null, active = true) =>
    rows(uid, `insert into public.delivery_riders (business_id, branch_id, name, phone, kind, is_active) values ($1, $2, $3, '01900000001', 'own', $4) returning id`, [bizA, branchId, name, active]).then((x) => x[0].id);
  await throws(() => mkRider(W, 'Nope'), 'a waiter cannot add a rider', 'row-level security');
  const rKarim = await mkRider(C, 'Karim');
  const rOther = await mkRider(C, 'Far Away', br2);
  const rOff = await mkRider(C, 'On Leave', null, false);
  eq(await rows(K, `select count(*)::int as n from public.delivery_riders`).then((r) => r[0].n), 3, 'every member can read the riders');
  eq(await rows(B, `select count(*)::int as n from public.delivery_riders`).then((r) => r[0].n), 0, 'strangers cannot');
  const d1 = await placeDel();
  ok(d1.ok, 'a customer can order delivery');
  const d1id = d1.order.id;
  const assign = (uid, id, rider = null, name = null, phone = null, ref = null) => as(uid, `select public.assign_rider($1, $2, $3, $4, $5)`, [id, rider, name, phone, ref]);
  await throws(() => assign(C, d1id, rKarim), 'a rider needs an accepted order', 'accept');
  await status(C, d1id, 'confirmed');
  await throws(() => assign(K, d1id, rKarim), 'the kitchen cannot choose riders', 'not found');
  await throws(() => assign(W, d1id, rKarim), 'a waiter cannot', 'not found');
  await throws(() => assign(C, d1id, rOther), 'a rider of another branch is refused', 'not available');
  await throws(() => assign(C, d1id, rOff), 'a rider on leave is refused', 'not available');
  let dv = await assign(C, d1id, rKarim);
  eq([dv.order.rider.name, dv.order.rider_id, dv.order.rider.phone], ['Karim', rKarim, '01900000001'], 'a rider is chosen for the order');
  eq(await val(`select message from public.order_events where order_id = $1 and kind = 'delivery' order by seq desc limit 1`, [d1id]), 'Rider: Karim', 'the timeline records it');
  eq((await asAnon(() => val(`select public.get_order_tracking($1)`, [d1.order.public_token]))).order.rider, null, 'the customer does not see a rider before the order goes out');
  dv = await assign(C, d1id, null, 'Pathao', '01800000000', 'PX-1');
  eq([dv.order.rider.name, dv.order.rider_id, dv.order.rider.ref], ['Pathao', null, 'PX-1'], 'a courier can be typed in with a tracking reference');
  await throws(() => as(C, `select public.dispatch_order($1, $2)`, [d1id, rKarim]), 'an order that is not ready cannot go out', 'not ready');
  eq(await val(`select rider_name from public.orders where id = $1`, [d1id]), 'Pathao', 'and nothing changed');
  await throws(() => as(C, `select public.dispatch_order($1)`, [d1id]), 'a rider or courier must be named', 'choose');
  await status(K, d1id, 'preparing');
  await status(K, d1id, 'ready');
  await throws(() => as(K, `select public.dispatch_order($1, $2)`, [d1id, rKarim]), 'the kitchen cannot send an order out', 'not found');
  dv = await as(C, `select public.dispatch_order($1, $2)`, [d1id, rKarim]);
  eq([dv.order.status, dv.order.rider.name, !!dv.order.dispatched_at], ['out_for_delivery', 'Karim', true], 'choosing a rider and sending the order is one step');
  await throws(() => assign(C, d1id), 'a rider cannot be taken off an order that is out', 'out');
  const trk = await asAnon(() => val(`select public.get_order_tracking($1)`, [d1.order.public_token]));
  eq([trk.order.rider.name, trk.order.rider.phone], ['Karim', '01900000001'], 'the customer sees the rider once the order is out');
  eq(trk.order.assigned_to, undefined, 'but nothing about staff');
  let db1 = await as(C, `select public.get_delivery_board($1)`, [br]);
  const dRow = db1.orders.find((x) => x.id === d1id);
  eq([dRow.status, dRow.rider_name, dRow.customer_phone, dRow.address, dRow.amount_due], ['out_for_delivery', 'Karim', '01711000020', 'House 7, Road 2, Mirpur', num(d1.order.total)], 'the board shows the order, the rider and the address');
  eq([db1.can.manage, db1.can.contacts], [true, true], 'a cashier manages deliveries');
  eq(db1.riders.map((x) => [x.name, x.active_orders]).sort(), [['Karim', 1], ['On Leave', 0]], 'riders show how busy they are (not those of another branch)');
  const dbK = await as(K, `select public.get_delivery_board($1)`, [br]);
  const dRowK = dbK.orders.find((x) => x.id === d1id);
  eq([dRowK.customer_phone, dRowK.address, dRowK.customer_name, dbK.can.manage], [null, null, 'Dina', false], 'without the contact permission phone and address stay hidden');
  eq((await as(B, `select public.get_delivery_board($1)`, [br])).error, 'not_allowed', 'a stranger gets nothing');
  const viewK = await as(K, `select public.get_order_view($1)`, [d1id]);
  eq([viewK.order.customer_phone, viewK.order.delivery.address, viewK.order.customer_name], [null, null, 'Dina'], 'the order detail hides them too');
  const viewC = await as(C, `select public.get_order_view($1)`, [d1id]);
  eq([viewC.order.customer_phone, viewC.order.delivery.address], ['01711000020', 'House 7, Road 2, Mirpur'], 'and a cashier sees them');
  await status(K, d1id, 'served');
  await as(C, `select public.record_payment($1, 'cash', $2)`, [d1id, num(d1.order.total)]);
  eq(await val(`select status from public.orders where id = $1`, [d1id]), 'completed', 'a delivered and paid order is completed');
  db1 = await as(C, `select public.get_delivery_board($1)`, [br]);
  eq(db1.riders.find((x) => x.id === rKarim).delivered_today, 1, 'the rider has a delivery today');
  const ds = await as(C, `select public.get_delivery_stats($1, $2)`, [bizA, br]);
  eq([ds.summary.delivered, ds.riders[0].rider, ds.riders[0].deliveries], [1, 'Karim', 1], 'delivery statistics count it');
  eq((await as(K, `select public.get_delivery_stats($1)`, [bizA])).error, 'not_allowed', 'the kitchen cannot read them');
  // Staff take delivery orders too
  r = await staffOrder(C, 'delivery', [L(biryani)], { customer_name: 'Eva' });
  ok(['phone_required', 'address_required'].every((c) => r.blockers.includes(c)), 'a delivery by phone needs a number and an address');
  const dStaff = await staffOrder(C, 'delivery', [L(biryani)], { customer_name: 'Eva', customer_phone: '01711000021', address: 'Flat 3B, Road 9' });
  eq([dStaff.ok, dStaff.order.status, num(dStaff.order.total)], [true, 'confirmed', 440], 'staff take a delivery order with the delivery charge');
  await status(C, dStaff.order.id, 'cancelled', 'Test cleanup');

  // =========================================================================
  section('Phase 3: scheduled orders');
  await setSet(br, { slot_capacity: 1, allow_scheduled: true, notify_sms: true });
  const at = (h, m = 0) => val(`select (date_trunc('hour', now()) + interval '${h} hours' + interval '${m} minutes')::text`);
  const epoch = (t) => val(`select extract(epoch from $1::timestamptz)::bigint`, [t]).then(num);
  const slotA = await at(5), slotB = await at(5, 15), slotC = await at(6), slotD = await at(7), slotE = await at(8), slotF = await at(9), slotG = await at(10), slotH = await at(11);
  const placeSched = (when, phone = '01711000031', lines = [L(naan)]) => asAnon(() => val(`select public.place_order(p_branch_id => $1, p_order_type => 'takeaway', p_lines => $2::jsonb, p_customer_name => 'Sara', p_customer_phone => $3, p_scheduled_for => $4)`, [br, J(lines), phone, when]));
  const sA1 = await placeSched(slotA);
  ok(sA1.ok, 'a customer schedules an order');
  const sA2 = await placeSched(slotA, '01711000032');
  eq([sA2.ok, sA2.blockers.includes('slot_full')], [false, true], 'a full quarter hour takes no more');
  const qFull = await asAnon(() => val(`select public.quote_order($1, 'takeaway', $2::jsonb, null, $3)`, [br, J([L(naan)]), slotA]));
  ok(qFull.blockers.includes('slot_full') && qFull.ok === false, 'the quote says so');
  const qFree = await asAnon(() => val(`select public.quote_order($1, 'takeaway', $2::jsonb, null, $3)`, [br, J([L(naan)]), slotC]));
  eq(qFree.ok, true, 'another time is free');
  const sB = await placeSched(slotB, '01711000033');
  ok(sB.ok, 'the next quarter hour has its own room');
  const slotsNow = (await asAnon(() => val(`select public.get_order_slots($1)`, [br]))).map((x) => Math.floor(new Date(x).getTime() / 1000));
  eq([slotsNow.includes(await epoch(slotA)), slotsNow.includes(await epoch(slotB)), slotsNow.includes(await epoch(slotC))], [false, false, true], 'full times leave the list the customer chooses from');
  await setSet(br, { slot_capacity: 0 });
  const slotsOpen = (await asAnon(() => val(`select public.get_order_slots($1)`, [br]))).map((x) => Math.floor(new Date(x).getTime() / 1000));
  eq(slotsOpen.includes(await epoch(slotA)), true, 'with no limit every time is offered');
  await setSet(br, { slot_capacity: 1 });
  const sStaff = await mkStaff(W, 'takeaway', [L(naan)], { scheduled_for: slotA, customer_name: 'Walk-in' });
  ok(!!sStaff.id, 'staff can still book a full time');
  const sched = await as(W, `select public.get_scheduled_orders($1)`, [br]);
  eq(sched.capacity, 1, 'the list carries the limit');
  ok(sched.orders.every((x, i, a) => i === 0 || a[i - 1].scheduled_for <= x.scheduled_for), 'scheduled orders are in time order');
  const slotKey = Math.floor((await epoch(slotA)) / 900) * 900;
  eq(sched.slots.find((x) => Math.floor(new Date(x.slot).getTime() / 1000) === slotKey)?.count ?? 0, 2, 'and show how full each quarter hour is');
  eq((await as(K, `select public.get_scheduled_orders($1)`, [br])).orders.every((x) => x.customer_phone === null), true, 'phone numbers follow the contact permission');
  ok((await as(W, `select public.get_scheduled_orders($1)`, [br])).orders.some((x) => x.customer_phone === '01711000031'), 'and a waiter sees them');
  eq((await as(B, `select public.get_scheduled_orders($1)`, [br])).error, 'not_allowed', 'a stranger cannot');

  // The customer changes the time
  const rs = (tok, when) => asAnon(() => val(`select public.reschedule_order_customer($1, $2)`, [tok, when]));
  const sBtok = sB.order.public_token;
  eq((await rs(sBtok, slotC)).ok, true, 'a customer can move a scheduled order');
  eq(await val(`select extract(epoch from scheduled_for)::bigint from public.orders where id = $1`, [sB.order.id]).then(num), await epoch(slotC), 'the time changed');
  eq(await val(`select rescheduled_count from public.orders where id = $1`, [sB.order.id]), 1, 'and it was counted');
  eq(await val(`select actor_kind from public.order_events where order_id = $1 and kind = 'schedule'`, [sB.order.id]), 'customer', 'the timeline shows who changed it');
  eq(await val(`select count(*)::int from public.notification_outbox where order_id = $1 and template = 'order_rescheduled' and channel = 'sms'`, [sB.order.id]), 1, 'a message about the new time is queued');
  eq((await rs(sBtok, slotA)).error, 'slot_full', 'a full time is refused');
  eq((await rs(sBtok, await val(`select (now() + interval '10 minutes')::text`))).error, 'too_soon', 'too soon');
  eq((await rs(sBtok, await val(`select (now() + interval '5 days')::text`))).error, 'too_far', 'too far');
  eq((await rs('nope', slotD)).error, 'not_found', 'unknown order');
  eq((await rs(cNew.order.public_token, slotD)).error, 'not_scheduled', 'an order for now has no time to change');
  await setSet(br, { customer_can_reschedule: false });
  eq((await rs(sBtok, slotD)).error, 'not_allowed', 'the restaurant can switch changing off');
  await setSet(br, { customer_can_reschedule: true });
  eq((await rs(sBtok, slotD)).ok, true, 'second change');
  eq((await rs(sBtok, slotE)).ok, true, 'third change');
  eq((await rs(sBtok, slotF)).error, 'limit', 'a customer can change the time three times');
  // After the restaurant accepts
  const sAtok = sA1.order.public_token;
  let tv = await asAnon(() => val(`select public.get_order_tracking($1)`, [sAtok]));
  eq([tv.can.cancel, tv.can.reschedule], [true, true], 'before acceptance the customer may cancel and move');
  await status(C, sA1.order.id, 'confirmed');
  tv = await asAnon(() => val(`select public.get_order_tracking($1)`, [sAtok]));
  eq([tv.can.cancel, tv.can.reschedule, !!tv.can.change_until], [true, true, true], 'after acceptance still, until the cutoff');
  await setSet(br, { scheduled_change_cutoff_min: 0 });
  tv = await asAnon(() => val(`select public.get_order_tracking($1)`, [sAtok]));
  eq([tv.can.cancel, tv.can.reschedule, tv.can.change_until], [false, false, null], 'with no cutoff only before acceptance');
  eq((await rs(sAtok, slotG)).error, 'already_accepted', 'the answer says why');
  await setSet(br, { scheduled_change_cutoff_min: 60 });
  await q(`update public.orders set scheduled_for = now() + interval '30 minutes' where id = $1`, [sA1.order.id]);
  eq((await rs(sAtok, slotG)).error, 'too_late', 'inside the cutoff it is too late');
  tv = await asAnon(() => val(`select public.get_order_tracking($1)`, [sAtok]));
  eq([tv.can.cancel, tv.can.reschedule], [false, false], 'and the page says so');
  await q(`update public.orders set scheduled_for = $2 where id = $1`, [sA1.order.id, slotA]);
  eq((await rs(sAtok, slotG)).ok, true, 'outside the cutoff an accepted order can move');
  await status(C, sA1.order.id, 'preparing');
  eq((await rs(sAtok, slotA)).error, 'too_late', 'not once the kitchen started');
  // Cancel after acceptance
  const sC = await placeSched(slotC, '01711000034');
  const sCtok = sC.order.public_token;
  await status(C, sC.order.id, 'confirmed');
  eq(await asAnon(() => val(`select public.cancel_order_customer($1, 'Plans changed')`, [sCtok])), { ok: true }, 'an accepted scheduled order can be cancelled before the cutoff');
  eq(await val(`select status || '/' || cancelled_by from public.orders where id = $1`, [sC.order.id]), 'cancelled/customer', 'and says who cancelled');
  const sD = await placeSched(slotD, '01711000035');
  await status(C, sD.order.id, 'confirmed');
  await q(`update public.orders set scheduled_for = now() + interval '30 minutes' where id = $1`, [sD.order.id]);
  eq((await asAnon(() => val(`select public.cancel_order_customer($1)`, [sD.order.public_token]))).error, 'already_accepted', 'inside the cutoff it cannot');
  await status(C, cNew.order.id, 'confirmed');
  eq((await asAnon(() => val(`select public.cancel_order_customer($1)`, [cNew.order.public_token]))).error, 'already_accepted', 'an order for now cannot be cancelled once accepted, as before');
  const sE = await placeSched(slotH, '01711000036');
  eq(await asAnon(() => val(`select public.cancel_order_customer($1)`, [sE.order.public_token])), { ok: true }, 'before acceptance, as before');
  // Staff change the time
  const rsStaff = (uid, id, when, why = null) => as(uid, `select public.reschedule_order_staff($1, $2, $3)`, [id, when, why]);
  await throws(() => rsStaff(B, sStaff.id, slotC), 'a stranger cannot', 'not found');
  await throws(() => rsStaff(W, oP.id, slotC), 'an order for now has no time to change', 'scheduled');
  const pastTime = await val(`select (now() - interval '1 hour')::text`);
  await throws(() => rsStaff(W, sStaff.id, pastTime), 'the new time must be in the future', 'future');
  const moved = await rsStaff(W, sStaff.id, slotC, 'Guest asked');
  eq(await val(`select extract(epoch from scheduled_for)::bigint from public.orders where id = $1`, [sStaff.id]).then(num), await epoch(slotC), 'staff move an order to a time that is full for customers');
  eq(await val(`select rescheduled_count from public.orders where id = $1`, [sStaff.id]), 0, 'and it does not use up the customer allowance');
  eq(await val(`select actor_kind || ': ' || message from public.order_events where order_id = $1 and kind = 'schedule'`, [sStaff.id]), 'staff: Guest asked', 'the timeline shows the reason');
  await status(K, sStaff.id, 'preparing');
  await throws(() => rsStaff(W, sStaff.id, slotD), 'not once the kitchen started', 'started');
  await setSet(br, { slot_capacity: 0, notify_sms: false, scheduled_change_cutoff_min: 60 });
  // Order again
  const rl = await as(W, `select public.get_reorder_lines($1)`, [oS.id]);
  eq([rl.order_type, rl.lines.map((x) => x.name_en), rl.lines.map((x) => x.quantity)], ['takeaway', ['P3 Kebab', 'P3 Biryani', 'P3 Lassi', 'P3 Naan'], [1, 1, 1, 1]], 'the lines of an earlier order can be used again');
  eq(rl.lines.every((x) => Array.isArray(x.option_ids) && x.item_id), true, 'with their options');
  eq((await as(B, `select public.get_reorder_lines($1)`, [oS.id])).error, 'not_found', 'a stranger cannot read them');

  // =========================================================================
  section('Phase 3: the order view');
  const vw = await as(W, `select public.get_order_view($1)`, [oS.id]);
  eq([vw.order.session_id, vw.order.priority, vw.order.source, vw.order.table_names], [null, false, 'staff', null], 'a takeaway order has no sitting or tables');
  eq(vw.items.map((x) => x.station), ['Grill', 'Main kitchen', 'Bar', 'Main kitchen'], 'each item shows its station');
  ok(vw.items.every((x) => typeof x.item_status === 'string' && typeof x.settled === 'boolean'), 'and its preparation status');
  eq(vw.items.some((x) => x.is_addition), false, 'nothing was added later');
  const vwAdd = await as(W, `select public.get_order_view($1)`, [oAdd.id]);
  eq(vwAdd.items.map((x) => x.is_addition), [false, true], 'a dish added to a running order is marked as an addition');
  const vwDine = await as(W, `select public.get_order_view($1)`, [o1.id]);
  eq([vwDine.order.session_id, vwDine.order.guests, Array.isArray(vwDine.order.table_names)], [o1.session, 3, true], 'a dine-in order carries its sitting, guests and tables');
  eq([vwDine.order.assigned_to_name, vwDine.order.assigned_to], ['Wasim Waiter', W2], 'and who serves it');
  const tokenT1 = await tokOf(t1);
  const oCust = await asAnon(() => val(`select public.place_order(p_branch_id => $1, p_order_type => 'dine_in', p_lines => $2::jsonb, p_qr_token => $3)`, [br, J([L(naan)]), tokenT1]));
  ok(oCust.ok, 'a customer orders at a table');
  const trDine = await asAnon(() => val(`select public.get_order_tracking($1)`, [oCust.order.public_token]));
  eq([trDine.can.call_waiter, trDine.can.request_bill, trDine.can.open_requests], [true, true, []], 'a dine-in customer can call the waiter and ask for the bill');
  eq([trDine.order.assigned_to ?? null, trDine.order.created_by_name ?? null, trDine.order.table_names ?? null], [null, null, null], 'and sees nothing about staff');
  eq(trDine.items[0].item_status, 'pending', 'but sees how far each dish is');
  const trTake = await asAnon(() => val(`select public.get_order_tracking($1)`, [cNew.order.public_token]));
  eq([trTake.can.call_waiter, trTake.can.request_bill], [false, false], 'a takeaway customer cannot');
  await asAnon(() => val(`select public.create_service_request('call_waiter', null, $1)`, [oCust.order.public_token]));
  eq((await asAnon(() => val(`select public.get_order_tracking($1)`, [oCust.order.public_token]))).can.open_requests, ['call_waiter'], 'the page shows that the waiter was called');
  await status(C, oCust.order.id, 'cancelled', 'Test cleanup');
  eq((await asAnon(() => val(`select public.get_order_tracking($1)`, [oCust.order.public_token]))).can.call_waiter, false, 'a cancelled order cannot call the waiter');
  eq((await asAnon(() => val(`select public.get_order_tracking('nope')`))).error, 'not_found', 'unknown token');
  await q(`update public.service_requests set status = 'done' where table_id = $1 and status in ('open', 'acknowledged')`, [t1]);

  // =========================================================================
  section('Phase 3: isolation and privileges');
  const fnAccess = async (names, role) => (await q(
    `select p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
      where n.nspname = 'public' and p.proname = any ($1::text[]) and has_function_privilege($2, p.oid, 'execute')
      order by 1`, [`{${names.join(',')}}`, role])).map((x) => x.proname);
  const staffFns = ['get_my_access', 'list_team', 'list_staff', 'invite_staff', 'revoke_staff_invite', 'accept_staff_invites', 'my_staff_invites',
    'respond_staff_invite', 'update_staff_member', 'revoke_staff_sessions', 'save_staff_role', 'delete_staff_role', 'set_my_pin', 'verify_my_pin',
    'clear_my_pin', 'reset_staff_pin', 'get_staff_activity', 'set_dish_availability', 'get_table_board', 'get_table_session', 'save_floor_layout',
    'set_table_status', 'assign_table_waiter', 'open_table_session', 'update_table_session', 'close_table_session', 'merge_table_into_session',
    'release_session_table', 'transfer_session_table', 'create_staff_order', 'quote_staff_order', 'add_order_items', 'assign_order', 'record_session_payment',
    'quote_items_payment', 'record_items_payment', 'set_bill_requested', 'update_service_request', 'list_service_requests', 'get_waiter_board',
    'get_waiter_performance', 'get_kitchen_board', 'set_item_status', 'set_order_priority', 'get_kitchen_setup', 'set_station_categories',
    'get_availability_board', 'get_kitchen_performance', 'assign_rider', 'dispatch_order', 'get_delivery_board', 'get_delivery_stats',
    'reschedule_order_staff', 'get_scheduled_orders', 'get_reorder_lines', 'can_create_orders', 'can_operate_tables', 'can_operate_kitchen',
    'can_manage_delivery', 'can_set_availability', 'can_edit_prices', 'can_manage_staff', 'can_view_reports', 'can_access_branch', 'can_access_order',
    'member_has_permission'];
  const customerFns = ['get_table_service', 'create_service_request', 'reschedule_order_customer', 'cancel_order_customer', 'get_order_slots'];
  const internalFns = ['_permissions_of', '_caller_permissions', '_assert_can_grant', '_clean_branch_ids', '_accept_invite', '_end_sessions', '_pin_hash',
    '_pin_is_weak', '_log_activity', '_floor_label', '_tables_sync_floor', '_orders_branch_guard', '_orders_track_actors', '_orders_sync_items',
    '_order_items_guard_settled', '_guard_price_edit', '_floors_check_grid', '_staff_quote', '_load_session', '_is_waiter', '_assert_assignable',
    '_orders_attach_session', '_session_close', '_session_try_close', '_orders_session_settle', '_session_view', '_allocate_session_payment',
    '_check_payment_inputs', '_items_share', '_resolve_service_table', '_order_items_set_station', '_advance_order', '_sync_order_from_items',
    '_assign_rider', '_slot_load', '_compute_order', '_compute_order_base', '_get_order_slots_base', '_reschedule_core',
    '_enqueue_reschedule_notification', '_cancel_order_customer_base', '_order_view', '_order_view_base'];
  eq(await fnAccess(staffFns, 'anon'), [], 'anonymous visitors cannot call any staff function');
  eq((await fnAccess(staffFns, 'authenticated')).length, [...new Set(staffFns)].length, 'signed-in people can call every staff function');
  eq(await fnAccess(customerFns, 'anon'), [...customerFns].sort(), 'customers can call the customer functions');
  eq(await fnAccess(internalFns, 'anon'), [], 'internal functions are closed to visitors');
  eq(await fnAccess(internalFns, 'authenticated'), [], 'and to signed-in people');
  const newTables = ['staff_roles', 'member_branches', 'staff_invites', 'staff_activity', 'floors', 'table_sessions', 'table_session_tables', 'service_requests', 'kitchen_stations', 'station_categories', 'delivery_riders'];
  for (const t of newTables) {
    await throws(() => asAnon(() => q(`select * from public.${t}`)), `anonymous visitors cannot read ${t}`, 'permission denied');
  }
  for (const t of ['staff_roles', 'member_branches', 'staff_invites', 'staff_activity', 'table_sessions', 'table_session_tables', 'service_requests', 'station_categories']) {
    await throws(() => rows(A, `delete from public.${t}`), `nobody deletes ${t} directly`, 'permission denied');
    await throws(() => rows(A, `update public.${t} set ${t === 'staff_roles' ? 'name' : t === 'member_branches' ? 'user_id' : t === 'staff_invites' ? 'email' : t === 'staff_activity' ? 'action' : t === 'table_sessions' ? 'note' : t === 'table_session_tables' ? 'is_open' : t === 'service_requests' ? 'note' : 'station_id'} = ${t === 'table_session_tables' ? 'true' : 'null'}`), `nobody updates ${t} directly`, 'permission denied');
  }
  // Another business sees nothing and changes nothing.
  eq(await rows(B, `select count(*)::int as n from public.table_sessions`).then((r) => r[0].n), 0, 'another business cannot read sittings');
  eq(await rows(B, `select count(*)::int as n from public.service_requests`).then((r) => r[0].n), 0, 'or requests');
  eq(await rows(B, `select count(*)::int as n from public.staff_invites`).then((r) => r[0].n), 0, 'or invitations');
  await throws(() => as(B, `select public.get_table_session($1)`, [o1.session]), 'or open a bill', 'not found');
  await throws(() => as(B, `select public.close_table_session($1)`, [o1.session]), 'or close one', 'not found');
  await throws(() => as(B, `select public.create_staff_order($1, 'takeaway', $2::jsonb)`, [br, J([L(naan)])]), 'or take an order', 'permission');
  eq((await as(B, `select public.get_availability_board($1)`, [br])).error, 'not_allowed', 'or read the dishes');
  eq((await as(B, `select public.get_kitchen_performance($1)`, [bizA])).error, 'not_allowed', 'or the kitchen numbers');
  eq((await asAnon(() => val(`select public.get_table_service($1)`, [tokenT1]))).available, true, 'customers can use the service switch of their own table');

  return { br, br2, t1, t2, t3, t4, t5, W2, X, Z, N, E, kebab, biryani, lassi, naan, cat, subcat, drinks, ground, roof, terrace, L, mkStaff, staffOrder, status, board, tableOn, sessionOf, setSet, tokOf, bizB2, as, rows, sorted };
}
