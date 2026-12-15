# Slice B: POS/ERP integration and inventory/stock integration
Migration: supabase/migrations/20261209000200_phase5_integrations.sql   DB test: tools/db-test/phase5_integrations.mjs   (P5_ONLY=integrations)
Dart folders: lib/features/integrations/, lib/features/stock/ ; tests test/integrations/, test/stock/
Edge functions (new files only): supabase/functions/integrations-dispatch/index.ts, supabase/functions/integrations-inbound/index.ts,
supabase/functions/_shared/integrations.ts ; add a section to supabase/functions/README.md ONLY inside a new file supabase/functions/INTEGRATIONS.md.

## Plan text (sections 25 and 26)
Phase 5: "POS/ERP integration", "Inventory/stock integration (EZ POS/EZ ERP-এর সঙ্গে, আলাদা scope ও integration rules অনুযায়ী)".
EZ POS: menu item and price sync (controllable rules); order to POS sales entry; payment and invoice information sync; branch mapping; product mapping to avoid duplicates.
EZ ERP: consolidated sales reporting; branch-wise performance; finance/accounting summary sync; tax/VAT and invoice data transfer; inventory availability sync through an approved integration.
Principles: EZ Menu works standalone; integration is OPTIONAL; the master source of each kind of data is defined; sync failure shows status and retry/error
visibility; a change in one product must not unexpectedly overwrite the other.

## Database
- integration_connections: id, business_id, provider (ez_pos|ez_erp|webhook), name, base_url (https only, validate), status (draft|connected|paused|error),
  master_menu_price (ez_menu|external, default ez_menu: who owns dish prices), master_stock (none|external, default none: stock/availability),
  push_orders bool, push_payments bool, push_invoices bool, push_cancellations bool, stock_auto_sold_out bool default true, stock_auto_restock bool default true,
  last_success_at, last_error, consecutive_failures, inbound_key_hash, inbound_key_hint (last 4 chars), timestamps. Unique (business_id, provider, name).
- integration_secrets (connection_id pk): api_key, signing_secret. NO select policy. save_integration_credentials(p_connection_id, p_api_key, p_signing_secret) write only.
  rotate_inbound_key(p_connection_id) generates a random key, stores only its hash and returns the plain key ONCE.
- integration_branch_map (connection, branch, external_branch_id), integration_item_map (connection, item_id, external_product_id, external_sku, last_synced_at);
  unique on both sides so one dish maps to one external product and the reverse (duplicate protection). import_item_map(p_connection_id, p_rows jsonb)
  bulk (match by menu_items.sku or item id, report matched/unmatched/conflicts).
- integration_events (outbox): id, business_id, connection_id, branch_id, kind (order_completed|payment_recorded|invoice_issued|order_cancelled|refund_issued),
  entity_type, entity_id, dedupe_key (unique per connection), payload jsonb (full snapshot: order totals, VAT, service charge, discounts, items with mapped
  external product id, payment lines, branch external id), status (pending|sending|sent|failed|skipped), attempts, next_attempt_at, last_error, locked_at,
  created_at, sent_at. Triggers enqueue events for connected, non-paused connections when: an order becomes completed (and invoice if push_invoices),
  a payment succeeds, an order is cancelled, a refund is recorded, according to the push_ flags and only for branches that are mapped (an unmapped branch makes
  a visible `skipped` event with the reason "branch not mapped", never silently nothing). Idempotent through dedupe_key.
- integration_sync_log: id, business_id, connection_id, direction (out|in), kind, status (applied|partial|rejected|error), summary jsonb, created_at (visible history).
- stock_levels: branch_id, item_id, business_id, quantity numeric null (null = untracked), low_level numeric null, source (integration|manual), connection_id,
  closed_by_stock bool (we set the dish sold out because stock hit zero), updated_at; pk (branch_id, item_id).
- Service-only functions (revoke from anon and authenticated, service_role only): claim_integration_events(p_limit), complete_integration_event(p_id, p_ok, p_error,
  p_retry_after_seconds), apply_inbound_stock(p_connection_id, p_rows jsonb), apply_inbound_prices(p_connection_id, p_rows jsonb), get_integration_menu(p_connection_id),
  find_connection_by_key(p_key) (hash compare). Backoff for failures; after 8 attempts an event stays failed until staff retry it. consecutive_failures sets
  the connection status to error after 5.
- Inbound rules (the "no unexpected overwrite" rule): prices change ONLY when master_menu_price = 'external', only for mapped dishes, every change is logged
  (old and new price) in integration_sync_log and returned; with master ez_menu the inbound price is rejected with a clear reason. Stock rows only for mapped
  dishes of mapped branches; quantity <= 0 with stock_auto_sold_out closes the dish for that branch ONLY if it is available right now (set closed_by_stock);
  stock > 0 with stock_auto_restock reopens ONLY dishes that closed_by_stock set (never one that staff closed by hand). Look at how sold out is stored
  (branch_item_settings and menu_items availability columns, lib/core/logic/sold_out.dart, get_availability_board) and use the same mechanism.
- Staff functions (business.manage for connections, secrets and maps; kitchen/menu availability or reports.view to see the stock board): list_integrations,
  get_integration(p_connection_id) (settings, health, counts of pending/failed events, last sync, maps counts), save_integration, set_integration_status,
  delete_integration, save_branch_map(p_connection_id, p_branch_id, p_external_branch_id), list_item_map(p_connection_id, p_search, p_limit, p_offset) incl.
  dishes without a mapping, save_item_map, delete_item_map, import_item_map, list_integration_events(p_connection_id, p_status, p_limit, p_offset),
  retry_integration_event, retry_failed_events(p_connection_id), skip_integration_event, list_sync_log, send_test_event (queues a test event),
  get_stock_board(p_branch_id) (dishes with quantity, low level, status ok|low|out|untracked, closed_by_stock), set_stock_level(p_branch_id, p_item_id, p_quantity)
  manual count, set_stock_low_level(p_branch_id, p_item_id, p_low_level).
## Edge functions (Deno TypeScript, copy style of supabase/functions/_shared and payments-callback)
- _shared/integrations.ts: pure helpers: HMAC-SHA256 signature header (x-ez-signature: t=<unix>,v1=<hex>), request builder per provider (ez_pos, ez_erp, webhook:
  same JSON envelope {id, kind, occurred_at, business, branch, data}), backoff schedule, inbound key extraction, inbound payload validation (stock, prices,
  menu pull), response mapping. integrations-dispatch/index.ts: claims events with the service role, POSTs to base_url (https), marks result. integrations-inbound/index.ts:
  GET ?resource=menu returns the menu with ids and prices for mapped branches; POST resource=stock|prices applies rows; authenticated by header x-ez-key.
  Test the pure helpers and the SQL (with fake fetch) in your phase5_integrations.mjs the way tools/db-test/edge.mjs does.
## Dart (lib/features/integrations, lib/features/stock)
- IntegrationsScreen (connections list with health pill, last success, failures; add connection sheet), IntegrationDetailScreen (settings, who owns what =
  master source choices explained in plain words, push switches, credentials write-only form, inbound key show-once dialog with copy, branch mapping, links),
  IntegrationProductsScreen (dish mapping list with search, mapped/unmapped filter, edit, CSV import using existing CsvCodec in lib/core/logic/csv_codec.dart),
  IntegrationEventsScreen (outbox with status filter, retry, skip, retry all failed, error text) and the sync log, StockScreen (branch stock board: quantity,
  low level, status pills, manual count, low level, shows which dishes closed by stock; says plainly that stock is owned by the external system when master_stock=external
  and manual counts are then overwritten on the next sync). Stock screen route will be under Menu. All pure logic (status wording, health, validation of URL and keys,
  mapping import parsing, stock status) in *_logic.dart with tests.
