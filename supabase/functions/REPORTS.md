# Scheduled reports (Phase 5)

Two functions move scheduled report emails. They are separate on purpose, so a slow email provider never delays the decision of which schedules are due.

| Function | Schedule | What it does |
| --- | --- | --- |
| `reports-run` | every 15 minutes | Calls `run_due_report_schedules()`. Queues one outbox row per recipient with the template `report_digest`, with the numbers already collected. |
| `notifications-dispatch` | every minute | Sends the queued rows. A `report_digest` row is rendered by `_shared/messages_digest.ts` and is sent by email only. |

Deploy `notifications-dispatch` with the digest hook first, then turn the schedule on. Before the hook a queued digest fails as an unknown template.

```sql
select cron.schedule('ez-menu-reports', '*/15 * * * *', $$
  select net.http_post(
    url := 'https://<ref>.supabase.co/functions/v1/reports-run',
    headers := jsonb_build_object('Content-Type', 'application/json',
                                  'x-dispatch-secret', '<DISPATCH_SECRET>'),
    body := '{}'::jsonb
  );
$$);
```

```bash
supabase functions deploy notifications-dispatch reports-run
```

## What the database guarantees

- A schedule is due when its latest slot is newer than both its last send and its start date. A missed run sends one digest, never a pile, and running the job twice sends nothing the second time.
- Daily covers yesterday, weekly the seven days before the slot day, monthly the previous calendar month, all in the restaurant time zone. The comparison period is the one before.
- A schedule has 1 to 5 recipients and up to 20 schedules per business. Only staff with `reports.view` manage them.
