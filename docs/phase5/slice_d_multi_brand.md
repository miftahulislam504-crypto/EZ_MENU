# Slice D: multi-brand management
Migration: supabase/migrations/20261209000400_phase5_brands.sql   DB test: tools/db-test/phase5_brands.mjs   (P5_ONLY=brands)
Dart folder: lib/features/brands/ ; tests test/brands/
You may edit: lib/core/session/session_providers.dart (only to let the person choose which business the dashboard works on; keep every existing provider name and behaviour for
a person with one business) and add new files under lib/core/session/. Nothing else outside your folder.

## Plan text (Phase 5)
"Multi-brand management": one owner runs several brands (for example a restaurant brand, a cafe brand, a bakery brand), each brand is its own EZ Menu business with its own branches, menu, staff,
settings and public link; the owner can move between brands quickly and see all brands and branches together.
(Section 3.2 already has branches inside one business with an owner overview; section 2.1 owner runs one or many restaurants.)

## What exists
businesses (owner_id, slug, name, timezone, onboarding_completed_at ...), business_members (role owner|admin|manager|...), branches. The app picks `list.first` of the businesses the person belongs to
(lib/core/session/session_providers.dart: businessesProvider, currentBusinessProvider, currentBusinessIdProvider). Progress.md says "A person who belongs to more than one business is not offered a
business switcher yet." The router sends a business with onboarding_completed_at null to /onboarding (lib/app/router.dart decideRedirect, lib/features/onboarding/*): read how onboarding creates or
continues a business so that "Add a brand" can create a new business and let the existing onboarding finish it. Report in your wiring note anything the integrator must change in router.dart.
Phase 4 reports: lib/features/reports (branch comparison RPC get_branch_comparison) and report_logic.dart; reuse its models and chart widgets (lib/features/reports/widgets/report_charts.dart).

## Database
- brand_groups: id, owner_id (auth.users), name, created_at; businesses.group_id null (brand_groups, on delete set null). A person can have several groups.
- Rules: only the OWNER role of a business (business_members.role = 'owner') can put it in a group; the group owner must be that owner (all brands of a group have the same owner user);
  a business is in at most one group.
- Functions: list_my_businesses() (every business the caller belongs to: id, name_en, name_bn, slug, logo, role, group id and name, branch count, onboarding done, is_active), create_brand_group(p_name,
  p_business_ids uuid[]), rename_brand_group, add_business_to_group(p_group_id, p_business_id), remove_business_from_group(p_business_id), delete_brand_group(p_group_id) (members are only detached),
  get_group_overview(p_group_id, p_from, p_to) (totals and per brand and per branch: orders, gross, net, average order, cancelled, discount, unique customers; previous period comparison; share of total;
  only for brands whose owner is the caller, so a user cannot read a brand they are not owner of; days use each business time zone), get_group_trend(p_group_id, p_from, p_to) (per day per brand sales),
  get_group_best_items(p_group_id, p_from, p_to, p_limit) (best sellers across brands with the brand name).
  Staff of one brand never see other brands: group functions need the group owner. Test isolation heavily (a manager of one brand, an owner of another group, anon).
- Reuse the report definitions of Phase 4 (read get_report_overview in 20261203000400_phase4_reservations_reports.sql) so numbers agree with the Reports screens for the same period.
## Dart
- A `selectedBusinessIdProvider` (persisted like selectedBranchIdProvider with SharedPreferences) and `currentBusinessProvider` that uses it when it is still one of the person's businesses, else the first
  (one-business people are unaffected). Switching business must refresh everything that depends on the business: provider invalidation strategy through the existing dependency graph (providers that
  watch currentBusinessIdProvider rebuild by themselves; also reset selected branch). Pure logic for the choice rule in lib/core/session/business_choice.dart (tested).
- BrandsScreen: your brands (cards with logo, name, role, branches, today's sales if you can read it cheaply, active mark, "Work in this brand" action), groups (create, rename, add or remove brands),
  Add a brand (creates a business through the existing business repository path and starts onboarding; check how lib/features/onboarding and lib/features/business/business_repository.dart do it).
  BrandOverviewScreen: consolidated overview with period picker, totals, per brand table and bars, per branch ranking, trend chart, best items across brands, share of sales, previous period change.
  A `BrandSwitcherSheet` function `showBrandSwitcher(context, ref)` (list of brands with the active one marked) that the integrator will put in the dashboard header and More screen.
  The group overview is only offered when the person owns 2 or more brands, otherwise a calm explanation of what multi-brand is plus "Add a brand".
