# POS and ERP integration

EZ Menu works on its own. A connection to EZ POS, EZ ERP or any system that accepts webhooks is optional, can be
paused at any time, and never changes data it does not own. Two Edge Functions carry the traffic.

| Function | Direction | Who calls it |
| --- | --- | --- |
| `integrations-dispatch` | EZ Menu sends to the other system | a schedule, every minute |
| `integrations-inbound` | the other system sends to EZ Menu | the POS or ERP |

## Who owns what

Each connection says who the master source is. This is what stops one system from overwriting the other.

* Dish prices: `EZ Menu` (default) or `the other system`. Inbound prices are applied only when the other system owns them,
  only for dishes that are mapped, and every change is written to the sync log with the old and the new price.
  When EZ Menu owns prices, an inbound price is refused with HTTP 409 and the reason.
* Stock: `nobody` (counted by hand in EZ Menu) or `the other system`. Inbound stock is applied only when the other
  system owns it, and only for mapped branches and dishes. A quantity of zero or less closes the dish at that branch
  if it is available right now, and a quantity above zero reopens only a dish that stock closed itself. A dish that staff
  closed or reopened by hand is never touched by stock again until staff count it.

## Sending: integrations-dispatch

Set the secret and schedule it. It uses the same `DISPATCH_SECRET` as the other dispatchers.

```
POST https://<project>.supabase.co/functions/v1/integrations-dispatch
x-dispatch-secret: <DISPATCH_SECRET>
```

Every minute is right. Each call takes up to 100 due events (five rounds of 20), sends each as one POST to the address saved on
the connection, and records the result. Paused and draft connections keep their events waiting; nothing is lost.

### The request

All providers send the same JSON envelope to the saved address. The provider only changes the `x-ez-provider` header.

```
POST <address saved on the connection>
content-type: application/json
authorization: Bearer <api key>                      (when an API key is saved)
x-ez-signature: t=<unix seconds>,v1=<hex hmac>       (when a signing secret is saved)
x-ez-provider: ez_pos | ez_erp | webhook
x-ez-event-id: <event id>
x-ez-event-kind: order_completed | payment_recorded | invoice_issued | order_cancelled | refund_issued | test
x-ez-delivery-attempt: <1, 2, 3 ...>
idempotency-key: <event id>

{ "id": "<event id>", "kind": "order_completed", "occurred_at": "...",
  "business": { "id", "slug", "name_en", "name_bn" },
  "branch": { "id", "name_en", "external_id" },
  "data": { "order": {...}, "items": [...], "payments": [...], "branch": {...}, "unmapped_items": 0 } }
```

* `data.order` carries the money exactly as EZ Menu stored it: subtotal, discounts, service charge, VAT label, rate and
  total, delivery charge, amount paid and refunded, and the customer name and phone.
* `data.items[].external_product_id` is the product id of your system when the dish is mapped, otherwise `null`.
  `data.unmapped_items` counts the lines that could not be matched.
* An `invoice_issued` event adds `data.invoice` with the invoice number and the VAT figures. A payment or refund event adds `data.payment`.
* The body is signed over `"<t>.<raw body>"` with HMAC-SHA256. Reject a signature older than 5 minutes.
* Redirects are never followed.

### Your answer

| Answer | What EZ Menu does |
| --- | --- |
| 2xx | marks the event sent |
| 409 | marks it sent (you already have it) |
| 408, 425, 429, 5xx, no answer | retries with backoff (30 s, 2 min, 10 min, 30 min, 1 h, 3 h, 6 h, 12 h); honours `Retry-After` up to one day |
| 401, 403, other 4xx, redirects | fails the event at once; staff see the reason and can retry or skip it |

After 8 tries an event stays failed until staff retry it. Five failed sends in a row put the connection in `error`; the next
success brings it back. Nothing is silent: the Events screen shows every event with its error.

## Receiving: integrations-inbound

Create an inbound key on the connection (shown once, only its hash is stored) and send it as `x-ez-key`
(`Authorization: Bearer <key>` also works).

```
GET  https://<project>.supabase.co/functions/v1/integrations-inbound?resource=menu
POST https://<project>.supabase.co/functions/v1/integrations-inbound?resource=stock
POST https://<project>.supabase.co/functions/v1/integrations-inbound?resource=prices
```

* `menu`: the menu with dish ids, SKUs, prices, and for every mapped branch the price and availability.
* `stock`: `{"rows":[{"external_branch_id":"B1","external_product_id":"P1","quantity":0}]}`. A row may use `"sku"` (the external SKU
  saved in the mapping) instead of `external_product_id`. `quantity: null` means not tracked.
* `prices`: `{"rows":[{"external_product_id":"P1","price":450,"discount_price":390,"external_branch_id":"B1"}]}`. Without
  `external_branch_id` the base price changes; with it, only that branch. Leave out `discount_price` to keep a discount that
  still fits, send `null` to remove it.

Answers: 200 with counts and a list of refused rows; 409 when the connection does not own that data or is switched off;
422 when nothing in the call could be applied; 400 for a bad body; 401 for a missing or wrong key; 413 above 2 MB; at most
5000 rows per call.

## Branch and product mapping

Every external branch and product is mapped to one EZ Menu branch and one dish, and the reverse, so nothing is created twice.
Orders of a branch that is not mapped are not lost: they appear in the Events screen as skipped with the reason "Branch not
mapped" and can be sent after the branch is mapped.

## Limits worth knowing

* Stock is set by the other system or counted by hand; orders placed in EZ Menu do not reduce it.
* Customer name and phone are part of the order payload. Switch off sending orders if the other system should not have them.
