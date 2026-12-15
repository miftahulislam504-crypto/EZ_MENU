# Status: Phase 1, Phase 2, Phase 3 and Phase 4 finished

Phase 4 (growth) is finished: see `docs/PHASE4_STATUS.md` for what exists (promotions
and promo codes, combos, customer accounts, loyalty, reservations, advanced reports and
feedback, with the staff order builder, order detail and receipt) and its known limits.

Phase 1 is the core digital menu and Phase 2 is ordering and payments (plan
section 25). This file is an honest inventory. Nothing from the plan has been
dropped; what belongs to later phases is listed at the end.

## Finished

Database (3 migrations, 150 automated checks pass)
- Businesses, members, branches, opening hours, special days, temporary closure
- Categories, items, bilingual names and descriptions, variants and add-ons
  (option groups with additional or absolute pricing), schedules, per-branch
  availability and price overrides, sold-out with automatic return time
- Tables and QR codes (branch, table, takeaway), scan counting, regenerate
- Soft delete and restore, duplicate, reorder, bulk price update, CSV import
- Public menu function for anonymous customers, menu stats, sample menu
- Row level security for every table, storage policies for images

App: account and setup
- Sign up with email code, sign in, forgot password with code, sign out
- Guided onboarding in six steps with resume (restaurant, branch, hours,
  first dish or sample menu, QR code, done)
- Restaurant profile, branding (logo, cover, colour, theme, layout), public
  link and publish switch, account and password
- Branches: list, add, edit, reorder, delete; weekly hours with several periods
  and overnight service; special days; temporary closure
- Home (branch status, menu numbers, shortcuts, setup checklist, share link;
  the Today panel was added in Phase 2)
- More (settings, menu tools, account, coming later list), Help, Terms and
  privacy
- Responsive shell: bottom bar on phones, side rail on wide screens

App: menu management
- Menu overview, categories (tree, icons, reorder, trash with undo), dish list
  (search, filters, sort, bulk actions, reorder, quick add), dish editor
  (bilingual basics, photos, pricing, details, variants and add-ons, schedules,
  per-branch overrides, live customer card preview)
- Availability (quick sold out with auto return time, branch scope, category
  bulk actions, sold-out display setting), bulk price update (preview, apply,
  undo), trash
- CSV import and export: file picker, column check, preview table with create,
  update and skip counts, import in chunks with progress, template and error
  report download, export of the whole menu or of the selected branch's prices and
  availability (`import_export_screen.dart`)

App: QR codes and tables (`lib/features/qr`)
- Table list with zones and capacity, add one table or many at once (for
  example Table 1 to Table 20), edit, switch on and off, delete
- Every table gets its QR code by database trigger; branch, takeaway and
  table codes can be created, replaced (the old code stops working at once),
  switched off and back on
- Code detail with a card preview, link copy and share, scan count, PNG
  download
- Print sheet: choose branch, takeaway or table codes, 1, 2, 4 or 6 cards per
  A4 page, PDF export, print and share. Cards are drawn as images first so
  Bangla text shapes correctly, then placed in the PDF
- Branch QR panel (onboarding and public link) with copy, share and download

App: customer menu (`lib/features/public_menu`)
- The page behind `/m/<restaurant>`, `/m/<restaurant>/<branch>` and
  `/q/<token>`; no sign in. A table or takeaway code shows "Table 5" or
  "Takeaway" on the menu
- Cover, logo, name, branch and area, open or closed status with closing or
  opening time, temporary closure message, welcome note
- English and Bangla toggle (remembered on the device), search that finds
  Bangla and English digits alike, category chips, dietary filters (vegetarian,
  vegan, halal, spicy, gluten free, dairy free), "Available now" switch
- Featured, popular and new rails, list or grid layout by the restaurant's
  setting, three themes and the brand colour
- Dish sheet: photo gallery, price with discount, preparation time, spice
  level, calories, labels, description, ingredients, allergens and note,
  nutrition, when a scheduled dish is served, sold-out state, variants and
  add-ons with the price updating as choices are made and the rules for each
  group shown
- Information sheet: today's hours highlighted, weekly hours, special days,
  address, call, WhatsApp, email, map, website and social links, about us,
  allergen notice, refunds and terms
- Branch switcher when the restaurant has several branches
- Clear screens for a wrong link, a switched off or replaced code, an
  inactive table or branch, and an unpublished menu, in English and Bangla
- Customer preview in the dashboard (`/menu/preview`): the same customer menu
  inside a phone frame, branch picker, link copy, open and share, and a banner
  when the menu is not published (the owner can still see it)

## Phase 2: ordering and payments

Database (3 migrations, 682 automated checks pass in total)
- Orders, order lines, payments, events, order settings, delivery zones, gateway
  credentials and the notification outbox, with row level security. Orders are
  read-only for clients; every change goes through a function that checks the
  role, the status change and the money.
- Functions the app calls: `get_order_options`, `get_order_slots`, `quote_order`,
  `place_order`, `get_order_tracking`, `cancel_order_customer` for customers;
  `set_order_status`, `record_payment`, `record_refund`, `edit_order_items`,
  `get_order_view`, `get_order_stats` for staff; `get_gateway_status`,
  `save_gateway_credentials`, `disconnect_gateway` for payment settings.
- Edge Functions: `payments-init`, `payments-callback`, `notifications-dispatch`.

App: customer side (`lib/features/ordering`)
- Add to cart on the dish sheet, floating cart bar, cart and checkout sheets for
  dine-in (table QR), takeaway and delivery (zones), now or later, cash or online.
- Order page `/o/:token`: live status, progress line, pay online, cancel, call,
  WhatsApp, receipt (print, share, save). Recent orders strip on the menu.

App: restaurant side (`lib/features/orders`, `receipt`, `order_settings`, `home`)
- Orders tab: live board in lanes by status (a list on phones), filters by order
  type, search, History tab with date ranges and paging. Badge with the number of
  orders waiting to be accepted, visible on every screen.
- Order detail `/orders/:id`: customer, items with choices and notes, payment and
  refund history, timeline, call and WhatsApp (hidden for roles that may not
  contact customers).
- Actions with role checks: accept or decline, preparing, ready, served or
  delivered, cancel with a reason, collect payment (cash change worked out),
  refund, edit items (change a quantity or remove a line, with a reason).
- New-order alert: sound, badge, on-screen message with View, repeat while an order
  waits, quiet hours, sound choice, per-device settings (More, Order alerts). Works
  while the app or the browser tab is open; there is no push when it is closed. A
  browser that blocks sound until a tap shows a banner to turn it on.
- Receipt: preview in English or Bangla, 80 mm roll or A4, print, share or download
  PDF, save image, share or copy text, WhatsApp to the customer.
- Settings (More): Order settings, Payment settings (cash rules, online payment
  rules, SSLCommerz connect with test or live mode, disconnect), Delivery settings
  (rules and zones), Order alerts. Order and payment settings need owner or admin;
  zones need manager or above.
- Home Today panel: orders open right now, orders waiting too long, today's orders,
  sales, average order, cancelled, orders by type, money collected by method, best
  sellers and latest orders. Waiters and kitchen staff see counts, best sellers and
  latest orders but not sales figures (a display rule only).

## Phase 3: restaurant operations (finished)

Database (4 more migrations, 1318 automated checks pass in total)
- Roles and permissions (16 keys, role defaults, custom roles, branch scope), staff list
  and invitations, activity log, PIN lock.
- Floors, tables with a place on the floor, table sittings (seat, merge, move, release,
  clear), service requests (call waiter, request bill), waiter board and performance.
- Bill: pay the whole bill, pay chosen dishes (`quote_items_payment`), refunds stay on
  the order module.
- Kitchen: stations, categories per station, item-level status with the order status
  kept in step, priority, sold out, kitchen performance.
- Delivery and riders, scheduled orders with slot capacity, staff-created orders
  (`quote_staff_order`, `create_staff_order`), add dishes to a running order, assign an
  order, reorder lines.

App
- Navigation: Kitchen and Tables tabs shown by permission, with count badges; groups in
  More for the kitchen and floor, deliveries and bookings, and people.
- Kitchen display, sold out, kitchen stations, kitchen performance.
- Tables tab, table session (bill, payment, split by dish or equally, merge, move,
  release, waiter, clear), calls and bill requests, My service, waiter performance,
  floors and layout editor.
- Staff order builder (`/orders/new`): dine-in, takeaway and delivery, server price,
  booked time, priority, assign, add dishes to a running order, order again. Reached from
  New order on Home and Orders, Take an order on a table and its bill, and Add dishes and
  Order again on the order detail.
- Deliveries (`/orders/delivery`): four lanes, choose or change a rider, send out, mark
  delivered, cash to collect; Riders and Delivery numbers.
- Booked orders (`/orders/scheduled`): per-day list, busy quarter hours, change the time.
- Order detail: who is in charge, who took, accepted and served the order, the rider, the
  booked time, Add dishes and Order again.
- Operations settings (`/more/operations-settings`): kitchen dish tracking and partial
  ready, late warning, booked order lead time and slot limit, whether guests may change
  the time, call waiter and request bill switches.
- Team (`/more/staff`): list, invite, member detail, roles and the permission matrix
  (`/more/roles`), activity log (`/more/activity`).
- PIN lock (`/more/pin`): set, change or remove a PIN, lock now, auto lock choice. The lock
  screen sits above the whole app.
- Customer order page: call a waiter, request the bill, change the time of a booked order.

Known limits
- The PIN lock only unlocks the screen; it never replaces signing in. It locks after the
  app was away for the chosen time and on a cold start, not on idle.
- A person who belongs to more than one business has no business switcher yet.
- Equal split is recorded as one payment per share; the split itself is not stored.
- `customers.contact` hides phone and address only in the RPC views and the app; the
  `orders` table stays readable to every member of the business.
- The UI was not compiled here. See the verification notes below.

## Not in Phase 2 (moved on purpose)

- Push to a closed app or tab (web push and mobile push need a push service).
- Home sales trend chart, full Reports pages and exports: Phase 4 with advanced
  analytics. Today covers today's sales, order count, payment summary and best
  sellers.
- Staff-created orders, duplicate or reorder, staff assignment on an order, adding a
  different dish to a running order or table bill, call waiter and request bill: built in
  Phase 3.
- Customer SMS and email on/off switches on a settings screen. Messages go out
  through the outbox once a provider is connected.
- Online refunds are recorded in EZ Menu; the gateway returns the money.

## Later phases

Phase 4: promotions and promo codes, combos, customer accounts,
loyalty, reservations, advanced analytics and branch comparison, feedback.
The More screen lists them honestly with their phase.

## How this was checked, and what that does not prove

The environment this was written in has no Flutter SDK and cannot download one.
- Database: all ten migrations run against an in-memory Postgres; 1318 checks pass
  (150 for Phase 1, the rest for ordering, payments, Home numbers, Edge Function logic
  and the Phase 3 operations, with the privilege and isolation checks).
- Pure Dart logic: 1196 unit tests pass in 56 files, run without Flutter. Phase 3 added
  tests for delivery, booked orders, the team and roles, the PIN rules, the operations
  settings, the staff order flow and the order model and label additions.
- The whole `lib` folder was also analyzed against the real Flutter 3.38 framework, real
  Riverpod and go_router, with small stand-ins for Supabase and the other plugins. The
  Phase 3 round added no findings. The 125 that remain come from the stand-ins (image
  picker, url launcher, fonts, file saver and similar) and from older lint notes.
- The helper scripts for these checks live outside the project and are not shipped. They
  do not replace `flutter analyze` and `flutter test`.
- Every column and function the new screens use was checked against the
  migrations, including each key the customer menu reads from
  `get_public_menu`.
- The Flutter UI has never been compiled or run, so layout, animation, gesture
  behaviour, alert sound, printing and sharing are untested. The Edge Functions have
  not run on Deno and no real SSLCommerz, SMS or email account was used. Expect to fix a few compile errors and
  visual details on the first `flutter analyze` and run. Package versions in
  `pubspec.yaml` were chosen from memory and not verified against pub.dev.

First things to try on a device: scan a table QR code on a phone, place a cash order,
hear the alert on the Orders tab, accept it, collect the payment, print the receipt,
refund part of it, then connect an SSLCommerz sandbox account and place an online
order. Also open the PDF print sheet and import the CSV template.
