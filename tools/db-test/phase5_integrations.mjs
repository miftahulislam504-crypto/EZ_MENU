// Phase 5, slice B database tests: POS and ERP integration, inventory and stock integration.
// Called from run.mjs after Phase 4 (P5_ONLY=integrations runs only the Phase 1 to 4 migrations and this one).
// Builds its own businesses, staff, dishes and orders, so counts do not depend on other modules.

import { runIntegrationsEdge } from './phase5_integrations_edge.mjs';

export async function run(ctx, f) {
  const { db, ok, throws, section, q, one, val, asUser, asAnon } = ctx;
  const sortKeys = (x) => Array.isArray(x) ? x.map(sortKeys)
    : x && typeof x === 'object' ? Object.fromEntries(Object.keys(x).sort().map((k) => [k, sortKeys(x[k])])) : x;
  const eq = (actual, expected, name) => ctx.eq(sortKeys(actual), sortKeys(expected), name);
  const { asService } = f;

  const J = (x) => JSON.stringify(x);
  const as = (uid, sql, params = []) => asUser(uid, () => val(sql, params));
  const anon = (sql, params = []) => asAnon(() => val(sql, params));
  // Service role calls carry no user, like a real edge function call.
  const svc = async (sql, params = []) => {
    await db.query(`select set_config('request.jwt.claim.sub', '', false)`);
    return asService(() => val(sql, params));
  };
  const mkUser = async (email) => (await one(`insert into auth.users (email) values ($1) returning id`, [email])).id;
  const secs = (sql, params = []) => val(sql, params);

  // =========================================================================
  section('Phase 5 integrations: helpers');
  eq(await val(`select public._integration_backoff(1)`), 30, 'backoff: first failure waits 30 seconds');
  eq(await val(`select public._integration_backoff(2)`), 120, 'backoff: second waits 2 minutes');
  eq(await val(`select public._integration_backoff(5)`), 3600, 'backoff: fifth waits 1 hour');
  eq(await val(`select public._integration_backoff(8)`), 43200, 'backoff: eighth waits 12 hours');
  eq(await val(`select public._integration_backoff(30)`), 43200, 'backoff: stays at 12 hours');
  eq(await val(`select public._integration_backoff(0)`), 30, 'backoff: zero is treated as the first');
  eq(await val(`select public._integration_backoff(null)`), 30, 'backoff: null is treated as the first');
  const urlOk = (u) => q(`select public._integration_url_check($1)`, [u]);
  await urlOk('https://pos.example.com');
  await urlOk('https://pos.example.com/api/v1/hooks');
  await urlOk('https://pos.example.com:8443/in');
  await urlOk(null);
  ok(true, 'url check: public https addresses and null pass');
  for (const [u, why] of [
    ['http://pos.example.com', 'plain http'], ['ftp://pos.example.com', 'ftp'], ['pos.example.com', 'no scheme'],
    ['https://localhost/hook', 'localhost'], ['https://api.localhost/hook', 'a localhost subdomain'],
    ['https://127.0.0.1/hook', 'a loopback address'], ['https://10.0.0.5/hook', 'a private address'],
    ['https://192.168.1.10:8080/hook', 'a private address with a port'], ['https://printer.local/hook', 'a .local name'],
    ['https://db.internal/hook', 'a .internal name'], ['https://intranet/hook', 'a name without a dot'],
    ['https://pos example.com', 'a space'], ['https://', 'an empty host'], [`https://${'a'.repeat(400)}.com`, 'a very long address'],
  ]) {
    await throws(() => urlOk(u), `url check refuses ${why}`, 'address');
  }
  eq(await val(`select public._stock_status(null, null)`), 'untracked', 'stock status: no quantity is untracked');
  eq(await val(`select public._stock_status(0, 5)`), 'out', 'stock status: zero is out');
  eq(await val(`select public._stock_status(-3, null)`), 'out', 'stock status: negative is out');
  eq(await val(`select public._stock_status(5, 5)`), 'low', 'stock status: at the low level is low');
  eq(await val(`select public._stock_status(6, 5)`), 'ok', 'stock status: above the low level is ok');
  eq(await val(`select public._stock_status(6, null)`), 'ok', 'stock status: no low level is ok');
  eq(await val(`select public._stock_status(0.5, 0)`), 'ok', 'stock status: a fraction above a zero low level is ok');
  eq(await val(`select public._integration_health('draft', 0, 0, 0, 0)`), 'draft', 'health: draft');
  eq(await val(`select public._integration_health('paused', 9, 9, 9, 9)`), 'paused', 'health: paused wins');
  eq(await val(`select public._integration_health('error', 0, 0, 0, 5)`), 'error', 'health: error');
  eq(await val(`select public._integration_health('connected', 3, 0, 0, 0)`), 'healthy', 'health: waiting events are normal');
  eq(await val(`select public._integration_health('connected', 0, 1, 0, 0)`), 'attention', 'health: a failed event needs attention');
  eq(await val(`select public._integration_health('connected', 0, 0, 1, 0)`), 'attention', 'health: a skipped event needs attention');
  eq(await val(`select public._integration_health('connected', 0, 0, 0, 2)`), 'attention', 'health: recent failures need attention');

  // =========================================================================
  section('Phase 5 integrations: fixtures');
  const OW = await mkUser('p5i-owner@example.com');
  const bizI = await asUser(OW, async () =>
    (await one(`insert into public.businesses (owner_id, slug, name_en, name_bn, timezone)
                values ($1, 'p5i-grill', 'P5I Grill', 'পি৫আই গ্রিল', 'Asia/Dhaka') returning id`, [OW])).id);
  const mkBranch = async (slug, name) => asUser(OW, async () =>
    (await one(`insert into public.branches (business_id, slug, name_en) values ($1, $2, $3) returning id`, [bizI, slug, name])).id);
  const br1 = await mkBranch('p5i-main', 'P5I Main');
  const br2 = await mkBranch('p5i-second', 'P5I Second');
  const br3 = await mkBranch('p5i-third', 'P5I Third');
  const AD = await mkUser('p5i-admin@example.com');
  const MG = await mkUser('p5i-manager@example.com');
  const KT = await mkUser('p5i-kitchen@example.com');
  const CS = await mkUser('p5i-cashier@example.com');
  const WT = await mkUser('p5i-waiter@example.com');
  const GONE = await mkUser('p5i-gone@example.com');
  for (const [uid, role, active] of [[AD, 'admin', true], [MG, 'manager', true], [KT, 'kitchen', true],
                                      [CS, 'cashier', true], [WT, 'waiter', true], [GONE, 'admin', false]]) {
    await q(`insert into public.business_members (business_id, user_id, role, is_active) values ($1, $2, $3, $4)`, [bizI, uid, role, active]);
  }
  // A second business with its own owner: the stranger.
  const ST = await mkUser('p5i-stranger@example.com');
  const bizJ = await asUser(ST, async () =>
    (await one(`insert into public.businesses (owner_id, slug, name_en, timezone) values ($1, 'p5i-other', 'P5I Other', 'Asia/Dhaka') returning id`, [ST])).id);
  const brJ = await asUser(ST, async () =>
    (await one(`insert into public.branches (business_id, slug, name_en) values ($1, 'p5i-other-main', 'Other Main') returning id`, [bizJ])).id);
  const catI = await val(`insert into public.menu_categories (business_id, name_en, sort_order) values ($1, 'P5I Mains', 1) returning id`, [bizI]);
  const catJ = await val(`insert into public.menu_categories (business_id, name_en) values ($1, 'Other Mains') returning id`, [bizJ]);
  const mkDish = (name, price, sku, o = {}) =>
    val(`insert into public.menu_items (business_id, category_id, name_en, name_bn, price, discount_price, sku, sort_order)
         values ($1, $2, $3, $3, $4, $5, $6, $7) returning id`, [bizI, catI, name, price, o.disc ?? null, sku, o.sort ?? 0]);
  const dA = await mkDish('Beef burger', 400, 'SKU-A', { sort: 1 });
  const dB = await mkDish('Chicken wrap', 300, 'SKU-B', { sort: 2, disc: 250 });
  const dC = await mkDish('Fries', 120, 'SKU-C', { sort: 3 });
  const dD = await mkDish('Cola', 60, 'DUP', { sort: 4 });
  const dE = await mkDish('Lemonade', 70, 'DUP', { sort: 5 });
  const dF = await mkDish('Brownie', 150, null, { sort: 6 });
  const dOther = await val(`insert into public.menu_items (business_id, category_id, name_en, price, sku) values ($1, $2, 'Other dish', 10, 'SKU-A') returning id`, [bizJ, catJ]);
  // The manager is limited to the main branch by an assignment.
  const MG2 = await mkUser('p5i-manager-main@example.com');
  await q(`insert into public.business_members (business_id, user_id, role) values ($1, $2, 'manager')`, [bizI, MG2]);
  await q(`insert into public.member_branches (business_id, user_id, branch_id) values ($1, $2, $3)`, [bizI, MG2, br1]);
  ok(!!br1 && !!br2 && !!br3 && !!brJ && !!dA && !!dB && !!dC && !!dD && !!dE && !!dF && !!dOther, 'fixtures are in place');

  const save = (uid, o = {}) => as(uid,
    `select public.save_integration($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13)`,
    [o.biz ?? bizI, o.id ?? null, o.provider ?? 'ez_pos', o.name ?? 'Main POS', o.url === undefined ? 'https://pos.example.com/hooks' : o.url,
     o.price ?? 'ez_menu', o.stock ?? 'none', o.orders ?? true, o.payments ?? true, o.invoices ?? false, o.cancels ?? true,
     o.autoClose ?? true, o.autoOpen ?? true]);
  const get = (uid, id) => as(uid, `select public.get_integration($1)`, [id]);
  const counts = async (id) => (await get(OW, id)).counts;

  // =========================================================================
  section('Phase 5 integrations: connections');
  const created = await save(OW);
  ok(created.ok === true && !!created.id, 'the owner can add a connection');
  const cPos = created.id;
  const row = await one(`select * from public.integration_connections where id = $1`, [cPos]);
  eq([row.provider, row.name, row.status, row.master_menu_price, row.master_stock], ['ez_pos', 'Main POS', 'draft', 'ez_menu', 'none'], 'a new connection is a draft with EZ Menu owning prices and nobody owning stock');
  eq([row.push_orders, row.push_payments, row.push_invoices, row.push_cancellations, row.stock_auto_sold_out, row.stock_auto_restock], [true, true, false, true, true, true], 'the defaults of the push switches');
  eq(row.consecutive_failures, 0, 'a new connection has no failures');
  ok(row.created_by === OW, 'the creator is recorded');
  const adminSave = await save(AD, { provider: 'ez_erp', name: 'Admin ERP', url: 'https://erp.example.com/in' });
  ok(adminSave.ok === true, 'an admin can add a connection');
  const cAdminErp = adminSave.id;
  await throws(() => save(MG), 'a manager cannot add a connection', 'permission');
  await throws(() => save(MG2), 'a branch manager cannot add a connection', 'permission');
  await throws(() => save(KT), 'kitchen staff cannot add a connection', 'permission');
  await throws(() => save(CS), 'a cashier cannot add a connection', 'permission');
  await throws(() => save(WT), 'a waiter cannot add a connection', 'permission');
  await throws(() => save(GONE), 'a removed admin cannot add a connection', 'permission');
  await throws(() => save(ST), 'a stranger cannot add a connection', 'permission');
  await throws(() => anon(`select public.save_integration($1, null, 'ez_pos', 'x')`, [bizI]), 'anonymous visitors cannot call save_integration', 'permission denied');
  await throws(() => save(OW, { name: '   ' }), 'a blank name is refused', 'name');
  await throws(() => save(OW, { name: 'x'.repeat(81) }), 'a name over 80 characters is refused', 'name');
  await throws(() => save(OW, { name: 'Bad provider', provider: 'sap' }), 'an unknown system type is refused', 'EZ POS');
  await throws(() => save(OW, { name: 'Bad price', price: 'both' }), 'an unknown price owner is refused', 'prices');
  await throws(() => save(OW, { name: 'Bad stock', stock: 'maybe' }), 'an unknown stock owner is refused', 'stock');
  await throws(() => save(OW, { name: 'Bad url', url: 'http://pos.example.com' }), 'a plain http address is refused', 'https');
  await throws(() => save(OW, { name: 'Local url', url: 'https://localhost/x' }), 'a local address is refused', 'private');
  await throws(() => save(OW, { name: 'Main POS' }), 'the same name for the same system is refused', 'already exists');
  const sameName = await save(OW, { provider: 'webhook', name: 'Main POS', url: 'https://hooks.example.com/x' });
  ok(sameName.ok === true, 'the same name is allowed for another system type');
  const cHook = sameName.id;
  const noUrl = await save(OW, { provider: 'webhook', name: 'No url yet', url: null });
  ok(noUrl.ok === true, 'a draft may be saved without an address');
  const cNoUrl = noUrl.id;
  const trimmed = await save(OW, { provider: 'webhook', name: '  Padded name  ', url: '  https://hooks.example.com/pad  ' });
  eq(await val(`select name || '|' || base_url from public.integration_connections where id = $1`, [trimmed.id]), 'Padded name|https://hooks.example.com/pad', 'name and address are trimmed');
  await throws(() => save(OW, { id: cPos, provider: 'webhook' }), 'the system type cannot change', 'cannot be changed');
  await throws(() => save(OW, { id: cPos, biz: bizJ }), 'a connection cannot be edited through another business', 'permission');
  await throws(() => save(ST, { id: cPos, biz: bizJ }), 'a stranger cannot edit it through their own business', 'permission');
  const renamed = await save(OW, { id: cPos, name: 'Main POS' , url: 'https://pos.example.com/v2/hooks', invoices: true });
  ok(renamed.ok === true, 'the owner can edit a connection');
  eq(await val(`select base_url from public.integration_connections where id = $1`, [cPos]), 'https://pos.example.com/v2/hooks', 'the edit is stored');
  await save(OW, { id: cPos, invoices: false });
  eq(await val(`select base_url from public.integration_connections where id = $1`, [cPos]), 'https://pos.example.com/hooks', 'and it can be changed back');
  await throws(() => save(OW, { id: cNoUrl, provider: 'webhook', name: 'Main POS', url: null }),
    'renaming onto an existing name is refused', 'already exists');

  const list = await as(OW, `select public.list_integrations($1)`, [bizI]);
  eq(list.connections.length, 5, 'the list shows the connections of the business');
  eq(list.connections.map((c) => c.name).sort(), ['Admin ERP', 'Main POS', 'Main POS', 'No url yet', 'Padded name'], 'the list names them');
  ok(list.connections.every((c) => c.status === 'draft' && c.health === 'draft'), 'all are drafts with draft health');
  ok(list.connections.every((c) => !('inbound_key_hash' in c) && !('api_key' in c)), 'the list never carries a secret or a hash');
  eq((await as(AD, `select public.list_integrations($1)`, [bizI])).connections.length, 5, 'an admin sees the list');
  for (const [who, uid] of [['manager', MG], ['kitchen', KT], ['cashier', CS], ['waiter', WT], ['stranger', ST], ['removed admin', GONE]]) {
    eq(await as(uid, `select public.list_integrations($1)`, [bizI]), { error: 'not_allowed' }, `the list is closed to a ${who}`);
  }
  await throws(() => anon(`select public.list_integrations($1)`, [bizI]), 'the list is closed to anonymous visitors', 'permission denied');
  eq((await as(ST, `select public.list_integrations($1)`, [bizJ])).connections, [], 'the stranger sees an empty list for their own business');
  eq(await as(MG, `select public.get_integration($1)`, [cPos]), { error: 'not_allowed' }, 'get_integration is closed to a manager');
  eq(await as(ST, `select public.get_integration($1)`, [cPos]), { error: 'not_allowed' }, 'get_integration is closed to a stranger');
  eq(await as(OW, `select public.get_integration($1)`, ['00000000-0000-0000-0000-000000000000']), { error: 'not_allowed' }, 'get_integration of nothing is not allowed');
  const detail = await get(OW, cPos);
  eq(detail.connection.name, 'Main POS', 'get_integration returns the settings');
  eq(detail.branches.length, 3, 'get_integration lists every branch for mapping');
  ok(detail.branches.every((b) => b.external_branch_id === null), 'no branch is mapped yet');
  eq([detail.has_api_key, detail.has_signing_secret, detail.connection.has_inbound_key], [false, false, false], 'no credentials and no inbound key yet');
  eq(detail.items_total, 6, 'get_integration counts the dishes');
  eq(detail.items_mapped, 0, 'and how many are mapped');
  eq(detail.counts, { pending: 0, failed: 0, skipped: 0, sent: 0, sent_24h: 0 }, 'and the event counts');

  // 10 connection limit
  for (let i = 0; i < 5; i += 1) await save(OW, { provider: 'webhook', name: `Filler ${i}`, url: null });
  await throws(() => save(OW, { provider: 'webhook', name: 'One too many', url: null }), 'a business is limited to 10 connections', 'at most 10');
  await q(`delete from public.integration_connections where name like 'Filler %' or name = 'Padded name'`);

  // =========================================================================
  section('Phase 5 integrations: credentials and the inbound key');
  const cred = (uid, id, k, s) => as(uid, `select public.save_integration_credentials($1, $2, $3)`, [id, k, s]);
  await throws(() => cred(OW, cPos, null, null), 'empty credentials are refused', 'Enter');
  await throws(() => cred(OW, cPos, '   ', '  '), 'blank credentials are refused', 'Enter');
  await throws(() => cred(OW, cPos, 'short', null), 'a short key is refused', '8 to 300');
  await throws(() => cred(OW, cPos, 'has a space in it', null), 'a key with spaces is refused', '8 to 300');
  await throws(() => cred(OW, cPos, null, 'x'.repeat(301)), 'a very long secret is refused', '8 to 300');
  await throws(() => cred(MG, cPos, 'manager-key-123', null), 'a manager cannot save credentials', 'permission');
  await throws(() => cred(ST, cPos, 'stranger-key-123', null), 'a stranger cannot save credentials', 'permission');
  await throws(() => anon(`select public.save_integration_credentials($1, 'anon-key-12345', null)`, [cPos]), 'anonymous visitors cannot save credentials', 'permission denied');
  const c1 = await cred(OW, cPos, 'api-key-ABCDEFGH-1', 'sign-secret-IJKLMN-1');
  eq(c1, { ok: true, has_api_key: true, has_signing_secret: true }, 'saving returns only flags');
  ok(!JSON.stringify(c1).includes('ABCDEFGH'), 'the answer carries no secret');
  const c2 = await cred(OW, cPos, null, 'sign-secret-IJKLMN-2');
  eq(await val(`select api_key || '|' || signing_secret from public.integration_secrets where connection_id = $1`, [cPos]), 'api-key-ABCDEFGH-1|sign-secret-IJKLMN-2', 'a blank value keeps what is stored');
  const d2 = await get(OW, cPos);
  ok(d2.has_api_key && d2.has_signing_secret, 'get_integration reports the flags');
  ok(!JSON.stringify(d2).includes('ABCDEFGH') && !JSON.stringify(d2).includes('IJKLMN'), 'get_integration never returns a secret');
  ok(!JSON.stringify(await as(OW, `select public.list_integrations($1)`, [bizI])).includes('ABCDEFGH'), 'the list never returns a secret');
  await throws(() => asUser(OW, () => q(`select * from public.integration_secrets`)), 'the owner cannot read the secrets table', 'permission denied');
  await throws(() => asUser(AD, () => q(`select * from public.integration_connections`)), 'staff cannot read the connections table', 'permission denied');
  await throws(() => asUser(OW, () => q(`update public.integration_secrets set api_key = 'hacked-key-123'`)), 'staff cannot write the secrets table', 'permission denied');
  await throws(() => asAnon(() => q(`select * from public.integration_secrets`)), 'anonymous visitors cannot read secrets', 'permission denied');
  for (const t of ['integration_branch_map', 'integration_item_map', 'integration_events', 'integration_sync_log', 'stock_levels']) {
    await throws(() => asUser(OW, () => q(`select * from public.${t}`)), `the ${t} table is closed to staff`, 'permission denied');
  }

  await throws(() => as(MG, `select public.rotate_inbound_key($1)`, [cPos]), 'a manager cannot create an inbound key', 'permission');
  await throws(() => as(ST, `select public.rotate_inbound_key($1)`, [cPos]), 'a stranger cannot create an inbound key', 'permission');
  const k1 = await as(OW, `select public.rotate_inbound_key($1)`, [cPos]);
  ok(k1.ok && /^ezk_[0-9a-f]{64}$/.test(k1.key), 'the inbound key is long and random');
  eq(k1.hint, k1.key.slice(-4), 'the hint is the last four characters');
  const stored = await one(`select inbound_key_hash, inbound_key_hint from public.integration_connections where id = $1`, [cPos]);
  ok(stored.inbound_key_hash !== k1.key && !stored.inbound_key_hash.includes(k1.key), 'only a hash of the key is stored');
  eq(await val(`select count(*)::int from public.integration_connections where inbound_key_hash = $1`, [k1.key]), 0, 'the plain key is not stored anywhere in the table');
  const d3 = await get(OW, cPos);
  eq([d3.connection.has_inbound_key, d3.connection.inbound_key_hint], [true, k1.hint], 'get_integration shows only that a key exists and its hint');
  ok(!JSON.stringify(d3).includes(k1.key) && !JSON.stringify(d3).includes(stored.inbound_key_hash), 'neither the key nor its hash is returned');
  const found = await svc(`select public.find_connection_by_key($1)`, [k1.key]);
  eq([found.id, found.business_id, found.provider, found.status], [cPos, bizI, 'ez_pos', 'draft'], 'the service role finds the connection by key');
  eq(await svc(`select public.find_connection_by_key($1)`, ['  ' + k1.key + '  ']), found, 'surrounding spaces in the key are ignored');
  eq(await svc(`select public.find_connection_by_key($1)`, ['ezk_wrong']), null, 'a wrong key finds nothing');
  eq(await svc(`select public.find_connection_by_key($1)`, ['']), null, 'an empty key finds nothing');
  eq(await svc(`select public.find_connection_by_key(null)`), null, 'a null key finds nothing');
  const k2 = await as(AD, `select public.rotate_inbound_key($1)`, [cPos]);
  ok(k2.key !== k1.key, 'a new key is different');
  eq(await svc(`select public.find_connection_by_key($1)`, [k1.key]), null, 'the old key stops working at once');
  eq((await svc(`select public.find_connection_by_key($1)`, [k2.key])).id, cPos, 'the new key works');
  await throws(() => as(OW, `select public.find_connection_by_key($1)`, [k2.key]), 'signed-in users cannot look a key up', 'permission denied');
  await throws(() => anon(`select public.find_connection_by_key($1)`, [k2.key]), 'anonymous visitors cannot look a key up', 'permission denied');

  // =========================================================================
  section('Phase 5 integrations: switching a connection on and off');
  const setStatus = (uid, id, s) => as(uid, `select public.set_integration_status($1, $2)`, [id, s]);
  await throws(() => setStatus(MG, cPos, 'connected'), 'a manager cannot connect', 'permission');
  await throws(() => setStatus(ST, cPos, 'connected'), 'a stranger cannot connect', 'permission');
  await throws(() => setStatus(OW, cPos, 'draft'), 'draft cannot be chosen', 'connected or paused');
  await throws(() => setStatus(OW, cPos, 'error'), 'error cannot be chosen', 'connected or paused');
  await throws(() => setStatus(OW, cPos, 'paused'), 'a draft cannot be paused', 'Connect it first');
  await throws(() => setStatus(OW, cNoUrl, 'connected'), 'no address and sending on: refused', 'web address');
  await save(OW, { id: cHook, provider: 'webhook', name: 'Main POS', url: 'https://hooks.example.com/x' });
  await throws(() => setStatus(OW, cHook, 'connected'), 'an address without credentials: refused', 'API key or a signing secret');
  await throws(() => setStatus(OW, cAdminErp, 'connected'), 'an address without credentials on another connection: refused', 'API key or a signing secret');
  // A connection that sends nothing and has no address may connect (inbound only), but then it needs a key when it owns data.
  await save(OW, { id: cNoUrl, provider: 'webhook', name: 'No url yet', url: null, orders: false, payments: false, invoices: false, cancels: false, price: 'external' });
  await throws(() => setStatus(OW, cNoUrl, 'connected'), 'owning prices without an inbound key: refused', 'inbound key');
  await as(OW, `select public.rotate_inbound_key($1)`, [cNoUrl]);
  eq((await setStatus(OW, cNoUrl, 'connected')).status, 'connected', 'an inbound only connection can connect without an address');
  await setStatus(OW, cNoUrl, 'paused');
  const cCon = await setStatus(OW, cPos, 'connected');
  eq(cCon, { ok: true, status: 'connected' }, 'the owner connects with an address and credentials');
  eq(await val(`select status from public.integration_connections where id = $1`, [cPos]), 'connected', 'the status is stored');
  await q(`update public.integration_connections set consecutive_failures = 3, last_error = 'old' where id = $1`, [cPos]);
  await setStatus(AD, cPos, 'paused');
  eq(await val(`select status from public.integration_connections where id = $1`, [cPos]), 'paused', 'an admin can pause');
  await setStatus(OW, cPos, 'connected');
  eq(await one(`select consecutive_failures, last_error from public.integration_connections where id = $1`, [cPos]), { consecutive_failures: 0, last_error: null }, 'switching on again clears the failures');
  const log0 = await as(OW, `select public.list_sync_log($1, 50, 0)`, [cPos]);
  ok(log0.entries.some((e) => e.kind === 'status' && e.summary.status === 'paused'), 'pausing is written to the sync log');
  ok(log0.entries.some((e) => e.kind === 'status' && e.summary.status === 'connected'), 'switching on is written to the sync log');
  const activity = await val(`select count(*)::int from public.staff_activity where business_id = $1 and action like 'integration.%'`, [bizI]);
  ok(activity >= 6, 'connection changes are in the activity log');

  // =========================================================================
  section('Phase 5 integrations: branch mapping');
  const mapBranch = (uid, conn, br, ext) => as(uid, `select public.save_branch_map($1, $2, $3)`, [conn, br, ext]);
  await throws(() => mapBranch(MG, cPos, br1, 'POS-1'), 'a manager cannot map branches', 'permission');
  await throws(() => mapBranch(ST, cPos, br1, 'POS-1'), 'a stranger cannot map branches', 'permission');
  await throws(() => mapBranch(OW, cPos, brJ, 'POS-X'), 'a branch of another business cannot be mapped', 'Branch not found');
  await throws(() => mapBranch(OW, cPos, br1, 'x'.repeat(121)), 'a very long branch id is refused', 'too long');
  eq(await mapBranch(OW, cPos, br1, 'POS-1'), { ok: true, mapped: true, retryable_events: 0 }, 'a branch is mapped');
  await throws(() => mapBranch(OW, cPos, br2, 'POS-1'), 'one external branch cannot serve two branches', 'already used');
  await mapBranch(OW, cPos, br2, '  POS-2  ');
  eq(await val(`select external_branch_id from public.integration_branch_map where connection_id = $1 and branch_id = $2`, [cPos, br2]), 'POS-2', 'the external id is trimmed');
  await mapBranch(OW, cPos, br2, 'POS-2B');
  eq(await val(`select external_branch_id from public.integration_branch_map where connection_id = $1 and branch_id = $2`, [cPos, br2]), 'POS-2B', 'mapping again replaces the id');
  eq(await mapBranch(OW, cPos, br2, '   '), { ok: true, mapped: false }, 'a blank id removes the mapping');
  eq(await val(`select count(*)::int from public.integration_branch_map where connection_id = $1`, [cPos]), 1, 'and only that mapping is gone');
  await mapBranch(OW, cPos, br2, 'POS-2');
  const mapped = (await get(OW, cPos)).branches;
  eq(mapped.map((b) => b.external_branch_id), ['POS-1', 'POS-2', null], 'get_integration shows the mapping of each branch');
  await mapBranch(OW, cHook, br1, 'POS-1');
  ok(true, 'the same external id may be used on a different connection');

  // =========================================================================
  section('Phase 5 integrations: dish mapping');
  const mapItem = (uid, conn, item, ext, sku = null) => as(uid, `select public.save_item_map($1, $2, $3, $4)`, [conn, item, ext, sku]);
  const listMap = (uid, conn, o = {}) => as(uid, `select public.list_item_map($1, $2, $3, $4, $5)`, [conn, o.search ?? null, o.limit ?? 50, o.offset ?? 0, o.filter ?? 'all']);
  await throws(() => mapItem(MG, cPos, dA, 'P-A'), 'a manager cannot map dishes', 'permission');
  await throws(() => mapItem(ST, cPos, dA, 'P-A'), 'a stranger cannot map dishes', 'permission');
  await throws(() => mapItem(OW, cPos, dOther, 'P-X'), 'a dish of another business cannot be mapped', 'Dish not found');
  await throws(() => mapItem(OW, cPos, dA, '  '), 'an empty product id is refused', 'product id');
  await throws(() => mapItem(OW, cPos, dA, 'x'.repeat(121)), 'a very long product id is refused', 'product id');
  await throws(() => mapItem(OW, cPos, dA, 'P-A', 'x'.repeat(121)), 'a very long sku is refused', 'too long');
  eq(await mapItem(OW, cPos, dA, 'P-A', 'POS-SKU-A'), { ok: true }, 'a dish is mapped');
  await throws(() => mapItem(OW, cPos, dB, 'P-A'), 'one product cannot serve two dishes', 'already linked to Beef burger');
  await mapItem(OW, cPos, dA, 'P-A2', 'POS-SKU-A2');
  eq(await one(`select external_product_id, external_sku from public.integration_item_map where connection_id = $1 and item_id = $2`, [cPos, dA]), { external_product_id: 'P-A2', external_sku: 'POS-SKU-A2' }, 'mapping the dish again replaces its product');
  await mapItem(OW, cPos, dB, 'P-B');
  await mapItem(OW, cPos, dC, 'P-C');
  eq(await val(`select count(*)::int from public.integration_item_map where connection_id = $1`, [cPos]), 3, 'three dishes are mapped');
  const all = await listMap(OW, cPos);
  eq([all.total, all.mapped, all.unmapped], [6, 3, 3], 'the list counts mapped and unmapped dishes');
  eq(all.items.map((i) => i.name_en), ['Beef burger', 'Chicken wrap', 'Fries', 'Cola', 'Lemonade', 'Brownie'], 'the list shows every dish in menu order, mapped or not');
  eq(all.items[0].external_product_id, 'P-A2', 'a mapped dish shows its product id');
  eq(all.items[5].external_product_id, null, 'an unmapped dish shows nothing');
  eq((await listMap(OW, cPos, { filter: 'mapped' })).items.map((i) => i.name_en), ['Beef burger', 'Chicken wrap', 'Fries'], 'filter mapped');
  eq((await listMap(OW, cPos, { filter: 'unmapped' })).items.map((i) => i.name_en), ['Cola', 'Lemonade', 'Brownie'], 'filter unmapped');
  eq((await listMap(OW, cPos, { filter: 'unmapped' })).total, 3, 'the total follows the filter');
  eq((await listMap(OW, cPos, { filter: 'nonsense' })).total, 6, 'an unknown filter means all');
  eq((await listMap(OW, cPos, { search: 'wrap' })).items.map((i) => i.name_en), ['Chicken wrap'], 'search by dish name');
  eq((await listMap(OW, cPos, { search: 'sku-b' })).items.map((i) => i.name_en), ['Chicken wrap'], 'search by our SKU, any case');
  eq((await listMap(OW, cPos, { search: 'P-C' })).items.map((i) => i.name_en), ['Fries'], 'search by the product id');
  eq((await listMap(OW, cPos, { search: 'POS-SKU-A2' })).items.map((i) => i.name_en), ['Beef burger'], 'search by the external SKU');
  eq((await listMap(OW, cPos, { search: 'zzz' })).total, 0, 'a search with no match is empty');
  eq((await listMap(OW, cPos, { limit: 2, offset: 0 })).items.map((i) => i.name_en), ['Beef burger', 'Chicken wrap'], 'paging: first page');
  eq((await listMap(OW, cPos, { limit: 2, offset: 4 })).items.map((i) => i.name_en), ['Lemonade', 'Brownie'], 'paging: last page');
  eq((await listMap(OW, cPos, { limit: 2 })).total, 6, 'paging keeps the full total');
  eq((await listMap(OW, cHook)).mapped, 0, 'another connection has its own mapping');
  eq(await as(MG, `select public.list_item_map($1, null, 50, 0, 'all')`, [cPos]), { error: 'not_allowed' }, 'the dish list is closed to a manager');
  eq(await as(ST, `select public.list_item_map($1, null, 50, 0, 'all')`, [cPos]), { error: 'not_allowed' }, 'the dish list is closed to a stranger');
  ok(!(await listMap(OW, cPos)).items.some((i) => i.item_id === dOther), 'dishes of another business never show');
  await q(`update public.menu_items set deleted_at = now() where id = $1`, [dF]);
  eq((await listMap(OW, cPos)).total, 5, 'a deleted dish drops out of the list');
  await q(`update public.menu_items set deleted_at = null where id = $1`, [dF]);
  await throws(() => as(MG, `select public.delete_item_map($1, $2)`, [cPos, dC]), 'a manager cannot remove a mapping', 'permission');
  await as(OW, `select public.delete_item_map($1, $2)`, [cPos, dC]);
  eq((await listMap(OW, cPos)).mapped, 2, 'a mapping is removed');
  await as(OW, `select public.delete_item_map($1, $2)`, [cPos, dC]);
  ok(true, 'removing a missing mapping is harmless');
  await mapItem(OW, cPos, dC, 'P-C');

  // bulk import
  const imp = (uid, conn, rows, over = false) => as(uid, `select public.import_item_map($1, $2::jsonb, $3)`, [conn, J(rows), over]);
  await throws(() => imp(MG, cHook, []), 'a manager cannot import', 'permission');
  await throws(() => imp(ST, cHook, []), 'a stranger cannot import', 'permission');
  await throws(() => as(OW, `select public.import_item_map($1, '{"a":1}'::jsonb, false)`, [cHook]), 'rows must be a list', 'list');
  await throws(() => imp(OW, cHook, Array.from({ length: 2001 }, (_, i) => ({ sku: 'SKU-A', external_product_id: `X${i}` }))), 'more than 2000 rows are refused', '2000');
  const r1 = await imp(OW, cHook, [
    { sku: 'SKU-A', external_product_id: 'H-A', external_sku: 'HS-A' },          // matched by sku
    { sku: ' sku-b ', external_product_id: 'H-B' },                               // sku matches ignoring case and spaces
    { item_id: dC, external_product_id: 'H-C' },                                  // matched by id
    { sku: 'NOPE', external_product_id: 'H-N' },                                  // unmatched
    { item_id: '11111111-1111-1111-1111-111111111111', external_product_id: 'H-Z' }, // unknown id
    { item_id: 'not-a-uuid', external_product_id: 'H-Y' },                        // bad id
    { item_id: dOther, external_product_id: 'H-O' },                              // dish of another business
    { sku: 'DUP', external_product_id: 'H-D' },                                   // two dishes share the sku
    { external_product_id: 'H-W' },                                               // no dish given
    { sku: 'SKU-A' },                                                             // no product id
    { sku: 'SKU-A', external_product_id: 'H-B' },                                 // product already used by another dish
    'text',                                                                       // not an object
  ]);
  eq([r1.total, r1.created, r1.updated, r1.unchanged, r1.matched], [12, 3, 0, 0, 3], 'import: totals');
  eq(r1.unmatched_count, 7, 'import: unmatched count');
  eq(r1.conflict_count, 2, 'import: conflict count');
  ok(r1.unmatched.some((u) => u.reason.includes('NOPE')) && r1.unmatched.some((u) => u.reason.includes('No dish with that id'))
     && r1.unmatched.some((u) => u.reason.includes('not valid')) && r1.unmatched.some((u) => u.reason.includes('Give the dish id')), 'import: each unmatched row says why');
  ok(r1.conflicts.some((c) => c.reason.includes('More than one dish')) && r1.conflicts.some((c) => c.reason.includes('already linked to another dish')), 'import: each conflict says why');
  eq(r1.unmatched.map((u) => u.row).sort((a, b) => a - b), [4, 5, 6, 7, 9, 10, 12], 'import: row numbers are reported');
  eq(r1.conflicts.map((c) => c.row).sort((a, b) => a - b), [8, 11], 'import: conflict row numbers are reported');
  eq(await val(`select count(*)::int from public.integration_item_map where connection_id = $1`, [cHook]), 3, 'import: only the clean rows were stored');
  eq(await val(`select external_sku from public.integration_item_map where connection_id = $1 and item_id = $2`, [cHook, dA]), 'HS-A', 'import: the external sku is kept');
  const r2 = await imp(OW, cHook, [{ sku: 'SKU-A', external_product_id: 'H-A' }, { sku: 'SKU-B', external_product_id: 'H-B2' }]);
  eq([r2.created, r2.unchanged, r2.conflict_count], [0, 1, 1], 'import again: the same link is unchanged, a different product for a linked dish is a conflict');
  eq(await val(`select external_product_id from public.integration_item_map where connection_id = $1 and item_id = $2`, [cHook, dB]), 'H-B', 'import: a conflict leaves the old link alone');
  const r3 = await imp(OW, cHook, [{ sku: 'SKU-B', external_product_id: 'H-B2' }], true);
  eq([r3.updated, r3.conflict_count], [1, 0], 'import with overwrite replaces the product of a linked dish');
  eq(await val(`select external_product_id from public.integration_item_map where connection_id = $1 and item_id = $2`, [cHook, dB]), 'H-B2', 'and the new product is stored');
  const r4 = await imp(OW, cHook, [{ sku: 'SKU-C', external_product_id: 'H-B2' }], true);
  eq(r4.conflict_count, 1, 'overwrite never moves a product from one dish to another');
  eq((await imp(OW, cHook, [])).total, 0, 'an empty import is fine');
  const r5 = await imp(OW, cHook, [{ item_id: dF, external_product_id: 'H-F', external_sku: 'x'.repeat(121) }]);
  eq(r5.unmatched_count, 1, 'import: an external sku that is too long is refused');

  // =========================================================================
  section('Phase 5 integrations: orders create events');
  let orderNo = 810000;
  const mkOrder = async (branch, lines, o = {}) => {
    orderNo += 1;
    const total = lines.filter((l) => !l.void).reduce((s, l) => s + l.qty * l.price, 0);
    const id = await val(`insert into public.orders (business_id, branch_id, order_no, order_type, status, subtotal, discount_total, manual_discount, service_charge, tax_label, tax_rate, tax_total, delivery_charge, total, customer_name, customer_phone, table_name)
                          values ($1, $2, $3, 'dine_in', 'new', $4, $5, $5, $6, 'VAT', 5, $7, 0, $8, 'Rafi', '01711000001', 'T4') returning id`,
      [o.biz ?? bizI, branch, orderNo, total, o.discount ?? 0, o.service ?? 0, o.tax ?? 0, total + (o.tax ?? 0) + (o.service ?? 0) - (o.discount ?? 0)]);
    let ln = 0;
    for (const l of lines) {
      ln += 1;
      await q(`insert into public.order_items (order_id, business_id, line_no, item_id, name_en, quantity, unit_price, original_unit_price, line_total, is_voided)
               values ($1, $2, $3, $4, $5, $6, $7, $7, $8, $9)`, [id, o.biz ?? bizI, ln, l.item, l.name, l.qty, l.price, l.qty * l.price, l.void ?? false]);
    }
    return id;
  };
  const setOrder = (id, status) => q(`update public.orders set status = $2 where id = $1`, [id, status]);
  const evs = (conn, extra = '') => q(`select id, kind, status, entity_type, entity_id, dedupe_key, last_error, branch_id, payload, attempts
                                       from public.integration_events where connection_id = $1 ${extra} order by created_at, kind`, [conn]);
  const L = (item, name, qty, price, o = {}) => ({ item, name, qty, price, ...o });

  const o1 = await mkOrder(br1, [L(dA, 'Beef burger', 2, 400), L(dB, 'Chicken wrap', 1, 300), L(dD, 'Cola', 1, 60), L(dC, 'Fries', 1, 120, { void: true })], { tax: 58, service: 40, discount: 20 });
  eq((await evs(cPos)).length, 0, 'an order that is only placed creates no event');
  await setOrder(o1, 'confirmed');
  await setOrder(o1, 'preparing');
  eq((await evs(cPos)).length, 0, 'moving through the kitchen creates no event');
  await setOrder(o1, 'completed');
  let e1 = await evs(cPos);
  eq(e1.map((e) => e.kind), ['order_completed'], 'a completed order creates one event for the connection (invoices are off)');
  eq(e1[0].status, 'pending', 'it is waiting to be sent');
  eq([e1[0].entity_type, e1[0].entity_id, e1[0].dedupe_key], ['order', o1, `order_completed:${o1}`], 'it points at the order and has a dedupe key');
  eq(e1[0].branch_id, br1, 'it belongs to the branch of the order');
  const p1 = e1[0].payload;
  eq(p1.order.order_no, 810001, 'payload: order number');
  eq([p1.order.subtotal, p1.order.discount_total, p1.order.service_charge, p1.order.tax_total, p1.order.total, p1.order.currency],
    [1160, 20, 40, 58, 1238, 'BDT'], 'payload: the money is copied as stored');
  eq([p1.order.tax_label, p1.order.tax_rate, p1.order.order_type, p1.order.table_name], ['VAT', 5, 'dine_in', 'T4'], 'payload: tax label, rate, type and table');
  eq([p1.order.customer_name, p1.order.customer_phone], ['Rafi', '01711000001'], 'payload: the customer');
  eq(p1.branch, { id: br1, name_en: 'P5I Main', name_bn: null, external_id: 'POS-1' }, 'payload: the branch with the external id');
  eq(p1.items.length, 3, 'payload: a voided line is left out');
  eq(p1.items[0].external_product_id, 'P-A2', 'payload: a mapped dish carries the external product id');
  eq(p1.items[0].external_sku, 'POS-SKU-A2', 'payload: and the external sku');
  eq(p1.items[0].sku, 'SKU-A', 'payload: and our own sku');
  eq(p1.items[2].external_product_id, null, 'payload: an unmapped dish has no external product id');
  eq(p1.unmapped_items, 1, 'payload: the number of unmapped dishes is counted');
  eq([p1.items[0].quantity, p1.items[0].unit_price, p1.items[0].line_total], [2, 400, 800], 'payload: quantity, unit price and line total');
  ok(!('invoice' in p1) && !('payment' in p1), 'payload: no invoice or payment block on an order event');

  await setOrder(o1, 'completed');
  eq((await evs(cPos)).length, 1, 'setting the same status again creates nothing new');
  await q(`update public.orders set note = 'late note' where id = $1`, [o1]);
  eq((await evs(cPos)).length, 1, 'other changes to the order create nothing');
  await q(`select public._integration_enqueue('order_completed', $1, 'order', $1, $2)`, [o1, `order_completed:${o1}`]);
  eq((await evs(cPos)).length, 1, 'queueing the same event twice is idempotent');
  eq(await val(`select count(*)::int from public.integration_events where connection_id = $1 and dedupe_key = $2`, [cPos, `order_completed:${o1}`]), 1, 'one row per dedupe key');

  // payments and refunds
  const pay = (order, kind, amount, o = {}) => val(`insert into public.payments (order_id, business_id, branch_id, kind, method, amount, status, provider, reference, channel)
                                                    values ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10) returning id`,
    [order, bizI, o.branch ?? br1, kind, o.method ?? 'cash', amount, o.status ?? 'succeeded', o.provider ?? null, o.ref ?? null, o.channel ?? null]);
  const pid1 = await pay(o1, 'payment', 1000, { method: 'online', provider: 'sslcommerz', ref: 'P5I-BANK-1', channel: 'bkash' });
  e1 = await evs(cPos);
  eq(e1.map((e) => e.kind), ['order_completed', 'payment_recorded'], 'a succeeded payment creates a payment event');
  const payEv = e1.find((e) => e.kind === 'payment_recorded');
  eq([payEv.entity_type, payEv.entity_id, payEv.dedupe_key], ['payment', pid1, `payment_recorded:${pid1}`], 'the payment event points at the payment');
  eq([payEv.payload.payment.amount, payEv.payload.payment.method, payEv.payload.payment.reference, payEv.payload.payment.channel, payEv.payload.payment.provider], [1000, 'online', 'P5I-BANK-1', 'bkash', 'sslcommerz'], 'the payment block has amount, method, reference, channel and provider');
  eq(payEv.payload.payments.length, 1, 'the payment event lists the payments so far');
  const pidPending = await pay(o1, 'payment', 238, { status: 'pending' });
  eq((await evs(cPos)).length, 2, 'a pending payment creates nothing');
  await q(`update public.payments set status = 'succeeded' where id = $1`, [pidPending]);
  eq((await evs(cPos)).filter((e) => e.kind === 'payment_recorded').length, 2, 'a payment that becomes succeeded creates an event');
  await q(`update public.payments set note = 'again' where id = $1`, [pidPending]);
  await q(`update public.payments set status = 'succeeded' where id = $1`, [pidPending]);
  eq((await evs(cPos)).filter((e) => e.kind === 'payment_recorded').length, 2, 'a payment updated without changing status creates nothing');
  const pidFailed = await pay(o1, 'payment', 50, { status: 'failed' });
  await q(`update public.payments set status = 'cancelled' where id = $1`, [pidFailed]);
  eq((await evs(cPos)).filter((e) => e.kind === 'payment_recorded').length, 2, 'a failed or cancelled payment creates nothing');
  const rid = await pay(o1, 'refund', 100);
  const refEv = (await evs(cPos)).find((e) => e.kind === 'refund_issued');
  ok(!!refEv && refEv.entity_id === rid && refEv.payload.payment.kind === 'refund' && refEv.payload.payment.amount === 100, 'a refund creates a refund event');
  eq(refEv.dedupe_key, `refund_issued:${rid}`, 'the refund has its own dedupe key');

  // cancellations
  const o2 = await mkOrder(br1, [L(dA, 'Beef burger', 1, 400)]);
  await setOrder(o2, 'cancelled');
  const canc = (await evs(cPos)).filter((e) => e.kind === 'order_cancelled');
  eq(canc.length, 1, 'a cancelled order creates a cancellation event');
  eq(canc[0].payload.order.status, 'cancelled', 'and it says the order is cancelled');
  const o2b = await mkOrder(br1, [L(dA, 'Beef burger', 1, 400)]);
  await setOrder(o2b, 'rejected');
  eq((await evs(cPos)).filter((e) => e.kind === 'order_cancelled').length, 2, 'a rejected order also creates a cancellation event');

  // unmapped branch becomes a visible skipped event
  const o3 = await mkOrder(br3, [L(dA, 'Beef burger', 1, 400)]);
  await setOrder(o3, 'completed');
  const sk = (await evs(cPos, `and branch_id = '${br3}'`));
  eq(sk.length, 1, 'an order of an unmapped branch is not lost');
  eq([sk[0].status, sk[0].last_error], ['skipped', 'Branch not mapped'], 'it is a skipped event that says the branch is not mapped');
  eq(sk[0].payload.branch.external_id, null, 'its payload has no external branch id yet');

  // other business is never touched
  const bizJOrder = await mkOrder(brJ, [L(dOther, 'Other dish', 1, 10)], { biz: bizJ });
  await setOrder(bizJOrder, 'completed');
  eq(await val(`select count(*)::int from public.integration_events where business_id = $1`, [bizJ]), 0, 'a business without connections creates no events');
  eq(await val(`select count(*)::int from public.integration_events where connection_id = $1 and entity_id = $2`, [cPos, bizJOrder]), 0, 'and an order of another business never reaches this connection');

  // switches and states
  await save(OW, { id: cPos, orders: false, payments: false, cancels: false, invoices: true });
  const o4 = await mkOrder(br1, [L(dA, 'Beef burger', 1, 400)]);
  await setOrder(o4, 'completed');
  await pay(o4, 'payment', 400);
  const o4c = await mkOrder(br1, [L(dA, 'Beef burger', 1, 400)]);
  await setOrder(o4c, 'cancelled');
  const only = (await evs(cPos, `and (entity_id = '${o4}' or entity_id = '${o4c}')`));
  eq(only.map((e) => e.kind), ['invoice_issued'], 'with the switches off only the invoice is queued');
  const inv = only[0].payload.invoice;
  eq(inv.number, `P5I-MAIN-${String(orderNo - 1).padStart(6, '0')}`, 'the invoice number is the branch code and the order number');
  eq([inv.tax_label, inv.tax_rate, inv.total], ['VAT', 5, 400], 'the invoice block carries the tax label, rate and total');
  await save(OW, { id: cPos, orders: true, payments: true, cancels: true, invoices: false });
  await setStatus(OW, cPos, 'paused');
  const o5 = await mkOrder(br1, [L(dA, 'Beef burger', 1, 400)]);
  await setOrder(o5, 'completed');
  eq((await evs(cPos, `and entity_id = '${o5}'`)).length, 0, 'a paused connection queues nothing');
  await setStatus(OW, cPos, 'connected');
  await q(`update public.integration_connections set status = 'error' where id = $1`, [cPos]);
  const o6 = await mkOrder(br1, [L(dA, 'Beef burger', 1, 400)]);
  await setOrder(o6, 'completed');
  eq((await evs(cPos, `and entity_id = '${o6}'`)).length, 1, 'a connection in error keeps queueing so nothing is lost');
  await q(`update public.integration_connections set status = 'draft' where id = $1`, [cHook]);
  eq((await evs(cHook)).length, 0, 'a draft connection queued nothing');
  await q(`update public.integration_connections set status = 'connected' where id = $1`, [cPos]);

  // a failure while queuing never stops the order
  await q(`alter function public._integration_order_payload(uuid, uuid, text, uuid) rename to _integration_order_payload_x`);
  const o7 = await mkOrder(br1, [L(dA, 'Beef burger', 1, 400)]);
  await setOrder(o7, 'completed');
  eq(await val(`select status from public.orders where id = $1`, [o7]), 'completed', 'an order still completes when queuing fails');
  const errLog = await q(`select summary from public.integration_sync_log where connection_id = $1 and kind = 'enqueue' and status = 'error'`, [cPos]);
  ok(errLog.length >= 1 && String(errLog[0].summary.order_id) === String(o7), 'the failure is written to the sync log');
  const pidErr = await pay(o7, 'payment', 10);
  eq(await val(`select status from public.payments where id = $1`, [pidErr]), 'succeeded', 'a payment is still recorded when queuing fails');
  await q(`alter function public._integration_order_payload_x(uuid, uuid, text, uuid) rename to _integration_order_payload`);
  const o8 = await mkOrder(br1, [L(dA, 'Beef burger', 1, 400)]);
  await setOrder(o8, 'completed');
  eq((await evs(cPos, `and entity_id = '${o8}'`)).length, 1, 'queuing works again once the cause is gone');

  // =========================================================================
  section('Phase 5 integrations: sending and retrying');
  const claim = (n = 20) => svc(`select public.claim_integration_events($1)`, [n]);
  const complete = (id, okFlag, err = null, wait = null) => svc(`select public.complete_integration_event($1, $2, $3, $4)`, [id, okFlag, err, wait]);
  const eventRow = (id) => one(`select status, attempts, last_error, sent_at, locked_at, next_attempt_at, extract(epoch from (next_attempt_at - now()))::int as wait from public.integration_events where id = $1`, [id]);
  await q(`update public.integration_events set status = 'skipped', last_error = 'cleared for the send tests' where connection_id <> $1`, [cPos]);
  // Only this connection's pending events are in play now.
  const pendingBefore = await val(`select count(*)::int from public.integration_events where connection_id = $1 and status = 'pending'`, [cPos]);
  ok(pendingBefore >= 8, 'several events are waiting');
  await throws(() => asUser(OW, () => q(`select public.claim_integration_events(5)`)), 'staff cannot claim events', 'permission denied');
  await throws(() => asAnon(() => q(`select public.claim_integration_events(5)`)), 'anonymous visitors cannot claim events', 'permission denied');
  await throws(() => asUser(OW, () => q(`select public.complete_integration_event($1, true, null, null)`, [e1[0].id])), 'staff cannot complete events', 'permission denied');
  const first = await claim(3);
  eq(first.length, 3, 'a claim returns at most the limit');
  const ev0 = first[0];
  eq(Object.keys(ev0).sort(), ['branch', 'business', 'connection', 'event', 'secrets'], 'a claim returns the event, connection, secrets, business and branch');
  eq([ev0.connection.id, ev0.connection.provider, ev0.connection.base_url], [cPos, 'ez_pos', 'https://pos.example.com/hooks'], 'the connection block has the address');
  eq([ev0.secrets.api_key, ev0.secrets.signing_secret], ['api-key-ABCDEFGH-1', 'sign-secret-IJKLMN-2'], 'the service role gets the secrets to sign with');
  eq([ev0.business.slug, ev0.business.name_en], ['p5i-grill', 'P5I Grill'], 'the business block');
  eq(ev0.branch.external_id, 'POS-1', 'the branch block has the external id');
  eq(ev0.event.attempts, 1, 'a claim counts the attempt');
  eq((await eventRow(ev0.event.id)).status, 'sending', 'claimed events are marked sending');
  const second = await claim(50);
  ok(second.every((x) => !first.some((y) => y.event.id === x.event.id)), 'a second claim never returns events that are being sent');
  eq(first.length + second.length, pendingBefore, 'between the two claims every waiting event was taken once');
  eq((await claim(50)).length, 0, 'nothing is left to claim');
  ok(!first.concat(second).some((x) => x.event.kind === 'order_completed' && x.branch.external_id === null), 'skipped events are never claimed');

  eq(await complete(ev0.event.id, true), { ok: true, status: 'sent' }, 'a successful send is recorded');
  const sent0 = await eventRow(ev0.event.id);
  eq(sent0.status, 'sent', 'the event is sent');
  ok(sent0.sent_at !== null && sent0.locked_at === null && sent0.last_error === null, 'with a time, no lock and no error');
  const connAfter = await one(`select last_success_at, consecutive_failures, last_error from public.integration_connections where id = $1`, [cPos]);
  ok(connAfter.last_success_at !== null && connAfter.consecutive_failures === 0, 'the connection records its last success');
  eq(await complete(ev0.event.id, true), { ok: false, error: 'not_sending' }, 'completing an event twice is refused');
  eq(await complete('00000000-0000-0000-0000-000000000000', true), { ok: false, error: 'not_sending' }, 'completing an unknown event is refused');

  // failures and backoff
  const ev1 = first[1].event.id;
  eq(await complete(ev1, false, 'HTTP 500'), { ok: true, status: 'pending' }, 'a failed send goes back to waiting');
  let r = await eventRow(ev1);
  eq([r.status, r.attempts, r.last_error], ['pending', 1, 'HTTP 500'], 'with its error and attempts');
  ok(r.wait >= 20 && r.wait <= 31, 'the first retry waits about 30 seconds');
  eq((await claim(50)).filter((x) => x.event.id === ev1).length, 0, 'an event is not claimed before its retry time');
  await q(`update public.integration_events set next_attempt_at = now() - interval '1 second' where id = $1`, [ev1]);
  const again = (await claim(50)).filter((x) => x.event.id === ev1);
  eq([again.length, again[0].event.attempts], [1, 2], 'it is claimed again when due, with the attempt counted');
  await complete(ev1, false, 'HTTP 502');
  r = await eventRow(ev1);
  ok(r.wait >= 110 && r.wait <= 121, 'the second retry waits about 2 minutes');
  await q(`update public.integration_events set next_attempt_at = now() - interval '1 second', attempts = 2 where id = $1`, [ev1]);
  await claim(50);
  await complete(ev1, false, 'HTTP 503', 7);
  r = await eventRow(ev1);
  ok(r.wait >= 5 && r.wait <= 8, 'a retry time given by the other system is used');
  await q(`update public.integration_events set next_attempt_at = now() - interval '1 second' where id = $1`, [ev1]);
  await claim(50);
  await complete(ev1, false, 'HTTP 429', 999999);
  r = await eventRow(ev1);
  ok(r.wait > 86300 && r.wait <= 86400, 'a retry time is capped at one day');
  await q(`update public.integration_events set next_attempt_at = now() - interval '1 second' where id = $1`, [ev1]);
  await claim(50);
  await complete(ev1, false, null);
  eq((await eventRow(ev1)).last_error, 'The send failed', 'a missing error text is replaced by a plain one');
  const connFail = await one(`select consecutive_failures, last_error, status from public.integration_connections where id = $1`, [cPos]);
  eq(connFail.consecutive_failures, 5, 'five failures in a row are counted on the connection');
  eq(connFail.status, 'error', 'five failures in a row put the connection in error');
  ok(connFail.last_error !== null, 'and the last error is kept');
  const logErr = await as(OW, `select public.list_sync_log($1, 50, 0)`, [cPos]);
  ok(logErr.entries.some((e) => e.kind === 'connection_error' && e.status === 'error'), 'the change to error is written to the sync log');
  const h = (await as(OW, `select public.list_integrations($1)`, [bizI])).connections.find((c) => c.id === cPos);
  eq(h.health, 'error', 'the list shows the error health');
  // an error connection still sends, and a success brings it back
  await q(`update public.integration_events set next_attempt_at = now() - interval '1 second' where id = $1`, [ev1]);
  const claimedErr = await claim(50);
  ok(claimedErr.some((x) => x.event.id === ev1), 'a connection in error still gets its events claimed');
  await complete(ev1, true);
  const recovered = await one(`select status, consecutive_failures, last_error from public.integration_connections where id = $1`, [cPos]);
  eq(recovered, { status: 'connected', consecutive_failures: 0, last_error: null }, 'one success brings an error connection back and clears its failures');
  const logRec = await as(OW, `select public.list_sync_log($1, 50, 0)`, [cPos]);
  ok(logRec.entries.some((e) => e.kind === 'recovered'), 'the recovery is written to the sync log');

  // permanent refusal and the eighth attempt
  await q(`update public.integration_events set status = 'pending', attempts = 0, next_attempt_at = now() where id = $1`, [ev1]);
  await claim(50);
  eq(await complete(ev1, false, 'HTTP 400 bad payload', -1), { ok: true, status: 'failed' }, 'a refusal for good fails the event at once');
  eq((await eventRow(ev1)).status, 'failed', 'and it stays failed');
  const logFail = await as(OW, `select public.list_sync_log($1, 50, 0)`, [cPos]);
  ok(logFail.entries.some((e) => e.kind === 'payment_recorded' && e.status === 'error' && e.summary.event_id === ev1), 'a failed event is written to the sync log');
  eq((await claim(50)).filter((x) => x.event.id === ev1).length, 0, 'a failed event is not claimed again');
  const ev3 = second[0].event.id;
  await q(`update public.integration_events set status = 'sending', attempts = 8, locked_at = now() where id = $1`, [ev3]);
  eq((await complete(ev3, false, 'HTTP 500')).status, 'failed', 'the eighth failed attempt ends in failed');
  await q(`update public.integration_connections set consecutive_failures = 0, status = 'connected' where id = $1`, [cPos]);

  // stale locks
  const ev4 = second[1].event.id;
  await q(`update public.integration_events set status = 'sending', attempts = 1, locked_at = now() - interval '11 minutes' where id = $1`, [ev4]);
  const stale = (await claim(50)).filter((x) => x.event.id === ev4);
  eq([stale.length, stale[0]?.event.attempts], [1, 2], 'a send that never reported back is claimed again after 10 minutes');
  await q(`update public.integration_events set status = 'sending', attempts = 1, locked_at = now() - interval '2 minutes' where id = $1`, [ev4]);
  eq((await claim(50)).filter((x) => x.event.id === ev4).length, 0, 'but not earlier');
  await complete(ev4, true).catch(() => null);
  await q(`update public.integration_events set status = 'sent' where id = $1`, [ev4]);

  // pause stops claims, resume lets them flow
  const evP = await one(`select id from public.integration_events where connection_id = $1 and status = 'failed' limit 1`, [cPos]);
  await q(`update public.integration_events set status = 'pending', attempts = 0, next_attempt_at = now() where id = $1`, [evP.id]);
  await setStatus(OW, cPos, 'paused');
  eq((await claim(50)).length, 0, 'a paused connection is not claimed');
  await setStatus(OW, cPos, 'connected');
  eq((await claim(50)).filter((x) => x.event.id === evP.id).length, 1, 'and its waiting events flow again once it is switched on');
  await complete(evP.id, true);

  // =========================================================================
  section('Phase 5 integrations: events screen functions');
  await q(`update public.integration_events set status = 'sent', sent_at = now() where connection_id = $1 and status in ('pending', 'sending')`, [cPos]);
  const listEv = (uid, conn, st = null, limit = 50, offset = 0) => as(uid, `select public.list_integration_events($1, $2, $3, $4)`, [conn, st, limit, offset]);
  const lall = await listEv(OW, cPos);
  ok(lall.total >= 10 && lall.events.length === Math.min(50, lall.total), 'the list returns the events of the connection');
  ok(lall.events.every((e, i, a) => i === 0 || a[i - 1].created_at >= e.created_at), 'newest first');
  const sample = lall.events.find((e) => e.kind === 'order_completed' && e.order_no === '810001');
  ok(!!sample && sample.total === '1238.00' || (!!sample && Number(sample.total) === 1238), 'an event row shows the order number and total');
  ok(lall.events.some((e) => e.kind === 'payment_recorded' && Number(e.amount) === 1000), 'a payment row shows its amount');
  ok(lall.events.some((e) => e.unmapped_items === '1'), 'a row shows how many dishes were unmapped');
  eq((await listEv(OW, cPos, 'skipped')).events.every((e) => e.status === 'skipped'), true, 'filter by status');
  const failedList = await listEv(OW, cPos, 'failed');
  ok(failedList.total >= 1, 'there are failed events');
  eq((await listEv(OW, cPos, 'bogus')).total, lall.total, 'an unknown status filter means all');
  eq((await listEv(OW, cPos, null, 2, 0)).events.length, 2, 'paging: limit');
  eq((await listEv(OW, cPos, null, 2, 2)).events[0].id, lall.events[2].id, 'paging: offset');
  eq(await listEv(MG, cPos), { error: 'not_allowed' }, 'the events are closed to a manager');
  eq(await listEv(ST, cPos), { error: 'not_allowed' }, 'the events are closed to a stranger');
  await throws(() => anon(`select public.list_integration_events($1, null, 50, 0)`, [cPos]), 'the events are closed to anonymous visitors', 'permission denied');
  ok(lall.counts.failed >= 1 && lall.counts.skipped >= 1, 'the counts are returned with the list');

  // retry and skip
  const retry = (uid, id) => as(uid, `select public.retry_integration_event($1)`, [id]);
  const failedId = failedList.events[0].id;
  await throws(() => retry(MG, failedId), 'a manager cannot retry', 'permission');
  await throws(() => retry(ST, failedId), 'a stranger cannot retry', 'permission');
  eq(await retry(OW, failedId), { ok: true, status: 'pending' }, 'a failed event can be retried');
  eq(await one(`select status, attempts, last_error from public.integration_events where id = $1`, [failedId]), { status: 'pending', attempts: 0, last_error: null }, 'a retry resets the attempts and the error');
  await throws(() => retry(OW, failedId), 'a waiting event cannot be retried', 'failed or skipped');
  await throws(() => retry(OW, ev0.event.id), 'a sent event cannot be retried', 'failed or skipped');
  const skipEv = await one(`select id from public.integration_events where connection_id = $1 and branch_id = $2 and status = 'skipped'`, [cPos, br3]);
  await throws(() => retry(OW, skipEv.id), 'a skipped event of an unmapped branch cannot be retried', 'Map the branch');
  await q(`update public.integration_events set status = 'sent', sent_at = now() where connection_id = $1 and status = 'failed'`, [cPos]);
  eq((await as(OW, `select public.retry_failed_events($1)`, [cPos])).queued, 0, 'retry all leaves an event whose branch is still unmapped alone');
  eq((await as(OW, `select public.retry_failed_events($1)`, [cPos])).still_waiting, 1, 'and says how many are still waiting');
  eq((await mapBranch(OW, cPos, br3, 'POS-3')).retryable_events, 1, 'mapping the branch says how many events can be retried');
  eq(await as(OW, `select (public.retry_failed_events($1) ->> 'queued')::int`, [cPos]), 1, 'retry all queues the event of the branch that is now mapped');
  const re = await one(`select status, payload from public.integration_events where id = $1`, [skipEv.id]);
  eq([re.status, re.payload.branch.external_id], ['pending', 'POS-3'], 'the payload is rebuilt with the external branch id');
  const skipPending = await one(`select id from public.integration_events where connection_id = $1 and status = 'pending' limit 1`, [cPos]);
  await throws(() => as(MG, `select public.skip_integration_event($1)`, [skipPending.id]), 'a manager cannot skip', 'permission');
  eq(await as(OW, `select public.skip_integration_event($1)`, [skipPending.id]), { ok: true, status: 'skipped' }, 'a waiting event can be skipped');
  eq(await val(`select last_error from public.integration_events where id = $1`, [skipPending.id]), 'Skipped by staff', 'and says so');
  await throws(() => as(OW, `select public.skip_integration_event($1)`, [skipPending.id]), 'a skipped event cannot be skipped again', 'waiting or failed');
  const sentId = (await listEv(OW, cPos, 'sent')).events[0].id;
  await throws(() => as(OW, `select public.skip_integration_event($1)`, [sentId]), 'a sent event cannot be skipped', 'waiting or failed');
  await throws(() => retry(OW, '00000000-0000-0000-0000-000000000000'), 'an unknown event cannot be retried', 'permission');
  await throws(() => as(MG, `select public.retry_failed_events($1)`, [cPos]), 'a manager cannot retry all', 'permission');
  eq(await retry(OW, skipPending.id), { ok: true, status: 'pending' }, 'an event skipped by staff can be put back');

  // test event
  await throws(() => as(MG, `select public.send_test_event($1)`, [cPos]), 'a manager cannot send a test', 'permission');
  await throws(() => as(OW, `select public.send_test_event($1)`, [cNoUrl]), 'a test needs the connection to be on', 'switch the connection on');
  await setStatus(OW, cNoUrl, 'connected');
  await throws(() => as(OW, `select public.send_test_event($1)`, [cNoUrl]), 'a test needs an address', 'web address');
  const t1 = await as(OW, `select public.send_test_event($1)`, [cPos]);
  ok(t1.ok && !!t1.event_id, 'a test event is queued');
  const tRow = await one(`select kind, entity_type, branch_id, payload, status from public.integration_events where id = $1`, [t1.event_id]);
  eq([tRow.kind, tRow.entity_type, tRow.branch_id, tRow.payload.test, tRow.status], ['test', 'test', null, true, 'pending'], 'it is a test event without a branch');
  const tClaim = (await claim(50)).find((x) => x.event.id === t1.event_id);
  eq([tClaim.event.kind, tClaim.branch.external_id], ['test', null], 'the dispatcher gets it like any event');
  await complete(t1.event_id, false, 'HTTP 404', -1);
  eq((await retry(OW, t1.event_id)).status, 'pending', 'a failed test event can be retried without a branch');

  // log
  const lg = (uid, id, limit = 50, offset = 0) => as(uid, `select public.list_sync_log($1, $2, $3)`, [id, limit, offset]);
  ok((await lg(OW, cPos)).total >= 5, 'the sync log has entries');
  eq((await lg(OW, cPos, 2, 0)).entries.length, 2, 'the sync log pages');
  eq(await lg(MG, cPos), { error: 'not_allowed' }, 'the sync log is closed to a manager');
  eq(await lg(ST, cPos), { error: 'not_allowed' }, 'the sync log is closed to a stranger');

  // =========================================================================
  section('Phase 5 integrations: an ERP that owns prices and stock');
  const cErp = (await save(OW, { provider: 'ez_erp', name: 'Head office ERP', url: 'https://erp.example.com/api', price: 'external', stock: 'external' })).id;
  await cred(OW, cErp, 'erp-api-key-0001', 'erp-signing-0001');
  await throws(() => setStatus(OW, cErp, 'connected'), 'an ERP that owns data needs an inbound key before it connects', 'inbound key');
  const erpKey = (await as(OW, `select public.rotate_inbound_key($1)`, [cErp])).key;
  const inboundBefore = await svc(`select public.apply_inbound_prices($1, '[]'::jsonb)`, [cErp]);
  eq(inboundBefore.error, 'connection_not_active', 'a draft connection takes nothing in');
  await setStatus(OW, cErp, 'connected');
  await mapBranch(OW, cErp, br1, 'E-1');
  await mapBranch(OW, cErp, br2, 'E-2');
  for (const [d, p, s] of [[dA, 'E-A', 'ESKU-A'], [dB, 'E-B', 'ESKU-B'], [dC, 'E-C', 'ESKU-C'], [dD, 'E-D', null], [dE, 'E-E', null]]) await mapItem(OW, cErp, d, p, s);
  const inPrices = (rows, conn = cErp) => svc(`select public.apply_inbound_prices($1, $2::jsonb)`, [conn, J(rows)]);
  const inStock = (rows, conn = cErp) => svc(`select public.apply_inbound_stock($1, $2::jsonb)`, [conn, J(rows)]);
  const priceOf = async (id) => Number(await val(`select price from public.menu_items where id = $1`, [id]));
  const discOf = async (id) => {
    const d = await val(`select discount_price from public.menu_items where id = $1`, [id]);
    return d === null ? null : Number(d);
  };
  const sold = async (branch, item) => (await val(`select coalesce((select is_sold_out from public.branch_item_settings where branch_id = $1 and item_id = $2), false)`, [branch, item]));
  const stockRow = (branch, item) => one(`select quantity::float8 as quantity, low_level::float8 as low_level, source, connection_id, closed_by_stock from public.stock_levels where branch_id = $1 and item_id = $2`, [branch, item]);

  await throws(() => asUser(OW, () => q(`select public.apply_inbound_prices($1, '[]'::jsonb)`, [cErp])), 'staff cannot apply inbound prices', 'permission denied');
  await throws(() => asUser(OW, () => q(`select public.apply_inbound_stock($1, '[]'::jsonb)`, [cErp])), 'staff cannot apply inbound stock', 'permission denied');
  await throws(() => asAnon(() => q(`select public.apply_inbound_stock($1, '[]'::jsonb)`, [cErp])), 'anonymous visitors cannot apply inbound stock', 'permission denied');
  await throws(() => asUser(OW, () => q(`select public.get_integration_menu($1)`, [cErp])), 'staff cannot read the integration menu directly', 'permission denied');
  eq((await inPrices([], '00000000-0000-0000-0000-000000000000')).error, 'not_found', 'prices for an unknown connection are refused');
  eq((await inStock([], '00000000-0000-0000-0000-000000000000')).error, 'not_found', 'stock for an unknown connection is refused');
  eq((await svc(`select public.apply_inbound_prices($1, '{"a":1}'::jsonb)`, [cErp])).error, 'invalid_rows', 'prices: rows must be a list');
  eq((await svc(`select public.apply_inbound_stock($1, '"x"'::jsonb)`, [cErp])).error, 'invalid_rows', 'stock: rows must be a list');
  eq((await inPrices(Array.from({ length: 5001 }, () => ({})))).error, 'too_many_rows', 'prices: more than 5000 rows are refused');
  eq((await inStock(Array.from({ length: 5001 }, () => ({})))).error, 'too_many_rows', 'stock: more than 5000 rows are refused');

  section('Phase 5 integrations: inbound prices');
  // EZ Menu owns prices on cPos: the same call is refused with a reason and nothing changes.
  const refused = await inPrices([{ external_product_id: 'P-A2', price: 999 }], cPos);
  eq([refused.ok, refused.error, refused.applied], [false, 'price_master_is_ez_menu', 0], 'with EZ Menu as the owner an inbound price is refused');
  ok(refused.reason.includes('owned by EZ Menu'), 'and the reason says why');
  eq(await priceOf(dA), 400, 'the price did not change');
  const logRef = await lg(OW, cPos, 5, 0);
  ok(logRef.entries.some((e) => e.direction === 'in' && e.kind === 'prices' && e.status === 'rejected'), 'the refusal is written to the sync log');
  // The ERP owns prices.
  const ap = await inPrices([
    { external_product_id: 'E-A', price: 450 },                                       // base price up
    { external_product_id: 'E-B', price: 200 },                                       // below the old discount of 250: discount cleared
    { external_product_id: 'E-C', price: 120 },                                       // unchanged
    { external_product_id: 'E-D', price: 65, discount_price: 55 },                    // new discount
    { external_product_id: 'E-E', price: 75, external_branch_id: 'E-2' },             // a branch price
    { external_product_id: 'UNKNOWN', price: 10 },                                    // not mapped
    { external_product_id: 'E-A', price: 10, external_branch_id: 'NO-BRANCH' },       // branch not mapped
    { external_product_id: 'E-A', price: -5 },                                        // negative
    { external_product_id: 'E-A', price: '450' },                                     // text price
    { external_product_id: 'E-A', price: 99999999999 },                               // too large
    { external_product_id: 'E-A', price: 100, discount_price: 200 },                  // discount above price
    { external_product_id: 'E-A', price: 100, discount_price: 'ten' },                // bad discount
    { price: 10 },                                                                    // no product
    7,                                                                                // not an object
  ]);
  eq([ap.ok, ap.status, ap.rows, ap.applied, ap.unchanged, ap.rejected], [true, 'partial', 14, 4, 1, 9], 'prices: counts of applied, unchanged and rejected rows');
  eq(await priceOf(dA), 450, 'prices: a mapped dish takes the new price');
  eq(await priceOf(dB), 200, 'prices: a lower price is applied');
  eq(await discOf(dB), null, 'prices: a discount above the new price is cleared');
  eq(await priceOf(dC), 120, 'prices: an unchanged price stays');
  eq([await priceOf(dD), await discOf(dD)], [65, 55], 'prices: a discount price is applied with the price');
  eq(await priceOf(dE), 70, 'prices: a branch price leaves the base price alone');
  eq(await one(`select price::float8 as price, discount_price from public.branch_item_settings where branch_id = $1 and item_id = $2`, [br2, dE]), { price: 75, discount_price: null }, 'prices: a branch price is stored as a branch override');
  const chA = ap.changes.find((c) => c.item_id === dA);
  eq([chA.old_price, chA.new_price, chA.branch_id], [400, 450, null], 'prices: each change reports the old and the new price');
  eq(ap.changes.find((c) => c.item_id === dB).discount_cleared, true, 'prices: a cleared discount is reported');
  eq(ap.changes.find((c) => c.item_id === dE).branch_id, br2, 'prices: a branch change names the branch');
  eq(ap.changes.length, 4, 'prices: unchanged rows are not listed as changes');
  const reasons = ap.problems.map((p) => p.status).sort();
  eq(reasons, ['invalid', 'invalid', 'invalid', 'invalid', 'invalid', 'invalid', 'invalid', 'unmapped_branch', 'unmapped_item'], 'prices: every refused row has a status');
  const lgp = (await lg(OW, cErp, 5, 0)).entries.find((e) => e.kind === 'prices');
  eq([lgp.direction, lgp.status, lgp.summary.applied, lgp.summary.changes.length], ['in', 'partial', 4, 4], 'prices: the sync log keeps the changes');
  eq(lgp.summary.changes.find((c) => c.item_id === dA).old_price, 400, 'prices: the log keeps the old price');
  ok((await one(`select last_success_at from public.integration_connections where id = $1`, [cErp])).last_success_at !== null, 'prices: the connection records the success');
  ok((await one(`select last_synced_at from public.integration_item_map where connection_id = $1 and item_id = $2`, [cErp, dA])).last_synced_at !== null, 'prices: the dish mapping records the sync time');
  const again2 = await inPrices([{ external_product_id: 'E-A', price: 450 }]);
  eq([again2.status, again2.applied, again2.unchanged, again2.changes.length], ['applied', 0, 1, 0], 'prices: sending the same price again changes nothing');
  const keepDisc = await inPrices([{ external_product_id: 'E-D', price: 70 }]);
  eq([await priceOf(dD), await discOf(dD)], [70, 55], 'prices: a missing discount key keeps a discount that still fits');
  const dropDisc = await inPrices([{ external_product_id: 'E-D', price: 70, discount_price: null }]);
  eq(await discOf(dD), null, 'prices: an explicit null removes the discount');
  eq(keepDisc.changes.length + dropDisc.changes.length, 2, 'prices: both were logged as changes');
  const allBad = await inPrices([{ external_product_id: 'NOPE', price: 1 }]);
  eq([allBad.status, allBad.applied], ['rejected', 0], 'prices: a call where nothing could be applied is rejected');
  eq((await inPrices([])).status, 'applied', 'prices: an empty list is fine');
  await q(`update public.integration_connections set status = 'paused' where id = $1`, [cErp]);
  eq((await inPrices([{ external_product_id: 'E-A', price: 1 }])).error, 'connection_not_active', 'prices: a paused connection takes nothing in');
  eq((await inStock([{ external_branch_id: 'E-1', external_product_id: 'E-A', quantity: 0 }])).error, 'connection_not_active', 'stock: a paused connection takes nothing in');
  eq(await priceOf(dA), 450, 'prices: a paused connection changed nothing');
  await q(`update public.integration_connections set status = 'error' where id = $1`, [cErp]);
  eq((await inPrices([{ external_product_id: 'E-A', price: 460 }])).applied, 1, 'prices: a connection in error still takes data in');
  await q(`update public.integration_connections set status = 'connected' where id = $1`, [cErp]);

  section('Phase 5 integrations: inbound stock');
  const none = await inStock([{ external_branch_id: 'POS-1', external_product_id: 'P-A2', quantity: 0 }], cPos);
  eq([none.ok, none.error, none.applied], [false, 'stock_not_external', 0], 'with nobody owning stock an inbound count is refused');
  const logNone = (await lg(OW, cPos, 10, 0)).entries.find((e) => e.kind === 'stock' && e.status === 'rejected');
  ok(!!logNone, 'the stock refusal is written to the sync log');
  eq(await stockRow(br1, dA), undefined, 'and nothing was stored');
  // Dishes: dA stock hits zero while available.
  const s1 = await inStock([
    { external_branch_id: 'E-1', external_product_id: 'E-A', quantity: 0 },
    { external_branch_id: 'E-1', external_product_id: 'E-B', quantity: 12 },
    { external_branch_id: 'E-1', sku: 'ESKU-C', quantity: 3 },
    { external_branch_id: 'E-2', external_product_id: 'E-A', quantity: 5.5 },
    { external_branch_id: 'E-1', external_product_id: 'E-D', quantity: null },
  ]);
  eq([s1.ok, s1.status, s1.applied, s1.closed, s1.reopened, s1.rejected], [true, 'applied', 5, 1, 0, 0], 'stock: five rows applied, one dish closed');
  eq(await stockRow(br1, dA), { quantity: 0, low_level: null, source: 'integration', connection_id: cErp, closed_by_stock: true }, 'stock: a zero quantity is stored and marked closed by stock');
  eq(await sold(br1, dA), true, 'stock: the dish is sold out at that branch');
  eq(await sold(br2, dA), false, 'stock: not at the other branch');
  eq((await stockRow(br1, dB)).quantity, 12, 'stock: a positive quantity is stored');
  eq((await stockRow(br1, dC)).quantity, 3, 'stock: a row can be matched by the external sku');
  eq((await stockRow(br2, dA)).quantity, 5.5, 'stock: a fraction is allowed');
  eq(await stockRow(br1, dD), { quantity: null, low_level: null, source: 'integration', connection_id: cErp, closed_by_stock: false }, 'stock: a null quantity means not tracked');
  eq(await val(`select sold_out_until from public.branch_item_settings where branch_id = $1 and item_id = $2`, [br1, dA]), null, 'stock: the closure has no end time, only stock reopens it');
  const board1 = await as(OW, `select public.get_stock_board($1)`, [br1]);
  const bA = board1.items.find((i) => i.id === dA);
  eq([bA.status, bA.closed_by_stock, bA.sold_out, bA.quantity], ['out', true, true, 0], 'stock board: the dish shows out, closed by stock and sold out');
  // Restock reopens only what stock closed.
  const s2 = await inStock([{ external_branch_id: 'E-1', external_product_id: 'E-A', quantity: 20 }]);
  eq([s2.reopened, s2.closed], [1, 0], 'stock: a positive quantity reopens a dish that stock closed');
  eq([await sold(br1, dA), (await stockRow(br1, dA)).closed_by_stock], [false, false], 'stock: the dish is available and no longer marked');
  // A dish that staff closed by hand is not touched.
  await as(KT, `select public.set_dish_availability($1, true, null, $2)`, [dB, br1]);
  const s3 = await inStock([{ external_branch_id: 'E-1', external_product_id: 'E-B', quantity: 0 }]);
  eq([s3.closed, s3.applied], [0, 1], 'stock: a dish that is already sold out is not closed again');
  eq((await stockRow(br1, dB)).closed_by_stock, false, 'stock: and it is not marked as closed by stock');
  const s4 = await inStock([{ external_branch_id: 'E-1', external_product_id: 'E-B', quantity: 50 }]);
  eq([s4.reopened, await sold(br1, dB)], [0, true], 'stock: restock never reopens a dish that staff closed by hand');
  await as(KT, `select public.set_dish_availability($1, false, null, $2)`, [dB, br1]);
  // Staff reopening a dish that stock closed takes it out of stock hands.
  await inStock([{ external_branch_id: 'E-1', external_product_id: 'E-C', quantity: 0 }]);
  eq([await sold(br1, dC), (await stockRow(br1, dC)).closed_by_stock], [true, true], 'stock: another dish is closed by stock');
  await as(KT, `select public.set_dish_availability($1, false, null, $2)`, [dC, br1]);
  eq((await stockRow(br1, dC)).closed_by_stock, false, 'stock: reopening by hand clears the mark');
  const s5 = await inStock([{ external_branch_id: 'E-1', external_product_id: 'E-C', quantity: 0 }]);
  eq([s5.closed, await sold(br1, dC)], [1, true], 'stock: the next zero closes it again');
  // Staff closing it again by hand also takes it over: restock must not reopen.
  await as(KT, `select public.set_dish_availability($1, true, now() + interval '5 hours', $2)`, [dC, br1]);
  eq((await stockRow(br1, dC)).closed_by_stock, false, 'stock: a hand change of the closure clears the mark');
  const s6 = await inStock([{ external_branch_id: 'E-1', external_product_id: 'E-C', quantity: 9 }]);
  eq([s6.reopened, await sold(br1, dC)], [0, true], 'stock: restock leaves the hand closure alone');
  await as(KT, `select public.set_dish_availability($1, false, null, $2)`, [dC, br1]);
  // A dish closed for the whole business by hand is not touched either.
  await as(KT, `select public.set_dish_availability($1, true, null, null)`, [dE]);
  const s7 = await inStock([{ external_branch_id: 'E-1', external_product_id: 'E-E', quantity: 0 }]);
  eq([s7.closed, await sold(br1, dE)], [0, false], 'stock: a dish sold out for the whole business is not closed at the branch');
  await as(KT, `select public.set_dish_availability($1, false, null, null)`, [dE]);
  // Switches on the connection.
  await save(OW, { id: cErp, provider: 'ez_erp', name: 'Head office ERP', url: 'https://erp.example.com/api', price: 'external', stock: 'external', autoClose: false });
  const s8 = await inStock([{ external_branch_id: 'E-2', external_product_id: 'E-C', quantity: 0 }]);
  eq([s8.closed, await sold(br2, dC), (await stockRow(br2, dC)).quantity], [0, false, 0], 'stock: with auto sold out off the count is stored and the dish stays open');
  await save(OW, { id: cErp, provider: 'ez_erp', name: 'Head office ERP', url: 'https://erp.example.com/api', price: 'external', stock: 'external', autoClose: true, autoOpen: false });
  const s9 = await inStock([{ external_branch_id: 'E-2', external_product_id: 'E-C', quantity: 0 }]);
  eq([s9.closed, await sold(br2, dC)], [1, true], 'stock: with auto restock off a dish still closes');
  const s10 = await inStock([{ external_branch_id: 'E-2', external_product_id: 'E-C', quantity: 30 }]);
  eq([s10.reopened, await sold(br2, dC), (await stockRow(br2, dC)).closed_by_stock], [0, true, true], 'stock: with auto restock off the dish stays closed and keeps its mark');
  await save(OW, { id: cErp, provider: 'ez_erp', name: 'Head office ERP', url: 'https://erp.example.com/api', price: 'external', stock: 'external', autoClose: true, autoOpen: true });
  const s11 = await inStock([{ external_branch_id: 'E-2', external_product_id: 'E-C', quantity: 31 }]);
  eq([s11.reopened, await sold(br2, dC)], [1, false], 'stock: switching auto restock on lets the next count reopen it');
  // A null quantity (not tracked any more) reopens a dish that stock closed.
  await inStock([{ external_branch_id: 'E-1', external_product_id: 'E-D', quantity: -2 }]);
  eq([await sold(br1, dD), (await stockRow(br1, dD)).quantity], [true, -2], 'stock: a negative quantity closes the dish and is stored');
  const s12 = await inStock([{ external_branch_id: 'E-1', external_product_id: 'E-D', quantity: null }]);
  eq([s12.reopened, await sold(br1, dD)], [1, false], 'stock: a dish that is no longer tracked is reopened');
  // Bad rows.
  const bad = await inStock([
    { external_branch_id: 'E-1', external_product_id: 'E-A', quantity: 7 },
    { external_branch_id: 'NOPE', external_product_id: 'E-A', quantity: 7 },
    { external_branch_id: 'E-1', external_product_id: 'NOPE', quantity: 7 },
    { external_branch_id: 'E-1', sku: 'NOPE', quantity: 7 },
    { external_branch_id: 'E-1', external_product_id: 'E-A', quantity: '7' },
    { external_branch_id: 'E-1', external_product_id: 'E-A', quantity: 1e12 },
    { external_branch_id: 'E-1', external_product_id: 'E-A' },
    { external_product_id: 'E-A', quantity: 1 },
    { external_branch_id: 'E-1', quantity: 1 },
    'row',
  ]);
  eq([bad.status, bad.applied, bad.rejected], ['partial', 1, 9], 'stock: bad rows are counted and the good one is applied');
  eq(bad.problems.map((p) => p.status).sort(), ['invalid', 'invalid', 'invalid', 'invalid', 'invalid', 'invalid', 'unmapped_branch', 'unmapped_item', 'unmapped_item'], 'stock: every bad row has a status');
  ok(bad.problems.some((p) => p.status === 'unmapped_branch' && p.reason.includes('NOPE')), 'stock: an unmapped branch is named');
  eq((await inStock([{ external_branch_id: 'NOPE', external_product_id: 'E-A', quantity: 1 }])).status, 'rejected', 'stock: a call where nothing applies is rejected');
  eq((await inStock([])).status, 'applied', 'stock: an empty list is fine');
  const lgs = (await lg(OW, cErp, 20, 0)).entries.filter((e) => e.kind === 'stock');
  ok(lgs.some((e) => e.status === 'partial' && e.summary.problems === 9), 'stock: the sync log records the partial call');
  ok(lgs.some((e) => e.summary.closed === 1), 'stock: the sync log records the dishes closed');
  eq(await stockRow(brJ, dOther), undefined, 'stock: other businesses are untouched');

  // =========================================================================
  section('Phase 5 integrations: the stock board and manual counts');
  const board = (uid, br) => as(uid, `select public.get_stock_board($1)`, [br]);
  const bd = await board(OW, br1);
  eq(bd.items.length, 6, 'stock board: every dish of the branch');
  eq(bd.items.map((i) => i.name_en), ['Beef burger', 'Chicken wrap', 'Fries', 'Cola', 'Lemonade', 'Brownie'], 'stock board: in menu order');
  eq(bd.stock_owner.name, 'Head office ERP', 'stock board: it names the system that owns stock');
  eq(bd.can_edit, true, 'stock board: the owner may edit');
  eq(bd.items.find((i) => i.id === dF).status, 'untracked', 'stock board: a dish never counted is untracked');
  for (const [who, uid, canEdit] of [['manager', MG, true], ['kitchen', KT, true], ['branch manager', MG2, true]]) {
    const b = await board(uid, br1);
    ok(Array.isArray(b.items) && b.can_edit === canEdit, `stock board: open to ${who}`);
  }
  eq(await board(CS, br1), { error: 'not_allowed' }, 'stock board: closed to a cashier');
  eq(await board(WT, br1), { error: 'not_allowed' }, 'stock board: closed to a waiter');
  eq(await board(ST, br1), { error: 'not_allowed' }, 'stock board: closed to a stranger');
  eq(await board(GONE, br1), { error: 'not_allowed' }, 'stock board: closed to a removed admin');
  eq(await board(MG2, br2), { error: 'not_allowed' }, 'stock board: a branch manager cannot see another branch');
  eq(await board(OW, '00000000-0000-0000-0000-000000000000'), { error: 'not_allowed' }, 'stock board: an unknown branch is not allowed');
  await throws(() => anon(`select public.get_stock_board($1)`, [br1]), 'stock board: closed to anonymous visitors', 'permission denied');
  await q(`insert into public.staff_roles (business_id, name, base_role, permissions) values ($1, 'P5I Reports', 'waiter', '{reports.view}')`, [bizI]);
  const RP = await mkUser('p5i-reports@example.com');
  await q(`insert into public.business_members (business_id, user_id, role, custom_role_id) values ($1, $2, 'waiter', (select id from public.staff_roles where name = 'P5I Reports'))`, [bizI, RP]);
  const bRp = await board(RP, br1);
  ok(Array.isArray(bRp.items) && bRp.can_edit === false, 'stock board: a person with only reports.view can look but not edit');
  await throws(() => as(RP, `select public.set_stock_level($1, $2, 5)`, [br1, dF]), 'a person with only reports.view cannot count stock', 'permission');

  const setQty = (uid, br, item, qty) => as(uid, `select public.set_stock_level($1, $2, $3)`, [br, item, qty]);
  const setLow = (uid, br, item, low) => as(uid, `select public.set_stock_low_level($1, $2, $3)`, [br, item, low]);
  await throws(() => setQty(CS, br1, dF, 5), 'a cashier cannot count stock', 'permission');
  await throws(() => setQty(WT, br1, dF, 5), 'a waiter cannot count stock', 'permission');
  await throws(() => setQty(ST, br1, dF, 5), 'a stranger cannot count stock', 'permission');
  await throws(() => setQty(MG2, br2, dF, 5), 'a branch manager cannot count another branch', 'permission');
  await throws(() => anon(`select public.set_stock_level($1, $2, 5)`, [br1, dF]), 'anonymous visitors cannot count stock', 'permission denied');
  await throws(() => setQty(OW, br1, dOther, 5), 'a dish of another business cannot be counted', 'Dish not found');
  await throws(() => setQty(OW, brJ, dOther, 5), 'a branch of another business cannot be counted', 'permission');
  await throws(() => setQty(OW, br1, dF, 1e9), 'a quantity out of range is refused', 'out of range');
  await throws(() => setQty(OW, br1, dF, -1e7), 'a very negative quantity is refused', 'out of range');
  const m1 = await setQty(KT, br1, dF, 10);
  eq([m1.ok, m1.status, m1.action, m1.external_owner], [true, 'ok', 'none', true], 'kitchen staff can count and are told the ERP owns stock');
  eq(await stockRow(br1, dF), { quantity: 10, low_level: null, source: 'manual', connection_id: null, closed_by_stock: false }, 'a manual count is stored as manual');
  const m2 = await setQty(OW, br1, dF, 0);
  eq([m2.status, m2.action, await sold(br1, dF)], ['out', 'closed', true], 'a manual zero closes the dish by the same rules');
  const m3 = await setQty(MG, br1, dF, 4);
  eq([m3.action, await sold(br1, dF)], ['reopened', false], 'a manual count above zero reopens a dish that stock closed');
  await as(KT, `select public.set_dish_availability($1, true, null, $2)`, [dF, br1]);
  await setQty(OW, br1, dF, 0);
  eq((await setQty(OW, br1, dF, 8)).action, 'none', 'a manual count never reopens a dish that staff closed');
  await as(KT, `select public.set_dish_availability($1, false, null, $2)`, [dF, br1]);
  eq((await setQty(OW, br1, dF, null)).status, 'untracked', 'a null count means not tracked');
  eq((await stockRow(br1, dF)).quantity, null, 'and stores no quantity');
  const l1 = await setLow(KT, br1, dF, 3);
  eq(l1, { ok: true, status: 'untracked' }, 'a low level can be set for an untracked dish');
  await setQty(OW, br1, dF, 3);
  eq((await board(OW, br1)).items.find((i) => i.id === dF).status, 'low', 'at or below the low level the board says low');
  eq((await setLow(OW, br1, dF, 2)).status, 'ok', 'raising the quantity above the low level says ok');
  eq((await setLow(OW, br1, dF, null)).status, 'ok', 'a low level can be cleared');
  await throws(() => setLow(OW, br1, dF, -1), 'a negative low level is refused', 'zero or more');
  await throws(() => setLow(OW, br1, dF, 1e9), 'a huge low level is refused', 'zero or more');
  await throws(() => setLow(CS, br1, dF, 1), 'a cashier cannot set a low level', 'permission');
  await throws(() => setLow(OW, br1, dOther, 1), 'a low level for another business dish is refused', 'Dish not found');
  const l2 = await setLow(OW, br2, dF, 4);
  eq((await stockRow(br2, dF)).low_level, 4, 'a low level on an untouched dish creates its stock row');
  // A manual count is overwritten by the next inbound count, and says so.
  await inStock([{ external_branch_id: 'E-1', external_product_id: 'E-B', quantity: 77 }]);
  await setQty(OW, br1, dB, 5);
  eq((await stockRow(br1, dB)).source, 'manual', 'the board says the count was typed by hand');
  await inStock([{ external_branch_id: 'E-1', external_product_id: 'E-B', quantity: 77 }]);
  eq(await stockRow(br1, dB), { quantity: 77, low_level: null, source: 'integration', connection_id: cErp, closed_by_stock: false }, 'the next inbound count overwrites the manual count and takes the source back');
  // Low level survives a sync.
  await setLow(OW, br1, dB, 10);
  await inStock([{ external_branch_id: 'E-1', external_product_id: 'E-B', quantity: 9 }]);
  eq([(await stockRow(br1, dB)).low_level, (await board(OW, br1)).items.find((i) => i.id === dB).status], [10, 'low'], 'a low level survives an inbound count');
  // Without any external owner the manual count reports it.
  const m4 = await setQty(OW, br1, dA, 2);
  ok(m4.external_owner === true, 'the owner flag comes from the connection that owns stock');
  await q(`update public.integration_connections set master_stock = 'none' where id = $1`, [cErp]);
  eq((await setQty(OW, br1, dA, 3)).external_owner, false, 'with no stock owner a manual count says so');
  eq((await board(OW, br1)).stock_owner, null, 'and the board shows no owner');
  await q(`update public.integration_connections set master_stock = 'external' where id = $1`, [cErp]);

  // =========================================================================
  section('Phase 5 integrations: the menu for the other system');
  const menu = await svc(`select public.get_integration_menu($1)`, [cErp]);
  eq([menu.ok, menu.currency, menu.master_menu_price], [true, 'BDT', 'external'], 'menu: header');
  eq(menu.branches.map((b) => b.external_branch_id).sort(), ['E-1', 'E-2'], 'menu: the mapped branches');
  eq(menu.items.length, 6, 'menu: every active dish');
  const mA = menu.items.find((i) => i.item_id === dA);
  eq([mA.external_product_id, mA.external_sku, mA.sku, mA.price], ['E-A', 'ESKU-A', 'SKU-A', 460], 'menu: ids, skus and the current price');
  eq(menu.items.find((i) => i.item_id === dF).external_product_id, null, 'menu: an unmapped dish has no external id');
  eq(mA.branches.map((b) => b.external_branch_id).sort(), ['E-1', 'E-2'], 'menu: prices per mapped branch');
  const mE = menu.items.find((i) => i.item_id === dE).branches.find((b) => b.external_branch_id === 'E-2');
  eq([mE.price, mE.offered], [75, true], 'menu: a branch override price is returned for that branch');
  const mE1 = menu.items.find((i) => i.item_id === dE).branches.find((b) => b.external_branch_id === 'E-1');
  eq(mE1.price, 70, 'menu: other branches use the base price');
  ok(!menu.items.some((i) => i.item_id === dOther), 'menu: dishes of another business never show');
  await q(`update public.menu_items set is_active = false where id = $1`, [dF]);
  eq((await svc(`select public.get_integration_menu($1)`, [cErp])).items.length, 5, 'menu: a hidden dish is not listed');
  await q(`update public.menu_items set is_active = true where id = $1`, [dF]);
  await q(`update public.integration_connections set status = 'paused' where id = $1`, [cErp]);
  eq((await svc(`select public.get_integration_menu($1)`, [cErp])).error, 'connection_not_active', 'menu: a paused connection gets nothing');
  await q(`update public.integration_connections set status = 'connected' where id = $1`, [cErp]);
  eq((await svc(`select public.get_integration_menu($1)`, ['00000000-0000-0000-0000-000000000000'])).error, 'not_found', 'menu: an unknown connection is refused');

  // =========================================================================
  section('Phase 5 integrations: removing a connection and isolation');
  await throws(() => as(MG, `select public.delete_integration($1)`, [cErp]), 'a manager cannot remove a connection', 'permission');
  await throws(() => as(ST, `select public.delete_integration($1)`, [cErp]), 'a stranger cannot remove a connection', 'permission');
  await throws(() => anon(`select public.delete_integration($1)`, [cErp]), 'anonymous visitors cannot remove a connection', 'permission denied');
  const stockBefore = await val(`select count(*)::int from public.stock_levels where connection_id = $1`, [cErp]);
  ok(stockBefore > 0, 'stock rows belong to the ERP connection');
  const closedBefore = await val(`select count(*)::int from public.stock_levels where closed_by_stock and business_id = $1`, [bizI]);
  eq(await as(OW, `select public.delete_integration($1)`, [cErp]), { ok: true }, 'the owner removes a connection');
  eq(await val(`select count(*)::int from public.integration_connections where id = $1`, [cErp]), 0, 'it is gone');
  for (const t of ['integration_secrets', 'integration_branch_map', 'integration_item_map', 'integration_events', 'integration_sync_log']) {
    const col = t === 'integration_secrets' ? 'connection_id' : 'connection_id';
    eq(await val(`select count(*)::int from public.${t} where ${col} = $1`, [cErp]), 0, `${t} rows are removed with it`);
  }
  eq(await val(`select count(*)::int from public.stock_levels where connection_id = $1`, [cErp]), 0, 'stock rows no longer point at it');
  eq(await val(`select count(*)::int from public.stock_levels where business_id = $1 and source = 'integration'`, [bizI]), 0, 'and no stock row claims to come from an integration');
  eq(await val(`select count(*)::int from public.stock_levels where closed_by_stock and business_id = $1`, [bizI]), closedBefore, 'dishes closed by stock stay closed until someone counts or reopens them');
  eq(await val(`select count(*)::int from public.menu_items where business_id = $1`, [bizI]), 6, 'removing a connection never removes dishes');
  ok((await val(`select count(*)::int from public.integration_connections where id = $1`, [cPos])) === 1, 'other connections are untouched');
  await throws(() => as(OW, `select public.delete_integration($1)`, [cErp]), 'removing it twice is refused', 'permission');

  // Isolation between businesses: the stranger owner has their own connection and cannot reach ours.
  const jc = (await save(ST, { biz: bizJ, name: 'Their POS' })).id;
  ok(!!jc, 'the stranger can add a connection to their own business');
  for (const [name, sql, params] of [
    ['get_integration', `select public.get_integration($1)`, [cPos]],
    ['list_item_map', `select public.list_item_map($1, null, 50, 0, 'all')`, [cPos]],
    ['list_integration_events', `select public.list_integration_events($1, null, 50, 0)`, [cPos]],
    ['list_sync_log', `select public.list_sync_log($1, 50, 0)`, [cPos]],
  ]) {
    eq(await as(ST, sql, params), { error: 'not_allowed' }, `${name} of another business is not allowed`);
  }
  eq(await as(OW, `select public.get_integration($1)`, [jc]), { error: 'not_allowed' }, 'and the reverse');
  await throws(() => mapBranch(ST, jc, br1, 'X'), 'the stranger cannot map our branch', 'Branch not found');
  await throws(() => mapItem(ST, jc, dA, 'X'), 'the stranger cannot map our dish', 'Dish not found');
  eq(await board(ST, brJ).then((b) => Array.isArray(b.items)), true, 'the stranger sees the board of their own branch');
  eq((await board(ST, brJ)).items.length, 1, 'and only their own dishes');
  eq(await val(`select count(*)::int from public.integration_events where business_id = $1`, [bizJ]), 0, 'their connection holds no events of ours');
  const pub = await anon(`select public.get_public_menu('p5i-grill')`);
  ok(!JSON.stringify(pub).includes('api-key') && !JSON.stringify(pub).includes('ezk_'), 'the public menu carries no integration data');

  // Service only functions are closed to everybody else.
  for (const sig of ['claim_integration_events(5)', `complete_integration_event('${cPos}', true, null, null)`,
                     `apply_inbound_stock('${cPos}', '[]'::jsonb)`, `apply_inbound_prices('${cPos}', '[]'::jsonb)`,
                     `get_integration_menu('${cPos}')`, `find_connection_by_key('x')`]) {
    await throws(() => asUser(OW, () => q(`select public.${sig}`)), `${sig.split('(')[0]} is closed to the owner`, 'permission denied');
    await throws(() => asAnon(() => q(`select public.${sig}`)), `${sig.split('(')[0]} is closed to anonymous visitors`, 'permission denied');
  }
  for (const sig of ['_integration_enqueue(\'order_completed\', null, \'order\', null, \'x\')', `_integration_order_payload('${cPos}', '${cPos}', 'x', null)`,
                     `_stock_apply('${bizI}', '${br1}', '${dA}', 1, 'manual', null, true, true)`, '_integration_backoff(1)']) {
    await throws(() => asUser(OW, () => q(`select public.${sig}`)), `${sig.split('(')[0]} is closed to the owner`, 'permission denied');
  }
  // Every staff function is closed to anonymous visitors.
  const staffFns = await q(`select proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
                            where n.nspname = 'public' and proname in ('list_integrations','get_integration','save_integration','save_integration_credentials','rotate_inbound_key',
                              'set_integration_status','delete_integration','save_branch_map','list_item_map','save_item_map','delete_item_map','import_item_map',
                              'list_integration_events','retry_integration_event','retry_failed_events','skip_integration_event','list_sync_log','send_test_event',
                              'can_see_stock','get_stock_board','set_stock_level','set_stock_low_level')`);
  eq(staffFns.length, 22, 'all 22 staff functions exist');
  for (const fn of staffFns) {
    eq(await val(`select has_function_privilege('anon', p.oid, 'execute') from pg_proc p where p.proname = $1 limit 1`, [fn.proname]), false, `${fn.proname} is not executable by anon`);
    eq(await val(`select has_function_privilege('authenticated', p.oid, 'execute') from pg_proc p where p.proname = $1 limit 1`, [fn.proname]), true, `${fn.proname} is executable by signed-in users`);
  }
  await runIntegrationsEdge(ctx, f);
}
