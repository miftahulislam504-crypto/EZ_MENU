# EZ Menu architecture and conventions

This file describes how the app is organised and the rules every screen
follows. Read it before adding a screen. When this file and habit disagree,
follow this file. If it does not cover something, add the smallest thing inside
the feature folder you are working in.

## 1. What is being built (Phase 1, Phase 2 and Phase 3 are built)

Source of truth: `EZ_Menu_Feature_Plan.md` in the Claude project (28 sections).
Phase 1 scope (Section 25): restaurant registration and profile, branch setup,
category and food item management, variants and add-ons, QR code generation,
customer mobile menu, menu language support, sold out and availability control.
Also in Phase 1: login, registration, forgot password, OTP verification (19.2),
guided onboarding (3, 19.2), business hours (3.3), branding (3.4), bulk menu
tools (4.5), QR and table screens (5.1, 19.6), home dashboard for menu stats (19.3).

Phase 2 scope (Section 25): cart and checkout, dine-in, takeaway and delivery
ordering, live order management, order status tracking, cash payment, online
payment (SSLCommerz), receipt and invoice, customer notification (SMS and email
outbox). On the restaurant side: Orders tab (board, detail, actions), payment,
refund and item edit screens, new-order alert and badge, order, payment and
delivery settings, Home "Today" panel. `progress.md` lists the few pieces that
moved to a later phase (push when the app is closed, sales trend chart and full
reports, staff-created orders, adding a dish to a running order).

Not built yet (do not build in a Phase 2 fix, do not fake): kitchen display,
floors and floor plans, table status, waiter workflow, staff and roles screens,
promotions, reports pages, customer accounts. Where the UI hints at them, say
plainly that they arrive in a later phase.

Project rules from the owner: NO emojis anywhere (code, copy, comments, docs).
English UI and UX copy. Premium, smooth look. Content inside the menu (food
names, descriptions) can be Bangla. No feature from the plan may be silently
dropped: if something in your scope is hard, build the simple honest version
and say so plainly in the UI.

## 2. Stack and layout

Flutter (Android, iOS, Web) with Supabase (Postgres, Auth, Storage, RPC, RLS).
State: flutter_riverpod 2.6 (no code generation). Navigation: go_router 14.
Fonts: Anek Bangla through google_fonts. Dart ^3.9.

```
lib/
  main.dart                      entry point (done)
  app/                           app.dart, router.dart, routes.dart (done)
  core/
    config/env.dart              build-time settings
    logic/                       pure Dart, no Flutter imports, unit tested
    session/                     Business, Branch, providers, BranchStatus
    supabase/                    client, friendlyError, ImageUploadService
    theme/                       AppColors, AppTheme, AppPalette, Sp, Rad
    utils/                       json_utils, public_links, launch, nav, validators
    widgets/                     shared widget kit (import widgets.dart)
  features/
    shell/ home/ more/ qr/ splash/ help/
    auth/ onboarding/ business/ branches/
    menu/
    public_menu/                 customer menu
    ordering/                    customer cart, checkout, order page /o/:token
    orders/                      restaurant Orders tab, order detail, alerts
    receipt/                     receipt document, image, PDF, share sheet
    order_settings/              order, payment, delivery, alert settings
```

Keep a feature's code inside its own folder. Core files are shared: you may ADD to core when you must (a new widget, a new helper) but
do not change existing signatures.

## 3. Conventions

Imports: relative only (`../../core/widgets/widgets.dart`). No `package:ez_menu`.
Use `import '../../core/widgets/widgets.dart';` for the widget kit and theme.

Theme access: `context.colors` (ColorScheme), `context.textStyles`,
`context.palette` (muted, line, success, warning, danger, accent and soft
variants), `context.isCompact`, `context.isWide`. Spacing `Sp.xs..xxl`, radii
`Rad.control/panel/sheet`. Never hard-code colors except the customer menu,
which themes itself from the business brand colour.

Structure of a form screen:

```dart
AppPage(
  title: 'Restaurant profile',
  body: Form(key: _form, child: Column(children: [FormSection(...), ...])),
  bottomBar: StickyActionBar(child: AppButton(label: 'Save changes', expand: true, loading: _saving, onPressed: _save)),
)
```

Lists and settings use `ListGroup` + `ListRow` (a single white panel with
hairline dividers), not a grid of identical cards. Use `StatusPill` for state,
`EmptyState` for empty lists (say what the screen is for and offer the action),
`ErrorState` through `AsyncValueView` for failures, `SkeletonList` for loading
lists, `confirmAction` for destructive steps, `showAppSheet` for pickers,
`showToast` and `runWithToast` for results.

Copy rules: sentence case ("Add item", not "Add Item" or "ADD ITEM"). A button
names the action ("Save changes", "Publish"). The toast repeats the verb
("Saved", "Published"). Errors say what happened and what to do, never
apologise, always go through `friendlyError(error)`. No "->" or arrow glyphs,
no strings joined with middle dots, no ALL CAPS labels, no exclamation marks.

Accessibility: every icon-only button has a `tooltip`; custom tappables have
`Semantics`; touch targets are at least 44 logical pixels; do not rely on
colour alone (pair colour with a label or icon).

Avoid deprecated or removed Flutter API (this code cannot be compiled where it
is written, so it has to be right the first time):
- colours: `color.withValues(alpha: x)`, never `withOpacity`; `color.r/g/b/a`
  (doubles), never `.red/.green/.blue/.alpha/.value`.
- `WidgetStateProperty` / `WidgetState`, never `MaterialStateProperty`.
- no `DropdownButtonFormField(value:)`, no `Radio` / `RadioListTile`
  (`groupValue` is deprecated): use `SelectField<T>` and `SegmentedChoice<T>`.
- `PopScope`, never `WillPopScope`. `MediaQuery.sizeOf(context)`, never
  `MediaQuery.of(context).size`. `Theme.of(context).colorScheme.surface`, never
  `.background`. `CardThemeData`, `DialogThemeData`. No `textScaleFactor`.
- `Switch` / `SwitchListTile`: use `SwitchRow` from the widget kit.
- `await` before using a `BuildContext` needs `if (!mounted) return;` (State)
  or `if (!context.mounted) return;` first.
- `const` constructors wherever possible; `final` locals; no `print`.

Data access: one repository class per feature that takes a `SupabaseClient`
(`ref.watch(supabaseClientProvider)`). UI never calls Supabase directly except
trivial reads. Table and column names must match the migrations EXACTLY (the
migrations in `supabase/migrations/` are the schema; read them, do not guess).
Writes go through PostgREST (`from(...).insert/update/delete`) or the RPCs in
section 5. After a write, invalidate the providers that show that data.
Convert empty text to null with `emptyToNull` (core/utils/json_utils.dart).
Read JSON with the `JsonMapReader` helpers (`j.str`, `j.integer`, `j.boolean`,
`j.numberOrNull`, `j.date`, `j.stringList`), never raw casts.

Pure logic that does not need Flutter (parsing, formatting, pricing, layout
math) goes in a file with NO `package:flutter` import so it can be unit tested
in this environment. Use what already exists in `core/logic/`: `slugify`,
`slugCandidates`, `isValidSlug`, `BdPhone`, `formatMoney`, `formatAmount`,
`parseAmount`, `toBanglaDigits`, `pickText`, `pickTextOr`, `dashboardName`,
`computeItemPrice` + `PricedGroup`, `CsvCodec`, hours helpers (`formatClock`,
`formatPeriod`, `summarizeWeek`, `weekOrderBangladesh`, `ClockTime`,
`parseClock`, `clockToDb`, `HoursPeriod`).

Navigation: `context.go(path)` between tabs, `context.push(path)` to drill in,
`popOrGo(context, fallbackPath)` (core/utils/nav.dart) to go back. Always use
the constants and builders in `lib/app/routes.dart`.

Bilingual content: every customer-visible text is a pair of columns `_en` and
`_bn`. Dashboard screens show `pickText`/`dashboardName` (English first). Forms
use `BilingualFields`. At least one of the two names is required.

## 4. Screen and class manifest

The router (`lib/app/router.dart`, already written) imports EXACTLY these files
and constructs EXACTLY these classes. Names, paths and constructor parameters
are fixed. Each is a widget (ConsumerWidget or ConsumerStatefulWidget) with a
`const` constructor and `super.key`.

| Path | File | Class and constructor |
|------|------|-----------------------|
| /login | features/auth/login_screen.dart | `LoginScreen()` |
| /signup | features/auth/signup_screen.dart | `SignUpScreen()` |
| /verify?email= | features/auth/verify_email_screen.dart | `VerifyEmailScreen({required String email})` |
| /forgot-password?email= | features/auth/forgot_password_screen.dart | `ForgotPasswordScreen({String? initialEmail})` |
| /onboarding | features/onboarding/onboarding_screen.dart | `OnboardingScreen()` |
| /more/profile | features/business/business_profile_screen.dart | `BusinessProfileScreen()` |
| /more/branding | features/business/branding_screen.dart | `BrandingScreen()` |
| /more/public-link | features/business/public_link_screen.dart | `PublicLinkScreen()` |
| /more/account | features/business/account_screen.dart | `AccountScreen()` |
| /more/branches | features/branches/branch_list_screen.dart | `BranchListScreen()` |
| /more/branches/new, /more/branches/:id | features/branches/branch_edit_screen.dart | `BranchEditScreen({String? branchId})` |
| /more/branches/:id/hours | features/branches/branch_hours_screen.dart | `BranchHoursScreen({required String branchId})` |
| /menu | features/menu/menu_overview_screen.dart | `MenuOverviewScreen()` |
| /menu/categories | features/menu/category_list_screen.dart | `CategoryListScreen()` |
| /menu/categories/new?parent=, /menu/categories/:id | features/menu/category_edit_screen.dart | `CategoryEditScreen({String? categoryId, String? parentId})` |
| /menu/items?category= | features/menu/item_list_screen.dart | `ItemListScreen({String? categoryId})` |
| /menu/items/new?category=, /menu/items/:id | features/menu/item_edit_screen.dart | `ItemEditScreen({String? itemId, String? categoryId})` |
| /menu/availability | features/menu/availability_screen.dart | `AvailabilityScreen()` |
| /menu/bulk-prices | features/menu/bulk_price_screen.dart | `BulkPriceScreen()` |
| /menu/import-export | features/menu/import_export_screen.dart | `ImportExportScreen()` |
| /menu/trash | features/menu/trash_screen.dart | `TrashScreen()` |
| /menu/preview | features/menu/customer_preview_screen.dart | `CustomerPreviewScreen()` |
| /qr | features/qr/qr_tables_screen.dart | `QrTablesScreen()` |
| /qr/code/:id | features/qr/qr_detail_screen.dart | `QrDetailScreen({required String qrId})` |
| /qr/print | features/qr/qr_print_screen.dart | `QrPrintScreen()` |
| /qr/tables/new, /qr/tables/:id | features/qr/table_edit_screen.dart | `TableEditScreen({String? tableId})` |
| /m/:business, /m/:business/:branch, /q/:token | features/public_menu/public_menu_screen.dart | `PublicMenuScreen({String? businessSlug, String? branchSlug, String? qrToken})` |
| /orders | features/orders/orders_screen.dart | `OrdersScreen()` (board, list, History) |
| /orders/:id | features/orders/order_detail_screen.dart | `OrderDetailScreen({required String orderId})` |
| /more/order-settings | features/order_settings/order_settings_screen.dart | `OrderSettingsScreen()` |
| /more/payment-settings | features/order_settings/payment_settings_screen.dart | `PaymentSettingsScreen()` |
| /more/delivery-settings | features/order_settings/delivery_settings_screen.dart | `DeliverySettingsScreen()` |
| /more/order-alerts | features/order_settings/order_alerts_screen.dart | `OrderAlertsScreen()` |
| /o/:token | features/ordering/order_tracking_screen.dart | `OrderTrackingScreen({required String token, String? payResult})` |

Other screens already in the app: `SplashScreen`, `HomeScreen`, `MoreScreen`,
`HelpScreen`, `LegalScreen`, `AppShell`, `BranchSwitcher`.

Screens inside the dashboard sit in the shell (a bottom bar or side rail is
provided): build them as `AppPage` (it has its own app bar). The login,
sign-up, verify, forgot-password, onboarding and customer menu screens are
full-screen and must provide their own `Scaffold`.

Router behaviour you can rely on (see `decideRedirect` in router.dart):
signed-out people are sent to /login; a signed-in person with no business, or a
business whose `onboarding_completed_at` is null, is sent to /onboarding; once
setup is complete the auth screens and onboarding redirect to /home. The forgot
password screen is reachable both signed in and signed out, because the
recovery code signs the person in before the new password is saved: do the
verify and the password update in ONE repository call that does not touch
widget state in between, and only then navigate to `AppRoutes.home`.

### Cross-feature APIs (agreed signatures)

The customer menu module (`features/public_menu/`) provides:

```dart
/// What to load. Value equality so it can key a provider family.
class PublicMenuRequest {
  const PublicMenuRequest({this.businessSlug, this.branchSlug, this.qrToken, this.preview = false});
}
/// publicMenuProvider(request): the customer's menu. Kept alive while the page
/// is open because a QR visit counts as one scan.
/// publicMenuPreviewProvider(request): the same menu for the dashboard preview,
/// dropped when the screen closes so every visit shows the latest data.

/// widgets/public_menu_view.dart. The whole customer menu without a Scaffold
/// around it: used full screen by PublicMenuScreen and, with embedded: true,
/// inside the phone frame of the dashboard preview.
class PublicMenuView extends StatefulWidget {
  const PublicMenuView({super.key, required this.data, this.embedded = false,
      this.onSelectBranch, this.initialBangla, this.onLanguageChanged});
  final PublicMenuData data;          // already loaded (get_public_menu)
  final bool embedded;                // no device safe-area padding
  final ValueChanged<PublicBranchLink>? onSelectBranch;  // null hides the switcher
}
```
The view receives loaded data; loading, errors and the "no menu" screens belong
to the caller (`PublicMenuScreen`, `CustomerPreviewScreen`). Item and
information sheets are laid over the menu inside its own area (`MenuSheetHost`)
rather than with `showModalBottomSheet`, so they stay inside the phone frame.
`request.preview == true` passes `p_preview: true` to `get_public_menu`, which
only works for signed-in members, shows an unpublished menu and does not count
a QR scan. Customer menu colours come from `core/theme/menu_palette.dart`
(the one place with fixed colours); read them with `context.menu` inside the
view. `PublicMenuView` takes an optional `OrderingSession` (the branch's order options
and a device-saved cart, built by `features/ordering/ordering_host.dart`). With it the
dish sheet shows Add to cart, a floating cart bar opens the cart and checkout sheets,
and a placed order opens `/o/<token>` (`order_tracking_screen.dart`). Without it (the
dashboard preview) dishes open for viewing only. Prices always come from the server:
`quote_order` for the checkout summary, `place_order` for the order itself.

The restaurant order module (`features/orders/`) provides:

```dart
/// orderBoardProvider: the live orders of the selected branch (new, accepted,
/// preparing, ready, served, out for delivery, awaiting payment). Loads once,
/// follows realtime changes (debounced) and re-reads every 15 seconds. The first
/// load never rings; only orders that arrive after it do. It is watched by
/// AppShell, so alerts and the badge work from every dashboard screen.
/// orderBadgeProvider: the number of orders waiting to be accepted (the badge).
/// orderPermissionsProvider: OrderPermissions for the signed-in role
/// (canOperate, canTakePayments, canCancel, canEditItems, canRefund,
/// canContactCustomer, canSeeSales, canManageSettings, canManageZones). These
/// mirror the database checks only to hide buttons that would be refused.
/// ordersRepositoryProvider: reads orders; every write is an RPC that returns the
/// full staff order view (OrderView.tryParse).

/// widgets/order_flow.dart: OrderFlow.advance / cancel / collect / refund /
/// editItems open the sheet in widgets/order_sheets.dart, call the RPC and give
/// back the updated OrderView.

/// features/receipt/receipt_sheet.dart
Future<void> showReceiptSheet(BuildContext context, WidgetRef ref, OrderView view);
Future<void> showCustomerReceiptSheet(BuildContext context, OrderView view,
    {required bool bangla, required String trackingUrl});

/// features/home/today_panel.dart: todayStatsProvider(MenuStatsKey) reads
/// get_order_stats and reads again when the live board changes; TodayPanel is
/// placed on HomeScreen.
```

Pure logic with no Flutter imports (tested on a plain Dart VM): `order_summary`,
`order_actions`, `payment_logic`, `item_edit_logic`, `order_stats`, `alert_tone`
(the alert sounds are WAV data built in Dart), `board_engine`, `timeline_text`,
`order_permissions`, `receipt_doc`, `order_settings_models`, `home/today_logic`.
Screens only draw what these return. Alerts and sound prefs are per device
(`SharedPreferences`, key `order_alert_prefs`); settings stored in the database
are per branch (`order_settings`, `delivery_zones`) or per business (gateway).
The gateway secret is written through `save_gateway_credentials` and never read back.
The receipt is drawn with dart:ui first (so Bangla shapes correctly), then placed in
a PDF; the preview is the same image.

`features/qr/branch_qr_panel.dart` (used by onboarding step 5):

```dart
/// Shows the active branch QR code with copy and share actions. The
/// full QR module extends it with download and print.
class BranchQrPanel extends ConsumerWidget {
  const BranchQrPanel({super.key, required this.branch});
  final Branch branch;
}
```

Phase 3 screens that exist (the router imports these; the Kitchen and Tables tabs are
router branches 5 and 6, see `ShellTab.branchIndex`):

| Path | File | Class |
|------|------|-------|
| /kitchen | features/kitchen/kitchen_screen.dart | `KitchenScreen()` |
| /kitchen/sold-out | features/kitchen/sold_out_screen.dart | `SoldOutScreen()` |
| /kitchen/stations | features/kitchen/kitchen_setup_screen.dart | `KitchenSetupScreen()` |
| /kitchen/performance | features/kitchen/kitchen_performance_screen.dart | `KitchenPerformanceScreen()` |
| /tables | features/tables/tables_screen.dart | `TablesScreen()` |
| /tables/session/:id | features/tables/table_session_screen.dart | `TableSessionScreen({required String sessionId})` |
| /tables/floors | features/tables/floor_setup_screen.dart | `FloorSetupScreen()` |
| /tables/requests | features/tables/service_requests_screen.dart | `ServiceRequestsScreen()` |
| /tables/waiter | features/tables/waiter_screen.dart | `WaiterScreen()` |
| /tables/waiters | features/tables/waiter_performance_screen.dart | `WaiterPerformanceScreen()` |

More Phase 3 screens (all under the Orders and More branches of the router):

| Path | File | Class |
|------|------|-------|
| /orders/new | features/orders/staff_order_screen.dart | `StaffOrderScreen({required StaffOrderArgs args})` |
| /orders/delivery | features/delivery/delivery_screen.dart | `DeliveryScreen()` |
| /orders/delivery/riders | features/delivery/riders_screen.dart | `RidersScreen()` |
| /orders/delivery/stats | features/delivery/delivery_stats_screen.dart | `DeliveryStatsScreen()` |
| /orders/scheduled | features/scheduled/scheduled_screen.dart | `ScheduledScreen()` |
| /more/operations-settings | features/order_settings/operations_settings_screen.dart | `OperationsSettingsScreen()` |
| /more/staff, /more/staff/invite, /more/staff/member/:userId | features/staff/ | `StaffScreen()`, `StaffInviteScreen()`, `StaffMemberScreen({required String userId})` |
| /more/roles, /more/roles/new, /more/roles/:id | features/staff/ | `RolesScreen()`, `RoleEditorScreen({String? roleId})` |
| /more/activity | features/staff/activity_screen.dart | `ActivityScreen()` |
| /more/pin | features/lock/pin_screen.dart | `PinScreen()` |

Opening the staff order builder: `context.push(AppRoutes.orderNew)` for a blank order, or
`AppRoutes.orderNewFor(type:, tableId:, sessionId:, copyOf:, addTo:)`. A `sessionId` seats the
order at the table of that sitting; `copyOf` starts from an earlier order; `addTo` only
collects dishes for a running order. Fixed words under `/orders` (`new`, `delivery`,
`scheduled`) are routed before `:id`.

The PIN lock is `features/lock/`: `LockController` (state), `LockGate` (wraps the whole app
in `app/app.dart`, watches the app lifecycle and draws `LockScreen` in its own Navigator
above the app) and `AutoLockNotifier` (minutes, kept per device). The lock never replaces
signing in. The order detail screen shows `OrderOpsCard` (orders/widgets/order_ops_card.dart),
whose pure helpers are in `orders/order_ops_logic.dart`.

Phase 3 modules follow the same layering: pure logic in files without Flutter imports
(`kitchen_logic.dart`, `table_logic.dart`, `staff_order_logic.dart`, `staff_order_flow.dart`,
`delivery_logic.dart`, `scheduled_logic.dart`, `staff_logic.dart`, `operations_models.dart`,
`core/logic/access.dart`)
with unit tests, models, a repository over the RPCs, Riverpod providers, then screens.
Live data uses `core/live/live_refresh.dart` (`keepFresh`: realtime channel, debounce and a
periodic refresh). Do not call `ref.watch` inside a builder callback; watch in `build` and
pass the value down. The shell shows only the tabs `visibleTabs(access)` returns.

After changing hours or a temporary closure:
`ref.invalidate(branchStatusProvider(branchId))` (core/session/branch_status.dart),
and after changing a business or branch: `ref.refreshBusiness()` or
`ref.refreshBranches()` (core/session/session_providers.dart).
All screens follow the dashboard's branch: `ref.watch(selectedBranchProvider)`
(a `Branch?`), the business is `ref.watch(currentBusinessProvider)` or
`currentBusinessIdProvider`.

Onboarding steps. `businesses.onboarding_step` records progress
so a person who closes the app resumes where they stopped:
0 nothing saved yet, 1 profile saved, 2 first branch saved, 3 hours saved (or
skipped), 4 first menu saved (or skipped), 5 QR step seen. Completing sets
`onboarding_step = 6` and `onboarding_completed_at = now()`; only then does the
router release the person to /home. The six visible steps are: Restaurant,
Branch, Opening hours, First menu, QR code, Done (plan 19.2). Steps 3 and 4 may
be skipped; 1 and 2 may not. Step 4 offers "Add my first category and item"
(a short form) and "Use a sample menu" (RPC `seed_sample_menu`).

## 5. Database facts you need

Read the ten migrations (three for Phase 1, three for Phase 2, four for Phase 3). Phase 3 adds floors, table sittings, staff, roles, kitchen stations, riders and the staff order functions; its tests are in `tools/db-test/phase3.mjs`. Phase 2 adds:
`orders`, `order_counters`, `order_items`, `order_events`, `payments`, `order_settings`
(one row per branch), `delivery_zones`, `payment_gateway_configs` (credentials, secret
never readable by clients), `payment_webhook_events` and `notification_outbox`. Clients may only read orders (row
level security); staff write through `set_order_status`, `record_payment`,
`record_refund`, `edit_order_items` (each returns the full order view) and read with
`get_order_view` and `get_order_stats`. Customers use `get_order_options`,
`get_order_slots`, `quote_order`, `place_order`, `get_order_tracking` and
`cancel_order_customer`; only the service role confirms an online payment
(`confirm_gateway_payment`, `fail_gateway_payment`). Gateway settings go through
`get_gateway_status`, `save_gateway_credentials` and `disconnect_gateway`. Order
settings are writable by owner and admin, delivery zones by manager and above. The
Edge Functions in `supabase/functions` (`payments-init`, `payments-callback`,
`notifications-dispatch`) hold the gateway and message provider calls.

Phase 1 highlights:

- Tables: profiles, businesses, business_members, branches, branch_hours,
  menu_categories, menu_items, item_schedules, item_option_groups,
  item_options, branch_category_settings, branch_item_settings,
  restaurant_tables, qr_codes. Row level security limits every dashboard
  query to the signed-in member's business; you do not add business filters for
  security, only for correctness (for example `.eq('business_id', id)`).
- Anonymous visitors cannot read tables. The customer menu loads ONLY through
  `rpc('get_public_menu', params: {p_business_slug, p_branch_slug, p_qr_token,
  p_preview})`, which returns a jsonb document (see the SQL header and body).
- Soft delete: `menu_categories` and `menu_items` have `deleted_at`. Normal
  lists filter `deleted_at is null` (`.isFilter('deleted_at', null)`).
- RPCs (all callable by signed-in users): `is_business_slug_available(p_slug,
  p_exclude_business)`, `is_branch_slug_available(p_business_id, p_slug,
  p_exclude_branch)`, `reorder_menu_categories(p_ids uuid[])`,
  `reorder_menu_items(p_ids uuid[])`, `bulk_adjust_prices(p_item_ids, p_mode,
  p_value, p_target, p_round_whole, p_branch_id)`, `copy_option_groups(p_from_item,
  p_to_item)`, `duplicate_menu_item(p_item_id)`, `duplicate_menu_category(
  p_category_id, p_include_items)`, `soft_delete_category(p_category_id)`,
  `restore_category(p_category_id)`, `restore_menu_item(p_item_id)`,
  `import_menu_items(p_business_id, p_rows jsonb, p_update_existing)`,
  `create_qr_code(p_branch_id, p_kind, p_table_id, p_label)`,
  `regenerate_qr_code(p_qr_id)`, `get_menu_stats(p_business_id, p_branch_id)`,
  `seed_sample_menu(p_business_id)`, `branch_status(p_branch_id, p_at)`.
- Item soft delete is an update of `deleted_at` (`now()` or null to restore via
  `restore_menu_item`). Category delete must use `soft_delete_category`.
- A new branch automatically gets a branch QR code (trigger). A new table
  automatically gets a table QR code (trigger).
- Storage buckets `brand-assets` (logo, cover) and `menu-images` (categories,
  items). Upload with `ImagePickerField`, `MultiImageField` or
  `ref.read(imageUploadServiceProvider).pickAndUpload(...)`; paths start with
  the business id automatically.

## 6. Quality bar and verification

Checks that ship with the project:

- `tools/db-test`: runs the ten migrations in an in-memory Postgres and
  checks schema, row level security, storage policies and every RPC, plus the
  Edge Function request, signature and message logic (682 checks;
  `cd tools/db-test && npm install && npm test`).
- `test/`: 920 unit tests for pure Dart logic (slugs, Bangladesh phone numbers,
  money, localized text, item pricing, CSV, opening hours, hours editing,
  menu management, QR and tables, CSV import screen state, the public menu
  models and logic, cart and order parsing, order board, actions, payments,
  item edits, alert tone, receipt document, order settings, Home Today figures).
  Run with `flutter test`.

Pure logic that does not need Flutter lives in files with no `package:flutter`
import so it can be tested without a device. Every column or RPC parameter a
screen references must exist in the migrations; check the SQL before adding
one. Run `flutter analyze` and `flutter test` before every release.

## 7. Phase 4 additions (growth)

- Database: `20261203000100` to `20261203000400`. Earlier functions were renamed and
  wrapped, never rewritten (`quote_order`, `place_order`, `create_staff_order`,
  `complete_notification` keep their old behaviour inside a wrapper).
- Customer accounts: the app keeps the sign in token per business (`customerTokenProvider`
  in `lib/features/account/customer_token.dart`) and passes it as `p_customer_token`. The
  database never accepts a customer id from the app. Customer functions answer
  `{ok:false, error:code}` or `{error:code}` for expected problems; staff functions raise.
- Quote JSON: `discount_total` is the sum of `promo_discount`, `manual_discount` and
  `loyalty_discount`; `promotions[]`, `code_status`, `blockers` (`promo_invalid`,
  `points_invalid`), `issues` for combos and a `loyalty` block ride on the same quote.
  A combo is several dish rows sharing the `index` of one cart line, each with a `combo`
  meta; use `OrderQuote.lineTotalFor(index)` for a cart line price.
- Cart: a combo line has `comboId` and `picks`; `itemId` holds the combo id too. Old saved
  carts load unchanged.
- Permissions: offers, staff discount and points adjustment need `discount.approve`;
  combos and reservation settings `operations.manage`; growth settings and tiers
  `business.manage`; reservations `tables.operate`; customers and feedback
  `customers.contact`; reports `reports.view`.
