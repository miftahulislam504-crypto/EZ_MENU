// Phase 5, slice E database tests: insights, heatmap, menu engineering, option popularity,
// tax summary, ledgers and scheduled report digests.
// Called from run.mjs after Phase 4 (P5_ONLY=insights runs only the Phase 1 to 4 migrations and this one).
// Builds its own business, staff, dishes and orders with fixed dates, so counts do not depend on other modules.

import { runInsightsEdge } from './phase5_insights_edge.mjs';

export async function run(ctx, f) {
  const { db, ok, throws, section, q, one, val, asUser, asAnon } = ctx;
  const sortKeys = (x) => Array.isArray(x) ? x.map(sortKeys)
    : x && typeof x === 'object' ? Object.fromEntries(Object.keys(x).sort().map((k) => [k, sortKeys(x[k])])) : x;
  const eq = (actual, expected, name) => ctx.eq(sortKeys(actual), sortKeys(expected), name);
  const near = (a, b, name) => ok(Math.abs(Number(a) - Number(b)) < 0.006, `${name} (got ${a}, expected ${b})`);
  const { asService } = f;

  const as = (uid, sql, params = []) => asUser(uid, () => val(sql, params));
  const anon = (sql, params = []) => asAnon(() => val(sql, params));
  const svc = async (fn) => {
    await db.query(`select set_config('request.jwt.claim.sub', '', false)`);
    return asService(fn);
  };
  const mkUser = async (email, name) => {
    const id = (await one(`insert into auth.users (email) values ($1) returning id`, [email])).id;
    if (name) await q(`update public.profiles set full_name = $2 where id = $1`, [id, name]);
    return id;
  };
  const tk = (n) => 'Tk ' + Math.round(Number(n)).toLocaleString('en-US');

  // =========================================================================
  section('Phase 5 insights: fixtures');
  const O = await mkUser('p5e-owner@example.com', 'Olivia Owner');
  const MG = await mkUser('p5e-manager@example.com', 'Mina Manager');
  const AN = await mkUser('p5e-analyst@example.com', 'Arif Analyst');
  const BM = await mkUser('p5e-branchmgr@example.com', 'Bela Branch');
  const WT = await mkUser('p5e-waiter@example.com', 'Wasim Waiter');
  const CS = await mkUser('p5e-cashier@example.com', 'Rina Cashier');
  const ST = await mkUser('p5e-stranger@example.com', 'Sam Stranger');
  const O2 = await mkUser('p5e-owner2@example.com', 'Omar Other');

  const mkBiz = (uid, slug, name, tz = 'Asia/Dhaka') => asUser(uid, async () =>
    (await one(`insert into public.businesses (owner_id, slug, name_en, timezone) values ($1, $2, $3, $4) returning id`, [uid, slug, name, tz])).id);
  const mkBranch = (uid, biz, slug, name) => asUser(uid, async () =>
    (await one(`insert into public.branches (business_id, slug, name_en) values ($1, $2, $3) returning id`, [biz, slug, name])).id);

  const biz = await mkBiz(O, 'p5e-cafe', 'P5E Cafe');
  const b1 = await mkBranch(O, biz, 'p5e-cafe-main', 'Main');
  const b2 = await mkBranch(O, biz, 'p5e-cafe-second', 'Second');
  const bizY = await mkBiz(O2, 'p5e-other', 'P5E Other');
  const y1 = await mkBranch(O2, bizY, 'p5e-other-main', 'Other Main');
  const bizNY = await mkBiz(O, 'p5e-newyork', 'P5E New York', 'America/New_York');
  const ny1 = await mkBranch(O, bizNY, 'p5e-newyork-main', 'NY Main');

  await q(`insert into public.business_members (business_id, user_id, role) values ($1, $2, 'manager')`, [biz, MG]);
  await q(`insert into public.business_members (business_id, user_id, role) values ($1, $2, 'manager')`, [biz, BM]);
  await q(`insert into public.member_branches (business_id, user_id, branch_id) values ($1, $2, $3)`, [biz, BM, b1]);
  await q(`insert into public.business_members (business_id, user_id, role) values ($1, $2, 'waiter')`, [biz, WT]);
  await q(`insert into public.business_members (business_id, user_id, role) values ($1, $2, 'cashier')`, [biz, CS]);
  // An analyst who may see reports but not phone numbers.
  const analystRole = await val(`insert into public.staff_roles (business_id, name, base_role, permissions)
                                 values ($1, 'Analyst', 'manager', array['reports.view']) returning id`, [biz]);
  await q(`insert into public.business_members (business_id, user_id, role, custom_role_id) values ($1, $2, 'manager', $3)`, [biz, AN, analystRole]);

  // Dishes
  const cat = (b, name) => val(`insert into public.menu_categories (business_id, name_en) values ($1, $2) returning id`, [b, name]);
  const catDrinks = await cat(biz, 'Drinks');
  const catMains = await cat(biz, 'Mains');
  const dish = (c, name, price) => val(`insert into public.menu_items (business_id, category_id, name_en, name_bn, price) values ($1, $2, $3, $3, $4) returning id`, [biz, c, name, price]);
  const D = {
    latte: await dish(catDrinks, 'Latte', 100), tea: await dish(catDrinks, 'Tea', 50), juice: await dish(catDrinks, 'Juice', 80),
    burger: await dish(catMains, 'Burger', 250), pasta: await dish(catMains, 'Pasta', 300), salad: await dish(catMains, 'Salad', 150),
    soup: await dish(catMains, 'Soup', 120), wrap: await dish(catMains, 'Wrap', 180), cake: await dish(catMains, 'Cake', 200),
    fries: await dish(catMains, 'Fries', 90),
  };
  const oldDish = await dish(catMains, 'Old Dish', 99);
  await q(`update public.menu_items set deleted_at = now() where id = $1`, [oldDish]);
  await q(`update public.menu_items set created_at = '2025-01-01' where business_id = $1`, [biz]);

  // Guests
  const guest = [];
  for (let n = 0; n < 12; n++) {
    const phone = `01711${String(100000 + n)}`;
    guest.push({ id: await val(`insert into public.customers (business_id, phone, name) values ($1, $2, $3) returning id`, [biz, phone, `Guest ${n}`]), phone });
  }

  // Orders. Dates are fixed: the period is Monday 2 March 2026 to Monday 9 March 2026, Dhaka time.
  const pad = (n) => String(n).padStart(2, '0');
  const at = (dayOffset, hour, min = 0) => {
    const d = new Date(Date.UTC(2026, 2, 2 + dayOffset));
    return `${d.getUTCFullYear()}-${pad(d.getUTCMonth() + 1)}-${pad(d.getUTCDate())}T${pad(hour)}:${pad(min)}:00+06:00`;
  };
  const plus = (iso, minutes) => new Date(new Date(iso).getTime() + minutes * 60000).toISOString();
  const CUR_FROM = at(0, 0), CUR_TO = at(7, 0), PREV_FROM = at(-7, 0);

  let orderNo = 910000;
  const mkOrder = async (o) => {
    orderNo += 1;
    const lines = o.lines ?? [];
    const sub = lines.reduce((s, l) => s + l.qty * l.price, o.subtotalOnly ?? 0);
    const disc = (o.manual ?? 0) + (o.promo ?? 0);
    const t = await one(`select service_charge, tax_total, total from public._order_totals($1::numeric, $2::numeric, $3::numeric, $4::numeric, 'exclusive', $5::numeric)`,
      [sub, disc, 5, o.taxRate ?? 5, o.delivery ?? 0]);
    const status = o.status ?? 'completed';
    const unpaid = o.unpaid || status === 'cancelled' || status === 'pending_payment';
    const paid = unpaid ? 0 : Number(t.total) + (o.refunded ?? 0);
    const id = await val(`insert into public.orders
        (business_id, branch_id, order_no, order_type, status, subtotal, discount_total, promo_discount, manual_discount,
         service_rate, service_charge, tax_label, tax_rate, tax_total, delivery_charge, total, payment_method, payment_status,
         amount_paid, amount_refunded, customer_id, customer_name, customer_phone, cancel_reason, placed_at, confirmed_at, ready_at)
        values ($1, $2, $3, 'dine_in', $4, $5, $6, $7, $8, 5, $9, $10, $11, $12, $13, $14, 'cash', $15, $16, $17, $18, $19, $20, $21, $22, $23, $24)
        returning id`,
      [o.biz ?? biz, o.branch ?? b1, orderNo, status, sub, disc, o.promo ?? 0, o.manual ?? 0, t.service_charge,
       o.taxLabel ?? 'VAT', o.taxRate ?? 5, t.tax_total, o.delivery ?? 0, t.total, unpaid ? 'unpaid' : 'paid',
       paid, o.refunded ?? 0, o.guest?.id ?? null, o.guest ? `Guest` : null, o.guest?.phone ?? null, o.reason ?? null,
       o.at, o.confirmed ?? null, o.ready ?? null]);
    let ln = 0;
    for (const l of lines) {
      ln += 1;
      await q(`insert into public.order_items (order_id, business_id, line_no, item_id, name_en, quantity, unit_price, original_unit_price, line_total, options)
               values ($1, $2, $3, $4, $5, $6, $7, $7, $8, $9::jsonb)`,
        [id, o.biz ?? biz, ln, l.item, l.name, l.qty, l.price, l.qty * l.price, JSON.stringify(l.options ?? [])]);
    }
    return id;
  };

  const opt = (group, option, name, price, mode = 'additional') => ({
    group_id: group, group_name_en: group, option_id: option, name_en: name, price, mode });
  const days = [0, 0, 0, 1, 1, 1, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 4, 4, 4, 4, 4, 4, 5, 5, 5, 5, 5, 6, 6];
  const hourOf = (i) => (i < 20 ? 13 : i < 24 ? 14 : i < 27 ? 20 : 9);
  const curIds = [];
  for (let i = 0; i < 30; i++) {
    const lines = [];
    if (i < 12) {
      const large = i < 8, oat = i % 2 === 0;
      const options = [opt('size', large ? 'large' : 'small', large ? 'Large' : 'Small', large ? 30 : 0)];
      if (oat) options.push(opt('milk', 'oat', 'Oat milk', 20));
      lines.push({ item: D.latte, name: 'Latte', qty: 1, price: (large ? 130 : 100) + (oat ? 20 : 0), options });
    }
    lines.push({ item: D.burger, name: 'Burger', qty: 1, price: 250 });
    if (i < 4) lines.push({ item: D.pasta, name: 'Pasta', qty: 1, price: 300, options: [opt('base', 'penne', 'Penne', 300, 'absolute')] });
    if (i % 3 === 0) lines.push({ item: D.salad, name: 'Salad', qty: 1, price: 150 });
    if (i % 5 === 0) lines.push({ item: D.soup, name: 'Soup', qty: 1, price: 120 });
    if (i % 2 === 0) lines.push({ item: D.wrap, name: 'Wrap', qty: 1, price: 180 });
    if (i >= 5 && i <= 7) lines.push({ item: D.cake, name: 'Cake', qty: 1, price: 200 });
    if (i % 4 === 1) lines.push({ item: D.tea, name: 'Tea', qty: 1, price: 50 });
    if (i === 10) lines.push({ item: D.juice, name: 'Juice', qty: 1, price: 80 });
    const when = at(days[i], hourOf(i), 10 + i);
    curIds.push(await mkOrder({
      branch: i % 5 === 4 ? b2 : b1, at: when, lines,
      manual: i % 3 === 1 ? 80 : 0, promo: i % 6 === 2 ? 30 : 0,
      taxRate: i === 3 || i === 17 ? 2.5 : 5, taxLabel: i === 3 || i === 17 ? 'Reduced VAT' : 'VAT',
      delivery: i % 10 === 0 ? 50 : 0, unpaid: i === 20 || i === 21, refunded: i === 5 ? 100 : 0,
      guest: i < 12 ? guest[i] : null,
      confirmed: i < 12 ? when : null, ready: i < 12 ? plus(when, 30) : null,
    }));
  }
  // Four cancelled orders and one that never left pending_payment.
  for (const reason of ['Customer left', 'Customer left', 'Customer left', 'Out of stock']) {
    await mkOrder({ at: at(2, 15, 5), status: 'cancelled', subtotalOnly: 300, reason });
  }
  await mkOrder({ at: at(3, 16, 0), status: 'pending_payment', subtotalOnly: 999 });
  // The period before: ten orders, with Pasta and Burger doing well and Latte selling less.
  for (let i = 0; i < 10; i++) {
    const lines = [];
    if (i < 6) lines.push({ item: D.latte, name: 'Latte', qty: 1, price: 100 });
    lines.push({ item: D.burger, name: 'Burger', qty: 1, price: 250 });
    lines.push({ item: D.pasta, name: 'Pasta', qty: 1, price: 300 });
    await mkOrder({ at: at(-7 + (i % 7), 12, 10 + i), lines, guest: i < 4 ? guest[i] : null });
  }
  // Reviews: five or more in each period.
  const review = (rating, when) => q(`insert into public.feedback (business_id, branch_id, kind, rating, status, created_at) values ($1, $2, 'review', $3, 'published', $4)`, [biz, b1, rating, when]);
  for (const r of [5, 5, 4, 5, 4, 5]) await review(r, at(1, 15));
  for (const r of [4, 3, 4, 4, 3, 4]) await review(r, at(-5, 15));
  await q(`update public.menu_items set is_sold_out = true where id = $1`, [D.burger]);

  // Payments on three orders, for the ledger.
  await q(`insert into public.payments (order_id, business_id, branch_id, kind, method, amount, status, received_by)
           select id, business_id, branch_id, 'payment', 'cash', total, 'succeeded', $2 from public.orders where id = $1`, [curIds[0], CS]);
  await q(`insert into public.payments (order_id, business_id, branch_id, kind, method, provider, tran_id, reference, amount, status)
           select id, business_id, branch_id, 'payment', 'online', 'sslcommerz', 'TRAN1', 'BANKREF1', total, 'succeeded' from public.orders where id = $1`, [curIds[1]]);
  await q(`insert into public.payments (order_id, business_id, branch_id, kind, method, provider, tran_id, amount, status)
           select id, business_id, branch_id, 'payment', 'mfs', 'bkash', 'MFS2', total, 'succeeded' from public.orders where id = $1`, [curIds[2]]);
  // A failed payment that must not show up in the ledger.
  await q(`insert into public.payments (order_id, business_id, branch_id, kind, method, provider, tran_id, amount, status)
           select id, business_id, branch_id, 'payment', 'online', 'sslcommerz', 'FAILED9', 10, 'failed' from public.orders where id = $1`, [curIds[0]]);
  // Payments belong to the day of their order.
  await q(`update public.payments p set created_at = o.placed_at from public.orders o where o.id = p.order_id and p.business_id = $1`, [biz]);

  // Another business: one order that nothing of ours may ever count.
  await mkOrder({ biz: bizY, branch: y1, at: at(1, 12), subtotalOnly: 7777 });
  ok(!!b2 && !!ny1 && !!y1 && !!ST && !!WT && !!AN, 'fixtures are in place');

  // =========================================================================
  section('Phase 5 insights: the cards');
  const ins = await as(O, `select public.get_insights($1, null, $2, $3)`, [biz, CUR_FROM, CUR_TO]);
  const card = (r, key) => r.cards.find((c) => c.key === key);
  const keys = ins.cards.map((c) => c.key);
  eq([ins.enough_data, ins.orders, ins.timezone, ins.currency], [true, 30, 'Asia/Dhaka', 'BDT'], 'the header counts the 30 orders of the period');
  eq(ins.skipped, [], 'nothing is skipped when there is enough data');

  const ov = await as(O, `select public.get_report_overview($1, null, $2, $3)`, [biz, CUR_FROM, CUR_TO]);
  eq(ov.totals.orders, 30, 'the Phase 4 overview agrees on the order count');
  const sales = ov.totals.sales, prevSales = ov.previous.sales;
  const sc = card(ins, 'sales_change');
  near(sc.value, sales, 'sales card value is the overview total');
  near(sc.change, Math.round((sales - prevSales) * 1000 / prevSales) / 10, 'sales card change is against the previous period');
  eq([sc.severity, sc.metric, sc.unit], ['good', 'sales', 'money'], 'sales are up, a good card');
  ok(sc.title.startsWith('Sales are up '), 'the title says up');
  ok(sc.detail.includes(tk(sales)) && sc.detail.includes('30 orders') && sc.detail.includes(tk(prevSales)), 'the detail carries both amounts');
  const oc = card(ins, 'orders_change');
  eq([oc.value, oc.change, oc.severity], [30, 200, 'good'], 'orders went from 10 to 30, up 200 percent');
  eq(oc.title, 'Orders are up 200 percent', 'plain title');
  const ac = card(ins, 'average_order');
  near(ac.value, ov.totals.average_order, 'average order value agrees');
  near(ac.change, Math.round((ov.totals.average_order - ov.previous.average_order) * 1000 / ov.previous.average_order) / 10, 'average order change');

  const bd = card(ins, 'best_day');
  eq([bd.severity, bd.title, bd.weekday], ['info', 'Friday is your strongest day', 5], 'Friday has ten orders and is the best day');
  const friSales = await val(`select sum(total)::float8 from public.orders where business_id = $1 and extract(isodow from (placed_at at time zone 'Asia/Dhaka')) = 5
                              and placed_at >= $2 and placed_at < $3 and status not in ('cancelled','rejected','pending_payment')`, [biz, CUR_FROM, CUR_TO]);
  near(bd.value, friSales, 'best day value is the Friday sales');
  ok(bd.detail.includes('from 10 orders'), 'best day detail counts the orders');
  const bh = card(ins, 'best_hour');
  eq([bh.title, bh.hour, bh.value], ['Your busiest hour starts at 1 PM', 13, 20], 'the busiest hour is 1 PM with 20 orders');
  ok(bh.detail.includes('67 percent'), 'and it holds 67 percent of the orders');

  const dr = card(ins, 'dish_rising');
  eq([dr.severity, dr.title, dr.item_id, dr.value, dr.change], ['good', 'Burger is selling much faster', D.burger, 30, 200], 'Burger went from 10 to 30 units');
  const df = card(ins, 'dish_falling');
  eq([df.severity, df.title, df.item_id, df.value, df.change], ['warning', 'Pasta is selling less', D.pasta, 4, -60], 'Pasta fell from 10 to 4 units');
  ok(df.detail.includes('4 sold, down from 10'), 'the falling dish detail');

  const sd = card(ins, 'slow_dishes');
  eq([sd.severity, sd.title, sd.value], ['info', '2 dishes are selling almost nothing', 2], 'two dishes sold one or none');
  eq(sd.detail, 'Sold one or none in the period: Fries and Juice.', 'the slow dishes are named, none first');

  const cn = card(ins, 'cancellations');
  eq([cn.severity, cn.title, cn.value, cn.change], ['warning', '12 percent of orders were cancelled', 11.8, null], 'four of 34 orders were cancelled');
  eq(cn.detail, '4 of 34 orders were cancelled or rejected. The most common reason: Customer left.', 'the cancellation detail names the common reason');

  const sp = card(ins, 'slow_preparation');
  eq([sp.severity, sp.value, sp.change, sp.title], ['warning', 30, 10, 'The kitchen is slower than your target'], 'twelve orders took 30 minutes against 20');
  eq(sp.detail, 'Orders take 30 minutes on average from confirmation to ready, against a target of 20 minutes.', 'the preparation detail');

  const unpaid = await q(`select count(*)::int as n, sum(total - amount_paid + amount_refunded)::float8 as amt from public.orders
                          where business_id = $1 and placed_at >= $2 and placed_at < $3 and status in ('served','completed') and total - amount_paid + amount_refunded > 0`,
    [biz, CUR_FROM, CUR_TO]);
  eq(unpaid[0].n, 2, 'two finished orders are unpaid in the data');
  const up = card(ins, 'unpaid_orders');
  eq([up.severity, up.title], ['warning', '2 finished orders are still unpaid'], 'the unpaid card names the two orders');
  near(up.value, unpaid[0].amt, 'and carries the amount');
  ok(up.detail.startsWith(tk(unpaid[0].amt)), 'and states the amount');

  const dsc = card(ins, 'discount_share');
  eq([dsc.severity, dsc.title, dsc.metric], ['info', 'Discounts are 5.8 percent of menu sales', 'discount_share_pct'], '950 off 16260');
  ok(dsc.detail.includes('offers Tk 150') && dsc.detail.includes('manual Tk 800') && dsc.detail.includes('loyalty Tk 0'), 'the discount split is named');

  const cm = card(ins, 'customer_mix');
  eq([cm.severity, cm.title, cm.value, cm.new, cm.returning], ['info', '33 percent of identified guests came back', 33.3, 8, 4], 'twelve guests, four came back');
  eq(cm.detail, '12 guests ordered with a phone number: 4 returning and 8 new.', 'the customer detail');

  const pl = card(ins, 'peak_load');
  eq([pl.severity, pl.title, pl.value], ['warning', '90 percent of orders arrive in three hours', 90], 'twenty seven of thirty orders in three hours');
  eq(pl.detail, 'The busiest hours are 9 AM, 1 PM and 2 PM.', 'the peak hours are listed in order');

  const so = card(ins, 'soldout_top_sellers');
  eq([so.severity, so.title, so.value], ['warning', 'A top seller is sold out', 1], 'Burger is a top seller and sold out');
  eq(so.detail, 'Burger is among your ten best sellers and is sold out right now.', 'the sold out detail');

  const rc = card(ins, 'rating_change');
  eq([rc.severity, rc.title, rc.value, rc.change], ['good', 'Guests rate you higher', 4.67, 1], 'the rating rose from 3.67 to 4.67');
  eq(rc.detail, 'The average rating is 4.67 from 6 reviews, against 3.67 before.', 'the rating detail');

  const order = ins.cards.map((c) => c.severity);
  const rank = { warning: 0, good: 1, info: 2 };
  ok(order.every((s, i) => i === 0 || rank[order[i - 1]] <= rank[s]), 'warnings come first, then good news, then information');
  ok(ins.cards.every((c) => ['key', 'severity', 'title', 'detail', 'metric', 'value', 'action_hint'].every((k) => k in c) && c.action_hint.length > 10),
    'every card has a key, severity, title, detail, metric, value and a hint');
  ok(!ins.cards.some((c) => /[!→·]/.test(c.title + c.detail + c.action_hint)), 'no exclamation marks, arrows or middle dots in the wording');
  eq(keys.length, 16, 'sixteen cards: every kind of insight applies to this data');
  eq(ac.severity, 'warning', 'the average order fell by more than five percent');
  ok(ac.title.startsWith('Guests spend ') && ac.title.endsWith(' percent less per order'), 'and the title says so');

  // Branch scope
  const insB2 = await as(O, `select public.get_insights($1, $2, $3, $4)`, [biz, b2, CUR_FROM, CUR_TO]);
  eq([insB2.enough_data, insB2.orders], [true, 6], 'the second branch has six orders');
  const insB1 = await as(O, `select public.get_insights($1, $2, $3, $4)`, [biz, b1, CUR_FROM, CUR_TO]);
  eq(insB1.orders, 24, 'the main branch has twenty four');

  // Too little data
  const tiny = await as(O, `select public.get_insights($1, null, $2, $3)`, [biz, at(0, 0), at(0, 12)]);
  eq([tiny.enough_data, tiny.cards, tiny.minimum_orders], [false, [], 5], 'a short window with fewer than five orders gives no cards');
  const noPrev = await as(O, `select public.get_insights($1, null, $2, $3)`, [biz, PREV_FROM, CUR_FROM]);
  ok(noPrev.enough_data === true, 'the previous week itself has ten orders');
  ok(noPrev.skipped.includes('sales_change') && !noPrev.cards.some((c) => c.key === 'sales_change'), 'with nothing before it, the sales comparison is left out and named');
  ok(noPrev.skipped.includes('slow_dishes') && noPrev.skipped.includes('cancellations') && noPrev.skipped.includes('peak_load'),
    'and so are the ones that need more orders');
  const shortSpan = await as(O, `select public.get_insights($1, null, $2, $3)`, [biz, at(4, 0), at(7, 0)]);
  ok(shortSpan.skipped.includes('best_day') && shortSpan.skipped.includes('best_hour'), 'best day and hour need a week');
  await throws(() => as(O, `select public.get_insights($1, null, $2, $3)`, [biz, CUR_TO, CUR_FROM]), 'a backwards period is refused', 'ends after it starts');

  // =========================================================================
  section('Phase 5 insights: who may look');
  await throws(() => as(WT, `select public.get_insights($1, null, $2, $3)`, [biz, CUR_FROM, CUR_TO]), 'a waiter cannot see insights', 'permission to see reports');
  await throws(() => as(CS, `select public.get_sales_heatmap($1, null, $2, $3)`, [biz, CUR_FROM, CUR_TO]), 'a cashier cannot see the heatmap', 'permission to see reports');
  await throws(() => as(ST, `select public.get_menu_engineering($1, null, $2, $3)`, [biz, CUR_FROM, CUR_TO]), 'a stranger cannot see menu engineering', 'permission to see reports');
  await throws(() => as(O2, `select public.get_tax_summary($1, null, $2, $3)`, [biz, CUR_FROM, CUR_TO]), 'another owner cannot see the tax summary', 'permission to see reports');
  await throws(() => as(WT, `select public.get_orders_ledger($1, null, $2, $3)`, [biz, CUR_FROM, CUR_TO]), 'a waiter cannot open the ledger', 'permission to see reports');
  await throws(() => as(WT, `select public.get_variant_popularity($1, null, $2, $3)`, [biz, CUR_FROM, CUR_TO]), 'a waiter cannot see option popularity', 'permission to see reports');
  await throws(() => anon(`select public.get_insights($1, null, $2, $3)`, [biz, CUR_FROM, CUR_TO]), 'anon cannot call insights', 'permission denied');
  await throws(() => anon(`select public.get_orders_ledger($1, null, $2, $3)`, [biz, CUR_FROM, CUR_TO]), 'anon cannot call the ledger', 'permission denied');
  eq((await as(MG, `select public.get_insights($1, null, $2, $3)`, [biz, CUR_FROM, CUR_TO])).orders, 30, 'a manager sees all branches');
  eq((await as(BM, `select public.get_insights($1, null, $2, $3)`, [biz, CUR_FROM, CUR_TO])).orders, 24, 'a branch manager sees only the branch they work in');
  eq((await as(BM, `select public.get_insights($1, $2, $3, $4)`, [biz, b2, CUR_FROM, CUR_TO])).orders, 0, 'and nothing when asking for another branch');
  eq((await as(O2, `select public.get_insights($1, null, $2, $3)`, [bizY, CUR_FROM, CUR_TO])).orders, 1, 'the other owner sees their own single order');

  // =========================================================================
  section('Phase 5 insights: heatmap');
  const hm = await as(O, `select public.get_sales_heatmap($1, null, $2, $3)`, [biz, CUR_FROM, CUR_TO]);
  eq(hm.cells.length, 168, 'seven weekdays by twenty four hours');
  eq([hm.total_orders, hm.max_orders, hm.timezone], [30, 7, 'Asia/Dhaka'], 'thirty orders and the busiest cell holds seven');
  const cell = (wd, hr) => hm.cells.find((c) => c.weekday === wd && c.hour === hr);
  eq(cell(5, 13).orders, 7, 'Friday 1 PM has seven orders');
  eq(cell(5, 14).orders, 3, 'Friday 2 PM has three');
  eq(cell(4, 13).orders, 4, 'Thursday 1 PM has four');
  eq(cell(1, 3).orders, 0, 'a quiet cell is zero, not missing');
  eq([hm.best.weekday, hm.best.hour, hm.best.orders], [5, 13, 7], 'the best cell');
  eq(hm.weekday_days, [1, 1, 1, 1, 1, 1, 1], 'one of each weekday in a week');
  near(hm.total_sales, sales, 'heatmap sales equal the overview sales');
  eq(hm.cells.reduce((s, c) => s + c.orders, 0), 30, 'the cells add up to the orders');
  const hm4 = await as(O, `select public.get_sales_heatmap($1, null, $2, $3)`, [biz, at(-14, 0), at(14, 0)]);
  eq(hm4.weekday_days, [4, 4, 4, 4, 4, 4, 4], 'four weeks hold four of each weekday');
  const hmEmpty = await as(O, `select public.get_sales_heatmap($1, null, $2, $3)`, [biz, at(30, 0), at(37, 0)]);
  eq([hmEmpty.total_orders, hmEmpty.best, hmEmpty.cells.length], [0, null, 168], 'an empty week has no best cell');
  eq((await as(BM, `select public.get_sales_heatmap($1, null, $2, $3)`, [biz, CUR_FROM, CUR_TO])).total_orders, 24, 'a branch manager sees their branch');

  // Time zones: 20:00 UTC on Monday is Tuesday 02:00 in Dhaka and still Monday 15:00 in New York.
  await mkOrder({ biz: bizNY, branch: ny1, at: '2026-03-02T20:00:00Z', subtotalOnly: 100 });
  const hmNy = await as(O, `select public.get_sales_heatmap($1, null, $2, $3)`, [bizNY, '2026-03-01T00:00:00Z', '2026-03-09T00:00:00Z']);
  eq([hmNy.best.weekday, hmNy.best.hour], [1, 15], 'a New York order is placed on Monday at 3 PM New York time');
  const tzId = await mkOrder({ biz: biz, at: '2026-03-02T20:00:00Z', subtotalOnly: 100 });
  const hmDh = await as(O, `select public.get_sales_heatmap($1, null, $2, $3)`, [biz, '2026-03-02T19:00:00Z', '2026-03-02T21:00:00Z']);
  eq([hmDh.best.weekday, hmDh.best.hour], [2, 2], 'the same instant is Tuesday at 2 AM in Dhaka');
  await q(`delete from public.orders where id = $1`, [tzId]);

  // =========================================================================
  section('Phase 5 insights: menu engineering');
  const me = await as(O, `select public.get_menu_engineering($1, null, $2, $3)`, [biz, CUR_FROM, CUR_TO]);
  eq([me.enough_data, me.minimum_dishes, me.summary.dishes, me.summary.units], [true, 4, 9, 89], 'nine dishes and 89 units were sold');
  near(me.summary.revenue, 16260, 'revenue is the sum of the lines');
  near(me.summary.average_price, 162.22, 'the menu average price is the mean of the dish prices');
  near(me.summary.popularity_threshold_pct, 7.78, 'the popularity bar is 70 percent of an equal share');
  const mi = (name) => me.items.find((i) => i.name_en === name);
  eq(Object.fromEntries(me.items.map((i) => [i.name_en, i.quadrant])), {
    Burger: 'star', Wrap: 'star', Latte: 'workhorse', Salad: 'workhorse', Tea: 'workhorse',
    Pasta: 'puzzle', Cake: 'puzzle', Soup: 'dog', Juice: 'dog' }, 'every dish lands in the expected group');
  eq(me.summary.star + me.summary.workhorse + me.summary.puzzle + me.summary.dog, 9, 'the group counts add up');
  eq([me.summary.star, me.summary.workhorse, me.summary.puzzle, me.summary.dog], [2, 3, 2, 2], 'two stars, three workhorses, two puzzles, two dogs');
  eq([mi('Burger').units, mi('Burger').revenue, mi('Burger').avg_price, mi('Burger').category_en], [30, 7500, 250, 'Mains'], 'Burger numbers and category');
  eq([mi('Latte').units, mi('Latte').revenue, mi('Latte').avg_price], [12, 1560, 130], 'Latte average price includes options');
  near(mi('Burger').units_share, 33.71, 'Burger holds a third of the units');
  near(mi('Burger').revenue_share, 46.13, 'and almost half the revenue');
  eq(me.items[0].name_en, 'Burger', 'items are ordered by revenue');
  eq([me.unsold_count, me.unsold.map((u) => u.name_en)], [1, ['Fries']], 'Fries sold nothing, and the deleted dish is not listed');
  const meSmall = await as(O, `select public.get_menu_engineering($1, null, $2, $3)`, [biz, PREV_FROM, CUR_FROM]);
  ok(meSmall.summary.dishes < 4 && meSmall.enough_data === false, 'fewer than four dishes sold is flagged as not enough data');
  const meB2 = await as(O, `select public.get_menu_engineering($1, $2, $3, $4)`, [biz, b2, CUR_FROM, CUR_TO]);
  ok(meB2.summary.units < me.summary.units && meB2.summary.units > 0, 'one branch sells fewer units');
  ok(!/margin|profit/i.test(JSON.stringify(me)), 'the numbers never talk about margin or profit');

  // =========================================================================
  section('Phase 5 insights: option popularity');
  const vp = await as(O, `select public.get_variant_popularity($1, null, $2, $3)`, [biz, CUR_FROM, CUR_TO]);
  const grp = (item, g) => vp.groups.find((x) => x.item_id === item && x.group_id === g);
  const size = grp(D.latte, 'size');
  eq([size.item_name_en, size.total_chosen, size.options.map((o) => [o.option_id, o.chosen, o.share_pct])],
    ['Latte', 12, [['large', 8, 66.7], ['small', 4, 33.3]]], 'Latte size: eight large, four small');
  near(size.options[0].extra_revenue, 240, 'the large size added 30 on eight cups');
  near(size.options[1].extra_revenue, 0, 'the small size added nothing');
  near(size.options[0].line_revenue, 8 * 130 + 4 * 20, 'line revenue is the total of the lines it was chosen on');
  const milk = grp(D.latte, 'milk');
  eq([milk.total_chosen, milk.options.length, milk.options[0].name_en], [6, 1, 'Oat milk'], 'oat milk was chosen six times');
  near(milk.options[0].extra_revenue, 120, 'oat milk added 20 on six cups');
  const base = grp(D.pasta, 'base');
  eq([base.total_chosen, base.options[0].chosen], [4, 4], 'Pasta base was chosen four times');
  near(base.options[0].extra_revenue, 0, 'an option that replaces the dish price adds no extra revenue');
  eq(vp.total_choices, 12 + 6 + 4, 'all choices are counted');
  eq(vp.groups[0].group_id, 'size', 'groups are ordered by how often they were chosen');
  eq((await as(O, `select public.get_variant_popularity($1, null, $2, $3, 1)`, [biz, CUR_FROM, CUR_TO])).groups.length, 1, 'a limit of one returns one group');
  eq((await as(O, `select public.get_variant_popularity($1, null, $2, $3)`, [biz, at(30, 0), at(37, 0)])).groups, [], 'no orders, no groups');

  // =========================================================================
  section('Phase 5 insights: tax summary');
  const tx = await as(O, `select public.get_tax_summary($1, null, $2, $3)`, [biz, CUR_FROM, CUR_TO]);
  const raw = await one(`select count(*)::int as n, sum(subtotal)::float8 as sub, sum(discount_total)::float8 as disc, sum(service_charge)::float8 as svc,
                                sum(tax_total)::float8 as vat, sum(delivery_charge)::float8 as dlv, sum(total)::float8 as total,
                                sum(amount_refunded)::float8 as refunded,
                                sum(greatest(subtotal - discount_total, 0) + service_charge)::float8 as taxable
                           from public.orders where business_id = $1 and placed_at >= $2 and placed_at < $3
                            and status not in ('cancelled','rejected','pending_payment')`, [biz, CUR_FROM, CUR_TO]);
  eq(tx.totals.orders, 30, 'the tax summary counts the same 30 orders');
  near(tx.totals.subtotal, raw.sub, 'subtotal'); near(tx.totals.discounts, raw.disc, 'discounts');
  near(tx.totals.service_charge, raw.svc, 'service charge'); near(tx.totals.vat, raw.vat, 'VAT');
  near(tx.totals.delivery, raw.dlv, 'delivery'); near(tx.totals.sales, raw.total, 'sales');
  near(tx.totals.refunded, raw.refunded, 'refunds'); near(tx.totals.taxable_sales, raw.taxable, 'taxable sales');
  near(tx.totals.net_after_refunds, raw.total - raw.refunded, 'net after refunds');
  near(tx.totals.net_excl_vat, raw.total - raw.refunded - raw.vat, 'net without VAT');
  near(tx.totals.discounts, 950, 'discounts match the fixtures');
  near(tx.totals.delivery, 150, 'three delivery charges of 50');
  near(tx.totals.refunded, 100, 'one refund of 100');
  // The same numbers as the Phase 4 overview.
  near(tx.totals.sales, ov.totals.sales, 'sales equal the overview'); near(tx.totals.vat, ov.totals.tax, 'VAT equals the overview tax');
  near(tx.totals.service_charge, ov.totals.service_charge, 'service charge equals the overview'); near(tx.totals.discounts, ov.totals.discounts, 'discounts equal the overview');
  eq(tx.by_day.length, 7, 'seven days with orders');
  near(tx.by_day.reduce((s, d) => s + d.vat, 0), raw.vat, 'the days add up to the VAT');
  near(tx.by_day.reduce((s, d) => s + d.sales, 0), raw.total, 'the days add up to the sales');
  eq(tx.by_day[0].date, '2026-03-02', 'days are dates in business time');
  eq(tx.by_day.find((d) => d.date === '2026-03-06').orders, 10, 'ten orders on Friday');
  eq(tx.by_branch.map((b) => [b.name_en, b.orders]), [['Main', 24], ['Second', 6]], 'branches, the larger first');
  near(tx.by_branch.reduce((s, b) => s + b.vat, 0), raw.vat, 'the branches add up to the VAT');
  eq(tx.by_rate.map((r) => [r.tax_label, r.tax_rate, r.tax_mode, r.orders]), [['VAT', 5, 'exclusive', 28], ['Reduced VAT', 2.5, 'exclusive', 2]], 'two tax rates');
  near(tx.by_rate.reduce((s, r) => s + r.vat, 0), raw.vat, 'the rates add up to the VAT');
  eq((await as(BM, `select public.get_tax_summary($1, null, $2, $3)`, [biz, CUR_FROM, CUR_TO])).totals.orders, 24, 'a branch manager sees only their branch');
  const txNy = await as(O, `select public.get_tax_summary($1, null, $2, $3)`, [bizNY, '2026-03-01T00:00:00Z', '2026-03-09T00:00:00Z']);
  eq(txNy.by_day[0].date, '2026-03-02', 'a New York order at 3 PM is dated Monday there');

  // =========================================================================
  section('Phase 5 insights: orders ledger');
  const lg = await as(O, `select public.get_orders_ledger($1, null, $2, $3)`, [biz, CUR_FROM, CUR_TO]);
  eq([lg.total_count, lg.rows.length, lg.has_more, lg.limit, lg.offset, lg.phone_included], [34, 34, false, 500, 0, true],
    'cancelled orders are listed, the one waiting for payment is not');
  ok(lg.rows.every((r, i) => i === 0 || lg.rows[i - 1].placed_at <= r.placed_at), 'rows are in time order');
  const r0 = lg.rows[0];
  eq([r0.local_date, r0.local_time.length, r0.branch_name_en, r0.status, r0.order_type], ['2026-03-02', 5, 'Main', 'completed', 'dine_in'], 'the first row is the first order of Monday');
  eq([r0.payment_methods, r0.cashier, r0.gateway_refs], ['cash', 'Rina Cashier', ''], 'a cash order shows the cashier and no gateway reference');
  const r1 = lg.rows.find((r) => r.order_id === curIds[1]);
  eq([r1.payment_methods, r1.gateway_refs, r1.cashier], ['online', 'BANKREF1', ''], 'an online order shows the bank reference, not the failed attempt');
  const r2 = lg.rows.find((r) => r.order_id === curIds[2]);
  eq([r2.payment_methods, r2.gateway_refs], ['mfs', 'MFS2'], 'a mobile wallet order falls back to the transaction id');
  ok(r0.customer_phone === guest[0].phone, 'a manager sees the guest phone number');
  const cancelled = lg.rows.filter((r) => r.status === 'cancelled');
  eq(cancelled.map((r) => r.cancel_reason).sort(), ['Customer left', 'Customer left', 'Customer left', 'Out of stock'], 'cancelled orders carry the reason');
  near(lg.rows.filter((r) => r.status !== 'cancelled').reduce((s, r) => s + Number(r.total), 0), sales, 'the ledger totals equal the report sales');
  eq(Object.keys(r0).sort(), ['amount_paid', 'amount_refunded', 'branch_id', 'branch_name_bn', 'branch_name_en', 'cancel_reason', 'cashier',
    'customer_name', 'customer_phone', 'delivery_charge', 'discount_total', 'gateway_refs', 'local_date', 'local_time', 'order_id', 'order_no',
    'order_type', 'payment_methods', 'payment_status', 'placed_at', 'service_charge', 'source', 'status', 'subtotal', 'table_name', 'tax_label',
    'tax_total', 'total'], 'the ledger columns');

  const an = await as(AN, `select public.get_orders_ledger($1, null, $2, $3)`, [biz, CUR_FROM, CUR_TO]);
  eq([an.phone_included, an.rows.length, an.rows.every((r) => r.customer_phone === null), an.rows[0].customer_name], [false, 34, true, 'Guest'],
    'someone with reports but not customer contact gets no phone numbers, only the name');
  const bm = await as(BM, `select public.get_orders_ledger($1, null, $2, $3)`, [biz, CUR_FROM, CUR_TO]);
  eq([bm.total_count, bm.rows.every((r) => r.branch_id === b1)], [28, true], 'a branch manager sees only their branch, cancelled orders included');

  const pg1 = await as(O, `select public.get_orders_ledger($1, null, $2, $3, 10, 0)`, [biz, CUR_FROM, CUR_TO]);
  const pg4 = await as(O, `select public.get_orders_ledger($1, null, $2, $3, 10, 30)`, [biz, CUR_FROM, CUR_TO]);
  eq([pg1.rows.length, pg1.has_more, pg1.total_count, pg4.rows.length, pg4.has_more], [10, true, 34, 4, false], 'paging in tens, the last page holds four');
  const all = [];
  for (let off = 0; off < 34; off += 10) {
    all.push(...(await as(O, `select public.get_orders_ledger($1, null, $2, $3, 10, $4)`, [biz, CUR_FROM, CUR_TO, off])).rows.map((r) => r.order_id));
  }
  eq([all.length, new Set(all).size, all.join()], [34, 34, lg.rows.map((r) => r.order_id).join()], 'pages join up with no gap and no repeat');
  eq((await as(O, `select public.get_orders_ledger($1, null, $2, $3, 5000, 0)`, [biz, CUR_FROM, CUR_TO])).limit, 1000, 'a page is 1000 rows at most');
  eq((await as(O, `select public.get_orders_ledger($1, null, $2, $3, 0, -5)`, [biz, CUR_FROM, CUR_TO])).limit, 1, 'a page is at least one row');
  eq((await as(O, `select public.get_orders_ledger($1, $2, $3, $4)`, [biz, b2, CUR_FROM, CUR_TO])).total_count, 6, 'filtering by branch');
  await throws(() => as(O, `select public.get_orders_ledger($1, null, $2, $3)`, [bizY, CUR_FROM, CUR_TO]), 'the owner of another business cannot open this ledger', 'permission to see reports');

  section('Phase 5 insights: order lines ledger');
  const ll = await as(O, `select public.get_order_lines_ledger($1, null, $2, $3, 1000, 0)`, [biz, CUR_FROM, CUR_TO]);
  const lineCount = await val(`select count(*)::int from public.order_items i join public.orders o on o.id = i.order_id
                                where o.business_id = $1 and o.placed_at >= $2 and o.placed_at < $3 and o.status <> 'pending_payment'`, [biz, CUR_FROM, CUR_TO]);
  eq([ll.total_count, ll.rows.length], [lineCount, lineCount], 'one row per order line');
  const latteLine = ll.rows.find((r) => r.name_en === 'Latte');
  eq([latteLine.options_text, latteLine.quantity, latteLine.local_date], ['size: Large; milk: Oat milk', 1, '2026-03-02'], 'options are written out in one cell');
  const pastaLine = ll.rows.find((r) => r.name_en === 'Pasta' && r.options_text !== '');
  eq(pastaLine.options_text, 'base: Penne', 'an option group is named');
  const llPaged = await as(O, `select public.get_order_lines_ledger($1, null, $2, $3, 25, 25)`, [biz, CUR_FROM, CUR_TO]);
  eq([llPaged.rows.length, llPaged.has_more, llPaged.offset], [25, true, 25], 'lines can be paged too');
  await throws(() => as(WT, `select public.get_order_lines_ledger($1, null, $2, $3)`, [biz, CUR_FROM, CUR_TO]), 'a waiter cannot open the lines ledger', 'permission to see reports');
  eq((await as(BM, `select public.get_order_lines_ledger($1, null, $2, $3, 1000, 0)`, [biz, CUR_FROM, CUR_TO])).rows.every((r) => r.branch_name_en === 'Main'), true,
    'a branch manager sees lines of their branch only');

  // =========================================================================
  section('Phase 5 insights: schedules, saving');
  const save = (uid, args) => as(uid, `select public.save_report_schedule($1, $2, $3, $4, $5, $6, $7, $8::text[], $9::jsonb, $10, $11)`,
    [args.biz ?? biz, args.id ?? null, args.name ?? 'Monday summary', args.freq ?? 'weekly', args.hour ?? 8, 'weekday' in args ? args.weekday : 1,
     args.dom ?? null, args.to ?? ['boss@example.com', 'accountant@example.com'], JSON.stringify(args.include ?? ['sales', 'top_items']),
     args.branch ?? null, args.active ?? true]);
  const s1 = await save(O, {});
  eq([s1.name, s1.frequency, s1.send_hour, s1.weekday, s1.day_of_month, s1.is_active, s1.branch_id, s1.last_sent_at], ['Monday summary', 'weekly', 8, 1, null, true, null, null], 'a weekly schedule is saved');
  eq([s1.recipients, s1.include], [['boss@example.com', 'accountant@example.com'], ['sales', 'top_items']], 'recipients and sections');
  ok(!!s1.next_run_at && new Date(s1.next_run_at) > new Date(), 'the next run is in the future');
  const nextLocal = await val(`select to_char($1::timestamptz at time zone 'Asia/Dhaka', 'ID HH24:MI')`, [s1.next_run_at]);
  eq(nextLocal, '1 08:00', 'and falls on a Monday at 8:00 business time');

  const d1 = await save(MG, { name: 'Daily numbers', freq: 'daily', hour: 22, weekday: 3, dom: 9, to: ['  Chef@Example.COM ', 'chef@example.com', ''], include: ['insights', 'sales', 'sales'] });
  eq([d1.frequency, d1.weekday, d1.day_of_month, d1.recipients, d1.include], ['daily', null, null, ['chef@example.com'], ['sales', 'insights']],
    'a daily schedule drops weekday and day, lowercases and de-duplicates emails and orders sections');
  const m1 = await save(O, { name: 'Month end', freq: 'monthly', hour: 7, weekday: null, dom: 5, include: ['sales', 'payments', 'cancellations', 'customers'] });
  eq([m1.frequency, m1.day_of_month, m1.weekday], ['monthly', 5, null], 'a monthly schedule');
  eq((await save(O, { name: 'Blank sections', include: [] })).include, ['sales'], 'no sections means the sales headline');

  await throws(() => save(O, { name: 'x' }), 'a one letter name is refused', '2 to 80');
  await throws(() => save(O, { freq: 'hourly' }), 'an unknown frequency is refused', 'daily, weekly or monthly');
  await throws(() => save(O, { hour: 24 }), 'hour 24 is refused', '0 to 23');
  await throws(() => save(O, { hour: -1 }), 'a negative hour is refused', '0 to 23');
  await throws(() => save(O, { weekday: 8 }), 'weekday 8 is refused', 'weekday');
  await throws(() => save(O, { weekday: null }), 'a weekly digest needs a weekday', 'weekday');
  await throws(() => save(O, { freq: 'monthly', dom: 29 }), 'day 29 is refused', '1 to 28');
  await throws(() => save(O, { freq: 'monthly', dom: null }), 'a monthly digest needs a day', '1 to 28');
  await throws(() => save(O, { to: [] }), 'no recipients is refused', 'at least one');
  await throws(() => save(O, { to: ['not-an-email'] }), 'a bad email is refused', 'Check the email');
  await throws(() => save(O, { to: ['a@b'] }), 'an email without a domain suffix is refused', 'Check the email');
  await throws(() => save(O, { to: ['a1@example.com', 'a2@example.com', 'a3@example.com', 'a4@example.com', 'a5@example.com', 'a6@example.com'] }), 'six recipients are refused', '5 people');
  await throws(() => save(O, { include: ['sales', 'secrets'] }), 'an unknown section is refused', 'Unknown report section');
  await throws(() => as(O, `select public.save_report_schedule($1, null, 'Bad include', 'daily', 8, null, null, array['a@example.com'], '{"x":1}'::jsonb)`, [biz]), 'sections must be a list', 'what the digest should include');
  await throws(() => save(WT, {}), 'a waiter cannot create a schedule', 'permission to see reports');
  await throws(() => save(ST, {}), 'a stranger cannot create a schedule', 'permission to see reports');
  await throws(() => anon(`select public.save_report_schedule($1, null, 'Anon', 'daily', 8, null, null, array['a@example.com'], '["sales"]'::jsonb)`, [biz]), 'anon cannot', 'permission denied');
  await throws(() => save(O, { branch: y1 }), 'a branch of another business is refused', 'Branch not found');

  // Branch rules
  const sb1 = await save(BM, { name: 'Main branch only', branch: b1 });
  eq([sb1.branch_id, sb1.branch_name_en], [b1, 'Main'], 'a branch manager may schedule their own branch');
  await throws(() => save(BM, { name: 'Everything', branch: null }), 'but not the whole business', 'every branch');
  await throws(() => save(BM, { name: 'Other branch', branch: b2 }), 'nor a branch they cannot open', 'Branch not found');
  const listBm = await as(BM, `select public.list_report_schedules($1)`, [biz]);
  eq(listBm.map((s) => s.name), ['Main branch only'], 'the branch manager sees only the schedule that covers their branch');
  const listO = await as(O, `select public.list_report_schedules($1)`, [biz]);
  eq(listO.map((s) => s.name), ['Monday summary', 'Daily numbers', 'Month end', 'Blank sections', 'Main branch only'], 'the owner sees all of them in creation order');
  eq((await as(MG, `select public.list_report_schedules($1)`, [biz])).length, 5, 'a manager sees all of them');
  await throws(() => as(WT, `select public.list_report_schedules($1)`, [biz]), 'a waiter cannot list them', 'permission to see reports');
  eq(await as(O2, `select public.list_report_schedules($1)`, [bizY]), [], 'another business has none');
  await throws(() => as(O2, `select public.list_report_schedules($1)`, [biz]), 'another owner cannot list ours', 'permission to see reports');

  // Editing
  const e1 = await save(O, { id: s1.id, name: 'Monday summary v2', hour: 9, to: ['boss@example.com'] });
  eq([e1.id, e1.name, e1.send_hour, e1.recipients], [s1.id, 'Monday summary v2', 9, ['boss@example.com']], 'a schedule can be edited');
  await throws(() => save(O, { id: s1.id, biz: bizY, name: 'Hijack' }), 'a schedule cannot be edited through another business', 'permission to see reports');
  await throws(() => save(O2, { id: s1.id, biz: bizY, name: 'Hijack' }), 'nor by the owner of another business', 'Schedule not found');
  await throws(() => save(BM, { id: s1.id, name: 'Not mine' }), 'a branch manager cannot edit a whole business schedule', 'every branch');
  await throws(() => save(BM, { id: s1.id, name: 'Not mine', branch: b1 }), 'nor take it over by naming their branch', 'Schedule not found');
  eq(await val(`select count(*)::int from public.report_schedules where business_id = $1`, [biz]), 5, 'nothing was added by the failed attempts');
  const off = await as(O, `select public.set_report_schedule_active($1, $2, false)`, [biz, d1.id]);
  eq(off.is_active, false, 'a schedule can be switched off');
  eq(off.next_run_at, null, 'and then has no next run');
  const on = await as(O, `select public.set_report_schedule_active($1, $2, true)`, [biz, d1.id]);
  eq(on.is_active, true, 'and back on');
  await throws(() => as(BM, `select public.set_report_schedule_active($1, $2, false)`, [biz, d1.id]), 'a branch manager cannot switch a business wide schedule', 'Schedule not found');
  await throws(() => as(WT, `select public.set_report_schedule_active($1, $2, false)`, [biz, d1.id]), 'a waiter cannot switch one', 'permission to see reports');
  await throws(() => as(O, `select public.set_report_schedule_active($1, gen_random_uuid(), false)`, [biz]), 'an unknown schedule', 'Schedule not found');
  await throws(() => as(BM, `select public.delete_report_schedule($1, $2)`, [biz, s1.id]), 'a branch manager cannot delete a business wide schedule', 'Schedule not found');
  await as(O, `select public.delete_report_schedule($1, $2)`, [biz, m1.id]);
  eq((await as(O, `select public.list_report_schedules($1)`, [biz])).length, 4, 'a schedule can be deleted');
  await throws(() => as(O, `select public.delete_report_schedule($1, $2)`, [biz, m1.id]), 'twice is an error', 'Schedule not found');
  const logged = await val(`select count(*)::int from public.staff_activity where business_id = $1 and action like 'report_schedule.%'`, [biz]);
  ok(logged >= 8, 'saving, switching and deleting are logged');
  ok(!(await val(`select bool_or(summary like '%@%') from public.staff_activity where business_id = $1 and action like 'report_schedule.%'`, [biz])), 'the log never holds an email address');
  await throws(() => as(O, `select count(*)::int from public.report_schedules`), 'the table cannot be read directly', 'permission denied');

  // The limit
  const bizL = await mkBiz(O, 'p5e-limit', 'P5E Limit');
  await mkBranch(O, bizL, 'p5e-limit-main', 'Limit Main');
  for (let i = 0; i < 20; i++) await save(O, { biz: bizL, name: `Schedule ${i}` });
  await throws(() => save(O, { biz: bizL, name: 'One too many' }), 'a business can have 20 schedules', 'up to 20');

  // =========================================================================
  section('Phase 5 insights: timing of a schedule');
  const slot = (freq, hour, wd, dom, now, tz = 'Asia/Dhaka') => val(
    `select to_char(public._schedule_slot($1, $2, $3, $4, $5, $6::timestamptz) at time zone $5, 'YYYY-MM-DD HH24:MI')`, [freq, hour, wd, dom, tz, now]);
  const next = (freq, hour, wd, dom, now, tz = 'Asia/Dhaka') => val(
    `select to_char(public._schedule_next($1, $2, $3, $4, $5, $6::timestamptz) at time zone $5, 'YYYY-MM-DD HH24:MI')`, [freq, hour, wd, dom, tz, now]);
  // Wednesday 11 March 2026, 10:00 in Dhaka
  const wed10 = '2026-03-11T10:00:00+06:00';
  eq(await slot('daily', 8, null, null, wed10), '2026-03-11 08:00', 'daily at 8 before 10 is today at 8');
  eq(await slot('daily', 12, null, null, wed10), '2026-03-10 12:00', 'daily at 12 has not happened today, so it is yesterday at 12');
  eq(await slot('weekly', 8, 1, null, wed10), '2026-03-09 08:00', 'weekly on Monday is the Monday just gone');
  eq(await slot('weekly', 8, 3, null, wed10), '2026-03-11 08:00', 'weekly on Wednesday at 8 is this morning');
  eq(await slot('weekly', 12, 3, null, wed10), '2026-03-04 12:00', 'weekly on Wednesday at 12 is last week');
  eq(await slot('weekly', 8, 5, null, wed10), '2026-03-06 08:00', 'weekly on Friday is the Friday just gone');
  eq(await slot('monthly', 5, null, 5, wed10), '2026-03-05 05:00', 'monthly on the 5th is this month');
  eq(await slot('monthly', 5, null, 20, wed10), '2026-02-20 05:00', 'monthly on the 20th is last month');
  eq(await slot('monthly', 5, null, 1, '2026-01-01T00:30:00+06:00'), '2025-12-01 05:00', 'before the first slot of the year it is last December');
  eq(await next('daily', 8, null, null, wed10), '2026-03-12 08:00', 'next daily');
  eq(await next('weekly', 8, 1, null, wed10), '2026-03-16 08:00', 'next weekly');
  eq(await next('monthly', 5, null, 5, wed10), '2026-04-05 05:00', 'next monthly');
  eq(await slot('daily', 8, null, null, '2026-03-11T19:30:00Z', 'America/New_York'), '2026-03-11 08:00', 'time zones are honoured');

  // =========================================================================
  section('Phase 5 insights: queueing the digests');
  await throws(() => as(O, `select public.run_due_report_schedules()`), 'a signed in person cannot run the job', 'permission denied');
  await throws(() => anon(`select public.run_due_report_schedules()`), 'anon cannot run the job', 'permission denied');
  await q(`delete from public.report_schedules`);
  await q(`delete from public.notification_outbox`);

  const wk = await save(O, { name: 'Weekly review', freq: 'weekly', hour: 8, weekday: 1,
    to: ['boss@example.com', 'accountant@example.com'], include: ['sales', 'top_items', 'payments', 'cancellations', 'customers', 'insights'] });
  const dl = await save(O, { name: 'Daily b2', freq: 'daily', hour: 9, to: ['b2@example.com'], branch: b2, include: ['sales'] });
  const off1 = await save(O, { name: 'Switched off', freq: 'daily', hour: 9, to: ['off@example.com'], active: false });
  await q(`update public.report_schedules set starts_after = '2020-01-01'`);
  // Monday 9 March 2026, 09:30 Dhaka: the weekly slot of 08:00 and the daily slot of 09:00 have just passed.
  const mon0830 = '2026-03-09T09:30:00+06:00';
  const run1 = await svc(() => val(`select public.run_due_report_schedules($1::timestamptz)`, [mon0830]));
  eq([run1.checked, run1.due, run1.queued], [2, 2, 3], 'two active schedules are due, three emails queued, the one that is off is ignored');
  const rows = await q(`select recipient, channel, template, locale, status, order_id, payload from public.notification_outbox order by recipient`);
  eq(rows.map((r) => [r.recipient, r.channel, r.template, r.status, r.order_id]), [
    ['accountant@example.com', 'email', 'report_digest', 'pending', null],
    ['b2@example.com', 'email', 'report_digest', 'pending', null],
    ['boss@example.com', 'email', 'report_digest', 'pending', null]], 'one pending outbox row per recipient, with no order');
  eq(rows[0].locale, 'bn', 'the locale is the default language of the business');

  const wp = rows[0].payload;
  eq([wp.kind, wp.schedule_name, wp.business_name, wp.branch_name, wp.currency, wp.period_from, wp.period_to],
    ['weekly', 'Weekly review', 'P5E Cafe', null, 'BDT', '2026-03-02', '2026-03-08'], 'the weekly digest covers the seven days before the slot day');
  eq(wp.sections, ['sales', 'top_items', 'payments', 'cancellations', 'customers', 'insights'], 'and carries the chosen sections');
  eq([wp.totals.orders, wp.previous.orders], [30, 10], 'thirty orders against ten the week before');
  near(wp.totals.sales, sales, 'the digest sales equal the report sales');
  near(wp.previous.sales, prevSales, 'and the previous sales too');
  eq(wp.top_items[0], { name_en: 'Burger', name_bn: null, quantity: 30, revenue: 7500 }, 'the top dish');
  eq(wp.top_items.length, 5, 'five top dishes');
  eq(wp.payments.map((p) => p.method).sort(), ['cash', 'mfs', 'online'], 'the three payment methods used in the period');
  ok(wp.payments.every((p, i) => i === 0 || wp.payments[i - 1].collected >= p.collected), 'largest first');
  eq([wp.cancellations.cancelled, wp.cancellations.top_reason], [4, 'Customer left'], 'cancellations');
  eq(wp.customers, { active: 12, new: 8, returning: 4 }, 'customers');
  eq(wp.insights.length, 3, 'the top three insights');
  eq(wp.insights[0].severity, 'warning', 'warnings first');
  ok(wp.insights.every((i) => i.title && i.detail), 'each insight has a title and detail');
  const bp = rows[1].payload;
  eq([bp.kind, bp.branch_name, bp.period_from, bp.period_to], ['daily', 'Second', '2026-03-08', '2026-03-08'], 'the daily digest covers yesterday');
  await runInsightsEdge(ctx, wp);
  section('Phase 5 insights: queueing the digests, continued');
  eq(Object.keys(bp).includes('top_items'), false, 'sections that were not chosen are not in the payload');
  eq([bp.totals.orders, bp.previous.orders], [1, 1], 'one order on Sunday and one on Saturday in the second branch');

  const after = await q(`select name, last_sent_at from public.report_schedules order by name`);
  eq(after.map((r) => [r.name, r.last_sent_at !== null]), [['Daily b2', true], ['Switched off', false], ['Weekly review', true]], 'sent schedules are stamped');
  const again = await svc(() => val(`select public.run_due_report_schedules($1::timestamptz)`, [mon0830]));
  eq([again.due, again.queued], [0, 0], 'running the job again sends nothing');
  const later = await svc(() => val(`select public.run_due_report_schedules($1::timestamptz)`, ['2026-03-09T09:45:00+06:00']));
  eq(later.due, 0, 'nor a few minutes later');
  const tue = await svc(() => val(`select public.run_due_report_schedules($1::timestamptz)`, ['2026-03-10T09:05:00+06:00']));
  eq([tue.due, tue.queued, tue.schedules], [1, 1, [dl.id]], 'the next morning only the daily schedule is due');
  eq(await val(`select max(payload ->> 'period_from') from public.notification_outbox where recipient = 'b2@example.com'`), '2026-03-09', 'and it covers Monday');
  const missed = await svc(() => val(`select public.run_due_report_schedules($1::timestamptz)`, ['2026-03-20T12:00:00+06:00']));
  eq([missed.due, missed.queued], [2, 3], 'after a long pause each schedule sends once, not once per missed slot');

  // Monthly digest: the previous calendar month
  await q(`delete from public.report_schedules`);
  await q(`delete from public.notification_outbox`);
  const mo = await save(O, { name: 'Monthly', freq: 'monthly', hour: 7, weekday: null, dom: 3, to: ['m@example.com'], include: ['sales'] });
  await q(`update public.report_schedules set starts_after = '2020-01-01'`);
  const runM = await svc(() => val(`select public.run_due_report_schedules($1::timestamptz)`, ['2026-03-03T07:10:00+06:00']));
  eq(runM.queued, 1, 'the monthly digest is due on the 3rd at 7');
  const mp = await val(`select payload from public.notification_outbox where recipient = 'm@example.com'`);
  eq([mp.kind, mp.period_from, mp.period_to], ['monthly', '2026-02-01', '2026-02-28'], 'and covers February');
  eq([mp.totals.orders, mp.previous.orders], [9, 0], 'nine orders in February (the previous week of the fixtures, minus the one on 1 March) and none in January');

  // Sending: the dispatcher renders a queued digest with the digest renderer and sends it by email only.
  const fnBase = '../../supabase/functions/_shared/';
  const dispatchMod = await import(`${fnBase}dispatch.ts`);
  const reportsMod = await import(`${fnBase}reports.ts`);
  const mailMod = await import(`${fnBase}email.ts`);
  const smsMod = await import(`${fnBase}sms.ts`);
  const rpcDb = {
    async rpc(name, args) {
      const keys = Object.keys(args);
      const sql = `select public.${name}(${keys.map((k, i) => `${k} => $${i + 1}`).join(', ')}) as r`;
      try {
        return { data: (await svc(() => one(sql, keys.map((k) => args[k])))).r, error: null };
      } catch (e) {
        return { data: null, error: { message: e.message } };
      }
    },
  };
  const mailLog = [];
  const smsLog = [];
  const providers = async (url, init = {}) => {
    const reply = (status0, body) => ({ ok: status0 >= 200 && status0 < 300, status: status0, text: async () => body, json: async () => JSON.parse(body) });
    if (url === 'https://api.resend.com/emails') { mailLog.push(JSON.parse(init.body)); return reply(200, '{"id":"1"}'); }
    if (url.startsWith('https://sms.example/api')) { smsLog.push(init.body); return reply(200, '{}'); }
    throw new Error(`unexpected request to ${url}`);
  };
  const env = (o) => (k) => o[k];
  const ddeps = { db: rpcDb, fetch: providers, appBaseUrl: 'https://menu.example.com', sms: null,
    email: mailMod.loadEmailConfig(env({ RESEND_API_KEY: 'rk', EMAIL_FROM: 'P5E Cafe <reports@example.com>' })) };
  const digestRow = await one(`select locale from public.notification_outbox where recipient = 'm@example.com'`);
  const sumD = await dispatchMod.dispatchNotifications(ddeps, 20);
  eq(sumD, { claimed: 1, sent: 1, failed: 0 }, 'sending: the queued digest is sent');
  eq([mailLog.length, mailLog[0]?.to, mailLog[0]?.from], [1, ['m@example.com'], 'P5E Cafe <reports@example.com>'], 'sending: it goes out by email through the provider');
  const monthWord = digestRow.locale === 'bn' ? 'মাসিক রিপোর্ট' : 'Monthly report';
  ok(mailLog[0].subject.includes(monthWord) && mailLog[0].html.includes(monthWord) && mailLog[0].text.length > 40,
    'sending: subject, html and text come from the digest renderer, in the language of the business');
  eq(await val(`select status from public.notification_outbox where recipient = 'm@example.com'`), 'sent', 'sending: the row is marked sent');
  eq(await dispatchMod.dispatchNotifications(ddeps, 20), { claimed: 0, sent: 0, failed: 0 }, 'sending: nothing is sent twice');

  // A digest is never sent as an SMS, and a payload without totals is never sent at all.
  const queueDigest = (channel, recipient, payload) => q(
    `insert into public.notification_outbox (business_id, order_id, channel, recipient, template, locale, payload)
     values ($1, null, $2, $3, 'report_digest', 'en', $4::jsonb)`, [biz, channel, recipient, JSON.stringify(payload)]);
  await queueDigest('sms', '01711000099', mp);
  await queueDigest('email', 'empty@example.com', { kind: 'daily' });
  mailLog.length = 0;
  const smsDeps = { ...ddeps, sms: smsMod.loadSmsConfig(env({ SMS_API_URL: 'https://sms.example/api', SMS_API_KEY: 'K', SMS_SENDER_ID: 'EZ' })) };
  const sumBad = await dispatchMod.dispatchNotifications(smsDeps, 20);
  eq([sumBad.claimed, sumBad.sent, sumBad.failed, mailLog.length, smsLog.length], [2, 0, 2, 0, 0], 'sending: an SMS digest and an empty digest are both refused and nothing leaves');
  eq(await q(`select recipient, status, last_error from public.notification_outbox where status <> 'sent' order by recipient`),
    [{ recipient: '01711000099', status: 'pending', last_error: 'Report digests are sent by email only' },
     { recipient: 'empty@example.com', status: 'pending', last_error: 'Unknown message template: report_digest' }],
    'sending: each refusal is written to the row so it can be seen and retried');
  await q(`delete from public.notification_outbox`);

  // The scheduler wrapper
  const ranD = await reportsMod.runDueReportSchedules(rpcDb);
  // The wrapper runs at the real time, months after the fixtures, so the monthly schedule is due again.
  eq([ranD.checked, ranD.due, ranD.queued, ranD.schedules.length], [1, 1, 1, 1], 'scheduler: the wrapper reports what the database did');
  const ranAgain = await reportsMod.runDueReportSchedules(rpcDb);
  eq([ranAgain.due, ranAgain.queued], [0, 0], 'scheduler: running it twice queues nothing the second time');
  await q(`delete from public.notification_outbox`);
  await throws(() => reportsMod.runDueReportSchedules({ rpc: async () => ({ data: null, error: { message: 'boom' } }) }),
    'scheduler: a database error is raised, not hidden', 'Could not run');

  // A new schedule never sends a slot that has already passed, and editing the timing does not either.
  await q(`delete from public.report_schedules`);
  await q(`delete from public.notification_outbox`);
  const fresh = await save(O, { name: 'Fresh', freq: 'daily', hour: 0, to: ['f@example.com'] });
  const runF = await svc(() => val(`select public.run_due_report_schedules(now())`));
  eq(runF.due, 0, 'a schedule created just now waits for its next slot');
  await q(`update public.report_schedules set starts_after = '2020-01-01', last_sent_at = now() - interval '3 days' where id = $1`, [fresh.id]);
  await save(O, { id: fresh.id, name: 'Fresh', freq: 'daily', hour: 1, to: ['f@example.com'] });
  const runE = await svc(() => val(`select public.run_due_report_schedules(now())`));
  eq(runE.due, 0, 'changing the time moves the start, so nothing old is sent');
  await as(O, `select public.set_report_schedule_active($1, $2, false)`, [biz, fresh.id]);
  await q(`update public.report_schedules set starts_after = '2020-01-01' where id = $1`, [fresh.id]);
  await as(O, `select public.set_report_schedule_active($1, $2, true)`, [biz, fresh.id]);
  ok(new Date(await val(`select starts_after from public.report_schedules where id = $1`, [fresh.id])) > new Date('2025-01-01'),
    'switching a schedule back on moves its start forward');
  const runS = await svc(() => val(`select public.run_due_report_schedules(now())`));
  eq(runS.due, 0, 'so a schedule that was off does not send what it missed');

  // =========================================================================
  section('Phase 5 insights: privileges');
  const internal = ['_ins_money', '_ins_pct', '_ins_hour', '_ins_weekday', '_ins_names', '_ins_card', '_ins_orders', '_ins_lines', '_insights_core',
    '_schedule_slot', '_schedule_next', '_schedule_visible', '_schedule_json', '_report_digest'];
  for (const fn of internal) {
    const can = await val(`select has_function_privilege('authenticated', p.oid, 'execute') or has_function_privilege('anon', p.oid, 'execute')
                             from pg_proc p where p.proname = $1 and p.pronamespace = 'public'::regnamespace limit 1`, [fn]);
    eq(can, false, `${fn} is not callable by clients`);
  }
  const staff = ['get_insights', 'get_sales_heatmap', 'get_menu_engineering', 'get_variant_popularity', 'get_tax_summary', 'get_orders_ledger',
    'get_order_lines_ledger', 'list_report_schedules', 'save_report_schedule', 'set_report_schedule_active', 'delete_report_schedule'];
  for (const fn of staff) {
    const r = await one(`select has_function_privilege('authenticated', p.oid, 'execute') as a, has_function_privilege('anon', p.oid, 'execute') as n
                           from pg_proc p where p.proname = $1 and p.pronamespace = 'public'::regnamespace limit 1`, [fn]);
    eq([r.a, r.n], [true, false], `${fn} is for signed in staff only`);
  }
  const jobRow = await one(`select has_function_privilege('service_role', p.oid, 'execute') as s, has_function_privilege('authenticated', p.oid, 'execute') as a
                              from pg_proc p where p.proname = 'run_due_report_schedules' and p.pronamespace = 'public'::regnamespace`);
  eq([jobRow.s, jobRow.a], [true, false], 'the job is for the service role only');
}
