# EZ Menu - progress

Last updated: 2026-12-16.

## Phase 5 (advanced and scale): complete (all slices wired)

Phase 5 is built slice by slice. Every slice has a design brief in `docs/phase5/` (the plan
text, the data model, the rules, the screens), so the next round can start without reading
the old code again. `docs/PHASE5_STATUS.md` has the exact state and the next steps.

| Slice | Plan item (section 25) | State |
| --- | --- | --- |
| A | Kitchen station routing, advanced printer support | done, tested, wired |
| B | POS/ERP integration, inventory/stock integration | done, tested (database and edge), wired |
| C | Advanced customer segmentation, automated campaigns | done, tested, wired |
| D | Multi-brand management | done, tested (database), wired |
| E | Advanced exports and business insights | done, tested (database, edge and Dart logic), wired |

### Round 2026-12-16 (forms): form pages showed only the save button

- Cause: the `Center` in `StickyActionBar` (`core/widgets/layout.dart`) filled the Scaffold's whole height, so the
  bottom bar covered the app bar and the form on every page that uses it.
- Fix: `heightFactor: 1` on that `Center`. No screen files changed.
- Verification: pure Dart tests and analyzer script only. No Flutter SDK here, so the layout itself has not been
  run; check a form page after the web build.

### Round 2026-12-16 (later): Home hero removed, left rail fix

- Home: the green hero card is removed on phone and wide layouts (`features/home/home_screen.dart`). Today's numbers
  stay in the Today panel; New order stays on the Orders screen and in the left rail.
- Left rail: it showed only Help and Sign out when `get_my_access` failed. It now falls back to the built-in role
  (`railAccess` in `shell_tabs.dart`, used by `app_shell.dart`), as the order buttons already do.
- Open: the live site also lacks the Kitchen and Tables tabs and the Kitchen and floor / Growth groups in More, which
  points to `get_my_access` failing there. Check that all migrations in `supabase/migrations` are applied.
- Verification: pure Dart tests 2105 passed (3 new), analyzer script shows no new findings. Not compiled with Flutter.

### Round 2026-12-16: logo, light only, new layout, Phase 5 wiring

Logo
- The EZ Menu logo is a transparent PNG at `assets/brand/ez_logo.png` (full size copy in `docs/brand/`), shown by
  `BrandMark` on the sign in and onboarding screens, splash, lock screen and the top bar. Web favicon, app icons, manifest
  colour and the boot screen use it too (`web/`). The brand green of the app now matches the logo (`AppColors.leaf`,
  `leafDeep`, `leafSoft`). The default colour of a new restaurant (`166A4C`) is unchanged on purpose.
- Android and iOS launcher icons are not in this project (only `web/` exists). After `flutter create .` generate them
  from `assets/brand/ez_logo.png`.

Light only
- Dark mode is removed everywhere: theme, system following, the dark kitchen display (now a light "Large display"), and
  the Dark choice of the customer menu theme. A restaurant that had saved the old `dark` value sees the light menu; no
  data migration is needed. The page is marked as light only for the browser.

Layout (follows the reference image)
- Wide screens: a floating pill top bar (logo, main navigation, search, notifications, help, profile), a slim floating
  icon rail on the left (New order and the shortcuts, Help, Sign out), large page headings with a muted subtitle, rounded
  glass cards, no classic sidebar. From 1100 px the app sits in a rounded window. Phones keep a floating glass bottom bar.
- New files: `core/widgets/glass_surface.dart` (`GlassSurface`, `GlassCanvas`), `features/shell/shell_chrome.dart`.
  Changed: `app_shell.dart`, `shell_tabs.dart` (shortcuts, initials), `branch_switcher.dart` (compact mode),
  `core/widgets/layout.dart` (page heading), `app_theme.dart` (radii, pill buttons, shadows), `app_colors.dart`.
- Home screen: green hero card with today's sales, orders waiting and a New order button; two columns with the day panel,
  sales trend and insights on the left, branch status, quick actions, stats and share on the right.

Phase 5 wiring (all of `docs/phase5/wiring/`)
- Routes: `/menu/stock`, `/more/reports/insights`, `/heatmap`, `/menu-engineering`, `/export`, `/schedules`,
  `/more/brands`, `/more/integrations`. More screen rows (Brands, Integrations, Stock, Insights, Export centre,
  Scheduled reports), the Reports hub list "Insights and files", the Stock tile on the menu overview, `InsightsStrip`
  on Home, the brand switcher (top bar, onboarding), and the order detail print button.
- The router now uses the selected business (`selectedBusinessIdProvider`, `pickBusiness`) in its redirect and refreshes
  when it changes.
- Backend: `_shared/dispatch.ts` renders the template `report_digest` with `renderDigest` and sends it by email only; a
  digest on SMS or without totals is refused and the reason is written to the row. New edge function `reports-run`
  (`_shared/reports.ts`, `supabase/functions/REPORTS.md`, `verify_jwt = false` in `config.toml`) calls
  `run_due_report_schedules` every 15 minutes. Turn the schedule on only after `notifications-dispatch` is deployed.
- Fix found by the analyzer in the new top bar: missing import of `currentSessionProvider`.

Verification (2026-12-16)
- Database and edge tests: `cd tools/db-test && npm install && npm test`: 3612 checks, 0 failures. This includes new checks that a
  queued digest is rendered and sent by email, is refused on SMS and when empty, is not sent twice, and that the
  schedule wrapper queues each digest once.
- Dart (plain SDK, no Flutter): 99 files, 2102 tests, 0 failures (21 in `test/shell`, with new cases for shortcuts and
  initials); style check clean; the analyzer shows nothing beyond the findings that come from the missing Flutter SDK.
- NOT run: `flutter analyze`, `flutter test` and `flutter build web`. There is no Flutter SDK here, so the widget code
  (the new shell, top bar, rail, Home hero, glass surfaces, all Phase 5 screens) was checked by the analyzer script and
  by reading, not compiled or looked at on a screen. Run these three commands first on a machine with Flutter and fix
  what they find, then look at the layout in Chrome at 1440, 1100 and 390 px widths.

### Slice A: kitchen station routing and printers (done)

Database (`20261209000100_phase5_kitchen.sql`, 257 checks in `tools/db-test/phase5_kitchen.mjs`):
- Station routing rules per dish, per category and per order type, with a branch default
  station and one resolver `resolve_station` that the existing order line trigger now uses.
  Most specific rule wins; the old category setup keeps working for existing data.
  Preview ("where does this dish go and why"), and re-routing of open orders.
- Printers per branch (receipt, kitchen, bar, label; network, Bluetooth, USB, browser; 58 or
  80 mm; copies, cut, cash drawer, station, automatic events), a print job queue with
  retry and backoff, automatic tickets and receipts on accepted, ready, completed and
  payment, manual reprint and test page, a print agent claim and report cycle.
- All functions check role and branch; tables are not readable except through them.

Dart (`lib/features/kitchen_routing`, `lib/features/printing`, 188 new tests):
- Pure and tested: ESC/POS builder, raster conversion, ticket layout (32 and 48 columns),
  network transport against a real local socket, print agent core with backoff, wording.
- Screens: Station routing, Printers, printer editor with a connection test, Print queue,
  and the sheet `showPrintOnPrinterSheet` that sends an order ticket or receipt to a printer.
- Wiring: More, then Kitchen and floor, has Station routing and Printers (routes
  `/kitchen/routing`, `/kitchen/printers`, `/kitchen/print-queue`). The app shell keeps the
  print agent of the device running while the app is open.

Known limits of slice A (also said in the screens):
- A browser cannot open a network or Bluetooth printer. Direct printing needs the Android,
  iOS or desktop app open on a device in the same network as the printer. The web app uses
  the browser print dialog.
- USB and Bluetooth printers can be saved, but this phase does not send to them.
- `showPrintOnPrinterSheet` is now used on the order detail screen (print button: Kitchen ticket or Receipt).
- The Flutter SDK is not available here: the files that need Flutter were checked by the
  analyzer script, the style check and reading, not compiled. Run `flutter analyze` and
  `flutter test` once on a machine with Flutter.

Verification after slice A (2026-12-11): database 2089 checks, 0 failures (phases 1 to 5A);
Dart 78 files, 1634 tests, 0 failures; style check clean.

### Slice B: POS/ERP integration and stock (done, wired)

Migration `20261209000200_phase5_integrations.sql`, tests `phase5_integrations.mjs` and
`phase5_integrations_edge.mjs`; edge functions `integrations-dispatch`, `integrations-inbound` and
`_shared/integrations.ts` (see `supabase/functions/INTEGRATIONS.md`); Dart in `lib/features/integrations` and
`lib/features/stock`; shared `lib/core/widgets/glass_panel.dart`. Secrets are write-only and never returned; the
inbound key is shown once and only its hash is stored. Wiring: `docs/phase5/wiring/slice_b.md`.

### Slice D: multi-brand management (done, wired)

Migration `20261209000400_phase5_brands.sql`, tests `phase5_brands.mjs`; Dart in `lib/features/brands` and
`lib/core/session/business_choice.dart`. One existing file changed as the brief allows:
`lib/core/session/session_providers.dart` (selected business, `currentBusinessProvider` uses `pickBusiness`). The router
must use the selected business too: see `docs/phase5/wiring/slice_d.md`.

### Slice E: advanced exports and insights (done, wired)

Database (`20261209000500_phase5_insights.sql`, `phase5_insights.mjs`, `phase5_insights_edge.mjs`): insight cards,
sales heatmap, menu engineering, option popularity, tax summary, order and line ledgers for export, report schedules
and the job that queues digest emails; digest email renderer in `supabase/functions/_shared/messages_digest.ts`.

Export centre (`lib/features/exports`): seven datasets (Orders, Order items, Tax and VAT, Sales, Dishes, Payments,
Customers) in CSV, Excel or PDF for the period and branch of the shared report filter. The two ledgers are read a page
at a time (500 rows, up to 50,000) with progress and Cancel; a longer ledger is cut and the file says so. Phone numbers
are left out of the Orders file for roles without `customers.contact`. Files are saved or shared from the result card,
a PDF can also be printed. Earlier builders (Excel writer, zip, PDF layout and drawing) are unchanged.

Insights (`lib/features/insights`): Insights screen (cards grouped as needs attention, going well, worth knowing), Sales
heatmap (weekday by hour, orders or sales, busiest slots, quiet hours), Menu engineering (star, workhorse, puzzle and low
seller per dish, option and add-on popularity, dishes that did not sell; it says plainly that it is not a profit
report), Scheduled reports (list with on and off switch, editor with frequency, time, recipients and sections), and the
reusable `InsightsStrip` (top cards, hides itself when there is nothing to say or no permission).

Tests: 154 new Dart tests in `test/insights` and `test/exports` (models, wording, heatmap maths, schedule checks,
paging with limit, cancel and progress, every dataset book, CSV and Excel output). Wiring is not done:
`docs/phase5/wiring/slice_e.md`.

Verification after slice E (2026-12-15): a Dart SDK (3.14.3, from conda-forge) became available, so for the first time
the pure Dart of the whole project was compiled and run: Dart 99 files, 2093 tests, 0 failures; style check clean; the
analyzer shows nothing outside the findings that come from the missing Flutter SDK. This run found and fixed in this
round: a missing import (`plural`) and the wording "2 dishs" in the new code. It also fixed two things from older
slices: `test/brands/brand_logic_test.dart` declared a helper called `group` that hid the test `group` (renamed
`brandGroup`, the 27 brand tests now run and pass), and the stand-in test runner in `tools/dart-verify` ran `setUpAll`
before every test and lacked `isNonNegative` (the xlsx and pdf layout tests now run and pass, 40 tests). Not run this
round: the database tests (no SQL changed) and the edge functions. NOT compiled: the screens and everything else that
needs Flutter (`export_center_screen.dart`, `export_save.dart` with `file_saver` and `share_plus`, the insight screens
and widgets, the providers). Those were checked by the analyzer script, the style check and reading only. One thing to
confirm on a real build: `saveExportFile` saves Excel with `MimeType.custom` and a custom mime type, which is my reading
of `file_saver` 0.2.14. Run `flutter analyze` and `flutter test` first on a machine with Flutter.

### Slice C: customer segments and automated campaigns (done)

Database (`20261209000300_phase5_growth.sql`, 235 checks in `tools/db-test/phase5_growth.mjs`):
- Segments: saved audiences made of rules, or a ready-made group plus rules. Rules cover
  orders, spend, time since the first and last order, never ordered, account, points, loyalty
  tier, birthday (in N days or a month), branch, order type, rating and consent. Unknown rules
  are refused, so a typo never widens an audience.
- Ready-made groups worked out from orders, never stored: new, returning, loyal, big spenders,
  at risk, lapsed, birthday month, never ordered, unhappy customers, and the seven RFM groups
  (champions, loyal, potential loyalists, new, at risk, hibernating, lost) from fixed thresholds.
- Campaigns: one-time sends and four automations (welcome, thank you, win back, birthday), by
  SMS or email, in English and Bangla, with an optional offer code. Draft, scheduled, running,
  paused, sent and cancelled, with the allowed moves enforced in the database.
- Safety in the database, not in the screens: a customer is messaged only with consent; never
  twice for the same cause; not more often than the cooldown (counted across all campaigns,
  a failed message does not use it up); not in quiet hours (restaurant time zone); at most
  `per_run_limit` messages per run; an offer that is off stops the send. Automations only look
  back 7 days (2 for birthdays), so an old miss is skipped rather than sent late.
- Phone numbers are masked unless the person also has `customers.contact`. The tables are not
  readable at all, only through functions that check `discount.approve`. The scheduler function
  `run_due_campaigns` is for the service role only.
- Results: counts by status (the outbox result is copied back by a trigger), and orders in the
  14 days after a message, with the orders and value that used the offer code.

Edge (`supabase/functions`): `campaigns-run` (every 15 minutes), the `campaign` template in
`_shared/messages.ts` (fills `{link}`, adds the line about stopping offers), and
`supabase/functions/CAMPAIGNS.md` with the schedule. The existing dispatcher sends the messages.

Dart (`lib/features/segments`, `lib/features/campaigns`, 89 new tests):
- Pure and tested: rule model and plain-English summaries, group names, draft checks that match
  the database, SMS length (160 or 70 characters, 153 or 67 per part), placeholder checks,
  status moves.
- Screens: Customer segments (groups with sizes, saved segments, member sheet), Segment editor
  with a live size preview, Campaigns, Campaign editor, Campaign page (actions, who gets it,
  examples in both languages, results). Wiring: More, then Growth, has Customer segments and
  Campaigns (routes `/more/segments`, `/more/campaigns`).

Known limits of slice C:
- The line about stopping offers says to change it in the account. Customers turn offers off
  there; there is no one-tap link in the message yet.
- Results count orders after a message, they cannot prove the message caused the order.
- Screens were checked by the analyzer script, the style check and reading, not compiled.

Verification after slice C (2026-12-11): database 2324 checks, 0 failures (phases 1 to 5C);
Dart 82 files, 1723 tests, 0 failures; style check clean.

## Phase 4 (growth): complete

Promotions and promo codes, combos, customer accounts with phone code sign in, loyalty
points and tiers, reservations, advanced reports with branch comparison and feedback are
built and tested in the database (4 migrations, 1832 checks), in the edge functions that
send the new messages, on the restaurant side, on the customer side and, in this last
round, in the staff order builder, the order detail and the receipt. Nothing from the
Phase 4 list in the feature plan (section 25) has been dropped. The Dart side has 1446
passing tests in 70 files and the style check is clean.

Restaurant side screens (wired into the router and the More screen):
- Offers and promo codes: list with pause and delete, full editor (percent, amount, buy
  and get, bundle; dishes, categories, audiences, tiers, chosen guests, schedule, limits,
  live summary in words).
- Combos and set menus: list, editor with choices, dishes, quantities, upgrade prices,
  default picks, saving shown against the dishes bought one by one.
- Customers (search, sort, detail with points ledger, note, adjust points), loyalty
  settings and tiers, feedback inbox with replies and publish, hide or resolve.
- Reservations (Tables tab): list by waiting, upcoming and past with a day picker, detail,
  new booking with live times, rules screen, answer actions (confirm, decline, cancel,
  seat, no show, choose table), pending badge on the Tables tab.
- Reports: hub with figures against the period before and a day chart, sales, dishes,
  payments, guests, demand and branch comparison, period and branch filter, CSV download.
  Sales trend card on Home for people with the reports permission.

Customer side (public menu, English and Bangla), finished in this round:
- Menu: "Offers for you" strip, "Combos and set menus" section and a combo sheet (choose
  the dishes of each step, price follows the picks, note, quantity, add to cart).
- Reserve a table: chip under the header (only when the branch takes bookings), sheet with
  guests, day and live times, and the `/r/:token` page that follows the booking, with cancel.
- Sign in with a phone code and the account sheet: points and tier progress, points
  history, orders with Track and Order again, favourite dishes (heart on the dish sheet),
  saved addresses, profile (name, email, birthday, language, offers consent), sign out.
  A saved sign in is restored when the menu opens.
- Checkout: promo code box, points control (switch and slider, worth shown from the
  quote), one line per offer, code, points and restaurant discount in the summary.
- Tracking page: combo dishes grouped under the combo name, itemised discount lines,
  review card (stars, food and service, comment, reply from the restaurant) and a
  message to the restaurant for a problem.

Staff side, finished in this round (owner files in `lib/features/orders` and `receipt`):
- Staff order builder: a "Promo code" box (apply, remove, and the server's answer in words:
  applied and how much it takes off, expired, minimum order, not for this guest...); for
  staff with the discount permission an "Offers and discount" section with None, Percent or
  Amount, the value, a quick reason (Regular guest, Staff meal, Complaint, Owner approved,
  Other) with words, and the amount it takes off from the server's quote. The guest's phone
  is sent with the quote when it is a valid number, because some offers are for chosen or
  returning guests. The order cannot be sent with an unfinished discount.
- Combos in the builder: a "Combos and set menus" chip and section in the dish picker, a
  combo sheet for staff (choices of each step, price follows the picks, kitchen note,
  quantity), a Combo label on the line, and one line price for the combo even though the
  server splits it over several rows.
- Totals show one line per offer, code, points and restaurant discount.
- Order detail: a "Give a discount" action (owner, admin, manager by default, or anyone with
  the discount permission) on an open order, with a Discount sheet (percent or amount, reason,
  the dishes after offers shown as the room, Remove the discount); combo dishes grouped under
  the combo name; itemised discount lines; a Discount entry in the timeline with the reason
  and the total before and after. No discount while an online order waits for the gateway,
  because the guest was asked to pay that exact amount, and none on a finished order.
- Receipt (English and Bangla): every offer, code, points and restaurant discount on a line
  of its own and combos with their dishes listed under them. The reason staff gave for a
  discount is internal and is not printed or shared.

Verification this round: 1446 Dart tests pass in 70 files (74 new, for the staff draft and
quote and create parameters, line prices of combos, the discount sheet rules, permission and
action rules, discount rows, receipt, timeline), the 1832 database checks pass, the style
check is clean, and the parameter names the app sends match the database functions. The
Flutter SDK is not available in this workspace, so the whole project analyzer could not be
run; the Dart analyzer was run on the original and the changed project and compared, and the
changed files add no finding other than the ones caused by the missing Flutter packages.

Known limits of the staff side
- A combo in the builder cannot be edited; remove it and add it again with other picks.
- Adding dishes to a running order does not take a promo code or a discount; use the
  Discount action on the order detail afterwards.
- A discount from the restaurant replaces an earlier one. Points and offers are never touched
  by it, and the discount cannot be more than the dishes cost after offers and points.

Not yet run on a device: the app has never been compiled with a real Flutter SDK in this
workspace. Run `flutter pub get`, `flutter analyze` and `flutter test` first.

## Phase 3 (restaurant operations): complete

The restaurant side now runs a shift end to end: the kitchen display, tables and the
table bill, the waiter workflow, staff-taken orders, deliveries with riders, booked
orders, and the team with roles, permissions, activity log and PIN lock. The customer
order page gained call waiter, request the bill and change the time of a booked order.
Nothing from the Phase 3 list in the feature plan (section 25) has been dropped.

| Area | Status |
| --- | --- |
| Database: roles and permissions, staff and invitations, floors, tables and sittings, bill split and merge, kitchen stations and item status, delivery and riders, scheduled orders, activity log, PIN lock (4 migrations, 1318 checks) | Done |
| Access model: 16 permission keys, role defaults, branch scope, which tabs a person sees | Done, tested |
| Navigation: Kitchen and Tables tabs, count badges, groups in More | Done |
| Kitchen display, sold out screen, kitchen stations setup, kitchen performance | Done |
| Tables tab, table session (bill, payment, split, merge, move, release, clear), calls and bill requests, My service, waiter performance, floors and layout editor | Done |
| Staff order builder: take an order for dine-in, takeaway or delivery, add dishes to a running order, order again, assign to a staff member, booked time, priority, server price | Done, logic tested |
| Entry points for the builder: New order on Home and Orders, Take an order on the Tables tab and on the table bill, Add dishes and Order again on the order detail | Done |
| Deliveries board (four lanes), choose or change a rider, send out, mark delivered, cash to collect, riders list, delivery numbers | Done, logic tested |
| Booked orders screen: per-day list, busy quarter hours, change the time with the slot limit shown | Done, logic tested |
| Order detail: who is in charge, who took, accepted and served it, rider block, booked time and change time, Add dishes, Order again | Done |
| Orders screen: New order button, Deliveries and Booked shortcuts with counts | Done |
| Operations settings: dish tracking and partial ready on the kitchen display, late warning, lead time and slot limit for booked orders, customer may change the time, call waiter and request bill switches | Done, tested |
| Team: list, invite, member detail (role, branches, access on or off, sign out everywhere, reset PIN), roles and the permission matrix, activity log | Done, logic tested |
| PIN lock: set, change or remove a PIN, lock now, auto lock choice, lock screen with keypad and hardware keyboard | Done, logic tested |
| Customer order page: call a waiter, request the bill, change the time of a booked order, with the "can change until" note | Done |
| Unit tests for the new pure logic (delivery, booked orders, staff, operations settings, staff order flow, order model and label additions) | Done (1196 in total) |

Things to know
- Verification this round: 1196 Dart tests pass in 56 files, 1318 database checks pass,
  the style checker is clean, and the Phase 3 files add no analyzer findings against the
  real Flutter 3.38 framework with Riverpod and go_router (small stand-ins were used for
  Supabase and the other plugins; the 125 findings that remain were there before this
  round and come from those stand-ins and from older lint notes).
- The app has still not been compiled or run on a device or in Chrome. Run
  `flutter pub get`, `flutter analyze` and `flutter test` first, and fix any widget-level
  problem that shows up.
- The PIN lock only unlocks the screen. It never replaces signing in; "Forgot the PIN?"
  signs the person out. The screen locks when the app was away for the chosen time and
  always on a cold start when a PIN is set. It does not lock on idle, so a kitchen
  display left on stays readable.
- A person who belongs to more than one business is not offered a business switcher yet.
  Accepting invitations happens on sign in for a person who has no team yet.
- In the staff order builder the price of a dish added to a table bill is the server
  price for takeaway; the table bill itself stays the source of truth for payment.
- Equal bill split is recorded as one payment per share on the device; only the dish split
  uses a server quote. The split itself is not stored.
- `customers.contact` hides phone and address only in the RPC views and the app. The
  `orders` table stays readable to every member of the business at database level.
- The rider name and phone are shown to staff who open the order, and to the guest once
  the order is out for delivery. Customer phone and address on the delivery board and
  the booked orders screen follow `customers.contact`.

Next: Phase 5 (advanced and scale), see the feature plan. Phase 4 followed this phase and is
described at the top of this file.

## Phase 2 (ordering and payments): complete

The customer can order from the menu and follow the order, and the restaurant can
now work every order from the Orders tab: live board, order detail, payments,
refunds, item corrections, receipts, new-order alerts and the settings that drive it
all. Nothing from the Phase 2 list in the feature plan (section 25) has been
dropped; the few pieces that were moved to a later phase are listed under
"Not in Phase 2" so they are not lost.

| Area | Status |
| --- | --- |
| Database: ordering schema, customer functions, operations functions (3 migrations) | Done |
| Server pricing (`quote_order`), placing (`place_order`), tracking, customer cancel | Done |
| Staff functions: status changes, record payment, refund, edit items, stats | Done |
| Online payment (SSLCommerz) Edge Functions: init, callback, validation | Done, not tested against the real gateway |
| Customer notifications outbox (SMS, email) and dispatcher Edge Function | Done, not tested against real providers |
| Customer side: cart, checkout (dine-in, takeaway, delivery), tracking page `/o/:token`, recent orders strip | Done |
| Receipt print and share: preview (English or Bangla), 80 mm roll or A4, print, share PDF, download PDF, save image, share or copy text, WhatsApp to the customer. Opened from the order detail and from the customer's order page | Done |
| Orders tab: live board (lanes by status) and list view, filters, search, History tab (today, yesterday, week, month, search, paging) | Done |
| Order detail `/orders/:id`: customer, items with choices, notes, payments, refunds, timeline, call and WhatsApp (by role) | Done |
| Order actions with role checks: accept or decline, preparing, ready, served or delivered, cancel with reason | Done |
| Collect payment (cash, card, mobile banking, other; amount tendered and change), refund, edit items (change a quantity, or set it to 0 to remove a line, with a reason and an audit trail) | Done |
| New-order alert: sound, Orders tab badge, on-screen message with View, repeat while waiting, quiet hours, per-device settings (Order alerts screen) | Done, only while the app or browser tab is open |
| Order settings screen (taking orders, accepting and preparing, dine-in details, tax and service charge, scheduled orders, cancelling, receipt wording) | Done |
| Payment settings screen (cash by order type, online payment rules, SSLCommerz connect, test or live mode, disconnect) | Done |
| Delivery settings screen (delivery rules, delivery zones: add, edit, reorder, switch off, delete) | Done |
| Home "Today" panel: orders open right now, waiting too long, today's orders, sales, average order, cancelled, orders by type, collected by method, best sellers, latest orders | Done |

Not in Phase 2 (moved on purpose, nothing dropped)
- Phone or browser push when the app is closed. Alerts work while the app or the tab
  is open. Web push and mobile push need a push service and are listed with
  customer communication in the plan (section 15.2); the app and the docs say so.
- Home sales trend chart, full Reports pages and exports (plan sections 16 and 19.8)
  are Phase 4 with advanced analytics. Phase 2 gives the Today panel: today's sales,
  order count, payment summary and best sellers.
- Staff-created orders ("New order" on Home and Orders), duplicate or reorder,
  staff assignment on an order, adding a different dish to a running order or table
  bill (Edit items only changes or removes the lines already there), call waiter and
  request bill: Phase 3 with the waiter workflow, tables and floors.
- Customer SMS and email on/off switches are not shown on a settings screen. The
  database sends them through the outbox once an SMS or email provider is connected;
  the Order settings screen says so.
- A refund of an online payment is recorded in EZ Menu; the money itself is returned
  from the gateway panel. The refund screen says so.
- Promo codes (Phase 4), delivery management with riders, kitchen display, floors and
  split or merge bill (Phase 3).

Verification this round
- Database: 682 checks pass (`cd tools/db-test && npm install && node run.mjs`),
  including the ordering rules, payment trust rules, the Home numbers and the Edge
  Function logic. Run again on the final files.
- Dart: 920 unit tests pass in 36 files (656 before this round and 264 new: orders
  171, receipt 28, order settings 45, Home "Today" 20). They cover board lanes and
  filters, overdue and arrival detection, the alert tone, status and role rules,
  payment, change and refund maths, item edits, the receipt document, settings
  checks and the Today figures.
- Dart analyzer: no new errors or warnings in any file added or changed this round.
  Six errors remain, all in Phase 1 files that were not touched (`import_export_screen`,
  `qr_assets`, `qr_render`). They come from the stand-in packages used for checking
  (they do not model every API of `file_picker`, `file_saver` and `qr`), not from a
  real SDK.
- Not verified: the app has not been built for a device or run in a browser (no
  Flutter SDK is available here), so layout, animation, sound playback, printing and
  sharing have never run. The Edge Function entry points (`index.ts`) have not run on
  Deno, and no real SSLCommerz, SMS or email account was used.

How the restaurant side works (decisions to keep)
- Orders are read-only for every client. Every change goes through a database function
  that checks the role, the status change and the money, and returns the full order,
  so the screen always shows what the server holds.
- Roles: owner, admin and manager do everything; cashier takes payments, edits items
  and cancels; waiter and kitchen move orders along; only owner and admin change
  order, payment and delivery settings, and managers and above change delivery zones.
  `OrderPermissions` mirrors the database rules only to hide buttons that would be
  refused. Kitchen staff do not see customer phone numbers or addresses. Waiters and
  kitchen staff do not see sales figures on Home (a display rule; the database still
  lets every member read the orders of their business).
- The board follows the branch chosen in the app. The first load never rings, only
  orders that arrive after it do. The badge is the number of orders waiting to be
  accepted. Realtime updates are debounced and a 15 second refresh covers a dropped
  connection. Browsers that block sound until a tap get a banner to turn it on.
- A served order with money still due cannot be completed, so the main button becomes
  "Collect payment".
- Online refunds are recorded, not sent: the gateway returns the money.
- The Today panel reads `get_order_stats` again whenever the live board changes; a
  pull to refresh reads it at once. It does not roll over at midnight by itself.

Restaurant-side files
- `lib/features/orders/`: pure logic (`order_summary`, `order_actions`,
  `payment_logic`, `item_edit_logic`, `order_stats`, `alert_tone`, `board_engine`,
  `timeline_text`, `order_permissions`), data (`orders_repository`), live board and
  alerts (`order_board_controller`, `alert_player`), screens (`orders_screen`,
  `order_detail_screen`) and `widgets/` (`live_board`, `order_card`,
  `order_filter_bar`, `order_history_view`, `order_sheets`, `order_flow`,
  `order_bits`).
- `lib/features/receipt/`: `receipt_doc` (pure), `receipt_render` (dart:ui image, so
  Bangla shapes correctly), `receipt_pdf`, `receipt_sheet`.
- `lib/features/order_settings/`: `order_settings_models` (pure), repository, four
  screens (`order_settings_screen`, `payment_settings_screen`,
  `delivery_settings_screen`, `order_alerts_screen`) and `widgets/settings_fields`.
- `lib/features/home/`: `today_logic` (pure), `today_panel`, and `home_screen`.
- Routes added: `/orders/:id`, `/more/order-settings`, `/more/payment-settings`,
  `/more/delivery-settings`, `/more/order-alerts`. New package: `audioplayers`.

Customer files: `lib/features/ordering/` (`order_models`, `order_labels`, `cart_logic`,
`cart_controller`, `ordering_repository`, `ordering_session`, `ordering_host`,
`order_tracking_screen`, `widgets/`). The dish sheet and `PublicMenuView` gained an
optional `ordering` parameter; without it (the dashboard preview) the menu stays
view only. The tracking page now has a receipt button.

How ordering works (decisions to keep)
- The app never works out tax, service charge or delivery. `quote_order` prices the
  cart on the server and `place_order` repeats the same calculation, so the total
  shown is the total charged.
- Customers cannot create payments. Only the service role can confirm an online
  payment, after the gateway has been asked server to server.
- An online order starts as `pending_payment`; a cash order starts as `new`.
- The customer follows an order with a secret link, no sign in. The page polls
  every 8 seconds while the order is active.
- Placing the same order twice (a retry after a lost answer) returns the first order
  because the request carries a client id.

Before shipping Phase 2: run `flutter pub get`, `flutter analyze` and `flutter test`,
then try on a device and in Chrome: place a cash order from a table QR code, hear the
alert on the Orders tab, accept it, collect the payment, print the receipt, refund
part of it, and connect an SSLCommerz sandbox account for an online order.

Next: Phase 3 (restaurant operations): kitchen display, tables and floors, waiter
workflow (including staff-created orders, adding to a running bill, call waiter and
request bill), delivery management, split and merge bill, staff roles and
permissions screens. Deferred further: promotions and promo codes, combos, customer
accounts, loyalty, reservations, advanced analytics and branch comparison (Phase 4).

---

## Phase 1 progress (previous round)

Last updated: 2026-11-23. Phase 1 is complete and handed over as a zip.
Unit tests: 606 pass (pure Dart). The Flutter UI has never been compiled.

Phase 1 goal: a restaurant can replace the paper menu with a QR based digital menu
(profile, branches, categories, dishes, variants and add-ons, QR codes, customer
mobile menu, Bangla and English, sold-out control).

How to read the status:
- Done = written and passes the static checks available here (Dart analyzer against
  stand-ins for the Flutter packages, plus unit tests of the pure logic).
- The Flutter UI has not been compiled or run, because no Flutter SDK can be
  installed in the build environment. Expect small compile fixes on the first
  `flutter run`. See "Verification" at the end.

## Summary

| Area | Status |
| --- | --- |
| Database schema, RLS, storage, functions (3 migrations, 150 SQL checks) | Done |
| App shell, theme, widget kit, auth, onboarding, business profile, branches, branding, business hours, public link | Done |
| Shared menu layer (models, repository, catalog vocabularies, icons) | Done |
| Menu overview, category list, category edit, trash | Done |
| Dish list (search, filters, sort, bulk actions, reorder, quick add) | Done |
| Dish editor (basics, photos, pricing, details, variants and add-ons, schedules, branch overrides, live customer card preview) | Done |
| Availability screen (quick sold out, branch scope, restock list, category bulk actions, sold-out display setting) | Done |
| Bulk price update with preview and session undo | Done |
| CSV import and export (screen, preview, chunked import, template, error report, export) | Done |
| QR codes and tables (list, bulk add, detail, print sheet, table edit, PNG and PDF export) | Done |
| Customer mobile menu (public page, language toggle, search, filters, dish sheet with live price, hours and info, branch switcher) | Done |
| Customer preview inside the dashboard (phone frame, branch picker, link actions, unpublished banner) | Done |
| Unit tests for the new pure logic | Done (606 in total) |
| README, STATUS and ARCHITECTURE refresh, final zip | Done |

## Done in this round

- CSV screen: `lib/features/menu/import_export_screen.dart`, `import_export_state.dart`
  (33 tests), `widgets/import_widgets.dart`. Uses the existing `core/logic/menu_csv.dart`.
- QR and tables: `lib/features/qr/` with `qr_models`, `qr_logic` (48 tests),
  `qr_repository`, `qr_render` (cards drawn with dart:ui so Bangla shapes
  correctly), `qr_pdf`, `qr_export`, `qr_assets`, the four screens
  (`qr_tables_screen`, `qr_detail_screen`, `table_edit_screen`, `qr_print_screen`)
  and `widgets/`. `branch_qr_panel.dart` gained a PNG download.
- Customer menu: `lib/features/public_menu/` with `public_menu_models` (9 tests),
  `public_menu_logic` (69 tests), `public_menu_repository`, `public_menu_screen`
  and `widgets/` (header, item card, highlight rails, search and category bar,
  dish sheet, information and branch sheets, state views, `public_menu_view`).
  Sheets are laid over the menu itself (`menu_sheet.dart`) so they work inside the
  preview frame.
- Customer preview: `lib/features/menu/customer_preview_screen.dart` and
  `widgets/phone_frame.dart`. A separate provider (`publicMenuPreviewProvider`) is
  not kept alive, so every visit shows current data.
- `core/theme/menu_palette.dart`: added `open`, `closed` and `caution` status colours.
- Bug fixed: `hours_step.dart` (onboarding) was missing the `session_providers` import.
- Docs: README, `docs/STATUS.md` and `docs/ARCHITECTURE.md` refreshed (manifest now
  lists the QR routes; the customer menu API matches what was built).

## Next: Phase 2 (ordering)

Cart, checkout (dine-in, takeaway, delivery), live orders, payments, receipts and
notifications. The customer menu already has the dish sheet and the price logic
for variants and add-ons (`public_menu_logic.dart`, `core/logic/pricing.dart`); the
"Add to cart" action goes on that sheet.

## Verification

- The Dart analyzer was run over `lib` and `test` against stand-ins for the Flutter,
  Riverpod, Supabase and other packages, and the pure Dart tests were run without
  Flutter. These helper scripts live outside this project and are not shipped; they do
  not replace `flutter analyze` and `flutter test`.
- Before shipping: run `flutter pub get`, `flutter analyze`, `flutter test`, then try
  the flows on an Android device and in Chrome (scan a table QR code, switch language,
  open a dish with variants, print the PDF sheet, import the CSV template).
