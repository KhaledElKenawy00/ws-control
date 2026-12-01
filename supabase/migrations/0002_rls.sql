-- Enable RLS
alter table public.wm_admins enable row level security;
alter table public.wm_customers enable row level security;
alter table public.wm_licenses enable row level security;
alter table public.wm_computers enable row level security;
alter table public.wm_whatsapp_slots enable row level security;
alter table public.wm_audit_logs enable row level security;
alter table public.wm_license_renewals enable row level security;

-- Default deny for anon/authenticated; backend uses service role via FastAPI.
-- Allow service_role full access (default). No public policies => deny by default.

-- Optional: allow authenticated users to read their own? Backend handles auth via JWT, not Supabase Auth.
-- Keep all tables locked down.
create policy "deny_all_admins" on public.wm_admins for all using (false);
create policy "deny_all_customers" on public.wm_customers for all using (false);
create policy "deny_all_licenses" on public.wm_licenses for all using (false);
create policy "deny_all_computers" on public.wm_computers for all using (false);
create policy "deny_all_slots" on public.wm_whatsapp_slots for all using (false);
create policy "deny_all_audit" on public.wm_audit_logs for all using (false);
create policy "deny_all_renewals" on public.wm_license_renewals for all using (false);
