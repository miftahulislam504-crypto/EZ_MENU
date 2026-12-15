// Slice E edge tests: the wording of the scheduled report digest (supabase/functions/_shared/messages_digest.ts).
// The module is pure, so it runs here in Node. One test renders a payload built by the real database function.

const digest = await import('../../supabase/functions/_shared/messages_digest.ts');

export async function runInsightsEdge(ctx, realPayload) {
  const { ok, eq, section } = ctx;
  const bad = /[!→·\u{1F300}-\u{1FAFF}\u{2600}-\u{27BF}]/u;

  const base = {
    kind: 'weekly', schedule_name: 'Weekly review', business_name: 'Spice Garden', business_name_bn: 'স্পাইস গার্ডেন',
    branch_name: null, currency: 'BDT', period_from: '2026-03-02', period_to: '2026-03-08',
    sections: ['sales', 'top_items', 'payments', 'cancellations', 'customers', 'insights'],
    totals: { orders: 30, sales: 150000, average_order: 5000, discounts: 950, tax: 7000.5, cancelled: 4, refunded: 100 },
    previous: { orders: 10, sales: 200000, average_order: 5000 },
    top_items: [
      { name_en: 'Burger & Fries', name_bn: 'বার্গার', quantity: 30, revenue: 7500 },
      { name_en: 'Latte', name_bn: null, quantity: 12, revenue: 1560 },
    ],
    payments: [{ method: 'cash', collected: 9000, refunded: 0 }, { method: 'mfs', collected: 500.5, refunded: 100 }],
    cancellations: { cancelled: 4, cancelled_value: 1200, top_reason: 'Customer left' },
    customers: { active: 12, new: 8, returning: 4 },
    insights: [
      { severity: 'warning', title: '12 percent of orders were cancelled', detail: '4 of 34 orders were cancelled or rejected.' },
      { severity: 'good', title: 'Guests rate you higher', detail: 'The average rating is 4.67.' },
      { severity: 'info', title: 'Friday is your strongest day', detail: 'Tk 5,000 from 10 orders.' },
    ],
  };

  // -------------------------------------------------------------------------
  section('Phase 5 insights edge: small helpers');
  eq(digest.DIGEST_TEMPLATE, 'report_digest', 'the template name matches the one the database queues');
  eq(digest.periodText('2026-03-08', '2026-03-08', 'en'), '8 Mar 2026', 'period: one day');
  eq(digest.periodText('2026-03-02', '2026-03-08', 'en'), '2 Mar to 8 Mar 2026', 'period: a range inside a year');
  eq(digest.periodText('2025-12-29', '2026-01-04', 'en'), '29 Dec 2025 to 4 Jan 2026', 'period: across new year both years are shown');
  eq(digest.periodText('2026-03-02', '2026-03-08', 'bn'), '২ মার্চ থেকে ৮ মার্চ ২০২৬', 'period: Bangla digits and month names');
  eq(digest.periodText(null, null, 'en'), '', 'period: nothing when there are no dates');
  eq(digest.periodText('2026-13-40', '2026-03-08', 'en'), '8 Mar 2026', 'period: an impossible date is ignored');
  eq(digest.changeText(30, 10, 'en'), 'up 200 percent', 'change: up');
  eq(digest.changeText(150000, 200000, 'en'), 'down 25 percent', 'change: down');
  eq(digest.changeText(100.2, 100, 'en'), 'steady', 'change: under half a percent is steady');
  eq(digest.changeText(30, 0, 'en'), null, 'change: nothing to compare with');
  eq(digest.changeText(30, undefined, 'en'), null, 'change: no previous figure');
  eq(digest.changeText(30, 10, 'bn'), 'আগের চেয়ে ২০০ শতাংশ বেশি', 'change: Bangla up');
  eq(digest.changeText(5, 10, 'bn'), 'আগের চেয়ে ৫০ শতাংশ কম', 'change: Bangla down');
  eq(digest.formatCount(1234567, 'en'), '12,34,567', 'count: grouped the way Bangladesh writes numbers');
  eq(digest.formatCount('abc', 'en'), '0', 'count: bad input is zero');
  eq(digest.formatCount(30, 'bn'), '৩০', 'count: Bangla digits');
  eq(digest.formatDigestMoney(150000, 'BDT', 'en'), '৳1,50,000', 'money: Taka');
  eq(digest.formatDigestMoney(1200.5, 'usd', 'en'), 'USD 1,200.50', 'money: another currency carries its code');
  eq(digest.formatDigestMoney(null, null, 'en'), '৳0', 'money: nothing is zero Taka');

  // -------------------------------------------------------------------------
  section('Phase 5 insights edge: the English digest');
  const en = digest.renderDigest('en', base, 'https://menu.example.com');
  eq(en.subject, 'Spice Garden: Weekly report, 2 Mar to 8 Mar 2026', 'subject names the business, the kind and the period');
  ok(en.text.startsWith('Spice Garden\n\nWeekly report, 2 Mar to 8 Mar 2026\nBranch: All branches'), 'text opens with the business, the period and the scope');
  ok(en.text.includes('Sales: ৳1,50,000 (down 25 percent)'), 'text: sales with the change');
  ok(en.text.includes('Orders: 30 (up 200 percent)'), 'text: orders with the change');
  ok(en.text.includes('Average order: ৳5,000 (steady)'), 'text: average order');
  ok(en.text.includes('Discounts: ৳950') && en.text.includes('VAT: ৳7,000.50') && en.text.includes('Refunded: ৳100'), 'text: optional lines appear when there is something to say');
  ok(en.text.includes('Burger & Fries: 30 sold, ৳7,500') && en.text.includes('Latte: 12 sold'), 'text: top dishes');
  ok(en.text.includes('Cash: ৳9,000') && en.text.includes('Mobile wallet: ৳500.50'), 'text: payment methods are named in words');
  ok(en.text.includes('Cancelled orders: 4 (Customer left)'), 'text: cancellations with the reason');
  ok(en.text.includes('Guests with a phone number: 12') && en.text.includes('New: 8') && en.text.includes('Returning: 4'), 'text: guests');
  ok(en.text.includes('Needs attention: 12 percent of orders were cancelled. 4 of 34 orders were cancelled or rejected.'), 'text: insights with their severity');
  ok(en.html.includes('Burger &amp; Fries') && !en.html.includes('Burger & Fries'), 'html: dish names are escaped');
  ok(en.html.includes('border-left:4px solid #b4531a') && en.html.includes('Good news'), 'html: insight cards carry a severity colour and label');
  ok(en.html.includes('Refunded ৳100'), 'html: refunds under a payment method');
  ok(en.html.startsWith('<div') && en.html.endsWith('</div>') && !en.html.includes('<script'), 'html: one block, no script');
  ok(!en.html.includes('href='), 'html: no links, the digest carries numbers only');
  ok(en.text.includes('open Reports, then Scheduled reports'), 'text: says how to stop the email');
  eq(en.sms, 'Spice Garden: Weekly report (2 Mar to 8 Mar 2026). 30 orders, sales ৳1,50,000, down 25 percent.', 'sms: one short line');
  ok(en.sms.length < 160, 'sms: fits one message');

  // -------------------------------------------------------------------------
  section('Phase 5 insights edge: other shapes');
  const bn = digest.renderDigest('bn', { ...base, kind: 'daily', period_from: '2026-03-08', period_to: '2026-03-08', branch_name: 'মেইন' }, 'https://x');
  eq(bn.subject, 'স্পাইস গার্ডেন: দৈনিক রিপোর্ট, ৮ মার্চ ২০২৬', 'Bangla subject');
  ok(bn.text.includes('শাখা: মেইন') && bn.text.includes('বিক্রি: ৳১,৫০,০০০ (আগের চেয়ে ২৫ শতাংশ কম)'), 'Bangla text: branch, sales and change in Bangla digits');
  ok(bn.text.includes('বার্গার: ৩০ টি') && bn.text.includes('Latte: ১২ টি'), 'Bangla text: dish names fall back to English when there is no Bangla name');
  ok(bn.text.includes('নগদ: ') && bn.text.includes('মোবাইল ওয়ালেট: '), 'Bangla text: payment methods');
  ok(bn.text.includes('নজর দিন: 12 percent of orders were cancelled'), 'Bangla text: insight lines keep the English wording from the database');
  ok(bn.sms.startsWith('স্পাইস গার্ডেন: দৈনিক রিপোর্ট (৮ মার্চ ২০২৬)। ৩০টি অর্ডার'), 'Bangla sms');
  eq(digest.renderDigest('en', { ...base, kind: 'monthly', period_from: '2026-02-01', period_to: '2026-02-28' }, '').subject,
    'Spice Garden: Monthly report, 1 Feb to 28 Feb 2026', 'monthly subject');
  eq(digest.renderDigest('en', { ...base, kind: 'whatever' }, '').subject.includes('Weekly report'), true, 'an unknown kind reads as weekly');
  eq(digest.renderDigest('en', { ...base, branch_name: 'Second' }, '').text.includes('Branch: Second'), true, 'a branch digest names the branch');
  const usd = digest.renderDigest('en', { ...base, currency: 'USD', totals: { ...base.totals, sales: 1200.5 } }, '');
  ok(usd.text.includes('Sales: USD 1,200.50'), 'another currency keeps its code');

  const only = digest.renderDigest('en', { ...base, sections: ['sales'] }, '');
  ok(!only.text.includes('Top dishes') && !only.text.includes('Payments') && !only.text.includes('Cancellations')
     && !only.text.includes('Guests') && !only.text.includes('What stood out'), 'sections that were not chosen are left out');
  ok(only.text.includes('Summary'), 'but the summary is always there');
  const many = digest.renderDigest('en', {
    ...base,
    top_items: Array.from({ length: 9 }, (_, i) => ({ name_en: `Dish ${i}`, quantity: 9 - i, revenue: 100 })),
    insights: Array.from({ length: 6 }, (_, i) => ({ severity: 'info', title: `Insight ${i}`, detail: 'x' })),
  }, '');
  eq([many.text.includes('Dish 4'), many.text.includes('Dish 5')], [true, false], 'at most five dishes');
  eq([many.text.includes('Insight 2'), many.text.includes('Insight 3')], [true, false], 'at most three insights');
  const evil = digest.renderDigest('en', { ...base, business_name: '<script>alert(1)</script>', top_items: [{ name_en: '"><img src=x>', quantity: 1, revenue: 1 }],
    insights: [{ severity: 'warning', title: '<b>bold</b>', detail: 'a < b' }] }, '');
  ok(!evil.html.includes('<script') && !evil.html.includes('<img') && !evil.html.includes('<b>'), 'html: markup in names and insights is escaped');
  ok(evil.html.includes('&lt;script&gt;'), 'html: shown as text');
  const sparse = digest.renderDigest('en', { totals: { orders: 0, sales: 0 }, sections: [] }, '');
  ok(sparse !== null && sparse.subject === 'Restaurant: Weekly report' && sparse.text.includes('Sales: ৳0') && !sparse.text.includes('(up') && !sparse.text.includes('(down'),
    'a nearly empty payload still reads well, with no comparison');
  eq(digest.renderDigest('en', {}, ''), null, 'no totals, nothing to send');
  eq(digest.renderDigest('en', null, ''), null, 'no payload, nothing to send');
  for (const r of [en, bn, many, usd]) {
    ok(!bad.test(r.subject + r.text + r.sms), 'no emojis, arrows, middle dots or exclamation marks in the wording');
  }

  // -------------------------------------------------------------------------
  if (realPayload) {
    section('Phase 5 insights edge: a payload built by the database');
    const real = digest.renderDigest('en', realPayload, 'https://menu.example.com');
    eq(real.subject, 'P5E Cafe: Weekly report, 2 Mar to 8 Mar 2026', 'real: subject');
    ok(real.text.includes('Orders: 30 (up 200 percent)'), 'real: orders against the week before');
    ok(real.text.includes('Burger: 30 sold, ৳7,500'), 'real: the top dish');
    ok(real.text.includes('Cancelled orders: 4 (Customer left)'), 'real: cancellations');
    ok(real.text.includes('Guests with a phone number: 12'), 'real: guests');
    ok(real.text.includes('What stood out') && real.html.includes('border-left:4px solid'), 'real: insights are included');
    const realBn = digest.renderDigest('bn', realPayload, 'https://menu.example.com');
    ok(realBn.text.includes('অর্ডার: ৩০'), 'real: Bangla orders line');
    ok(!bad.test(real.text + real.subject + real.sms + realBn.text + realBn.sms), 'real: no emojis, arrows, middle dots or exclamation marks');
  }
}
