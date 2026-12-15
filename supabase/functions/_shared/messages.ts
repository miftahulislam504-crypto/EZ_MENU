// Customer messages: one text per event, in Bangla or English, for SMS and email.

export type Locale = 'bn' | 'en';

export interface MessagePayload {
  order_no?: number | string;
  token?: string;
  status?: string;
  order_type?: string;
  total?: number | string;
  currency?: string;
  amount_paid?: number | string;
  amount_refunded?: number | string;
  reason?: string | null;
  scheduled_for?: string | null;
  timezone?: string | null;
  business_name_en?: string | null;
  business_name_bn?: string | null;
  branch_name_en?: string | null;
  branch_name_bn?: string | null;
  // Reservation messages
  reservation_no?: number | string;
  reserved_at?: string | null;
  guests?: number | string;
  table_name?: string | null;
  // Sign in code
  code?: string;
  minutes?: number | string;
  // Campaign messages (text already filled in by the database, except the {link})
  subject?: string | null;
  body?: string | null;
  slug?: string | null;
  campaign_id?: string | null;
}

export interface Rendered {
  sms: string;
  subject: string;
  text: string;
  html: string;
}

const BN_DIGITS = '০১২৩৪৫৬৭৮৯';
export const toBanglaDigits = (s: string): string => s.replace(/[0-9]/g, (d) => BN_DIGITS[Number(d)]);

export function formatMoney(value: number | string | undefined, locale: Locale): string {
  const n = Number(value ?? 0);
  const safe = Number.isFinite(n) ? n : 0;
  const body = new Intl.NumberFormat('en-IN', {
    minimumFractionDigits: Number.isInteger(safe) ? 0 : 2,
    maximumFractionDigits: 2,
  }).format(safe);
  return `৳${locale === 'bn' ? toBanglaDigits(body) : body}`;
}

const num = (no: number | string, locale: Locale): string => (locale === 'bn' ? toBanglaDigits(String(no)) : String(no));

export const escapeHtml = (s: string): string =>
  s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');

export const RESERVATION_TEMPLATES = [
  'reservation_received', 'reservation_confirmed', 'reservation_rejected', 'reservation_cancelled', 'reservation_reminder',
] as const;

export const KNOWN_TEMPLATES = [
  'order_placed', 'order_confirmed', 'order_ready', 'order_dispatched',
  'order_rejected', 'order_cancelled', 'payment_received', 'refund_issued', 'order_rescheduled',
] as const;

/** The scheduled time as a short local text, in the restaurant's time zone. Falls back to a plain date if the zone is unknown. */
export function formatWhen(iso: string | null | undefined, locale: Locale, timeZone?: string | null): string {
  if (!iso) return '';
  const d = new Date(iso);
  if (Number.isNaN(d.getTime())) return '';
  try {
    return new Intl.DateTimeFormat(locale === 'bn' ? 'bn-BD' : 'en-GB', {
      timeZone: timeZone || 'Asia/Dhaka',
      weekday: 'short', day: 'numeric', month: 'short', hour: 'numeric', minute: '2-digit', hour12: true,
    }).format(d);
  } catch {
    return d.toISOString().slice(0, 16).replace('T', ' ');
  }
}

export function trackingUrl(appBaseUrl: string, token: string): string {
  return `${appBaseUrl.replace(/\/+$/, '')}/o/${encodeURIComponent(token)}`;
}

export function menuUrl(appBaseUrl: string, slug: string): string {
  return `${appBaseUrl.replace(/\/+$/, '')}/m/${encodeURIComponent(slug)}`;
}

export function reservationUrl(appBaseUrl: string, token: string): string {
  return `${appBaseUrl.replace(/\/+$/, '')}/r/${encodeURIComponent(token)}`;
}

function businessName(locale: Locale, p: MessagePayload): string {
  return ((locale === 'bn' ? (p.business_name_bn || p.business_name_en) : (p.business_name_en || p.business_name_bn)) ?? 'Restaurant');
}

function wrapHtml(biz: string, line: string, cta: string | null, url: string | null): string {
  return `<div style="font-family:Arial,Helvetica,sans-serif;max-width:480px;margin:0 auto;padding:24px;color:#1a1a1a">` +
    `<p style="margin:0 0 4px;font-size:13px;color:#6b6b6b">${escapeHtml(biz)}</p>` +
    `<p style="margin:0 0 20px;font-size:18px;line-height:1.5">${escapeHtml(line)}</p>` +
    (cta && url
      ? `<p style="margin:0"><a href="${escapeHtml(url)}" style="display:inline-block;padding:12px 20px;background:#1a1a1a;color:#ffffff;` +
        `text-decoration:none;border-radius:8px;font-size:15px">${escapeHtml(cta)}</a></p>`
      : '') +
    `</div>`;
}

/** The sign in code. It carries no link, so a copied message cannot lead anywhere. */
function renderCode(locale: Locale, p: MessagePayload): Rendered {
  const bn = locale === 'bn';
  const biz = businessName(locale, p);
  const code = String(p.code ?? '');
  const minutes = num(p.minutes ?? 5, locale);
  const line = bn
    ? `আপনার সাইন ইন কোড ${code}। কোডটি ${minutes} মিনিট কাজ করবে। কাউকে জানাবেন না।`
    : `Your sign in code is ${code}. It works for ${minutes} minutes. Do not share it with anyone.`;
  const subject = bn ? 'আপনার সাইন ইন কোড' : 'Your sign in code';
  return { sms: `${biz}: ${line}`, subject: `${biz}: ${subject}`, text: `${biz}\n\n${line}\n`, html: wrapHtml(biz, line, null, null) };
}

/**
 * A marketing message the restaurant wrote. The database has filled in the guest's name, the restaurant and
 * the code; the {link} is replaced here with the menu address. Every message ends with a line saying how to stop offers.
 * An empty text is never sent.
 */
function renderCampaign(locale: Locale, p: MessagePayload, appBaseUrl: string): Rendered | null {
  const body = String(p.body ?? '').trim();
  if (!body) return null;
  const bn = locale === 'bn';
  const biz = businessName(locale, p);
  const slug = (p.slug ?? '').trim();
  const link = slug ? menuUrl(appBaseUrl, slug) : '';
  const hasLink = body.includes('{link}') && link !== '';
  const optOut = bn
    ? 'অফার বন্ধ করতে আপনার অ্যাকাউন্টে গিয়ে পরিবর্তন করুন।'
    : 'To stop offers, change it in your account.';
  const filled = body.split('{link}').join(link).trim();
  const sms = `${filled.includes(biz) ? '' : `${biz}: `}${filled} ${optOut}`;
  const subject = (p.subject ?? '').trim() || biz;
  const line = body.split('{link}').join('').replace(/\s+/g, ' ').trim();
  const cta = bn ? 'মেনু দেখুন' : 'View the menu';
  const html = wrapHtml(biz, line, hasLink ? cta : null, hasLink ? link : null).replace(
    /<\/div>$/,
    `<p style="margin:20px 0 0;font-size:12px;color:#6b6b6b">${escapeHtml(optOut)}</p></div>`,
  );
  return { sms, subject, text: `${biz}\n\n${filled}\n\n${optOut}\n`, html };
}

function renderReservation(template: string, locale: Locale, p: MessagePayload, appBaseUrl: string): Rendered | null {
  const bn = locale === 'bn';
  const biz = businessName(locale, p);
  const no = num(p.reservation_no ?? '', locale);
  const guests = num(p.guests ?? '', locale);
  const when = formatWhen(p.reserved_at, locale, p.timezone);
  const table = (p.table_name ?? '').trim();
  const reason = (p.reason ?? '').trim();
  const url = reservationUrl(appBaseUrl, p.token ?? '');
  const forWhen = bn ? `${guests} জনের জন্য${when ? `, ${when}` : ''}` : `for ${guests}${when ? ` on ${when}` : ''}`;

  let line: string;
  let subject: string;
  switch (template) {
    case 'reservation_received':
      line = bn
        ? `আপনার টেবিলের অনুরোধ #${no} পাওয়া গেছে (${forWhen})। শীঘ্রই নিশ্চিত করা হবে।`
        : `We have received your table request #${no} ${forWhen}. We will confirm it shortly.`;
      subject = bn ? `টেবিলের অনুরোধ #${no} পাওয়া গেছে` : `Table request #${no} received`;
      break;
    case 'reservation_confirmed':
      line = bn
        ? `আপনার টেবিল বুকিং #${no} নিশ্চিত হয়েছে (${forWhen})।${table ? ` টেবিল ${table}।` : ''}`
        : `Your table booking #${no} is confirmed ${forWhen}.${table ? ` Table ${table}.` : ''}`;
      subject = bn ? `টেবিল বুকিং #${no} নিশ্চিত হয়েছে` : `Table booking #${no} confirmed`;
      break;
    case 'reservation_rejected':
      line = bn
        ? `দুঃখিত, টেবিলের অনুরোধ #${no} নেওয়া যায়নি।${reason ? ` কারণ: ${reason}।` : ''}`
        : `Sorry, we could not take your table request #${no}.${reason ? ` Reason: ${reason}.` : ''}`;
      subject = bn ? `টেবিলের অনুরোধ #${no} নেওয়া যায়নি` : `Table request #${no} could not be accepted`;
      break;
    case 'reservation_cancelled':
      line = bn
        ? `আপনার টেবিল বুকিং #${no} বাতিল করা হয়েছে।${reason ? ` কারণ: ${reason}।` : ''}`
        : `Your table booking #${no} was cancelled by the restaurant.${reason ? ` Reason: ${reason}.` : ''}`;
      subject = bn ? `টেবিল বুকিং #${no} বাতিল হয়েছে` : `Table booking #${no} cancelled`;
      break;
    case 'reservation_reminder':
      line = bn
        ? `মনে করিয়ে দিচ্ছি, আপনার টেবিল বুকিং #${no} (${forWhen})।${table ? ` টেবিল ${table}।` : ''}`
        : `A reminder: your table booking #${no} ${forWhen}.${table ? ` Table ${table}.` : ''}`;
      subject = bn ? `টেবিল বুকিংয়ের অনুস্মারক #${no}` : `Reminder for table booking #${no}`;
      break;
    default:
      return null;
  }
  const cta = bn ? 'বুকিং দেখুন' : 'View your booking';
  return {
    sms: `${biz}: ${line} ${url}`,
    subject: `${biz}: ${subject}`,
    text: `${biz}\n\n${line}\n\n${cta}: ${url}\n`,
    html: wrapHtml(biz, line, cta, url),
  };
}

/** Returns null for a template this version does not know, so it is never sent blind. */
export function renderMessage(template: string, locale: Locale, p: MessagePayload, appBaseUrl: string): Rendered | null {
  if (template === 'customer_code') return renderCode(locale, p);
  if (template === 'campaign') return renderCampaign(locale, p, appBaseUrl);
  if ((RESERVATION_TEMPLATES as readonly string[]).includes(template)) return renderReservation(template, locale, p, appBaseUrl);
  const bn = locale === 'bn';
  const biz = businessName(locale, p);
  const no = num(p.order_no ?? '', locale);
  const url = trackingUrl(appBaseUrl, p.token ?? '');
  const total = formatMoney(p.total, locale);
  const reason = (p.reason ?? '').trim();
  const delivery = p.order_type === 'delivery';

  let line: string;
  let subject: string;
  switch (template) {
    case 'order_placed':
      line = bn ? `আপনার অর্ডার #${no} পাওয়া গেছে। মোট ${total}।` : `We have received your order #${no}. Total ${total}.`;
      subject = bn ? `অর্ডার #${no} পাওয়া গেছে` : `Order #${no} received`;
      break;
    case 'order_confirmed':
      line = bn ? `অর্ডার #${no} নিশ্চিত হয়েছে, এখন তৈরি করা হবে।` : `Order #${no} is confirmed and will be prepared now.`;
      subject = bn ? `অর্ডার #${no} নিশ্চিত হয়েছে` : `Order #${no} confirmed`;
      break;
    case 'order_ready':
      line = delivery
        ? (bn ? `অর্ডার #${no} তৈরি, শীঘ্রই পাঠানো হবে।` : `Order #${no} is ready and will be sent out shortly.`)
        : (bn ? `অর্ডার #${no} তৈরি, এসে নিয়ে যান।` : `Order #${no} is ready for pickup.`);
      subject = bn ? `অর্ডার #${no} তৈরি` : `Order #${no} is ready`;
      break;
    case 'order_dispatched':
      line = bn ? `অর্ডার #${no} ডেলিভারির জন্য রওনা হয়েছে।` : `Order #${no} is on its way.`;
      subject = bn ? `অর্ডার #${no} রওনা হয়েছে` : `Order #${no} is on its way`;
      break;
    case 'order_rejected':
      line = bn
        ? `দুঃখিত, অর্ডার #${no} নেওয়া যায়নি।${reason ? ` কারণ: ${reason}।` : ''}`
        : `Sorry, we could not accept order #${no}.${reason ? ` Reason: ${reason}.` : ''}`;
      subject = bn ? `অর্ডার #${no} নেওয়া যায়নি` : `Order #${no} could not be accepted`;
      break;
    case 'order_cancelled':
      line = bn
        ? `অর্ডার #${no} বাতিল হয়েছে।${reason ? ` কারণ: ${reason}।` : ''}`
        : `Order #${no} was cancelled.${reason ? ` Reason: ${reason}.` : ''}`;
      subject = bn ? `অর্ডার #${no} বাতিল হয়েছে` : `Order #${no} cancelled`;
      break;
    case 'payment_received':
      line = bn
        ? `অর্ডার #${no}-এর পেমেন্ট পাওয়া গেছে। মোট পরিশোধ ${formatMoney(p.amount_paid, locale)}।`
        : `Payment received for order #${no}. Paid so far ${formatMoney(p.amount_paid, locale)}.`;
      subject = bn ? `অর্ডার #${no}-এর পেমেন্ট পাওয়া গেছে` : `Payment received for order #${no}`;
      break;
    case 'order_rescheduled': {
      const when = formatWhen(p.scheduled_for, locale, p.timezone);
      line = bn
        ? `অর্ডার #${no}-এর সময় বদলেছে${when ? `, নতুন সময় ${when}` : ''}।`
        : `The time for order #${no} has changed${when ? `. New time: ${when}` : ''}.`;
      subject = bn ? `অর্ডার #${no}-এর নতুন সময়` : `New time for order #${no}`;
      break;
    }
    case 'refund_issued':
      line = bn
        ? `অর্ডার #${no}-এর জন্য ${formatMoney(p.amount_refunded, locale)} ফেরত দেওয়া হয়েছে।`
        : `${formatMoney(p.amount_refunded, locale)} was refunded for order #${no}.`;
      subject = bn ? `অর্ডার #${no}-এর টাকা ফেরত` : `Refund for order #${no}`;
      break;
    default:
      return null;
  }

  const cta = bn ? 'অর্ডার দেখুন' : 'View your order';
  const sms = `${biz}: ${line} ${url}`;
  const text = `${biz}\n\n${line}\n\n${cta}: ${url}\n`;
  const html = wrapHtml(biz, line, cta, url);
  return { sms, subject: `${biz}: ${subject}`, text, html };
}
