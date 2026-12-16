// Queues the scheduled report emails that are due (daily, weekly and monthly digests).
import type { Db } from './types.ts';

export interface ReportRunSummary {
  checked: number;
  due: number;
  queued: number;
  schedules: unknown[];
}

export async function runDueReportSchedules(db: Db): Promise<ReportRunSummary> {
  const r = await db.rpc('run_due_report_schedules', {});
  if (r.error) throw new Error(`Could not run the report schedules: ${r.error.message}`);
  const data = r.data ?? {};
  return {
    checked: Number(data.checked ?? 0),
    due: Number(data.due ?? 0),
    queued: Number(data.queued ?? 0),
    schedules: Array.isArray(data.schedules) ? data.schedules : [],
  };
}
