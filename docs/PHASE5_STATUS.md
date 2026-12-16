# Phase 5 status

Updated 2026-12-16. The plan text is section 25 and 26 of `EZ_Menu_Feature_Plan.md`.

## Done
- Slice A: kitchen station routing and advanced printer support, including the print button on the order detail.
- Slice B: POS/ERP integration and stock. Wired (More, Menu overview, routes). `docs/phase5/wiring/slice_b.md`.
- Slice C: customer segments and automated campaigns. `supabase/functions/CAMPAIGNS.md`.
- Slice D: multi-brand management. Wired (router uses the selected business, top bar and onboarding switchers, More).
  `docs/phase5/wiring/slice_d.md`.
- Slice E: exports and insights. Wired (More, Reports hub, Home strip). The digest email is hooked into
  `dispatch.ts` and the schedule job `reports-run` exists. `docs/phase5/wiring/slice_e.md`, `supabase/functions/REPORTS.md`.

## Before going live
1. Run `flutter pub get`, `flutter analyze`, `flutter test` and `flutter build web` once on a machine with Flutter.
   The pure Dart of the project (99 files, 2102 tests) and the database and edge tests (3612 checks) pass, but the
   screens, including the new layout and all Phase 5 screens, have never been compiled. Fix what the SDK finds, then
   check the layout in Chrome at 1440, 1100 and 390 px.
2. Apply the migrations, deploy the edge functions (`notifications-dispatch` first, then `reports-run`,
   `campaigns-run`, `integrations-dispatch`, `integrations-inbound`) and add the pg_cron jobs from
   `supabase/functions/README.md`, `CAMPAIGNS.md`, `REPORTS.md` and `INTEGRATIONS.md`.
3. Generate the Android and iOS launcher icons from `assets/brand/ez_logo.png`.

## How to work on a slice
- Read `docs/phase5/00_shared_rules.md` once, then the brief of the slice.
- Database first: one migration `supabase/migrations/20261209000N00_phase5_<name>.sql` and
  `tools/db-test/phase5_<name>.mjs` with `export async function run(ctx, f)`. The runner picks the
  module up by name (`kitchen`, `integrations`, `growth`, `brands`, `insights`).
  `P5_ONLY=<name> node run.mjs` runs only that slice on top of phases 1 to 4.
- Then the pure Dart logic with tests, then repositories and screens.
- With a Dart SDK at `/home/claude/dart` (a conda-forge `dart-sdk` package works), `tools/dart-verify/run_tests.sh [paths]`
  runs the pure Dart tests. `tools/dart-verify/analyze_quiet.sh <folders>` hides the findings that only come from the
  missing Flutter SDK; the rest must be empty.
- No new permission keys: use the existing ones (see each brief).
