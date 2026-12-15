// The door the POS or ERP calls to read the menu and to send stock and prices.
//
//   GET   ?resource=menu     header  x-ez-key: <inbound key>   the menu with ids and prices of the mapped branches
//   POST  ?resource=stock    header  x-ez-key                  body {"rows":[{external_branch_id, external_product_id | sku, quantity}]}
//   POST  ?resource=prices   header  x-ez-key                  body {"rows":[{external_product_id, price, discount_price?, external_branch_id?}]}
//
// The key says which connection is calling. The database decides what may change: prices only when
// the connection says the other system owns them, stock only for dishes and branches that are mapped.
// A refused call answers 409 with the reason in plain words and changes nothing.
import { json } from '../_shared/http.ts';
import { createServiceDb } from '../_shared/supabase_db.ts';
import { handleInbound } from '../_shared/integrations.ts';

Deno.serve(async (req: Request) => {
  const supabaseUrl = Deno.env.get('SUPABASE_URL');
  const serviceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  if (!supabaseUrl || !serviceKey) return json({ error: 'server_error' }, 500);

  try {
    const result = await handleInbound({ db: createServiceDb(supabaseUrl, serviceKey) }, req);
    return json(result.body, result.status);
  } catch (e) {
    console.error('integrations-inbound failed', (e as Error).message);
    return json({ error: 'server_error' }, 500);
  }
});
