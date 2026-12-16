# Wiring note: slice E (advanced exports and business insights)

WIRED on 2026-12-16: routes under `/more/reports/` (insights, heatmap, menu-engineering, export, schedules), More and Reports hub entries, `InsightsStrip` on Home, the digest hook in `dispatch.ts` and the new edge function `reports-run` (see `supabase/functions/REPORTS.md`). The list below is kept as the record of what had to be done.

Status: CODE DONE AND TESTED, NOT WIRED. The database, the digest email renderer, the file builders, the export download
service, the Export centre and all insight screens are written. Nothing is wired into the router, the More screen, the
Reports hub or the Home screen. The pure Dart (models, wording, heatmap maths, schedule checks, export books, paging,
CSV and Excel output, PDF layout) was compiled and run with a plain Dart SDK on 2026-12-15: 154 new tests in
`test/insights` and `test/exports` pass. The screens and `export_save.dart` need Flutter and were NOT compiled; they were
checked by the analyzer script, the style check and reading. Run `flutter analyze` and `flutter test` first when the SDK
is available.

## Done and checked

Database: `supabase/migrations/20261209000500_phase5_insights.sql`, tests `tools/db-test/phase5_insights.mjs`
(`P5_ONLY=insights node run.mjs`, 2193 checks including the digest renderer test, 0 failures).

| Function | Who | What it gives |
| --- | --- | --- |
| `get_insights(biz, branch, from, to)` | reports.view | Up to 16 plain-language cards (sales, orders, average order, best day, best hour, dish rising, dish falling, slow dishes, cancellations, slow preparation, unpaid orders, discount share, customer mix, peak load, sold-out top sellers, rating change). A card is skipped when there is not enough data, and the skipped keys are listed. |
| `get_sales_heatmap(...)` | reports.view | 168 cells (weekday by hour) in the business time zone, days per weekday, best cell. |
| `get_menu_engineering(...)` | reports.view | Star, workhorse, puzzle and dog per dish from units and price. It is not a profit analysis: dish cost is not stored. Say so in the screen. |
| `get_variant_popularity(...)` | reports.view | Option groups and options chosen, share and extra revenue. |
| `get_tax_summary(...)` | reports.view | Taxable sales, VAT, service charge, discounts, delivery, refunds, net; by day, branch and rate. Agrees with the Phase 4 overview. |
| `get_orders_ledger(..., limit, offset)` and `get_order_lines_ledger(...)` | reports.view | One row per order or line for export, paged (default 500, max 1000) with `total_count` and `has_more`. Phone numbers only with `customers.contact` (`phone_included` says which). |
| `list_report_schedules`, `save_report_schedule`, `set_report_schedule_active`, `delete_report_schedule` | reports.view | Scheduled report emails (daily, weekly, monthly; 1 to 5 recipients; sections chosen; max 20 per business). |
| `run_due_report_schedules(p_now)` | service role only | Queues one `notification_outbox` row per recipient with template `report_digest`. Sends one digest after a pause and never repeats. |

Edge, new file only: `supabase/functions/_shared/messages_digest.ts` (`renderDigest(locale, payload, appBaseUrl?)`,
`DIGEST_TEMPLATE = 'report_digest'`), checked from Node by `tools/db-test/phase5_insights_edge.mjs`.

Dart, pure and written, with tests in `test/exports/` (not run):

- `lib/features/exports/export_table.dart`: `ExportBook`, `ExportTable`, `ExportColumn` (with `inPdf`), number and CSV
  helpers, `safeSheetName`.
- `lib/features/exports/zip_writer.dart` and `xlsx_writer.dart`: a real .xlsx with no package (frozen header row, filter
  buttons, column widths, number formats, totals row, one sheet per table). The layout was checked with a Python
  mirror of the code: read back by `openpyxl`, opened and converted by LibreOffice, zip checksums verified.
- `lib/features/exports/report_pdf_layout.dart` (pure page planning, repeated column titles, page limit),
  `report_pdf_render.dart` (draws pages with dart:ui so Bangla is right, same approach as the receipt and QR sheets),
  `report_pdf.dart` (places the pictures on A4 landscape pages, print helper).
- `lib/features/exports/export_progress.dart`: progress and cancel types.

## Written in the second round of slice E

Export centre, `lib/features/exports`:
- `export_models.dart` (tax summary, ledger page, order and line rows), `export_datasets.dart` (the seven datasets, the
  three formats, `ExportRequest`, `collectPages` with the 500 row page, the 50,000 row cap, cancel and progress),
  `export_books.dart` (one `ExportBook` per dataset), `export_files.dart` (CSV with byte order mark, Excel),
  `export_repository.dart` (tax summary and the two ledgers), `export_service.dart` (`ExportService.run`, PDF through
  `renderReportPages` and `buildReportPdf`), `export_save.dart` (save with `FileSaver`, share with `share_plus`, print),
  `export_center_screen.dart` (`ExportCenterScreen`).
- Wide ledger columns are kept out of the PDF (12 main columns), Excel and CSV hold everything.

Insights, `lib/features/insights`:
- `insight_models.dart`, `insight_logic.dart` (all wording and maths, pure), `insight_repository.dart`,
  `insight_providers.dart`, `widgets/insight_widgets.dart` (`InsightsStrip`, `InsightCardTile`, `HeatmapGrid`),
  screens `InsightsScreen`, `HeatmapScreen`, `MenuEngineeringScreen`, `ReportSchedulesScreen`, `ReportScheduleEditScreen`.
- `InsightsScreen` opens `HeatmapScreen` and `MenuEngineeringScreen` itself with `Navigator.push`, and the schedule list
  opens the editor the same way, so only the top screens need a route.

## Required when wiring

- Router (`lib/app/routes.dart`, `router.dart`): routes for `ExportCenterScreen`, `InsightsScreen` and
  `ReportSchedulesScreen`. `HeatmapScreen` and `MenuEngineeringScreen` are opened from the Insights screen, but may also
  get routes of their own for a link from the Reports hub.
- Reports hub and More screen: entries for Export centre, Insights, Sales heatmap, Menu engineering and Scheduled reports
  (all need `reports.view`; each screen shows a lock page without it).
- `InsightsStrip(onOpenAll: ...)` on the Home screen or the Reports hub. It hides itself when the role has no
  `reports.view`, when there is an error, or when there is not enough data, so it is safe to place unconditionally.
- The Export centre and the insight screens read the period and branch from `reportFilterProvider`, the same filter the
  reports use, so the filter is shared when the user moves between them.
- Hook the digest into `supabase/functions/_shared/dispatch.ts`: for rows with template `report_digest` (email channel
  only) call `renderDigest(locale, payload, appBaseUrl)` and send the result. Until this is done a queued digest row
  fails as an unknown template, so do NOT enable the schedule job before it.
- Call `run_due_report_schedules` from a scheduled edge function with the service role, about every 15 minutes (same
  pattern as `campaigns-run`).

## Known limits

- Insight sentences are English in every language; only the digest email labels have Bangla.
- Menu engineering uses units and price, not profit.
- The ledger hides phone numbers from roles without `customers.contact`.
- A PDF stops at 80 pages and says how many rows it shows; Excel and CSV hold everything.
