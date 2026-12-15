# Slice C: advanced customer segmentation and automated campaigns
Migration: supabase/migrations/20261209000300_phase5_growth.sql   DB test: tools/db-test/phase5_growth.mjs   (P5_ONLY=growth)
Dart folders: lib/features/segments/, lib/features/campaigns/ ; tests test/segments/, test/campaigns/
Edge: supabase/functions/campaigns-run/index.ts (new). You OWN the edits of supabase/functions/_shared/messages.ts and dispatch.ts for the new
template (keep every existing behaviour and test of tools/db-test/edge.mjs and phase4.mjs working).

## Plan text (Phase 5, sections 13, 15, 16.5)
"Advanced customer segmentation", "Automated campaigns". Related: promotions and promo codes (13), customer notifications (15: promotion
notification only with consent and applicable rules), SMS and email channels (WhatsApp is not part of this phase), customer reports (16.5).

## What exists (read supabase/migrations/20261203000100_phase4_schema.sql, 20261203000300_phase4_growth.sql, ..000400)
customers (phone, name, email, language, birth_month, birth_day, marketing_consent, consent_at, verified_at, loyalty_balance, loyalty_lifetime, loyalty tiers),
orders (find how an order links to a customer: customer_id, totals, status, placed_at, order_type, branch_id), promotions and promotion_redemptions, feedback
(ratings), notification_outbox (check whether order_id is nullable after Phase 4 and how sign-in codes and reservation messages are inserted), the edge
function dispatch (supabase/functions/_shared/dispatch.ts, messages.ts, notification-dispatch index), the customers screens (lib/features/customers).
Never message a customer without marketing_consent = true. Customer functions in Phase 4 never accept a customer id; staff functions need permissions:
segments and campaigns need member_has_permission(biz,'discount.approve'); seeing individual phone numbers in a segment needs 'customers.contact'.

## Database
- customer_segments: id, business_id, name (unique per business), description, rules jsonb, preset_key null, is_active, timestamps. Rules (all optional, ANDed;
  validate keys and ranges in SQL and reject unknown keys): min_orders, max_orders (completed orders), min_spend, max_spend (lifetime on completed orders, food total or total: pick one and document),
  last_order_within_days, last_order_before_days, first_order_within_days, never_ordered bool, tiers text[], birthday_in_days (0..365, birthday today
  or coming up), birthday_month, branch_ids uuid[] (ordered at), order_types text[], min_rating / max_rating (average review stars), has_account (verified),
  min_points. The audience is ALWAYS limited to marketing_consent = true when used for a campaign; for analysis a flag `consented_only` default false.
- Presets (computed in SQL, not rows): new (first order in the last 30 days), returning (2 or more orders), loyal (5 or more orders and ordered in the last 60 days),
  big_spenders (spend in the top 10 percent of the business, at least 5 customers else spend >= average x 2 : document), at_risk (3 or more orders, last order 45 to 90 days ago),
  lapsed (last order more than 90 days ago), birthday_month, never_ordered (has an account, no completed order), detractors (average rating 1 to 3).
  RFM: recency, frequency, monetary scores 1 to 5 per business (quintiles; handle small businesses), named groups champions, loyal, potential_loyalists, new, at_risk,
  hibernating, lost with documented thresholds.
- Functions: get_segment_overview(p_business_id) (preset counts, RFM group counts, totals, consent share), list_segments, save_segment, delete_segment,
  preview_segment(p_business_id, p_rules jsonb) -> count, consented count, average spend, average orders, sample of up to 10 members (phone only with customers.contact,
  otherwise masked), get_segment_members(p_business_id, p_rules jsonb, p_preset text, p_limit, p_offset) paged, internal _segment_customers(p_business_id, p_rules jsonb, p_preset text).
- campaigns: id, business_id, name, kind (one_time|automation), automation (welcome|birthday|win_back|thank_you|abandoned? NO: only welcome, birthday, win_back, thank_you) null for one_time,
  trigger_days int (win_back: days since the last order; birthday: days before; thank_you: hours after completion as hours, welcome: hours after the first completed order),
  segment_id null (optional audience filter for an automation, required for a one-time campaign unless preset_key set), preset_key null, channel (sms|email), subject_en, subject_bn, body_en, body_bn
  (placeholders {name} {restaurant} {code} {link}; validate), promo_id null (promotions row whose code is injected as {code}), status (draft|scheduled|active|paused|running|completed|cancelled),
  send_at timestamptz null, cooldown_days default 14 (same customer is not messaged by marketing more often than this, across ALL campaigns), per_run_limit default 500,
  quiet_from/quiet_to local hours (default 21 to 9: nothing is queued in quiet hours, it waits), stats columns (queued, sent, failed, skipped), timestamps, last_run_at.
- campaign_messages: id, campaign_id, business_id, customer_id, channel, recipient, locale, status (queued|sent|failed|skipped), skip_reason, outbox_id, created_at, sent_at, converted_order_id null.
  Unique (campaign_id, customer_id) for one-time; for automations unique (campaign_id, customer_id, trigger_key) where trigger_key e.g. birthday year or first-order id so it fires once per cause.
- Sending uses the EXISTING outbox and dispatcher: insert into notification_outbox with template 'campaign' and payload {subject, body, campaign_id ...}; extend the outbox minimally
  (nullable order_id if not already, campaign_message_id column) and extend messages.ts render + dispatch.ts so a 'campaign' outbox row is rendered from the payload text (SMS = body, email = subject and body,
  safe HTML escaping) and the status of the campaign message follows the outbox result (sent, failed). Add an opt-out line to every campaign message ("Reply STOP" is NOT possible, so say
  "To stop offers, change it in your account" in English and Bangla).
- Functions staff: list_campaigns, get_campaign (with stats), save_campaign (validate: channel, consent, template placeholders, a promo that exists and is active, automation needs trigger_days),
  set_campaign_status (activate, pause, cancel; one-time: schedule or send now), delete_campaign (draft only), preview_campaign(p_campaign_id or params) -> audience size now, how many are skipped
  (no phone, no email, cooldown, consent, quiet hours) and a rendered example in English and Bangla, get_campaign_results(p_campaign_id) -> counts by status, skip reasons, orders placed with the promo
  code by messaged customers within 14 days after the message (conversions and revenue). Service function run_due_campaigns(p_now timestamptz default now()) (service role only; revoke from
  authenticated and anon): processes due one-time campaigns and active automations, respects consent, cooldown, per run limit, quiet hours in the business time zone, never messages
  a customer twice for the same cause, writes campaign_messages and outbox rows, updates stats and statuses, returns a summary jsonb. Also callable by staff as run_campaign_now(p_campaign_id)
  for a one-time campaign (permission checked) which only processes that campaign.
- Edge function campaigns-run/index.ts: service role caller (scheduled every 15 minutes, document how in supabase/functions/README.md? NO that file is shared: put the text in a new file
  supabase/functions/CAMPAIGNS.md) calls run_due_campaigns then triggers the existing dispatcher path if the repo does that for other flows.
## Dart
lib/features/segments/: models, logic (preset names and plain-English descriptions, rule summary in words "Ordered 3 or more times, last order 45 to 90 days ago", RFM wording, validation), repository,
providers, SegmentsScreen (overview cards for presets and RFM groups with counts, saved segments, create from a preset), SegmentEditScreen (rule builder with live count preview, members preview).
lib/features/campaigns/: models, logic (template placeholder check and render, SMS length and parts for GSM and Unicode (Bangla is Unicode: 70 characters per part, 67 when concatenated; English GSM 160/153),
status wording, schedule summary, validation), repository, providers, CampaignsScreen (list with status and results line, filter), CampaignEditScreen (type: one-time or automation, audience, channel,
message in English and Bangla with placeholder chips and a live phone preview and SMS parts counter, promo selection from existing promotions, schedule, cooldown, quiet hours, Preview audience, Activate),
CampaignResultsScreen (sent, failed, skipped reasons, conversions, revenue, message list). All consent rules explained in plain words in the UI.
