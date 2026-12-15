# Phase 5 status

Updated 2026-12-15. The plan text is section 25 and 26 of `EZ_Menu_Feature_Plan.md`.

## Done
- Slice A: kitchen station routing and advanced printer support. See `progress.md`.
- Slice C: customer segments and automated campaigns. See `progress.md` and `supabase/functions/CAMPAIGNS.md`.
- Slice B: POS/ERP integration and stock. Code and tests written, not wired. `docs/phase5/wiring/slice_b.md`.
- Slice D: multi-brand management. Code written, session change made, not wired. `docs/phase5/wiring/slice_d.md`.
- Slice E: database, digest email renderer, Excel, zip and PDF builders, export download service and Export centre, and the
  insights feature (screens, `InsightsStrip`) with tests. Code written and tested, not wired. `docs/phase5/wiring/slice_e.md`.

## Next, in this order (each is one round; the brief of each is in `docs/phase5/`)
1. Run `flutter analyze` and `flutter test` once on a machine with Flutter. The pure Dart of the whole project has now
   been compiled and tested with a plain Dart SDK (99 files, 2093 tests, 0 failures), but the screens of slices B, D and E
   (and `export_save.dart`) have not been compiled. Fix what the SDK finds.
2. Last round: wire the screens of slices B, D and E into `routes.dart`, `router.dart`, the More screen and the
   Reports hub, put `InsightsStrip` on the Home screen, add the print button to the order detail, hook the digest into
   `dispatch.ts`, add the schedule job, run all tests, update `progress.md`, zip. The lists are in `docs/phase5/wiring/`.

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
