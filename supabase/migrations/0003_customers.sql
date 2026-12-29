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
  pin_locked_until timestamptz,
  pin_last_verified_at timestamptz,
  pin_created_at timestamptz not null default now(),
  pin_updated_at timestamptz not null default now()
);

create trigger trg_customer_credentials_updated_at
  before update on public.customer_credentials
  for each row execute function public.set_updated_at();

alter table public.customer_credentials enable row level security;
-- No policies: table is inaccessible to authenticated/anon.
revoke all on public.customer_credentials from authenticated, anon;

-- =====================================================================
-- 6. Profile change history
-- =====================================================================
create table if not exists public.customer_profile_changes (
  id uuid primary key default gen_random_uuid(),
  customer_id uuid not null references public.customers(id) on delete cascade,
  field_name text not null,
  old_value text,
  new_value text,
  changed_by uuid references auth.users(id),
  changed_by_staff_id uuid references public.staff_profiles(id),
  changed_at_branch_id uuid references public.branches(id),
  reason text,
  created_at timestamptz not null default now()
);

create index if not exists idx_cpc_customer
  on public.customer_profile_changes (customer_id, created_at desc);
create index if not exists idx_cpc_staff
  on public.customer_profile_changes (changed_by_staff_id);

alter table public.customer_profile_changes enable row level security;

create policy cpc_select on public.customer_profile_changes
  for select to authenticated
  using (
    public.is_active_staff()
    and (
      public.is_org_wide()
      or (public.has_permission('customer.view')
          and public.can_access_branch(changed_at_branch_id))
    )
  );

revoke insert, update, delete on public.customer_profile_changes from authenticated;
revoke all on public.customer_profile_changes from anon;
grant select on public.customer_profile_changes to authenticated;

-- =====================================================================
-- 7. RLS on customers — SELECT only for clients
-- =====================================================================
alter table public.customers enable row level security;

create policy customers_select_self on public.customers
  for select to authenticated
  using (auth_user_id = auth.uid());

create policy customers_select_staff on public.customers
  for select to authenticated
  using (
    public.is_active_staff()
    and (
      public.is_org_wide()
      or (
        public.has_permission('customer.view')
        and (
          public.can_access_branch(home_branch_id)
          or public.can_access_branch(registration_branch_id)
        )
      )
    )
  );

revoke insert, update, delete on public.customers from authenticated;
revoke all on public.customers from anon;
grant select on public.customers to authenticated;

-- =====================================================================
-- 8. Backend functions
-- =====================================================================

-- ---- register_customer -------------------------------------------------
create or replace function public.register_customer(
  p_full_name text,
  p_phone text,
  p_email text,
  p_address text,
  p_date_of_birth date,
  p_home_branch_id uuid
) returns table (customer_id uuid, customer_number text)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_customer_id uuid;
  v_customer_number text;
  v_branch_status text;
  v_branch_name text;
begin
  if not public.has_permission('customer.register') then
    raise exception 'Permission denied: customer.register required';
  end if;

  if not public.is_active_staff() then
    raise exception 'Permission denied: staff account not active';
  end if;

  if not public.can_access_branch(p_home_branch_id) then
    raise exception 'Permission denied: cannot register in branch %', p_home_branch_id;
  end if;

  select status, name into v_branch_status, v_branch_name
    from public.branches where id = p_home_branch_id;

  if v_branch_status is null then
    raise exception 'Branch not found: %', p_home_branch_id;
  end if;
  if v_branch_status <> 'active' then
    raise exception 'Cannot register a customer in an inactive branch';
  end if;

  if p_date_of_birth is null or p_date_of_birth > current_date then
    raise exception 'Date of birth cannot be in the future';
  end if;
  if p_date_of_birth < date '1900-01-01' then
    raise exception 'Date of birth appears invalid';
  end if;

  v_customer_number := public.generate_customer_number();

  insert into public.customers (
    customer_number, full_name, phone, email, address, date_of_birth,
    home_branch_id, registration_branch_id, registered_by, status
  ) values (
    v_customer_number, p_full_name, p_phone, p_email, p_address, p_date_of_birth,
    p_home_branch_id, p_home_branch_id, auth.uid(), 'active'
  )
  returning id into v_customer_id;

  perform public.write_audit_log(
    'register_customer', 'customer', v_customer_id, p_home_branch_id,
    null,
    jsonb_build_object(
      'customer_number', v_customer_number,
      'full_name', p_full_name,
      'home_branch_id', p_home_branch_id
    ),
    jsonb_build_object('registration_branch', v_branch_name),
    'Customer registration'
  );

  return query select v_customer_id, v_customer_number;

exception
  when unique_violation then
    raise exception 'Duplicate customer: phone, email, or customer number already in use';
  when check_violation then
    raise exception 'Customer data failed validation (check phone and email format)';
end;
$$;

grant execute on function
  public.register_customer(text, text, text, text, date, uuid)
  to authenticated;

-- ---- update_customer_profile -------------------------------------------
create or replace function public.update_customer_profile(
  p_customer_id uuid,
  p_full_name text default null,
  p_phone text default null,
  p_email text default null,
  p_address text default null,
  p_date_of_birth date default null,
  p_reason text default null
) returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_customer record;
  v_staff_id uuid;
  v_change record;
begin
  if not public.has_permission('customer.update_profile') then
    raise exception 'Permission denied: customer.update_profile required';
  end if;
  if not public.is_active_staff() then
    raise exception 'Permission denied: staff account not active';
  end if;

  select * into v_customer from public.customers where id = p_customer_id;
  if not found then
    raise exception 'Customer not found';
  end if;

  if not public.is_org_wide()
     and not public.can_access_branch(v_customer.registration_branch_id) then
    raise exception 'Permission denied: profile changes only at the customer''s original registration branch';
  end if;

  select id into v_staff_id from public.staff_profiles where id = auth.uid();

  -- Apply changes
  update public.customers
     set full_name = coalesce(p_full_name, full_name),
         phone = coalesce(p_phone, phone),
         email = coalesce(p_email, email),
         address = coalesce(p_address, address),
         date_of_birth = coalesce(p_date_of_birth, date_of_birth)
   where id = p_customer_id;

  -- Record one change row per changed field
  for v_change in
    select * from (values
      ('full_name',     v_customer.full_name,                 p_full_name),
      ('phone',         v_customer.phone,                     p_phone),
      ('email',         v_customer.email,                     p_email),
      ('address',       v_customer.address,                   p_address),
      ('date_of_birth', v_customer.date_of_birth::text,       p_date_of_birth::text)
    ) as t(field_name, old_val, new_val)
  loop
    if v_change.new_val is not null
       and v_change.new_val is distinct from v_change.old_val then
      insert into public.customer_profile_changes (
        customer_id, field_name, old_value, new_value,
        changed_by, changed_by_staff_id, changed_at_branch_id, reason
      ) values (
        p_customer_id, v_change.field_name, v_change.old_val, v_change.new_val,
        auth.uid(), v_staff_id, v_customer.registration_branch_id, p_reason
      );
    end if;
  end loop;

  perform public.write_audit_log(
    'update_customer_profile', 'customer', p_customer_id,
    v_customer.registration_branch_id,
    jsonb_build_object(
      'full_name', v_customer.full_name,
      'phone', v_customer.phone,
      'email', v_customer.email,
      'address', v_customer.address,
      'date_of_birth', v_customer.date_of_birth
    ),
    jsonb_build_object(
      'full_name', coalesce(p_full_name, v_customer.full_name),
      'phone', coalesce(p_phone, v_customer.phone),
      'email', coalesce(p_email, v_customer.email),
      'address', coalesce(p_address, v_customer.address),
      'date_of_birth', coalesce(p_date_of_birth, v_customer.date_of_birth)
    ),
    null,
    coalesce(p_reason, 'Profile update')
  );

exception
  when unique_violation then
    raise exception 'Duplicate phone or email';
  when check_violation then
    raise exception 'Profile data failed validation (check phone and email format)';
end;
$$;

grant execute on function
  public.update_customer_profile(uuid, text, text, text, text, date, text)
  to authenticated;

-- ---- transfer_customer_home_branch -------------------------------------
create or replace function public.transfer_customer_home_branch(
  p_customer_id uuid,
  p_new_branch_id uuid,
  p_reason text
) returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_customer record;
  v_old_name text;
  v_new_status text;
  v_new_name text;
begin
  if not public.has_permission('customer.transfer_branch') then
    raise exception 'Permission denied: customer.transfer_branch required';
  end if;
  if not public.is_active_staff() then
    raise exception 'Permission denied: staff account not active';
  end if;
  if p_reason is null or length(trim(p_reason)) = 0 then
    raise exception 'Reason is required for home-branch transfer';
  end if;

  select * into v_customer from public.customers where id = p_customer_id;
  if not found then
    raise exception 'Customer not found';
  end if;

  if not public.is_org_wide()
     and not public.can_access_branch(v_customer.home_branch_id) then
    raise exception 'Permission denied: cannot transfer a customer from a branch you cannot access';
  end if;

  if v_customer.home_branch_id = p_new_branch_id then
    raise exception 'Customer is already assigned to this branch';
  end if;

  select status, name into v_new_status, v_new_name
    from public.branches where id = p_new_branch_id;
  if v_new_status is null then
    raise exception 'Target branch not found';
  end if;
  if v_new_status <> 'active' then
    raise exception 'Target branch is not active';
  end if;

  select name into v_old_name
    from public.branches where id = v_customer.home_branch_id;

  update public.customers
     set home_branch_id = p_new_branch_id
   where id = p_customer_id;

  insert into public.customer_profile_changes (
    customer_id, field_name, old_value, new_value,
    changed_by, changed_by_staff_id, changed_at_branch_id, reason
  ) values (
    p_customer_id, 'home_branch_id',
    v_customer.home_branch_id::text, p_new_branch_id::text,
    auth.uid(),
    (select id from public.staff_profiles where id = auth.uid()),
    v_customer.registration_branch_id,
    p_reason
  );

  perform public.write_audit_log(
    'transfer_customer_home_branch', 'customer', p_customer_id,
    p_new_branch_id,
    jsonb_build_object('home_branch_id', v_customer.home_branch_id,
                       'home_branch_name', v_old_name),
    jsonb_build_object('home_branch_id', p_new_branch_id,
                       'home_branch_name', v_new_name),
    null,
    p_reason
  );
end;
$$;

grant execute on function
  public.transfer_customer_home_branch(uuid, uuid, text)
  to authenticated;

-- ---- set_customer_pin --------------------------------------------------
-- Rules:
--   * Caller is either staff with customer.register permission (initial
--     setup during registration), OR the customer themselves.
--   * Staff cannot reset an existing PIN.
--   * PIN must be exactly 6 digits.
--   * Bcrypt cost 10.
create or replace function public.set_customer_pin(
  p_customer_id uuid,
  p_pin text
) returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_customer record;
  v_pin_exists boolean;
  v_pin_hash text;
begin
  select * into v_customer from public.customers where id = p_customer_id;
  if not found then
    raise exception 'Customer not found';
  end if;

  if not (
    (public.has_permission('customer.register')
       and public.is_active_staff()
       and (public.is_org_wide()
            or public.can_access_branch(v_customer.registration_branch_id)))
    or v_customer.auth_user_id = auth.uid()
  ) then
    raise exception 'Permission denied';
  end if;

  if p_pin is null or p_pin !~ '^[0-9]{6}$' then
    raise exception 'PIN must be exactly 6 digits';
  end if;

  select exists (
    select 1 from public.customer_credentials where customer_id = p_customer_id
  ) into v_pin_exists;

  if v_pin_exists and (v_customer.auth_user_id is null
                       or v_customer.auth_user_id <> auth.uid()) then
    raise exception 'PIN already set. Only the customer can reset via the secure reset process.';
  end if;

  v_pin_hash := crypt(p_pin, gen_salt('bf', 10));

  insert into public.customer_credentials (customer_id, pin_hash)
  values (p_customer_id, v_pin_hash)
  on conflict (customer_id) do update
    set pin_hash = excluded.pin_hash,
        pin_updated_at = now(),
        pin_failed_attempts = 0,
        pin_locked_until = null;

  perform public.write_audit_log(
    'set_customer_pin', 'customer', p_customer_id,
    v_customer.registration_branch_id,
    null, null, null,
    'PIN set'
  );
end;
$$;

grant execute on function public.set_customer_pin(uuid, text) to authenticated;

-- ---- verify_customer_pin ----------------------------------------------
-- Customer self only. 5 failures -> 15 minute lockout.
create or replace function public.verify_customer_pin(p_pin text)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_customer_id uuid;
  v_cred record;
begin
  select id into v_customer_id
    from public.customers where auth_user_id = auth.uid();
  if v_customer_id is null then
    raise exception 'Not a customer account';
  end if;

  select * into v_cred
    from public.customer_credentials where customer_id = v_customer_id;
  if not found then
    raise exception 'No PIN set for this customer';
  end if;

  if v_cred.pin_locked_until is not null and v_cred.pin_locked_until > now() then
    raise exception 'PIN locked until %', v_cred.pin_locked_until;
  end if;

  if crypt(p_pin, v_cred.pin_hash) = v_cred.pin_hash then
    update public.customer_credentials
       set pin_failed_attempts = 0,
           pin_locked_until = null,
           pin_last_verified_at = now()
     where customer_id = v_customer_id;
    return true;
  else
    update public.customer_credentials
       set pin_failed_attempts = pin_failed_attempts + 1,
           pin_locked_until = case
             when pin_failed_attempts + 1 >= 5
               then now() + interval '15 minutes'
             else pin_locked_until
           end
     where customer_id = v_customer_id;
    return false;
  end if;
end;
$$;

grant execute on function public.verify_customer_pin(text) to authenticated;

-- ---- claim_customer_account -------------------------------------------
-- Binds the currently authenticated auth.users row to the customer whose
-- email_normalized matches that user's email. Called by the portal after
-- magic-link auth on first login. Uses only trusted data (auth.users.email
-- + customers.email_normalized) — no user-editable metadata.
create or replace function public.claim_customer_account()
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_email text;
  v_customer_id uuid;
  v_existing_auth_id uuid;
begin
  select email into v_user_email
    from auth.users where id = auth.uid();
  if v_user_email is null then
    raise exception 'No authenticated user email';
  end if;

  select id, auth_user_id into v_customer_id, v_existing_auth_id
    from public.customers
    where email_normalized = lower(trim(v_user_email))
    limit 1;

  if v_customer_id is null then
    raise exception 'No customer record matches this email';
  end if;

  if v_existing_auth_id is not null and v_existing_auth_id <> auth.uid() then
    raise exception 'Customer record already linked to a different auth user';
  end if;

  if v_existing_auth_id = auth.uid() then
    return v_customer_id;
  end if;

  update public.customers
     set auth_user_id = auth.uid()
   where id = v_customer_id;

  perform public.write_audit_log(
    'claim_customer_account', 'customer', v_customer_id, null,
    null,
    jsonb_build_object('auth_user_id', auth.uid()),
    null,
    'Customer linked their own auth account'
  );

  return v_customer_id;
end;
$$;

grant execute on function public.claim_customer_account() to authenticated;

-- ---- search_customers -------------------------------------------------
-- Minimal-identification search across all branches, gated by
-- customer.search permission. Does not expose sensitive profile fields
-- beyond what staff need to identify a customer.
create or replace function public.search_customers(p_query text)
returns table (
  customer_id uuid,
  customer_number text,
  full_name text,
  phone text,
  email text,
  home_branch_id uuid,
  home_branch_name text,
  registration_branch_id uuid
)
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.has_permission('customer.search') then
    raise exception 'Permission denied: customer.search required';
  end if;
  if not public.is_active_staff() then
    raise exception 'Permission denied: staff account not active';
  end if;

  if p_query is null or length(trim(p_query)) < 2 then
    return;
  end if;

  return query
  select c.id, c.customer_number, c.full_name, c.phone, c.email,
         c.home_branch_id, b.name, c.registration_branch_id
    from public.customers c
    join public.branches b on b.id = c.home_branch_id
   where c.status <> 'deactivated'
     and (
       c.customer_number ilike '%' || p_query || '%'
       or c.phone ilike '%' || p_query || '%'
       or c.phone_normalized ilike '%' || p_query || '%'
       or c.full_name ilike '%' || p_query || '%'
       or c.email_normalized ilike '%' || lower(p_query) || '%'
     )
   order by c.full_name
   limit 50;
end;
$$;

grant execute on function public.search_customers(text) to authenticated;

-- =====================================================================
-- 9. audit_logs FK to customers
-- =====================================================================
alter table public.audit_logs
  add constraint audit_logs_actor_customer_id_fkey
  foreign key (actor_customer_id) references public.customers(id)
  on delete set null;
