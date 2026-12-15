# Slice A: kitchen station routing and advanced printer support
Migration: supabase/migrations/20261209000100_phase5_kitchen.sql   DB test: tools/db-test/phase5_kitchen.mjs   (P5_ONLY=kitchen)
Dart folders: lib/features/kitchen_routing/, lib/features/printing/ ; tests test/kitchen_routing/, test/printing/

## Plan text (sections 9.2, 22 and Phase 5)
"Kitchen station routing", "Advanced printer support", "Kitchen station অনুযায়ী order ভাগ করা: Grill, Drinks, Bakery",
"Ticket print করার সুবিধা (supported printer থাকলে)", "Restaurant-এর নিজস্ব printer থাকলে kitchen/order receipt printing support".

## What exists (Phase 3, read supabase/migrations/20261128000100_phase3_schema.sql, 20261128000400_phase3_kitchen_delivery.sql)
kitchen_stations, station_categories (a category is made at ONE station per branch), order_items.station_id set by trigger
_order_items_set_station (category, then parent category), get_kitchen_board(p_branch_id, p_station_id), get_kitchen_setup,
set_station_categories, get_kitchen_performance. Dart: lib/features/kitchen (kitchen_setup_screen.dart, kitchen_print.dart,
kitchen_ticket.dart, widgets). Receipt: lib/features/receipt (receipt_doc, receipt_render with dart:ui, receipt_pdf).
Read them; reuse, never rewrite.

## Part 1: station routing rules (database)
- Table station_routes: id, branch_id, station_id (kitchen_stations, cascade), item_id null (menu_items, cascade), category_id null
  (menu_categories, cascade), order_type null (dine_in|takeaway|delivery), is_active, timestamps. A rule targets one dish OR one
  category OR neither (catch-all for an order type, for example "all delivery orders also pass the packing station" is NOT possible
  because a line has one station; a catch-all rule means "lines that match no other rule go here for this order type").
  Unique per (branch, item, category, order_type) with coalesce for nulls.
- Add order_settings.default_station_id (kitchen_stations, on delete set null): the branch fallback when nothing matches.
- Resolution, most specific first: dish+order type, dish, category+order type, category (use BOTH station_routes and the existing
  station_categories rows as category rules without order type; the parent category counts after the category itself), catch-all+order type,
  branch default station, none. Implement as one SQL function public.resolve_station(p_branch_id, p_item_id, p_order_type) and make
  the existing trigger function _order_items_set_station use it (replace the function body by a superset, same name, same trigger).
  Existing behaviour for existing data must stay identical (tests of Phase 3 must still pass).
- Functions (staff, need operations.manage to change, kitchen/orders access to read): get_station_routing(p_branch_id) (stations,
  rules with names, default station, categories, dishes: enough for the screen), save_station_route(...), delete_station_route(p_route_id),
  set_default_station(p_branch_id, p_station_id), preview_station_route(p_branch_id, p_item_id, p_order_type) -> which station and WHY (rule kind),
  reroute_open_orders(p_branch_id) -> re-resolves station_id of lines of open orders (confirmed, preparing) whose line status is still pending,
  returns the number changed; log activity.
## Part 2: printers and print jobs (database)
- printers: id, business_id, branch_id, name, kind (receipt|kitchen|bar|label), connection (network|bluetooth|usb|browser),
  host, port (default 9100), bt_address, paper_width_mm (58|80), render_mode (image|text; default image because Bangla needs raster),
  copies 1..5, cut_paper bool, open_drawer bool, station_id null (a kitchen printer prints only the lines of that station),
  auto_events text[] subset of {accepted, ready, completed, payment}, is_active, last_status (unknown|ok|failed), last_checked_at, last_error, timestamps.
  Validation: network needs a host (hostname or IPv4, no scheme) and port 1..65535; bluetooth needs an address; unique name per branch.
- print_jobs: id, business_id, branch_id, printer_id (cascade), order_id null, kind (kitchen_ticket|receipt|test),
  status (pending|printing|done|failed|cancelled), attempts, max_attempts 3, last_error, payload jsonb (a snapshot: order_no, order_type, table_name,
  customer or note, items with qty, options, note, station name; for a station printer only that station's lines; for a receipt only {order_id}),
  next_attempt_at, locked_at, created_at, printed_at, requested_by.
- Auto print: triggers on orders status changes enqueue jobs for the active printers of the branch whose auto_events contain the event:
  accepted = status becomes confirmed, ready = ready, completed = completed, payment = a successful payment row. Kitchen/bar printers get
  kitchen_ticket jobs (only for their station when station_id is set; nothing if the order has no line for it), receipt printers get receipt jobs
  (events completed and payment). Never enqueue twice for the same order+printer+event (idempotent).
- Functions: list_printers(p_branch_id), save_printer(...), delete_printer, set_printer_active, enqueue_print(p_order_id, p_printer_id, p_kind) for a manual
  reprint, enqueue_test_print(p_printer_id), claim_print_jobs(p_branch_id, p_limit) (staff device acts as the print agent: marks
  pending jobs whose next_attempt_at <= now as printing with locked_at, also reclaims stale printing jobs older than 2 minutes, returns the jobs with the
  printer settings), complete_print_job(p_job_id, p_ok, p_error) (ok: done, update printer last_status ok; failed: back to pending with backoff
  30s/2min or failed after max_attempts, update last_status failed), list_print_jobs(p_branch_id, p_status, p_limit), retry_print_job, cancel_print_job.
  Permissions: manage printers = operations.manage; enqueue/claim/complete/list/retry/cancel = kitchen.operate or orders.operate or operations.manage,
  and can_access_branch.
## Part 3: Dart
lib/features/kitchen_routing/: models, pure logic (rule wording in English: "Dish X goes to Grill", "Delivery orders: Packing", precedence explanation
shown in the screen), repository, providers, StationRoutingScreen (stations, default station, rules by dish/category/order type, a preview box
"Where does this dish go?", a "Apply to open orders" action). Extend, do not replace, the existing kitchen stations screen: link to yours from the
wiring note only.
lib/features/printing/:
- escpos_builder.dart (PURE): ESC/POS byte builder: initialise, text (ASCII/CP437 safe, replace non-ASCII), alignment, bold, double size, line feed,
  feed lines, partial cut, cash drawer pulse, raster image (GS v 0) for 58 mm (384 dots) and 80 mm (576 dots).
- raster.dart (PURE): RGBA or luminance bytes to 1-bit (threshold or Floyd-Steinberg), width fit, row packing; tested.
- ticket_layout.dart (PURE): kitchen ticket and test page as a list of styled lines from a job payload (width in characters 32 for 58 mm, 48 for 80 mm).
- ticket_render.dart (Flutter, dart:ui): draws the ticket lines to an image so Bangla shapes correctly (mirror lib/features/receipt/receipt_render.dart),
  returns RGBA for raster.dart. The receipt job reuses the existing receipt render (read receipt_sheet.dart / receipt_render.dart) to get the image.
- printer_transport.dart with a conditional import: dart:io Socket sender for network printers on Android, iOS and desktop (connect timeout, write, flush,
  close, clear error messages), and a web stub that throws a plain error saying a browser cannot send to a network printer. Test the real sender on the
  Dart VM against a local ServerSocket.
- print_agent_logic.dart (PURE core with injected callbacks) and print_agent.dart (Riverpod): a device that has the switch "This device prints for this branch"
  (SharedPreferences, per device) polls claim_print_jobs every 5 seconds while the app is open (also reacts to realtime if the existing LiveRefresh helper in
  lib/core/live fits), renders, sends, reports complete_print_job. On web the agent is unavailable; the UI says so and offers the browser print dialog
  (existing kitchen_print.dart / receipt print) instead.
- Screens: PrintersScreen (list with kind, connection, status pill, test print, the "This device prints" switch and its state), PrinterEditScreen (all fields,
  Test connection, which events print automatically, station), PrintQueueScreen (jobs with status, retry, cancel, reprint).
  Add a reusable "Print kitchen ticket" and "Print receipt on a printer" helper widget or function (sheet that lists the branch printers and calls
  enqueue_print) that the integrator can place on the order detail.
Known honest limits to state in the UI: a browser cannot open a network or Bluetooth printer; direct printing needs the Android, iOS or desktop app
open on a device in the same network as the printer. USB and Bluetooth printers are stored and shown, sending to them needs a platform plugin that is not
part of this phase: say so plainly where they are chosen (keep the choice but mark "Needs the device app" or disable sending, your call, be honest).
