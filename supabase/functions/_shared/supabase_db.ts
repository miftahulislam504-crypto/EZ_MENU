// The production Db: supabase-js with the service role key. Edge Functions only.
import { createClient } from 'npm:@supabase/supabase-js@2';
import type { Db, PaymentContext } from './types.ts';

export function createServiceDb(url: string, serviceRoleKey: string): Db {
  const client = createClient(url, serviceRoleKey, { auth: { persistSession: false, autoRefreshToken: false } });
  return {
    async rpc(name, args) {
      const { data, error } = await client.rpc(name, args);
      return { data, error: error ? { message: error.message } : null };
    },
    async findPayment(provider, tranId): Promise<PaymentContext | null> {
      const { data: pay, error } = await client
        .from('payments')
        .select('id, status, amount, order_id, business_id, tran_id')
        .eq('provider', provider)
        .eq('tran_id', tranId)
        .maybeSingle();
      if (error) throw new Error(error.message);
      if (!pay) return null;
      const { data: order, error: orderError } = await client
        .from('orders')
        .select('public_token, currency, total')
        .eq('id', pay.order_id)
        .single();
      if (orderError) throw new Error(orderError.message);
      const { data: gateway, error: gatewayError } = await client
        .from('payment_gateway_configs')
        .select('mode, store_id, secret, is_active')
        .eq('business_id', pay.business_id)
        .eq('provider', provider)
        .maybeSingle();
      if (gatewayError) throw new Error(gatewayError.message);
      return {
        payment: { ...pay, amount: Number(pay.amount) },
        order: { ...order, total: Number(order.total) },
        gateway: gateway ?? null,
      };
    },
  };
}
