// Small helpers for the three function entry points.
export const corsHeaders: Record<string, string> = {
  'access-control-allow-origin': '*',
  'access-control-allow-headers': 'authorization, x-client-info, apikey, content-type',
  'access-control-allow-methods': 'POST, OPTIONS',
};

export function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, 'content-type': 'application/json' },
  });
}

/** Form-encoded or query-string fields from a gateway request, as plain text values. */
export async function readFields(req: Request): Promise<Record<string, string>> {
  const out: Record<string, string> = {};
  const url = new URL(req.url);
  for (const [k, v] of url.searchParams) out[k] = v;
  if (req.method === 'POST') {
    const type = req.headers.get('content-type') ?? '';
    if (type.includes('application/x-www-form-urlencoded') || type.includes('multipart/form-data')) {
      const form = await req.formData();
      for (const [k, v] of form.entries()) if (typeof v === 'string') out[k] = v;
    } else if (type.includes('application/json')) {
      const body = await req.json().catch(() => ({}));
      for (const [k, v] of Object.entries(body ?? {})) if (v !== null && typeof v !== 'object') out[k] = String(v);
    }
  }
  return out;
}

/** Compares two secrets without leaking, through timing, how much of them matched. */
export function sameSecret(a: string, b: string): boolean {
  const x = new TextEncoder().encode(a);
  const y = new TextEncoder().encode(b);
  let diff = x.length ^ y.length;
  for (let i = 0; i < Math.max(x.length, y.length); i++) diff |= (x[i] ?? 0) ^ (y[i] ?? 0);
  return diff === 0;
}
