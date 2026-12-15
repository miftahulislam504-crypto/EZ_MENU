// POS and ERP integration: what is sent out, what is accepted in. Nothing here touches Deno,
// so the Node tests run it too. The rules (who owns prices and stock, what is allowed to change,
// retries, the connection health) live in the database; this only builds requests, signs them,
// reads the answers and hands each result back.
import type { Db } from './types.ts';

export const SIGNATURE_HEADER = 'x-ez-signature';
export const KEY_HEADER = 'x-ez-key';
export const SIGNATURE_TOLERANCE_SECONDS = 300;
export const SEND_TIMEOUT_MS = 10000;
export const MAX_INBOUND_BYTES = 2 * 1024 * 1024;
export const MAX_INBOUND_ROWS = 5000;

/** The part of fetch the integrations need. A real fetch response fits. */
export type IntegrationFetch = (input: string, init?: Record<string, unknown>) => Promise<{
  ok: boolean;
  status: number;
  headers?: { get(name: string): string | null };
  text(): Promise<string>;
}>;

export interface ClaimedEvent {
  event: {
    id: string;
    kind: string;
    entity_type: string;
    entity_id: string | null;
    dedupe_key: string;
    payload: Record<string, unknown>;
    attempts: number;
    created_at: string;
  };
  connection: { id: string; provider: string; name: string; base_url: string | null };
  secrets: { api_key: string | null; signing_secret: string | null };
  business: { id: string; slug: string; name_en: string | null; name_bn: string | null };
  branch: { id: string | null; name_en: string | null; external_id: string | null };
}

export interface Envelope {
  id: string;
  kind: string;
  occurred_at: string;
  business: { id: string; slug: string; name_en: string | null; name_bn: string | null };
  branch: { id: string; name_en: string | null; external_id: string | null } | null;
  data: Record<string, unknown>;
}

// ---------------------------------------------------------------------------
// Signing
// ---------------------------------------------------------------------------
const hex = (bytes: ArrayBuffer): string =>
  Array.from(new Uint8Array(bytes)).map((b) => b.toString(16).padStart(2, '0')).join('');

/** HMAC-SHA256 of the text, as lower-case hex. */
export async function hmacHex(secret: string, message: string): Promise<string> {
  const enc = new TextEncoder();
  const key = await crypto.subtle.importKey('raw', enc.encode(secret), { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']);
  return hex(await crypto.subtle.sign('HMAC', key, enc.encode(message)));
}

/** The value of the x-ez-signature header: t=<unix seconds>,v1=<hmac of "<t>.<body>">. */
export async function signBody(secret: string, body: string, nowSeconds: number): Promise<string> {
  const t = Math.floor(nowSeconds);
  return `t=${t},v1=${await hmacHex(secret, `${t}.${body}`)}`;
}

/** Checks a signature header the way the receiving system should. Rejects old and future timestamps. */
export async function verifySignature(
  secret: string, body: string, header: string | null | undefined, nowSeconds: number,
  toleranceSeconds: number = SIGNATURE_TOLERANCE_SECONDS,
): Promise<boolean> {
  if (!secret || !header) return false;
  const parts: Record<string, string> = {};
  for (const piece of header.split(',')) {
    const i = piece.indexOf('=');
    if (i > 0) parts[piece.slice(0, i).trim()] = piece.slice(i + 1).trim();
  }
  const t = Number(parts.t);
  if (!Number.isFinite(t) || !parts.v1) return false;
  if (Math.abs(nowSeconds - t) > toleranceSeconds) return false;
  const expected = await hmacHex(secret, `${Math.floor(t)}.${body}`);
  return sameText(expected, parts.v1);
}

function sameText(a: string, b: string): boolean {
  const x = new TextEncoder().encode(a);
  const y = new TextEncoder().encode(b);
  let diff = x.length ^ y.length;
  for (let i = 0; i < Math.max(x.length, y.length); i++) diff |= (x[i] ?? 0) ^ (y[i] ?? 0);
  return diff === 0;
}

// ---------------------------------------------------------------------------
// Outgoing requests
// ---------------------------------------------------------------------------

/** Null when the address may be called, otherwise the reason it may not. Mirrors the database rule. */
export function checkTargetUrl(url: string | null | undefined): string | null {
  if (!url) return 'The connection has no web address';
  if (url.length > 400 || !/^https:\/\/[a-z0-9]([a-z0-9.-]*[a-z0-9])?(:[0-9]{1,5})?(\/[^\s]*)?$/i.test(url)) {
    return 'The web address must start with https://';
  }
  const m = /^https:\/\/([^/:]+)/i.exec(url);
  const host = (m ? m[1] : '').toLowerCase();
  if (host === 'localhost' || host.endsWith('.localhost') || host.endsWith('.local') || host.endsWith('.internal')
      || /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/.test(host) || !host.includes('.')) {
    return 'Local and private addresses are not allowed';
  }
  return null;
}

/** The same JSON envelope for every provider. */
export function buildEnvelope(item: ClaimedEvent): Envelope {
  const branch = item.branch && item.branch.id
    ? { id: item.branch.id, name_en: item.branch.name_en ?? null, external_id: item.branch.external_id ?? null }
    : null;
  return {
    id: item.event.id,
    kind: item.event.kind,
    occurred_at: item.event.created_at,
    business: item.business,
    branch,
    data: item.event.payload ?? {},
  };
}

export interface BuiltRequest {
  url: string;
  init: { method: string; headers: Record<string, string>; body: string; redirect: string };
}

/**
 * The POST for one event. All providers send the same body to the saved address; the provider only
 * changes the x-ez-provider header. The api key goes in as a bearer token, and when there is a
 * signing secret the body is signed so the other side can prove the call came from EZ Menu.
 */
export async function buildRequest(item: ClaimedEvent, nowSeconds: number): Promise<BuiltRequest> {
  const body = JSON.stringify(buildEnvelope(item));
  const headers: Record<string, string> = {
    'content-type': 'application/json',
    'user-agent': 'EZ-Menu-Integrations/1',
    'x-ez-provider': item.connection.provider,
    'x-ez-event-id': item.event.id,
    'x-ez-event-kind': item.event.kind,
    'x-ez-delivery-attempt': String(item.event.attempts),
    'idempotency-key': item.event.id,
  };
  if (item.secrets.api_key) headers.authorization = `Bearer ${item.secrets.api_key}`;
  if (item.secrets.signing_secret) headers[SIGNATURE_HEADER] = await signBody(item.secrets.signing_secret, body, nowSeconds);
  // Redirects are never followed: a redirect would send the body, and the key, somewhere nobody approved.
  return { url: item.connection.base_url ?? '', init: { method: 'POST', headers, body, redirect: 'manual' } };
}

export interface SendOutcome {
  ok: boolean;
  error?: string;
  /** Seconds to wait before the next try. Negative means do not try again. Missing means use the backoff. */
  retryAfterSeconds?: number;
}

/** Turns the answer of the other system into the result the database understands. */
export function mapResponse(status: number, bodyText: string, retryAfterHeader?: string | null): SendOutcome {
  const snippet = (bodyText ?? '').replace(/\s+/g, ' ').trim().slice(0, 120);
  const detail = snippet ? `: ${snippet}` : '';
  if (status >= 200 && status < 300) return { ok: true };
  // The other side already has this event. Sending it again would change nothing.
  if (status === 409) return { ok: true };
  if (status >= 300 && status < 400) {
    return { ok: false, error: `The address redirects (HTTP ${status}). Save the final address`, retryAfterSeconds: -1 };
  }
  if (status === 408 || status === 425 || status === 429 || status >= 500) {
    const out: SendOutcome = { ok: false, error: `The other system answered HTTP ${status}${detail}` };
    const wait = parseRetryAfter(retryAfterHeader);
    if (wait !== null) out.retryAfterSeconds = wait;
    return out;
  }
  if (status === 401 || status === 403) {
    return { ok: false, error: `The other system refused the key (HTTP ${status}). Check the API key${detail}`, retryAfterSeconds: -1 };
  }
  return { ok: false, error: `The other system refused the event (HTTP ${status})${detail}`, retryAfterSeconds: -1 };
}

/** Retry-After as seconds, from either a number of seconds or an HTTP date. Null when missing or unusable. */
export function parseRetryAfter(value: string | null | undefined, nowMs: number = Date.now()): number | null {
  if (!value) return null;
  const v = value.trim();
  if (/^\d+$/.test(v)) return Math.min(Number(v), 86400);
  const when = Date.parse(v);
  if (Number.isNaN(when)) return null;
  return Math.max(0, Math.min(Math.ceil((when - nowMs) / 1000), 86400));
}

export interface IntegrationDispatchDeps {
  db: Db;
  fetch: IntegrationFetch;
  now?: () => number;
}

export interface IntegrationDispatchSummary {
  claimed: number;
  sent: number;
  failed: number;
}

/** Sends one claimed event and reports the result to the database. Never throws for a failed send. */
export async function sendOne(deps: IntegrationDispatchDeps, item: ClaimedEvent): Promise<SendOutcome> {
  const now = deps.now ?? (() => Date.now());
  let outcome: SendOutcome;
  const bad = checkTargetUrl(item.connection.base_url);
  if (bad) {
    outcome = { ok: false, error: bad, retryAfterSeconds: -1 };
  } else {
    try {
      const req = await buildRequest(item, now() / 1000);
      const init: Record<string, unknown> = { ...req.init };
      if (typeof AbortSignal !== 'undefined' && 'timeout' in AbortSignal) init.signal = AbortSignal.timeout(SEND_TIMEOUT_MS);
      const res = await deps.fetch(req.url, init);
      const text = await res.text().catch(() => '');
      outcome = mapResponse(res.status, text, res.headers ? res.headers.get('retry-after') : null);
    } catch (e) {
      const m = (e as Error)?.message ?? 'unknown error';
      outcome = { ok: false, error: `Could not reach the other system: ${m}`.slice(0, 300) };
    }
  }
  const done = await deps.db.rpc('complete_integration_event', {
    p_id: item.event.id,
    p_ok: outcome.ok,
    p_error: outcome.ok ? null : (outcome.error ?? 'The send failed'),
    p_retry_after_seconds: outcome.ok ? null : (outcome.retryAfterSeconds ?? null),
  });
  if (done.error) throw new Error(`Could not record the result of ${item.event.id}: ${done.error.message}`);
  return outcome;
}

/** Claims the events that are due and sends them one after the other. Safe to run often and in parallel. */
export async function dispatchIntegrationEvents(deps: IntegrationDispatchDeps, limit = 20): Promise<IntegrationDispatchSummary> {
  const claimed = await deps.db.rpc('claim_integration_events', { p_limit: limit });
  if (claimed.error) throw new Error(`Could not read the integration queue: ${claimed.error.message}`);
  const rows = (claimed.data ?? []) as ClaimedEvent[];
  let sent = 0;
  let failed = 0;
  for (const item of rows) {
    const outcome = await sendOne(deps, item);
    if (outcome.ok) sent++; else failed++;
  }
  return { claimed: rows.length, sent, failed };
}

// ---------------------------------------------------------------------------
// Incoming requests
// ---------------------------------------------------------------------------

/** The inbound key from x-ez-key, or from an Authorization: Bearer header. Null when absent. */
export function extractKey(headers: { get(name: string): string | null }): string | null {
  const direct = headers.get(KEY_HEADER);
  if (direct && direct.trim()) return direct.trim();
  const auth = headers.get('authorization');
  const m = auth ? /^Bearer\s+(\S+)$/i.exec(auth.trim()) : null;
  return m ? m[1] : null;
}

export type InboundResource = 'menu' | 'stock' | 'prices';

export interface InboundResult {
  status: number;
  body: Record<string, unknown>;
}

const fail = (status: number, error: string, reason: string): InboundResult => ({ status, body: { ok: false, error, reason } });

/** Checks the rows of a stock or prices call before the database sees them. */
export function validateInboundBody(
  resource: 'stock' | 'prices', body: unknown,
): { ok: true; rows: Record<string, unknown>[] } | { ok: false; error: string; reason: string } {
  if (!body || typeof body !== 'object' || Array.isArray(body)) {
    return { ok: false, error: 'invalid_body', reason: 'Send a JSON object with a rows list' };
  }
  const rows = (body as Record<string, unknown>).rows;
  if (!Array.isArray(rows)) return { ok: false, error: 'invalid_body', reason: 'Send a JSON object with a rows list' };
  if (rows.length > MAX_INBOUND_ROWS) {
    return { ok: false, error: 'too_many_rows', reason: `Send at most ${MAX_INBOUND_ROWS} rows at a time` };
  }
  for (let i = 0; i < rows.length; i++) {
    const r = rows[i];
    if (!r || typeof r !== 'object' || Array.isArray(r)) {
      return { ok: false, error: 'invalid_rows', reason: `Row ${i + 1} must be an object` };
    }
  }
  // The database checks every field of every row and reports the bad ones; here only the shape is checked.
  void resource;
  return { ok: true, rows: rows as Record<string, unknown>[] };
}

/** What the database answered to a stock or prices call, as an HTTP status and body. */
export function mapInboundResult(data: Record<string, unknown> | null): InboundResult {
  if (!data) return fail(500, 'server_error', 'The server did not answer');
  if (data.ok === true) {
    const applied = Number(data.applied ?? 0);
    const rejected = Number(data.rejected ?? 0);
    // Nothing could be applied: the whole call was refused, which is not a success for the sender.
    if (rejected > 0 && applied === 0 && Number(data.unchanged ?? 0) === 0) return { status: 422, body: data };
    return { status: 200, body: data };
  }
  const error = String(data.error ?? 'error');
  const reason = String(data.reason ?? 'The request was refused');
  if (error === 'stock_not_external' || error === 'price_master_is_ez_menu' || error === 'connection_not_active') {
    return { status: 409, body: { ok: false, error, reason, applied: Number(data.applied ?? 0), rejected: Number(data.rejected ?? 0) } };
  }
  if (error === 'invalid_rows' || error === 'too_many_rows') return fail(400, error, reason);
  if (error === 'not_found') return fail(404, error, reason);
  return fail(400, error, reason);
}

export interface InboundDeps {
  db: Db;
}

/**
 * One inbound request. GET ?resource=menu returns the menu; POST ?resource=stock or ?resource=prices
 * applies the rows. The key in x-ez-key says which connection this is.
 */
export async function handleInbound(deps: InboundDeps, req: Request): Promise<InboundResult> {
  const url = new URL(req.url);
  const resource = (url.searchParams.get('resource') ?? '').toLowerCase();
  if (resource !== 'menu' && resource !== 'stock' && resource !== 'prices') {
    return fail(400, 'unknown_resource', 'Use resource=menu, resource=stock or resource=prices');
  }
  if (resource === 'menu' ? req.method !== 'GET' : req.method !== 'POST') {
    return fail(405, 'method_not_allowed', resource === 'menu' ? 'Use GET for the menu' : 'Use POST for stock and prices');
  }
  const key = extractKey(req.headers);
  if (!key) return fail(401, 'missing_key', 'Send your inbound key in the x-ez-key header');
  const found = await deps.db.rpc('find_connection_by_key', { p_key: key });
  if (found.error) return fail(500, 'server_error', 'The server could not check the key');
  if (!found.data || !found.data.id) return fail(401, 'invalid_key', 'The key is not valid');
  const connectionId = String(found.data.id);

  if (resource === 'menu') {
    const r = await deps.db.rpc('get_integration_menu', { p_connection_id: connectionId });
    if (r.error) return fail(500, 'server_error', 'The server could not build the menu');
    if (!r.data || r.data.ok !== true) {
      const code = String(r.data?.error ?? 'error');
      return code === 'connection_not_active'
        ? fail(409, code, 'This connection is not switched on')
        : fail(404, code, 'The connection was not found');
    }
    return { status: 200, body: r.data };
  }

  const declared = Number(req.headers.get('content-length') ?? '0');
  if (declared > MAX_INBOUND_BYTES) return fail(413, 'too_large', 'The request is larger than 2 MB');
  const text = await req.text();
  if (text.length > MAX_INBOUND_BYTES) return fail(413, 'too_large', 'The request is larger than 2 MB');
  let parsed: unknown;
  try {
    parsed = JSON.parse(text);
  } catch (_e) {
    return fail(400, 'invalid_json', 'The body is not valid JSON');
  }
  const checked = validateInboundBody(resource, parsed);
  if (!checked.ok) return fail(400, checked.error, checked.reason);
  const rpc = resource === 'stock' ? 'apply_inbound_stock' : 'apply_inbound_prices';
  const r = await deps.db.rpc(rpc, { p_connection_id: connectionId, p_rows: checked.rows });
  if (r.error) return fail(500, 'server_error', 'The server could not apply the rows');
  return mapInboundResult(r.data);
}
