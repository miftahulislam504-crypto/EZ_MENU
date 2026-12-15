-- =============================================================================
-- EZ Menu - Phase 4: Business growth, schema
--
-- Tables
--   growth_settings         per business: customer accounts, feedback and loyalty rules
--   loyalty_tiers           Silver, Gold ...: points needed and the earn bonus
--   customers               people who ordered or signed in, by phone number, per business
--   customer_login_codes    one-time SMS codes (service side only)
--   customer_sessions       sign-in sessions of customers (hashed tokens, service side only)
--   customer_addresses      saved delivery addresses
--   customer_favourites     saved dishes
--   loyalty_transactions    every point earned, spent, returned or adjusted
--   promotions              automatic offers and promo codes (one engine, a code is optional)
--   promotion_targets       the dishes or categories an offer applies to
--   promotion_branches      the branches an offer runs in (none = all)
--   promotion_customers     the customers a code is meant for
--   promotion_redemptions   where and when an offer was used
--   combos                  set menus, combos, family packs, lunch and dinner specials
--   combo_branches          the branches a combo is sold in (none = all)
--   combo_slots             "choose a burger", "choose a drink": one choice inside a combo
--   combo_slot_items        the dishes a slot offers, with an upgrade price
--   reservation_settings    per branch: booking rules
--   reservation_counters    reservation numbers per branch
--   reservations            table bookings
--   feedback                reviews, complaints and support requests
--
-- Columns added
--   orders                  customer, offer, loyalty and manual discount
--   order_items             the combo a line belongs to
--   notification_outbox     messages that are not about an order (codes, reservations)
--
-- Nothing in Phase 1 to 3 is dropped. Every new table is closed to the browser: the
-- app reaches it only through the functions of the next migrations, which check the
-- role and the business of the caller.
-- =============================================================================

-- ----------------------------------------------------------------------------
-- growth_settings: one row per business
-- ----------------------------------------------------------------------------
create table public.growth_settings (
  business_id uuid primary key references public.businesses (id) on delete cascade,

  -- Customers sign in with a phone number and an SMS code. Needs the SMS provider.
  accounts_enabled boolean not null default false,

  -- Feedback
  feedback_enabled    boolean not null default true,
  -- A new review waits for the restaurant to approve it before the public sees it.
  feedback_moderation boolean not null default true,
  reviews_public      boolean not null default true,

  -- Loyalty: earn_points for every earn_per spent on food (after discounts)
  loyalty_enabled    boolean not null default false,
  earn_per           numeric(12,2) not null default 100 check (earn_per > 0),
  earn_points        int not null default 1 check (earn_points between 1 and 1000),
  -- What one point is worth when it is spent, in the business currency.
  redeem_value       numeric(10,2) not null default 1 check (redeem_value > 0),
  min_redeem_points  int not null default 50 check (min_redeem_points >= 1),
  -- A customer may pay at most this share of the order with points.
  max_redeem_percent smallint not null default 50 check (max_redeem_percent between 1 and 100),
  birthday_bonus_points int not null default 0 check (birthday_bonus_points between 0 and 100000),

  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create trigger growth_settings_set_updated_at
  before update on public.growth_settings
  for each row execute function public.set_updated_at();

create or replace function public.create_default_growth_settings()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  insert into public.growth_settings (business_id) values (new.id) on conflict (business_id) do nothing;
  return new;
end;
$$;

create trigger businesses_create_growth_settings
  after insert on public.businesses
  for each row execute function public.create_default_growth_settings();

insert into public.growth_settings (business_id)
select id from public.businesses
on conflict (business_id) do nothing;

-- ----------------------------------------------------------------------------
-- loyalty_tiers
-- ----------------------------------------------------------------------------
create table public.loyalty_tiers (
  id          uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses (id) on delete cascade,
  name_en     text check (name_en is null or char_length(name_en) <= 40),
  name_bn     text check (name_bn is null or char_length(name_bn) <= 40),
  -- Points earned in total (not the balance) that bring a customer to this tier.
  min_points  int not null check (min_points >= 1),
  -- Points earned on an order are multiplied by this.
  earn_multiplier numeric(4,2) not null default 1 check (earn_multiplier between 1 and 10),
  perk_en     text check (perk_en is null or char_length(perk_en) <= 160),
  perk_bn     text check (perk_bn is null or char_length(perk_bn) <= 160),
  created_at  timestamptz not null default now(),
  unique (business_id, min_points),
  constraint loyalty_tiers_name_required
    check (coalesce(btrim(name_en), '') <> '' or coalesce(btrim(name_bn), '') <> '')
);

create index loyalty_tiers_business_idx on public.loyalty_tiers (business_id, min_points);

-- ----------------------------------------------------------------------------
-- customers
-- ----------------------------------------------------------------------------
create table public.customers (
  id          uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses (id) on delete cascade,
  phone       text not null check (phone ~ '^01[3-9][0-9]{8}$'),
  name        text check (name is null or char_length(name) <= 120),
  email       text check (email is null or char_length(email) <= 160),
  language    text not null default 'bn' check (language in ('bn','en')),
  birth_month smallint check (birth_month is null or birth_month between 1 and 12),
  birth_day   smallint check (birth_day is null or birth_day between 1 and 31),
  -- May the restaurant send offers? Asked at sign in, never assumed.
  marketing_consent boolean not null default false,
  consent_at  timestamptz,
  -- Set the first time the person proves the phone number with a code.
  verified_at timestamptz,
  -- A note by staff, shown only on the customer record.
  notes       text check (notes is null or char_length(notes) <= 500),
  loyalty_balance  int not null default 0 check (loyalty_balance >= 0),
  -- Points earned in total; decides the tier.
  loyalty_lifetime int not null default 0 check (loyalty_lifetime >= 0),
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  unique (business_id, phone),
  constraint customers_birthday_pair check ((birth_month is null) = (birth_day is null))
);

create index customers_business_name_idx on public.customers (business_id, lower(name));

create trigger customers_set_updated_at
  before update on public.customers
  for each row execute function public.set_updated_at();

-- ----------------------------------------------------------------------------
-- Sign in: one-time codes and sessions (hashed, never readable by a browser)
-- ----------------------------------------------------------------------------
create table public.customer_login_codes (
  id          uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses (id) on delete cascade,
  phone       text not null,
  code_hash   text not null,
  attempts    smallint not null default 0,
  expires_at  timestamptz not null,
  consumed_at timestamptz,
  created_at  timestamptz not null default now()
);

create index customer_login_codes_phone_idx on public.customer_login_codes (business_id, phone, created_at desc);

create table public.customer_sessions (
  id          uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses (id) on delete cascade,
  customer_id uuid not null references public.customers (id) on delete cascade,
  token_hash  text not null unique,
  created_at  timestamptz not null default now(),
  last_seen_at timestamptz not null default now(),
  expires_at  timestamptz not null default (now() + interval '90 days'),
  revoked_at  timestamptz
);

create index customer_sessions_customer_idx on public.customer_sessions (customer_id);

-- ----------------------------------------------------------------------------
-- Saved addresses and dishes
-- ----------------------------------------------------------------------------
create table public.customer_addresses (
  id          uuid primary key default gen_random_uuid(),
  customer_id uuid not null references public.customers (id) on delete cascade,
  label       text check (label is null or char_length(label) <= 40),
  district    text check (district is null or char_length(district) <= 80),
  thana       text check (thana is null or char_length(thana) <= 80),
  area        text check (area is null or char_length(area) <= 120),
  address     text not null check (char_length(btrim(address)) between 1 and 300),
  instructions text check (instructions is null or char_length(instructions) <= 300),
  is_default  boolean not null default false,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);

create index customer_addresses_customer_idx on public.customer_addresses (customer_id);
create unique index customer_addresses_one_default on public.customer_addresses (customer_id) where is_default;

create trigger customer_addresses_set_updated_at
  before update on public.customer_addresses
  for each row execute function public.set_updated_at();

create table public.customer_favourites (
  customer_id uuid not null references public.customers (id) on delete cascade,
  item_id     uuid not null references public.menu_items (id) on delete cascade,
  created_at  timestamptz not null default now(),
  primary key (customer_id, item_id)
);

-- ----------------------------------------------------------------------------
-- loyalty_transactions
--   earn      an order was completed
--   redeem    points spent at checkout (negative)
--   return    points given back because the order was cancelled or declined
--   reverse   points taken back because the order was fully refunded (negative)
--   adjust    a manager added or removed points by hand
--   birthday  the birthday bonus
-- ----------------------------------------------------------------------------
create table public.loyalty_transactions (
  id          uuid primary key default gen_random_uuid(),
  seq         bigint generated always as identity,
  business_id uuid not null references public.businesses (id) on delete cascade,
  customer_id uuid not null references public.customers (id) on delete cascade,
  order_id    uuid,
  kind        text not null check (kind in ('earn','redeem','return','reverse','adjust','birthday')),
  points      int not null check (points <> 0),
  balance_after int not null check (balance_after >= 0),
  note        text check (note is null or char_length(note) <= 200),
  -- The same event is never recorded twice.
  ref_key     text,
  created_by  uuid references auth.users (id) on delete set null,
  created_at  timestamptz not null default now()
);

create index loyalty_transactions_customer_idx on public.loyalty_transactions (customer_id, seq desc);
create unique index loyalty_transactions_ref_once on public.loyalty_transactions (customer_id, ref_key) where ref_key is not null;

-- ----------------------------------------------------------------------------
-- promotions: automatic offers (no code) and promo codes (with a code)
-- ----------------------------------------------------------------------------
create table public.promotions (
  id          uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses (id) on delete cascade,
  name_en     text check (name_en is null or char_length(name_en) <= 80),
  name_bn     text check (name_bn is null or char_length(name_bn) <= 80),
  description_en text check (description_en is null or char_length(description_en) <= 240),
  description_bn text check (description_bn is null or char_length(description_bn) <= 240),
  -- A promo code, upper case. Empty means the offer applies by itself.
  code        text check (code is null or code ~ '^[A-Z0-9][A-Z0-9_-]{2,23}$'),
  is_active   boolean not null default true,

  kind        text not null check (kind in ('percent','fixed','bogo','bundle')),
  -- What the discount is worked out on
  scope       text not null default 'order' check (scope in ('order','items','categories')),
  value       numeric(12,2) check (value is null or value >= 0),
  max_discount numeric(12,2) check (max_discount is null or max_discount > 0),
  min_order   numeric(12,2) not null default 0 check (min_order >= 0),
  -- Buy buy_qty, get get_qty at get_percent off (100 = free)
  buy_qty     smallint check (buy_qty is null or buy_qty between 1 and 20),
  get_qty     smallint check (get_qty is null or get_qty between 1 and 20),
  get_percent smallint check (get_percent is null or get_percent between 1 and 100),
  -- Every bundle_qty dishes together cost bundle_price
  bundle_qty  smallint check (bundle_qty is null or bundle_qty between 2 and 20),
  bundle_price numeric(12,2) check (bundle_price is null or bundle_price >= 0),

  -- Who and when
  audience    text not null default 'all'
                check (audience in ('all','new_customers','returning','birthday_month','tier','selected')),
  tier_id     uuid references public.loyalty_tiers (id) on delete cascade,
  order_types text[] not null default array['dine_in','takeaway','delivery']::text[]
                check (order_types <@ array['dine_in','takeaway','delivery']::text[] and cardinality(order_types) >= 1),
  starts_at   timestamptz,
  ends_at     timestamptz,
  -- ISO weekdays 1 (Monday) to 7 (Sunday). Empty means every day.
  days_of_week smallint[] not null default '{}'::smallint[]
                check (days_of_week <@ array[1,2,3,4,5,6,7]::smallint[]),
  -- A window inside the day, in the business time zone. A later end than start passes midnight.
  time_from   time,
  time_to     time,

  -- Limits (a code or an offer)
  usage_limit int check (usage_limit is null or usage_limit >= 1),
  per_customer_limit int check (per_customer_limit is null or per_customer_limit >= 1),
  -- May it be added to the best automatic offer?
  combinable  boolean not null default false,
  -- Do combo dishes count towards the discount?
  include_combos boolean not null default false,

  created_by  uuid references auth.users (id) on delete set null,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),

  constraint promotions_name_required
    check (coalesce(btrim(name_en), '') <> '' or coalesce(btrim(name_bn), '') <> ''),
  constraint promotions_value_by_kind check (
       (kind = 'percent' and coalesce(value, 0) between 1 and 100)
    or (kind = 'fixed' and coalesce(value, 0) > 0)
    or kind in ('bogo', 'bundle')),
  constraint promotions_bogo_fields check (
    kind <> 'bogo' or (buy_qty is not null and get_qty is not null and get_percent is not null)),
  constraint promotions_bundle_fields check (
    kind <> 'bundle' or (bundle_qty is not null and bundle_price is not null)),
  constraint promotions_bogo_needs_targets check (kind not in ('bogo', 'bundle') or scope in ('items', 'categories')),
  constraint promotions_dates check (starts_at is null or ends_at is null or ends_at > starts_at),
  constraint promotions_window check ((time_from is null) = (time_to is null)),
  constraint promotions_tier_audience check (audience <> 'tier' or tier_id is not null)
);

create unique index promotions_code_unique on public.promotions (business_id, code) where code is not null;
create index promotions_business_idx on public.promotions (business_id, is_active);

create trigger promotions_set_updated_at
  before update on public.promotions
  for each row execute function public.set_updated_at();

create table public.promotion_targets (
  promotion_id uuid not null references public.promotions (id) on delete cascade,
  target_kind  text not null check (target_kind in ('item','category')),
  target_id    uuid not null,
  primary key (promotion_id, target_kind, target_id)
);

create table public.promotion_branches (
  promotion_id uuid not null references public.promotions (id) on delete cascade,
  branch_id    uuid not null references public.branches (id) on delete cascade,
  primary key (promotion_id, branch_id)
);

create table public.promotion_customers (
  promotion_id uuid not null references public.promotions (id) on delete cascade,
  customer_id  uuid not null references public.customers (id) on delete cascade,
  primary key (promotion_id, customer_id)
);

create table public.promotion_redemptions (
  id           uuid primary key default gen_random_uuid(),
  promotion_id uuid not null references public.promotions (id) on delete cascade,
  business_id  uuid not null references public.businesses (id) on delete cascade,
  order_id     uuid not null references public.orders (id) on delete cascade,
  customer_id  uuid references public.customers (id) on delete set null,
  phone        text,
  amount       numeric(12,2) not null check (amount >= 0),
  -- An order that was cancelled or declined no longer uses up the offer.
  voided_at    timestamptz,
  created_at   timestamptz not null default now(),
  unique (promotion_id, order_id)
);

create index promotion_redemptions_promo_idx on public.promotion_redemptions (promotion_id) where voided_at is null;
create index promotion_redemptions_customer_idx on public.promotion_redemptions (promotion_id, customer_id) where voided_at is null;
create index promotion_redemptions_phone_idx on public.promotion_redemptions (promotion_id, phone) where voided_at is null;

-- ----------------------------------------------------------------------------
-- combos
-- ----------------------------------------------------------------------------
create table public.combos (
  id          uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses (id) on delete cascade,
  name_en     text check (name_en is null or char_length(name_en) <= 80),
  name_bn     text check (name_bn is null or char_length(name_bn) <= 80),
  description_en text check (description_en is null or char_length(description_en) <= 400),
  description_bn text check (description_bn is null or char_length(description_bn) <= 400),
  image_url   text,
  kind        text not null default 'combo'
                check (kind in ('combo','set_menu','family_pack','party_package','lunch_special','dinner_special')),
  -- The price of the combo with every default choice. Upgrades add to it.
  price       numeric(12,2) not null check (price >= 0),
  serves      smallint check (serves is null or serves between 1 and 200),
  is_active   boolean not null default true,
  sort_order  integer not null default 0,
  order_types text[] not null default array['dine_in','takeaway','delivery']::text[]
                check (order_types <@ array['dine_in','takeaway','delivery']::text[] and cardinality(order_types) >= 1),
  starts_at   timestamptz,
  ends_at     timestamptz,
  days_of_week smallint[] not null default '{}'::smallint[]
                check (days_of_week <@ array[1,2,3,4,5,6,7]::smallint[]),
  time_from   time,
  time_to     time,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  constraint combos_name_required
    check (coalesce(btrim(name_en), '') <> '' or coalesce(btrim(name_bn), '') <> ''),
  constraint combos_dates check (starts_at is null or ends_at is null or ends_at > starts_at),
  constraint combos_window check ((time_from is null) = (time_to is null))
);

create index combos_business_idx on public.combos (business_id, is_active, sort_order);

create trigger combos_set_updated_at
  before update on public.combos
  for each row execute function public.set_updated_at();

create table public.combo_branches (
  combo_id  uuid not null references public.combos (id) on delete cascade,
  branch_id uuid not null references public.branches (id) on delete cascade,
  primary key (combo_id, branch_id)
);

-- One choice inside a combo. A slot with a single dish and exactly one pick is simply
-- "included". min_select 0 makes the slot an optional add-on.
create table public.combo_slots (
  id         uuid primary key default gen_random_uuid(),
  combo_id   uuid not null references public.combos (id) on delete cascade,
  name_en    text check (name_en is null or char_length(name_en) <= 80),
  name_bn    text check (name_bn is null or char_length(name_bn) <= 80),
  min_select smallint not null default 1 check (min_select between 0 and 20),
  max_select smallint not null default 1 check (max_select between 1 and 20),
  sort_order integer not null default 0,
  created_at timestamptz not null default now(),
  constraint combo_slots_range check (max_select >= min_select),
  constraint combo_slots_name_required
    check (coalesce(btrim(name_en), '') <> '' or coalesce(btrim(name_bn), '') <> '')
);

create index combo_slots_combo_idx on public.combo_slots (combo_id, sort_order);

create table public.combo_slot_items (
  id         uuid primary key default gen_random_uuid(),
  slot_id    uuid not null references public.combo_slots (id) on delete cascade,
  item_id    uuid not null references public.menu_items (id) on delete cascade,
  -- How many of the dish one pick gives (two pieces of naan).
  quantity   smallint not null default 1 check (quantity between 1 and 20),
  -- The extra price when the customer picks this dish (an upgrade).
  extra_price numeric(12,2) not null default 0 check (extra_price >= 0),
  -- The size, crust or other options the dish comes with in this combo.
  option_ids uuid[] not null default '{}'::uuid[],
  is_default boolean not null default false,
  sort_order integer not null default 0,
  unique (slot_id, item_id)
);

create index combo_slot_items_slot_idx on public.combo_slot_items (slot_id, sort_order);
create index combo_slot_items_item_idx on public.combo_slot_items (item_id);

-- ----------------------------------------------------------------------------
-- Reservations
-- ----------------------------------------------------------------------------
create table public.reservation_settings (
  branch_id uuid primary key references public.branches (id) on delete cascade,
  is_enabled boolean not null default false,
  -- A request that fits is confirmed at once. Otherwise staff confirm each one.
  auto_confirm boolean not null default false,
  -- How long a booking holds a table.
  slot_minutes smallint not null default 90 check (slot_minutes between 30 and 480),
  step_minutes smallint not null default 30 check (step_minutes in (15, 30, 60)),
  min_guests smallint not null default 1 check (min_guests between 1 and 200),
  max_guests smallint not null default 12 check (max_guests between 1 and 200),
  min_notice_min int not null default 60 check (min_notice_min between 0 and 10080),
  max_days_ahead smallint not null default 30 check (max_days_ahead between 1 and 180),
  -- 0 = use the tables of the branch. Otherwise this many bookings may overlap.
  max_parallel smallint not null default 0 check (max_parallel between 0 and 500),
  -- A booking counts as late this long after its time.
  grace_min smallint not null default 15 check (grace_min between 0 and 240),
  -- A table is shown as reserved this long before the booking.
  hold_before_min smallint not null default 30 check (hold_before_min between 0 and 240),
  -- 0 = no reminder
  reminder_min int not null default 120 check (reminder_min between 0 and 2880),
  customer_cancel_until_min int not null default 60 check (customer_cancel_until_min between 0 and 2880),
  max_open_per_phone smallint not null default 3 check (max_open_per_phone between 1 and 20),
  notify_sms boolean not null default true,
  note_en text check (note_en is null or char_length(note_en) <= 300),
  note_bn text check (note_bn is null or char_length(note_bn) <= 300),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint reservation_settings_guests check (max_guests >= min_guests)
);

create trigger reservation_settings_set_updated_at
  before update on public.reservation_settings
  for each row execute function public.set_updated_at();

create or replace function public.create_default_reservation_settings()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  insert into public.reservation_settings (branch_id) values (new.id) on conflict (branch_id) do nothing;
  return new;
end;
$$;

create trigger branches_create_reservation_settings
  after insert on public.branches
  for each row execute function public.create_default_reservation_settings();

insert into public.reservation_settings (branch_id)
select id from public.branches
on conflict (branch_id) do nothing;

create table public.reservation_counters (
  branch_id uuid primary key references public.branches (id) on delete cascade,
  last_no   bigint not null default 0
);

create table public.reservations (
  id             uuid primary key default gen_random_uuid(),
  business_id    uuid not null references public.businesses (id) on delete cascade,
  branch_id      uuid not null references public.branches (id) on delete cascade,
  reservation_no bigint not null,
  public_token   text not null unique default public.generate_order_token(),
  status         text not null default 'requested'
                   check (status in ('requested','confirmed','rejected','cancelled','seated','completed','no_show')),
  reserved_at    timestamptz not null,
  duration_min   smallint not null check (duration_min between 30 and 480),
  guests         smallint not null check (guests between 1 and 200),
  customer_id    uuid references public.customers (id) on delete set null,
  customer_name  text not null check (char_length(btrim(customer_name)) between 1 and 120),
  -- A booking taken over the counter may have no phone number.
  customer_phone text check (customer_phone is null or customer_phone ~ '^01[3-9][0-9]{8}$'),
  customer_email text check (customer_email is null or char_length(customer_email) <= 160),
  language       text not null default 'bn' check (language in ('bn','en')),
  note           text check (note is null or char_length(note) <= 300),
  table_id       uuid references public.restaurant_tables (id) on delete set null,
  table_name     text,
  session_id     uuid references public.table_sessions (id) on delete set null,
  source         text not null default 'customer' check (source in ('customer','staff')),
  reject_reason  text check (reject_reason is null or char_length(reject_reason) <= 200),
  cancel_reason  text check (cancel_reason is null or char_length(cancel_reason) <= 200),
  cancelled_by   text check (cancelled_by is null or cancelled_by in ('customer','staff')),
  confirmed_at   timestamptz,
  confirmed_by   uuid references auth.users (id) on delete set null,
  seated_at      timestamptz,
  completed_at   timestamptz,
  reminder_sent_at timestamptz,
  created_by     uuid references auth.users (id) on delete set null,
  client_request_id uuid,
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now(),
  unique (branch_id, reservation_no)
);

create unique index reservations_client_request_idx
  on public.reservations (branch_id, client_request_id) where client_request_id is not null;
create index reservations_branch_time_idx on public.reservations (branch_id, reserved_at);
create index reservations_table_time_idx on public.reservations (table_id, reserved_at) where table_id is not null;
create index reservations_phone_idx on public.reservations (business_id, customer_phone, reserved_at desc);
create index reservations_customer_idx on public.reservations (customer_id) where customer_id is not null;
create index reservations_session_idx on public.reservations (session_id) where session_id is not null;

create trigger reservations_set_updated_at
  before update on public.reservations
  for each row execute function public.set_updated_at();

-- ----------------------------------------------------------------------------
-- feedback: reviews, complaints and support requests
-- ----------------------------------------------------------------------------
create table public.feedback (
  id          uuid primary key default gen_random_uuid(),
  business_id uuid not null references public.businesses (id) on delete cascade,
  branch_id   uuid references public.branches (id) on delete set null,
  order_id    uuid references public.orders (id) on delete set null,
  customer_id uuid references public.customers (id) on delete set null,
  kind        text not null check (kind in ('review','complaint','support')),
  rating          smallint check (rating is null or rating between 1 and 5),
  food_rating     smallint check (food_rating is null or food_rating between 1 and 5),
  service_rating  smallint check (service_rating is null or service_rating between 1 and 5),
  comment     text check (comment is null or char_length(comment) <= 1000),
  customer_name  text check (customer_name is null or char_length(customer_name) <= 120),
  customer_phone text check (customer_phone is null or char_length(customer_phone) <= 32),
  -- Reviews: pending, published, hidden. Complaints and support: open, in_progress, resolved.
  status      text not null
                check (status in ('pending','published','hidden','open','in_progress','resolved')),
  reply       text check (reply is null or char_length(reply) <= 1000),
  replied_at  timestamptz,
  replied_by  uuid references auth.users (id) on delete set null,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  constraint feedback_review_needs_rating check (kind <> 'review' or rating is not null),
  constraint feedback_status_by_kind check (
    (kind = 'review' and status in ('pending','published','hidden'))
    or (kind <> 'review' and status in ('open','in_progress','resolved'))),
  constraint feedback_needs_content check (rating is not null or coalesce(btrim(comment), '') <> '')
);

-- One review per order.
create unique index feedback_one_review_per_order on public.feedback (order_id) where kind = 'review' and order_id is not null;
create index feedback_business_idx on public.feedback (business_id, kind, status, created_at desc);
create index feedback_branch_idx on public.feedback (branch_id, created_at desc);

create trigger feedback_set_updated_at
  before update on public.feedback
  for each row execute function public.set_updated_at();

-- ----------------------------------------------------------------------------
-- Columns on Phase 2 and Phase 3 tables
-- ----------------------------------------------------------------------------
alter table public.orders
  add column customer_id     uuid references public.customers (id) on delete set null,
  add column promotion_id    uuid references public.promotions (id) on delete set null,
  add column promo_code      text,
  add column promo_label     text,
  add column promo_discount  numeric(12,2) not null default 0 check (promo_discount >= 0),
  add column loyalty_discount numeric(12,2) not null default 0 check (loyalty_discount >= 0),
  add column manual_discount numeric(12,2) not null default 0 check (manual_discount >= 0),
  add column manual_discount_reason text check (manual_discount_reason is null or char_length(manual_discount_reason) <= 200),
  add column loyalty_points_redeemed int not null default 0 check (loyalty_points_redeemed >= 0),
  add column loyalty_points_earned   int not null default 0 check (loyalty_points_earned >= 0),
  add constraint orders_discount_parts
    check (discount_total = promo_discount + loyalty_discount + manual_discount);

create index orders_customer_idx on public.orders (business_id, customer_id, placed_at desc) where customer_id is not null;

alter table public.order_items
  -- {combo_id, instance, name_en, name_bn, quantity, slot_id, slot_item_id}
  add column combo jsonb;

create index order_items_combo_idx on public.order_items (order_id) where combo is not null;

alter table public.order_events drop constraint order_events_kind_check;
alter table public.order_events add constraint order_events_kind_check
  check (kind in ('placed','status','payment','refund','edit','note','system',
                  'item','delivery','table','schedule','discount'));

-- Messages that are not about an order: sign in codes and reservations.
alter table public.notification_outbox
  alter column order_id drop not null,
  add column reservation_id uuid references public.reservations (id) on delete cascade;

create index notification_outbox_reservation_idx on public.notification_outbox (reservation_id) where reservation_id is not null;

-- ----------------------------------------------------------------------------
-- Closed to the browser: only the SECURITY DEFINER functions reach these tables.
-- ----------------------------------------------------------------------------
alter table public.growth_settings        enable row level security;
alter table public.loyalty_tiers          enable row level security;
alter table public.customers              enable row level security;
alter table public.customer_login_codes   enable row level security;
alter table public.customer_sessions      enable row level security;
alter table public.customer_addresses     enable row level security;
alter table public.customer_favourites    enable row level security;
alter table public.loyalty_transactions   enable row level security;
alter table public.promotions             enable row level security;
alter table public.promotion_targets      enable row level security;
alter table public.promotion_branches     enable row level security;
alter table public.promotion_customers    enable row level security;
alter table public.promotion_redemptions  enable row level security;
alter table public.combos                 enable row level security;
alter table public.combo_branches         enable row level security;
alter table public.combo_slots            enable row level security;
alter table public.combo_slot_items       enable row level security;
alter table public.reservation_settings   enable row level security;
alter table public.reservation_counters   enable row level security;
alter table public.reservations           enable row level security;
alter table public.feedback               enable row level security;

revoke all on
  public.growth_settings, public.loyalty_tiers, public.customers, public.customer_login_codes,
  public.customer_sessions, public.customer_addresses, public.customer_favourites,
  public.loyalty_transactions, public.promotions, public.promotion_targets,
  public.promotion_branches, public.promotion_customers, public.promotion_redemptions,
  public.combos, public.combo_branches, public.combo_slots, public.combo_slot_items,
  public.reservation_settings, public.reservation_counters, public.reservations, public.feedback
  from anon, authenticated;
