// Tests for the Edge Function logic in supabase/functions/_shared.
//
// The pure parts (SSLCommerz requests and signatures, message wording, SMS and
// email requests) are checked directly. The payment and dispatch flows run
// against the real SQL functions in PGlite, with a fake gateway and fake SMS and
// email providers standing in for the network.

import { createHash } from 'node:crypto';

const base = '../../supabase/functions/_shared/';
const ssl = await import(`${base}sslcommerz.ts`);
const pay = await import(`${base}payments.ts`);
const msg = await import(`${base}messages.ts`);
const sms = await import(`${base}sms.ts`);
const mail = await import(`${base}email.ts`);
const dispatch = await import(`${base}dispatch.ts`);

const md5 = (s) => createHash('md5').update(s).digest('hex');

export async function runEdge(ctx, fx) {
  const { ok, section, q, one, val, A } = ctx;
  const sortKeys = (x) => Array.isArray(x) ? x.map(sortKeys)
    : x && typeof x === 'object' ? Object.fromEntries(Object.keys(x).sort().map((k) => [k, sortKeys(x[k])])) : x;
  const eq = (actual, expected, name) => ctx.eq(sortKeys(actual), sortKeys(expected), name);
  const { shop, cart, place, setSet, resetSet, cool, asService } = fx;

  // -------------------------------------------------------------------------
  section('Edge: SSLCommerz requests and signatures');
  eq(ssl.gatewayHost('sandbox'), 'https://sandbox.sslcommerz.com', 'sandbox host');
  eq(ssl.gatewayHost('live'), 'https://securepay.sslcommerz.com', 'live host');
  eq(ssl.initUrl('live'), 'https://securepay.sslcommerz.com/gwprocess/v4/api.php', 'session url');
  const vurl = new URL(ssl.validationUrl('sandbox', 'V 1', 'st&ore', 'p@ss word'));
  eq([vurl.origin, vurl.pathname, vurl.searchParams.get('val_id'), vurl.searchParams.get('store_id'), vurl.searchParams.get('store_passwd'), vurl.searchParams.get('format')],
    ['https://sandbox.sslcommerz.com', '/validator/api/validationserverAPI.php', 'V 1', 'st&ore', 'p@ss word', 'json'], 'validation url encodes its values');

  const form = ssl.buildInitForm({
    storeId: 's1', storePassword: 'pw', tranId: 'EZ1X', amount: 462, currency: 'bdt',
    successUrl: 'https://f/x?result=success', failUrl: 'https://f/x?result=fail', cancelUrl: 'https://f/x?result=cancel', ipnUrl: 'https://f/x?result=ipn',
    customerName: 'N'.repeat(80), customerEmail: null, customerPhone: null, productName: 'P'.repeat(150), defaultEmail: 'noreply@example.com',
  });
  eq([form.get('total_amount'), form.get('currency'), form.get('cus_email'), form.get('cus_name').length, form.get('product_name').length, form.get('shipping_method')],
    ['462.00', 'BDT', 'noreply@example.com', 50, 100, 'NO'], 'session form: amount with paisa, currency upper-case, placeholder email, long text cut');
  eq([form.get('success_url'), form.get('ipn_url'), form.get('store_passwd')], ['https://f/x?result=success', 'https://f/x?result=ipn', 'pw'], 'session form: callback urls and credentials');
  eq(ssl.buildInitForm({ storeId: 's', storePassword: 'p', tranId: 't', amount: 10.5, currency: 'BDT', successUrl: 'a', failUrl: 'b', cancelUrl: 'c', ipnUrl: 'd',
    customerName: 'Rahim', customerEmail: 'r@example.com', customerPhone: '01711000000', productName: 'x', defaultEmail: 'z' }).get('total_amount'), '10.50', 'session form: 10.5 is sent as 10.50');

  eq(ssl.parseInitResponse({ status: 'SUCCESS', GatewayPageURL: 'https://sandbox.sslcommerz.com/gw?x=1' }), { ok: true, url: 'https://sandbox.sslcommerz.com/gw?x=1' }, 'session: success reads the page url');
  eq(ssl.parseInitResponse({ status: 'FAILED', failedreason: 'Invalid Information' }), { ok: false, reason: 'Invalid Information' }, 'session: failure reads the reason');
  eq(ssl.parseInitResponse({ status: 'SUCCESS', GatewayPageURL: 'http://insecure.example/x' }).ok, false, 'session: a non-https page url is refused');
  eq(ssl.parseInitResponse({ status: 'SUCCESS' }).ok, false, 'session: success without a url is refused');
  eq(ssl.parseInitResponse(null).ok, false, 'session: an empty answer is refused');
  eq(ssl.parseInitResponse({ status: 'FAILED', failedreason: 'x'.repeat(400) }).reason.length, 150, 'session: long reason is cut');

  const signed = (fields, pw) => {
    const keys = fields.verify_key.split(',');
    const pairs = keys.map((k) => [k, fields[k]]).concat([['store_passwd', md5(pw)]]).sort((a, b) => (a[0] < b[0] ? -1 : 1));
    return md5(pairs.map(([k, v]) => `${k}=${v}`).join('&'));
  };
  const cb = { tran_id: 'EZ1X', val_id: 'V1', amount: '462.00', status: 'VALID', bank_tran_id: 'B1', verify_key: 'tran_id,val_id,amount,status,bank_tran_id' };
  cb.verify_sign = signed(cb, 'pw');
  ok(ssl.verifySign(cb, 'pw'), 'signature: a correct signature passes');
  ok(!ssl.verifySign({ ...cb, amount: '1.00' }, 'pw'), 'signature: a changed amount fails');
  ok(!ssl.verifySign(cb, 'other'), 'signature: a different password fails');
  ok(!ssl.verifySign({ ...cb, verify_sign: undefined }, 'pw'), 'signature: a missing signature fails');
  ok(!ssl.verifySign({ ...cb, verify_key: '' }, 'pw'), 'signature: a missing key list fails');
  ok(ssl.verifySign({ ...cb, verify_sign: cb.verify_sign.toUpperCase() }, 'pw'), 'signature: upper-case hex is accepted');

  let v = ssl.parseValidation({ status: 'VALID', tran_id: 'T', val_id: 'V', amount: '462.00', currency: 'BDT', bank_tran_id: 'BK', card_type: 'BKASH-BKash', risk_level: '0' });
  eq([v.status, v.tranId, v.amount, v.currency, v.bankTranId, v.cardType, v.riskLevel], ['VALID', 'T', 462, 'BDT', 'BK', 'BKASH-BKash', '0'], 'validation: reads a BDT payment');
  v = ssl.parseValidation({ status: 'VALIDATED', tran_id: 'T', amount: '2000.00', currency: 'BDT', currency_type: 'USD', currency_amount: '16.00' });
  eq([v.amount, v.currency], [16, 'USD'], 'validation: a foreign currency payment reports the original amount');
  ok(Number.isNaN(ssl.parseValidation({ status: 'VALID', amount: 'abc' }).amount), 'validation: a garbled amount is not a number');
  ok(ssl.isPaidStatus('VALID') && ssl.isPaidStatus('VALIDATED') && !ssl.isPaidStatus('INVALID_TRANSACTION') && !ssl.isPaidStatus(''), 'validation: only VALID and VALIDATED count as paid');

  // -------------------------------------------------------------------------
  section('Edge: message wording');
  eq(msg.toBanglaDigits('Order 1023'), 'Order ১০২৩', 'digits: Bangla numerals');
  eq([msg.formatMoney(450, 'en'), msg.formatMoney(346.5, 'en'), msg.formatMoney(125000, 'en'), msg.formatMoney(1250, 'bn')], ['৳450', '৳346.50', '৳1,25,000', '৳১,২৫০'], 'money: taka sign, lakh grouping, Bangla digits');
  eq(msg.formatMoney(undefined, 'en'), '৳0', 'money: a missing amount is zero');
  eq(msg.trackingUrl('https://menu.example.com/', 'abc def'), 'https://menu.example.com/o/abc%20def', 'tracking url: slash handling and encoding');
  const payload = { order_no: 1024, token: 'tok123', order_type: 'takeaway', total: 462, amount_paid: 200, amount_refunded: 50, reason: 'Out of stock',
    business_name_en: 'Spice Garden', business_name_bn: 'স্পাইস গার্ডেন' };
  for (const t of msg.KNOWN_TEMPLATES) {
    for (const loc of ['bn', 'en']) {
      const r = msg.renderMessage(t, loc, payload, 'https://menu.example.com');
      ok(r && r.sms.includes('https://menu.example.com/o/tok123') && r.subject.length > 0 && r.text.includes('tok123') && r.html.includes('tok123'), `message: ${t} renders in ${loc}`);
      ok(r && r.sms.startsWith(loc === 'bn' ? 'স্পাইস গার্ডেন:' : 'Spice Garden:'), `message: ${t} (${loc}) names the restaurant in that language`);
    }
  }
  eq(msg.renderMessage('order_placed', 'bn', payload, 'https://m.example').sms.includes('#১০২৪'), true, 'message: Bangla messages use Bangla digits');
  eq(msg.renderMessage('order_placed', 'en', payload, 'https://m.example').sms.includes('#1024'), true, 'message: English messages use Western digits');
  ok(msg.renderMessage('order_rejected', 'en', payload, 'https://m').sms.includes('Out of stock'), 'message: a rejection carries the reason');
  ok(!msg.renderMessage('order_rejected', 'en', { ...payload, reason: null }, 'https://m').sms.includes('Reason'), 'message: no reason, no empty reason text');
  ok(msg.renderMessage('order_ready', 'en', payload, 'https://m').sms.includes('pickup'), 'message: ready takeaway says pickup');
  ok(msg.renderMessage('order_ready', 'en', { ...payload, order_type: 'delivery' }, 'https://m').sms.includes('sent out'), 'message: ready delivery says it will be sent out');
  ok(msg.renderMessage('refund_issued', 'en', payload, 'https://m').sms.includes('৳50'), 'message: a refund names the amount');
  const resch = { ...payload, scheduled_for: '2026-12-01T13:30:00Z', timezone: 'Asia/Dhaka' };
  ok(/7:30\s?pm/i.test(msg.renderMessage('order_rescheduled', 'en', resch, 'https://m').sms), 'message: a new time is shown in the restaurant time zone');
  ok(msg.renderMessage('order_rescheduled', 'en', resch, 'https://m').sms.includes('New time'), 'message: a changed time says it is the new time');
  ok(!msg.renderMessage('order_rescheduled', 'en', { ...payload, scheduled_for: null }, 'https://m').sms.includes('New time'), 'message: no time, no empty time text');
  ok(msg.renderMessage('order_rescheduled', 'bn', resch, 'https://m').sms.includes('#১০২৪'), 'message: the Bangla time message uses Bangla digits');
  ok(msg.renderMessage('order_rescheduled', 'en', { ...resch, timezone: 'Not/AZone' }, 'https://m').sms.includes('2026-12-01'), 'message: an unknown time zone falls back to a plain date');
  eq(msg.renderMessage('something_new', 'en', payload, 'https://m'), null, 'message: an unknown template is not sent');
  const evil = msg.renderMessage('order_cancelled', 'en', { ...payload, reason: '<script>alert(1)</script>', business_name_en: 'A & B' }, 'https://m');
  ok(!evil.html.includes('<script>') && evil.html.includes('&lt;script&gt;') && evil.html.includes('A &amp; B'), 'message: email html escapes what staff typed');
  eq(msg.renderMessage('order_placed', 'en', { ...payload, business_name_en: null, business_name_bn: null }, 'https://m').sms.startsWith('Restaurant:'), true, 'message: falls back when the restaurant has no name');

  // Phase 4: sign in code and table booking messages
  const rp = { reservation_no: 12, token: 'rtok9', guests: 4, reserved_at: '2026-12-10T13:30:00Z', timezone: 'Asia/Dhaka', table_name: 'T5', reason: 'Fully booked',
    business_name_en: 'Spice Garden', business_name_bn: 'স্পাইস গার্ডেন' };
  eq(msg.reservationUrl('https://menu.example.com/', 'a b'), 'https://menu.example.com/r/a%20b', 'booking url: slash handling and encoding');
  for (const t of msg.RESERVATION_TEMPLATES) {
    for (const loc of ['bn', 'en']) {
      const r = msg.renderMessage(t, loc, rp, 'https://menu.example.com');
      ok(r && r.sms.includes('https://menu.example.com/r/rtok9') && r.subject.length > 0 && r.text.includes('rtok9') && r.html.includes('rtok9'), `message: ${t} renders in ${loc} with the booking link`);
      ok(r && r.sms.startsWith(loc === 'bn' ? 'স্পাইস গার্ডেন:' : 'Spice Garden:'), `message: ${t} (${loc}) names the restaurant in that language`);
      ok(r && !/[!\u{1F300}-\u{1FAFF}]/u.test(r.sms), `message: ${t} (${loc}) has no exclamation mark or emoji`);
    }
  }
  const rEn = (t, over = {}) => msg.renderMessage(t, 'en', { ...rp, ...over }, 'https://m').sms;
  ok(/7:30\s?pm/i.test(rEn('reservation_confirmed')) && rEn('reservation_confirmed').includes('for 4') && rEn('reservation_confirmed').includes('Table T5'), 'message: a booking shows the time in the restaurant zone, the party and the table');
  ok(!rEn('reservation_confirmed', { table_name: null }).includes('Table '), 'message: no table, no empty table text');
  ok(rEn('reservation_rejected').includes('Reason: Fully booked') && !rEn('reservation_rejected', { reason: null }).includes('Reason'), 'message: a declined request carries the reason only when there is one');
  ok(rEn('reservation_cancelled').includes('cancelled by the restaurant'), 'message: a cancelled booking says who cancelled');
  ok(rEn('reservation_reminder').startsWith('Spice Garden: A reminder'), 'message: the reminder says what it is');
  ok(msg.renderMessage('reservation_received', 'bn', rp, 'https://m').sms.includes('#১২'), 'message: Bangla booking messages use Bangla digits');
  const cm = (loc, over = {}) => msg.renderMessage('customer_code', loc, { code: '048213', minutes: 5, business_name_en: 'Spice Garden', business_name_bn: 'স্পাইস গার্ডেন', ...over }, 'https://menu.example.com');
  ok(cm('en').sms.includes('048213') && cm('en').sms.includes('5 minutes') && !cm('en').sms.includes('http'), 'message: the sign in code has the code and no link');
  ok(cm('bn').sms.includes('048213') && cm('bn').sms.includes('৫ মিনিট') && !cm('bn').sms.includes('http'), 'message: the Bangla sign in code keeps the digits of the code as typed');
  ok(!cm('en', { code: '<b>1</b>' }).html.includes('<b>'), 'message: the code email escapes its text');
  eq(msg.renderMessage('reservation_something', 'en', rp, 'https://m'), null, 'message: an unknown booking template is not sent');

  // -------------------------------------------------------------------------
  section('Edge: SMS and email requests');
  const env = (o) => (k) => o[k];
  eq(sms.loadSmsConfig(env({})), null, 'sms: not configured without a url');
  let c = sms.loadSmsConfig(env({ SMS_API_URL: 'https://sms.example/api', SMS_API_KEY: 'K', SMS_SENDER_ID: 'EZMENU' }));
  eq([c.method, c.body, c.params, c.toParam, c.messageParam, c.phonePrefix, c.successMatch], ['POST', 'form', { api_key: 'K', senderid: 'EZMENU' }, 'number', 'message', '88', null], 'sms: sensible defaults');
  let r = sms.buildSmsRequest(c, '01711223344', 'হ্যালো & hi');
  const form2 = new URLSearchParams(r.init.body);
  eq([r.url, r.init.method, r.init.headers['content-type'], form2.get('api_key'), form2.get('number'), form2.get('message')],
    ['https://sms.example/api', 'POST', 'application/x-www-form-urlencoded', 'K', '8801711223344', 'হ্যালো & hi'], 'sms: form request');
  c = sms.loadSmsConfig(env({ SMS_API_URL: 'https://sms.example/api?v=2', SMS_API_METHOD: 'get', SMS_API_KEY: 'K', SMS_API_KEY_PARAM: 'apikey', SMS_TO_PARAM: 'to', SMS_MESSAGE_PARAM: 'msg', SMS_PHONE_PREFIX: '' }));
  r = sms.buildSmsRequest(c, '01711223344', 'hi there');
  const u = new URL(r.url);
  eq([r.init.method, u.searchParams.get('v'), u.searchParams.get('apikey'), u.searchParams.get('to'), u.searchParams.get('msg'), r.init.body], ['GET', '2', 'K', '01711223344', 'hi there', undefined], 'sms: GET request, own parameter names, no prefix');
  c = sms.loadSmsConfig(env({ SMS_API_URL: 'https://sms.example/api', SMS_BODY_FORMAT: 'json', SMS_EXTRA_PARAMS: '{"type":"unicode","priority":1}', SMS_AUTH_HEADER: 'Bearer T' }));
  r = sms.buildSmsRequest(c, '01711223344', 'x');
  eq([r.init.headers['content-type'], r.init.headers.authorization, JSON.parse(r.init.body)], ['application/json', 'Bearer T', { type: 'unicode', priority: '1', number: '8801711223344', message: 'x' }], 'sms: JSON body with extra parameters and an auth header');
  ok((() => { try { sms.loadSmsConfig(env({ SMS_API_URL: 'https://x', SMS_EXTRA_PARAMS: '[1' })); return false; } catch { return true; } })(), 'sms: broken extra parameters are reported');
  const fake = (status, body, boom) => async () => { if (boom) throw new Error('network down'); return { ok: status >= 200 && status < 300, status, text: async () => body, json: async () => JSON.parse(body) }; };
  c = sms.loadSmsConfig(env({ SMS_API_URL: 'https://sms.example/api', SMS_SUCCESS_MATCH: '"response_code"\\s*:\\s*202' }));
  eq(await sms.sendSms(c, fake(200, '{"response_code":202}'), '01711223344', 'x'), { ok: true }, 'sms: provider says sent');
  eq((await sms.sendSms(c, fake(200, '{"response_code":1007}'), '01711223344', 'x')).ok, false, 'sms: a 200 whose body is not a success is a failure');
  eq((await sms.sendSms(c, fake(500, 'oops'), '01711223344', 'x')).error, 'SMS provider answered 500', 'sms: an error status is a failure');
  ok((await sms.sendSms(c, fake(0, '', true), '01711223344', 'x')).error.includes('network down'), 'sms: a network failure is a failure');

  eq(mail.loadEmailConfig(env({ RESEND_API_KEY: 'k' })), null, 'email: needs a sender too');
  const mc = mail.loadEmailConfig(env({ RESEND_API_KEY: 'k', EMAIL_FROM: 'EZ <o@x.com>' }));
  let seen;
  eq(await mail.sendEmail(mc, async (url, init) => { seen = { url, init }; return { ok: true, status: 200, text: async () => '{}', json: async () => ({}) }; }, 'c@example.com', { subject: 'S', html: '<p>h</p>', text: 't' }), { ok: true }, 'email: sent');
  eq([seen.url, seen.init.headers.authorization, JSON.parse(seen.init.body)], ['https://api.resend.com/emails', 'Bearer k', { from: 'EZ <o@x.com>', to: ['c@example.com'], subject: 'S', html: '<p>h</p>', text: 't' }], 'email: request shape');
  ok(!(await mail.sendEmail(mc, fake(422, 'bad address'), 'c@example.com', { subject: 'S', html: '', text: '' })).ok, 'email: a rejected message is a failure');

  // -------------------------------------------------------------------------
  // Real SQL behind a fake gateway
  // -------------------------------------------------------------------------
  const asServiceRpc = async (name, args) => {
    const keys = Object.keys(args);
    const isObj = (x) => x !== null && typeof x === 'object';
    const sql = `select public.${name}(${keys.map((k, i) => `${k} => $${i + 1}${isObj(args[k]) ? '::jsonb' : ''}`).join(', ')}) as r`;
    try {
      const row = await asService(() => one(sql, keys.map((k) => (isObj(args[k]) ? JSON.stringify(args[k]) : args[k]))));
      return { data: row.r, error: null };
    } catch (e) {
      return { data: null, error: { message: e.message } };
    }
  };
  const pgDb = {
    rpc: asServiceRpc,
    async findPayment(provider, tranId) {
      const r = await asService(() => one(`select p.id, p.status, p.amount::float8 as amount, p.order_id, p.business_id, p.tran_id,
              o.public_token, o.currency, o.total::float8 as total, g.mode, g.store_id, g.secret, g.is_active
         from public.payments p join public.orders o on o.id = p.order_id
         left join public.payment_gateway_configs g on g.business_id = p.business_id and g.provider = p.provider
        where p.provider = $1 and p.tran_id = $2`, [provider, tranId]));
      if (!r) return null;
      return {
        payment: { id: r.id, status: r.status, amount: r.amount, order_id: r.order_id, business_id: r.business_id, tran_id: r.tran_id },
        order: { public_token: r.public_token, currency: r.currency, total: r.total },
        gateway: r.mode ? { mode: r.mode, store_id: r.store_id, secret: r.secret, is_active: r.is_active } : null,
      };
    },
  };

  // A pretend SSLCommerz: records what it is sent, answers what the test tells it to.
  const gateway = { calls: [], init: { status: 'SUCCESS', GatewayPageURL: 'https://sandbox.sslcommerz.com/gw/pay?key=abc' }, validations: {}, boom: false, httpStatus: 200 };
  const fakeFetch = async (url, init = {}) => {
    gateway.calls.push({ url, init });
    if (gateway.boom) throw new Error('connection reset');
    const reply = (obj, status = gateway.httpStatus) => ({ ok: status >= 200 && status < 300, status, text: async () => JSON.stringify(obj), json: async () => obj });
    if (url.includes('/gwprocess/v4/api.php')) return reply(gateway.init);
    if (url.includes('/validator/api/validationserverAPI.php')) {
      const valId = new URL(url).searchParams.get('val_id');
      return reply(gateway.validations[valId] ?? { status: 'INVALID_TRANSACTION' });
    }
    throw new Error(`unexpected request to ${url}`);
  };
  const deps = (extra = {}) => ({ db: pgDb, fetch: fakeFetch, env: { functionsBase: 'https://proj.supabase.co/functions/v1', defaultEmail: 'noreply@example.com' }, ...extra });
  const validationCalls = () => gateway.calls.filter((x) => x.url.includes('validationserverAPI')).length;

  section('Edge: starting an online payment');
  await resetSet(shop);
  await cool();
  await setSet(shop, { online_payment_enabled: true, advance_percent: 30 });
  const gwSave = (mode = 'sandbox') => ctx.asUser(A, () => q(`select public.save_gateway_credentials($1, 'sslcommerz', $2, 'store1', 'secret3')`, [ctx.bizA, mode]));
  await gwSave();
  const newOnline = async (phone) => {
    const o = await place(shop, 'takeaway', cart, { customer_name: 'Edge', customer_phone: phone, customer_email: 'edge@example.com', payment_method: 'online' });
    if (!o.ok) throw new Error(`could not place the online order: ${JSON.stringify(o)}`);
    return { id: o.order.id, token: o.order.public_token, total: Number(o.order.total), no: Number(o.order.order_no) };
  };
  const rowOf = (id) => one(`select status, payment_status, amount_paid::float8 as paid from public.orders where id = $1`, [id]);
  const lastPayment = (orderId) => one(`select status, amount::float8 as amount, tran_id, failure_reason, reference, channel from public.payments where order_id = $1 order by created_at desc, id desc limit 1`, [orderId]);

  eq(await pay.startPayment(deps(), { token: '   ' }), { ok: false, error: 'not_found' }, 'start: a blank token is not found');
  eq(await pay.startPayment(deps(), {}), { ok: false, error: 'not_found' }, 'start: a missing token is not found');
  eq(await pay.startPayment(deps(), { token: 'x'.repeat(200) }), { ok: false, error: 'not_found' }, 'start: an oversized token is not found');
  eq(await pay.startPayment(deps(), { token: 'nosuchtoken' }), { ok: false, error: 'not_found' }, 'start: an unknown order is not found');
  eq(gateway.calls.length, 0, 'start: the gateway is not contacted for an unknown order');

  const o1 = await newOnline('01711900001');
  let s = await pay.startPayment(deps(), { token: o1.token, choice: 'full' });
  eq([s.ok, s.url], [true, 'https://sandbox.sslcommerz.com/gw/pay?key=abc'], 'start: the customer is sent to the gateway page');
  let call = gateway.calls.at(-1);
  let sent = new URLSearchParams(call.init.body);
  eq([call.url, call.init.method, sent.get('store_id'), sent.get('store_passwd'), sent.get('total_amount'), sent.get('currency'), sent.get('tran_id') === s.tranId],
    ['https://sandbox.sslcommerz.com/gwprocess/v4/api.php', 'POST', 'store1', 'secret3', '400.00', 'BDT', true], 'start: sandbox session with the store credentials and the order total');
  eq([sent.get('success_url'), sent.get('fail_url'), sent.get('cancel_url'), sent.get('ipn_url')].map((x) => x.replace('https://proj.supabase.co/functions/v1/payments-callback?result=', '')), ['success', 'fail', 'cancel', 'ipn'], 'start: all four callback urls point at the callback function');
  eq([sent.get('cus_name'), sent.get('cus_email'), sent.get('cus_phone')], ['Edge', 'edge@example.com', '01711900001'], 'start: customer details are passed on');
  ok(sent.get('product_name').includes(`#${o1.no}`), 'start: the order number is in the product name');
  eq(await lastPayment(o1.id), { status: 'pending', amount: 400, tran_id: s.tranId, failure_reason: null, reference: null, channel: null }, 'start: a pending payment is on record');

  s = await pay.startPayment(deps(), { token: o1.token, choice: 'advance' });
  eq(new URLSearchParams(gateway.calls.at(-1).init.body).get('total_amount'), '120.00', 'start: an advance asks for the advance share');
  s = await pay.startPayment(deps(), { token: o1.token, choice: 'whatever' });
  eq(new URLSearchParams(gateway.calls.at(-1).init.body).get('total_amount'), '400.00', 'start: an unknown choice means the full amount');
  eq(await val(`select count(*)::int from public.payments where order_id = $1 and status = 'pending'`, [o1.id]), 1, 'start: only the latest attempt stays open');

  await gwSave('live');
  s = await pay.startPayment(deps(), { token: o1.token });
  eq(gateway.calls.at(-1).url, 'https://securepay.sslcommerz.com/gwprocess/v4/api.php', 'start: live mode uses the live gateway');
  await gwSave('sandbox');

  gateway.boom = true;
  s = await pay.startPayment(deps(), { token: o1.token });
  gateway.boom = false;
  eq(s, { ok: false, error: 'gateway_unavailable' }, 'start: an unreachable gateway is reported');
  eq((await lastPayment(o1.id)).status, 'failed', 'start: the attempt is closed so it does not hang');
  const savedInit = gateway.init;
  gateway.init = { status: 'FAILED', failedreason: 'Store is not active' };
  s = await pay.startPayment(deps(), { token: o1.token });
  gateway.init = savedInit;
  eq(s, { ok: false, error: 'gateway_rejected' }, 'start: a rejected session is reported');
  eq((await lastPayment(o1.id)).failure_reason, 'Store is not active', 'start: the gateway reason is kept for the restaurant');
  await ctx.asUser(A, () => q(`select public.disconnect_gateway($1)`, [ctx.bizA]));
  eq((await pay.startPayment(deps(), { token: o1.token })).error, 'gateway_not_ready', 'start: no gateway, no payment');
  await gwSave();
  await q(`update public.orders set status = 'cancelled', cancelled_by = 'staff' where id = $1`, [o1.id]);
  eq((await pay.startPayment(deps(), { token: o1.token })).error, 'order_closed', 'start: a cancelled order cannot be paid');

  // -------------------------------------------------------------------------
  section('Edge: gateway callbacks');
  const valid = (tran, amount, over = {}) => ({ status: 'VALID', tran_id: tran, val_id: `val-${tran}`, amount: amount.toFixed(2), currency: 'BDT', bank_tran_id: `BK-${tran}`, card_type: 'BKASH-BKash', risk_level: '0', tran_date: '2026-11-24 10:00:00', ...over });
  const fresh = async (phone) => {
    const o = await newOnline(phone);
    const st = await pay.startPayment(deps(), { token: o.token, choice: 'full' });
    return { ...o, tran: st.tranId, val: `val-${st.tranId}` };
  };
  const restart = async (x) => {
    const st = await pay.startPayment(deps(), { token: x.token });
    return { ...x, tran: st.tranId, val: `val-${st.tranId}` };
  };
  const cbk = (kind, fields, extra = {}) => pay.handleGatewayCallback(deps(extra), { kind, fields });

  eq(await cbk('success', {}), { outcome: 'unknown', token: null, retry: false }, 'callback: no transaction id');
  eq(await cbk('success', { tran_id: 'EZ0XNOPE' }), { outcome: 'unknown', token: null, retry: false }, 'callback: unknown transaction');
  eq((await cbk('ipn', { tran_id: 'y'.repeat(300) })).outcome, 'unknown', 'callback: oversized transaction id');

  let a = await fresh('01711900011');
  gateway.validations[a.val] = valid(a.tran, a.total);
  let afterCalls = 0;
  let res = await cbk('success', { tran_id: a.tran, val_id: a.val, status: 'VALID' }, { afterSuccess: () => { afterCalls++; } });
  eq([res.outcome, res.token, res.retry, afterCalls], ['success', a.token, false, 1], 'callback: a validated payment is credited');
  eq(await rowOf(a.id), { status: 'new', payment_status: 'paid', paid: 400 }, 'callback: the order is paid and on the live list');
  eq(await lastPayment(a.id), { status: 'succeeded', amount: 400, tran_id: a.tran, failure_reason: null, reference: `BK-${a.tran}`, channel: 'BKASH-BKash' }, 'callback: bank reference and channel are saved');
  res = await cbk('ipn', { tran_id: a.tran, val_id: a.val, status: 'VALID' }, { afterSuccess: () => { afterCalls++; } });
  eq([res.outcome, afterCalls, (await rowOf(a.id)).paid], ['success', 1, 400], 'callback: the same payment reported again is not credited twice');
  res = await cbk('fail', { tran_id: a.tran });
  eq([res.outcome, (await lastPayment(a.id)).status], ['success', 'succeeded'], 'callback: a late "failed" cannot undo a confirmed payment');
  eq(await val(`select count(*)::int from public.payment_webhook_events where tran_id = $1`, [a.tran]), 1, 'callback: the same event is logged once');
  const payloadSaved = await val(`select payload from public.payment_webhook_events where tran_id = $1`, [a.tran]);
  ok(payloadSaved.bank_tran_id === `BK-${a.tran}` && payloadSaved.card_no === undefined, 'callback: the logged payload holds the validation result and no card data');

  // The customer came back without proof, or with a bad one
  let b = await fresh('01711900012');
  const calls0 = validationCalls();
  res = await cbk('success', { tran_id: b.tran });
  eq([res.outcome, res.retry, validationCalls() - calls0, (await rowOf(b.id)).paid], ['pending', false, 0, 0], 'callback: no validation id, nothing is asked or credited');
  res = await cbk('success', { tran_id: b.tran, val_id: 'garbage', status: 'VALID' });
  eq([res.outcome, (await rowOf(b.id)).paid, (await lastPayment(b.id)).status], ['failed', 0, 'pending'], 'callback: the gateway does not know that id, nothing is credited');
  gateway.validations[b.val] = valid(b.tran, b.total, { status: 'INVALID_TRANSACTION' });
  res = await cbk('success', { tran_id: b.tran, val_id: b.val, status: 'VALID' });
  eq([res.outcome, (await rowOf(b.id)).paid], ['failed', 0], 'callback: the right transaction and amount with a not-paid status is refused');
  gateway.validations.other = valid('EZ999XOTHER', 400);
  res = await cbk('success', { tran_id: b.tran, val_id: 'other', status: 'VALID' });
  eq([res.outcome, (await rowOf(b.id)).paid], ['failed', 0], 'callback: a validation id that belongs to another transaction is refused');
  gateway.validations[b.val] = valid(b.tran, b.total - 100);
  res = await cbk('success', { tran_id: b.tran, val_id: b.val, status: 'VALID' });
  eq([res.outcome, (await rowOf(b.id)).paid, (await lastPayment(b.id)).failure_reason], ['failed', 0, 'amount_mismatch'], 'callback: a smaller amount than asked is refused');
  b = await restart(b);
  gateway.validations[b.val] = valid(b.tran, b.total, { currency_type: 'USD', currency_amount: '400.00' });
  res = await cbk('success', { tran_id: b.tran, val_id: b.val });
  eq([res.outcome, (await rowOf(b.id)).paid], ['failed', 0], 'callback: the right number in the wrong currency is refused');

  // Signatures
  b = await restart(b);
  gateway.validations[b.val] = valid(b.tran, b.total);
  const forged = { tran_id: b.tran, val_id: b.val, amount: b.total.toFixed(2), status: 'VALID', verify_key: 'tran_id,val_id,amount,status', verify_sign: 'deadbeefdeadbeefdeadbeefdeadbeef' };
  const calls1 = validationCalls();
  res = await cbk('success', forged);
  eq([res.outcome, validationCalls() - calls1, (await rowOf(b.id)).paid], ['failed', 0, 0], 'callback: a wrong signature is refused before the gateway is even asked');
  const good = { ...forged, verify_sign: signed(forged, 'secret3') };
  res = await cbk('success', good);
  eq([res.outcome, (await rowOf(b.id)).paid], ['success', 400], 'callback: a correct signature and a validated payment is credited');

  // Held for risk
  let c2 = await fresh('01711900013');
  gateway.validations[c2.val] = valid(c2.tran, c2.total, { risk_level: '1' });
  res = await cbk('success', { tran_id: c2.tran, val_id: c2.val });
  eq([res.outcome, (await rowOf(c2.id)).paid, (await lastPayment(c2.id)).failure_reason], ['failed', 0, 'Held by the gateway for a risk review'], 'callback: a payment the gateway flags as risky is not credited');

  // Failure, cancellation and a payment that arrives after a failure
  let d = await fresh('01711900014');
  res = await cbk('fail', { tran_id: d.tran });
  eq([res.outcome, (await lastPayment(d.id)).status, (await rowOf(d.id)).payment_status], ['failed', 'failed', 'failed'], 'callback: a failed payment is recorded');
  gateway.validations[d.val] = valid(d.tran, d.total);
  res = await cbk('ipn', { tran_id: d.tran, val_id: d.val, status: 'VALID' });
  eq([res.outcome, (await rowOf(d.id)).status, (await rowOf(d.id)).paid], ['success', 'new', 400], 'callback: the gateway notice that follows a "failed" page still credits the money');
  let e = await fresh('01711900015');
  res = await cbk('cancel', { tran_id: e.tran });
  eq([res.outcome, (await lastPayment(e.id)).status], ['cancelled', 'cancelled'], 'callback: a customer who walks away is recorded as cancelled');
  let f = await fresh('01711900016');
  eq([(await cbk('ipn', { tran_id: f.tran, status: 'FAILED' })).outcome, (await lastPayment(f.id)).status], ['failed', 'failed'], 'ipn: a failed notice');
  f = await fresh('01711900017');
  eq([(await cbk('ipn', { tran_id: f.tran, status: 'CANCELLED' })).outcome, (await lastPayment(f.id)).status], ['cancelled', 'cancelled'], 'ipn: a cancelled notice');
  f = await fresh('01711900018');
  eq((await cbk('ipn', { tran_id: f.tran, status: 'EXPIRED' })).outcome, 'cancelled', 'ipn: an expired notice');

  // Trouble on the way: ask the gateway to try again later
  let g = await fresh('01711900019');
  gateway.validations[g.val] = valid(g.tran, g.total);
  gateway.boom = true;
  res = await cbk('ipn', { tran_id: g.tran, val_id: g.val, status: 'VALID' });
  gateway.boom = false;
  eq([res.outcome, res.retry, (await rowOf(g.id)).paid], ['pending', true, 0], 'ipn: gateway unreachable, ask it to retry');
  gateway.httpStatus = 503;
  res = await cbk('ipn', { tran_id: g.tran, val_id: g.val, status: 'VALID' });
  gateway.httpStatus = 200;
  eq([res.outcome, res.retry], ['pending', true], 'ipn: gateway error, ask it to retry');
  res = await pay.handleGatewayCallback({ ...deps(), db: { ...pgDb, findPayment: async () => { throw new Error('db down'); } } }, { kind: 'ipn', fields: { tran_id: g.tran } });
  eq([res.outcome, res.retry], ['pending', true], 'ipn: database trouble, ask it to retry');
  res = await pay.handleGatewayCallback({ ...deps(), db: { ...pgDb, rpc: async () => ({ data: null, error: { message: 'boom' } }) } }, { kind: 'ipn', fields: { tran_id: g.tran, val_id: g.val, status: 'VALID' } });
  eq([res.outcome, res.retry], ['pending', true], 'ipn: the credit could not be saved, ask it to retry');
  res = await cbk('ipn', { tran_id: g.tran, val_id: g.val, status: 'VALID' });
  eq([res.outcome, (await rowOf(g.id)).paid], ['success', 400], 'ipn: the retry credits the payment');
  let h = await fresh('01711900020');
  await ctx.asUser(A, () => q(`select public.disconnect_gateway($1)`, [ctx.bizA]));
  res = await cbk('ipn', { tran_id: h.tran, val_id: h.val, status: 'VALID' });
  eq([res.outcome, res.retry], ['pending', true], 'ipn: gateway disconnected meanwhile, nothing is credited without a way to check');
  await gwSave();

  // -------------------------------------------------------------------------
  section('Edge: sending customer messages');
  await q(`delete from public.notification_outbox`);
  await setSet(shop, { notify_sms: true, notify_email: true });
  const smsLog = [];
  const mailLog = [];
  let smsMode = 'ok';
  const providers = async (url, init = {}) => {
    const reply = (status, body) => ({ ok: status >= 200 && status < 300, status, text: async () => body, json: async () => JSON.parse(body) });
    if (url.startsWith('https://sms.example/api')) {
      smsLog.push(new URLSearchParams(init.body));
      return smsMode === 'ok' ? reply(200, '{"response_code":202}') : smsMode === 'rejected' ? reply(200, '{"response_code":1007}') : reply(500, 'error');
    }
    if (url === 'https://api.resend.com/emails') {
      mailLog.push(JSON.parse(init.body));
      return reply(200, '{"id":"1"}');
    }
    throw new Error(`unexpected request to ${url}`);
  };
  const smsCfg = sms.loadSmsConfig(env({ SMS_API_URL: 'https://sms.example/api', SMS_API_KEY: 'K', SMS_SENDER_ID: 'EZ', SMS_SUCCESS_MATCH: '"response_code"\\s*:\\s*202' }));
  const mailCfg = mail.loadEmailConfig(env({ RESEND_API_KEY: 'rk', EMAIL_FROM: 'Spice Garden <orders@example.com>' }));
  const ddeps = (over = {}) => ({ db: pgDb, fetch: providers, appBaseUrl: 'https://menu.example.com', sms: smsCfg, email: mailCfg, ...over });
  const outbox = () => q(`select channel, template, status, attempts, last_error from public.notification_outbox order by created_at, channel`);

  await cool();
  const n1 = await place(shop, 'takeaway', cart, { customer_name: 'Edge', customer_phone: '01711900031', customer_email: 'edge@example.com', language: 'en' });
  const n2 = await place(shop, 'takeaway', cart, { customer_name: 'বাংলা', customer_phone: '01711900032', language: 'bn' });
  eq((await outbox()).length, 3, 'messages: two orders queued three messages');
  let sum = await dispatch.dispatchNotifications(ddeps(), 20);
  eq(sum, { claimed: 3, sent: 3, failed: 0 }, 'messages: everything queued is sent');
  eq((await outbox()).map((x) => x.status), ['sent', 'sent', 'sent'], 'messages: the queue marks them sent');
  eq(smsLog.map((x) => x.get('number')).sort(), ['8801711900031', '8801711900032'], 'messages: numbers get the country prefix');
  ok(smsLog.every((x) => x.get('api_key') === 'K' && x.get('senderid') === 'EZ'), 'messages: provider credentials are sent');
  const enSms = smsLog.find((x) => x.get('number') === '8801711900031').get('message');
  const bnSms = smsLog.find((x) => x.get('number') === '8801711900032').get('message');
  ok(enSms.includes('We have received your order') && enSms.includes(`https://menu.example.com/o/${n1.order.public_token}`), 'messages: English text with the order link');
  ok(bnSms.includes('আপনার অর্ডার') && bnSms.includes(n2.order.public_token), 'messages: Bangla text with the order link');
  eq([mailLog.length, mailLog[0].to, mailLog[0].from, mailLog[0].subject.startsWith('Spice Garden:')], [1, ['edge@example.com'], 'Spice Garden <orders@example.com>', true], 'messages: the email goes out through Resend');
  eq(await dispatch.dispatchNotifications(ddeps(), 20), { claimed: 0, sent: 0, failed: 0 }, 'messages: nothing is sent twice');

  // A status change reaches the customer
  await ctx.asUser(fx.M, () => q(`select public.set_order_status($1, 'confirmed')`, [n1.order.id]));
  smsLog.length = 0; mailLog.length = 0;
  sum = await dispatch.dispatchNotifications(ddeps(), 20);
  eq([sum.sent, smsLog.length, mailLog.length], [2, 1, 1], 'messages: accepting an order messages the customer');
  ok(smsLog[0].get('message').includes('confirmed'), 'messages: the text says it is confirmed');

  // Provider trouble: retried, then given up
  await q(`delete from public.notification_outbox`);
  await cool();
  await place(shop, 'takeaway', cart, { customer_name: 'Edge', customer_phone: '01711900033' });
  smsMode = 'down';
  sum = await dispatch.dispatchNotifications(ddeps(), 20);
  eq(sum, { claimed: 1, sent: 0, failed: 1 }, 'messages: a provider error is counted as failed');
  eq(await outbox(), [{ channel: 'sms', template: 'order_placed', status: 'pending', attempts: 1, last_error: 'SMS provider answered 500' }], 'messages: the message waits for another try');
  smsMode = 'rejected';
  await dispatch.dispatchNotifications(ddeps(), 20);
  ok((await outbox())[0].last_error.includes('did not confirm'), 'messages: a provider that says no in its body is a failure');
  await dispatch.dispatchNotifications(ddeps(), 20);
  eq((await outbox())[0].status, 'failed', 'messages: given up after three tries');
  eq((await dispatch.dispatchNotifications(ddeps(), 20)).claimed, 0, 'messages: a given-up message is not tried again');
  await q(`delete from public.notification_outbox`);
  await cool();
  await place(shop, 'takeaway', cart, { customer_name: 'Edge', customer_phone: '01711900034' });
  smsMode = 'down';
  await dispatch.dispatchNotifications(ddeps(), 20);
  smsMode = 'ok';
  sum = await dispatch.dispatchNotifications(ddeps(), 20);
  eq([sum.sent, (await outbox())[0].status, (await outbox())[0].last_error], [1, 'sent', null], 'messages: a later try succeeds and clears the error');

  // Channel not set up, unknown template
  await q(`delete from public.notification_outbox`);
  await cool();
  await place(shop, 'takeaway', cart, { customer_name: 'Edge', customer_phone: '01711900035', customer_email: 'e5@example.com' });
  sum = await dispatch.dispatchNotifications(ddeps({ sms: null, email: null }), 20);
  eq([sum.sent, sum.failed], [0, 2], 'messages: with no provider configured nothing is sent');
  eq((await outbox()).map((x) => x.last_error).sort(), ['Email is not configured', 'SMS is not configured'], 'messages: the reason says which channel is missing');
  await q(`delete from public.notification_outbox`);
  await q(`insert into public.notification_outbox (business_id, order_id, channel, recipient, template, payload)
           select business_id, id, 'sms', '01711900036', 'from_the_future', jsonb_build_object('order_no', 1, 'token', 't') from public.orders limit 1`);
  sum = await dispatch.dispatchNotifications(ddeps(), 20);
  eq([sum.sent, sum.failed, (await outbox())[0].last_error], [0, 1, 'Unknown message template: from_the_future'], 'messages: an unknown template is never sent');

  // Several runs at once never double-send
  await q(`delete from public.notification_outbox`);
  await cool();
  for (let i = 0; i < 6; i++) await place(shop, 'takeaway', cart, { customer_name: 'Edge', customer_phone: `0171190005${i}` });
  smsLog.length = 0;
  const runs = await Promise.all([1, 2, 3].map(() => dispatch.dispatchNotifications(ddeps(), 2)));
  const total = runs.reduce((n, r) => n + r.sent, 0);
  eq([total, smsLog.length, new Set(smsLog.map((x) => x.get('number'))).size], [6, 6, 6], 'messages: overlapping runs send each message exactly once');
  const rest = await dispatch.dispatchNotifications(ddeps(), 20);
  eq(rest.claimed, 0, 'messages: nothing left behind');
  const limit = dispatch.dispatchDepsFromEnv(pgDb, providers, env({ APP_BASE_URL: 'https://a.example', SMS_API_URL: 'https://sms.example/api', RESEND_API_KEY: 'k', EMAIL_FROM: 'x@y.z' }));
  ok(limit.sms !== null && limit.email !== null && limit.appBaseUrl === 'https://a.example', 'messages: settings are read from the environment');
  ok((await throwsAsync(() => dispatch.dispatchNotifications({ ...ddeps(), db: { ...pgDb, rpc: async () => ({ data: null, error: { message: 'queue down' } }) } }))).includes('queue down'), 'messages: a broken queue is reported, not hidden');

  async function throwsAsync(fn) {
    try { await fn(); return ''; } catch (e) { return String(e.message); }
  }

  // The later phases send their own messages through the same dispatcher.
  return { ddeps, smsLog, mailLog, outbox, providers, setSmsMode: (m) => { smsMode = m; } };
}
