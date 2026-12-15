// Shapes shared by the payment and notification code. Nothing here touches Deno,
// so the same modules run in the Edge Functions and in the Node tests.

export interface RpcResult {
  // deno-lint-ignore no-explicit-any
  data: any;
  error: { message: string } | null;
}

/** What the callback needs to know about a payment before it asks the gateway. */
export interface PaymentContext {
  payment: {
    id: string;
    status: string;
    amount: number;
    order_id: string;
    business_id: string;
    tran_id: string;
  };
  order: { public_token: string; currency: string; total: number };
  gateway: { mode: 'sandbox' | 'live'; store_id: string; secret: string; is_active: boolean } | null;
}

/** The only door to the database. Production uses supabase-js with the service role. */
export interface Db {
  rpc(name: string, args: Record<string, unknown>): Promise<RpcResult>;
  findPayment(provider: string, tranId: string): Promise<PaymentContext | null>;
}

export type FetchLike = (input: string, init?: Record<string, unknown>) => Promise<{
  ok: boolean;
  status: number;
  text(): Promise<string>;
  json(): Promise<unknown>;
}>;
