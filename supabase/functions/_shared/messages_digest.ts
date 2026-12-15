// Scheduled report digests: one email per recipient, with a short SMS line, in Bangla or English.
//
// The database builds the numbers (run_due_report_schedules in the Phase 5 insights migration) and queues
// one notification_outbox row per recipient with the template 'report_digest' and the payload described
// by DigestPayload. This file only turns that payload into words. It has no network access and no
// dependencies besides the helpers of messages.ts, so it can be tested in Node.
//
// Hooking it up (done by the integrator, see docs/phase5/wiring/slice_e.md): in dispatch.ts, when the
// template is DIGEST_TEMPLATE call renderDigest(locale, payload, appBaseUrl) instead of renderMessage,
// and send only the email channel.
//
// The text of insight cards comes from the database in English. A Bangla digest therefore shows those
// lines in English; every other line is translated here.

import type { Locale, Rendered } from './messages.ts';
import { escapeHtml, formatMoney, toBanglaDigits } from './messages.ts';

export const DIGEST_TEMPLATE = 'report_digest';

export type DigestKind = 'daily' | 'weekly' | 'monthly';

export interface DigestTotals {
  orders?: number | string;
  sales?: number | string;
  average_order?: number | string;
  discounts?: number | string;
  tax?: number | string;
  cancelled?: number | string;
  refunded?: number | string;
}

export interface DigestPayload {
  kind?: DigestKind | string;
  schedule_name?: string | null;
  business_name?: string | null;
  business_name_bn?: string | null;
  branch_name?: string | null;
  currency?: string | null;
  timezone?: string | null;
  // Local calendar dates of the first and the last day covered, as YYYY-MM-DD
  period_from?: string | null;
  period_to?: string | null;
  sections?: string[];
  totals?: DigestTotals;
  previous?: DigestTotals;
  top_items?: Array<{ name_en?: string | null; name_bn?: string | null; quantity?: number | string; revenue?: number | string }>;
  payments?: Array<{ method?: string; collected?: number | string; refunded?: number | string }>;
  cancellations?: { cancelled?: number | string; cancelled_value?: number | string; top_reason?: string | null };
  customers?: { active?: number | string; new?: number | string; returning?: number | string };
  insights?: Array<{ severity?: string; title?: string; detail?: string }>;
}

const MAX_ITEMS = 5;
const MAX_INSIGHTS = 3;

const KIND_LABEL: Record<DigestKind, { en: string; bn: string }> = {
  daily: { en: 'Daily report', bn: 'দৈনিক রিপোর্ট' },
  weekly: { en: 'Weekly report', bn: 'সাপ্তাহিক রিপোর্ট' },
  monthly: { en: 'Monthly report', bn: 'মাসিক রিপোর্ট' },
};

const METHOD_LABEL: Record<string, { en: string; bn: string }> = {
  cash: { en: 'Cash', bn: 'নগদ' },
  card: { en: 'Card', bn: 'কার্ড' },
  mfs: { en: 'Mobile wallet', bn: 'মোবাইল ওয়ালেট' },
  online: { en: 'Online', bn: 'অনলাইন' },
  other: { en: 'Other', bn: 'অন্যান্য' },
};

const SEVERITY_LABEL: Record<string, { en: string; bn: string }> = {
  warning: { en: 'Needs attention', bn: 'নজর দিন' },
  good: { en: 'Good news', bn: 'ভালো খবর' },
  info: { en: 'Worth knowing', bn: 'জেনে রাখুন' },
};

const SEVERITY_COLOR: Record<string, string> = { warning: '#b4531a', good: '#1f7a4a', info: '#4a5568' };

const num = (v: number | string | undefined | null): number => {
  const n = Number(v ?? 0);
  return Number.isFinite(n) ? n : 0;
};

const digits = (s: string, locale: Locale): string => (locale === 'bn' ? toBanglaDigits(s) : s);

/** A count such as 1,234. Bangla digits for Bangla. */
export function formatCount(v: number | string | undefined | null, locale: Locale): string {
  return digits(new Intl.NumberFormat('en-IN', { maximumFractionDigits: 0 }).format(num(v)), locale);
}

/** Money in the currency of the business. Taka uses the same format as every other message. */
export function formatDigestMoney(v: number | string | undefined | null, currency: string | null | undefined, locale: Locale): string {
  const code = (currency ?? 'BDT').toUpperCase();
  if (code === 'BDT') return formatMoney(v as number | string, locale);
  const n = num(v);
  const body = new Intl.NumberFormat('en-US', {
    minimumFractionDigits: Number.isInteger(n) ? 0 : 2,
    maximumFractionDigits: 2,
  }).format(n);
  return `${code} ${digits(body, locale)}`;
}

/**
 * The change from the previous period as words, or null when there is nothing to compare with.
 * Under half a percent is called steady, so a digest never says "up 0 percent".
 */
export function changeText(current: number | string | undefined, previous: number | string | undefined, locale: Locale): string | null {
  const prev = num(previous);
  if (!(prev > 0)) return null;
  const pct = ((num(current) - prev) * 100) / prev;
  const rounded = Math.round(Math.abs(pct));
  if (rounded < 1) return locale === 'bn' ? 'আগের সময়ের মতোই' : 'steady';
  const text = digits(String(rounded), locale);
  if (locale === 'bn') return pct > 0 ? `আগের চেয়ে ${text} শতাংশ বেশি` : `আগের চেয়ে ${text} শতাংশ কম`;
  return pct > 0 ? `up ${text} percent` : `down ${text} percent`;
}

const MONTHS_EN = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
const MONTHS_BN = ['জানুয়ারি', 'ফেব্রুয়ারি', 'মার্চ', 'এপ্রিল', 'মে', 'জুন', 'জুলাই', 'আগস্ট', 'সেপ্টেম্বর', 'অক্টোবর', 'নভেম্বর', 'ডিসেম্বর'];

function parseDate(s: string | null | undefined): { y: number; m: number; d: number } | null {
  const match = /^(\d{4})-(\d{2})-(\d{2})$/.exec((s ?? '').trim());
  if (!match) return null;
  const y = Number(match[1]);
  const m = Number(match[2]);
  const d = Number(match[3]);
  if (m < 1 || m > 12 || d < 1 || d > 31) return null;
  return { y, m, d };
}

function dateText(p: { y: number; m: number; d: number }, locale: Locale, withYear: boolean): string {
  const month = (locale === 'bn' ? MONTHS_BN : MONTHS_EN)[p.m - 1];
  const day = digits(String(p.d), locale);
  const year = digits(String(p.y), locale);
  return withYear ? `${day} ${month} ${year}` : `${day} ${month}`;
}

/** "8 Mar 2026" for one day, "2 Mar to 8 Mar 2026" for a range inside a year, both years when they differ. */
export function periodText(from: string | null | undefined, to: string | null | undefined, locale: Locale): string {
  const a = parseDate(from);
  const b = parseDate(to);
  if (!a && !b) return '';
  if (a && (!b || (a.y === b.y && a.m === b.m && a.d === b.d))) return dateText(a, locale, true);
  if (!a && b) return dateText(b, locale, true);
  const start = a as { y: number; m: number; d: number };
  const end = b as { y: number; m: number; d: number };
  const joiner = locale === 'bn' ? ' থেকে ' : ' to ';
  return `${dateText(start, locale, start.y !== end.y)}${joiner}${dateText(end, locale, true)}`;
}

function kindOf(p: DigestPayload): DigestKind {
  return p.kind === 'daily' || p.kind === 'monthly' ? p.kind : 'weekly';
}

function businessName(locale: Locale, p: DigestPayload): string {
  const name = locale === 'bn' ? (p.business_name_bn || p.business_name) : (p.business_name || p.business_name_bn);
  return (name ?? '').trim() || (locale === 'bn' ? 'রেস্টুরেন্ট' : 'Restaurant');
}

function has(p: DigestPayload, section: string): boolean {
  return Array.isArray(p.sections) && p.sections.includes(section);
}

interface Line {
  label: string;
  value: string;
  note?: string | null;
}

function headlineLines(p: DigestPayload, locale: Locale): Line[] {
  const t = p.totals ?? {};
  const prev = p.previous ?? {};
  const bn = locale === 'bn';
  const lines: Line[] = [
    { label: bn ? 'বিক্রি' : 'Sales', value: formatDigestMoney(t.sales, p.currency, locale), note: changeText(t.sales, prev.sales, locale) },
    { label: bn ? 'অর্ডার' : 'Orders', value: formatCount(t.orders, locale), note: changeText(t.orders, prev.orders, locale) },
    { label: bn ? 'গড় অর্ডার' : 'Average order', value: formatDigestMoney(t.average_order, p.currency, locale), note: changeText(t.average_order, prev.average_order, locale) },
  ];
  if (num(t.discounts) > 0) lines.push({ label: bn ? 'ছাড়' : 'Discounts', value: formatDigestMoney(t.discounts, p.currency, locale) });
  if (num(t.tax) > 0) lines.push({ label: bn ? 'ভ্যাট' : 'VAT', value: formatDigestMoney(t.tax, p.currency, locale) });
  if (num(t.refunded) > 0) lines.push({ label: bn ? 'ফেরত' : 'Refunded', value: formatDigestMoney(t.refunded, p.currency, locale) });
  return lines;
}

function itemName(i: { name_en?: string | null; name_bn?: string | null }, locale: Locale): string {
  const name = locale === 'bn' ? (i.name_bn || i.name_en) : (i.name_en || i.name_bn);
  return (name ?? '').trim() || (locale === 'bn' ? 'একটি পদ' : 'A dish');
}

/** A short line for a text message, with no more than the sales, the orders and the change. */
function smsLine(p: DigestPayload, locale: Locale): string {
  const bn = locale === 'bn';
  const t = p.totals ?? {};
  const biz = businessName(locale, p);
  const label = KIND_LABEL[kindOf(p)][bn ? 'bn' : 'en'];
  const period = periodText(p.period_from, p.period_to, locale);
  const change = changeText(t.sales, p.previous?.sales, locale);
  const sales = formatDigestMoney(t.sales, p.currency, locale);
  const orders = formatCount(t.orders, locale);
  if (bn) {
    return `${biz}: ${label}${period ? ` (${period})` : ''}। ${orders}টি অর্ডার, বিক্রি ${sales}${change ? `, ${change}` : ''}।`;
  }
  return `${biz}: ${label}${period ? ` (${period})` : ''}. ${orders} orders, sales ${sales}${change ? `, ${change}` : ''}.`;
}

/**
 * The digest as an email subject, plain text, html and one SMS line.
 * Returns null when the payload has no totals, so an empty digest is never sent.
 */
export function renderDigest(locale: Locale, p: DigestPayload, _appBaseUrl?: string): Rendered | null {
  if (!p || typeof p !== 'object' || !p.totals || typeof p.totals !== 'object') return null;
  const bn = locale === 'bn';
  const biz = businessName(locale, p);
  const kind = kindOf(p);
  const label = KIND_LABEL[kind][bn ? 'bn' : 'en'];
  const period = periodText(p.period_from, p.period_to, locale);
  const branch = (p.branch_name ?? '').trim();
  const scope = branch || (bn ? 'সব শাখা' : 'All branches');
  const subject = `${biz}: ${label}${period ? `, ${period}` : ''}`;

  const text: string[] = [biz, '', `${label}${period ? `, ${period}` : ''}`, `${bn ? 'শাখা' : 'Branch'}: ${scope}`, ''];
  const html: string[] = [];

  const heading = (title: string) => `<p style="margin:24px 0 8px;font-size:13px;font-weight:bold;letter-spacing:0.04em;color:#6b6b6b">${escapeHtml(title)}</p>`;
  const row = (left: string, right: string, note?: string | null) =>
    `<tr><td style="padding:8px 0;border-bottom:1px solid #ececec;font-size:15px;color:#1a1a1a">${escapeHtml(left)}</td>` +
    `<td style="padding:8px 0;border-bottom:1px solid #ececec;font-size:15px;color:#1a1a1a;text-align:right">${escapeHtml(right)}` +
    (note ? `<br><span style="font-size:12px;color:#6b6b6b">${escapeHtml(note)}</span>` : '') + `</td></tr>`;
  const table = (rows: string[]) => `<table role="presentation" width="100%" cellspacing="0" cellpadding="0" style="border-collapse:collapse">${rows.join('')}</table>`;

  html.push(`<p style="margin:0 0 4px;font-size:13px;color:#6b6b6b">${escapeHtml(biz)}</p>`);
  html.push(`<p style="margin:0 0 4px;font-size:20px;line-height:1.4">${escapeHtml(label)}</p>`);
  html.push(`<p style="margin:0;font-size:14px;color:#4a4a4a">${escapeHtml([period, scope].filter(Boolean).join(', '))}</p>`);

  // Headline numbers
  const head = headlineLines(p, locale);
  text.push(bn ? 'সারসংক্ষেপ' : 'Summary');
  for (const l of head) text.push(`  ${l.label}: ${l.value}${l.note ? ` (${l.note})` : ''}`);
  html.push(heading(bn ? 'সারসংক্ষেপ' : 'SUMMARY'));
  html.push(table(head.map((l) => row(l.label, l.value, l.note))));

  if (has(p, 'top_items') && Array.isArray(p.top_items) && p.top_items.length > 0) {
    const items = p.top_items.slice(0, MAX_ITEMS);
    text.push('', bn ? 'সবচেয়ে বেশি বিক্রি হওয়া পদ' : 'Top dishes');
    for (const i of items) text.push(`  ${itemName(i, locale)}: ${formatCount(i.quantity, locale)} ${bn ? 'টি' : 'sold'}, ${formatDigestMoney(i.revenue, p.currency, locale)}`);
    html.push(heading(bn ? 'সবচেয়ে বেশি বিক্রি হওয়া পদ' : 'TOP DISHES'));
    html.push(table(items.map((i) => row(itemName(i, locale), formatDigestMoney(i.revenue, p.currency, locale),
      `${formatCount(i.quantity, locale)} ${bn ? 'টি' : 'sold'}`))));
  }

  if (has(p, 'payments') && Array.isArray(p.payments) && p.payments.length > 0) {
    const pays = p.payments;
    const methodName = (m: string | undefined) => (METHOD_LABEL[m ?? '']?.[bn ? 'bn' : 'en'] ?? (m ?? ''));
    text.push('', bn ? 'পেমেন্ট' : 'Payments');
    for (const m of pays) text.push(`  ${methodName(m.method)}: ${formatDigestMoney(m.collected, p.currency, locale)}`);
    html.push(heading(bn ? 'পেমেন্ট' : 'PAYMENTS'));
    html.push(table(pays.map((m) => row(methodName(m.method), formatDigestMoney(m.collected, p.currency, locale),
      num(m.refunded) > 0 ? `${bn ? 'ফেরত' : 'Refunded'} ${formatDigestMoney(m.refunded, p.currency, locale)}` : null))));
  }

  if (has(p, 'cancellations') && p.cancellations) {
    const c = p.cancellations;
    const reason = (c.top_reason ?? '').trim();
    const value = formatCount(c.cancelled, locale);
    text.push('', bn ? 'বাতিল' : 'Cancellations', `  ${bn ? 'বাতিল অর্ডার' : 'Cancelled orders'}: ${value}${reason ? ` (${reason})` : ''}`);
    html.push(heading(bn ? 'বাতিল' : 'CANCELLATIONS'));
    html.push(table([row(bn ? 'বাতিল অর্ডার' : 'Cancelled orders', value, reason ? `${bn ? 'প্রধান কারণ' : 'Most common reason'}: ${reason}` : null)]));
  }

  if (has(p, 'customers') && p.customers) {
    const c = p.customers;
    text.push('', bn ? 'গ্রাহক' : 'Guests',
      `  ${bn ? 'ফোন নম্বরসহ গ্রাহক' : 'Guests with a phone number'}: ${formatCount(c.active, locale)}`,
      `  ${bn ? 'নতুন' : 'New'}: ${formatCount(c.new, locale)}`, `  ${bn ? 'ফিরে আসা' : 'Returning'}: ${formatCount(c.returning, locale)}`);
    html.push(heading(bn ? 'গ্রাহক' : 'GUESTS'));
    html.push(table([
      row(bn ? 'ফোন নম্বরসহ গ্রাহক' : 'Guests with a phone number', formatCount(c.active, locale)),
      row(bn ? 'নতুন' : 'New', formatCount(c.new, locale)),
      row(bn ? 'ফিরে আসা' : 'Returning', formatCount(c.returning, locale))]));
  }

  if (has(p, 'insights') && Array.isArray(p.insights) && p.insights.length > 0) {
    const cards = p.insights.filter((c) => (c.title ?? '').trim() !== '').slice(0, MAX_INSIGHTS);
    if (cards.length > 0) {
      text.push('', bn ? 'যা চোখে পড়ল' : 'What stood out');
      for (const c of cards) text.push(`  ${SEVERITY_LABEL[c.severity ?? 'info']?.[bn ? 'bn' : 'en'] ?? ''}: ${c.title}${c.detail ? `. ${c.detail}` : ''}`);
      html.push(heading(bn ? 'যা চোখে পড়ল' : 'WHAT STOOD OUT'));
      for (const c of cards) {
        const sev = SEVERITY_LABEL[c.severity ?? 'info'] ?? SEVERITY_LABEL.info;
        const color = SEVERITY_COLOR[c.severity ?? 'info'] ?? SEVERITY_COLOR.info;
        html.push(`<div style="margin:0 0 12px;padding:12px 14px;border:1px solid #ececec;border-left:4px solid ${color};border-radius:6px">` +
          `<p style="margin:0 0 2px;font-size:12px;color:${color}">${escapeHtml(sev[bn ? 'bn' : 'en'])}</p>` +
          `<p style="margin:0 0 2px;font-size:15px;color:#1a1a1a">${escapeHtml(c.title ?? '')}</p>` +
          (c.detail ? `<p style="margin:0;font-size:13px;color:#4a4a4a">${escapeHtml(c.detail)}</p>` : '') + `</div>`);
      }
    }
  }

  const footer = bn
    ? 'এই ইমেইল আপনার সময়সূচি অনুযায়ী পাঠানো হয়েছে। বন্ধ করতে অ্যাপে রিপোর্ট, তারপর নির্ধারিত রিপোর্টে যান।'
    : 'This email was sent on your schedule. To stop it, open Reports, then Scheduled reports in the app.';
  text.push('', footer, '');
  html.push(`<p style="margin:28px 0 0;font-size:12px;color:#6b6b6b">${escapeHtml(footer)}</p>`);

  return {
    sms: smsLine(p, locale),
    subject,
    text: text.join('\n'),
    html: `<div style="font-family:Arial,Helvetica,sans-serif;max-width:560px;margin:0 auto;padding:24px;color:#1a1a1a">${html.join('')}</div>`,
  };
}
