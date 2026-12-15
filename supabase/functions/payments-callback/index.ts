// Where SSLCommerz sends the customer back, and where it sends its own notices.
//
//   ?result=success | fail | cancel   the customer's browser, as a form POST
//   ?result=ipn                       the gateway's server-to-server notice
//
// Nothing in the request is trusted. A "success" is credited only after the
// gateway confirms it by an API call made from here (see _shared/payments.ts).
// The customer is then sent back to their order page, which shows the result.
import { dispatchDepsFromEnv, dispatchNotifications } from '../_shared/dispatch.ts';
import { readFields } from '../_shared/http.ts';
import { handleGatewayCallback, type CallbackKind } from '../_shared/payments.ts';
import { createServiceDb } from '../_shared/supabase_db.ts';
import type { FetchLike } from '../_shared/types.ts';

const KINDS: CallbackKind[] = ['success', 'fail', 'cancel', 'ipn'];

Deno.serve(async (req: Request) => {
  const kind = new URL(req.url).searchParams.get('result') as CallbackKind | null;
  if (!kind || !KINDS.includes(kind)) return new Response('Unknown callback', { status: 400 });

  const supabaseUrl = Deno.env.get('SUPABASE_URL');
  const serviceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  if (!supabaseUrl || !serviceKey) return new Response('Server is not configured', { status: 500 });

  const db = createServiceDb(supabaseUrl, serviceKey);
  const doFetch = ((url, init) => fetch(url, init as RequestInit)) as FetchLike;
  const appBase = (Deno.env.get('APP_BASE_URL') ?? '').replace(/\/+$/, '');

  const sendNow = () => {
    // Send the "paid" message straight away instead of waiting for the next scheduled run.
    const run = dispatchNotifications(dispatchDepsFromEnv(db, doFetch, (k) => Deno.env.get(k)), 10)
      .catch((e) => console.error('dispatch after payment failed', (e as Error).message));
    // deno-lint-ignore no-explicit-any
    (globalThis as any).EdgeRuntime?.waitUntil?.(run);
  };

  try {
    const fields = await readFields(req);
    const result = await handleGatewayCallback(
      {
        db,
        fetch: doFetch,
        env: { functionsBase: `${supabaseUrl}/functions/v1`, defaultEmail: 'noreply@example.com' },
        afterSuccess: sendNow,
      },
      { kind, fields },
    );

    if (kind === 'ipn') {
      // Anything but 200 makes the gateway try again later.
      return new Response(result.retry ? 'retry' : 'OK', { status: result.retry ? 500 : 200 });
    }
    if (!appBase) {
      return new Response('Your payment was received. You can close this window and return to the menu.', {
        status: 200,
        headers: { 'content-type': 'text/plain; charset=utf-8' },
      });
    }
    const target = result.token
      ? `${appBase}/o/${encodeURIComponent(result.token)}?pay=${result.outcome}`
      : appBase;
    // 303 turns the gateway's POST into a normal GET for the customer's browser.
    return new Response(null, { status: 303, headers: { location: target } });
  } catch (e) {
    console.error('payments-callback failed', (e as Error).message);
    return kind === 'ipn'
      ? new Response('retry', { status: 500 })
      : new Response('Something went wrong. If money was taken, it will show on your order shortly.', { status: 500 });
  }
});
