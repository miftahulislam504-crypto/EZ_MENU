// Sends the customer messages waiting in the queue (SMS and email).
//
//   POST   header  x-dispatch-secret: <DISPATCH_SECRET>   body (optional) { "limit": 20 }
//
// Run it every minute from a schedule (see supabase/functions/README.md). Running
// it more often, or twice at once, never sends a message twice.
import { dispatchDepsFromEnv, dispatchNotifications } from '../_shared/dispatch.ts';
import { json, sameSecret } from '../_shared/http.ts';
import { createServiceDb } from '../_shared/supabase_db.ts';
import type { FetchLike } from '../_shared/types.ts';

Deno.serve(async (req: Request) => {
  if (req.method !== 'POST') return json({ error: 'method_not_allowed' }, 405);

  const secret = Deno.env.get('DISPATCH_SECRET') ?? '';
  const given = req.headers.get('x-dispatch-secret') ?? '';
  if (!secret || !given || !sameSecret(given, secret)) return json({ error: 'unauthorized' }, 401);

  const supabaseUrl = Deno.env.get('SUPABASE_URL');
  const serviceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  if (!supabaseUrl || !serviceKey) return json({ error: 'server_error' }, 500);

  let limit = 20;
  try {
    const body = await req.json();
    if (Number.isInteger(body?.limit)) limit = Math.max(1, Math.min(body.limit, 100));
  } catch (_e) { /* no body is fine */ }

  try {
    const deps = dispatchDepsFromEnv(
      createServiceDb(supabaseUrl, serviceKey),
      ((url, init) => fetch(url, init as RequestInit)) as FetchLike,
      (k) => Deno.env.get(k),
    );
    return json(await dispatchNotifications(deps, limit));
  } catch (e) {
    console.error('notifications-dispatch failed', (e as Error).message);
    return json({ error: 'server_error' }, 500);
  }
});
