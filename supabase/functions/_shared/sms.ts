// SMS through any provider that offers a plain HTTP API. Bangladeshi providers
// differ in parameter names, so everything about the request is configuration:
// see supabase/functions/README.md for example settings.
import type { FetchLike } from './types.ts';

export interface SmsConfig {
  url: string;
  method: 'GET' | 'POST';
  body: 'form' | 'json';
  /** Fixed parameters: the API key, the sender id and anything else the provider wants. */
  params: Record<string, string>;
  toParam: string;
  messageParam: string;
  /** Put in front of 01XXXXXXXXX. Most providers want 8801XXXXXXXXX. */
  phonePrefix: string;
  /** If set, the response body must match this to count as sent. */
  successMatch: RegExp | null;
  authHeader: string | null;
}

export function loadSmsConfig(get: (key: string) => string | undefined): SmsConfig | null {
  const url = get('SMS_API_URL')?.trim();
  if (!url) return null;
  const params: Record<string, string> = {};
  const key = get('SMS_API_KEY')?.trim();
  if (key) params[get('SMS_API_KEY_PARAM')?.trim() || 'api_key'] = key;
  const sender = get('SMS_SENDER_ID')?.trim();
  if (sender) params[get('SMS_SENDER_PARAM')?.trim() || 'senderid'] = sender;
  const extra = get('SMS_EXTRA_PARAMS')?.trim();
  if (extra) {
    try {
      const parsed = JSON.parse(extra) as Record<string, unknown>;
      for (const [k, v] of Object.entries(parsed)) params[k] = String(v);
    } catch (_e) {
      throw new Error('SMS_EXTRA_PARAMS must be a JSON object');
    }
  }
  const match = get('SMS_SUCCESS_MATCH')?.trim();
  return {
    url,
    method: (get('SMS_API_METHOD')?.trim().toUpperCase() === 'GET') ? 'GET' : 'POST',
    body: (get('SMS_BODY_FORMAT')?.trim().toLowerCase() === 'json') ? 'json' : 'form',
    params,
    toParam: get('SMS_TO_PARAM')?.trim() || 'number',
    messageParam: get('SMS_MESSAGE_PARAM')?.trim() || 'message',
    phonePrefix: get('SMS_PHONE_PREFIX') === undefined ? '88' : get('SMS_PHONE_PREFIX')!.trim(),
    successMatch: match ? new RegExp(match, 'i') : null,
    authHeader: get('SMS_AUTH_HEADER')?.trim() || null,
  };
}

export function smsNumber(cfg: SmsConfig, phone: string): string {
  const digits = phone.replace(/\D/g, '');
  return `${cfg.phonePrefix}${digits}`;
}

export function buildSmsRequest(cfg: SmsConfig, phone: string, text: string): { url: string; init: Record<string, unknown> } {
  const all: Record<string, string> = { ...cfg.params, [cfg.toParam]: smsNumber(cfg, phone), [cfg.messageParam]: text };
  const headers: Record<string, string> = {};
  if (cfg.authHeader) headers.authorization = cfg.authHeader;
  if (cfg.method === 'GET') {
    const sep = cfg.url.includes('?') ? '&' : '?';
    return { url: `${cfg.url}${sep}${new URLSearchParams(all).toString()}`, init: { method: 'GET', headers } };
  }
  if (cfg.body === 'json') {
    return { url: cfg.url, init: { method: 'POST', headers: { ...headers, 'content-type': 'application/json' }, body: JSON.stringify(all) } };
  }
  return {
    url: cfg.url,
    init: { method: 'POST', headers: { ...headers, 'content-type': 'application/x-www-form-urlencoded' }, body: new URLSearchParams(all).toString() },
  };
}

export async function sendSms(cfg: SmsConfig, doFetch: FetchLike, phone: string, text: string): Promise<{ ok: boolean; error?: string }> {
  const req = buildSmsRequest(cfg, phone, text);
  try {
    const res = await doFetch(req.url, req.init);
    const body = await res.text();
    if (!res.ok) return { ok: false, error: `SMS provider answered ${res.status}` };
    if (cfg.successMatch && !cfg.successMatch.test(body)) {
      return { ok: false, error: `SMS provider did not confirm: ${body.slice(0, 120)}` };
    }
    return { ok: true };
  } catch (e) {
    return { ok: false, error: `SMS provider could not be reached: ${String((e as Error).message ?? e).slice(0, 120)}` };
  }
}
