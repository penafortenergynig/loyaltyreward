-- =====================================================================
-- 0003a_customer_security_refinements.sql
--
-- Adds:
--   * write_audit_log auto-detects customer actor
--   * current_customer_id() helper
--   * reset_customer_pin() — self-service, recent-auth gated, rate-limited
--   * customer_email_change_requests table + initiate/verify/complete
--   * update_customer_profile: block direct email change for auth-linked
--     customers (must use email change workflow)
--   * register_customer: reject emails reserved by pending change requests
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Update write_audit_log to also populate actor_customer_id when the
--    current JWT belongs to a linked customer.
-- ---------------------------------------------------------------------
create or replace function public.write_audit_log(
  p_action text,
  p_entity_type text,
  p_entity_id uuid default null,
  p_branch_id uuid default null,
  p_before jsonb default null,
  p_after jsonb default null,
  p_metadata jsonb default null,
  p_reason text default null
) returns bigint
language plpgsql
security definer
set search_path = public
as $$
declare
  v_id bigint;
  v_staff_id uuid;
  v_customer_id uuid;
begin
  select id into v_staff_id
    from public.staff_profiles where id = auth.uid();
  select id into v_customer_id
    from public.customers where auth_user_id = auth.uid();

  insert into public.audit_logs (
    actor_user_id, actor_staff_id, actor_customer_id,
    action, entity_type, entity_id, branch_id,
    before_data, after_data, metadata, reason
  ) values (
    auth.uid(), v_staff_id, v_customer_id,
    p_action, p_entity_type, p_entity_id, p_branch_id,
    p_before, p_after, p_metadata, p_reason
  )
  returning id into v_id;
  return v_id;
end;
$$;

-- ---------------------------------------------------------------------
-- 2. current_customer_id() helper — RLS-friendlier than subqueries
-- ---------------------------------------------------------------------
create or replace function public.current_customer_id()
returns uuid
language sql stable security definer set search_path = public
as $$
  select id from public.customers where auth_user_id = auth.uid() limit 1;
$$;

-- ---------------------------------------------------------------------
-- 3. PIN reset (self-service, magic-link authenticated)
-- ---------------------------------------------------------------------
create or replace function public.reset_customer_pin(p_new_pin text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_customer_id uuid;
  v_recent_auth boolean;
  v_attempts int;
begin
  v_customer_id := public.current_customer_id();
  if v_customer_id is null then
    raise exception 'Permission denied: only the customer themselves may reset their PIN';
  end if;

  -- Recent auth: must have signed in within the last 15 minutes.
  select exists(
    select 1 from auth.users
    where id = auth.uid()
      and last_sign_in_at > now() - interval '15 minutes'
  ) into v_recent_auth;
  if not v_recent_auth then
    raise exception 'Recent authentication required. Please sign in again before changing your PIN.';
  end if;

  -- Rate limit: 3 reset attempts per hour per customer.
  select count(*) into v_attempts
    from public.audit_logs
    where actor_customer_id = v_customer_id
      and action in ('reset_customer_pin', 'reset_customer_pin_failed')
      and created_at > now() - interval '1 hour';
  if v_attempts >= 3 then
    perform public.write_audit_log(
      'reset_customer_pin_failed', 'customer', v_customer_id, null,
      null, null,
      jsonb_build_object('reason', 'rate_limit_exceeded'),
      null
    );
    raise exception 'Too many PIN reset attempts. Please try again in an hour.';
  end if;

  if p_new_pin is null or p_new_pin !~ '^[0-9]{6}$' then
    perform public.write_audit_log(
      'reset_customer_pin_failed', 'customer', v_customer_id, null,
      null, null,
      jsonb_build_object('reason', 'invalid_pin_format'),
      null
    );
    raise exception 'PIN must be exactly 6 digits';
  end if;

  insert into public.customer_credentials (customer_id, pin_hash)
  values (v_customer_id, crypt(p_new_pin, gen_salt('bf', 10)))
  on conflict (customer_id) do update
    set pin_hash = excluded.pin_hash,
        pin_updated_at = now(),
        pin_failed_attempts = 0,
        pin_locked_until = null;

  perform public.write_audit_log(
    'reset_customer_pin', 'customer', v_customer_id, null,
    null, null,
    jsonb_build_object('reset_via', 'authenticated_magic_link'),
    'Customer reset their own PIN'
  );
end;
$$;

grant execute on function public.reset_customer_pin(text) to authenticated;

-- ---------------------------------------------------------------------
-- 4. Email change workflow
-- ---------------------------------------------------------------------
create table if not exists public.customer_email_change_requests (
  id uuid primary key default gen_random_uuid(),
  customer_id uuid not null references public.customers(id) on delete cascade,
  old_email text not null,
  new_email text not null,
  new_email_normalized text generated always as (lower(trim(new_email))) stored,
  token_hash text not null unique,
  status text not null default 'pending'
    check (status in ('pending', 'completed', 'cancelled', 'expired')),
  initiated_by_user_id uuid references auth.users(id),
  initiated_by_staff_id uuid references public.staff_profiles(id),
  initiated_at timestamptz not null default now(),
  reason text,
  expires_at timestamptz not null default now() + interval '24 hours',
  completed_at timestamptz,
  cancelled_at timestamptz,
  cancelled_by_user_id uuid references auth.users(id)
);

create index if not exists idx_cecr_customer_status
  on public.customer_email_change_requests (customer_id, status);

-- One pending email change per email address — prevents reservation fights
create unique index if not exists cecr_pending_email_unique
  on public.customer_email_change_requests (new_email_normalized)
  where status = 'pending';

-- One pending request per customer at a time
create unique index if not exists cecr_one_pending_per_customer
  on public.customer_email_change_requests (customer_id)
  where status = 'pending';

alter table public.customer_email_change_requests enable row level security;

create policy cecr_select_self on public.customer_email_change_requests
  for select to authenticated
  using (public.current_customer_id() = customer_id);

create policy cecr_select_staff on public.customer_email_change_requests
  for select to authenticated
  using (
    public.is_active_staff()
    and public.has_permission('customer.view')
    and (
      public.is_org_wide()
      or public.can_access_branch(
        (select registration_branch_id from public.customers where id = customer_id)
      )
    )
  );

revoke insert, update, delete on public.customer_email_change_requests from authenticated;
revoke all on public.customer_email_change_requests from anon;
grant select on public.customer_email_change_requests to authenticated;

-- ---- initiate_customer_email_change -----------------------------------
-- Returns the raw verification token ONCE. Caller (edge function /
-- frontend) is responsible for emailing the token to the new address.
create or replace function public.initiate_customer_email_change(
  p_customer_id uuid,
  p_new_email text,
  p_reason text
) returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  v_customer record;
  v_raw_token text;
  v_token_hash text;
  v_new_norm text;
  v_staff_id uuid;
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

  if v_customer.auth_user_id is null then
    raise exception 'Customer has no auth account yet. Use update_customer_profile for email changes on non-authenticated customers.';
  end if;

  v_new_norm := lower(trim(p_new_email));
  if v_new_norm = v_customer.email_normalized then
    raise exception 'New email is the same as the current email';
  end if;

  if exists (
    select 1 from public.customers
    where email_normalized = v_new_norm and id <> p_customer_id
  ) then
    raise exception 'Email address already belongs to another customer';
  end if;

  if exists (
    select 1 from public.customer_email_change_requests
    where new_email_normalized = v_new_norm and status = 'pending'
  ) then
    raise exception 'Another pending email change already targets this address';
  end if;

  -- Cancel any existing pending request for this customer (typo recovery).
  update public.customer_email_change_requests
     set status = 'cancelled',
         cancelled_at = now(),
         cancelled_by_user_id = auth.uid()
   where customer_id = p_customer_id and status = 'pending';

  v_raw_token := encode(gen_random_bytes(32), 'hex');
  v_token_hash := encode(digest(v_raw_token, 'sha256'), 'hex');

  select id into v_staff_id from public.staff_profiles where id = auth.uid();

  insert into public.customer_email_change_requests (
    customer_id, old_email, new_email, token_hash,
    initiated_by_user_id, initiated_by_staff_id, reason
  ) values (
    p_customer_id, v_customer.email, p_new_email, v_token_hash,
    auth.uid(), v_staff_id, p_reason
  );

  perform public.write_audit_log(
    'initiate_customer_email_change', 'customer', p_customer_id,
    v_customer.registration_branch_id,
    jsonb_build_object('email', v_customer.email),
    jsonb_build_object('pending_email', p_new_email),
    jsonb_build_object('token_expires_in_hours', 24),
    coalesce(p_reason, 'Email change initiated')
  );

  return v_raw_token;
end;
$$;

grant execute on function
  public.initiate_customer_email_change(uuid, text, text)
  to authenticated;

-- ---- verify_email_change_token ----------------------------------------
-- Called by the edge function BEFORE it invokes Supabase Admin API to
-- update auth.users.email. Returns request info; raises if invalid.
create or replace function public.verify_email_change_token(p_token text)
returns table (
  request_id uuid,
  customer_id uuid,
  auth_user_id uuid,
  old_email text,
  new_email text
)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_hash text;
  v_req record;
begin
  if p_token is null or length(p_token) < 16 then
    raise exception 'Invalid token';
  end if;

  v_hash := encode(digest(p_token, 'sha256'), 'hex');

  select * into v_req
    from public.customer_email_change_requests
    where token_hash = v_hash
      and status = 'pending'
      and expires_at > now()
    limit 1;

  if not found then
    raise exception 'Invalid, expired, or already completed email change request';
  end if;

  return query
  select v_req.id, c.id, c.auth_user_id, v_req.old_email, v_req.new_email
    from public.customers c
    where c.id = v_req.customer_id;
end;
$$;

grant execute on function
  public.verify_email_change_token(text)
  to authenticated;

-- ---- complete_customer_email_change -----------------------------------
-- Called AFTER the edge function has updated auth.users.email via the
-- Admin API. Verifies the auth update took effect (defensive check),
-- then updates customers.email + profile change history + audit.
create or replace function public.complete_customer_email_change(p_token text)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_hash text;
  v_req record;
  v_customer record;
  v_auth_email text;
  v_staff_id uuid;
begin
  if p_token is null or length(p_token) < 16 then
    raise exception 'Invalid token';
  end if;

  v_hash := encode(digest(p_token, 'sha256'), 'hex');

  select * into v_req
    from public.customer_email_change_requests
    where token_hash = v_hash
      and status = 'pending'
      and expires_at > now()
    for update
    limit 1;

  if not found then
    raise exception 'Invalid, expired, or already completed email change request';
  end if;

  select * into v_customer from public.customers where id = v_req.customer_id;
  if v_customer.auth_user_id is null then
    raise exception 'Customer no longer has an auth account';
  end if;

  -- Prove the auth update happened before we update the customer record.
  select email into v_auth_email
    from auth.users where id = v_customer.auth_user_id;

  if v_auth_email is null
     or lower(trim(v_auth_email)) <> lower(trim(v_req.new_email)) then
    raise exception 'Auth email has not been updated to % yet. Complete the Supabase Admin API update first.', v_req.new_email;
  end if;

  -- Update customer email
  update public.customers
     set email = v_req.new_email
   where id = v_req.customer_id;

  -- Record profile change
  insert into public.customer_profile_changes (
    customer_id, field_name, old_value, new_value,
    changed_by, changed_by_staff_id, changed_at_branch_id, reason
  ) values (
    v_req.customer_id, 'email', v_req.old_email, v_req.new_email,
    v_req.initiated_by_user_id, v_req.initiated_by_staff_id,
    v_customer.registration_branch_id,
    coalesce(v_req.reason, 'Email change verified')
  );

  update public.customer_email_change_requests
     set status = 'completed',
         completed_at = now()
   where id = v_req.id;

  perform public.write_audit_log(
    'complete_customer_email_change', 'customer', v_req.customer_id,
    v_customer.registration_branch_id,
    jsonb_build_object('email', v_req.old_email),
    jsonb_build_object('email', v_req.new_email),
    null,
    'Email change completed after verification'
  );
end;
$$;

grant execute on function
  public.complete_customer_email_change(text)
  to authenticated;

-- ---------------------------------------------------------------------
-- 5. Update update_customer_profile: block direct email change when the
--    customer has an auth account.
-- ---------------------------------------------------------------------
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

  -- Block direct email changes for auth-linked customers.
  if p_email is not null
     and lower(trim(p_email)) <> v_customer.email_normalized
     and v_customer.auth_user_id is not null then
    raise exception 'Customer has an auth account. Use initiate_customer_email_change() to change email — this keeps Supabase Auth synchronised.';
  end if;

  select id into v_staff_id from public.staff_profiles where id = auth.uid();

  update public.customers
     set full_name = coalesce(p_full_name, full_name),
         phone = coalesce(p_phone, phone),
         email = coalesce(p_email, email),
         address = coalesce(p_address, address),
         date_of_birth = coalesce(p_date_of_birth, date_of_birth)
   where id = p_customer_id;

  for v_change in
    select * from (values
      ('full_name',     v_customer.full_name,           p_full_name),
      ('phone',         v_customer.phone,               p_phone),
      ('email',         v_customer.email,               p_email),
      ('address',       v_customer.address,             p_address),
      ('date_of_birth', v_customer.date_of_birth::text, p_date_of_birth::text)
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

-- ---------------------------------------------------------------------
-- 6. Update register_customer: reject emails reserved by pending change
-- ---------------------------------------------------------------------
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
  v_email_norm text := lower(trim(p_email));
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

  -- Reject emails already reserved by a pending email change request.
  if exists (
    select 1 from public.customer_email_change_requests
    where new_email_normalized = v_email_norm and status = 'pending'
  ) then
    raise exception 'Email address is reserved by a pending email change request';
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
