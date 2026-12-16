# Wiring note: slice D (multi-brand management)

WIRED on 2026-12-16: route `/more/brands`, the router redirect uses the selected business, the brand switcher is in the top bar, the profile menu and onboarding, Brands is in the More screen. The list below is kept as the record of what had to be done.

Status: database, session change, Dart code and tests are written. The screens are not wired into the router,
the More screen or the dashboard header yet. The Dart code was NOT compiled and the Dart tests were NOT run in
the build session (no Dart or Flutter SDK was reachable). Run `flutter analyze` and
`flutter test test/brands test/core/business_choice_test.dart` first when the SDK is available.

## What already changed outside the slice folder

`lib/core/session/session_providers.dart` (the only existing file edited, as the brief allows):

- New `selectedBusinessIdProvider` (remembered in SharedPreferences under `selected_business_id`).
- `currentBusinessProvider` now returns `pickBusiness(list, selectedId)` instead of `list.first`.
  `pickBusiness` is in the new pure file `lib/core/session/business_choice.dart`.
- Every existing provider keeps its name and behaviour. For a person with one business `pickBusiness` always returns
  that business, so nothing changes for them. Everything that reads `currentBusinessProvider`,
  `currentBusinessIdProvider`, `branchesProvider` or `accessProvider` follows the selected business with no change.
- Selecting another business also clears the remembered branch, so a branch of the old business is never selected.

## Required: the router must use the selected business

`lib/app/router.dart` still decides the setup redirect with `list.first`. Without this change a brand that was just
added (setup not finished) would not send the person to onboarding, and a finished first brand would send the person
away from the setup of the new one. Three small edits:

```dart
// 1. _RouterRefresh: run the redirect again when the person switches brand
ref.listen(selectedBusinessIdProvider, (_, __) => notifyListeners());

// 2. decideRedirect: add an optional parameter and use the pure rule
String? decideRedirect({
  required String path,
  required bool signedIn,
  required AsyncValue<List<Business>> businesses,
  String? selectedBusinessId,            // new, optional
}) {
  ...
  final list = businesses.valueOrNull ?? const <Business>[];
  final business = pickBusiness(list, selectedBusinessId);   // was: list.isEmpty ? null : list.first
  ...
}

// 3. the call in routerProvider
redirect: (context, state) => decideRedirect(
  path: state.uri.path,
  signedIn: ref.read(currentSessionProvider) != null,
  businesses: ref.read(businessesProvider),
  selectedBusinessId: ref.read(selectedBusinessIdProvider),
),
```

Imports to add in `router.dart`: `../core/session/business_choice.dart` and the existing `session_providers.dart`.
The new parameter is optional and `pickBusiness(list, null)` equals `list.first`, so existing calls and tests of
`decideRedirect` keep their results.

## Screens and widgets

All screens open each other with `Navigator.push(MaterialPageRoute)`, so only one entry needs a route or a link.

| Class | File | Constructor | Shown when |
|-------|------|-------------|------------|
| `BrandsScreen` | `lib/features/brands/brands_screen.dart` | `const BrandsScreen()` | every signed in person (a person with one business sees one row and, if they own it, an Add a brand card) |
| `BrandOverviewScreen` | `lib/features/brands/brand_overview_screen.dart` | `BrandOverviewScreen(groupId, groupName)` | opened from a group card, owners only (the database refuses anyone else) |
| `BrandSwitcherChip` | `lib/features/brands/brand_switcher.dart` | `const BrandSwitcherChip({expand})` | draws nothing unless the person belongs to 2 or more businesses |
| `SwitchBrandButton` | `lib/features/brands/brand_switcher.dart` | `const SwitchBrandButton()` | draws nothing unless the person belongs to 2 or more businesses |
| `showBrandSwitcher(context)` | `lib/features/brands/brand_switcher.dart` | function | opens the Switch brand sheet |
| `addBrand(context, {groupId})` | `lib/features/brands/add_brand_sheet.dart` | function | opens the Add a brand sheet, creates the business, selects it, goes to `/home` |

Suggested path (the integrator decides): `/more/brands` for `BrandsScreen`, a plain full page inside the shell.

## Placement

1. More screen, Business group: row **Brands**, subtitle `Switch between your businesses and compare them`,
   icon `Icons.workspaces_outlined`, opens `BrandsScreen`. Show it to everyone (a manager who works in two businesses
   needs the switcher too).
2. Dashboard header: put `const BrandSwitcherChip()` next to the existing `BranchSwitcher` in
   `lib/features/home/home_screen.dart` (phone) and in `lib/features/shell/app_shell.dart` line 180 (use
   `BrandSwitcherChip(expand: true)` above `BranchSwitcher(expand: true)`). Both draw nothing for one business.
3. Onboarding: add `const SwitchBrandButton()` to the `actions` of the AppBar in
   `lib/features/onboarding/onboarding_screen.dart`, before the Sign out button. A person who added a brand and
   wants to go back to a finished one needs a way out of the setup, and this is it.

## What a new brand does

The Add a brand sheet creates the business with the name, type and menu link, copies the currency, time zone and
default language of the brand it was added from, sets `onboarding_step` to 0, selects it and goes to `/home`.
With the router change above the person lands in the same guided setup as a first restaurant (restaurant details,
logo and colour, branch, hours, first dish, QR code). Nothing is copied from the other brand: menus, staff, offers
and settings start empty.

## Database

Migration: `supabase/migrations/20261209000400_phase5_brands.sql` (apply after the Phase 4 migrations; it does not
depend on the other Phase 5 migrations).
Check: `cd tools/db-test && P5_ONLY=brands node run.mjs` (1998 checks including Phases 1 to 4, 0 failed at the time
of writing).

- `brand_groups` table and `businesses.group_id`. Only the owner role of a business can group it, and the group owner
  is that person. A trigger blocks any direct write to `group_id` (an admin can still edit every other column of a
  business), so the functions are the only way to change it.
- Staff never see a group or its name: `list_my_businesses` returns the group only to the owner.
- Group functions answer `Brand group not found` for anyone who is not the group owner, whether or not it exists.
- The combined numbers are built on the Phase 4 `_report_totals`. The test compares each brand row, and its previous
  period, with `get_report_overview` of that brand, and each dish with `get_report_items`.
- Mixed currencies are flagged (`mixed_currency`), and the screen then shows amounts without a currency sign and a note.

## Known limits

- The overview is for the owner of every brand in the group. A brand whose owner membership was lost simply drops
  out of the group view.
- A business can be in only one group, and moving it is two steps (remove, then add), on purpose.
- Group totals add up orders in the same real time window; each brand's daily line uses that brand's own time zone,
  so the total line by day merges dates written in different zones when brands are in different zones.
- Guests are counted by phone number. An order without a phone number is not counted as a guest.
- There is no cross-brand menu copy yet. The brief asks only for the combined view.
