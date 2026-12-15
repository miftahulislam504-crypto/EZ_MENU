// Slice B edge tests: the pure helpers in supabase/functions/_shared/integrations.ts, and the send and
// receive flows against the real SQL functions in PGlite with a fake network.
import { createHash, createHmac } from 'node:crypto';

const integ = await import('../../supabase/functions/_shared/integrations.ts');

export async function runIntegrationsEdge(ctx, f) {
  const { db, ok, section, q, one, val } = ctx;
  const sortKeys = (x) => Array.isArray(x) ? x.map(sortKeys)
    : x && typeof x === 'object' ? Object.fromEntries(Object.keys(x).sort().map((k) => [k, sortKeys(x[k])])) : x;
  const eq = (actual, expected, name) => ctx.eq(sortKeys(actual), sortKeys(expected), name);
  const { asService } = f;
  const throwsAsync = async (fn) => { try { await fn(); return ''; } catch (e) { return String(e.message); } };

  // -------------------------------------------------------------------------
  section('Phase 5 integrations edge: signing');
  eq(await integ.hmacHex('key', 'The quick brown fox jumps over the lazy dog'),
    'f7bc83f430538424b13298e6aa6fb143ef4d59a14946175997479dbc2d1a3cd8', 'hmac: the well known test vector');
  eq(await integ.hmacHex('s3cret', 'hello'), createHmac('sha256', 's3cret').update('hello').digest('hex'), 'hmac: agrees with the node implementation');
  eq(await integ.hmacHex('s3cret', 'বাংলা'), createHmac('sha256', 's3cret').update('বাংলা').digest('hex'), 'hmac: Bangla text is signed as UTF-8');
  const sig = await integ.signBody('sign-secret-1', '{"a":1}', 1800000000.9);
  eq(sig, `t=1800000000,v1=${createHmac('sha256', 'sign-secret-1').update('1800000000.{"a":1}').digest('hex')}`, 'signature: t and v1 over "<t>.<body>"');
  eq(await integ.verifySignature('sign-secret-1', '{"a":1}', sig, 1800000010), true, 'verify: a good signature');
  eq(await integ.verifySignature('sign-secret-2', '{"a":1}', sig, 1800000010), false, 'verify: a wrong secret');
  eq(await integ.verifySignature('sign-secret-1', '{"a":2}', sig, 1800000010), false, 'verify: a changed body');
  eq(await integ.verifySignature('sign-secret-1', '{"a":1}', sig, 1800000400), false, 'verify: older than 5 minutes');
  eq(await integ.verifySignature('sign-secret-1', '{"a":1}', sig, 1799999600), false, 'verify: from the future');
  eq(await integ.verifySignature('sign-secret-1', '{"a":1}', sig, 1800000290), true, 'verify: inside the window');
  eq(await integ.verifySignature('sign-secret-1', '{"a":1}', null, 1800000010), false, 'verify: no header');
  eq(await integ.verifySignature('sign-secret-1', '{"a":1}', 'garbage', 1800000010), false, 'verify: a malformed header');
  eq(await integ.verifySignature('sign-secret-1', '{"a":1}', 't=abc,v1=ff', 1800000010), false, 'verify: a non-numeric time');
  eq(await integ.verifySignature('', '{"a":1}', sig, 1800000010), false, 'verify: no secret');
  eq(integ.SIGNATURE_HEADER, 'x-ez-signature', 'the signature header name');
  eq(integ.KEY_HEADER, 'x-ez-key', 'the key header name');

  section('Phase 5 integrations edge: addresses and answers');
  eq(integ.checkTargetUrl('https://pos.example.com/hooks'), null, 'address: a public https address is fine');
  eq(integ.checkTargetUrl('https://pos.example.com:8443/in?x=1'), null, 'address: a port and a query are fine');
  for (const u of [null, '', 'http://pos.example.com', 'https://localhost/x', 'https://a.localhost/x', 'https://127.0.0.1/x', 'https://10.1.2.3/x',
                   'https://printer.local/x', 'https://x.internal/x', 'https://intranet/x', 'https://pos example.com', 'ftp://x.com']) {
    ok(typeof integ.checkTargetUrl(u) === 'string', `address: refused ${String(u)}`);
  }
  eq(integ.mapResponse(200, 'ok'), { ok: true }, 'answer: 200 is sent');
  eq(integ.mapResponse(204, ''), { ok: true }, 'answer: 204 is sent');
  eq(integ.mapResponse(409, 'duplicate'), { ok: true }, 'answer: 409 means already there, so sent');
  eq(integ.mapResponse(500, 'oops').retryAfterSeconds, undefined, 'answer: 500 uses the backoff');
  ok(integ.mapResponse(500, 'oops  \n  broke').error.includes('HTTP 500: oops broke'), 'answer: the error carries the status and a snippet');
  eq(integ.mapResponse(503, '', '30').retryAfterSeconds, 30, 'answer: Retry-After seconds are used');
  eq(integ.mapResponse(429, '', '999999').retryAfterSeconds, 86400, 'answer: Retry-After is capped at a day');
  eq(integ.mapResponse(408, '').ok, false, 'answer: 408 is a failure that retries');
  eq(integ.mapResponse(408, '').retryAfterSeconds, undefined, 'answer: and retries on the backoff');
  eq(integ.mapResponse(425, '').retryAfterSeconds, undefined, 'answer: 425 retries');
  eq(integ.mapResponse(400, 'bad').retryAfterSeconds, -1, 'answer: 400 fails for good');
  eq(integ.mapResponse(404, '').retryAfterSeconds, -1, 'answer: 404 fails for good');
  eq(integ.mapResponse(422, '').retryAfterSeconds, -1, 'answer: 422 fails for good');
  ok(integ.mapResponse(401, '').error.includes('API key'), 'answer: 401 points at the API key');
  eq(integ.mapResponse(403, '').retryAfterSeconds, -1, 'answer: 403 fails for good');
  ok(integ.mapResponse(302, '').error.includes('redirects'), 'answer: a redirect is explained');
  eq(integ.mapResponse(301, '').retryAfterSeconds, -1, 'answer: a redirect fails for good');
  ok(integ.mapResponse(500, 'x'.repeat(500)).error.length < 200, 'answer: a long body is cut');
  eq(integ.parseRetryAfter(null), null, 'retry-after: missing');
  eq(integ.parseRetryAfter('abc'), null, 'retry-after: nonsense');
  eq(integ.parseRetryAfter(' 12 '), 12, 'retry-after: seconds with spaces');
  eq(integ.parseRetryAfter('Wed, 21 Oct 2015 07:28:30 GMT', Date.parse('Wed, 21 Oct 2015 07:28:00 GMT')), 30, 'retry-after: an http date');
  eq(integ.parseRetryAfter('Wed, 21 Oct 2015 07:28:30 GMT', Date.parse('Wed, 21 Oct 2015 08:00:00 GMT')), 0, 'retry-after: a date in the past is zero');

  section('Phase 5 integrations edge: requests');
  const item = (o = {}) => ({
    event: { id: 'ev-1', kind: 'order_completed', entity_type: 'order', entity_id: 'o-1', dedupe_key: 'order_completed:o-1', payload: { order: { order_no: 7, total: 1238 }, items: [] }, attempts: 2, created_at: '2026-12-10T10:00:00Z' },
    connection: { id: 'c-1', provider: 'ez_pos', name: 'Main POS', base_url: 'https://pos.example.com/hooks' },
    secrets: { api_key: 'api-key-12345', signing_secret: 'sign-secret-12345' },
    business: { id: 'b-1', slug: 'grill', name_en: 'Grill', name_bn: null },
    branch: { id: 'br-1', name_en: 'Main', external_id: 'POS-1' },
    ...o,
  });
  const env = integ.buildEnvelope(item());
  eq(env, { id: 'ev-1', kind: 'order_completed', occurred_at: '2026-12-10T10:00:00Z', business: { id: 'b-1', slug: 'grill', name_en: 'Grill', name_bn: null },
    branch: { id: 'br-1', name_en: 'Main', external_id: 'POS-1' }, data: { order: { order_no: 7, total: 1238 }, items: [] } }, 'envelope: id, kind, time, business, branch and data');
  eq(integ.buildEnvelope(item({ branch: { id: null, name_en: null, external_id: null } })).branch, null, 'envelope: an event without a branch has branch null');
  const req = await integ.buildRequest(item(), 1800000000);
  eq([req.url, req.init.method, req.init.redirect], ['https://pos.example.com/hooks', 'POST', 'manual'], 'request: posts to the saved address and never follows redirects');
  eq(JSON.parse(req.init.body), env, 'request: the body is the envelope');
  const h = req.init.headers;
  eq([h['content-type'], h['x-ez-provider'], h['x-ez-event-id'], h['x-ez-event-kind'], h['x-ez-delivery-attempt'], h['idempotency-key'], h.authorization],
    ['application/json', 'ez_pos', 'ev-1', 'order_completed', '2', 'ev-1', 'Bearer api-key-12345'], 'request: headers');
  eq(await integ.verifySignature('sign-secret-12345', req.init.body, h['x-ez-signature'], 1800000001), true, 'request: the signature verifies with the signing secret');
  const erp = await integ.buildRequest(item({ connection: { id: 'c-2', provider: 'ez_erp', name: 'ERP', base_url: 'https://erp.example.com/in' } }), 1);
  eq(erp.init.headers['x-ez-provider'], 'ez_erp', 'request: the provider only changes the provider header');
  eq(erp.init.body, req.init.body, 'request: the envelope is the same for every provider');
  const hook = await integ.buildRequest(item({ secrets: { api_key: null, signing_secret: null } }), 1);
  ok(!('authorization' in hook.init.headers) && !('x-ez-signature' in hook.init.headers), 'request: no key and no secret means no authorization and no signature');
  const onlyKey = await integ.buildRequest(item({ secrets: { api_key: 'k-12345678', signing_secret: null } }), 1);
  ok('authorization' in onlyKey.init.headers && !('x-ez-signature' in onlyKey.init.headers), 'request: a key without a secret is not signed');
  ok(!JSON.stringify(req.init.body).includes('api-key-12345') && !req.init.body.includes('sign-secret-12345'), 'request: secrets never go into the body');

  section('Phase 5 integrations edge: reading the inbound call');
  const hd = (o) => ({ get: (n) => o[n.toLowerCase()] ?? null });
  eq(integ.extractKey(hd({ 'x-ez-key': ' ezk_abc ' })), 'ezk_abc', 'key: from x-ez-key, trimmed');
  eq(integ.extractKey(hd({ authorization: 'Bearer ezk_def' })), 'ezk_def', 'key: from a bearer header');
  eq(integ.extractKey(hd({ authorization: 'bearer   ezk_ghi' })), 'ezk_ghi', 'key: bearer in any case');
  eq(integ.extractKey(hd({ authorization: 'Basic abc' })), null, 'key: other schemes are not keys');
  eq(integ.extractKey(hd({})), null, 'key: none');
  eq(integ.extractKey(hd({ 'x-ez-key': '   ' })), null, 'key: blank');
  eq(integ.extractKey(hd({ 'x-ez-key': 'one', authorization: 'Bearer two' })), 'one', 'key: x-ez-key wins');
  eq(integ.validateInboundBody('stock', { rows: [{ a: 1 }] }).ok, true, 'body: rows are accepted');
  eq(integ.validateInboundBody('stock', { rows: [] }).ok, true, 'body: an empty list is accepted');
  for (const [b, code] of [[null, 'invalid_body'], [[], 'invalid_body'], ['x', 'invalid_body'], [{}, 'invalid_body'], [{ rows: 'x' }, 'invalid_body'],
                           [{ rows: [1] }, 'invalid_rows'], [{ rows: [[1]] }, 'invalid_rows'], [{ rows: Array.from({ length: 5001 }, () => ({})) }, 'too_many_rows']]) {
    eq(integ.validateInboundBody('prices', b).error, code, `body: ${JSON.stringify(b)?.slice(0, 30)} is ${code}`);
  }
  eq(integ.mapInboundResult(null).status, 500, 'result: no answer is a server error');
  eq(integ.mapInboundResult({ ok: true, applied: 3, rejected: 0 }).status, 200, 'result: applied is 200');
  eq(integ.mapInboundResult({ ok: true, applied: 2, rejected: 1 }).status, 200, 'result: partly applied is 200');
  eq(integ.mapInboundResult({ ok: true, applied: 0, rejected: 2, unchanged: 0 }).status, 422, 'result: nothing applied is 422');
  eq(integ.mapInboundResult({ ok: true, applied: 0, rejected: 1, unchanged: 3 }).status, 200, 'result: only unchanged rows besides the bad ones is 200');
  eq(integ.mapInboundResult({ ok: false, error: 'price_master_is_ez_menu', reason: 'r' }).status, 409, 'result: not the owner is 409');
  eq(integ.mapInboundResult({ ok: false, error: 'stock_not_external', reason: 'r' }).status, 409, 'result: stock not owned is 409');
  eq(integ.mapInboundResult({ ok: false, error: 'connection_not_active', reason: 'r' }).status, 409, 'result: switched off is 409');
  eq(integ.mapInboundResult({ ok: false, error: 'too_many_rows', reason: 'r' }).status, 400, 'result: too many rows is 400');
  eq(integ.mapInboundResult({ ok: false, error: 'not_found', reason: 'r' }).status, 404, 'result: not found is 404');

  // -------------------------------------------------------------------------
  // The real database behind a fake network
  // -------------------------------------------------------------------------
  section('Phase 5 integrations edge: sending against the database');
  const rpc = async (name, args) => {
    const keys = Object.keys(args);
    const isObj = (x) => x !== null && typeof x === 'object';
    const sql = `select public.${name}(${keys.map((k, i) => `${k} => $${i + 1}${isObj(args[k]) ? '::jsonb' : ''}`).join(', ')}) as r`;
    try {
      await db.query(`select set_config('request.jwt.claim.sub', '', false)`);
      const row = await asService(() => one(sql, keys.map((k) => (isObj(args[k]) ? JSON.stringify(args[k]) : args[k]))));
      return { data: row.r, error: null };
    } catch (e) {
      return { data: null, error: { message: e.message } };
    }
  };
  const pgDb = { rpc, findPayment: async () => null };

  const owner = (await one(`insert into auth.users (email) values ('p5ie-owner@example.com') returning id`)).id;
  const biz = (await one(`insert into public.businesses (owner_id, slug, name_en, timezone) values ($1, 'p5ie-cafe', 'P5IE Cafe', 'Asia/Dhaka') returning id`, [owner])).id;
  const br = (await one(`insert into public.branches (business_id, slug, name_en) values ($1, 'p5ie-main', 'P5IE Main') returning id`, [biz])).id;
  const br2 = (await one(`insert into public.branches (business_id, slug, name_en) values ($1, 'p5ie-second', 'P5IE Second') returning id`, [biz])).id;
  const cat = (await one(`insert into public.menu_categories (business_id, name_en) values ($1, 'Cups') returning id`, [biz])).id;
  const dish = (await one(`insert into public.menu_items (business_id, category_id, name_en, price, sku) values ($1, $2, 'Latte', 200, 'LAT') returning id`, [biz, cat])).id;
  const dish2 = (await one(`insert into public.menu_items (business_id, category_id, name_en, price, sku) values ($1, $2, 'Mocha', 250, 'MOC') returning id`, [biz, cat])).id;
  const key = 'ezk_' + createHash('sha256').update('p5ie-seed').digest('hex');
  const conn = (await one(`insert into public.integration_connections (business_id, provider, name, base_url, status, master_menu_price, master_stock, inbound_key_hash, inbound_key_hint)
                           values ($1, 'ez_pos', 'Cafe POS', 'https://pos.example.com/hooks', 'connected', 'external', 'external', $2, $3) returning id`,
    [biz, createHash('sha256').update(key).digest('hex'), key.slice(-4)])).id;
  await q(`insert into public.integration_secrets (connection_id, api_key, signing_secret) values ($1, 'cafe-api-key-1', 'cafe-sign-secret-1')`, [conn]);
  await q(`insert into public.integration_branch_map (connection_id, branch_id, external_branch_id) values ($1, $2, 'CAFE-1'), ($1, $3, 'CAFE-2')`, [conn, br, br2]);
  await q(`insert into public.integration_item_map (connection_id, item_id, external_product_id, external_sku) values ($1, $2, 'X-LAT', 'XS-LAT'), ($1, $3, 'X-MOC', null)`, [conn, dish, dish2]);

  // The earlier sections leave events of their own connections in the queue; keep them out of these batches.
  await q(`update public.integration_connections set status = 'paused' where id <> $1`, [conn]);
  let no = 900000;
  const complete = async (lines = [[dish, 'Latte', 2, 200]]) => {
    no += 1;
    const total = lines.reduce((s, l) => s + l[2] * l[3], 0);
    const id = (await one(`insert into public.orders (business_id, branch_id, order_no, order_type, status, subtotal, total) values ($1, $2, $3, 'takeaway', 'new', $4, $4) returning id`, [biz, br, no, total])).id;
    let ln = 0;
    for (const l of lines) {
      ln += 1;
      await q(`insert into public.order_items (order_id, business_id, line_no, item_id, name_en, quantity, unit_price, original_unit_price, line_total) values ($1, $2, $3, $4, $5, $6, $7, $7, $8)`, [id, biz, ln, l[0], l[1], l[2], l[3], l[2] * l[3]]);
    }
    await q(`update public.orders set status = 'completed' where id = $1`, [id]);
    return id;
  };
  const answer = (status, body = '', headers = {}) => ({ ok: status >= 200 && status < 300, status, headers: { get: (n) => headers[n.toLowerCase()] ?? null }, text: async () => body });
  const net = { calls: [], reply: () => answer(200, 'ok') };
  const fakeFetch = async (url, init = {}) => { net.calls.push({ url, init }); const r = net.reply(net.calls.length); if (r instanceof Error) throw r; return r; };
  const run1 = (limit = 20) => integ.dispatchIntegrationEvents({ db: pgDb, fetch: fakeFetch, now: () => 1800000000000 }, limit);
  const state = (id) => one(`select status, attempts, last_error, extract(epoch from (next_attempt_at - now()))::int as wait from public.integration_events where id = $1`, [id]);

  const o1 = await complete();
  const e1 = (await q(`select id from public.integration_events where connection_id = $1 and entity_id = $2`, [conn, o1]))[0].id;
  const r1 = await run1();
  eq(r1, { claimed: 1, sent: 1, failed: 0 }, 'send: one event is claimed and sent');
  eq(net.calls.length, 1, 'send: one request was made');
  const c1 = net.calls[0];
  eq(c1.url, 'https://pos.example.com/hooks', 'send: to the saved address');
  const body1 = JSON.parse(c1.init.body);
  eq([body1.id, body1.kind, body1.branch.external_id, body1.business.slug], [e1, 'order_completed', 'CAFE-1', 'p5ie-cafe'], 'send: the envelope names the event, the kind, the external branch and the business');
  eq([body1.data.order.order_no, body1.data.items[0].external_product_id, body1.data.items[0].external_sku, body1.data.items[0].quantity], [900001, 'X-LAT', 'XS-LAT', 2], 'send: the order and the mapped product reach the other system');
  eq(c1.init.headers.authorization, 'Bearer cafe-api-key-1', 'send: with the stored api key');
  eq(await integ.verifySignature('cafe-sign-secret-1', c1.init.body, c1.init.headers['x-ez-signature'], 1800000000), true, 'send: signed with the stored signing secret');
  eq(c1.init.redirect, 'manual', 'send: redirects are not followed');
  eq((await state(e1)).status, 'sent', 'send: the event is marked sent');
  eq(await run1(), { claimed: 0, sent: 0, failed: 0 }, 'send: nothing is sent twice');
  eq(net.calls.length, 1, 'send: and no extra request was made');

  net.calls.length = 0;
  const cases = [
    ['a 500 retries on the backoff', () => answer(500, 'boom'), 'pending', (s) => s.wait >= 20 && s.wait <= 31],
    ['a 429 with Retry-After waits that long', () => answer(429, 'slow', { 'retry-after': '45' }), 'pending', (s) => s.wait >= 40 && s.wait <= 46],
    ['a network error retries', () => new Error('connection reset'), 'pending', (s) => s.wait >= 20 && s.wait <= 31],
    ['a 400 fails for good', () => answer(400, 'bad payload'), 'failed', () => true],
    ['a 401 fails for good', () => answer(401, 'nope'), 'failed', () => true],
    ['a redirect fails for good', () => answer(302, ''), 'failed', () => true],
    ['a 409 counts as sent', () => answer(409, 'duplicate'), 'sent', () => true],
    ['a 204 is sent', () => answer(204, ''), 'sent', () => true],
  ];
  for (const [name, reply, want, extra] of cases) {
    const o = await complete();
    const id = (await q(`select id from public.integration_events where connection_id = $1 and entity_id = $2`, [conn, o]))[0].id;
    net.reply = reply;
    const r = await run1();
    const s = await state(id);
    ok(r.claimed === 1 && s.status === want && extra(s), `send: ${name}`);
    if (want === 'pending' || want === 'failed') ok(typeof s.last_error === 'string' && s.last_error.length > 0, `send: ${name}, with the reason kept`);
  }
  await q(`update public.integration_connections set consecutive_failures = 0, status = 'connected', last_error = null where id = $1`, [conn]);
  net.reply = () => answer(200, 'ok');
  // An address that is no longer allowed is refused before any request is made.
  await q(`update public.integration_connections set base_url = 'https://10.1.2.3/x' where id = $1`, [conn]);
  const oBad = await complete();
  const idBad = (await q(`select id from public.integration_events where connection_id = $1 and entity_id = $2`, [conn, oBad]))[0].id;
  net.calls.length = 0;
  const rBad = await run1();
  eq([rBad.failed, net.calls.length], [1, 0], 'send: a private address is refused and no request leaves');
  ok((await state(idBad)).last_error.includes('private'), 'send: and the reason says so');
  await q(`update public.integration_connections set base_url = 'https://pos.example.com/hooks', consecutive_failures = 0, status = 'connected' where id = $1`, [conn]);
  // a batch
  for (let i = 0; i < 7; i += 1) await complete();
  await q(`update public.integration_events set status = 'sent' where connection_id = $1 and status in ('pending','failed','skipped')`, [conn]);
  for (let i = 0; i < 7; i += 1) await complete();
  const rb = await run1(3);
  eq(rb.claimed, 3, 'send: a batch is limited');
  const rb2 = await run1(50);
  eq([rb2.claimed, rb2.sent], [4, 4], 'send: the rest follows');
  // a broken queue is reported, not hidden
  const msg = await throwsAsync(() => integ.dispatchIntegrationEvents({ db: { rpc: async () => ({ data: null, error: { message: 'queue down' } }), findPayment: async () => null }, fetch: fakeFetch }));
  ok(msg.includes('queue down'), 'send: a broken queue is reported');
  // a result that cannot be recorded is reported
  await complete();
  const msg2 = await throwsAsync(() => integ.dispatchIntegrationEvents({
    db: { rpc: async (n, a) => (n === 'complete_integration_event' ? { data: null, error: { message: 'write failed' } } : pgDb.rpc(n, a)), findPayment: async () => null },
    fetch: fakeFetch }));
  ok(msg2.includes('write failed'), 'send: a result that cannot be recorded is reported');
  await q(`update public.integration_events set status = 'sent' where connection_id = $1 and status = 'sending'`, [conn]);
  // an unmapped branch is visible, then sent after mapping
  await q(`delete from public.integration_branch_map where connection_id = $1 and branch_id = $2`, [conn, br]);
  const oSk = await complete();
  const skipped = await one(`select id, status, last_error from public.integration_events where connection_id = $1 and entity_id = $2`, [conn, oSk]);
  eq([skipped.status, skipped.last_error], ['skipped', 'Branch not mapped'], 'send: an order of an unmapped branch is a visible skipped event');
  eq((await run1()).claimed, 0, 'send: a skipped event is not sent');
  await q(`insert into public.integration_branch_map (connection_id, branch_id, external_branch_id) values ($1, $2, 'CAFE-1')`, [conn, br]);
  const owner2 = owner;
  await asService(async () => {});
  await db.query(`select set_config('request.jwt.claim.sub', $1, false)`, [owner2]);
  await db.query(`set role authenticated`);
  const retried = (await db.query(`select public.retry_integration_event($1) as r`, [skipped.id])).rows[0].r;
  await db.query(`reset role`);
  eq(retried.status, 'pending', 'send: the skipped event can be retried once the branch is mapped');
  net.calls.length = 0;
  eq((await run1()).sent, 1, 'send: and it is then sent');
  eq(JSON.parse(net.calls[0].init.body).branch.external_id, 'CAFE-1', 'send: with the external branch id in place');

  // -------------------------------------------------------------------------
  section('Phase 5 integrations edge: receiving against the database');
  const call = (method, query, body, headers = {}, raw = null) => integ.handleInbound({ db: pgDb }, new Request(`https://x.example/functions/v1/integrations-inbound${query}`, {
    method, headers: { 'content-type': 'application/json', ...headers }, body: method === 'GET' ? undefined : (raw ?? JSON.stringify(body)) }));
  const K = { 'x-ez-key': key };
  let r = await call('GET', '?resource=menu', null);
  eq([r.status, r.body.error], [401, 'missing_key'], 'inbound: no key is 401');
  r = await call('GET', '?resource=menu', null, { 'x-ez-key': 'ezk_wrong' });
  eq([r.status, r.body.error], [401, 'invalid_key'], 'inbound: a wrong key is 401');
  r = await call('GET', '?resource=menu', null, { authorization: `Bearer ${key}` });
  eq(r.status, 200, 'inbound: a bearer key works');
  r = await call('GET', '?resource=nope', null, K);
  eq([r.status, r.body.error], [400, 'unknown_resource'], 'inbound: an unknown resource is 400');
  r = await call('GET', '', null, K);
  eq(r.body.error, 'unknown_resource', 'inbound: no resource is 400');
  r = await call('POST', '?resource=menu', {}, K);
  eq(r.status, 405, 'inbound: the menu is GET only');
  r = await call('GET', '?resource=stock', null, K);
  eq(r.status, 405, 'inbound: stock is POST only');
  r = await call('GET', '?resource=menu', null, K);
  eq([r.status, r.body.ok, r.body.items.length, r.body.branches.length], [200, true, 2, 2], 'inbound: the menu has the dishes and the mapped branches');
  eq(r.body.items.find((i) => i.sku === 'LAT').external_product_id, 'X-LAT', 'inbound: the menu carries the external product id');
  ok(!JSON.stringify(r.body).includes('cafe-api-key-1') && !JSON.stringify(r.body).includes(key), 'inbound: the menu never carries a secret');
  r = await call('POST', '?resource=stock', null, K, '{not json');
  eq([r.status, r.body.error], [400, 'invalid_json'], 'inbound: invalid JSON is 400');
  r = await call('POST', '?resource=stock', { rows: 'x' }, K);
  eq([r.status, r.body.error], [400, 'invalid_body'], 'inbound: rows must be a list');
  r = await call('POST', '?resource=stock', { rows: [] }, { ...K, 'content-length': String(3 * 1024 * 1024) });
  eq(r.status, 413, 'inbound: a declared body above 2 MB is 413');
  r = await call('POST', '?resource=stock', { rows: [{ external_branch_id: 'CAFE-1', external_product_id: 'X-LAT', quantity: 0 }, { external_branch_id: 'CAFE-2', sku: 'XS-LAT', quantity: 8 }, { external_branch_id: 'NOPE', external_product_id: 'X-LAT', quantity: 1 }] }, K);
  eq([r.status, r.body.applied, r.body.closed, r.body.rejected], [200, 2, 1, 1], 'inbound: stock rows are applied and the bad row is reported');
  eq(await val(`select is_sold_out from public.branch_item_settings where branch_id = $1 and item_id = $2`, [br, dish]), true, 'inbound: a zero closed the dish at that branch');
  eq(r.body.problems[0].status, 'unmapped_branch', 'inbound: the refused row says why');
  r = await call('POST', '?resource=stock', { rows: [{ external_branch_id: 'NOPE', external_product_id: 'X-LAT', quantity: 1 }] }, K);
  eq([r.status, r.body.status], [422, 'rejected'], 'inbound: a call where nothing applies is 422');
  r = await call('POST', '?resource=prices', { rows: [{ external_product_id: 'X-LAT', price: 220 }, { external_product_id: 'X-MOC', price: 260, external_branch_id: 'CAFE-2' }] }, K);
  eq([r.status, r.body.applied], [200, 2], 'inbound: prices are applied when the other system owns them');
  eq(Number(await val(`select price from public.menu_items where id = $1`, [dish])), 220, 'inbound: the base price changed');
  eq(Number(await val(`select price from public.branch_item_settings where branch_id = $1 and item_id = $2`, [br2, dish2])), 260, 'inbound: a branch price changed');
  r = await call('POST', '?resource=prices', { rows: [{ external_product_id: 'X-LAT', price: -1 }] }, K);
  eq(r.status, 422, 'inbound: only bad price rows is 422');
  await q(`update public.integration_connections set master_menu_price = 'ez_menu', master_stock = 'none' where id = $1`, [conn]);
  r = await call('POST', '?resource=prices', { rows: [{ external_product_id: 'X-LAT', price: 999 }] }, K);
  eq([r.status, r.body.error], [409, 'price_master_is_ez_menu'], 'inbound: with EZ Menu as the owner prices are refused with 409');
  ok(r.body.reason.includes('owned by EZ Menu'), 'inbound: and the reason is in plain words');
  eq(Number(await val(`select price from public.menu_items where id = $1`, [dish])), 220, 'inbound: nothing changed');
  r = await call('POST', '?resource=stock', { rows: [{ external_branch_id: 'CAFE-1', external_product_id: 'X-LAT', quantity: 5 }] }, K);
  eq([r.status, r.body.error], [409, 'stock_not_external'], 'inbound: stock is refused with 409 when nobody outside owns it');
  await q(`update public.integration_connections set status = 'paused' where id = $1`, [conn]);
  r = await call('GET', '?resource=menu', null, K);
  eq([r.status, r.body.error], [409, 'connection_not_active'], 'inbound: a paused connection gets 409 on the menu');
  r = await call('POST', '?resource=stock', { rows: [] }, K);
  eq(r.status, 409, 'inbound: a paused connection gets 409 on stock');
  const broken = await integ.handleInbound({ db: { rpc: async (n) => (n === 'find_connection_by_key' ? { data: { id: conn }, error: null } : { data: null, error: { message: 'down' } }), findPayment: async () => null } },
    new Request('https://x.example/f?resource=stock', { method: 'POST', headers: { 'x-ez-key': 'k' }, body: '{"rows":[]}' }));
  eq([broken.status, broken.body.error], [500, 'server_error'], 'inbound: a database failure is a 500 without details');
  ok(!JSON.stringify(broken.body).includes('down'), 'inbound: and does not leak the database message');
  const noDb = await integ.handleInbound({ db: { rpc: async () => ({ data: null, error: { message: 'down' } }), findPayment: async () => null } },
    new Request('https://x.example/f?resource=menu', { headers: { 'x-ez-key': 'k' } }));
  eq(noDb.status, 500, 'inbound: a failing key check is a 500');
}
