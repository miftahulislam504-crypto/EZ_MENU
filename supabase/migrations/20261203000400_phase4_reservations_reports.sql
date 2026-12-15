-- =============================================================================
-- EZ Menu - Phase 4: Reservations, reports and privileges
--
-- Reservations
--   Customers: get_reservation_info, get_reservation_slots, create_reservation,
--              get_reservation_tracking, cancel_reservation_customer, list_customer_reservations
--   Staff:     get_reservation_settings, save_reservation_settings, list_reservations,
--              create_staff_reservation, confirm_reservation, reject_reservation,
--              cancel_reservation_staff, assign_reservation_table, seat_reservation,
--              mark_reservation_no_show
--   Table board shows the bookings; a table is "reserved" shortly before a booking.
--
-- Reports (reports.view, limited to the branches of the caller)
--   get_report_overview, get_report_items, get_report_payments, get_report_customers,
--   get_item_demand, get_branch_comparison, get_sales_trend
--
-- Privileges for every function of Phase 4.
-- =============================================================================

-- ----------------------------------------------------------------------------
-- Helpers
-- ----------------------------------------------------------------------------

-- The customer record of a phone number; one is made when the business has none yet.
create or replace function public._upsert_customer(p_business_id uuid, p_phone text, p_name text, p_language text)
returns uuid
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  v_id uuid;
begin
  if p_phone is null or p_phone !~ '^01[3-9][0-9]{8}$' then
    return null;
  end if;
  insert into public.customers (business_id, phone, name, language)
  values (p_business_id, p_phone, nullif(left(btrim(coalesce(p_name, '')), 120), ''), case when p_language = 'en' then 'en' else 'bn' end)
  on conflict (business_id, phone) do update
    set name = coalesce(public.customers.name, excluded.name)
  returning id into v_id;
  return v_id;
end;
$$;

-- Do two bookings overlap in time?
create or replace function public._reservation_range(p_start timestamptz, p_minutes int)
returns tstzrange
language sql
immutable
as $$
  select tstzrange(p_start, p_start + make_interval(mins => p_minutes), '[)');
$$;

-- Is there room for a party of p_guests at this time?
create or replace function public._reservation_room(
  p_branch_id uuid, p_start timestamptz, p_minutes int, p_guests int, p_exclude uuid
)
returns boolean
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  s public.reservation_settings%rowtype;
  v_range tstzrange := public._reservation_range(p_start, p_minutes);
  v_overlap int;
  v_tables int;
begin
  select * into s from public.reservation_settings where branch_id = p_branch_id;
  if not found then
    return false;
  end if;
  if s.max_parallel > 0 then
    select count(*) into v_overlap from public.reservations r
     where r.branch_id = p_branch_id and r.status in ('requested', 'confirmed', 'seated')
       and (p_exclude is null or r.id <> p_exclude)
       and public._reservation_range(r.reserved_at, r.duration_min) && v_range;
    return v_overlap < s.max_parallel;
  end if;
  select count(*) into v_tables from public.restaurant_tables t
   where t.branch_id = p_branch_id and t.is_active and t.capacity >= p_guests;
  select count(*) into v_overlap from public.reservations r
   where r.branch_id = p_branch_id and r.status in ('requested', 'confirmed', 'seated')
     and (p_exclude is null or r.id <> p_exclude)
     and public._reservation_range(r.reserved_at, r.duration_min) && v_range
     and (r.table_id is null
          or exists (select 1 from public.restaurant_tables t
                      where t.id = r.table_id and t.is_active and t.capacity >= p_guests));
  return v_tables > v_overlap;
end;
$$;

-- The smallest free table that fits the party at that time, or NULL.
create or replace function public._reservation_pick_table(
  p_branch_id uuid, p_start timestamptz, p_minutes int, p_guests int, p_exclude uuid
)
returns uuid
language sql
stable
security definer
set search_path = public
as $$
  select t.id
    from public.restaurant_tables t
   where t.branch_id = p_branch_id and t.is_active and t.capacity >= p_guests
     and not exists (
       select 1 from public.reservations r
        where r.table_id = t.id and r.status in ('requested', 'confirmed', 'seated')
          and (p_exclude is null or r.id <> p_exclude)
          and public._reservation_range(r.reserved_at, r.duration_min) && public._reservation_range(p_start, p_minutes))
   order by t.capacity, t.name
   limit 1;
$$;

-- ----------------------------------------------------------------------------
-- Messages to the guest
-- ----------------------------------------------------------------------------
create or replace function public._reservation_message(p_reservation_id uuid, p_template text, p_reason text default null)
returns void
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  r public.reservations%rowtype;
  s public.reservation_settings%rowtype;
  b public.businesses%rowtype;
  br public.branches%rowtype;
  v_payload jsonb;
begin
  select * into r from public.reservations where id = p_reservation_id;
  select * into s from public.reservation_settings where branch_id = r.branch_id;
  if not found or not s.notify_sms then
    return;
  end if;
  select * into b from public.businesses where id = r.business_id;
  select * into br from public.branches where id = r.branch_id;
  v_payload := jsonb_build_object(
    'reservation_no', r.reservation_no, 'token', r.public_token, 'reserved_at', r.reserved_at,
    'guests', r.guests, 'table_name', r.table_name, 'reason', p_reason, 'timezone', b.timezone,
    'business_name_en', b.name_en, 'business_name_bn', b.name_bn,
    'branch_name_en', br.name_en, 'branch_name_bn', br.name_bn);
  if r.customer_phone is not null then
    insert into public.notification_outbox (business_id, order_id, reservation_id, channel, recipient, template, locale, payload)
    values (r.business_id, null, r.id, 'sms', r.customer_phone, p_template, r.language, v_payload);
  end if;
  if r.customer_email is not null then
    insert into public.notification_outbox (business_id, order_id, reservation_id, channel, recipient, template, locale, payload)
    values (r.business_id, null, r.id, 'email', r.customer_email, p_template, r.language, v_payload);
  end if;
end;
$$;

create or replace function public._reservations_notify()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if tg_op = 'INSERT' then
    if new.source = 'customer' then
      perform public._reservation_message(new.id,
        case when new.status = 'confirmed' then 'reservation_confirmed' else 'reservation_received' end);
    end if;
  elsif new.status is distinct from old.status then
    if new.status = 'confirmed' and old.status = 'requested' then
      perform public._reservation_message(new.id, 'reservation_confirmed');
    elsif new.status = 'rejected' then
      perform public._reservation_message(new.id, 'reservation_rejected', new.reject_reason);
    elsif new.status = 'cancelled' and new.cancelled_by = 'staff' then
      perform public._reservation_message(new.id, 'reservation_cancelled', new.cancel_reason);
    end if;
  end if;
  return null;
end;
$$;

create trigger reservations_notify
  after insert or update of status on public.reservations
  for each row execute function public._reservations_notify();

-- Reminders. Called by the notification service before it sends messages.
create or replace function public.enqueue_reservation_reminders()
returns int
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  r record;
  v_n int := 0;
begin
  for r in
    select rs.id
      from public.reservations rs
      join public.reservation_settings s on s.branch_id = rs.branch_id
     where rs.status = 'confirmed' and rs.reminder_sent_at is null
       and s.reminder_min > 0 and s.notify_sms
       and rs.reserved_at > now()
       and rs.reserved_at - make_interval(mins => s.reminder_min) <= now()
     for update of rs skip locked
  loop
    perform public._reservation_message(r.id, 'reservation_reminder');
    update public.reservations set reminder_sent_at = now() where id = r.id;
    v_n := v_n + 1;
  end loop;
  return v_n;
end;
$$;

-- A booking is finished when its table is cleared.
create or replace function public._reservations_session_closed()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.status <> 'open' and old.status = 'open' then
    update public.reservations
       set status = 'completed', completed_at = now()
     where session_id = new.id and status = 'seated';
  end if;
  return null;
end;
$$;

create trigger reservations_session_closed
  after update of status on public.table_sessions
  for each row execute function public._reservations_session_closed();

-- ----------------------------------------------------------------------------
-- Reservations: customers
-- ----------------------------------------------------------------------------
create or replace function public.get_reservation_info(p_branch_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  s public.reservation_settings%rowtype;
  br public.branches%rowtype;
begin
  select * into br from public.branches where id = p_branch_id;
  select * into s from public.reservation_settings where branch_id = p_branch_id;
  if not found or not br.is_active or not s.is_enabled then
    return jsonb_build_object('enabled', false);
  end if;
  return jsonb_build_object(
    'enabled', true, 'auto_confirm', s.auto_confirm, 'min_guests', s.min_guests, 'max_guests', s.max_guests,
    'max_days_ahead', s.max_days_ahead, 'min_notice_min', s.min_notice_min, 'slot_minutes', s.slot_minutes,
    'step_minutes', s.step_minutes, 'customer_cancel_until_min', s.customer_cancel_until_min,
    'note_en', s.note_en, 'note_bn', s.note_bn);
end;
$$;

-- The times a party can book on a day, in the time zone of the business.
create or replace function public.get_reservation_slots(p_branch_id uuid, p_date date, p_guests int)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  s public.reservation_settings%rowtype;
  v_tz text;
  v_t timestamptz;
  v_local timestamp := p_date::timestamp;
  v_end timestamp := p_date::timestamp + interval '1 day';
  v_out jsonb := '[]'::jsonb;
  v_guests int := coalesce(p_guests, 2);
begin
  select * into s from public.reservation_settings where branch_id = p_branch_id;
  select b.timezone into v_tz from public.businesses b where b.id = public.business_of_branch(p_branch_id);
  if not found or not s.is_enabled or v_tz is null or p_date is null
     or v_guests < s.min_guests or v_guests > s.max_guests then
    return '[]'::jsonb;
  end if;
  while v_local < v_end loop
    v_t := v_local at time zone v_tz;
    if v_t >= now() + make_interval(mins => s.min_notice_min)
       and v_t <= now() + make_interval(days => s.max_days_ahead)
       and coalesce((public.branch_status(p_branch_id, v_t) ->> 'is_open')::boolean, false) then
      v_out := v_out || jsonb_build_object(
        'at', v_t, 'time', to_char(v_local, 'HH24:MI'),
        'available', public._reservation_room(p_branch_id, v_t, s.slot_minutes, v_guests, null));
    end if;
    v_local := v_local + make_interval(mins => s.step_minutes);
  end loop;
  return v_out;
end;
$$;

create or replace function public._reservation_public(p_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  r public.reservations%rowtype;
  s public.reservation_settings%rowtype;
  b public.businesses%rowtype;
  br public.branches%rowtype;
begin
  select * into r from public.reservations where id = p_id;
  if not found then
    return jsonb_build_object('error', 'not_found');
  end if;
  select * into s from public.reservation_settings where branch_id = r.branch_id;
  select * into b from public.businesses where id = r.business_id;
  select * into br from public.branches where id = r.branch_id;
  return jsonb_build_object(
    'reservation', jsonb_build_object(
      'reservation_no', r.reservation_no, 'public_token', r.public_token, 'status', r.status,
      'reserved_at', r.reserved_at, 'duration_min', r.duration_min, 'guests', r.guests,
      'customer_name', r.customer_name, 'note', r.note, 'table_name', r.table_name,
      'reject_reason', r.reject_reason, 'cancel_reason', r.cancel_reason, 'created_at', r.created_at),
    'business', jsonb_build_object('id', b.id, 'slug', b.slug, 'name_en', b.name_en, 'name_bn', b.name_bn,
                                   'logo_url', b.logo_url, 'brand_color', b.brand_color, 'menu_theme', b.menu_theme,
                                   'phone', b.phone, 'timezone', b.timezone),
    'branch', jsonb_build_object('id', br.id, 'slug', br.slug, 'name_en', br.name_en, 'name_bn', br.name_bn,
                                 'address', br.address, 'area', br.area, 'phone', br.phone, 'map_url', br.map_url),
    'can_cancel', r.status in ('requested', 'confirmed')
                  and now() <= r.reserved_at - make_interval(mins => s.customer_cancel_until_min));
end;
$$;

create or replace function public.create_reservation(
  p_branch_id uuid,
  p_reserved_at timestamptz,
  p_guests int,
  p_name text,
  p_phone text,
  p_note text default null,
  p_language text default 'bn',
  p_customer_token text default null,
  p_client_request_id uuid default null,
  p_email text default null
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  br public.branches%rowtype;
  s public.reservation_settings%rowtype;
  v_tz text;
  v_name text := nullif(left(btrim(coalesce(p_name, '')), 120), '');
  v_phone text := public.normalize_bd_phone(p_phone);
  v_email text := nullif(left(btrim(coalesce(p_email, '')), 160), '');
  v_existing public.reservations%rowtype;
  v_cust uuid;
  v_no bigint;
  v_status text;
  v_table uuid;
  v_id uuid;
  v_local timestamp;
  v_open int;
begin
  select * into br from public.branches where id = p_branch_id;
  select * into s from public.reservation_settings where branch_id = p_branch_id;
  if not found or not br.is_active or not s.is_enabled then
    return jsonb_build_object('ok', false, 'error', 'disabled');
  end if;
  if p_client_request_id is not null then
    select * into v_existing from public.reservations where branch_id = p_branch_id and client_request_id = p_client_request_id;
    if found then
      return jsonb_build_object('ok', true, 'duplicate', true) || public._reservation_public(v_existing.id);
    end if;
  end if;
  select timezone into v_tz from public.businesses where id = br.business_id;

  if v_name is null then return jsonb_build_object('ok', false, 'error', 'name_required'); end if;
  if v_phone is null then return jsonb_build_object('ok', false, 'error', 'phone_invalid'); end if;
  if v_email is not null and v_email !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then v_email := null; end if;
  if p_guests is null or p_guests < s.min_guests or p_guests > s.max_guests then
    return jsonb_build_object('ok', false, 'error', 'guests_invalid');
  end if;
  if p_reserved_at is null or p_reserved_at < now() + make_interval(mins => s.min_notice_min) then
    return jsonb_build_object('ok', false, 'error', 'too_soon');
  end if;
  if p_reserved_at > now() + make_interval(days => s.max_days_ahead) then
    return jsonb_build_object('ok', false, 'error', 'too_far');
  end if;
  v_local := p_reserved_at at time zone v_tz;
  if (extract(hour from v_local)::int * 60 + extract(minute from v_local)::int) % s.step_minutes <> 0
     or extract(second from v_local) <> 0 then
    return jsonb_build_object('ok', false, 'error', 'time_invalid');
  end if;
  if not coalesce((public.branch_status(p_branch_id, p_reserved_at) ->> 'is_open')::boolean, false) then
    return jsonb_build_object('ok', false, 'error', 'closed_then');
  end if;

  perform pg_advisory_xact_lock(hashtext('reservation:' || p_branch_id::text));
  select count(*) into v_open from public.reservations r
   where r.business_id = br.business_id and r.customer_phone = v_phone
     and r.status in ('requested', 'confirmed') and r.reserved_at > now();
  if v_open >= s.max_open_per_phone then
    return jsonb_build_object('ok', false, 'error', 'too_many_open');
  end if;
  if not public._reservation_room(p_branch_id, p_reserved_at, s.slot_minutes, p_guests, null) then
    return jsonb_build_object('ok', false, 'error', 'unavailable');
  end if;

  v_cust := public._customer_from_token(br.business_id, p_customer_token);
  if v_cust is null then
    v_cust := public._upsert_customer(br.business_id, v_phone, v_name, p_language);
  end if;
  insert into public.reservation_counters (branch_id, last_no) values (p_branch_id, 1)
  on conflict (branch_id) do update set last_no = public.reservation_counters.last_no + 1
  returning last_no into v_no;

  v_status := case when s.auto_confirm then 'confirmed' else 'requested' end;
  if s.auto_confirm then
    v_table := public._reservation_pick_table(p_branch_id, p_reserved_at, s.slot_minutes, p_guests, null);
  end if;
  insert into public.reservations (
    business_id, branch_id, reservation_no, status, reserved_at, duration_min, guests,
    customer_id, customer_name, customer_phone, customer_email, language, note,
    table_id, table_name, source, confirmed_at, client_request_id)
  values (
    br.business_id, p_branch_id, v_no, v_status, p_reserved_at, s.slot_minutes, p_guests,
    v_cust, v_name, v_phone, v_email, case when p_language = 'en' then 'en' else 'bn' end,
    nullif(left(btrim(coalesce(p_note, '')), 300), ''),
    v_table, (select name from public.restaurant_tables where id = v_table), 'customer',
    case when s.auto_confirm then now() end, p_client_request_id)
  returning id into v_id;
  return jsonb_build_object('ok', true, 'duplicate', false) || public._reservation_public(v_id);
end;
$$;

create or replace function public.get_reservation_tracking(p_token text)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_id uuid;
begin
  select id into v_id from public.reservations where public_token = btrim(coalesce(p_token, ''));
  if v_id is null then
    return jsonb_build_object('error', 'not_found');
  end if;
  return public._reservation_public(v_id);
end;
$$;

create or replace function public.cancel_reservation_customer(p_token text, p_reason text default null)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  r public.reservations%rowtype;
  s public.reservation_settings%rowtype;
begin
  select * into r from public.reservations where public_token = btrim(coalesce(p_token, '')) for update;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  select * into s from public.reservation_settings where branch_id = r.branch_id;
  if r.status not in ('requested', 'confirmed') then
    return jsonb_build_object('ok', false, 'error', 'closed');
  end if;
  if now() > r.reserved_at - make_interval(mins => s.customer_cancel_until_min) then
    return jsonb_build_object('ok', false, 'error', 'too_late');
  end if;
  update public.reservations
     set status = 'cancelled', cancelled_by = 'customer',
         cancel_reason = coalesce(nullif(left(btrim(coalesce(p_reason, '')), 200), ''), 'Cancelled by the guest')
   where id = r.id;
  return jsonb_build_object('ok', true);
end;
$$;

create or replace function public.list_customer_reservations(p_business_id uuid, p_token text)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_cust uuid := public._customer_from_token(p_business_id, p_token);
begin
  if v_cust is null then
    return jsonb_build_object('error', 'not_signed_in');
  end if;
  return jsonb_build_object('reservations', coalesce((
    select jsonb_agg(jsonb_build_object(
             'reservation_no', r.reservation_no, 'public_token', r.public_token, 'status', r.status,
             'reserved_at', r.reserved_at, 'guests', r.guests,
             'branch_name_en', br.name_en, 'branch_name_bn', br.name_bn) order by r.reserved_at desc)
      from (select * from public.reservations r2 where r2.customer_id = v_cust order by r2.reserved_at desc limit 20) r
      join public.branches br on br.id = r.branch_id), '[]'::jsonb));
end;
$$;

-- ----------------------------------------------------------------------------
-- Reservations: staff
-- ----------------------------------------------------------------------------
create or replace function public.get_reservation_settings(p_branch_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_business uuid := public.business_of_branch(p_branch_id);
begin
  if auth.uid() is null or v_business is null or not public.is_business_member(v_business)
     or not public.can_access_branch(p_branch_id) then
    return jsonb_build_object('error', 'not_found');
  end if;
  return (select to_jsonb(s) - 'created_at' - 'updated_at' from public.reservation_settings s where s.branch_id = p_branch_id);
end;
$$;

create or replace function public.save_reservation_settings(p_branch_id uuid, p_data jsonb)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  v_business uuid := public.business_of_branch(p_branch_id);
  g public.reservation_settings%rowtype;
  r public.reservation_settings%rowtype;
begin
  if auth.uid() is null or v_business is null or not public.member_has_permission(v_business, 'operations.manage')
     or not public.can_access_branch(p_branch_id) then
    raise exception 'You do not have permission to change reservation settings';
  end if;
  select * into g from public.reservation_settings where branch_id = p_branch_id for update;
  if not found then
    insert into public.reservation_settings (branch_id) values (p_branch_id);
    select * into g from public.reservation_settings where branch_id = p_branch_id for update;
  end if;
  r := jsonb_populate_record(g, coalesce(p_data, '{}'::jsonb));
  begin
    update public.reservation_settings set
      is_enabled = r.is_enabled, auto_confirm = r.auto_confirm, slot_minutes = r.slot_minutes,
      step_minutes = r.step_minutes, min_guests = r.min_guests, max_guests = r.max_guests,
      min_notice_min = r.min_notice_min, max_days_ahead = r.max_days_ahead, max_parallel = r.max_parallel,
      grace_min = r.grace_min, hold_before_min = r.hold_before_min, reminder_min = r.reminder_min,
      customer_cancel_until_min = r.customer_cancel_until_min, max_open_per_phone = r.max_open_per_phone,
      notify_sms = r.notify_sms, note_en = nullif(btrim(coalesce(r.note_en, '')), ''),
      note_bn = nullif(btrim(coalesce(r.note_bn, '')), '')
     where branch_id = p_branch_id;
  exception when check_violation then
    raise exception 'Check the numbers: %', sqlerrm;
  end;
  perform public._log_activity(v_business, p_branch_id, 'reservation.settings', 'branch', p_branch_id,
    'Changed the reservation settings', '{}'::jsonb);
  return public.get_reservation_settings(p_branch_id);
end;
$$;

-- Loads a booking for a member who may work with tables (raises when it is not theirs).
create or replace function public._reservation_for_staff(p_id uuid, p_lock boolean default true)
returns public.reservations
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  r public.reservations%rowtype;
begin
  if p_lock then
    select * into r from public.reservations where id = p_id for update;
  else
    select * into r from public.reservations where id = p_id;
  end if;
  if not found or auth.uid() is null or not public.member_has_permission(r.business_id, 'tables.operate')
     or not public.can_access_branch(r.branch_id) then
    raise exception 'Reservation not found';
  end if;
  return r;
end;
$$;

create or replace function public._reservation_staff_json(p_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  r public.reservations%rowtype;
  v_contact boolean;
begin
  select * into r from public.reservations where id = p_id;
  v_contact := auth.uid() is not null and public.member_has_permission(r.business_id, 'customers.contact');
  return jsonb_build_object(
    'id', r.id, 'branch_id', r.branch_id, 'reservation_no', r.reservation_no, 'status', r.status,
    'reserved_at', r.reserved_at, 'duration_min', r.duration_min, 'guests', r.guests,
    'customer_id', r.customer_id, 'customer_name', r.customer_name,
    'customer_phone', case when v_contact then r.customer_phone end,
    'customer_email', case when v_contact then r.customer_email end,
    'note', r.note, 'table_id', r.table_id, 'table_name', r.table_name, 'session_id', r.session_id,
    'source', r.source, 'reject_reason', r.reject_reason, 'cancel_reason', r.cancel_reason,
    'cancelled_by', r.cancelled_by, 'confirmed_at', r.confirmed_at, 'seated_at', r.seated_at,
    'completed_at', r.completed_at, 'created_at', r.created_at);
end;
$$;

-- p_date: the bookings of that day. Without it: from today onwards.
create or replace function public.list_reservations(p_branch_id uuid, p_date date default null, p_status text default null)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_business uuid := public.business_of_branch(p_branch_id);
  v_tz text;
  v_from timestamptz;
  v_to timestamptz;
begin
  if auth.uid() is null or v_business is null or not public.is_business_member(v_business)
     or not public.can_access_branch(p_branch_id) then
    raise exception 'Branch not found';
  end if;
  select timezone into v_tz from public.businesses where id = v_business;
  if p_date is null then
    v_from := date_trunc('day', now() at time zone v_tz) at time zone v_tz;
    v_to := v_from + interval '60 days';
  else
    v_from := p_date::timestamp at time zone v_tz;
    v_to := (p_date + 1)::timestamp at time zone v_tz;
  end if;
  return jsonb_build_object(
    'pending', (select count(*) from public.reservations r
                 where r.branch_id = p_branch_id and r.status = 'requested' and r.reserved_at > now() - interval '1 day'),
    'reservations', coalesce((
      select jsonb_agg(public._reservation_staff_json(r.id) order by r.reserved_at, r.reservation_no)
        from public.reservations r
       where r.branch_id = p_branch_id and r.reserved_at >= v_from and r.reserved_at < v_to
         and (p_status is null or r.status = p_status)), '[]'::jsonb));
end;
$$;

create or replace function public.create_staff_reservation(
  p_branch_id uuid,
  p_reserved_at timestamptz,
  p_guests int,
  p_name text,
  p_phone text default null,
  p_note text default null,
  p_table_id uuid default null,
  p_client_request_id uuid default null
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  v_business uuid := public.business_of_branch(p_branch_id);
  s public.reservation_settings%rowtype;
  v_name text := nullif(left(btrim(coalesce(p_name, '')), 120), '');
  v_phone text := public.normalize_bd_phone(p_phone);
  v_existing public.reservations%rowtype;
  v_table public.restaurant_tables%rowtype;
  v_no bigint;
  v_id uuid;
  v_room boolean;
begin
  if auth.uid() is null or v_business is null or not public.member_has_permission(v_business, 'tables.operate')
     or not public.can_access_branch(p_branch_id) then
    raise exception 'You do not have permission to take reservations';
  end if;
  if p_client_request_id is not null then
    select * into v_existing from public.reservations where branch_id = p_branch_id and client_request_id = p_client_request_id;
    if found then
      return jsonb_build_object('ok', true, 'duplicate', true, 'reservation', public._reservation_staff_json(v_existing.id));
    end if;
  end if;
  select * into s from public.reservation_settings where branch_id = p_branch_id;
  if v_name is null then raise exception 'Enter the guest name'; end if;
  if p_phone is not null and btrim(p_phone) <> '' and v_phone is null then raise exception 'Enter a valid mobile number'; end if;
  if p_guests is null or p_guests < 1 or p_guests > 200 then raise exception 'Guests must be from 1 to 200'; end if;
  if p_reserved_at is null or p_reserved_at < now() - interval '1 hour' then raise exception 'Choose a time that has not passed'; end if;
  if p_table_id is not null then
    select * into v_table from public.restaurant_tables where id = p_table_id and branch_id = p_branch_id and is_active;
    if not found then raise exception 'Table not found'; end if;
    if exists (select 1 from public.reservations r
                where r.table_id = v_table.id and r.status in ('requested', 'confirmed', 'seated')
                  and public._reservation_range(r.reserved_at, r.duration_min) && public._reservation_range(p_reserved_at, s.slot_minutes)) then
      raise exception 'That table is booked at this time';
    end if;
  end if;

  perform pg_advisory_xact_lock(hashtext('reservation:' || p_branch_id::text));
  v_room := public._reservation_room(p_branch_id, p_reserved_at, s.slot_minutes, p_guests, null);
  if p_table_id is null then
    select * into v_table from public.restaurant_tables
     where id = public._reservation_pick_table(p_branch_id, p_reserved_at, s.slot_minutes, p_guests, null);
  end if;
  insert into public.reservation_counters (branch_id, last_no) values (p_branch_id, 1)
  on conflict (branch_id) do update set last_no = public.reservation_counters.last_no + 1
  returning last_no into v_no;
  insert into public.reservations (
    business_id, branch_id, reservation_no, status, reserved_at, duration_min, guests,
    customer_id, customer_name, customer_phone, note, table_id, table_name, source,
    confirmed_at, confirmed_by, created_by, client_request_id)
  values (
    v_business, p_branch_id, v_no, 'confirmed', p_reserved_at, s.slot_minutes, p_guests,
    case when v_phone is null then null else public._upsert_customer(v_business, v_phone, v_name, 'bn') end,
    v_name, v_phone, nullif(left(btrim(coalesce(p_note, '')), 300), ''),
    v_table.id, v_table.name, 'staff', now(), auth.uid(), auth.uid(), p_client_request_id)
  returning id into v_id;
  perform public._log_activity(v_business, p_branch_id, 'reservation.created', 'reservation', v_id,
    'Booked a table for ' || p_guests || ' guests', '{}'::jsonb);
  return jsonb_build_object('ok', true, 'duplicate', false, 'warning', case when not v_room then 'full' end,
                            'reservation', public._reservation_staff_json(v_id));
end;
$$;

create or replace function public.confirm_reservation(p_id uuid, p_table_id uuid default null)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  r public.reservations%rowtype := public._reservation_for_staff(p_id, true);
  v_table public.restaurant_tables%rowtype;
begin
  if r.status <> 'requested' then
    raise exception 'This reservation is already %', r.status;
  end if;
  if p_table_id is not null then
    select * into v_table from public.restaurant_tables where id = p_table_id and branch_id = r.branch_id and is_active;
    if not found then raise exception 'Table not found'; end if;
    if exists (select 1 from public.reservations x
                where x.table_id = v_table.id and x.id <> r.id and x.status in ('requested', 'confirmed', 'seated')
                  and public._reservation_range(x.reserved_at, x.duration_min) && public._reservation_range(r.reserved_at, r.duration_min)) then
      raise exception 'That table is booked at this time';
    end if;
  elsif r.table_id is null then
    select * into v_table from public.restaurant_tables
     where id = public._reservation_pick_table(r.branch_id, r.reserved_at, r.duration_min, r.guests, r.id);
  end if;
  update public.reservations
     set status = 'confirmed', confirmed_at = now(), confirmed_by = auth.uid(),
         table_id = coalesce(v_table.id, table_id), table_name = coalesce(v_table.name, table_name)
   where id = r.id;
  perform public._log_activity(r.business_id, r.branch_id, 'reservation.confirmed', 'reservation', r.id,
    'Confirmed reservation #' || r.reservation_no, '{}'::jsonb);
  return public._reservation_staff_json(r.id);
end;
$$;

create or replace function public.reject_reservation(p_id uuid, p_reason text default null)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  r public.reservations%rowtype := public._reservation_for_staff(p_id, true);
begin
  if r.status <> 'requested' then
    raise exception 'This reservation is already %', r.status;
  end if;
  update public.reservations
     set status = 'rejected', reject_reason = nullif(left(btrim(coalesce(p_reason, '')), 200), ''),
         table_id = null, table_name = null
   where id = r.id;
  perform public._log_activity(r.business_id, r.branch_id, 'reservation.rejected', 'reservation', r.id,
    'Declined reservation #' || r.reservation_no, '{}'::jsonb);
  return public._reservation_staff_json(r.id);
end;
$$;

create or replace function public.cancel_reservation_staff(p_id uuid, p_reason text default null)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  r public.reservations%rowtype := public._reservation_for_staff(p_id, true);
begin
  if r.status not in ('requested', 'confirmed') then
    raise exception 'This reservation is already %', replace(r.status, '_', ' ');
  end if;
  update public.reservations
     set status = 'cancelled', cancelled_by = 'staff', table_id = null, table_name = null,
         cancel_reason = coalesce(nullif(left(btrim(coalesce(p_reason, '')), 200), ''), 'Cancelled by the restaurant')
   where id = r.id;
  perform public._log_activity(r.business_id, r.branch_id, 'reservation.cancelled', 'reservation', r.id,
    'Cancelled reservation #' || r.reservation_no, '{}'::jsonb);
  return public._reservation_staff_json(r.id);
end;
$$;

create or replace function public.assign_reservation_table(p_id uuid, p_table_id uuid)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  r public.reservations%rowtype := public._reservation_for_staff(p_id, true);
  v_table public.restaurant_tables%rowtype;
begin
  if r.status not in ('requested', 'confirmed') then
    raise exception 'This reservation is already %', replace(r.status, '_', ' ');
  end if;
  if p_table_id is null then
    update public.reservations set table_id = null, table_name = null where id = r.id;
    return public._reservation_staff_json(r.id);
  end if;
  select * into v_table from public.restaurant_tables where id = p_table_id and branch_id = r.branch_id and is_active;
  if not found then raise exception 'Table not found'; end if;
  if exists (select 1 from public.reservations x
              where x.table_id = v_table.id and x.id <> r.id and x.status in ('requested', 'confirmed', 'seated')
                and public._reservation_range(x.reserved_at, x.duration_min) && public._reservation_range(r.reserved_at, r.duration_min)) then
    raise exception 'That table is booked at this time';
  end if;
  update public.reservations set table_id = v_table.id, table_name = v_table.name where id = r.id;
  return public._reservation_staff_json(r.id);
end;
$$;

create or replace function public.mark_reservation_no_show(p_id uuid)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  r public.reservations%rowtype := public._reservation_for_staff(p_id, true);
begin
  if r.status <> 'confirmed' then
    raise exception 'Only a confirmed reservation can be marked as a no show';
  end if;
  if r.reserved_at > now() then
    raise exception 'The booking time has not come yet';
  end if;
  update public.reservations set status = 'no_show', table_id = null, table_name = null where id = r.id;
  perform public._log_activity(r.business_id, r.branch_id, 'reservation.no_show', 'reservation', r.id,
    'Marked reservation #' || r.reservation_no || ' as a no show', '{}'::jsonb);
  return public._reservation_staff_json(r.id);
end;
$$;

-- The guests arrived: open the table and link the booking to the sitting.
create or replace function public.seat_reservation(p_id uuid, p_table_id uuid default null)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  r public.reservations%rowtype := public._reservation_for_staff(p_id, true);
  v_table public.restaurant_tables%rowtype;
  v_session uuid;
begin
  if r.status <> 'confirmed' then
    raise exception 'Only a confirmed reservation can be seated';
  end if;
  select * into v_table from public.restaurant_tables
   where id = coalesce(p_table_id, r.table_id) and branch_id = r.branch_id and is_active;
  if not found then
    raise exception 'Choose a table for these guests';
  end if;
  perform public.open_table_session(v_table.id, r.guests, null);
  select st.session_id into v_session
    from public.table_session_tables st where st.table_id = v_table.id and st.is_open limit 1;
  update public.reservations
     set status = 'seated', seated_at = now(), session_id = v_session, table_id = v_table.id, table_name = v_table.name
   where id = r.id;
  perform public._log_activity(r.business_id, r.branch_id, 'reservation.seated', 'reservation', r.id,
    'Seated reservation #' || r.reservation_no || ' at table ' || v_table.name, '{}'::jsonb);
  return public._reservation_staff_json(r.id);
end;
$$;

-- The table board also shows bookings: a table with one soon is marked reserved.
alter function public.get_table_board(uuid) rename to _get_table_board_p3;

create or replace function public.get_table_board(p_branch_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v jsonb := public._get_table_board_p3(p_branch_id);
  s public.reservation_settings%rowtype;
  v_tables jsonb;
begin
  if v ? 'error' then
    return v;
  end if;
  select * into s from public.reservation_settings where branch_id = p_branch_id;
  if not found or not s.is_enabled then
    return v || jsonb_build_object('reservations', '[]'::jsonb, 'reservation_rules', null);
  end if;
  select coalesce(jsonb_agg(
           t || jsonb_build_object(
             'reservation', (select jsonb_build_object(
                               'id', r.id, 'reservation_no', r.reservation_no, 'reserved_at', r.reserved_at,
                               'name', r.customer_name, 'guests', r.guests, 'status', r.status)
                               from public.reservations r
                              where r.table_id = (t ->> 'id')::uuid and r.status in ('requested', 'confirmed')
                                and r.reserved_at > now() - make_interval(mins => s.grace_min + 60)
                                and r.reserved_at < now() + interval '6 hours'
                              order by r.reserved_at limit 1)) order by ord), '[]'::jsonb)
    into v_tables
    from jsonb_array_elements(v -> 'tables') with ordinality as x(t, ord);
  return jsonb_set(v, '{tables}', v_tables) || jsonb_build_object(
    'reservation_rules', jsonb_build_object('hold_before_min', s.hold_before_min, 'grace_min', s.grace_min),
    'reservations', coalesce((
      select jsonb_agg(public._reservation_staff_json(r.id) order by r.reserved_at)
        from public.reservations r
       where r.branch_id = p_branch_id and r.status in ('requested', 'confirmed', 'seated')
         and r.reserved_at > now() - interval '6 hours' and r.reserved_at < now() + interval '1 day'), '[]'::jsonb));
end;
$$;

-- ----------------------------------------------------------------------------
-- Reports
-- ----------------------------------------------------------------------------

-- The branches of a business the caller may see, narrowed to one when asked.
create or replace function public._report_branches(p_business_id uuid, p_branch_id uuid)
returns uuid[]
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  if auth.uid() is null or not public.member_has_permission(p_business_id, 'reports.view') then
    raise exception 'You do not have permission to see reports';
  end if;
  return coalesce((select array_agg(b.id) from public.branches b
                    where b.business_id = p_business_id and public.can_access_branch(b.id)
                      and (p_branch_id is null or b.id = p_branch_id)), '{}'::uuid[]);
end;
$$;

create or replace function public._report_totals(p_branches uuid[], p_from timestamptz, p_to timestamptz)
returns jsonb
language sql
stable
security definer
set search_path = public
as $$
  select jsonb_build_object(
    'orders', count(*) filter (where o.status not in ('cancelled', 'rejected', 'pending_payment')),
    'sales', coalesce(sum(o.total) filter (where o.status not in ('cancelled', 'rejected', 'pending_payment')), 0),
    'subtotal', coalesce(sum(o.subtotal) filter (where o.status not in ('cancelled', 'rejected', 'pending_payment')), 0),
    'discounts', coalesce(sum(o.discount_total) filter (where o.status not in ('cancelled', 'rejected', 'pending_payment')), 0),
    'service_charge', coalesce(sum(o.service_charge) filter (where o.status not in ('cancelled', 'rejected', 'pending_payment')), 0),
    'tax', coalesce(sum(o.tax_total) filter (where o.status not in ('cancelled', 'rejected', 'pending_payment')), 0),
    'delivery', coalesce(sum(o.delivery_charge) filter (where o.status not in ('cancelled', 'rejected', 'pending_payment')), 0),
    'average_order', coalesce(round(avg(o.total) filter (where o.status not in ('cancelled', 'rejected', 'pending_payment')), 2), 0),
    'cancelled', count(*) filter (where o.status in ('cancelled', 'rejected')),
    'cancelled_value', coalesce(sum(o.total) filter (where o.status in ('cancelled', 'rejected')), 0),
    'refunded', coalesce(sum(o.amount_refunded) filter (where o.status not in ('cancelled', 'rejected', 'pending_payment')), 0))
    from public.orders o
   where o.branch_id = any (p_branches) and o.placed_at >= p_from and o.placed_at < p_to;
$$;

create or replace function public.get_report_overview(
  p_business_id uuid, p_branch_id uuid default null, p_from timestamptz default null, p_to timestamptz default null
)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_br uuid[] := public._report_branches(p_business_id, p_branch_id);
  v_tz text;
  v_to timestamptz := coalesce(p_to, now());
  v_from timestamptz := coalesce(p_from, v_to - interval '7 days');
  v_prev_from timestamptz;
begin
  select timezone into v_tz from public.businesses where id = p_business_id;
  if v_to - v_from > interval '400 days' then
    v_from := v_to - interval '400 days';
  end if;
  v_prev_from := v_from - (v_to - v_from);
  return jsonb_build_object(
    'from', v_from, 'to', v_to,
    'totals', public._report_totals(v_br, v_from, v_to),
    'previous', public._report_totals(v_br, v_prev_from, v_from),
    'by_type', coalesce((select jsonb_agg(jsonb_build_object('type', x.order_type, 'orders', x.n, 'sales', x.s) order by x.s desc)
                  from (select o.order_type, count(*) as n, sum(o.total) as s from public.orders o
                         where o.branch_id = any (v_br) and o.placed_at >= v_from and o.placed_at < v_to
                           and o.status not in ('cancelled', 'rejected', 'pending_payment') group by 1) x), '[]'::jsonb),
    'by_source', coalesce((select jsonb_agg(jsonb_build_object('source', x.source, 'orders', x.n, 'sales', x.s) order by x.s desc)
                  from (select o.source, count(*) as n, sum(o.total) as s from public.orders o
                         where o.branch_id = any (v_br) and o.placed_at >= v_from and o.placed_at < v_to
                           and o.status not in ('cancelled', 'rejected', 'pending_payment') group by 1) x), '[]'::jsonb),
    'by_day', coalesce((select jsonb_agg(jsonb_build_object('date', d.day, 'orders', coalesce(x.n, 0), 'sales', coalesce(x.s, 0)) order by d.day)
                  from generate_series((v_from at time zone v_tz)::date::timestamp, ((v_to - interval '1 second') at time zone v_tz)::date::timestamp, interval '1 day') g(day_ts)
                  cross join lateral (select g.day_ts::date as day) d
                  left join (select (o.placed_at at time zone v_tz)::date as day, count(*) as n, sum(o.total) as s
                               from public.orders o
                              where o.branch_id = any (v_br) and o.placed_at >= v_from and o.placed_at < v_to
                                and o.status not in ('cancelled', 'rejected', 'pending_payment') group by 1) x on x.day = d.day), '[]'::jsonb),
    'by_hour', coalesce((select jsonb_agg(jsonb_build_object('hour', h.hr, 'orders', coalesce(x.n, 0), 'sales', coalesce(x.s, 0)) order by h.hr)
                  from generate_series(0, 23) h(hr)
                  left join (select extract(hour from (o.placed_at at time zone v_tz))::int as hr, count(*) as n, sum(o.total) as s
                               from public.orders o
                              where o.branch_id = any (v_br) and o.placed_at >= v_from and o.placed_at < v_to
                                and o.status not in ('cancelled', 'rejected', 'pending_payment') group by 1) x on x.hr = h.hr), '[]'::jsonb),
    'by_weekday', coalesce((select jsonb_agg(jsonb_build_object('weekday', w.wd, 'orders', coalesce(x.n, 0), 'sales', coalesce(x.s, 0)) order by w.wd)
                  from generate_series(1, 7) w(wd)
                  left join (select extract(isodow from (o.placed_at at time zone v_tz))::int as wd, count(*) as n, sum(o.total) as s
                               from public.orders o
                              where o.branch_id = any (v_br) and o.placed_at >= v_from and o.placed_at < v_to
                                and o.status not in ('cancelled', 'rejected', 'pending_payment') group by 1) x on x.wd = w.wd), '[]'::jsonb),
    'discounts', (select jsonb_build_object(
                    'offers', coalesce(sum(o.promo_discount), 0), 'loyalty', coalesce(sum(o.loyalty_discount), 0),
                    'manual', coalesce(sum(o.manual_discount), 0),
                    'orders_with_discount', count(*) filter (where o.discount_total > 0))
                    from public.orders o
                   where o.branch_id = any (v_br) and o.placed_at >= v_from and o.placed_at < v_to
                     and o.status not in ('cancelled', 'rejected', 'pending_payment')),
    'top_offers', coalesce((select jsonb_agg(jsonb_build_object('name_en', x.name_en, 'name_bn', x.name_bn, 'code', x.code,
                                                                 'uses', x.n, 'amount', x.s) order by x.s desc)
                  from (select p.name_en, p.name_bn, p.code, count(*) as n, sum(r.amount) as s
                          from public.promotion_redemptions r
                          join public.promotions p on p.id = r.promotion_id
                          join public.orders o on o.id = r.order_id
                         where o.branch_id = any (v_br) and o.placed_at >= v_from and o.placed_at < v_to and r.voided_at is null
                         group by p.id, p.name_en, p.name_bn, p.code order by sum(r.amount) desc limit 10) x), '[]'::jsonb),
    'loyalty', (select jsonb_build_object(
                  'earned', coalesce(sum(t.points) filter (where t.kind in ('earn', 'birthday')), 0),
                  'redeemed', coalesce(-sum(t.points) filter (where t.kind = 'redeem'), 0))
                  from public.loyalty_transactions t
                 where t.business_id = p_business_id and t.created_at >= v_from and t.created_at < v_to));
end;
$$;

create or replace function public.get_report_items(
  p_business_id uuid, p_branch_id uuid default null, p_from timestamptz default null, p_to timestamptz default null,
  p_limit int default 15
)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_br uuid[] := public._report_branches(p_business_id, p_branch_id);
  v_to timestamptz := coalesce(p_to, now());
  v_from timestamptz := coalesce(p_from, v_to - interval '7 days');
  v_limit int := greatest(1, least(coalesce(p_limit, 15), 100));
begin
  return jsonb_build_object(
    'top_by_quantity', coalesce((select jsonb_agg(to_jsonb(x) order by x.quantity desc, x.revenue desc)
        from (select i.item_id, max(i.name_en) as name_en, max(i.name_bn) as name_bn,
                     sum(i.quantity)::int as quantity, sum(i.line_total) as revenue
                from public.order_items i join public.orders o on o.id = i.order_id
               where o.branch_id = any (v_br) and o.placed_at >= v_from and o.placed_at < v_to
                 and o.status not in ('cancelled', 'rejected', 'pending_payment') and not i.is_voided and i.item_id is not null
               group by i.item_id order by sum(i.quantity) desc, sum(i.line_total) desc limit v_limit) x), '[]'::jsonb),
    'top_by_revenue', coalesce((select jsonb_agg(to_jsonb(x) order by x.revenue desc)
        from (select i.item_id, max(i.name_en) as name_en, max(i.name_bn) as name_bn,
                     sum(i.quantity)::int as quantity, sum(i.line_total) as revenue
                from public.order_items i join public.orders o on o.id = i.order_id
               where o.branch_id = any (v_br) and o.placed_at >= v_from and o.placed_at < v_to
                 and o.status not in ('cancelled', 'rejected', 'pending_payment') and not i.is_voided and i.item_id is not null
               group by i.item_id order by sum(i.line_total) desc limit v_limit) x), '[]'::jsonb),
    'by_category', coalesce((select jsonb_agg(to_jsonb(x) order by x.revenue desc)
        from (select c.id as category_id, max(c.name_en) as name_en, max(c.name_bn) as name_bn,
                     sum(i.quantity)::int as quantity, sum(i.line_total) as revenue
                from public.order_items i join public.orders o on o.id = i.order_id
                join public.menu_items mi on mi.id = i.item_id
                join public.menu_categories c on c.id = mi.category_id
               where o.branch_id = any (v_br) and o.placed_at >= v_from and o.placed_at < v_to
                 and o.status not in ('cancelled', 'rejected', 'pending_payment') and not i.is_voided
               group by c.id) x), '[]'::jsonb),
    'combos', coalesce((select jsonb_agg(to_jsonb(x) order by x.sold desc)
        from (select y.combo_id, max(y.name_en) as name_en, max(y.name_bn) as name_bn,
                     sum(y.q)::int as sold, sum(y.rev) as revenue
                from (select i.combo ->> 'combo_id' as combo_id, i.combo ->> 'name_en' as name_en, i.combo ->> 'name_bn' as name_bn,
                             max((i.combo ->> 'quantity')::int) as q, sum(i.line_total) as rev
                        from public.order_items i join public.orders o on o.id = i.order_id
                       where o.branch_id = any (v_br) and o.placed_at >= v_from and o.placed_at < v_to
                         and o.status not in ('cancelled', 'rejected', 'pending_payment') and not i.is_voided and i.combo is not null
                       group by i.order_id, i.combo ->> 'combo_id', i.combo ->> 'instance', i.combo ->> 'name_en', i.combo ->> 'name_bn') y
               group by y.combo_id) x), '[]'::jsonb),
    -- Dishes on the menu that sold least (including none at all)
    'slow_movers', coalesce((select jsonb_agg(to_jsonb(x) order by x.quantity, x.name_en)
        from (select mi.id as item_id, mi.name_en, mi.name_bn,
                     coalesce((select sum(i.quantity) from public.order_items i join public.orders o on o.id = i.order_id
                                where i.item_id = mi.id and not i.is_voided and o.branch_id = any (v_br)
                                  and o.placed_at >= v_from and o.placed_at < v_to
                                  and o.status not in ('cancelled', 'rejected', 'pending_payment')), 0)::int as quantity
                from public.menu_items mi
               where mi.business_id = p_business_id and mi.is_active and mi.deleted_at is null
               order by 4, mi.name_en limit 10) x), '[]'::jsonb));
end;
$$;

create or replace function public.get_report_payments(
  p_business_id uuid, p_branch_id uuid default null, p_from timestamptz default null, p_to timestamptz default null
)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_br uuid[] := public._report_branches(p_business_id, p_branch_id);
  v_tz text;
  v_to timestamptz := coalesce(p_to, now());
  v_from timestamptz := coalesce(p_from, v_to - interval '7 days');
begin
  select timezone into v_tz from public.businesses where id = p_business_id;
  return jsonb_build_object(
    'by_method', coalesce((select jsonb_agg(jsonb_build_object(
                    'method', x.method, 'collected', x.collected, 'refunded', x.refunded, 'net', x.collected - x.refunded, 'count', x.n)
                    order by x.collected - x.refunded desc)
        from (select p.method,
                     coalesce(sum(p.amount) filter (where p.kind = 'payment'), 0) as collected,
                     coalesce(sum(p.amount) filter (where p.kind = 'refund'), 0) as refunded,
                     count(*) filter (where p.kind = 'payment') as n
                from public.payments p
               where p.business_id = p_business_id and p.branch_id = any (v_br) and p.status = 'succeeded'
                 and p.created_at >= v_from and p.created_at < v_to
               group by p.method) x), '[]'::jsonb),
    'totals', (select jsonb_build_object(
                 'collected', coalesce(sum(p.amount) filter (where p.kind = 'payment'), 0),
                 'refunded', coalesce(sum(p.amount) filter (where p.kind = 'refund'), 0),
                 'net', coalesce(sum(case when p.kind = 'payment' then p.amount else -p.amount end), 0))
                 from public.payments p
                where p.business_id = p_business_id and p.branch_id = any (v_br) and p.status = 'succeeded'
                  and p.created_at >= v_from and p.created_at < v_to),
    'by_day', coalesce((select jsonb_agg(jsonb_build_object('date', x.day, 'net', x.net) order by x.day)
        from (select (p.created_at at time zone v_tz)::date as day,
                     sum(case when p.kind = 'payment' then p.amount else -p.amount end) as net
                from public.payments p
               where p.business_id = p_business_id and p.branch_id = any (v_br) and p.status = 'succeeded'
                 and p.created_at >= v_from and p.created_at < v_to
               group by 1) x), '[]'::jsonb),
    -- Orders of the period that still have money to collect
    'outstanding', (select jsonb_build_object('orders', count(*), 'amount', coalesce(sum(o.total - o.amount_paid + o.amount_refunded), 0))
                      from public.orders o
                     where o.branch_id = any (v_br) and o.placed_at >= v_from and o.placed_at < v_to
                       and o.status not in ('cancelled', 'rejected', 'pending_payment')
                       and o.total - o.amount_paid + o.amount_refunded > 0));
end;
$$;

create or replace function public.get_report_customers(
  p_business_id uuid, p_branch_id uuid default null, p_from timestamptz default null, p_to timestamptz default null
)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_br uuid[] := public._report_branches(p_business_id, p_branch_id);
  v_to timestamptz := coalesce(p_to, now());
  v_from timestamptz := coalesce(p_from, v_to - interval '30 days');
  v_active int;
  v_new int;
  v_anon int;
begin
  with period as (
    select o.customer_id, count(*) as n, sum(o.total) as spent
      from public.orders o
     where o.branch_id = any (v_br) and o.placed_at >= v_from and o.placed_at < v_to and o.customer_id is not null
       and o.status not in ('cancelled', 'rejected', 'pending_payment')
     group by o.customer_id
  )
  select count(*),
         count(*) filter (where not exists (
           select 1 from public.orders e where e.customer_id = period.customer_id and e.placed_at < v_from
              and e.status not in ('cancelled', 'rejected', 'pending_payment')))
    into v_active, v_new from period;
  select count(*) into v_anon from public.orders o
   where o.branch_id = any (v_br) and o.placed_at >= v_from and o.placed_at < v_to and o.customer_id is null
     and o.status not in ('cancelled', 'rejected', 'pending_payment');
  return jsonb_build_object(
    'active', v_active, 'new', v_new, 'returning', v_active - v_new,
    'repeat_rate', case when v_active = 0 then 0 else round((v_active - v_new) * 100.0 / v_active, 1) end,
    'orders_without_phone', v_anon,
    'signups', (select count(*) from public.customers c where c.business_id = p_business_id and c.created_at >= v_from and c.created_at < v_to),
    'verified_signups', (select count(*) from public.customers c where c.business_id = p_business_id
                            and c.verified_at >= v_from and c.verified_at < v_to),
    'top', coalesce((select jsonb_agg(to_jsonb(x) order by x.spent desc)
        from (select c.id, c.name, right(c.phone, 3) as phone_tail, count(*) as orders, sum(o.total) as spent
                from public.orders o join public.customers c on c.id = o.customer_id
               where o.branch_id = any (v_br) and o.placed_at >= v_from and o.placed_at < v_to
                 and o.status not in ('cancelled', 'rejected', 'pending_payment')
               group by c.id order by sum(o.total) desc limit 10) x), '[]'::jsonb));
end;
$$;

-- What to prepare: average sales per dish by weekday over the last weeks, the trend and
-- the busiest hours. A plain average, not a forecast model.
create or replace function public.get_item_demand(p_business_id uuid, p_branch_id uuid default null, p_days int default 28)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_br uuid[] := public._report_branches(p_business_id, p_branch_id);
  v_tz text;
  v_days int := greatest(7, least(coalesce(p_days, 28), 120));
  v_to timestamptz := now();
  v_from timestamptz;
  v_today date;
begin
  select timezone into v_tz from public.businesses where id = p_business_id;
  v_today := (v_to at time zone v_tz)::date;
  v_from := (v_today - (v_days - 1))::timestamp at time zone v_tz;
  return jsonb_build_object(
    'days', v_days,
    'items', coalesce((select jsonb_agg(to_jsonb(x) order by x.total desc)
      from (
        select s.item_id, s.name_en, s.name_bn, s.total::int as total,
               round(s.total::numeric / v_days, 2) as per_day,
               (select jsonb_agg(round(coalesce(w.q, 0)::numeric / greatest(
                         (select count(*) from generate_series((v_today - (v_days - 1))::timestamp, v_today::timestamp, interval '1 day') g(d)
                           where extract(isodow from g.d)::int = n.wd), 1), 1) order by n.wd)
                  from generate_series(1, 7) n(wd)
                  left join (select extract(isodow from (o.placed_at at time zone v_tz))::int as wd, sum(i.quantity) as q
                               from public.order_items i join public.orders o on o.id = i.order_id
                              where i.item_id = s.item_id and not i.is_voided and o.branch_id = any (v_br)
                                and o.placed_at >= v_from and o.status not in ('cancelled', 'rejected', 'pending_payment')
                              group by 1) w on w.wd = n.wd) as weekday_avg,
               s.last7::int as last7, s.prev7::int as prev7
          from (select i.item_id, max(i.name_en) as name_en, max(i.name_bn) as name_bn, sum(i.quantity) as total,
                       coalesce(sum(i.quantity) filter (where o.placed_at >= v_to - interval '7 days'), 0) as last7,
                       coalesce(sum(i.quantity) filter (where o.placed_at < v_to - interval '7 days'
                                                          and o.placed_at >= v_to - interval '14 days'), 0) as prev7
                  from public.order_items i join public.orders o on o.id = i.order_id
                 where not i.is_voided and i.item_id is not null and o.branch_id = any (v_br)
                   and o.placed_at >= v_from and o.status not in ('cancelled', 'rejected', 'pending_payment')
                 group by i.item_id order by sum(i.quantity) desc limit 20) s) x), '[]'::jsonb),
    'busiest_hours', coalesce((select jsonb_agg(jsonb_build_object('hour', h.hr, 'orders_per_day', round(coalesce(x.n, 0)::numeric / v_days, 2)) order by h.hr)
        from generate_series(0, 23) h(hr)
        left join (select extract(hour from (o.placed_at at time zone v_tz))::int as hr, count(*) as n
                     from public.orders o
                    where o.branch_id = any (v_br) and o.placed_at >= v_from
                      and o.status not in ('cancelled', 'rejected', 'pending_payment') group by 1) x on x.hr = h.hr), '[]'::jsonb));
end;
$$;

create or replace function public.get_branch_comparison(
  p_business_id uuid, p_from timestamptz default null, p_to timestamptz default null
)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_br uuid[] := public._report_branches(p_business_id, null);
  v_to timestamptz := coalesce(p_to, now());
  v_from timestamptz := coalesce(p_from, v_to - interval '30 days');
begin
  return jsonb_build_object('from', v_from, 'to', v_to, 'branches', coalesce((
    select jsonb_agg(to_jsonb(x) order by x.sales desc)
      from (
        select b.id as branch_id, b.name_en, b.name_bn,
               count(o.id) filter (where o.status not in ('cancelled', 'rejected', 'pending_payment')) as orders,
               coalesce(sum(o.total) filter (where o.status not in ('cancelled', 'rejected', 'pending_payment')), 0) as sales,
               coalesce(round(avg(o.total) filter (where o.status not in ('cancelled', 'rejected', 'pending_payment')), 2), 0) as average_order,
               coalesce(sum(o.discount_total) filter (where o.status not in ('cancelled', 'rejected', 'pending_payment')), 0) as discounts,
               count(o.id) filter (where o.status in ('cancelled', 'rejected')) as cancelled,
               case when count(o.id) filter (where o.status <> 'pending_payment') = 0 then 0
                    else round(count(o.id) filter (where o.status in ('cancelled', 'rejected')) * 100.0
                               / count(o.id) filter (where o.status <> 'pending_payment'), 1) end as cancel_rate,
               round(avg(extract(epoch from (o.ready_at - o.confirmed_at)) / 60.0)
                       filter (where o.ready_at is not null and o.confirmed_at is not null
                                 and o.status not in ('cancelled', 'rejected')), 1) as avg_prep_min,
               (select round(avg(f.rating), 2) from public.feedback f where f.branch_id = b.id and f.kind = 'review'
                   and f.status <> 'hidden' and f.created_at >= v_from and f.created_at < v_to) as rating,
               (select count(*) from public.feedback f where f.branch_id = b.id and f.kind = 'review'
                   and f.status <> 'hidden' and f.created_at >= v_from and f.created_at < v_to) as reviews
          from public.branches b
          left join public.orders o on o.branch_id = b.id and o.placed_at >= v_from and o.placed_at < v_to
         where b.id = any (v_br)
         group by b.id, b.name_en, b.name_bn) x), '[]'::jsonb));
end;
$$;

create or replace function public.get_sales_trend(p_business_id uuid, p_branch_id uuid default null, p_days int default 7)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_br uuid[] := public._report_branches(p_business_id, p_branch_id);
  v_tz text;
  v_days int := greatest(2, least(coalesce(p_days, 7), 90));
  v_today date;
  v_from timestamptz;
  v_prev_sales numeric;
  v_sales numeric;
begin
  select timezone into v_tz from public.businesses where id = p_business_id;
  v_today := (now() at time zone v_tz)::date;
  v_from := (v_today - (v_days - 1))::timestamp at time zone v_tz;
  select coalesce(sum(o.total), 0) into v_sales from public.orders o
   where o.branch_id = any (v_br) and o.placed_at >= v_from and o.status not in ('cancelled', 'rejected', 'pending_payment');
  select coalesce(sum(o.total), 0) into v_prev_sales from public.orders o
   where o.branch_id = any (v_br) and o.placed_at >= (v_today - (2 * v_days - 1))::timestamp at time zone v_tz
     and o.placed_at < v_from and o.status not in ('cancelled', 'rejected', 'pending_payment');
  return jsonb_build_object(
    'days', coalesce((
      select jsonb_agg(jsonb_build_object('date', g.d::date, 'orders', coalesce(x.n, 0), 'sales', coalesce(x.s, 0)) order by g.d)
        from generate_series((v_today - (v_days - 1))::timestamp, v_today::timestamp, interval '1 day') g(d)
        left join (select (o.placed_at at time zone v_tz)::date as day, count(*) as n, sum(o.total) as s
                     from public.orders o
                    where o.branch_id = any (v_br) and o.placed_at >= v_from
                      and o.status not in ('cancelled', 'rejected', 'pending_payment') group by 1) x on x.day = g.d::date), '[]'::jsonb),
    'sales', v_sales, 'previous_sales', v_prev_sales);
end;
$$;

-- ----------------------------------------------------------------------------
-- A sign in code is not kept once its message has gone out (or been given up on)
-- ----------------------------------------------------------------------------
alter function public.complete_notification(uuid, boolean, text) rename to _complete_notification_p3;

create or replace function public.complete_notification(p_id uuid, p_ok boolean, p_error text default null)
returns void
language plpgsql
volatile
security definer
set search_path = public
as $$
begin
  perform public._complete_notification_p3(p_id, p_ok, p_error);
  update public.notification_outbox
     set payload = payload - 'code'
   where id = p_id and template = 'customer_code' and status in ('sent', 'failed');
end;
$$;

-- ----------------------------------------------------------------------------
-- Privileges
-- ----------------------------------------------------------------------------
do $$
declare
  r record;
begin
  -- Signed-in staff (the functions check the permission themselves)
  for r in
    select p.oid::regprocedure as sig
      from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public'
       and p.proname = any (array[
         'list_promotions','get_promotion','save_promotion','set_promotion_active','delete_promotion',
         'list_combos','save_combo','set_combo_active','delete_combo',
         'get_growth_settings','save_growth_settings','save_loyalty_tiers',
         'set_order_discount','adjust_loyalty_points',
         'list_customers','get_customer_profile','update_customer_note',
         'list_feedback','reply_feedback','set_feedback_status','get_feedback_summary',
         'quote_staff_order','create_staff_order','add_order_items','get_reorder_lines','get_table_board',
         'get_reservation_settings','save_reservation_settings','list_reservations','create_staff_reservation',
         'confirm_reservation','reject_reservation','cancel_reservation_staff','assign_reservation_table',
         'seat_reservation','mark_reservation_no_show',
         'get_report_overview','get_report_items','get_report_payments','get_report_customers',
         'get_item_demand','get_branch_comparison','get_sales_trend'])
  loop
    execute format('revoke all on function %s from public, anon', r.sig);
    execute format('grant execute on function %s to authenticated', r.sig);
  end loop;

  -- Customers: no staff sign in
  for r in
    select p.oid::regprocedure as sig
      from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public'
       and p.proname = any (array[
         'quote_order','place_order','get_combos','get_growth_options',
         'request_customer_code','verify_customer_code','customer_sign_out','get_customer_account',
         'update_customer_profile','save_customer_address','delete_customer_address','toggle_favourite',
         'list_customer_orders','get_customer_reorder','submit_review','submit_complaint','get_public_reviews',
         'get_reservation_info','get_reservation_slots','create_reservation','get_reservation_tracking',
         'cancel_reservation_customer','list_customer_reservations'])
  loop
    execute format('revoke all on function %s from public', r.sig);
    execute format('grant execute on function %s to anon, authenticated', r.sig);
  end loop;

  -- The notification service only
  for r in
    select p.oid::regprocedure as sig
      from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public' and p.proname = any (array['enqueue_reservation_reminders', 'complete_notification'])
  loop
    execute format('revoke all on function %s from public, anon, authenticated', r.sig);
    execute format('grant execute on function %s to service_role', r.sig);
  end loop;

  -- Internal, including the originals that the wrappers call
  for r in
    select p.oid::regprocedure as sig
      from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public'
       and p.proname = any (array[
         '_window_status','_customer_from_token','_loyalty_tier','_loyalty_post','_promo_lines','_promo_amount',
         '_prior_orders','_promo_status','_apply_offers','_compute_order','_compute_order_slots','_staff_quote',
         '_insert_order_lines','_record_redemptions','_promo_label','_customer_by_phone',
         '_orders_link_customer','_orders_reprice_discount','_orders_loyalty','_orders_loyalty_refund',
         '_order_view','_order_view_p3','_reorder_lines',
         '_promotion_json','_combo_json','_code_hash','_customer_json',
         '_complete_notification_p3','_upsert_customer','_reservation_range','_reservation_room','_reservation_pick_table',
         '_reservation_message','_reservations_notify','_reservations_session_closed','_reservation_public',
         '_reservation_for_staff','_reservation_staff_json','_get_table_board_p3',
         '_report_branches','_report_totals',
         'create_default_growth_settings','create_default_reservation_settings'])
  loop
    execute format('revoke all on function %s from public, anon, authenticated', r.sig);
  end loop;
end;
$$;
