-- =====================================================================
-- 0003_customers.sql
-- Penafort Customer Loyalty and Rewards Management System
--
-- Customer module:
--   * Rename branch_operations -> customer_operations (idempotent)
--   * Phone normalisation
--   * Customer number generation (pattern-derived, never assumed)
--   * customers, customer_credentials, customer_profile_changes
--   * Registration, profile update, transfer, search, PIN, claim funcs
--   * RLS policies (SELECT-only for clients)
--
-- Security model:
--   * RLS gates rows for SELECT.
--   * No client INSERT/UPDATE/DELETE on customer tables (revoked).
--   * All mutations go through security-definer functions that write
--     audit trails and enforce permissions + branch scope.
--   * Customer classification is a database fact: existence of a
--     customers row with auth_user_id = auth.uid(). Never metadata.
--   * Staff classification is: staff_profiles row where id = auth.uid().
-- =====================================================================

-- =====================================================================
-- 1. Rename branch_operations -> customer_operations (idempotent)
-- =====================================================================
do $$
begin
  if exists (select 1 from public.roles where code = 'branch_operations') then
    update public.roles
      set code = 'customer_operations',
          name = 'Customer Operations Staff',
          description = 'Combined customer registration and normal same-branch purchase recording'
      where code = 'branch_operations';
  else
    insert into public.roles (code, name, description, is_system, branch_scope)
    values
      ('customer_operations', 'Customer Operations Staff',
       'Combined customer registration and normal same-branch purchase recording',
       true, 'branch_required')
    on conflict (code) do nothing;
  end if;
end $$;

-- =====================================================================
-- 2. Extensions & pure helpers
-- =====================================================================
create extension if not exists pgcrypto;

-- Normalise Nigerian phone numbers to +234XXXXXXXXXX form.
-- Marked IMMUTABLE so it can back a generated column.
-- Falls through with digits-only form if the input doesn't match a
-- recognised pattern; the caller is expected to validate further.
create or replace function public.normalize_phone(p_phone text)
returns text
language plpgsql
immutable
as $$
declare
  v text;
begin
  if p_phone is null then
    return null;
  end if;

  v := regexp_replace(p_phone, '[^0-9+]', '', 'g');
  if v = '' then
    return null;
  end if;

  -- +234 followed by digits
  if v ~ '^\+234[0-9]+$' then
    return v;
  end if;

  -- 234... -> +234...
  if v ~ '^234[0-9]+$' then
    return '+' || v;
  end if;

  -- 0... -> +234... (drop the leading 0)
  if v ~ '^0[0-9]+$' then
    return '+234' || substring(v from 2);
  end if;

  -- Unknown pattern; return digits-only as-is.
  return regexp_replace(v, '[^0-9]', '', 'g');
end;
$$;

-- =====================================================================
-- 3. Customer number settings + sequence
-- =====================================================================
create table if not exists public.customer_number_settings (
  id smallint primary key default 1 check (id = 1),
  prefix text not null default '',
  suffix text not null default '',
  numeric_padding int not null default 0 check (numeric_padding >= 0),
  configured boolean not null default false,
  configured_at timestamptz,
  configured_by uuid references auth.users(id),
  notes text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

insert into public.customer_number_settings (id) values (1)
on conflict (id) do nothing;

create trigger trg_customer_number_settings_updated_at
  before update on public.customer_number_settings
  for each row execute function public.set_updated_at();

alter table public.customer_number_settings enable row level security;

create policy cns_select on public.customer_number_settings
  for select to authenticated
  using (public.has_permission('setting.manage'));

revoke all on public.customer_number_settings from anon;
revoke insert, update, delete on public.customer_number_settings from authenticated;
grant select on public.customer_number_settings to authenticated;

create sequence if not exists public.customers_number_seq
  start with 1 increment by 1 no cycle;

revoke all on sequence public.customers_number_seq from authenticated, anon;

-- Inspect the existing customers table and return a pattern report.
create or replace function public.inspect_customer_number_pattern()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_result jsonb;
begin
  if not public.is_org_wide() then
    raise exception 'Permission denied: organisation-wide access required';
  end if;

  with parsed as (
    select
      customer_number,
      (customer_number ~ '^[0-9]+$') as is_pure_numeric,
      substring(customer_number from '^[0-9]+') as leading_numeric
    from public.customers
    where customer_number is not null
  )
  select jsonb_build_object(
    'total_count', count(*),
    'all_pure_numeric', coalesce(bool_and(is_pure_numeric), true),
    'min_leading_numeric_length', min(length(leading_numeric)),
    'max_leading_numeric_length', max(length(leading_numeric)),
    'max_numeric_value',
      max(leading_numeric::bigint) filter (
        where leading_numeric is not null and length(leading_numeric) <= 18
      ),
    'first_examples',
      (select jsonb_agg(customer_number)
         from (select customer_number from public.customers
               order by created_at limit 10) s),
    'non_numeric_examples',
      (select jsonb_agg(customer_number)
         from (select customer_number from public.customers
               where customer_number !~ '^[0-9]+$' limit 10) s)
  )
  into v_result
  from parsed;

  return v_result;
end;
$$;

grant execute on function public.inspect_customer_number_pattern() to authenticated;

-- Configure the customer number generator. Must be called by an operator
-- after inspecting existing data — the function refuses to accept a
-- starting value < 1 and takes an explicit "first new numeric value".
create or replace function public.configure_customer_number_settings(
  p_prefix text,
  p_suffix text,
  p_numeric_padding int,
  p_first_new_numeric_value bigint,
  p_notes text default null
) returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.has_permission('setting.manage') then
    raise exception 'Permission denied: setting.manage required';
  end if;

  if p_first_new_numeric_value is null or p_first_new_numeric_value < 1 then
    raise exception 'p_first_new_numeric_value must be >= 1';
  end if;

  if p_numeric_padding is null or p_numeric_padding < 0 then
    raise exception 'p_numeric_padding must be >= 0';
  end if;

  -- Ensure the sequence exists (idempotent).
  if not exists (
    select 1 from pg_sequences
    where schemaname = 'public' and sequencename = 'customers_number_seq'
  ) then
    execute 'create sequence public.customers_number_seq start with 1 increment by 1 no cycle';
  end if;

  -- Next nextval() returns p_first_new_numeric_value.
  perform setval('public.customers_number_seq', p_first_new_numeric_value, false);

  update public.customer_number_settings
     set prefix = coalesce(p_prefix, ''),
         suffix = coalesce(p_suffix, ''),
         numeric_padding = coalesce(p_numeric_padding, 0),
         configured = true,
         configured_at = now(),
         configured_by = auth.uid(),
         notes = p_notes
   where id = 1;

  perform public.write_audit_log(
    'configure_customer_number_settings',
    'customer_number_settings', null, null,
    null,
    jsonb_build_object(
      'prefix', p_prefix,
      'suffix', p_suffix,
      'numeric_padding', p_numeric_padding,
      'first_new_numeric_value', p_first_new_numeric_value
    ),
    null,
    coalesce(p_notes, 'Customer number sequence configured')
  );
end;
$$;

grant execute on function
  public.configure_customer_number_settings(text, text, int, bigint, text)
  to authenticated;

-- Generates the next customer-facing number. Refuses to run until
-- explicitly configured — the spec forbids assuming a starting value.
create or replace function public.generate_customer_number()
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  v_prefix text;
  v_suffix text;
  v_padding int;
  v_configured boolean;
  v_num bigint;
  v_num_str text;
begin
  select prefix, suffix, numeric_padding, configured
    into v_prefix, v_suffix, v_padding, v_configured
    from public.customer_number_settings where id = 1;

  if not coalesce(v_configured, false) then
    raise exception 'Customer number generation not configured. '
      'Run inspect_customer_number_pattern() then '
      'configure_customer_number_settings() before registering customers.';
  end if;

  v_num := nextval('public.customers_number_seq');
  v_num_str := v_num::text;
  if v_padding > 0 then
    v_num_str := lpad(v_num_str, v_padding, '0');
  end if;

  return coalesce(v_prefix, '') || v_num_str || coalesce(v_suffix, '');
end;
$$;

revoke execute on function public.generate_customer_number() from public;

-- =====================================================================
-- 4. Core tables
-- =====================================================================
create table if not exists public.customers (
  id uuid primary key default gen_random_uuid(),
  customer_number text not null unique,

  -- Auth identity (nullable until the customer activates via magic link)
  auth_user_id uuid unique references auth.users(id) on delete set null,

  full_name text not null check (length(trim(full_name)) > 0),
  phone text not null check (length(trim(phone)) > 0),
  phone_normalized text generated always as (public.normalize_phone(phone)) stored,
  email text not null check (length(trim(email)) > 0),
  email_normalized text generated always as (lower(trim(email))) stored,
  address text not null check (length(trim(address)) > 0),
  date_of_birth date not null,

  home_branch_id uuid not null references public.branches(id) on delete restrict,
  registration_branch_id uuid not null references public.branches(id) on delete restrict,

  status text not null default 'active'
    check (status in ('active','inactive','deactivated')),

  registered_by uuid references auth.users(id),
  registered_at timestamptz not null default now(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),

  constraint customers_phone_valid
    check (phone_normalized is not null and length(phone_normalized) >= 10),
  constraint customers_email_valid
    check (email_normalized is not null
           and position('@' in email_normalized) > 0
           and length(email_normalized) >= 5),
  constraint customers_phone_normalized_unique unique (phone_normalized),
  constraint customers_email_normalized_unique unique (email_normalized)
);

create index if not exists idx_customers_auth_user
  on public.customers (auth_user_id);
create index if not exists idx_customers_home_branch
  on public.customers (home_branch_id);
create index if not exists idx_customers_registration_branch
  on public.customers (registration_branch_id);
create index if not exists idx_customers_status
  on public.customers (status);

create trigger trg_customers_updated_at
  before update on public.customers
  for each row execute function public.set_updated_at();

-- =====================================================================
-- 5. Credentials (PIN) — separate table, no client access
-- =====================================================================
create table if not exists public.customer_credentials (
  customer_id uuid primary key references public.customers(id) on delete cascade,
  pin_hash text not null,
  pin_failed_attempts int not null default 0
    check (pin_failed_attempts >= 0),
  pin_locked_until timestamptz
