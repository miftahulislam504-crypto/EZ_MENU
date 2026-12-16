// Queues the scheduled report emails that are due (daily, weekly and monthly digests).
//
//   POST   header  x-dispatch-secret: <DISPATCH_SECRET>   body (optional) {}
//
// Run it every 15 minutes from a schedule (see supabase/functions/REPORTS.md). Running it more
// often, or twice at once, never queues a digest twice: a schedule is due only when its latest
// slot is newer than its last send. The emails themselves are sent by notifications-dispatch.
import { json, sameSecret } from '../_shared/http.ts';
import { createServiceDb } from '../_shared/supabase_db.ts';
import { runDueReportSchedules } from '../_shared/reports.ts';

Deno.serve(async (req: Request) => {
  if (req.method !== 'POST') return json({ error: 'method_not_allowed' }, 405);

  const secret = Deno.env.get('DISPATCH_SECRET') ?? '';
  const given = req.headers.get('x-dispatch-secret') ?? '';
  if (!secret || !given || !sameSecret(given, secret)) return json({ error: 'unauthorized' }, 401);

  const supabaseUrl = Deno.env.get('SUPABASE_URL');
  const serviceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  if (!supabaseUrl || !serviceKey) return json({ error: 'server_error' }, 500);

  try {
    return json(await runDueReportSchedules(createServiceDb(supabaseUrl, serviceKey)));
  } catch (e) {
    console.error('reports-run failed', (e as Error).message);
    return json({ error: 'server_error' }, 500);
  }
});
