# Wiring note: slice B (POS and ERP integration, stock)

WIRED on 2026-12-16: routes `/menu/stock` and `/more/integrations`, rows in the More screen, the Stock tile on the menu overview. The list below is kept as the record of what had to be done.

Status: database, edge functions, Dart code and tests are written. Nothing is wired into the router
or the More screen yet. The Dart code was NOT compiled and the Dart tests were NOT run in the build
session (no Dart or Flutter SDK was reachable). Run `flutter analyze` and `flutter test test/integrations test/stock`
first when the SDK is available.

## Screens

The screens open each other with `Navigator.push(MaterialPageRoute)`, like the campaign screens, so only
two entry points need a route or a link.

| Class | File | Constructor | Permission that shows it |
|-------|------|-------------|--------------------------|
| `IntegrationsScreen` | `lib/features/integrations/integrations_screen.dart` | `const IntegrationsScreen()` | `Perm.businessManage` |
| `StockScreen` | `lib/features/stock/stock_screen.dart` | `const StockScreen()` | any of `Perm.menuAvailability`, `Perm.kitchenOperate`, `Perm.reportsView` |

Opened from inside the integrations screen (no route needed): `IntegrationDetailScreen(connectionId)`,
`IntegrationProductsScreen(connectionId, connectionName)`, `IntegrationEventsScreen(connectionId, connectionName)`.

Suggested paths (the integrator decides): `/more/integrations` for `IntegrationsScreen`, `/menu/stock`
for `StockScreen`. Both are plain full pages inside the dashboard shell.

## More screen rows

| Group | Title | Subtitle | Icon | Shown when |
|-------|-------|----------|------|------------|
| Business (or Settings) | Integrations | Connect EZ POS, EZ ERP or your own software | `Icons.hub_outlined` | `Perm.businessManage` |
| Menu (row on the menu overview, next to Availability) | Stock | Count dishes and see what is running low | `Icons.inventory_2_outlined` | `Perm.menuAvailability`, `Perm.kitchenOperate` or `Perm.reportsView` |

## Shared code

Nothing has to be called from shared code. `GlassPanel` is a new widget at `lib/core/widgets/glass_panel.dart`;
it is imported directly and is not in the `widgets.dart` barrel, so no existing import changes. Slices D and E reuse it.

## Database and edge functions

Migration: `supabase/migrations/20261209000200_phase5_integrations.sql` (apply after the Phase 4 migrations).
Check: `cd tools/db-test && P5_ONLY=integrations node run.mjs` (2582 checks, 0 failed at the time of writing).

Edge functions (Deno), see `supabase/functions/INTEGRATIONS.md`:

- `integrations-dispatch`: sends the outbox. Call it every minute with the header `x-dispatch-secret`
  (the same secret the other dispatchers use), for example with pg_cron plus pg_net or the Supabase scheduler.
  It claims up to 5 batches of 20 events per call.
- `integrations-inbound`: public address the other system calls. `GET ?resource=menu`,
  `POST ?resource=stock` and `POST ?resource=prices`, authenticated with the header `x-ez-key` (the inbound key
  shown once in the app). Needs no Supabase login (config.toml has `verify_jwt = false`).

The two entries with `verify_jwt = false` are already added to `supabase/config.toml`.
Deploy: `supabase functions deploy integrations-dispatch integrations-inbound`.

## Known limits

- Events are sent by a scheduled call, so a sale reaches the other system within about a minute, not instantly.
- Manual stock counts do not go down by themselves when orders come in. Only a count sent by the other system
  and the rules around zero are automatic.
- The customer name and phone are part of an order event (documented in `INTEGRATIONS.md`).
- A browser cannot show a private key twice: the inbound key and all saved credentials are write only by design.
- The mapping import reads CSV, TSV and TXT files. Spreadsheet files must be saved as CSV first (the screen says so).
