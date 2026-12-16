# EZ Menu Edge Functions (Phase 2)

Three Supabase Edge Functions (Deno, TypeScript). All logic lives in `_shared/`
and is tested in Node against the real SQL (`cd tools/db-test && npm test`);
each `index.ts` only reads the request and wires things together.

| Function | Who calls it | What it does |
| --- | --- | --- |
| `payments-init` | The customer's order page | Asks the database to open a pending payment, opens a session at SSLCommerz, returns the gateway page address. |
| `payments-callback` | SSLCommerz (browser return and IPN) | Asks SSLCommerz whether the transaction is valid, then credits it through `confirm_gateway_payment`. Sends the customer back to `/o/<token>?pay=<result>`. |
| `notifications-dispatch` | A schedule, once a minute | Sends the queued SMS and email messages, including the scheduled report digests (email only). |

Phase 5 adds `campaigns-run` (`CAMPAIGNS.md`), `reports-run` (`REPORTS.md`), `integrations-dispatch` and `integrations-inbound` (`INTEGRATIONS.md`).

## What is trusted

Nothing in a callback is trusted by itself. A payment is credited only when all of these hold:

1. The transaction id is one we created (`payments.tran_id`).
2. If the callback carries a signature (`verify_sign`), it is correct.
3. SSLCommerz's validation API, called from the server, says `VALID` or `VALIDATED` for this exact `tran_id`.
4. The database accepts the amount and currency (exact match with what was asked) and the bank reference has not been used before.

Gateway passwords are readable only by the service role. Customers and dashboard users cannot select them; the dashboard shows only that a gateway is connected.

## Deploy

```bash
supabase link --project-ref <ref>
supabase db push                                  # applies the migrations
supabase functions deploy payments-init
supabase functions deploy payments-callback
supabase functions deploy notifications-dispatch
```

`supabase/config.toml` turns off JWT checking for the three functions, because the
gateway and the scheduler cannot send a Supabase login. Each function checks what it
needs on its own (see the table above). Do not turn it back on for these three.

## Secrets

```bash
supabase secrets set APP_BASE_URL=https://menu.yourdomain.com       # the customer web app, no trailing slash
supabase secrets set DISPATCH_SECRET=<a long random string>
supabase secrets set RESEND_API_KEY=re_xxx EMAIL_FROM="Your Restaurant <orders@yourdomain.com>"
supabase secrets set SMS_API_URL=... SMS_API_KEY=... SMS_SENDER_ID=...   # see below
supabase secrets set DEFAULT_CUSTOMER_EMAIL=noreply@yourdomain.com       # optional
```

`SUPABASE_URL` and `SUPABASE_SERVICE_ROLE_KEY` are provided by Supabase.

### SMS provider

SMS goes through any provider with a plain HTTP API. Bangladeshi providers name their
parameters differently, so every part is a setting:

| Variable | Default | Meaning |
| --- | --- | --- |
| `SMS_API_URL` | none (SMS off) | Endpoint. |
| `SMS_API_METHOD` | `POST` | `GET` or `POST`. |
| `SMS_BODY_FORMAT` | `form` | `form` or `json` (POST only). |
| `SMS_API_KEY`, `SMS_API_KEY_PARAM` | `api_key` | The key and the name of its parameter. |
| `SMS_SENDER_ID`, `SMS_SENDER_PARAM` | `senderid` | Sender id and its parameter name. |
| `SMS_TO_PARAM`, `SMS_MESSAGE_PARAM` | `number`, `message` | Parameter names for the number and the text. |
| `SMS_PHONE_PREFIX` | `88` | Put in front of `01XXXXXXXXX`. Use an empty value to send `01...` as is. |
| `SMS_EXTRA_PARAMS` | none | JSON object of fixed extra parameters, for example `{"type":"unicode"}`. |
| `SMS_AUTH_HEADER` | none | Sent as the `Authorization` header when the provider wants one. |
| `SMS_SUCCESS_MATCH` | none | Regular expression the response body must match to count as sent. Without it any 2xx counts. |

Bangla text needs the provider's Unicode mode. Set it with `SMS_EXTRA_PARAMS` if the
provider has such a switch, and ask the provider for the exact parameters; they are not
guessed here.

### Run the dispatcher every minute

In the Supabase SQL editor (needs the `pg_cron` and `pg_net` extensions, both available
in the dashboard under Database, Extensions):

```sql
select cron.schedule('ez-menu-notifications', '* * * * *', $$
  select net.http_post(
    url := 'https://<ref>.supabase.co/functions/v1/notifications-dispatch',
    headers := jsonb_build_object('Content-Type', 'application/json',
                                  'x-dispatch-secret', '<DISPATCH_SECRET>'),
    body := '{}'::jsonb
  );
$$);
```

Messages for a payment confirmed online are also sent immediately by
`payments-callback`. Messages that fail are retried up to three times, then marked
`failed` in `notification_outbox` with the reason in `last_error`.

## Connecting SSLCommerz

1. Get sandbox credentials from SSLCommerz (store id and store password).
2. In the dashboard open Settings, Payments and connect with mode Sandbox. The
   password is stored where only the service role can read it and is never shown again.
3. Turn on online payment for the branch under Settings, Orders.
4. Place an online order from the customer menu and pay with a sandbox card or wallet.
5. Check the order becomes paid and appears on the live board.
6. Switch the mode to Live and enter the live credentials only after step 5 works.

In the SSLCommerz merchant panel the IPN address is sent with every session
(`.../payments-callback?result=ipn`), so no panel setting is needed for it.

## Known limits

- **The SSLCommerz adapter has not been run against the real sandbox from this
  repository** (development had no network access to it). It follows SSLCommerz's public
  integration guide, and everything around it is tested with a pretend gateway. Run step 4
  above before relying on it. If SSLCommerz changes a field name, only
  `_shared/sslcommerz.ts` needs to change.
- Only SSLCommerz is supported. Adding another gateway means a new adapter next to
  `sslcommerz.ts` and a new value in the `payment_gateway_configs.provider` check.
- A payment the gateway marks as high risk (`risk_level` 1) is not credited and is
  recorded as failed with that reason. Check the gateway's merchant panel for such cases.
- SMS and email providers are configured, not built in. Test one real message to your own
  phone before going live.
