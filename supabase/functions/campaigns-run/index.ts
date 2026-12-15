// Queues the campaign messages that are due (one-time sends and automations).
//
//   POST   header  x-dispatch-secret: <DISPATCH_SECRET>   body (optional) {}
//
// Run it every 15 minutes from a schedule (see supabase/functions/CAMPAIGNS.md). Running it more
// often, or twice at once, never queues a message twice: each message is tied to its cause,
// and a guest is never messaged without consent or inside the cooldown of the campaign.
// The messages themselves are sent by notifications-dispatch.
import { json, sameSecret } from '../_shared/http.ts';
import { createServiceDb } from '../_shared/supabase_db.ts';
import { runDueCampaigns } from '../_shared/campaigns.ts';

Deno.serve(async (req: Request) => {
  if (req.method !== 'POST') return json({ error: 'method_not_allowed' }, 405);

  const secret = Deno.env.get('DISPATCH_SECRET') ?? '';
  const given = req.headers.get('x-dispatch-secret') ?? '';
  if (!secret || !given || !sameSecret(given, secret)) return json({ error: 'unauthorized' }, 401);

  const supabaseUrl = Deno.env.get('SUPABASE_URL');
  const serviceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  if (!supabaseUrl || !serviceKey) return json({ error: 'server_error' }, 500);

  try {
    return json(await runDueCampaigns(createServiceDb(supabaseUrl, serviceKey)));
  } catch (e) {
    console.error('campaigns-run failed', (e as Error).message);
    return json({ error: 'server_error' }, 500);
  }
});
