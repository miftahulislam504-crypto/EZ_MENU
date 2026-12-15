// Sends the events waiting in integration_events to the connected POS, ERP and webhook systems.
//
//   POST   header  x-dispatch-secret: <DISPATCH_SECRET>   body (optional) {}
//
// Run it every minute from a schedule (see supabase/functions/INTEGRATIONS.md). Running it more
// often, or twice at once, never sends an event twice at the same moment: claim_integration_events
// hands each event to one caller, and every event carries an id the other system can use to ignore
// a repeat. Failed events are retried with backoff by the database; after 8 tries they wait for
// staff to retry them.
import { json, sameSecret } from '../_shared/http.ts';
import { createServiceDb } from '../_shared/supabase_db.ts';
import { dispatchIntegrationEvents } from '../_shared/integrations.ts';

const BATCH = 20;
const MAX_BATCHES = 5;

Deno.serve(async (req: Request) => {
  if (req.method !== 'POST') return json({ error: 'method_not_allowed' }, 405);

  const secret = Deno.env.get('DISPATCH_SECRET') ?? '';
  const given = req.headers.get('x-dispatch-secret') ?? '';
  if (!secret || !given || !sameSecret(given, secret)) return json({ error: 'unauthorized' }, 401);

  const supabaseUrl = Deno.env.get('SUPABASE_URL');
  const serviceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  if (!supabaseUrl || !serviceKey) return json({ error: 'server_error' }, 500);

  try {
    const db = createServiceDb(supabaseUrl, serviceKey);
    let claimed = 0;
    let sent = 0;
    let failed = 0;
    for (let i = 0; i < MAX_BATCHES; i++) {
      const r = await dispatchIntegrationEvents({ db, fetch: fetch as never }, BATCH);
      claimed += r.claimed;
      sent += r.sent;
      failed += r.failed;
      if (r.claimed < BATCH) break;
    }
    return json({ claimed, sent, failed });
  } catch (e) {
    console.error('integrations-dispatch failed', (e as Error).message);
    return json({ error: 'server_error' }, 500);
  }
});
