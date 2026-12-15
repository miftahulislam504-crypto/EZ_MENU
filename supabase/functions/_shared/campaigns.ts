// Campaign scheduling. The rules (who may be messaged, when, how often) live in the database;
// this only asks it to queue what is due. Nothing here touches Deno, so the Node tests run it too.
import type { Db } from './types.ts';

export interface CampaignRunSummary {
  queued: number;
  campaigns: { campaign_id: string; queued: number; note?: string }[];
}

export async function runDueCampaigns(db: Db): Promise<CampaignRunSummary> {
  const r = await db.rpc('run_due_campaigns', {});
  if (r.error) throw new Error(`Could not run the campaigns: ${r.error.message}`);
  const data = r.data ?? {};
  return {
    queued: Number(data.queued ?? 0),
    campaigns: Array.isArray(data.campaigns) ? data.campaigns : [],
  };
}
