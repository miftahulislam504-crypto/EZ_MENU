-- =============================================================================
-- EZ Menu - Phase 2: Operations, payments, notifications and privileges
--
--   Dashboard (authenticated)
--     set_order_status      every status change, validated, with reason and audit event
--     record_payment        cash, card terminal, mobile banking or other, taken by staff
--     record_refund         manager and owner only
--     edit_order_items      change a quantity or remove a line before the order is ready
--     get_order_view        one order with items, payments and timeline
--     get_order_stats       today's numbers for Home
--     save_gateway_credentials, get_gateway_status, disconnect_gateway
--
--   Service role only (called by the Edge Functions, never by a browser)
--     prepare_online_payment, confirm_gateway_payment, fail_gateway_payment
--     claim_notifications, complete_notification
--
-- A payment becomes "succeeded" for a gateway only inside confirm_gateway_payment,
-- which the Edge Function calls after it has asked the gateway itself whether the
-- transaction is valid. Nothing a customer sends can mark an order as paid.
-- =============================================================================

-- ----------------------------------------------------------------------------
-- Payment totals and status for one order (single source of truth)
-- ----------------------------------------------------------------------------
create or replace function public._refresh_order_payment(p_order_id uuid)
returns void
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  v_total    numeric;
  v_paid     numeric;
  v_refunded numeric;
  v_pending  boolean;
  v_failed   boolean;
  v_net      numeric;
  v_status   text;
begin
  select total into v_total from public.orders where id = p_order_id for update;
  if not found then
    return;
  end if;
  select coalesce(sum(amount) filter (where kind = 'payment' and status = 'succeeded'), 0),
         coalesce(sum(amount) filter (where kind = 'refund'  and status = 'succeeded'), 0),
         coalesce(bool_or(kind = 'payment' and status = 'pending'), false),
         coalesce(bool_or(kind = 'payment' and status = 'failed'), false)
    into v_paid, v_refunded, v_pending, v_failed
    from public.payments where order_id = p_order_id;
  v_net := v_paid - v_refunded;
  v_status := case
    when v_paid > 0 and v_refunded >= v_paid then 'refunded'
    when v_net >= v_total then 'paid'
    when v_net > 0 then 'partially_paid'
    when v_pending then 'pending'
    when v_failed then 'failed'
    else 'unpaid' end;
  update public.orders
     set amount_paid = v_paid, amount_refunded = v_refunded, payment_status = v_status
   where id = p_order_id;
end;
$$;

-- A served order that is fully paid is finished.
create or replace function public._complete_if_settled(p_order_id uuid, p_actor_kind text, p_actor_id uuid)
returns void
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  o public.orders%rowtype;
begin
  select * into o from public.orders where id = p_order_id for update;
  if found and o.status = 'served' and o.total - o.amount_paid + o.amount_refunded <= 0 then
    update public.orders set status = 'completed', completed_at = now() where id = o.id;
    perform public._add_order_event(o.id, o.business_id, 'status', 'served', 'completed', p_actor_kind, p_actor_id,
      'Completed: served and fully paid', '{}'::jsonb);
  end if;
end;
$$;

-- ----------------------------------------------------------------------------
-- Status changes
--   new -> confirmed | rejected | cancelled
--   confirmed -> preparing | cancelled
--   preparing -> ready | cancelled
--   ready -> served (dine-in, takeaway) | out_for_delivery (delivery) | cancelled
--   out_for_delivery -> served | cancelled
--   served -> completed (only when nothing is left to pay)
--   pending_payment -> cancelled (the gateway moves it to new or confirmed)
-- ----------------------------------------------------------------------------
create or replace function public.set_order_status(p_order_id uuid, p_to text, p_reason text default null)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  o public.orders%rowtype;
  v_from text;
  v_ok boolean;
  v_reason text := nullif(left(btrim(coalesce(p_reason, '')), 300), '');
begin
  select * into o from public.orders where id = p_order_id for update;
  if not found or auth.uid() is null or not public.can_operate_orders(o.business_id) then
    raise exception 'Order not found';
  end if;
  v_from := o.status;

  if p_to in ('cancelled', 'rejected') then
    if not public.can_cancel_orders(o.business_id) then
      raise exception 'You do not have permission to cancel orders';
    end if;
    if v_reason is null then
      raise exception 'Give a reason so the customer and your records show why';
    end if;
  end if;

  v_ok := case v_from
    when 'pending_payment'   then p_to = 'cancelled'
    when 'new'               then p_to in ('confirmed', 'rejected', 'cancelled')
    when 'confirmed'         then p_to in ('preparing', 'cancelled')
    when 'preparing'         then p_to in ('ready', 'cancelled')
    when 'ready'             then p_to = 'cancelled'
                                  or (p_to = 'served' and o.order_type <> 'delivery')
                                  or (p_to = 'out_for_delivery' and o.order_type = 'delivery')
    when 'out_for_delivery'  then p_to in ('served', 'cancelled')
    when 'served'            then p_to = 'completed'
    else false end;
  if not v_ok then
    raise exception 'An order that is % cannot move to %', replace(v_from, '_', ' '), replace(p_to, '_', ' ');
  end if;

  if p_to = 'completed' and o.total - o.amount_paid + o.amount_refunded > 0 then
    raise exception 'Collect the payment before completing the order';
  end if;

  update public.orders set
    status = p_to,
    confirmed_at  = case when p_to = 'confirmed' then now() else confirmed_at end,
    preparing_at  = case when p_to = 'preparing' then now() else preparing_at end,
    ready_at      = case when p_to = 'ready' then now() else ready_at end,
    dispatched_at = case when p_to = 'out_for_delivery' then now() else dispatched_at end,
    served_at     = case when p_to = 'served' then now() else served_at end,
    completed_at  = case when p_to = 'completed' then now() else completed_at end,
    cancelled_at  = case when p_to in ('cancelled', 'rejected') then now() else cancelled_at end,
    cancelled_by  = case when p_to in ('cancelled', 'rejected') then 'staff' else cancelled_by end,
    cancel_reason = case when p_to in ('cancelled', 'rejected') then v_reason else cancel_reason end,
    estimated_ready_at = case
      when p_to = 'confirmed' and scheduled_for is null
        then now() + (estimated_ready_at - placed_at)
      else estimated_ready_at end
  where id = o.id;

  perform public._add_order_event(o.id, o.business_id, 'status', v_from, p_to, 'staff', auth.uid(), v_reason, '{}'::jsonb);
  if p_to = 'served' then
    perform public._complete_if_settled(o.id, 'system', null);
  end if;
  return public._order_view(o.id, true);
end;
$$;

-- ----------------------------------------------------------------------------
-- Payments taken by staff
-- ----------------------------------------------------------------------------
create or replace function public.record_payment(
  p_order_id uuid,
  p_method text,
  p_amount numeric,
  p_reference text default null,
  p_tendered numeric default null,
  p_note text default null
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  o public.orders%rowtype;
  v_due numeric;
  v_amount numeric := round(coalesce(p_amount, 0), 2);
  v_ref text := nullif(left(btrim(coalesce(p_reference, '')), 120), '');
  v_tendered numeric;
  v_change numeric;
begin
  select * into o from public.orders where id = p_order_id for update;
  if not found or auth.uid() is null or not public.can_take_payments(o.business_id) then
    raise exception 'You do not have permission to take payments';
  end if;
  if p_method not in ('cash', 'card', 'mfs', 'other') then
    raise exception 'Choose how the customer paid';
  end if;
  if o.status in ('cancelled', 'rejected', 'completed') then
    raise exception 'This order is closed';
  end if;
  if o.status = 'pending_payment' then
    raise exception 'This order is waiting for the online payment';
  end if;
  v_due := o.total - o.amount_paid + o.amount_refunded;
  if v_amount <= 0 then
    raise exception 'Enter the amount received';
  end if;
  if v_amount > v_due then
    raise exception 'The amount is more than what is due';
  end if;
  if p_method in ('card', 'mfs') and v_ref is null then
    raise exception 'Enter the transaction reference from the slip or message';
  end if;

  if p_method = 'cash' then
    v_tendered := coalesce(p_tendered, v_amount);
    if v_tendered < v_amount then
      raise exception 'The cash handed over is less than the amount';
    end if;
    v_change := v_tendered - v_amount;
  end if;

  insert into public.payments (order_id, business_id, branch_id, kind, method, amount, status, reference,
                               tendered, change_given, note, received_by, completed_at)
  values (o.id, o.business_id, o.branch_id, 'payment', p_method, v_amount, 'succeeded', v_ref,
          v_tendered, v_change, nullif(left(btrim(coalesce(p_note, '')), 300), ''), auth.uid(), now());

  perform public._refresh_order_payment(o.id);
  perform public._add_order_event(o.id, o.business_id, 'payment', null, null, 'staff', auth.uid(),
    'Payment received', jsonb_build_object('method', p_method, 'amount', v_amount, 'reference', v_ref));
  perform public._complete_if_settled(o.id, 'system', null);
  return public._order_view(o.id, true);
end;
$$;

create or replace function public.record_refund(
  p_order_id uuid,
  p_amount numeric,
  p_method text,
  p_reason text,
  p_reference text default null
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  o public.orders%rowtype;
  v_amount numeric := round(coalesce(p_amount, 0), 2);
  v_reason text := nullif(left(btrim(coalesce(p_reason, '')), 300), '');
begin
  select * into o from public.orders where id = p_order_id for update;
  if not found or auth.uid() is null or not public.can_refund_orders(o.business_id) then
    raise exception 'You do not have permission to refund payments';
  end if;
  if p_method not in ('cash', 'card', 'mfs', 'online', 'other') then
    raise exception 'Choose how the money was returned';
  end if;
  if v_reason is null then
    raise exception 'Give a reason for the refund';
  end if;
  if v_amount <= 0 or v_amount > o.amount_paid - o.amount_refunded then
    raise exception 'The refund is more than what was paid';
  end if;

  insert into public.payments (order_id, business_id, branch_id, kind, method, amount, status, reference,
                               note, received_by, completed_at)
  values (o.id, o.business_id, o.branch_id, 'refund', p_method, v_amount, 'succeeded',
          nullif(left(btrim(coalesce(p_reference, '')), 120), ''), v_reason, auth.uid(), now());

  perform public._refresh_order_payment(o.id);
  perform public._add_order_event(o.id, o.business_id, 'refund', null, null, 'staff', auth.uid(), v_reason,
    jsonb_build_object('method', p_method, 'amount', v_amount));
  return public._order_view(o.id, true);
end;
$$;

-- ----------------------------------------------------------------------------
-- Correct an order before it is ready: change a quantity (0 removes the line)
--   p_changes: [{"line_id": uuid, "quantity": 2}]
-- ----------------------------------------------------------------------------
create or replace function public.edit_order_items(p_order_id uuid, p_changes jsonb, p_reason text)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  o public.orders%rowtype;
  ch record;
  li public.order_items%rowtype;
  v_qty int;
  v_reason text := nullif(left(btrim(coalesce(p_reason, '')), 300), '');
  v_sub numeric;
  v_orig numeric;
  v_left int;
  v_tot record;
  v_log jsonb := '[]'::jsonb;
  v_before numeric;
begin
  select * into o from public.orders where id = p_order_id for update;
  if not found or auth.uid() is null or not public.can_take_payments(o.business_id) then
    raise exception 'You do not have permission to change order items';
  end if;
  if o.status not in ('new', 'confirmed', 'preparing') then
    raise exception 'Items can only be changed before the order is ready';
  end if;
  if v_reason is null then
    raise exception 'Give a reason for the change';
  end if;
  if p_changes is null or jsonb_typeof(p_changes) <> 'array' or jsonb_array_length(p_changes) = 0 then
    raise exception 'Nothing to change';
  end if;
  v_before := o.total;

  for ch in select value from jsonb_array_elements(p_changes) loop
    select * into li from public.order_items
     where id = public.safe_uuid(ch.value ->> 'line_id') and order_id = o.id and not is_voided
     for update;
    if not found then
      raise exception 'That item is no longer on the order';
    end if;
    v_qty := public.safe_int(ch.value ->> 'quantity');
    if v_qty is null or v_qty > 99 then
      raise exception 'Quantity must be a whole number from 0 to 99';
    end if;
    if v_qty = 0 then
      update public.order_items set is_voided = true, voided_reason = v_reason where id = li.id;
      v_log := v_log || jsonb_build_object('line_no', li.line_no, 'name', coalesce(li.name_en, li.name_bn),
                                           'from', li.quantity, 'to', 0);
    elsif v_qty <> li.quantity then
      update public.order_items
         set quantity = v_qty, line_total = round(unit_price * v_qty, 2)
       where id = li.id;
      v_log := v_log || jsonb_build_object('line_no', li.line_no, 'name', coalesce(li.name_en, li.name_bn),
                                           'from', li.quantity, 'to', v_qty);
    end if;
  end loop;

  select count(*) into v_left from public.order_items where order_id = o.id and not is_voided;
  if v_left = 0 then
    raise exception 'An order needs at least one item. Cancel the order instead';
  end if;

  select coalesce(sum(line_total), 0), coalesce(sum(round(original_unit_price * quantity, 2)), 0)
    into v_sub, v_orig
    from public.order_items where order_id = o.id and not is_voided;
  select * into v_tot
    from public._order_totals(v_sub, o.discount_total, o.service_rate, o.tax_rate, o.tax_mode, o.delivery_charge);
  update public.orders
     set subtotal = v_sub, item_savings = greatest(v_orig - v_sub, 0),
         service_charge = v_tot.service_charge, tax_total = v_tot.tax_total, total = v_tot.total
   where id = o.id;

  perform public._refresh_order_payment(o.id);
  perform public._add_order_event(o.id, o.business_id, 'edit', null, null, 'staff', auth.uid(), v_reason,
    jsonb_build_object('changes', v_log, 'total_before', v_before, 'total_after', v_tot.total));
  return public._order_view(o.id, true);
end;
$$;

-- ----------------------------------------------------------------------------
-- One order for the dashboard (members only)
-- ----------------------------------------------------------------------------
create or replace function public.get_order_view(p_order_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  if auth.uid() is null or not public.is_business_member(public.business_of_order(p_order_id)) then
    return jsonb_build_object('error', 'not_found');
  end if;
  return public._order_view(p_order_id, true);
end;
$$;

-- ----------------------------------------------------------------------------
-- Home numbers: live counts, today's sales and collections, best sellers
-- ----------------------------------------------------------------------------
create or replace function public.get_order_stats(p_business_id uuid, p_branch_id uuid default null)
returns jsonb
language plpgsql
stable
security invoker
set search_path = public
as $$
declare
  v_tz      text;
  v_start   timestamptz;
  v_end     timestamptz;
  v_live    jsonb;
  v_unpaid  int;
  v_waiting int;
  v_orders  int;
  v_sales   numeric;
  v_cancel  int;
  v_types   jsonb;
  v_collect jsonb;
  v_best    jsonb;
  v_recent  jsonb;
begin
  select timezone into v_tz from public.businesses where id = p_business_id;
  if v_tz is null then
    return jsonb_build_object('error', 'not_found');
  end if;
  v_start := date_trunc('day', now() at time zone v_tz) at time zone v_tz;
  v_end   := v_start + interval '1 day';

  select jsonb_build_object(
           'new', count(*) filter (where status = 'new'),
           'confirmed', count(*) filter (where status = 'confirmed'),
           'preparing', count(*) filter (where status = 'preparing'),
           'ready', count(*) filter (where status = 'ready'),
           'out_for_delivery', count(*) filter (where status = 'out_for_delivery'),
           'served', count(*) filter (where status = 'served')),
         count(*) filter (where total - amount_paid + amount_refunded > 0)
    into v_live, v_unpaid
    from public.orders
   where business_id = p_business_id
     and (p_branch_id is null or branch_id = p_branch_id)
     and status in ('new', 'confirmed', 'preparing', 'ready', 'out_for_delivery', 'served');

  select count(*) into v_waiting
    from public.orders o
    join public.order_settings s on s.branch_id = o.branch_id
   where o.business_id = p_business_id
     and (p_branch_id is null or o.branch_id = p_branch_id)
     and o.status = 'new'
     and o.placed_at < now() - make_interval(mins => s.pending_alert_min);

  select count(*) filter (where status not in ('cancelled', 'rejected', 'pending_payment')),
         coalesce(sum(total) filter (where status not in ('cancelled', 'rejected', 'pending_payment')), 0),
         count(*) filter (where status in ('cancelled', 'rejected')),
         jsonb_build_object(
           'dine_in', count(*) filter (where order_type = 'dine_in' and status not in ('cancelled', 'rejected', 'pending_payment')),
           'takeaway', count(*) filter (where order_type = 'takeaway' and status not in ('cancelled', 'rejected', 'pending_payment')),
           'delivery', count(*) filter (where order_type = 'delivery' and status not in ('cancelled', 'rejected', 'pending_payment')))
    into v_orders, v_sales, v_cancel, v_types
    from public.orders
   where business_id = p_business_id
     and (p_branch_id is null or branch_id = p_branch_id)
     and placed_at >= v_start and placed_at < v_end;

  select jsonb_build_object(
           'cash',   coalesce(sum(case when kind = 'payment' then amount else -amount end) filter (where method = 'cash'), 0),
           'card',   coalesce(sum(case when kind = 'payment' then amount else -amount end) filter (where method = 'card'), 0),
           'mfs',    coalesce(sum(case when kind = 'payment' then amount else -amount end) filter (where method = 'mfs'), 0),
           'online', coalesce(sum(case when kind = 'payment' then amount else -amount end) filter (where method = 'online'), 0),
           'other',  coalesce(sum(case when kind = 'payment' then amount else -amount end) filter (where method = 'other'), 0),
           'total',  coalesce(sum(case when kind = 'payment' then amount else -amount end), 0))
    into v_collect
    from public.payments
   where business_id = p_business_id
     and (p_branch_id is null or branch_id = p_branch_id)
     and status = 'succeeded'
     and created_at >= v_start and created_at < v_end;

  select coalesce(jsonb_agg(t order by t.quantity desc, t.revenue desc), '[]'::jsonb) into v_best
    from (
      select i.item_id, i.name_en, i.name_bn, sum(i.quantity)::int as quantity, sum(i.line_total) as revenue
        from public.order_items i
        join public.orders o on o.id = i.order_id
       where o.business_id = p_business_id
         and (p_branch_id is null or o.branch_id = p_branch_id)
         and o.placed_at >= v_start and o.placed_at < v_end
         and o.status not in ('cancelled', 'rejected', 'pending_payment')
         and not i.is_voided
       group by i.item_id, i.name_en, i.name_bn
       order by sum(i.quantity) desc, sum(i.line_total) desc
       limit 5
    ) t;

  select coalesce(jsonb_agg(jsonb_build_object(
           'id', r.id, 'order_no', r.order_no, 'order_type', r.order_type, 'status', r.status,
           'total', r.total, 'currency', r.currency, 'placed_at', r.placed_at,
           'table_name', r.table_name, 'customer_name', r.customer_name,
           'payment_status', r.payment_status
         ) order by r.placed_at desc), '[]'::jsonb)
    into v_recent
    from (
      select * from public.orders
       where business_id = p_business_id
         and (p_branch_id is null or branch_id = p_branch_id)
         and status <> 'pending_payment'
       order by placed_at desc
       limit 6
    ) r;

  return jsonb_build_object(
    'live', v_live,
    'unpaid', v_unpaid,
    'waiting_too_long', v_waiting,
    'today', jsonb_build_object(
      'orders', v_orders,
      'sales', v_sales,
      'cancelled', v_cancel,
      'average_order', case when v_orders > 0 then round(v_sales / v_orders, 2) else 0 end,
      'by_type', v_types,
      'collected', v_collect),
    'best_sellers', v_best,
    'recent', v_recent);
end;
$$;

-- ----------------------------------------------------------------------------
-- Gateway credentials (the secret is written here and never read back)
-- ----------------------------------------------------------------------------
create or replace function public.get_gateway_status(p_business_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  c public.payment_gateway_configs%rowtype;
begin
  if auth.uid() is null or not public.is_business_member(p_business_id) then
    return jsonb_build_object('configured', false);
  end if;
  select * into c from public.payment_gateway_configs where business_id = p_business_id and provider = 'sslcommerz';
  if not found then
    return jsonb_build_object('configured', false);
  end if;
  return jsonb_build_object(
    'configured', true, 'provider', c.provider, 'mode', c.mode, 'is_active', c.is_active,
    'store_id', c.store_id, 'updated_at', c.updated_at);
end;
$$;

create or replace function public.save_gateway_credentials(
  p_business_id uuid,
  p_provider text,
  p_mode text,
  p_store_id text,
  p_secret text default null
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  v_store text := nullif(btrim(coalesce(p_store_id, '')), '');
  v_secret text := nullif(btrim(coalesce(p_secret, '')), '');
begin
  if auth.uid() is null or not public.can_manage_business(p_business_id) then
    raise exception 'Only the owner can connect a payment gateway';
  end if;
  if p_provider <> 'sslcommerz' then
    raise exception 'This payment provider is not supported yet';
  end if;
  if p_mode not in ('sandbox', 'live') then
    raise exception 'Choose sandbox or live';
  end if;
  if v_store is null then
    raise exception 'Enter the store ID';
  end if;
  if v_secret is null and not exists (
       select 1 from public.payment_gateway_configs where business_id = p_business_id and provider = p_provider) then
    raise exception 'Enter the store password';
  end if;

  if exists (select 1 from public.payment_gateway_configs where business_id = p_business_id and provider = p_provider) then
    update public.payment_gateway_configs
       set mode = p_mode,
           store_id = v_store,
           secret = coalesce(v_secret, secret),
           is_active = true,
           updated_at = now()
     where business_id = p_business_id and provider = p_provider;
  else
    insert into public.payment_gateway_configs (business_id, provider, mode, store_id, secret, is_active)
    values (p_business_id, p_provider, p_mode, v_store, v_secret, true);
  end if;
  return public.get_gateway_status(p_business_id);
exception when check_violation then
  raise exception 'Check the store ID and the store password and try again';
end;
$$;

create or replace function public.disconnect_gateway(p_business_id uuid)
returns void
language plpgsql
volatile
security definer
set search_path = public
as $$
begin
  if auth.uid() is null or not public.can_manage_business(p_business_id) then
    raise exception 'Only the owner can disconnect a payment gateway';
  end if;
  delete from public.payment_gateway_configs where business_id = p_business_id;
end;
$$;

-- ----------------------------------------------------------------------------
-- Online payment (service role only)
-- ----------------------------------------------------------------------------

-- Creates the pending payment and hands the Edge Function what it needs to open
-- the gateway page. p_choice: 'full' (everything due) or 'advance' (the share the
-- branch asks for up front).
create or replace function public.prepare_online_payment(p_token text, p_choice text default 'full')
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  o   public.orders%rowtype;
  s   public.order_settings%rowtype;
  cfg public.payment_gateway_configs%rowtype;
  b   public.businesses%rowtype;
  v_due numeric;
  v_amount numeric;
  v_tran text;
  v_pay public.payments%rowtype;
begin
  select * into o from public.orders where public_token = btrim(coalesce(p_token, '')) for update;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'not_found');
  end if;
  perform public._expire_pending_payment(o.id);
  select * into o from public.orders where id = o.id;
  if o.status in ('completed', 'cancelled', 'rejected') then
    return jsonb_build_object('ok', false, 'error', 'order_closed');
  end if;

  select * into s from public.order_settings where branch_id = o.branch_id;
  if not s.online_payment_enabled then
    return jsonb_build_object('ok', false, 'error', 'online_disabled');
  end if;
  select * into cfg from public.payment_gateway_configs
   where business_id = o.business_id and is_active order by updated_at desc limit 1;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'gateway_not_ready');
  end if;

  v_due := o.total - o.amount_paid + o.amount_refunded;
  if v_due <= 0 then
    return jsonb_build_object('ok', false, 'error', 'nothing_due');
  end if;
  if p_choice = 'advance' then
    if s.advance_percent between 1 and 99 and o.amount_paid = 0 then
      v_amount := round(o.total * s.advance_percent / 100, 2);
    else
      return jsonb_build_object('ok', false, 'error', 'advance_unavailable');
    end if;
  else
    v_amount := v_due;
  end if;
  if v_amount <= 0 or v_amount > v_due then
    return jsonb_build_object('ok', false, 'error', 'nothing_due');
  end if;

  -- Only one open attempt at a time.
  update public.payments set status = 'cancelled', failure_reason = 'replaced by a new attempt'
   where order_id = o.id and kind = 'payment' and status = 'pending';

  v_tran := 'EZ' || o.order_no::text || 'X' || substr(replace(gen_random_uuid()::text, '-', ''), 1, 10);
  insert into public.payments (order_id, business_id, branch_id, kind, method, provider, amount, status, tran_id)
  values (o.id, o.business_id, o.branch_id, 'payment', 'online', cfg.provider, v_amount, 'pending', v_tran)
  returning * into v_pay;

  perform public._refresh_order_payment(o.id);
  perform public._add_order_event(o.id, o.business_id, 'payment', null, null, 'customer', null,
    'Online payment started', jsonb_build_object('amount', v_amount, 'tran_id', v_tran));

  select * into b from public.businesses where id = o.business_id;
  return jsonb_build_object(
    'ok', true,
    'order', jsonb_build_object('id', o.id, 'order_no', o.order_no, 'public_token', o.public_token,
      'total', o.total, 'currency', o.currency, 'customer_name', o.customer_name,
      'customer_phone', o.customer_phone, 'customer_email', o.customer_email, 'language', o.language),
    'payment', jsonb_build_object('id', v_pay.id, 'tran_id', v_tran, 'amount', v_amount),
    'gateway', jsonb_build_object('provider', cfg.provider, 'mode', cfg.mode, 'store_id', cfg.store_id, 'secret', cfg.secret),
    'business', jsonb_build_object('name_en', b.name_en, 'name_bn', b.name_bn));
end;
$$;

-- Called only after the Edge Function has validated the transaction with the
-- gateway. Idempotent: the same transaction confirmed twice changes nothing.
create or replace function public.confirm_gateway_payment(
  p_provider text,
  p_tran_id text,
  p_amount numeric,
  p_currency text,
  p_reference text,
  p_channel text,
  p_event_key text,
  p_payload jsonb default '{}'::jsonb
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  pay public.payments%rowtype;
  o   public.orders%rowtype;
  s   public.order_settings%rowtype;
  v_new text;
  v_inserted int;
begin
  insert into public.payment_webhook_events (provider, event_key, tran_id, payload, result)
  values (p_provider, coalesce(p_event_key, p_tran_id), p_tran_id, coalesce(p_payload, '{}'::jsonb), 'received')
  on conflict (provider, event_key) do nothing;
  get diagnostics v_inserted = row_count;

  select * into pay from public.payments where provider = p_provider and tran_id = p_tran_id for update;
  if not found then
    update public.payment_webhook_events set result = 'unknown_transaction'
     where provider = p_provider and event_key = coalesce(p_event_key, p_tran_id);
    return jsonb_build_object('ok', false, 'error', 'unknown_transaction');
  end if;
  select * into o from public.orders where id = pay.order_id for update;

  if pay.status = 'succeeded' then
    return jsonb_build_object('ok', true, 'duplicate', true, 'order_id', o.id, 'public_token', o.public_token);
  end if;

  -- The amount and currency the gateway confirms must be exactly what we asked for.
  if pay.amount <> round(coalesce(p_amount, 0), 2) or upper(coalesce(p_currency, '')) <> o.currency then
    update public.payments set status = 'failed', failure_reason = 'amount_mismatch', completed_at = now()
     where id = pay.id;
    perform public._refresh_order_payment(o.id);
    perform public._add_order_event(o.id, o.business_id, 'payment', null, null, 'gateway', null,
      'Gateway confirmed a different amount. Check the merchant panel before accepting this order.',
      jsonb_build_object('expected', pay.amount, 'received', p_amount, 'currency', p_currency, 'tran_id', p_tran_id));
    update public.payment_webhook_events set result = 'amount_mismatch'
     where provider = p_provider and event_key = coalesce(p_event_key, p_tran_id);
    return jsonb_build_object('ok', false, 'error', 'amount_mismatch', 'public_token', o.public_token);
  end if;

  begin
    update public.payments
       set status = 'succeeded', reference = nullif(left(btrim(coalesce(p_reference, '')), 120), ''),
           channel = nullif(left(btrim(coalesce(p_channel, '')), 60), ''),
           failure_reason = null, completed_at = now()
     where id = pay.id;
  exception when unique_violation then
    update public.payments set status = 'failed', failure_reason = 'duplicate_reference', completed_at = now()
     where id = pay.id;
    update public.payment_webhook_events set result = 'duplicate_reference'
     where provider = p_provider and event_key = coalesce(p_event_key, p_tran_id);
    return jsonb_build_object('ok', false, 'error', 'duplicate_reference', 'public_token', o.public_token);
  end;

  perform public._refresh_order_payment(o.id);
  perform public._add_order_event(o.id, o.business_id, 'payment', null, null, 'gateway', null,
    'Online payment confirmed by the gateway',
    jsonb_build_object('amount', pay.amount, 'reference', p_reference, 'channel', p_channel));

  -- The order enters the live board only now. An order the system cancelled for
  -- a late payment comes back.
  if o.status = 'pending_payment' or (o.status = 'cancelled' and o.cancelled_by = 'system') then
    select * into s from public.order_settings where branch_id = o.branch_id;
    v_new := case when s.acceptance_mode = 'auto' then 'confirmed' else 'new' end;
    update public.orders
       set status = v_new, placed_at = now(),
           confirmed_at = case when v_new = 'confirmed' then now() else confirmed_at end,
           cancelled_at = null, cancelled_by = null, cancel_reason = null
     where id = o.id;
    perform public._add_order_event(o.id, o.business_id, 'status', o.status, v_new, 'system', null,
      case when v_new = 'confirmed' then 'Paid online and accepted automatically' else 'Paid online, waiting for the restaurant' end,
      '{}'::jsonb);
  end if;
  perform public._complete_if_settled(o.id, 'system', null);

  update public.payment_webhook_events set result = 'succeeded'
   where provider = p_provider and event_key = coalesce(p_event_key, p_tran_id);
  return jsonb_build_object('ok', true, 'duplicate', false, 'order_id', o.id, 'public_token', o.public_token);
end;
$$;

create or replace function public.fail_gateway_payment(
  p_provider text,
  p_tran_id text,
  p_status text,
  p_reason text default null
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  pay public.payments%rowtype;
  o   public.orders%rowtype;
  v_status text := case when p_status = 'cancelled' then 'cancelled' else 'failed' end;
begin
  select * into pay from public.payments where provider = p_provider and tran_id = p_tran_id for update;
  if not found then
    return jsonb_build_object('ok', false, 'error', 'unknown_transaction');
  end if;
  select * into o from public.orders where id = pay.order_id;
  if pay.status <> 'pending' then
    return jsonb_build_object('ok', true, 'duplicate', true, 'public_token', o.public_token);
  end if;
  update public.payments
     set status = v_status, failure_reason = left(coalesce(p_reason, v_status), 200), completed_at = now()
   where id = pay.id;
  perform public._refresh_order_payment(o.id);
  perform public._add_order_event(o.id, o.business_id, 'payment', null, null, 'gateway', null,
    case when v_status = 'cancelled' then 'Online payment was cancelled by the customer' else 'Online payment failed' end,
    jsonb_build_object('tran_id', p_tran_id, 'reason', p_reason));
  return jsonb_build_object('ok', true, 'duplicate', false, 'public_token', o.public_token);
end;
$$;

-- ----------------------------------------------------------------------------
-- Customer messages: queue on every important change, send from an Edge Function
-- ----------------------------------------------------------------------------
create or replace function public._enqueue_order_notifications()
returns trigger
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  s public.order_settings%rowtype;
  b public.businesses%rowtype;
  br public.branches%rowtype;
  v_template text;
  v_payload jsonb;
begin
  if tg_op = 'INSERT' then
    if new.status in ('new', 'confirmed') then
      v_template := 'order_placed';
    end if;
  elsif new.status is distinct from old.status then
    v_template := case
      when old.status = 'pending_payment' and new.status in ('new', 'confirmed') then 'order_placed'
      when old.status = 'new' and new.status = 'confirmed' then 'order_confirmed'
      when new.status = 'rejected' then 'order_rejected'
      when new.status = 'cancelled' then 'order_cancelled'
      when new.status = 'ready' and new.order_type <> 'dine_in' then 'order_ready'
      when new.status = 'out_for_delivery' then 'order_dispatched'
      else null end;
  elsif new.amount_refunded > old.amount_refunded then
    v_template := 'refund_issued';
  elsif new.amount_paid > old.amount_paid and new.payment_method = 'online' and old.status <> 'pending_payment' then
    v_template := 'payment_received';
  end if;

  if v_template is null then
    return new;
  end if;
  select * into s from public.order_settings where branch_id = new.branch_id;
  if not found or not (s.notify_sms or s.notify_email) then
    return new;
  end if;
  select * into b from public.businesses where id = new.business_id;
  select * into br from public.branches where id = new.branch_id;

  v_payload := jsonb_build_object(
    'order_no', new.order_no, 'token', new.public_token, 'status', new.status,
    'order_type', new.order_type, 'total', new.total, 'currency', new.currency,
    'amount_paid', new.amount_paid, 'amount_refunded', new.amount_refunded,
    'reason', new.cancel_reason, 'scheduled_for', new.scheduled_for,
    'business_name_en', b.name_en, 'business_name_bn', b.name_bn,
    'branch_name_en', br.name_en, 'branch_name_bn', br.name_bn);

  if s.notify_sms and new.customer_phone is not null then
    insert into public.notification_outbox (business_id, order_id, channel, recipient, template, locale, payload)
    values (new.business_id, new.id, 'sms', new.customer_phone, v_template, new.language, v_payload);
  end if;
  if s.notify_email and new.customer_email is not null then
    insert into public.notification_outbox (business_id, order_id, channel, recipient, template, locale, payload)
    values (new.business_id, new.id, 'email', new.customer_email, v_template, new.language, v_payload);
  end if;
  return new;
end;
$$;

create trigger orders_enqueue_notifications
  after insert or update on public.orders
  for each row execute function public._enqueue_order_notifications();

create or replace function public.claim_notifications(p_limit int default 20)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public
as $$
declare
  v jsonb;
begin
  with picked as (
    select id from public.notification_outbox
     where status = 'pending'
        or (status = 'sending' and locked_at < now() - interval '10 minutes')
     order by created_at
     limit greatest(1, least(coalesce(p_limit, 20), 100))
     for update skip locked
  ), claimed as (
    update public.notification_outbox n
       set status = 'sending', attempts = n.attempts + 1, locked_at = now()
      from picked
     where n.id = picked.id
    returning n.*
  )
  select coalesce(jsonb_agg(to_jsonb(claimed) order by claimed.created_at), '[]'::jsonb) into v from claimed;
  return v;
end;
$$;

create or replace function public.complete_notification(p_id uuid, p_ok boolean, p_error text default null)
returns void
language sql
volatile
security definer
set search_path = public
as $$
  update public.notification_outbox
     set status = case when p_ok then 'sent' when attempts >= 3 then 'failed' else 'pending' end,
         sent_at = case when p_ok then now() else sent_at end,
         last_error = case when p_ok then null else left(p_error, 300) end,
         locked_at = null
   where id = p_id;
$$;

-- ----------------------------------------------------------------------------
-- Privileges
--   New functions are executable by everyone by default. State each group.
-- ----------------------------------------------------------------------------

-- Internal: only other SECURITY DEFINER functions call these.
revoke all on function
  public._order_totals(numeric, numeric, numeric, numeric, text, numeric),
  public._add_order_event(uuid, uuid, text, text, text, text, uuid, text, jsonb),
  public._gateway_ready(uuid),
  public._compute_order(uuid, text, jsonb, uuid, timestamptz, timestamptz),
  public._order_view(uuid, boolean),
  public._expire_pending_payment(uuid),
  public._refresh_order_payment(uuid),
  public._complete_if_settled(uuid, text, uuid),
  public.next_order_no(uuid),
  public._enqueue_order_notifications(),
  public.create_default_order_settings()
  from public, anon, authenticated;

-- Customers: no sign in.
revoke all on function
  public.get_order_options(uuid),
  public.get_order_slots(uuid, timestamptz),
  public.quote_order(uuid, text, jsonb, uuid, timestamptz),
  public.place_order(uuid, text, jsonb, text, text, text, text, text, uuid, text, text, text, text, text, timestamptz, text, text, uuid),
  public.get_order_tracking(text),
  public.cancel_order_customer(text, text)
  from public;
grant execute on function
  public.get_order_options(uuid),
  public.get_order_slots(uuid, timestamptz),
  public.quote_order(uuid, text, jsonb, uuid, timestamptz),
  public.place_order(uuid, text, jsonb, text, text, text, text, text, uuid, text, text, text, text, text, timestamptz, text, text, uuid),
  public.get_order_tracking(text),
  public.cancel_order_customer(text, text)
  to anon, authenticated;

-- Dashboard: signed-in members.
revoke all on function
  public.can_operate_orders(uuid),
  public.can_take_payments(uuid),
  public.can_cancel_orders(uuid),
  public.can_refund_orders(uuid),
  public.set_order_status(uuid, text, text),
  public.record_payment(uuid, text, numeric, text, numeric, text),
  public.record_refund(uuid, numeric, text, text, text),
  public.edit_order_items(uuid, jsonb, text),
  public.get_order_view(uuid),
  public.get_order_stats(uuid, uuid),
  public.get_gateway_status(uuid),
  public.save_gateway_credentials(uuid, text, text, text, text),
  public.disconnect_gateway(uuid)
  from public, anon;
grant execute on function
  public.can_operate_orders(uuid),
  public.can_take_payments(uuid),
  public.can_cancel_orders(uuid),
  public.can_refund_orders(uuid),
  public.set_order_status(uuid, text, text),
  public.record_payment(uuid, text, numeric, text, numeric, text),
  public.record_refund(uuid, numeric, text, text, text),
  public.edit_order_items(uuid, jsonb, text),
  public.get_order_view(uuid),
  public.get_order_stats(uuid, uuid),
  public.get_gateway_status(uuid),
  public.save_gateway_credentials(uuid, text, text, text, text),
  public.disconnect_gateway(uuid)
  to authenticated;

-- Edge Functions only (service role). Never reachable from a browser.
revoke all on function
  public.prepare_online_payment(text, text),
  public.confirm_gateway_payment(text, text, numeric, text, text, text, text, jsonb),
  public.fail_gateway_payment(text, text, text, text),
  public.claim_notifications(int),
  public.complete_notification(uuid, boolean, text)
  from public, anon, authenticated;
grant execute on function
  public.prepare_online_payment(text, text),
  public.confirm_gateway_payment(text, text, numeric, text, text, text, text, jsonb),
  public.fail_gateway_payment(text, text, text, text),
  public.claim_notifications(int),
  public.complete_notification(uuid, boolean, text)
  to service_role;
