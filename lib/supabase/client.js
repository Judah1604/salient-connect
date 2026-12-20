'use client';
import { createClient } from '@supabase/supabase-js';

let browserClient;

// Prepared for later integration. Demo pages do not call this yet.
export function getSupabaseClient() {
  if (typeof window === 'undefined') throw new Error('Use the Supabase browser client only in the browser.');
  const url = process.env.NEXT_PUBLIC_SUPABASE_URL;
  const publishableKey = process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY;
  if (!url || !publishableKey) {
    throw new Error('Set NEXT_PUBLIC_SUPABASE_URL and NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY.');
  }
  if (!browserClient) browserClient = createClient(url, publishableKey);
  return browserClient;
}
