-- WhatsApp Manager initial schema

create extension if not exists "uuid-ossp";
create extension if not exists "pgcrypto";

-- admins
create table if not exists public.wm_admins (
    id uuid primary key default gen_random_uuid(),
    username text not null unique,
    password_hash text not null,
    role text not null default 'super_admin',
    is_active boolean not null default true,
    created_at timestamptz not null default now()
);

-- customers
create table if not exists public.wm_customers (
    id uuid primary key default gen_random_uuid(),
    full_name text not null,
    company_name text,
    phone text,
    email text,
    notes text,
    status text not null default 'active' check (status in ('active','suspended','deleted')),
    created_at timestamptz not null default now()
);

-- licenses
create table if not exists public.wm_licenses (
    id uuid primary key default gen_random_uuid(),
    customer_id uuid not null references public.wm_customers(id) on delete cascade,
    license_code_hash text not null unique,
    starts_at timestamptz not null,
    expires_at timestamptz not null,
    status text not null default 'pending' check (status in ('pending','active','expired','suspended','revoked')),
    max_computers int not null default 1 check (max_computers >= 1),
    max_whatsapp_slots int not null default 1 check (max_whatsapp_slots >= 1),
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now()
);

create index if not exists idx_licenses_customer on public.wm_licenses(customer_id);
create index if not exists idx_licenses_status on public.wm_licenses(status);

-- computers
create table if not exists public.wm_computers (
    id uuid primary key default gen_random_uuid(),
    license_id uuid not null references public.wm_licenses(id) on delete cascade,
    device_fingerprint_hash text not null,
    device_name text,
    operating_system text,
    status text not null default 'active' check (status in ('active','released','inactive')),
    first_activated_at timestamptz not null default now(),
    last_seen_at timestamptz not null default now(),
    created_at timestamptz not null default now()
);

create index if not exists idx_computers_license on public.wm_computers(license_id);
create unique index if not exists uq_computer_license_fp on public.wm_computers(license_id, device_fingerprint_hash);

-- whatsapp_slots
create table if not exists public.wm_whatsapp_slots (
    id uuid primary key default gen_random_uuid(),
    license_id uuid not null references public.wm_licenses(id) on delete cascade,
    slot_number int not null check (slot_number >= 1),
    display_name text not null,
    is_enabled boolean not null default true,
    browser_profile_id text not null,
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    unique (license_id, slot_number)
);

create index if not exists idx_slots_license on public.wm_whatsapp_slots(license_id);

-- audit_logs
create table if not exists public.wm_audit_logs (
    id uuid primary key default gen_random_uuid(),
    admin_id uuid references public.wm_admins(id) on delete set null,
    customer_id uuid references public.wm_customers(id) on delete set null,
    license_id uuid references public.wm_licenses(id) on delete set null,
    action text not null,
    details jsonb,
    created_at timestamptz not null default now()
);

create index if not exists idx_audit_created on public.wm_audit_logs(created_at desc);

-- license_renewals
create table if not exists public.wm_license_renewals (
    id uuid primary key default gen_random_uuid(),
    license_id uuid not null references public.wm_licenses(id) on delete cascade,
    old_expiration_date timestamptz not null,
    new_expiration_date timestamptz not null,
    renewed_by uuid references public.wm_admins(id) on delete set null,
    created_at timestamptz not null default now()
);

-- updated_at trigger
create or replace function public.set_updated_at()
returns trigger as $$
begin
    new.updated_at = now();
    return new;
end;
$$ language plpgsql;

create trigger trg_licenses_updated before update on public.wm_licenses
for each row execute function public.set_updated_at();
create trigger trg_slots_updated before update on public.wm_whatsapp_slots
for each row execute function public.set_updated_at();
