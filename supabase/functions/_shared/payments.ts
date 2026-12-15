// Starting an online payment and handling what the gateway sends back.
//
// Trust rule: a payment is credited only after this code has asked the gateway
// itself (server to server) whether the transaction is valid, and the database
// has checked the amount and currency again. Whatever a browser or a callback
// body claims is never enough.
import type { Db, FetchLike } from './types.ts';
import { buildInitForm, initUrl, isPaidStatus, parseInitResponse, parseValidation, validationUrl, verifySign } from './sslcommerz.ts';

export const PROVIDER = 'sslcommerz';

export interface PaymentEnv {
  /** e.g. https://<project>.supabase.co/functions/v1 */
  functionsBase: string;
  defaultEmail: string;
}

export interface PaymentDeps {
  db: Db;
  fetch: FetchLike;
  env: PaymentEnv;
  /** Called after a payment has been credited, e.g. to send messages straight away. */
  afterSuccess?: () => void;
}

export type StartResult = { ok: true; url: string; tranId: string } | { ok: false; error: string };

const FORM = { 'content-type': 'application/x-www-form-urlencoded' };

export async function startPayment(deps: PaymentDeps, input: { token?: unknown; choice?: unknown }): Promise<StartResult> {
  const token = typeof input.token === 'string' ? input.token.trim() : '';
  if (!token || token.length > 80) return { ok: false, error: 'not_found' };
  const choice = input.choice === 'advance' ? 'advance' : 'full';

  const prepared = await deps.db.rpc('prepare_online_payment', { p_token: token, p_choice: choice });
  if (prepared.error) return { ok: false, error: 'server_error' };
  const d = prepared.data;
  if (!d?.ok) return { ok: false, error: String(d?.error ?? 'server_error') };

  const tranId = String(d.payment.tran_id);
  const callback = (result: string) => `${deps.env.functionsBase}/payments-callback?result=${result}`;
  const form = buildInitForm({
    storeId: d.gateway.store_id,
    storePassword: d.gateway.secret,
    tranId,
    amount: Number(d.payment.amount),
    currency: String(d.order.currency),
    successUrl: callback('success'),
    failUrl: callback('fail'),
    cancelUrl: callback('cancel'),
    ipnUrl: callback('ipn'),
    customerName: d.order.customer_name ?? null,
    customerEmail: d.order.customer_email ?? null,
    customerPhone: d.order.customer_phone ?? null,
    productName: `Order #${d.order.order_no} - ${d.business.name_en ?? d.business.name_bn ?? 'Restaurant'}`,
    defaultEmail: deps.env.defaultEmail,
  });

  const release = async (reason: string) => {
    // Do not leave a payment hanging that the customer can never complete.
    await deps.db.rpc('fail_gateway_payment', { p_provider: PROVIDER, p_tran_id: tranId, p_status: 'failed', p_reason: reason });
  };

  let json: unknown;
  try {
    const res = await deps.fetch(initUrl(d.gateway.mode), { method: 'POST', headers: FORM, body: form.toString() });
    json = await res.json();
  } catch (_e) {
    await release('The payment gateway could not be reached');
    return { ok: false, error: 'gateway_unavailable' };
  }
  const parsed = parseInitResponse(json);
  if (!parsed.ok) {
    await release(parsed.reason);
    return { ok: false, error: 'gateway_rejected' };
  }
  return { ok: true, url: parsed.url, tranId };
}

export type Outcome = 'success' | 'failed' | 'cancelled' | 'pending' | 'unknown';

export interface CallbackResult {
  outcome: Outcome;
  /** The customer's order page token, when the transaction is known. */
  token: string | null;
  /** True when the gateway should send the notice again later (IPN). */
  retry: boolean;
}

export type CallbackKind = 'success' | 'fail' | 'cancel' | 'ipn';

const FAILED_STATUSES = new Set(['FAILED', 'CANCELLED', 'EXPIRED', 'UNATTEMPTED']);

export async function handleGatewayCallback(
  deps: PaymentDeps,
  input: { kind: CallbackKind; fields: Record<string, string> },
): Promise<CallbackResult> {
  const { kind, fields } = input;
  const tranId = (fields.tran_id ?? '').trim();
  if (!tranId || tranId.length > 120) return { outcome: 'unknown', token: null, retry: false };

  let ctx;
  try {
    ctx = await deps.db.findPayment(PROVIDER, tranId);
  } catch (_e) {
    return { outcome: 'pending', token: null, retry: true };
  }
  if (!ctx) return { outcome: 'unknown', token: null, retry: false };
  const token = ctx.order.public_token;

  const settleFailure = async (status: 'failed' | 'cancelled', reason: string): Promise<CallbackResult> => {
    if (ctx.payment.status === 'succeeded') {
      // A late "failed" notice cannot undo money that was already confirmed.
      return { outcome: 'success', token, retry: false };
    }
    const r = await deps.db.rpc('fail_gateway_payment', { p_provider: PROVIDER, p_tran_id: tranId, p_status: status, p_reason: reason });
    if (r.error) return { outcome: 'pending', token, retry: true };
    return { outcome: status, token, retry: false };
  };

  if (kind === 'fail') return settleFailure('failed', 'The payment failed at the gateway');
  if (kind === 'cancel') return settleFailure('cancelled', 'The customer cancelled at the gateway');
  if (kind === 'ipn') {
    const status = (fields.status ?? '').toUpperCase();
    if (FAILED_STATUSES.has(status)) {
      return settleFailure(status === 'FAILED' ? 'failed' : 'cancelled', `The gateway reported ${status.toLowerCase()}`);
    }
  }

  // The customer came back saying "success", or the gateway sent a paid notice.
  if (ctx.payment.status === 'succeeded') return { outcome: 'success', token, retry: false };
  if (!ctx.gateway || !ctx.gateway.is_active) return { outcome: 'pending', token, retry: true };
  const valId = (fields.val_id ?? '').trim();
  if (!valId) return { outcome: 'pending', token, retry: false };

  // A signature that is present must be correct. A wrong one means a forged notice.
  if (fields.verify_sign && fields.verify_key && !verifySign(fields, ctx.gateway.secret)) {
    return { outcome: 'failed', token, retry: false };
  }

  let validation;
  try {
    const res = await deps.fetch(validationUrl(ctx.gateway.mode, valId, ctx.gateway.store_id, ctx.gateway.secret));
    if (!res.ok) return { outcome: 'pending', token, retry: true };
    validation = parseValidation(await res.json());
  } catch (_e) {
    return { outcome: 'pending', token, retry: true };
  }

  // The gateway must say this exact transaction is paid. Checking tran_id stops
  // someone presenting the validation id of a different, cheaper payment.
  if (!isPaidStatus(validation.status) || validation.tranId !== tranId || !Number.isFinite(validation.amount)) {
    return { outcome: 'failed', token, retry: false };
  }
  if (validation.riskLevel === '1') {
    return settleFailure('failed', 'Held by the gateway for a risk review');
  }

  const confirmed = await deps.db.rpc('confirm_gateway_payment', {
    p_provider: PROVIDER,
    p_tran_id: tranId,
    p_amount: validation.amount,
    p_currency: validation.currency,
    p_reference: validation.bankTranId,
    p_channel: validation.cardType,
    p_event_key: `ssl:${validation.valId || valId}`,
    p_payload: {
      status: validation.status,
      tran_id: validation.tranId,
      val_id: validation.valId,
      amount: validation.amount,
      currency: validation.currency,
      bank_tran_id: validation.bankTranId,
      card_type: validation.cardType,
      risk_level: validation.riskLevel,
      tran_date: validation.tranDate,
    },
  });
  if (confirmed.error) return { outcome: 'pending', token, retry: true };
  const c = confirmed.data;
  if (c?.ok) {
    if (!c.duplicate && deps.afterSuccess) deps.afterSuccess();
    return { outcome: 'success', token: c.public_token ?? token, retry: false };
  }
  if (c?.error === 'unknown_transaction') return { outcome: 'unknown', token: null, retry: false };
  // amount_mismatch or duplicate_reference: the database refused to credit it.
  return { outcome: 'failed', token: c?.public_token ?? token, retry: false };
}
