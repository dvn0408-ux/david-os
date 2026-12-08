// An alert tap lands here with ?opened=<id> when the service worker could not
// record the tap itself. The page records it before it renders, so the nudge
// still shows opened_at. Shared by Today and Clean.

import type { SupabaseClient } from "@supabase/supabase-js";

const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export function isUuid(v: unknown): v is string {
  return typeof v === "string" && uuid.test(v);
}

export type Params = Record<string, string | string[] | undefined>;

export function param(params: Params, name: string): string | undefined {
  const v = params[name];
  return Array.isArray(v) ? v[0] : v;
}

export async function markOpened(supabase: SupabaseClient, opened: string | undefined): Promise<void> {
  if (!isUuid(opened)) return;
  // A failure here never stops the screen opening.
  await supabase.schema("app").rpc("mark_opened", { p_id: opened }).then(() => undefined, () => undefined);
}
