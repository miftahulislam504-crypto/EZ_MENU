// Sends the messages waiting in notification_outbox. Safe to run often and from
// several places at once: claim_notifications hands each message to one caller.
import type { Db, FetchLike } from './types.ts';
import { renderMessage, type Locale, type MessagePayload, type Rendered } from './messages.ts';
import { DIGEST_TEMPLATE, renderDigest, type DigestPayload } from './messages_digest.ts';
import { loadSmsConfig, sendSms, type SmsConfig } from './sms.ts';
import { loadEmailConfig, sendEmail, type EmailConfig } from './email.ts';

export interface DispatchDeps {
  db: Db;
  fetch: FetchLike;
  appBaseUrl: string;
  sms: SmsConfig | null;
  email: EmailConfig | null;
}

export interface DispatchSummary {
  claimed: number;
  sent: number;
  failed: number;
}

interface OutboxRow {
  id: string;
  channel: 'sms' | 'email';
  recipient: string;
  template: string;
  locale: Locale;
  payload: MessagePayload;
}

export async function dispatchNotifications(deps: DispatchDeps, limit = 20): Promise<DispatchSummary> {
  // Table booking reminders are queued here, just before sending. A failure must not stop the other messages.
  try {
    await deps.db.rpc('enqueue_reservation_reminders', {});
  } catch (_e) { /* the reminders are tried again on the next run */ }
  const claimed = await deps.db.rpc('claim_notifications', { p_limit: limit });
  if (claimed.error) throw new Error(`Could not read the message queue: ${claimed.error.message}`);
  const rows = (claimed.data ?? []) as OutboxRow[];
  let sent = 0;
  let failed = 0;

  for (const row of rows) {
    let result: { ok: boolean; error?: string };
    const locale: Locale = row.locale === 'en' ? 'en' : 'bn';
    // Scheduled report digests have their own renderer and are only ever sent as email.
    const isDigest = row.template === DIGEST_TEMPLATE;
    const message: Rendered | null = isDigest
      ? renderDigest(locale, row.payload as unknown as DigestPayload, deps.appBaseUrl)
      : renderMessage(row.template, locale, row.payload, deps.appBaseUrl);
    if (!message) {
      result = { ok: false, error: `Unknown message template: ${row.template}` };
    } else if (isDigest && row.channel !== 'email') {
      result = { ok: false, error: 'Report digests are sent by email only' };
    } else if (row.channel === 'sms') {
      result = deps.sms ? await sendSms(deps.sms, deps.fetch, row.recipient, message.sms)
                        : { ok: false, error: 'SMS is not configured' };
    } else {
      result = deps.email ? await sendEmail(deps.email, deps.fetch, row.recipient, message)
                          : { ok: false, error: 'Email is not configured' };
    }
    await deps.db.rpc('complete_notification', { p_id: row.id, p_ok: result.ok, p_error: result.error ?? null });
    if (result.ok) sent++; else failed++;
  }
  return { claimed: rows.length, sent, failed };
}

/** Builds the dispatcher's settings from environment variables. */
export function dispatchDepsFromEnv(db: Db, doFetch: FetchLike, get: (key: string) => string | undefined): DispatchDeps {
  return {
    db,
    fetch: doFetch,
    appBaseUrl: get('APP_BASE_URL') ?? '',
    sms: loadSmsConfig(get),
    email: loadEmailConfig(get),
  };
}
