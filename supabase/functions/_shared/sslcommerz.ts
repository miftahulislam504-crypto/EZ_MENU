// SSLCommerz adapter: building the session request, reading the answers, and the
// two checks that prove a callback is genuine.
//
// Written from SSLCommerz's public integration guide. It has NOT been run against
// the real sandbox from this repository (no network access during development),
// so test it with sandbox credentials before taking live payments.
import { createHash } from 'node:crypto';

export type GatewayMode = 'sandbox' | 'live';

export const md5 = (text: string): string => createHash('md5').update(text).digest('hex');

export function gatewayHost(mode: GatewayMode): string {
  return mode === 'live' ? 'https://securepay.sslcommerz.com' : 'https://sandbox.sslcommerz.com';
}

export const initUrl = (mode: GatewayMode): string => `${gatewayHost(mode)}/gwprocess/v4/api.php`;

export function validationUrl(mode: GatewayMode, valId: string, storeId: string, storePassword: string): string {
  const q = new URLSearchParams({ val_id: valId, store_id: storeId, store_passwd: storePassword, format: 'json' });
  return `${gatewayHost(mode)}/validator/api/validationserverAPI.php?${q.toString()}`;
}

export interface InitInput {
  storeId: string;
  storePassword: string;
  tranId: string;
  amount: number;
  currency: string;
  successUrl: string;
  failUrl: string;
  cancelUrl: string;
  ipnUrl: string;
  customerName: string | null;
  customerEmail: string | null;
  customerPhone: string | null;
  productName: string;
  defaultEmail: string;
}

export function buildInitForm(i: InitInput): URLSearchParams {
  const f = new URLSearchParams();
  f.set('store_id', i.storeId);
  f.set('store_passwd', i.storePassword);
  f.set('total_amount', i.amount.toFixed(2));
  f.set('currency', i.currency.toUpperCase());
  f.set('tran_id', i.tranId);
  f.set('success_url', i.successUrl);
  f.set('fail_url', i.failUrl);
  f.set('cancel_url', i.cancelUrl);
  f.set('ipn_url', i.ipnUrl);
  f.set('cus_name', (i.customerName ?? 'Customer').slice(0, 50));
  f.set('cus_email', i.customerEmail || i.defaultEmail);
  f.set('cus_add1', 'Dhaka');
  f.set('cus_city', 'Dhaka');
  f.set('cus_country', 'Bangladesh');
  f.set('cus_phone', i.customerPhone || '01700000000');
  f.set('shipping_method', 'NO');
  f.set('product_name', i.productName.slice(0, 100));
  f.set('product_category', 'Food');
  f.set('product_profile', 'general');
  return f;
}

export type InitParsed = { ok: true; url: string } | { ok: false; reason: string };

export function parseInitResponse(json: unknown): InitParsed {
  const j = (json ?? {}) as Record<string, unknown>;
  const url = typeof j.GatewayPageURL === 'string' ? j.GatewayPageURL : '';
  if (String(j.status).toUpperCase() === 'SUCCESS' && /^https:\/\//.test(url)) {
    return { ok: true, url };
  }
  const reason = typeof j.failedreason === 'string' && j.failedreason ? j.failedreason : 'The gateway did not start a session';
  return { ok: false, reason: reason.slice(0, 150) };
}

/**
 * SSLCommerz signs the fields it lists in `verify_key` with the md5 of the store
 * password. Returns true when a callback carries a correct signature.
 */
export function verifySign(fields: Record<string, string>, storePassword: string): boolean {
  const keys = (fields.verify_key ?? '').split(',').map((k) => k.trim()).filter(Boolean);
  const sign = (fields.verify_sign ?? '').toLowerCase();
  if (keys.length === 0 || !sign) return false;
  const pairs: [string, string][] = keys.map((k) => [k, fields[k] ?? '']);
  pairs.push(['store_passwd', md5(storePassword)]);
  pairs.sort((a, b) => (a[0] < b[0] ? -1 : a[0] > b[0] ? 1 : 0));
  const text = pairs.map(([k, v]) => `${k}=${v}`).join('&');
  return md5(text) === sign;
}

export interface Validation {
  status: string;
  tranId: string;
  valId: string;
  amount: number;
  currency: string;
  bankTranId: string | null;
  cardType: string | null;
  riskLevel: string | null;
  tranDate: string | null;
}

const text = (v: unknown): string | null => (v === undefined || v === null || v === '' ? null : String(v));

/** Amount the customer was charged in the shop's own currency. */
export function parseValidation(json: unknown): Validation {
  const j = (json ?? {}) as Record<string, unknown>;
  // When the customer paid in another currency the gateway reports the original
  // amount in currency_amount / currency_type and the converted BDT in amount.
  const hasOriginal = text(j.currency_type) !== null && text(j.currency_amount) !== null;
  const amount = parseFloat(String(hasOriginal ? j.currency_amount : j.amount));
  const currency = String(hasOriginal ? j.currency_type : (j.currency ?? 'BDT')).toUpperCase();
  return {
    status: String(j.status ?? '').toUpperCase(),
    tranId: String(j.tran_id ?? ''),
    valId: String(j.val_id ?? ''),
    amount: Number.isFinite(amount) ? amount : NaN,
    currency,
    bankTranId: text(j.bank_tran_id),
    cardType: text(j.card_type),
    riskLevel: text(j.risk_level),
    tranDate: text(j.tran_date),
  };
}

export const isPaidStatus = (status: string): boolean => status === 'VALID' || status === 'VALIDATED';
