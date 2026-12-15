# Phase 4: promotions, combos, accounts, loyalty, reservations, analytics, feedback

State: complete. The database, the edge functions, the restaurant side (offers, combos,
customers, loyalty, feedback, reservations, reports), the customer side and the staff order
builder, order detail and receipt are finished. Nothing from the Phase 4 list has been
dropped; this file says exactly what exists and what does not.

## Finished and tested

Database: 4 migrations (`20261203000100` to `20261203000400`), 1832 automated checks
pass (`cd tools/db-test && node run.mjs`).

| Area | What exists in the database |
| --- | --- |
| Promotions | Automatic offers and promo codes, percent / fixed / free delivery kinds, audiences (everyone, new, returning, birthday month, tier, chosen guests), branches, order types, days and hours, limits per code and per customer, redemptions, best offer wins. Functions: `list_promotions`, `get_promotion`, `save_promotion`, `set_promotion_active`, `delete_promotion` |
| Combos | Fixed bundles and choose-your-own combos with slots, extras, availability, branches. Functions: `list_combos`, `save_combo`, `set_combo_active`, `delete_combo`, `get_combos` |
| Pricing | `quote_order` and `place_order` take a promo code, the customer token and points; `quote_staff_order` and `create_staff_order` take a promo code and a staff discount; `add_order_items` and `get_reorder_lines` understand combos. The server recalculates every price |
| Staff discount | `set_order_discount` with a reason (needs the discount permission) |
| Customer accounts | Phone number plus SMS code, sessions, profile, birthday, saved addresses, favourites, order history, order again. Functions: `request_customer_code`, `verify_customer_code`, `customer_sign_out`, `get_customer_account`, `update_customer_profile`, `save_customer_address`, `delete_customer_address`, `toggle_favourite`, `list_customer_orders`, `get_customer_reorder` |
| Loyalty | Earn rate, redeem value, limits, birthday bonus, tiers with multipliers, points ledger, manual adjustment. Functions: `get_growth_settings`, `save_growth_settings`, `save_loyalty_tiers`, `adjust_loyalty_points` |
| Customers (staff) | `list_customers`, `get_customer_profile`, `update_customer_note` |
| Feedback | Reviews and complaints per order, moderation, replies, public reviews, summary. Functions: `submit_review`, `submit_complaint`, `get_public_reviews`, `list_feedback`, `reply_feedback`, `set_feedback_status`, `get_feedback_summary` |
| Reservations | Settings, free time slots, booking by guests and by staff, confirm, reject, cancel, table assignment, no show, seat, reminders, a link per booking. Functions: `get_reservation_info`, `get_reservation_slots`, `create_reservation`, `get_reservation_tracking`, `cancel_reservation_customer`, `list_customer_reservations`, `get_reservation_settings`, `save_reservation_settings`, `list_reservations`, `create_staff_reservation`, `confirm_reservation`, `reject_reservation`, `cancel_reservation_staff`, `assign_reservation_table`, `mark_reservation_no_show`, `seat_reservation`, `get_table_board` |
| Advanced analytics | `get_report_overview`, `get_report_items`, `get_report_payments`, `get_report_customers`, `get_item_demand`, `get_branch_comparison`, `get_sales_trend` |
| Messages | Edge functions render and send the sign in code, reservation requested, confirmed, rejected, cancelled and reminder messages (SMS and email); the code is removed from the outbox once sent |

Security: every table has row level security; staff functions check the permission
(offers, discounts and loyalty adjustments need `discount.approve`; combos and
reservation settings need `operations.manage`; growth settings and tiers need
`business.manage`; reservations need `tables.operate`; customers and feedback need
`customers.contact`; reports need `reports.view`). Customer functions never accept a
customer id, only the secret token.

App code finished so far (pure Dart, covered by unit tests):
- `lib/features/ordering/growth_models.dart`: combos with slot rules and picks, offers,
  loyalty rules, quote promotion and points parts, feedback state
- `lib/features/ordering/cart_logic.dart`: combo lines in the cart (old saved carts still load)
- `lib/features/ordering/order_models.dart`: quote and order fields for promotions,
  points, staff discount, combo rows, feedback
- `lib/features/ordering/order_labels.dart`: texts for promo code status, points status and combo problems
- `lib/features/ordering/ordering_repository.dart`: promo code, token and points on quote and place
- `lib/features/ordering/growth_repository.dart`: combos, offers, reviews, complaints
- `lib/features/account/`: account models (profile, points, addresses, favourites,
  orders, order again, sign in results, error texts), repository, token holder
- `lib/app/routes.dart`: route names for every Phase 4 screen

Tests: 1446 Dart tests pass in 70 files, 1832 database checks pass, the style checker
is clean.

## Restaurant side screens (finished)

Under More, Growth: Reports, Offers and codes, Combos and set menus, Customers, Reviews
and feedback, Loyalty and points (each shown only to staff with the matching permission).
Reservations sit on the Tables tab with a badge for requests that wait.

- `lib/features/promotions/`: offers list and editor, combos list and editor, shared
  form parts (days, order types, time window, branches, dish, category and guest pickers)
- `lib/features/customers/`, `loyalty/`, `feedback/`: lists, detail, settings, replies
- `lib/features/reservations/`: models, logic, repository, list, detail, new, rules, and
  the answer buttons shared by the list and the detail
- `lib/features/reports/`: models, logic (periods, change, labels, CSV rows), repository,
  chart widgets (drawn with CustomPaint), the seven screens
- `lib/features/home/sales_trend_card.dart`: sales trend on Home
- Routes: `/more/offers`, `/more/combos`, `/more/customers`, `/more/loyalty`,
  `/more/feedback`, `/more/reports/*`, `/tables/reservations/*`

Known limits of the restaurant screens
- The combo editor cannot change the option groups of a dish inside a combo. It keeps
  the ones a combo already has, and the server says which choice needs one.
- The Past tab of reservations shows today until a day is picked.
- Report periods use the time zone of the device; the day charts use the business time zone.

## Customer side (finished)

- `lib/features/ordering/growth_logic.dart`: pure wording for offers, combos, discount
  lines, reviews and complaints (all in English and Bangla)
- `lib/features/ordering/widgets/`: `growth_strips.dart` (offers strip, combos section),
  `combo_sheet.dart`, `checkout_savings.dart` (promo code and points),
  `order_feedback_card.dart`
- `lib/features/ordering/cart_builders.dart`: `cartLineForCombo`
- `lib/features/account/`: `account_logic.dart` (sign in rules, tiers, profile, order
  again), `widgets/account_sheet.dart`, `account_views.dart`, `saved_views.dart`,
  `customer_actions_bar.dart`, `favourite_button.dart`
- `lib/features/booking/`: models, logic, repository, memory, `reserve_sheet.dart`,
  `public_reservation_screen.dart` (route `/r/:token`)
- Menu view, item sheet, checkout sheet and tracking screen were extended in place; no
  working module was rewritten.

Known limits of the customer side
- Sign in is offered on the menu page. Checkout shows a hint to sign in but does not open
  the sign in form itself.
- A combo in the cart cannot be edited; remove it and add it again with other picks.
- Order again uses today's menu and prices and names the dishes it had to leave out.
- Favourites are saved from the dish sheet; there is no heart on the menu list.

## Staff order builder, order detail and receipt (finished)

- `lib/features/orders/staff_order_logic.dart`: the draft carries a promo code and a
  discount (kind, value, reason); `staffQuoteParams`, `staffCreateParams` send them;
  `staffLineTotal` adds up the several quote rows of a combo; the problems list refuses an
  unfinished discount
- `lib/features/orders/staff_order_flow.dart`: the quote key follows the code, the discount
  and a valid phone, never the reason
- `lib/features/orders/widgets/staff_order_savings.dart`: promo code box and, with the
  discount permission, the discount section
- `lib/features/orders/widgets/staff_combo_sheet.dart`, `staff_dish_picker.dart`: combos in
  the builder (same combo logic and models as the customer menu)
- `lib/features/orders/discount_logic.dart`, `widgets/discount_sheet.dart`: the Discount
  action on an order (room for a discount, checks, sheet), `OrderFlow.discount`
- `lib/features/orders/order_permissions.dart` (`canDiscount`), `order_actions.dart`
  (`SecondaryAction.discount`, `statusAllowsDiscount`), `orders_repository.dart`
  (`setDiscount`), `timeline_text.dart` (discount events), `order_detail_screen.dart`
- `lib/features/ordering/growth_logic.dart`: `discountRows` takes a label for the staff
  discount, `orderDiscountRows` lists a placed order's discounts
- `lib/features/receipt/receipt_doc.dart`: itemised discount lines and combo lines, the
  reason is never printed

Known limits of the staff side
- A combo in the builder cannot be edited; remove it and add it again with other picks.
- Adding dishes to a running order takes no promo code and no discount; use the Discount
  action on the order detail afterwards.
- A discount from the restaurant replaces an earlier one, and is limited to what the dishes
  cost after offers and points. It is not offered while an online order waits for the gateway
  or once the order is completed or cancelled.

## How to check what exists

    cd tools/db-test && node run.mjs                 # 1832 checks
    tools/dart-verify/run_tests.sh test              # pure Dart tests (1446)
    python3 tools/dart-verify/check_style.py <files> # no emoji, arrows, bad imports

The app has still not been compiled on a device or in Chrome. Run `flutter pub get`,
`flutter analyze` and `flutter test` first. The analyzer stand-ins used here do not
know Riverpod, so `customer_token.dart` shows one finding that a real Flutter checkout
will not.
