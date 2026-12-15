// Email through Resend (https://resend.com). One HTTPS call per message.
import type { FetchLike } from './types.ts';

export interface EmailConfig {
  apiKey: string;
  from: string;
}

export function loadEmailConfig(get: (key: string) => string | undefined): EmailConfig | null {
  const apiKey = get('RESEND_API_KEY')?.trim();
  const from = get('EMAIL_FROM')?.trim();
  if (!apiKey || !from) return null;
  return { apiKey, from };
}

export async function sendEmail(
  cfg: EmailConfig,
  doFetch: FetchLike,
  to: string,
  message: { subject: string; html: string; text: string },
): Promise<{ ok: boolean; error?: string }> {
  try {
    const res = await doFetch('https://api.resend.com/emails', {
      method: 'POST',
      headers: { authorization: `Bearer ${cfg.apiKey}`, 'content-type': 'application/json' },
      body: JSON.stringify({ from: cfg.from, to: [to], subject: message.subject, html: message.html, text: message.text }),
    });
    if (!res.ok) {
      const body = (await res.text()).slice(0, 120);
      return { ok: false, error: `Email provider answered ${res.status}: ${body}` };
    }
    return { ok: true };
  } catch (e) {
    return { ok: false, error: `Email provider could not be reached: ${String((e as Error).message ?? e).slice(0, 120)}` };
  }
}
