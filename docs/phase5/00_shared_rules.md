# Phase 5 shared brief (read fully before you start)

Project: EZ Menu, Flutter (Android, iOS, web) + Supabase. Working tree: /home/claude/work/ez_menu
(a copy of the finished Phase 4; the pristine original is /home/claude/work/phase4/ez_menu, read only).
Phase 5 = "Advanced and scale" from the feature plan (section 25, 26): kitchen station routing, advanced
printer support, POS/ERP integration, inventory/stock integration, advanced customer segmentation,
automated campaigns, multi-brand management, advanced exports and business insights. The plan is in
the Claude project ("EZ_Menu_Feature_Plan.md"); the parts you need are summarised in your slice brief.
Five slices are built in parallel by different people. Stay inside your slice.

## Owner rules (hard)
- NO emojis anywhere (code, copy, comments, docs, tests). No arrows, middle dots, bullets, exclamation marks in UI copy.
- UI/UX text in English (customer-facing texts may also have Bangla where the existing code does the same).
- Light theme only, premium, smooth, glassmorphism where the existing widget kit already does it; no desktop
  sidebar; reuse the widget kit in lib/core/widgets (AppPage, ListGroup, ListRow, StatusPill, EmptyState, AsyncValueView,
  showAppSheet, confirmAction, showToast, runWithToast, SelectField, SegmentedChoice, SwitchRow, StickyActionBar,
  FormSection ...). Read docs/ARCHITECTURE.md sections 3 and 4 and copy the style of an existing Phase 4 screen
  (lib/features/promotions/offers_screen.dart, lib/features/reports/*, lib/features/customers/*).
- "Work on the existing project": follow the existing architecture, reuse existing components, never rewrite a
  working module, change existing files only where your brief says so, keep edits minimal and additive.
- Implement the whole scope of your slice, nothing from the list may be dropped. If something is genuinely
  impossible (for example a browser cannot open a raw TCP socket), build the honest version and say so plainly in
  the UI and in your report. Never fake a result.
- The Flutter SDK is NOT available. Dart SDK 3.14 is at /home/claude/dart/bin (no Flutter, no pub.dev). Pure Dart
  logic (no package:flutter, no package:flutter_riverpod, no package:supabase_flutter, no dart:ui) is unit tested on
  the plain Dart VM. Everything else is checked by the analyzer script and by careful reading. The code must compile
  the first time with Flutter 3.38 and the packages in pubspec.yaml. Read the "avoid deprecated API" list in
  docs/ARCHITECTURE.md section 3 and follow it. Do not add packages to pubspec.yaml (not verifiable here).

## Files you must NOT edit (other people or the integrator own them)
lib/app/routes.dart, lib/app/router.dart, lib/features/more/more_screen.dart, tools/db-test/run.mjs,
pubspec.yaml, progress.md, README.md, docs/*, tools/dart-verify/baseline_keys.txt, every existing migration,
every existing test, every other slice's files. Exceptions are listed in your slice brief.
Instead of editing routes/router/More, write a wiring note (see "Deliver") and the integrator wires it.
Do not delete or rename existing code. Existing function signatures in lib/core must not change.

## Database conventions (supabase/migrations, Postgres, read the Phase 3 and 4 migrations for the exact style)
- One migration file for your slice: supabase/migrations/20261209000N00_phase5_<slice>.sql
  (N and slice name are in your brief). Additive only. Existing functions may be wrapped or replaced by a
  superset only where your brief says so, keeping behaviour for existing callers.
- Every table: row level security enabled, policies for members (select) where the app reads directly; most
  reads and all writes go through security definer RPCs: `security definer set search_path = public`, check
  `auth.uid() is not null`, `public.is_business_member`, `public.can_access_branch(branch)`, and the permission
  helper (public.can_manage_operations / can_manage_business / can_view_reports / member_has_permission(biz,'discount.approve') /
  'customers.contact' / 'kitchen.operate' ...). Do NOT add permission keys (the catalog stays at 16 keys).
  Return jsonb; staff RPCs return {'error':'not_allowed'} for reads or raise exception 'You do not have permission ...'
  for writes, like the Phase 3 and 4 functions do. Log important staff actions with public._log_activity.
- Secrets (api keys, signing secrets, tokens) live in a table with NO select policy and are written through an RPC
  and never read back (see payment_gateway_configs / save_gateway_credentials). Service-role-only functions
  (edge functions call them) must revoke execute from anon and authenticated; check how Phase 2 and 4 did it
  (grep "revoke" in migrations).
- Function names must be unique across all migrations: grep the migrations for a name before you use it.
- Table and column names in Dart must match the migration exactly.
- Money is numeric, currency BDT. Time zone: the business has businesses.timezone; day boundaries use it.

## Database tests (tools/db-test)
- Create tools/db-test/phase5_<slice>.mjs exporting `export async function run(ctx, f)`; run.mjs imports it by
  name. Copy the helper pattern of phase4.mjs (ctx has db, ok, eq, throws, section, q, one, val, asUser, asAnon, A (owner
  user id), B (a stranger), bizA (the business), branch, branch2; f is the fixtures object from earlier phases:
  look at what phase2.mjs returns, and what Phase 3 and 4 created: staff users such as the waiter W, the kitchen user,
  the manager, orders, customers). Create your own users, branches, items and orders inside your module so you do not depend
  on counts from earlier phases.
- Run only your slice and the earlier phases:  cd tools/db-test && P5_ONLY=<slice> node run.mjs   (about 20 s).
  P5_ONLY applies only the phase 1 to 4 migrations plus your own phase5 migration, so a half-built slice of
  another person cannot break your run.
- Test thoroughly: the happy path of every function, every error, permission isolation (the owner, a manager, a
  waiter or cashier without the permission, a user of another business, anon), data isolation between businesses
  and branches, edge cases (empty input, duplicates, large input, boundaries), idempotency, and that
  service-only functions are not callable by authenticated users. Aim for several hundred checks.

## Dart conventions
- One folder per feature: lib/features/<feature>/ with models, pure logic, repository, providers, screens, widgets/.
  Tests in test/<feature>/ mirroring file names (see test/promotions, test/reports for style: package:flutter_test is
  a shim here, use test(), group(), expect()).
- Repositories take a SupabaseClient from `supabaseClientProvider`; one class per feature; JSON read with
  `JsonMapReader` helpers (lib/core/utils/json_utils.dart); RPC parameter names must equal the SQL parameter names
  (p_...). Errors through friendlyError(error) (lib/core/supabase/error_text.dart).
- Access: read lib/core/logic/access.dart (Perm.*, access.has(...)). Hide what the person may not use; the database
  is the real check. Use ref.watch(accessProfileProvider) like the Phase 4 screens.
- Branch aware screens use selectedBranchProvider (lib/core/session/session_providers.dart); business id from
  currentBusinessIdProvider.
- Screens are `AppPage` inside the dashboard shell; sheets through showAppSheet. Empty state says what the screen
  is for and offers the action. Sentence case. Buttons name the action. Loading: skeletons. Errors: ErrorState.
- Pure logic holds all rules, wording and formatting so it can be tested. Screens only draw.

## Verify (run these, fix what they report)
  cd /home/claude/work/ez_menu
  cd tools/db-test && P5_ONLY=<slice> node run.mjs
  tools/dart-verify/run_tests.sh test/<your test folders>
  tools/dart-verify/analyze.sh lib/features/<your folders> test/<your folders>   (prints only new findings; Flutter widget names
      that were never used before show up once: check them by reading the Flutter API you know, 3.38)
  python3 tools/dart-verify/check_style.py
Do not run the whole test suite repeatedly: other slices are changing while you work and their half-built files
may fail. Never update baseline_keys.txt.

## Deliver (your final message)
1. Write the wiring note to /home/claude/work/wiring/<slice>.md with: every route (path, class, file, constructor,
   parameters from path or query), the permission that shows it (Perm.*), the More screen row (group, title, subtitle,
   icon), anything that must be called from shared code (for example a provider to watch in AppShell), edge function
   names and how to deploy or schedule them, and known limits.
2. Final message (under 350 words): what was built, numbers (DB checks, Dart tests), what is not verifiable here,
   known limits, and the wiring note path. Be honest: say what you did not run.
