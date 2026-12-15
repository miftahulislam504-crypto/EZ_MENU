# EZ Menu

Digital menu and smart ordering platform for restaurants, cafes, bakeries and
food courts in Bangladesh. One Flutter codebase (Android, iOS, web) on Supabase
(Postgres, Auth, Storage, RPC, row level security).

Phase 1 (digital menu, QR codes and tables, customer menu) and Phase 2 (ordering and
payments) are finished. Customers add dishes to a cart, check out for dine-in, takeaway
or delivery, pay in cash or online and follow the order on their phone. The restaurant
works the same orders from the Orders tab: a live board with a new-order sound and
badge, order detail, payments, refunds, item corrections and receipts to print or
share, with order, payment and delivery settings and a Today panel on Home. Read
`progress.md` first for the exact state (including what moved to Phase 3 and 4), then
`docs/STATUS.md`. The Flutter UI has not been compiled for a device yet.

Phase 3 (restaurant operations) is finished: the kitchen display, the Tables tab with the
table bill, bill split and merge, service requests, the waiter screen and the floor
layout editor, staff-taken orders (New order, Add dishes, Order again, assign), deliveries
with riders, booked orders, the operations settings, the team with roles, permissions,
activity log and PIN lock, and the customer buttons to call a waiter, request the bill
and change the time of a booked order. `progress.md` lists what was checked and the known
limits.

Phase 5 (advanced and scale) is in progress: kitchen station routing and printer support, and
customer segments with automated campaigns, are finished (see `progress.md` and
`docs/PHASE5_STATUS.md`); POS/ERP and stock integration, multi-brand, and advanced exports and
insights come next.

Phase 4 (growth) is finished: promotions and promo codes, combos and set menus, customer
accounts with phone code sign in and order history, loyalty points and tiers, reservations,
advanced reports with branch comparison and feedback, on the restaurant side, the customer
menu and the staff order builder (promo code, discount with a reason, combos, itemised
discount lines on the order detail and the receipt). `docs/PHASE4_STATUS.md` has the exact
list and the known limits.

Before ordering works against a real project, apply all migrations in
`supabase/migrations` and deploy the Edge Functions in `supabase/functions`
(see `supabase/functions/README.md`).

## What you need

- Flutter 3.35 or newer (Dart 3.9)
- A Supabase project (the free tier is enough to start)
- Node 20 or newer, only for the database tests in `tools/db-test`

## Set up

1. Create the database. In the Supabase SQL editor, or with the Supabase CLI
   (`supabase db push`), run the ten files in `supabase/migrations` in order.
2. In Supabase, open Authentication and then Email templates. The sign-up and
   password recovery emails must contain the one-time code, for example
   `Your code is {{ .Token }}`. The app verifies the code, not a link.
3. Copy `env.example.json` to `env.json` and fill it in:
   - `SUPABASE_URL` and `SUPABASE_ANON_KEY`: Project settings, API.
   - `PUBLIC_BASE_URL`: where the web app will be hosted, for example
     `https://menu.your-domain.com`. QR codes and share links use it.
   - `SUPPORT_EMAIL`: optional. The Help screen hides the contact row when empty.
4. Create the platform folders once: `flutter create . --platforms=android,ios,web`
   (keep this project's `web/index.html` and `web/manifest.json` if asked).
5. `flutter pub get`

## Run and build

```
flutter run -d chrome --dart-define-from-file=env.json
flutter build web --release --dart-define-from-file=env.json
```

Host the `build/web` folder anywhere that can rewrite every path to
`index.html` (`vercel.json` and `web/_redirects` are included), because the
customer menu lives at `/m/<restaurant>/<branch>` and `/q/<qr-token>`.

## Checks

```
flutter analyze
flutter test
cd tools/db-test && npm install && npm test
```

## Layout

```
supabase/migrations   schema, row level security, storage, functions
supabase/functions    Edge Functions: online payment, customer messages
lib/core              theme, widget kit, session, Supabase access, pure logic
lib/app               router and app shell
lib/features          auth, onboarding, business, branches, menu, qr,
                      public_menu (customer menu), ordering (cart, checkout,
                      tracking), orders (live board, detail), receipt,
                      order_settings, home, more, ...
test/                 unit tests for pure Dart logic (1446 checks)
tools/db-test         runs the migrations in an in-memory Postgres (1832 checks)
docs/ARCHITECTURE.md  conventions and database notes
docs/STATUS.md        what is built and what is not
```
