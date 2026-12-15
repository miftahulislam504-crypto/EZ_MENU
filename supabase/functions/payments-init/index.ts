// Starts an online payment for an order the customer is looking at.
//
//   POST { "token": "<order tracking token>", "choice": "full" | "advance" }
//   -> { "ok": true, "url": "<gateway page>" }  or  { "ok": false, "error": "<code>" }
//
// Public on purpose (the customer is not signed in). It can only start a payment
// for an order whose secret token the caller already holds, and the amount is
// always worked out by the database, never taken from the request.
import { corsHeaders, json } from '../_shared/http.ts';
import { startPayment } from '../_shared/payments.ts';
import { createServiceDb } from '../_shared/supabase_db.ts';
import type { FetchLike } from '../_shared/types.ts';

Deno.serve(async (req: Request) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders });
  if (req.method !== 'POST') return json({ ok: false, error: 'method_not_allowed' }, 405);

  let body: Record<string, unknown>;
  try {
    body = await req.json();
  } catch (_e) {
    return json({ ok: false, error: 'bad_request' }, 400);
  }

  const supabaseUrl = Deno.env.get('SUPABASE_URL');
  const serviceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  if (!supabaseUrl || !serviceKey) return json({ ok: false, error: 'server_error' }, 500);

  try {
    const result = await startPayment(
      {
        db: createServiceDb(supabaseUrl, serviceKey),
        fetch: ((url, init) => fetch(url, init as RequestInit)) as FetchLike,
        env: {
          functionsBase: `${supabaseUrl}/functions/v1`,
          defaultEmail: Deno.env.get('DEFAULT_CUSTOMER_EMAIL') ?? 'noreply@example.com',
        },
      },
      body,
    );
    if (result.ok) return json({ ok: true, url: result.url });
    const status = result.error === 'not_found' ? 404
      : result.error === 'gateway_unavailable' || result.error === 'gateway_rejected' ? 502
      : result.error === 'server_error' ? 500 : 400;
    return json({ ok: false, error: result.error }, status);
  } catch (e) {
    console.error('payments-init failed', (e as Error).message);
    return json({ ok: false, error: 'server_error' }, 500);
  }
});
