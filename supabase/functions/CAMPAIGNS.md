# Campaigns (Phase 5)

Two functions move campaign messages. They are separate on purpose, so a slow SMS provider never delays the decision of who is due.

| Function | Schedule | What it does |
| --- | --- | --- |
| `campaigns-run` | every 15 minutes | Calls `run_due_campaigns()`. Queues one outbox row for every guest who is due, with the text already filled in. |
| `notifications-dispatch` | every minute | Sends the queued rows (template `campaign`), adds the menu link and the line about stopping offers, and writes the result back to the campaign message. |

Both need the same `DISPATCH_SECRET` header as the other scheduled function.

```sql
select cron.schedule('ez-menu-campaigns', '*/15 * * * *', $$
  select net.http_post(
    url := 'https://<ref>.supabase.co/functions/v1/campaigns-run',
    headers := jsonb_build_object('Content-Type', 'application/json',
                                  'x-dispatch-secret', '<DISPATCH_SECRET>'),
    body := '{}'::jsonb
  );
$$);
```

```bash
supabase functions deploy campaigns-run
```

## What the database guarantees

- A guest is messaged only when `customers.marketing_consent` is true. There is no way around it, not even for a one-time campaign sent by hand.
- Each message has a cause (`trigger_key`): `once` for a one-time campaign, the order for thank you and win back, `welcome` for the first order, the year for a birthday. The same campaign never sends the same cause to the same guest twice, however often it runs.
- The cooldown of a campaign (default 14 days) is counted across all campaigns of the restaurant. A message that failed does not use up the cooldown.
- Quiet hours (default 21:00 to 09:00, restaurant time zone) hold messages back. A one-time campaign waits and sends when they end. An automation only looks back 7 days (2 days for a birthday), so something missed for longer is skipped, not sent late.
- An offer that is switched off, or that has no code, stops the campaign from sending. It stays as it is and sends when the offer is turned on again.
- A run sends at most `per_run_limit` messages (default 500). The rest follow on the next run.
- Staff reach all of this only through functions that check the `discount.approve` permission. Full phone numbers appear only for staff who also have `customers.contact`.

## Wording

The restaurant writes the text with `{name}`, `{restaurant}`, `{code}` and `{link}`. The database fills in the first three when it queues the message. `{link}` stays until sending, because it depends on `APP_BASE_URL`. Every message ends with a line telling the guest how to stop offers: they turn off marketing messages in their account.
