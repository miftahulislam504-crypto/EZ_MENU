# Slice E: advanced exports and business insights
Migration: supabase/migrations/20261209000500_phase5_insights.sql   DB test: tools/db-test/phase5_insights.mjs   (P5_ONLY=insights)
Dart folders: lib/features/insights/, lib/features/exports/ ; tests test/insights/, test/exports/
Edge (new file only): supabase/functions/_shared/messages_digest.ts exporting a renderer for a daily or weekly digest email and SMS line (the integrator hooks it into dispatch.ts).

## Plan text (Phase 5, sections 16, 16.6, 19.8)
"Advanced exports and business insights". Reports exist from Phase 4 (lib/features/reports: sales, dishes, payments, guests, demand, branch comparison; CSV download in report_export.dart).
Section 16.6: date range reports, PDF/Excel/CSV export (formats that will be supported), branch-wise report, print report, manager/owner access permission.
Section 16.2 to 16.4: variant/add-on popularity, item demand by time, order volume hourly/daily, preparation time, cancelled orders and reasons, payment gateway transaction reference, cashier-wise collection.
Section 22: VAT/tax settings configurable; Bangla receipts. Section 26 (ERP): tax/VAT and invoice data transfer, finance/accounting summary.

## Database (reports need reports.view = public.can_view_reports; branch scope with can_access_branch; day boundaries in the business time zone; same definitions as the Phase 4 reports so numbers agree)
Read supabase/migrations/20261203000400_phase4_reservations_reports.sql (get_report_overview ...) and the Phase 2/3 stats functions first.
- get_insights(p_business_id, p_branch_id, p_from, p_to): automatic plain-language insight cards computed from data, each {key, severity (good|info|warning), title, detail, metric, value, change,
  action_hint}. Include at least: sales vs previous period, orders vs previous period, average order value change, best day and best hour, a dish rising fast, a dish falling fast, dishes that sell almost
  nothing, high cancellation rate, slow preparation (average preparation minutes above the branch setting), unpaid orders waiting, discount share of sales, new vs returning customers share, peak hours
  load, sold-out dishes that were top sellers, feedback rating change. Skip an insight when there is not enough data (document minimum counts); never invent numbers.
- get_sales_heatmap(...): orders and sales by weekday and hour (business time zone).
- get_menu_engineering(...): per dish units, revenue, share, average price, and the classic quadrant (star, workhorse, puzzle, dog) by popularity (share of units against the average share) and
  by value (average price against the average price of the menu) because dish cost is not stored; say so in the function comment and the UI.
- get_variant_popularity(...): options and add-ons chosen, count and revenue per dish option group (plan 16.2).
- get_tax_summary(...): per day and total: taxable sales, VAT, service charge, discounts, delivery charge, refunds, net, by branch (accounting export).
- get_orders_ledger(p_business_id, p_branch_id, p_from, p_to, p_limit, p_offset): one row per order for export: order no, date and time, branch, type, status, customer (phone only with
  customers.contact), subtotal, discount, delivery, service charge, VAT, total, paid, payment methods, gateway transaction references, cashier, cancellation reason; plus get_order_lines_ledger for
  line level rows. Paged (max 1000 per page) with a total count so the app can stream a large export.
- report_schedules: id, business_id, branch_id null, name, frequency (daily|weekly|monthly), send_hour (0..23 local), weekday null (weekly), day_of_month null (monthly), recipients text[] (emails,
  validated, max 5), include (jsonb of section names), is_active, last_sent_at, timestamps. Functions: list_report_schedules, save_report_schedule, delete_report_schedule,
  set_report_schedule_active, run_due_report_schedules(p_now) (service role only) which builds the digest numbers for the period and queues one outbox row per recipient with template
  'report_digest' (the integrator extends notification_outbox if order_id is not nullable: look at how Phase 4 did it for reservations and sign-in codes, and add the minimal change you need
  in YOUR migration, nullable column only, plus a check or allowed template list if one exists). Test the digest payload.
## Dart
lib/features/exports/: pure writers with tests:
- xlsx_writer.dart: a real .xlsx (Office Open XML) writer in pure Dart without packages: sheets, header style (bold), number and text cells, column widths, frozen header row, multiple sheets, proper XML escaping,
  zip container written by hand (stored entries with CRC32, no compression), valid for Excel and LibreOffice. Verify by reading the bytes back with Python zipfile and openpyxl if available (pip install
  openpyxl) in a throwaway script outside the project; write unit tests that parse your own zip back.
- csv: reuse lib/core/logic/csv_codec.dart (add BOM for Excel and Bangla text as the existing report_export does, read it).
- report_pdf.dart: a PDF report (title, period, branch, key figures, tables) with the `pdf` package exactly the way lib/features/qr/qr_pdf.dart and receipt_pdf.dart do (fonts for Bangla: copy how they load them).
  Keep table layout logic (column widths, paging of rows) in a pure file with tests.
- export_service.dart: one entry point `ExportSpec` (title, period, branch, sheets of rows) to CSV, XLSX, PDF bytes and share/download through the same mechanism as report_export.dart; print through the
  existing printing approach if the repo has one. ExportCenterScreen: choose a dataset (Orders ledger, Order lines, Tax and VAT summary, Sales by day, Dishes, Payments, Customers), date range, branch, format
  (CSV, Excel, PDF), progress for paged downloads, result with share/save. Use the existing reports period picker/filter widgets if they fit (lib/features/reports/widgets/report_parts.dart).
lib/features/insights/: models, logic (wording of changes, severity ordering, heatmap bucketing and colour scale as data, quadrant labels, schedule summary text "Every Monday at 8:00 to 2 people"),
repository, providers, InsightsScreen (insight cards grouped by severity with the action hint and a period filter), HeatmapScreen (weekday by hour grid drawn with CustomPaint or Table, with legend and the
best and quietest hours), MenuEngineeringScreen (quadrants with dishes and what to do about each, honest note about cost), ReportSchedulesScreen (list, editor sheet, switch).
Also add small reusable widgets the Home or Reports hub could show (an `InsightsStrip` with the top 3 insights); the integrator places them.
