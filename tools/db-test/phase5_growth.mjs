// Phase 5, slice C database tests: customer segments, RFM groups and automated campaigns.
// Called from run.mjs after Phase 4 (P5_ONLY=growth runs only the Phase 1 to 4 migrations and this one).
// Builds its own business, customers and orders, so counts do not depend on other modules.

export async function run(ctx, f) {
  const { ok, throws, section, q, one, val, asUser, asAnon, B, bizB } = ctx;
  const sortKeys = (x) => Array.isArray(x) ? x.map(sortKeys)
    : x && typeof x === 'object' ? Object.fromEntries(Object.keys(x).sort().map((k) => [k, sortKeys(x[k])])) : x;
  const eq = (actual, expected, name) => ctx.eq(sortKeys(actual), sortKeys(expected), name);
  const { asService } = f;

  const J = (x) => JSON.stringify(x);
  const as = (uid, sql, params = []) => asUser(uid, () => val(sql, params));
  const anon = (sql, params = []) => asAnon(() => val(sql, params));
  const svc = (sql, params = []) => asService(() => val(sql, params));
  const mkUser = async (email) => (await one(`insert into auth.users (email) values ($1) returning id`, [email])).id;

  // =========================================================================
  section('Phase 5 growth: helpers');
  const nb = (m, d, t) => val(`select public._next_birthday($1, $2, $3::date)::text`, [m, d, t]);
  eq(await nb(12, 11, '2026-12-11'), '2026-12-11', 'birthday today is today');
  eq(await nb(12, 5, '2026-12-11'), '2027-12-05', 'a birthday that passed comes next year');
  eq(await nb(3, 1, '2026-12-31'), '2027-03-01', 'next birthday crosses the new year');
  eq(await nb(2, 29, '2027-01-10'), '2027-02-28', 'a 29 February birthday is 28 February in a normal year');
  eq(await nb(2, 29, '2028-01-10'), '2028-02-29', 'and 29 February in a leap year');
  eq(await val(`select public._mask_phone('01711000003')`), '01*******03', 'phone numbers are masked');
  eq(await val(`select public._campaign_render('Hi {name} at {restaurant} use {code} {link}', 'Rina', 'Cafe', 'GO10', 'en')`),
    'Hi Rina at Cafe use GO10 {link}', 'placeholders are filled and the link is left for the sender');
  eq(await val(`select public._campaign_render('Hi {name}', null, 'Cafe', null, 'en')`), 'Hi there', 'a missing name reads naturally in English');
  eq(await val(`select public._campaign_render('Hi {name}', '  ', 'Cafe', null, 'bn')`), 'Hi বন্ধু', 'and in Bangla');
  await throws(() => q(`select public._campaign_text_check('Hello {nmae}')`), 'a misspelled placeholder is refused', 'not a known placeholder');
  await q(`select public._campaign_text_check('Hello {name} {restaurant} {code} {link}')`);
  ok(true, 'all four placeholders are accepted');

  const clean = (r) => val(`select public._segment_rules_clean($1::jsonb)`, [J(r)]);
  eq(await clean({ min_orders: 2, never_ordered: null, branch_ids: [] }), { min_orders: 2 }, 'rules: empty values are dropped');
  await throws(() => clean({ min_ordres: 2 }), 'rules: an unknown key is refused', 'Unknown segment rule');
  await throws(() => clean({ min_orders: '2' }), 'rules: a number given as text is refused', 'must be a number');
  await throws(() => clean({ min_orders: 1.5 }), 'rules: orders must be whole', 'whole number');
  await throws(() => clean({ min_orders: -1 }), 'rules: a negative number is refused', 'between');
  await throws(() => clean({ min_orders: 5, max_orders: 2 }), 'rules: least orders above most orders is refused', 'least orders');
  await throws(() => clean({ min_spend: 900, max_spend: 100 }), 'rules: least spend above most spend is refused', 'least spend');
  await throws(() => clean({ min_rating: 5, max_rating: 2 }), 'rules: lowest rating above highest is refused', 'lowest rating');
  await throws(() => clean({ birthday_month: 13 }), 'rules: month 13 is refused', 'between');
  await throws(() => clean({ never_ordered: 'yes' }), 'rules: a flag must be true or false', 'true or false');
  await throws(() => clean({ branch_ids: ['nope'] }), 'rules: a bad id is refused', 'not valid');
  await throws(() => clean({ order_types: ['pickup'] }), 'rules: an unknown order type is refused', 'order_types');
  await throws(() => val(`select public._segment_rules_clean('[1]'::jsonb)`), 'rules: must be an object', 'must be an object');
  eq(await clean({ order_types: ['takeaway'], max_rating: 3 }), { order_types: ['takeaway'], max_rating: 3 }, 'rules: good rules pass through');

  // =========================================================================
  section('Phase 5 growth: fixtures');
  const P = await mkUser('p5g-owner@example.com');
  const bizP = await asUser(P, async () =>
    (await one(`insert into public.businesses (owner_id, slug, name_en, name_bn, timezone)
                values ($1, 'p5g-cafe', 'P5G Cafe', 'পি৫জি ক্যাফে', 'Asia/Dhaka') returning id`, [P])).id);
  const brP = await asUser(P, async () =>
    (await one(`insert into public.branches (business_id, slug, name_en) values ($1, 'p5g-main', 'P5G Main') returning id`, [bizP])).id);
  const brP2 = await asUser(P, async () =>
    (await one(`insert into public.branches (business_id, slug, name_en) values ($1, 'p5g-second', 'P5G Second') returning id`, [bizP])).id);

  const M = await mkUser('p5g-manager@example.com');
  await q(`insert into public.business_members (business_id, user_id, role) values ($1, $2, 'manager')`, [bizP, M]);
  const W = await mkUser('p5g-waiter@example.com');
  await q(`insert into public.business_members (business_id, user_id, role) values ($1, $2, 'waiter')`, [bizP, W]);
  const D = await mkUser('p5g-gone@example.com');
  await q(`insert into public.business_members (business_id, user_id, role, is_active) values ($1, $2, 'manager', false)`, [bizP, D]);
  const X = await mkUser('p5g-nocontact@example.com');   // discount.approve, but may not see phone numbers
  await q(`insert into public.staff_roles (business_id, name, base_role, permissions) values ($1, 'P5G Marketer', 'waiter', '{discount.approve}')`, [bizP]);
  await q(`insert into public.business_members (business_id, user_id, role, custom_role_id)
           values ($1, $2, 'waiter', (select id from public.staff_roles where name = 'P5G Marketer'))`, [bizP, X]);

  const today = await val(`select public._biz_today($1)::text`, [bizP]);
  let phoneNo = 0;
  const mkCust = async (name, o = {}) => {
    phoneNo += 1;
    return val(`insert into public.customers (business_id, phone, name, email, language, marketing_consent, verified_at, birth_month, birth_day, loyalty_balance, loyalty_lifetime)
                values ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11) returning id`,
      [bizP, `0171100${String(phoneNo).padStart(4, '0')}`, name, o.email ?? null, o.lang ?? 'bn', o.consent ?? true,
       o.verified === false ? null : new Date().toISOString(), o.bm ?? null, o.bd ?? null, o.points ?? 0, o.lifetime ?? 0]);
  };
  let orderNo = 700000;
  const mkOrder = (cust, daysAgo, total = 500, o = {}) => {
    orderNo += 1;
    return val(`insert into public.orders (business_id, branch_id, order_no, order_type, status, customer_id, subtotal, total, placed_at, completed_at, promotion_id)
                values ($1, $2, $3, $4, 'completed', $5, $6, $6,
                        case when $8::boolean then now() else now() - make_interval(days => $7::int) - interval '1 hour' end,
                        case when $8::boolean then now() else now() - make_interval(days => $7::int) end, $9) returning id`,
      [bizP, o.branch ?? brP, orderNo, o.type ?? 'dine_in', cust, total, daysAgo, o.fresh ?? false, o.promo ?? null]);
  };

  const ayesha = await mkCust('Ayesha', { email: 'ayesha@example.com', lang: 'en' });
  await mkOrder(ayesha, 5, 500);
  const bashir = await mkCust('Bashir');
  for (const d of [70, 100, 120]) await mkOrder(bashir, d, 300);
  const chitra = await mkCust('Chitra', { email: 'chitra@example.com', points: 300, lifetime: 1200 });
  for (const d of [10, 20, 30, 40, 50, 60]) await mkOrder(chitra, d, 1000);
  const dipu = await mkCust('Dipu', { consent: false });
  await mkOrder(dipu, 200, 200);
  const eva = await mkCust('Eva', { lang: 'en' });
  await q(`update public.customers set birth_month = extract(month from public._biz_today($2) + 3)::int,
                  birth_day = extract(day from public._biz_today($2) + 3)::int where id = $1`, [eva, bizP]);
  const farid = await mkCust('Farid', { verified: false, bm: Number(today.slice(5, 7)), bd: Number(today.slice(8, 10)) });
  const gita = await mkCust('Gita', { email: 'gita@example.com', lang: 'en', lifetime: 150 });
  await mkOrder(gita, 25, 400, { type: 'takeaway' });
  await mkOrder(gita, 5, 400, { type: 'takeaway' });
  await q(`insert into public.feedback (business_id, customer_id, kind, rating, status) values ($1, $2, 'review', 2, 'published')`, [bizP, gita]);
  const hira = await mkCust('Hira', { verified: false });
  await mkOrder(hira, 150, 100, { branch: brP2 });
  await mkOrder(hira, 160, 100, { branch: brP2 });
  // Orders that do not count: cancelled, and another business.
  orderNo += 1;
  await q(`insert into public.orders (business_id, branch_id, order_no, order_type, status, customer_id, subtotal, total, placed_at)
           values ($1, $2, $3, 'dine_in', 'cancelled', $4, 9000, 9000, now() - interval '2 days')`, [bizP, brP, orderNo, eva]);
  const gold = await val(`insert into public.loyalty_tiers (business_id, name_en, min_points) values ($1, 'Gold', 1000) returning id`, [bizP]);
  const silver = await val(`insert into public.loyalty_tiers (business_id, name_en, min_points) values ($1, 'Silver', 100) returning id`, [bizP]);
  ok(!!gold && !!silver && !!ayesha && !!farid, 'fixtures: customers, orders and tiers are in place');

  const members = async (uid, rules, preset = null) =>
    (await as(uid, `select public.get_segment_members($1, $2::jsonb, $3, 200, 0)`, [bizP, J(rules), preset])).members.map((m) => m.name).sort();

  // =========================================================================
  section('Phase 5 growth: presets');
  eq(await members(M, {}, 'new'), ['Ayesha', 'Gita'], 'preset new: first order within 30 days');
  eq(await members(M, {}, 'returning'), ['Bashir', 'Chitra', 'Gita', 'Hira'], 'preset returning: two or more orders');
  eq(await members(M, {}, 'loyal'), ['Chitra'], 'preset loyal: five orders and a recent one');
  eq(await members(M, {}, 'at_risk'), ['Bashir'], 'preset at risk: three orders, last 45 to 90 days ago');
  eq(await members(M, {}, 'lapsed'), ['Dipu', 'Hira'], 'preset lapsed: last order over 90 days ago');
  eq(await members(M, {}, 'never_ordered'), ['Eva'], 'preset never ordered: has an account and no order (a cancelled order does not count)');
  eq(await members(M, {}, 'detractors'), ['Gita'], 'preset detractors: average rating 3 or less');
  eq(await members(M, {}, 'big_spenders'), ['Chitra'], 'preset big spenders: the top tenth by spend');
  const bm = await members(M, {}, 'birthday_month');
  ok(bm.includes('Farid') && !bm.includes('Ayesha'), 'preset birthday month: this month only');
  eq(await val(`select public._preset_rules($1, 'nonsense')`, [bizP]), null, 'an unknown preset has no rules');
  await throws(() => members(M, {}, 'nonsense'), 'an unknown group is refused', 'Unknown customer group');

  section('Phase 5 growth: RFM groups');
  eq(await members(M, {}, 'rfm_champions'), ['Chitra'], 'rfm champions');
  eq(await members(M, {}, 'rfm_loyal'), [], 'rfm loyal is empty here');
  eq(await members(M, {}, 'rfm_new'), ['Ayesha'], 'rfm new: one recent order');
  eq(await members(M, {}, 'rfm_potential_loyalists'), ['Gita'], 'rfm potential loyalists');
  eq(await members(M, {}, 'rfm_at_risk'), ['Bashir'], 'rfm at risk: used to order often, quiet now');
  eq(await members(M, {}, 'rfm_hibernating'), ['Hira'], 'rfm hibernating');
  eq(await members(M, {}, 'rfm_lost'), ['Dipu'], 'rfm lost: one order long ago');
  const rfmAll = await q(`select grp, count(*)::int as n from public._rfm_groups($1) group by grp order by grp`, [bizP]);
  eq(rfmAll.reduce((s, r) => s + r.n, 0), 6, 'every customer with a completed order is in exactly one group');
  await throws(() => members(M, {}, 'rfm_nonsense'), 'an unknown RFM group is refused', 'Unknown customer group');

  section('Phase 5 growth: rules');
  eq(await members(M, { min_orders: 2, max_spend: 1000 }), ['Bashir', 'Gita', 'Hira'], 'orders and spend together');
  eq(await members(M, { order_types: ['takeaway'] }), ['Gita'], 'order type');
  eq(await members(M, { branch_ids: [brP2] }), ['Hira'], 'branch');
  eq(await members(M, { tier_ids: [gold] }), ['Chitra'], 'tier gold');
  eq(await members(M, { tier_ids: [silver] }), ['Gita'], 'a customer has only the highest tier they reached');
  eq(await members(M, { min_points: 300 }), ['Chitra'], 'points balance');
  eq(await members(M, { max_rating: 3 }), ['Gita'], 'rating at most');
  eq(await members(M, { min_rating: 4 }), [], 'rating at least, nobody');
  eq(await members(M, { never_ordered: true, has_account: true }), ['Eva'], 'never ordered with an account');
  eq(await members(M, { never_ordered: false }), ['Ayesha', 'Bashir', 'Chitra', 'Dipu', 'Gita', 'Hira'], 'has ordered');
  eq(await members(M, { consented_only: true, never_ordered: false }), ['Ayesha', 'Bashir', 'Chitra', 'Gita', 'Hira'], 'consent only');
  eq(await members(M, { last_order_within_days: 30 }), ['Ayesha', 'Chitra', 'Gita'], 'last order within 30 days');
  eq(await members(M, { last_order_before_days: 90 }), ['Dipu', 'Hira'], 'last order before 90 days');
  eq(await members(M, { first_order_within_days: 7 }), ['Ayesha'], 'first order within 7 days');
  eq(await members(M, { birthday_in_days: 0 }), ['Farid'], 'birthday today');
  eq(await members(M, { birthday_in_days: 3 }), ['Eva', 'Farid'], 'birthday within 3 days');
  eq(await members(M, { last_order_within_days: 30 }, 'returning'), ['Chitra', 'Gita'], 'a group plus extra rules are ANDed');
  eq(await members(M, { max_orders: 0 }), ['Eva', 'Farid'], 'no orders at all');

  // =========================================================================
  section('Phase 5 growth: segments (staff)');
  const saveSeg = (uid, o) => as(uid,
    `select public.save_segment(p_business_id => $1, p_name => $2, p_rules => $3::jsonb, p_description => $4, p_preset_key => $5, p_segment_id => $6, p_is_active => $7)`,
    [o.biz ?? bizP, o.name, J(o.rules ?? {}), o.description ?? null, o.preset ?? null, o.id ?? null, o.active ?? true]);
  const segLoyal = await saveSeg(M, { name: 'Regulars', rules: { min_orders: 3 }, description: 'Three orders or more' });
  eq([segLoyal.name, segLoyal.rules], ['Regulars', { min_orders: 3 }], 'a manager saves a segment');
  const segPreset = await saveSeg(P, { name: 'Gone quiet', preset: 'at_risk' });
  eq(segPreset.preset_key, 'at_risk', 'the owner saves a segment from a group');
  await throws(() => saveSeg(M, { name: 'regulars', rules: { min_orders: 1 } }), 'segment names are unique ignoring case', 'already exists');
  await throws(() => saveSeg(M, { name: '  ', rules: { min_orders: 1 } }), 'a segment needs a name', 'name');
  await throws(() => saveSeg(M, { name: 'Empty', rules: {} }), 'a segment needs a rule or a group', 'at least one rule');
  await throws(() => saveSeg(M, { name: 'Odd', preset: 'whatever' }), 'a segment group must exist', 'Unknown customer group');
  await throws(() => saveSeg(M, { name: 'Typo', rules: { min_ordres: 1 } }), 'a segment with an unknown rule is refused', 'Unknown segment rule');
  await throws(() => saveSeg(W, { name: 'Waiter', rules: { min_orders: 1 } }), 'a waiter cannot save segments', 'permission');
  await throws(() => saveSeg(D, { name: 'Gone', rules: { min_orders: 1 } }), 'a deactivated manager cannot save segments', 'permission');
  await throws(() => saveSeg(B, { biz: bizP, name: 'Spy', rules: { min_orders: 1 } }), 'another business cannot save segments here', 'permission');
  await throws(() => asAnon(() => q(`select public.save_segment($1, 'x', '{"min_orders":1}'::jsonb)`, [bizP])), 'a visitor cannot call save_segment', 'permission denied');
  const segRenamed = await saveSeg(M, { id: segLoyal.id, name: 'Regulars plus', rules: { min_orders: 4 } });
  eq([segRenamed.id === segLoyal.id, segRenamed.rules], [true, { min_orders: 4 }], 'a segment can be edited');
  await throws(() => saveSeg(B, { biz: bizB, id: segLoyal.id, name: 'Steal', rules: { min_orders: 1 } }), 'a segment of another business cannot be edited by id', 'not found');

  const list = await as(M, `select public.list_segments($1)`, [bizP]);
  eq(list.segments.map((s) => s.name), ['Gone quiet', 'Regulars plus'], 'segments are listed by name');
  const quiet = list.segments.find((s) => s.name === 'Gone quiet');
  eq([quiet.members, quiet.consented, quiet.campaigns], [1, 1, 0], 'a listed segment shows its size and consent count');
  eq((await as(W, `select public.list_segments($1)`, [bizP])).error, 'not_allowed', 'a waiter cannot list segments');
  eq((await as(B, `select public.list_segments($1)`, [bizP])).error, 'not_allowed', 'another business cannot list segments');
  await throws(() => anon(`select public.list_segments($1)`, [bizP]), 'a visitor cannot list segments', 'permission denied');

  const ov = await as(M, `select public.get_segment_overview($1)`, [bizP]);
  eq([ov.total, ov.consented, ov.with_orders], [8, 7, 6], 'overview: totals');
  eq(ov.presets.find((p) => p.key === 'new'), { key: 'new', count: 2, consented: 2 }, 'overview: a preset with its consent count');
  eq(ov.presets.find((p) => p.key === 'lapsed'), { key: 'lapsed', count: 2, consented: 1 }, 'overview: a group with a customer who did not consent');
  eq(ov.rfm.map((r) => r.key), ['champions', 'loyal', 'potential_loyalists', 'new', 'at_risk', 'hibernating', 'lost'], 'overview: all RFM groups');
  eq((await as(W, `select public.get_segment_overview($1)`, [bizP])).error, 'not_allowed', 'overview: a waiter is refused');

  const pv = await as(M, `select public.preview_segment($1, '{}'::jsonb, 'lapsed')`, [bizP]);
  eq([pv.count, pv.consented, pv.not_consented, pv.average_orders, pv.average_spend], [2, 1, 1, 1.5, 200], 'preview: counts and averages');
  ok(pv.sample.length === 2 && pv.sample.some((s) => s.name === 'Hira' && /^01711000\d{3}$/.test(s.phone)), 'preview: a manager sees full phone numbers');
  const pvX = await as(X, `select public.preview_segment($1, '{}'::jsonb, 'lapsed')`, [bizP]);
  ok(pvX.sample.every((s) => /^01\*+\d\d$/.test(s.phone)), 'preview: without the contact permission numbers are masked');
  const memX = await as(X, `select public.get_segment_members($1, '{}'::jsonb, 'lapsed', 50, 0)`, [bizP]);
  ok(memX.members.every((m) => m.phone.includes('*')) && memX.total === 2, 'members: masked without the contact permission');
  const page = await as(M, `select public.get_segment_members($1, '{}'::jsonb, 'returning', 2, 2)`, [bizP]);
  eq([page.total, page.members.length], [4, 2], 'members: paging');
  eq((await as(W, `select public.preview_segment($1, '{}'::jsonb, 'new')`, [bizP])).error, 'not_allowed', 'preview: a waiter is refused');
  eq((await as(B, `select public.get_segment_members($1, '{}'::jsonb, 'new')`, [bizP])).error, 'not_allowed', 'members: another business is refused');

  // =========================================================================
  section('Phase 5 growth: campaign rules');
  const promo = await val(`insert into public.promotions (business_id, name_en, code, kind, value) values ($1, 'Welcome back', 'WELCOME10', 'percent', 10) returning id`, [bizP]);
  const promoOther = await val(`insert into public.promotions (business_id, name_en, code, kind, value) values ($1, 'Other', 'OTHER10', 'percent', 10) returning id`, [bizB]);
  const segOther = await as(B, `select public.save_segment($1, 'Other segment', '{"min_orders":1}'::jsonb)`, [bizB]);
  const camp = (uid, o) => as(uid, `select public.save_campaign(
      p_business_id => $1, p_name => $2, p_kind => $3, p_channel => $4, p_automation => $5, p_trigger_value => $6,
      p_segment_id => $7, p_preset_key => $8, p_subject_en => $9, p_subject_bn => $10, p_body_en => $11, p_body_bn => $12,
      p_promo_id => $13, p_send_at => $14, p_cooldown_days => $15, p_per_run_limit => $16, p_quiet_from => $17, p_quiet_to => $18, p_campaign_id => $19)`,
    [o.biz ?? bizP, o.name ?? 'Campaign', o.kind ?? 'one_time', o.channel ?? 'sms', o.automation ?? null, o.trigger ?? null,
     o.segment ?? null, o.preset === undefined ? (o.segment || o.kind === 'automation' ? null : 'returning') : o.preset,
     o.subject_en ?? null, o.subject_bn ?? null,
     'body_en' in o ? o.body_en : 'Hello {name}, from {restaurant}. {link}', 'body_bn' in o ? o.body_bn : 'হ্যালো {name}, {restaurant} থেকে। {link}',
     o.promo ?? null, o.send_at ?? null, o.cooldown ?? 0, o.limit ?? 500, o.qf ?? 0, o.qt ?? 0, o.id ?? null]);
  const status = (uid, id, s) => as(uid, `select public.set_campaign_status($1, $2)`, [id, s]);

  await throws(() => camp(M, { body_en: null, body_bn: null }), 'a campaign needs a message', 'Write the message');
  await throws(() => camp(M, { body_en: 'Hi {nmae}', body_bn: null }), 'a campaign refuses an unknown placeholder', 'not a known placeholder');
  await throws(() => camp(M, { body_en: 'Use {code} now', body_bn: null }), 'a campaign with {code} needs an offer', 'Choose an offer');
  await throws(() => camp(M, { channel: 'email' }), 'an email needs a subject', 'needs a subject');
  await throws(() => camp(M, { channel: 'push' }), 'the channel must be SMS or email', 'SMS or email');
  await throws(() => camp(M, { kind: 'weekly' }), 'the kind must be known', 'one-time or automation');
  await throws(() => camp(M, { preset: null }), 'a one-time campaign needs an audience', 'who receives');
  await throws(() => camp(M, { preset: 'returning', segment: segPreset.id }), 'a segment and a group together are refused', 'not both');
  await throws(() => camp(M, { kind: 'automation' }), 'an automation needs its type', 'Choose which automation');
  await throws(() => camp(M, { kind: 'automation', automation: 'welcome' }), 'an automation needs a time', 'when the automation sends');
  await throws(() => camp(M, { kind: 'automation', automation: 'win_back', trigger: 0 }), 'win back needs at least a day', 'at least 1 day');
  await throws(() => camp(M, { kind: 'one_time', automation: 'welcome' }), 'a one-time campaign has no automation type', 'no automation');
  await throws(() => camp(M, { segment: segOther.id, preset: null }), 'a segment of another business is refused', 'not found');
  await throws(() => camp(M, { promo: promoOther, body_en: 'Hi {code}', body_bn: null }), 'an offer of another business is refused', 'offer was not found');
  await throws(() => camp(M, { cooldown: 400 }), 'cooldown is limited', 'Cooldown');
  await throws(() => camp(M, { limit: 0 }), 'messages per run is limited', 'Messages per run');
  await throws(() => camp(M, { qf: 25 }), 'quiet hours are limited', 'Quiet hours');
  await throws(() => camp(W, {}), 'a waiter cannot save campaigns', 'permission');
  await throws(() => camp(B, { biz: bizP }), 'another business cannot save campaigns here', 'permission');
  await throws(() => asAnon(() => q(`select public.list_campaigns($1)`, [bizP])), 'a visitor cannot list campaigns', 'permission denied');

  const c1 = await camp(M, { name: 'Welcome back offer', preset: 'returning', promo,
    body_en: 'Hi {name}, enjoy 10% at {restaurant}. Code {code}. {link}', body_bn: 'হ্যালো {name}, {restaurant}-এ ১০% ছাড়। কোড {code}। {link}', cooldown: 14 });
  eq([c1.status, c1.kind, c1.promo_code, c1.preset_key], ['draft', 'one_time', 'WELCOME10', 'returning'], 'a one-time campaign starts as a draft');

  const pc = await as(M, `select public.preview_campaign($1)`, [c1.id]);
  eq([pc.members, pc.consented, pc.eligible_now, pc.due_now, pc.in_cooldown], [4, 4, 4, 4, 0], 'campaign preview: audience');
  ok(pc.example_en.body.includes('P5G Cafe') && pc.example_en.body.includes('WELCOME10') && pc.example_en.body.includes('{link}'), 'campaign preview: English example');
  ok(pc.example_bn.body.includes('পি৫জি ক্যাফে') && pc.example_bn.body.includes('WELCOME10'), 'campaign preview: Bangla example');
  eq((await as(W, `select public.preview_campaign($1)`, [c1.id])).error, 'not_allowed', 'campaign preview: a waiter is refused');

  // Lifecycle of a one-time campaign
  await throws(() => status(M, c1.id, 'paused'), 'a one-time campaign cannot be paused', 'cannot go from');
  await throws(() => status(M, c1.id, 'active'), 'a one-time campaign is never active', 'cannot go from');
  await throws(() => status(W, c1.id, 'launch'), 'a waiter cannot launch', 'permission');
  await throws(() => as(M, `select public.delete_campaign($1)`, [promo]), 'deleting something that is not a campaign fails', 'not found');
  eq((await status(M, c1.id, 'launch')).status, 'scheduled', 'launching a one-time campaign schedules it');
  const edited = await camp(M, { id: c1.id, name: 'Welcome back offer', preset: 'returning', promo, body_en: 'Hi {name}, code {code}', body_bn: null, cooldown: 14 });
  eq(edited.status, 'draft', 'editing a scheduled campaign sends it back to draft');
  await throws(() => as(M, `select public.run_campaign_now($1)`, [c1.id]), 'a draft cannot be sent now', 'scheduled one-time');
  await camp(M, { id: c1.id, name: 'Welcome back offer', preset: 'returning', promo, cooldown: 14,
    body_en: 'Hi {name}, enjoy 10% at {restaurant}. Code {code}. {link}', body_bn: 'হ্যালো {name}, {restaurant}-এ ১০% ছাড়। কোড {code}। {link}' });
  const drop = await camp(M, { name: 'Throwaway', preset: 'new' });
  eq((await as(M, `select public.delete_campaign($1)`, [drop.id])).deleted, true, 'a draft can be deleted');
  const dropB = await camp(M, { name: 'Cancelled one', preset: 'new' });
  eq((await status(M, dropB.id, 'cancelled')).status, 'cancelled', 'a draft can be cancelled');
  await throws(() => status(M, dropB.id, 'launch'), 'a cancelled campaign cannot be launched', 'cannot go from');
  await throws(() => camp(M, { id: dropB.id, name: 'Cancelled one', preset: 'new' }), 'a cancelled campaign cannot be edited', 'Pause or reopen');

  // Sending: preferred language, consent, one message per cause
  eq((await status(M, c1.id, 'launch')).status, 'scheduled', 'launched again');
  await throws(() => as(B, `select public.run_campaign_now($1)`, [c1.id]), 'another business cannot send it', 'permission');
  const sent1 = await as(M, `select public.run_campaign_now($1)`, [c1.id]);
  eq(sent1.queued, 4, 'sending: four customers get a message');
  const cmsg = await q(`select cu.name, m.channel, m.recipient, m.locale, m.status, m.trigger_key, o.template, o.payload, o.status as outbox_status, o.campaign_message_id = m.id as linked
                          from public.campaign_messages m join public.customers cu on cu.id = m.customer_id
                          join public.notification_outbox o on o.id = m.outbox_id where m.campaign_id = $1 order by cu.name`, [c1.id]);
  eq(cmsg.map((m) => [m.name, m.locale]), [['Bashir', 'bn'], ['Chitra', 'bn'], ['Gita', 'en'], ['Hira', 'bn']], 'sending: the customer language is used');
  ok(cmsg.every((m) => m.template === 'campaign' && m.status === 'queued' && m.outbox_status === 'pending' && m.linked && m.trigger_key === 'once'), 'sending: each message is queued in the outbox and linked');
  ok(cmsg.every((m) => /^01711000\d{3}$/.test(m.recipient) && m.channel === 'sms'), 'sending: SMS goes to the phone number');
  const gitaMsg = cmsg.find((m) => m.name === 'Gita');
  ok(gitaMsg.payload.body.startsWith('Hi Gita, enjoy 10% at P5G Cafe. Code WELCOME10. {link}') && gitaMsg.payload.slug === 'p5g-cafe', 'sending: the text is filled in and the link is left for the sender');
  ok(cmsg.find((m) => m.name === 'Bashir').payload.body.includes('Bashir') && !cmsg.some((m) => m.payload.body.includes('{name}')), 'sending: no placeholder is left unfilled');
  eq((await as(M, `select public.get_campaign($1)`, [c1.id])).status, 'completed', 'sending: the campaign is completed when nobody is left');
  const again = await svc(`select public.run_due_campaigns()`);
  ok(!again.campaigns.some((c) => c.campaign_id === c1.id), 'sending: a finished campaign is not run again');
  eq(await val(`select count(*)::int from public.campaign_messages where campaign_id = $1`, [c1.id]), 4, 'sending: nobody is messaged twice');

  // The dispatcher result is copied back
  const ob = await q(`select o.id, cu.name from public.notification_outbox o join public.campaign_messages m on m.id = o.campaign_message_id
                       join public.customers cu on cu.id = m.customer_id where m.campaign_id = $1`, [c1.id]);
  for (const r of ob) {
    if (r.name === 'Hira') await q(`update public.notification_outbox set status = 'failed', last_error = 'Number unreachable' where id = $1`, [r.id]);
    else await q(`update public.notification_outbox set status = 'sent' where id = $1`, [r.id]);
  }
  const after = await q(`select cu.name, m.status, m.error, m.sent_at is not null as has_sent from public.campaign_messages m join public.customers cu on cu.id = m.customer_id where m.campaign_id = $1 order by cu.name`, [c1.id]);
  eq(after.map((m) => [m.name, m.status]), [['Bashir', 'sent'], ['Chitra', 'sent'], ['Gita', 'sent'], ['Hira', 'failed']], 'result: sent and failed are copied from the outbox');
  eq([after[3].error, after[0].has_sent, after[3].has_sent], ['Number unreachable', true, false], 'result: the error and the sent time');

  // Consent, cooldown, email and quiet hours
  const segReturning = await saveSeg(M, { name: 'Returning guests', preset: 'returning' });
  const c2 = await camp(M, { name: 'Returning with cooldown', segment: segReturning.id, cooldown: 14 });
  const pc2 = await as(M, `select public.preview_campaign($1)`, [c2.id]);
  eq([pc2.members, pc2.consented, pc2.in_cooldown, pc2.eligible_now], [4, 4, 3, 1], 'cooldown: guests messaged recently are left out, a failed message does not block a retry');
  await status(M, c2.id, 'launch');
  eq((await as(M, `select public.run_campaign_now($1)`, [c2.id])).queued, 1, 'cooldown: only the guest who has not been reached is messaged');
  eq(await val(`select cu.name from public.campaign_messages m join public.customers cu on cu.id = m.customer_id where m.campaign_id = $1`, [c2.id]), 'Hira', 'cooldown: that guest is Hira');
  eq((await as(M, `select public.get_campaign($1)`, [c2.id])).status, 'completed', 'cooldown: nothing left, so completed');
  await throws(() => as(M, `select public.delete_segment($1)`, [segReturning.id]), 'a segment used by a campaign cannot be deleted', 'used by a campaign');
  const segLapsed = await saveSeg(M, { name: 'Lapsed guests', preset: 'lapsed' });
  const c3 = await camp(M, { name: 'Lapsed no cooldown', segment: segLapsed.id, cooldown: 0 });
  const pc3 = await as(M, `select public.preview_campaign($1)`, [c3.id]);
  eq([pc3.members, pc3.consented, pc3.not_consented, pc3.eligible_now], [2, 1, 1, 1], 'consent: a guest who did not agree is not eligible');
  await status(M, c3.id, 'launch');
  eq((await as(M, `select public.run_campaign_now($1)`, [c3.id])).queued, 1, 'consent: only the guest who agreed is messaged');
  eq(await val(`select cu.name from public.campaign_messages m join public.customers cu on cu.id = m.customer_id where m.campaign_id = $1`, [c3.id]), 'Hira', 'consent: that guest is Hira, not Dipu');

  const ce = await camp(M, { name: 'Email to newcomers', channel: 'email', preset: 'new', subject_en: 'A welcome from {restaurant}', cooldown: 0 });
  const pce = await as(M, `select public.preview_campaign($1)`, [ce.id]);
  eq([pce.members, pce.no_email, pce.eligible_now], [2, 0, 2], 'email: both newcomers have an email address');
  await status(M, ce.id, 'launch');
  eq((await as(M, `select public.run_campaign_now($1)`, [ce.id])).queued, 2, 'email: two messages');
  const em = await q(`select o.recipient, o.channel, o.payload->>'subject' as subject from public.campaign_messages m join public.notification_outbox o on o.id = m.outbox_id where m.campaign_id = $1 order by o.recipient`, [ce.id]);
  eq(em.map((e) => [e.recipient, e.channel]), [['ayesha@example.com', 'email'], ['gita@example.com', 'email']], 'email: goes to the address');
  ok(em.every((e) => e.subject.includes('P5G Cafe')), 'email: the subject is filled in');
  const ceNo = await camp(M, { name: 'Email to guests without address', channel: 'email', preset: 'returning', subject_en: 'Hello', cooldown: 0 });
  const pceNo = await as(M, `select public.preview_campaign($1)`, [ceNo.id]);
  eq([pceNo.members, pceNo.no_email, pceNo.eligible_now], [4, 2, 2], 'email: guests without an address are left out');

  const qh = await val(`select extract(hour from (now() at time zone 'Asia/Dhaka'))::int`);
  const cq = await camp(M, { name: 'Quiet hours', preset: 'new', cooldown: 0, qf: (qh + 23) % 24, qt: (qh + 2) % 24 });
  await status(M, cq.id, 'launch');
  const rq = await as(M, `select public.run_campaign_now($1)`, [cq.id]);
  eq([rq.queued, rq.note], [0, 'quiet_hours'], 'quiet hours: nothing is sent');
  const cqAfter = await as(M, `select public.get_campaign($1)`, [cq.id]);
  eq([cqAfter.status, cqAfter.last_note], ['scheduled', 'Waiting for quiet hours to end'], 'quiet hours: the campaign waits and says why');
  await q(`update public.campaigns set quiet_from = 0, quiet_to = 0 where id = $1`, [cq.id]);
  eq((await as(M, `select public.run_campaign_now($1)`, [cq.id])).queued, 2, 'quiet hours: it sends when they end');

  // The offer is switched off before sending
  const cp = await camp(M, { name: 'Offer off', preset: 'loyal', promo, body_en: 'Code {code}', body_bn: null, cooldown: 0 });
  await status(M, cp.id, 'launch');
  await q(`update public.promotions set is_active = false where id = $1`, [promo]);
  const rp = await as(M, `select public.run_campaign_now($1)`, [cp.id]);
  eq([rp.queued, rp.note], [0, 'promo_inactive'], 'offer off: nothing is sent');
  eq((await as(M, `select public.get_campaign($1)`, [cp.id])).status, 'scheduled', 'offer off: the campaign stays scheduled');
  const draftOff = await camp(M, { name: 'Offer off draft', preset: 'loyal', promo, body_en: 'Code {code}', body_bn: null });
  await throws(() => status(M, draftOff.id, 'launch'), 'a campaign cannot launch with its offer off', 'turned off');
  await q(`update public.promotions set is_active = true where id = $1`, [promo]);
  eq((await as(M, `select public.run_campaign_now($1)`, [cp.id])).queued, 1, 'offer on again: it is sent');

  // Limit per run, and a date in the future
  const cl = await camp(M, { name: 'Two at a time', preset: 'returning', cooldown: 0, limit: 2 });
  await status(M, cl.id, 'launch');
  eq((await as(M, `select public.run_campaign_now($1)`, [cl.id])).queued, 2, 'limit: the first run sends two');
  eq((await as(M, `select public.get_campaign($1)`, [cl.id])).status, 'scheduled', 'limit: more are left, so it stays scheduled');
  eq((await as(M, `select public.run_campaign_now($1)`, [cl.id])).queued, 2, 'limit: the next run sends the rest');
  eq((await as(M, `select public.get_campaign($1)`, [cl.id])).status, 'completed', 'limit: and it completes');
  const cf = await camp(M, { name: 'Tomorrow', preset: 'returning', cooldown: 0, send_at: new Date(Date.now() + 86400000).toISOString() });
  eq((await status(M, cf.id, 'launch')).status, 'scheduled', 'later: a future date is kept');
  const r0 = await svc(`select public.run_due_campaigns()`);
  ok(!r0.campaigns.some((c) => c.campaign_id === cf.id), 'later: it is not run before its time');
  const r1 = await svc(`select public.run_due_campaigns(now() + interval '2 days')`);
  eq(r1.campaigns.find((c) => c.campaign_id === cf.id)?.queued, 4, 'later: it is run once its time has come');

  // =========================================================================
  section('Phase 5 growth: automations');
  const auto = (uid, name, automation, trigger, o = {}) => camp(uid, { name, kind: 'automation', automation, trigger, cooldown: 0, ...o });
  const runAuto = async (id) => (await svc(`select public.run_due_campaigns()`)).campaigns.find((c) => c.campaign_id === id);
  const nameOf = (id) => q(`select cu.name, m.trigger_key from public.campaign_messages m join public.customers cu on cu.id = m.customer_id where m.campaign_id = $1 order by cu.name, m.created_at`, [id]);
  const stop = (id) => status(M, id, 'cancelled');

  const zed = await mkCust('Zed', { email: 'zed@example.com' });
  await mkOrder(zed, 0, 700, { fresh: true });
  await q(`update public.orders set completed_at = now() - interval '2 hours' where customer_id = $1`, [zed]);
  const yan = await mkCust('Yan');
  await mkOrder(yan, 63, 300);
  const zed2 = await mkCust('Zed Two', { consent: false });
  await mkOrder(zed2, 0, 100, { fresh: true });
  await q(`update public.orders set completed_at = now() - interval '2 hours' where customer_id = $1`, [zed2]);

  const aw = await auto(M, 'Welcome', 'welcome', 24);
  eq((await status(M, aw.id, 'launch')).status, 'active', 'automation: launching makes it active');
  eq(await (async () => { await runAuto(aw.id); return (await nameOf(aw.id)).map((r) => r.name); })(), ['Ayesha'], 'welcome: after the first order plus the delay, within the last week, and only once');
  await runAuto(aw.id);
  eq((await nameOf(aw.id)).length, 1, 'welcome: running again sends nothing new');
  await throws(() => camp(M, { id: aw.id, kind: 'automation', automation: 'welcome', trigger: 12, cooldown: 0 }), 'an active automation cannot be edited', 'Pause or reopen');
  eq((await status(M, aw.id, 'paused')).status, 'paused', 'automation: it can be paused');
  await q(`update public.customers set marketing_consent = true where id = $1`, [zed]);
  const awShort = await auto(M, 'Welcome soon', 'welcome', 1);
  await status(M, awShort.id, 'launch');
  await runAuto(awShort.id);
  eq((await nameOf(awShort.id)).map((r) => r.name), ['Ayesha', 'Zed'], 'welcome: a shorter delay includes a newer customer; a guest without consent is skipped');
  await stop(awShort.id);
  await runAuto(aw.id);
  eq((await nameOf(aw.id)).length, 1, 'automation: a paused automation sends nothing');
  eq((await status(M, aw.id, 'active')).status, 'active', 'automation: it can be resumed');
  await stop(aw.id);

  const at = await auto(M, 'Thank you', 'thank_you', 1);
  await status(M, at.id, 'launch');
  await runAuto(at.id);
  eq((await nameOf(at.id)).map((r) => r.name), ['Ayesha', 'Gita', 'Zed'], 'thank you: each customer with a recent completed order, not those without consent');
  const gitaKey = (await nameOf(at.id)).find((r) => r.name === 'Gita').trigger_key;
  eq(gitaKey, await val(`select id::text from public.orders where customer_id = $1 order by completed_at desc limit 1`, [gita]), 'thank you: the cause is the order');
  await mkOrder(ayesha, 0, 450, { fresh: true });
  await q(`update public.orders set completed_at = now() - interval '3 hours' where customer_id = $1 and total = 450`, [ayesha]);
  await runAuto(at.id);
  eq((await nameOf(at.id)).filter((r) => r.name === 'Ayesha').length, 2, 'thank you: a new order is a new cause');
  await stop(at.id);

  const aww = await auto(M, 'Win back', 'win_back', 60);
  await status(M, aww.id, 'launch');
  await runAuto(aww.id);
  eq((await nameOf(aww.id)).map((r) => r.name), ['Yan'], 'win back: a last order 60 days ago, not older ones');
  await stop(aww.id);

  const ab = await auto(M, 'Birthday', 'birthday', 0, { body_en: 'Happy birthday {name}', body_bn: null });
  await status(M, ab.id, 'launch');
  await runAuto(ab.id);
  eq((await nameOf(ab.id)).map((r) => [r.name, r.trigger_key]), [['Farid', today.slice(0, 4)]], 'birthday: on the day, once for the year');
  await runAuto(ab.id);
  eq((await nameOf(ab.id)).length, 1, 'birthday: not twice');
  await stop(ab.id);
  const ab3 = await auto(M, 'Birthday early', 'birthday', 3, { body_en: 'Your birthday is close {name}', body_bn: null });
  await status(M, ab3.id, 'launch');
  await runAuto(ab3.id);
  eq((await nameOf(ab3.id)).map((r) => r.name), ['Eva'], 'birthday: three days before');
  await stop(ab3.id);

  const segNone = await saveSeg(M, { name: 'Nobody ordered', rules: { max_orders: 0 } });
  const awSeg = await auto(M, 'Welcome limited', 'welcome', 24, { segment: segNone.id });
  await status(M, awSeg.id, 'launch');
  await runAuto(awSeg.id);
  eq((await nameOf(awSeg.id)).length, 0, 'automation: the audience segment narrows who receives it');
  await stop(awSeg.id);
  const awPre = await auto(M, 'Welcome limited by group', 'welcome', 24, { preset: 'new' });
  await status(M, awPre.id, 'launch');
  await runAuto(awPre.id);
  eq((await nameOf(awPre.id)).map((r) => r.name), ['Ayesha'], 'automation: a group narrows who receives it');
  await stop(awPre.id);

  // =========================================================================
  section('Phase 5 growth: results');
  await mkOrder(bashir, 0, 800, { fresh: true, promo });
  await mkOrder(chitra, 0, 1200, { fresh: true });
  await mkOrder(hira, 0, 300, { fresh: true });
  const res = await as(M, `select public.get_campaign_results($1)`, [c1.id]);
  eq([res.total, res.sent, res.failed, res.queued], [4, 3, 1, 0], 'results: counts by status');
  eq([res.customers_ordered, res.orders_after, Number(res.revenue_after)], [2, 2, 2000], 'results: orders after the message (a guest whose message failed is not counted)');
  eq([res.orders_with_code, Number(res.revenue_with_code), res.window_days], [1, 800, 14], 'results: orders that used the offer');
  eq(res.recent.length, 4, 'results: the latest messages');
  ok(res.recent.every((r) => /^01711000\d{3}$/.test(r.recipient)), 'results: a manager sees full numbers');
  const resX = await as(X, `select public.get_campaign_results($1)`, [c1.id]);
  ok(resX.recent.every((r) => r.recipient.includes('*')), 'results: numbers are masked without the contact permission');
  eq((await as(W, `select public.get_campaign_results($1)`, [c1.id])).error, 'not_allowed', 'results: a waiter is refused');
  eq((await as(B, `select public.get_campaign_results($1)`, [c1.id])).error, 'not_allowed', 'results: another business is refused');
  const lc = await as(M, `select public.list_campaigns($1)`, [bizP]);
  const lc1 = lc.campaigns.find((c) => c.id === c1.id);
  eq([lc1.sent, lc1.failed, lc1.status], [3, 1, 'completed'], 'list: a campaign shows its counts');
  eq((await as(B, `select public.list_campaigns($1)`, [bizP])).error, 'not_allowed', 'list: another business is refused');
  eq((await as(B, `select public.get_campaign($1)`, [c1.id])).error, 'not_allowed', 'get: another business is refused');
  await throws(() => as(B, `select public.delete_campaign($1)`, [dropB.id]), 'delete: another business is refused', 'permission');
  await throws(() => as(B, `select public.set_campaign_status($1, 'cancelled')`, [cf.id]), 'status: another business is refused', 'permission');
  await throws(() => as(B, `select public.delete_segment($1)`, [segPreset.id]), 'delete segment: another business is refused', 'permission');
  eq((await as(M, `select public.delete_segment($1)`, [segPreset.id])).deleted, true, 'an unused segment can be deleted');

  // =========================================================================
  section('Phase 5 growth: privileges');
  for (const t of ['customer_segments', 'campaigns', 'campaign_messages']) {
    eq(await val(`select relrowsecurity from pg_class where oid = ('public.' || $1)::regclass`, [t]), true, `row level security is on for ${t}`);
    await throws(() => asUser(M, () => q(`select * from public.${t}`)), `a manager cannot read ${t} directly`, 'permission denied');
    await throws(() => asUser(M, () => q(`update public.${t} set id = id`)), `a manager cannot change ${t} directly`, 'permission denied');
    await throws(() => asAnon(() => q(`select * from public.${t}`)), `a visitor cannot read ${t}`, 'permission denied');
  }
  await throws(() => as(M, `select public.run_due_campaigns()`), 'a manager cannot run the scheduler', 'permission denied');
  await throws(() => anon(`select public.run_due_campaigns()`), 'a visitor cannot run the scheduler', 'permission denied');
  for (const [fn, sql] of [['_segment_customers', `select * from public._segment_customers($1::uuid, '{}'::jsonb, null)`],
                           ['_campaign_process', `select public._campaign_process($1::uuid, now())`],
                           ['_rfm_groups', `select * from public._rfm_groups($1::uuid)`]]) {
    await throws(() => asUser(M, () => q(sql, [fn === '_campaign_process' ? c1.id : bizP])), `a manager cannot call ${fn}`, 'permission denied');
  }
  ok((await svc(`select public.run_due_campaigns()`)).queued >= 0, 'the service role can run the scheduler');
  eq(await val(`select count(*)::int from public.notification_outbox where campaign_message_id is not null and order_id is not null`), 0, 'campaign messages are not tied to an order');

  // =========================================================================
  section('Phase 5 growth: wording and sending (edge code)');
  const base = '../../supabase/functions/_shared/';
  const msg = await import(`${base}messages.ts`);
  const smsMod = await import(`${base}sms.ts`);
  const mailMod = await import(`${base}email.ts`);
  const dispatch = await import(`${base}dispatch.ts`);
  const campaignsMod = await import(`${base}campaigns.ts`);
  const payload = { subject: 'Hello <b>', body: 'Hi Rina, 10% off. {link}', slug: 'p5g-cafe', business_name_en: 'P5G Cafe', business_name_bn: 'পি৫জি ক্যাফে' };
  const en = msg.renderMessage('campaign', 'en', payload, 'https://menu.example.com/');
  ok(en.sms.startsWith('P5G Cafe: Hi Rina, 10% off. https://menu.example.com/m/p5g-cafe') && en.sms.endsWith('To stop offers, change it in your account.'), 'wording: SMS names the restaurant, carries the menu link and the way to stop offers');
  ok(en.text.includes('To stop offers') && en.html.includes('To stop offers') && en.html.includes('View the menu') && en.html.includes('href="https://menu.example.com/m/p5g-cafe"'), 'wording: email has the opt out line and a button');
  ok(en.subject === 'Hello <b>' && !en.html.includes('Hello <b>'), 'wording: the subject is plain and the page escapes text');
  const bnr = msg.renderMessage('campaign', 'bn', { ...payload, body: 'পি৫জি ক্যাফে থেকে ১০% ছাড়' }, 'https://menu.example.com');
  ok(bnr.sms.startsWith('পি৫জি ক্যাফে থেকে ১০% ছাড়') && bnr.sms.includes('অফার বন্ধ করতে') && !bnr.html.includes('মেনু দেখুন'), 'wording: Bangla text, no name prefix when it already names the restaurant, no button without a link');
  eq(msg.renderMessage('campaign', 'en', { ...payload, body: '   ' }, 'https://m'), null, 'wording: an empty message is never sent');
  eq(msg.renderMessage('campaign', 'en', { ...payload, subject: null }, 'https://m').subject, 'P5G Cafe', 'wording: no subject falls back to the restaurant name');
  ok(!msg.renderMessage('campaign', 'en', { ...payload, slug: null }, 'https://m').sms.includes('/m/'), 'wording: no link without a menu address');

  const rpcDb = {
    async rpc(name, args) {
      const keys = Object.keys(args);
      const sql = `select public.${name}(${keys.map((k, i) => `${k} => $${i + 1}`).join(', ')}) as r`;
      try {
        return { data: (await asService(() => one(sql, keys.map((k) => args[k])))).r, error: null };
      } catch (e) {
        return { data: null, error: { message: e.message } };
      }
    },
  };
  const cn = await camp(M, { name: 'Wording run', preset: 'loyal', cooldown: 0, body_en: 'Hi {name}, thanks from {restaurant}. {link}', body_bn: 'হ্যালো {name}, ধন্যবাদ। {link}' });
  await status(M, cn.id, 'launch');
  const ran = await campaignsMod.runDueCampaigns(rpcDb);
  const ranMine = ran.campaigns.find((c) => c.campaign_id === cn.id);
  eq([ranMine?.queued, ran.queued >= 1], [1, true], 'scheduler: the due campaign is queued through the service door');
  await throws(() => campaignsMod.runDueCampaigns({ rpc: async () => ({ data: null, error: { message: 'boom' } }) }), 'scheduler: a database error is raised, not hidden', 'Could not run');

  const smsLog = [];
  const mailLog = [];
  const providers = async (url, init = {}) => {
    const reply = (status0, body) => ({ ok: status0 >= 200 && status0 < 300, status: status0, text: async () => body, json: async () => JSON.parse(body) });
    if (url.startsWith('https://sms.example/api')) { smsLog.push(new URLSearchParams(init.body)); return reply(200, '{"response_code":202}'); }
    if (url === 'https://api.resend.com/emails') { mailLog.push(JSON.parse(init.body)); return reply(200, '{"id":"1"}'); }
    throw new Error(`unexpected request to ${url}`);
  };
  const env = (o) => (k) => o[k];
  const ddeps = { db: rpcDb, fetch: providers, appBaseUrl: 'https://menu.example.com',
    sms: smsMod.loadSmsConfig(env({ SMS_API_URL: 'https://sms.example/api', SMS_API_KEY: 'K', SMS_SENDER_ID: 'EZ', SMS_SUCCESS_MATCH: '"response_code"\\s*:\\s*202' })),
    email: mailMod.loadEmailConfig(env({ RESEND_API_KEY: 'rk', EMAIL_FROM: 'P5G Cafe <hello@example.com>' })) };
  const sum = await dispatch.dispatchNotifications(ddeps, 500);
  ok(sum.sent >= 1 && sum.failed === 0, 'sending: the dispatcher sends the queued campaign messages');
  const left = await q(`select m.status, count(*)::int as n from public.campaign_messages m where m.campaign_id = any($1::uuid[]) group by m.status`, [[c3.id, ce.id, cn.id]]);
  eq(left, [{ status: 'sent', n: 4 }], 'sending: the campaign messages are marked sent from the outbox result');
  const mineSms = smsLog.filter((x) => x.get('message').includes('thanks from P5G Cafe') || x.get('message').includes('ধন্যবাদ'));
  ok(mineSms.length === 1 && mineSms[0].get('message').includes('https://menu.example.com/m/p5g-cafe') && mineSms[0].get('message').includes('অফার বন্ধ করতে'), 'sending: the SMS (in the guest language) carries the menu link and the way to stop offers');
  ok(mailLog.length === 2 && mailLog.every((m) => m.subject.includes('P5G Cafe') && m.html.includes('To stop offers')), 'sending: campaign emails go out through the email provider');
}
