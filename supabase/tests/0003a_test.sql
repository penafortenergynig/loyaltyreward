-- =====================================================================
-- 0003a_test.sql
-- Run: psql "$SUPABASE_DB_URL" -f supabase/tests/0003a_test.sql
-- Entire run is rolled back.
-- =====================================================================

begin;

-- ─────────────────────────────────────────────────────────────────
-- Setup
-- ─────────────────────────────────────────────────────────────────
do $$
declare
  v_super uuid := gen_random_uuid();
  v_branch_a uuid;
  v_customer_id uuid;
  v_customer_auth_id uuid := gen_random_uuid();
begin
  insert into auth.users (id, email, encrypted_password, email_confirmed_at,
                          created_at, updated_at, last_sign_in_at)
  values
    (v_super, 'super3a@test.local', '', now(), now(), now(), now()),
    (v_customer_auth_id, 'cust3a@example.com', '', now(), now(), now(), now());

  insert into public.branches (code, name, address, status)
  values ('T3A', 'Test 3A', 'Addr', 'active') returning id into v_branch_a;

  insert into public.staff_profiles (id, employee_id, full_name, work_email, status)
  values (v_super, 'S3A', 'Super 3A', 'super3a@test.local', 'active');

  insert into public.staff_role_assignments (staff_id, role_id, branch_id)
  values (v_super, (select id from public.roles where code = 'superadmin'), null);

  perform set_config('request.jwt.claims',
    json_build_object('sub', v_super)::text, true);
  perform public.configure_customer_number_settings('T3A', '', 6, 1, 'test');

  select (public.register_customer(
    'Customer 3A', '08050000100', 'cust3a@example.com',
    '1 Test St', '1990-01-01', v_branch_a
  )).customer_id into v_customer_id;

  update public.customers
    set auth_user_id = v_customer_auth_id
    where id = v_customer_id;

  create temp table _ids3a (
    super uuid, customer_id uuid, customer_auth_id uuid, branch_a uuid
  );
  insert into _ids3a values (v_super, v_customer_id, v_customer_auth_id, v_branch_a);
  raise notice 'SETUP OK';
end $$;

-- ─────────────────────────────────────────────────────────────────
-- 1. PIN reset rejected without recent auth
-- ─────────────────────────────────────────────────────────────────
do $$
declare
  v_cust_auth uuid := (select customer_auth_id from _ids3a);
begin
  update auth.users set last_sign_in_at = now() - interval '1 hour'
    where id = v_cust_auth;

  perform set_config('request.jwt.claims',
    json_build_object('sub', v_cust_auth)::text, true);

  begin
    perform public.reset_customer_pin('123456');
    raise exception 'stale session was allowed to reset PIN';
  exception when others then
    if sqlerrm not ilike '%Recent authentication%' then
      raise exception 'unexpected: %', sqlerrm;
    end if;
  end;
  raise notice 'PASS: PIN reset rejected without recent auth';
end $$;

-- ─────────────────────────────────────────────────────────────────
-- 2. PIN reset succeeds with recent auth
-- ─────────────────────────────────────────────────────────────────
do $$
declare
  v_cust_auth uuid := (select customer_auth_id from _ids3a);
begin
  update auth.users set last_sign_in_at = now() - interval '5 minutes'
    where id = v_cust_auth;

  perform set_config('request.jwt.claims',
    json_build_object('sub', v_cust_auth)::text, true);

  perform public.reset_customer_pin('654321');
  raise notice 'PASS: PIN reset succeeds with recent auth';
end $$;

-- ─────────────────────────────────────────────────────────────────
-- 3. PIN reset rate limit (3/hour) enforced
-- ─────────────────────────────────────────────────────────────────
do $$
declare
  v_cust_auth uuid := (select customer_auth_id from _ids3a);
  v_i int;
begin
  -- Already 1 successful reset this hour. Two more to hit 3.
  for v_i in 1..2 loop
    perform set_config('request.jwt.claims',
      json_build_object('sub', v_cust_auth)::text, true);
    perform public.reset_customer_pin('11111' || v_i::text);
  end loop;

  begin
    perform public.reset_customer_pin('999999');
    raise exception '4th attempt was not rate limited';
  exception when others then
    if sqlerrm not ilike '%Too many%' then
      raise exception 'unexpected: %', sqlerrm;
    end if;
  end;
  raise notice 'PASS: PIN reset rate limit enforced';
end $$;

-- ─────────────────────────────────────────────────────────────────
-- 4. Email change initiated, token returned
-- ─────────────────────────────────────────────────────────────────
do $$
declare
  v_super uuid := (select super from _ids3a);
  v_customer uuid := (select customer_id from _ids3a);
  v_token text;
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', v_super)::text, true);

  v_token := public.initiate_customer_email_change(
    v_customer, 'newemail@example.com', 'customer requested change'
  );

  if length(v_token) < 32 then
    raise exception 'token too short';
  end if;

  create temp table _email_change (token text);
  insert into _email_change values (v_token);
  raise notice 'PASS: email change initiated, token returned';
end $$;

-- ─────────────────────────────────────────────────────────────────
-- 5. Pending email is reserved — another customer cannot register with it
-- ─────────────────────────────────────────────────────────────────
do $$
declare
  v_super uuid := (select super from _ids3a);
  v_branch_a uuid := (select branch_a from _ids3a);
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', v_super)::text, true);

  begin
    perform public.register_customer(
      'Poacher', '08050000101', 'newemail@example.com',
      'Addr', '1990-01-01', v_branch_a
    );
    raise exception 'pending email was not reserved';
  exception when others then
    if sqlerrm not ilike '%reserved by a pending%' then
      raise exception 'unexpected: %', sqlerrm;
    end if;
  end;
  raise notice 'PASS: pending email reserved';
end $$;

-- ─────────────────────────────────────────────────────────────────
-- 6. Email change completion requires auth email update first
-- ─────────────────────────────────────────────────────────────────
do $$
declare
  v_token text := (select token from _email_change limit 1);
  v_cust_auth uuid := (select customer_auth_id from _ids3a);
  v_customer uuid := (select customer_id from _ids3a);
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', (select super from _ids3a))::text, true);

  -- Try to complete BEFORE auth.users.email is updated
  begin
    perform public.complete_customer_email_change(v_token);
    raise exception 'completion succeeded without auth email update';
  exception when others then
    if sqlerrm not ilike '%Auth email has not been updated%' then
      raise exception 'unexpected: %', sqlerrm;
    end if;
  end;

  -- Now simulate the edge function updating auth.users.email
  update auth.users set email = 'newemail@example.com'
    where id = v_cust_auth;

  perform public.complete_customer_email_change(v_token);

  if (select email_normalized from public.customers where id = v_customer)
     <> 'newemail@example.com' then
    raise exception 'customer email not updated';
  end if;

  raise notice 'PASS: email change requires auth update, then completes';
end $$;

-- ─────────────────────────────────────────────────────────────────
-- 7. Direct email change blocked for auth-linked customers
-- ─────────────────────────────────────────────────────────────────
do $$
declare
  v_super uuid := (select super from _ids3a);
  v_customer uuid := (select customer_id from _ids3a);
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', v_super)::text, true);

  begin
    perform public.update_customer_profile(
      v_customer, p_email := 'sneaky@example.com', p_reason := 'test'
    );
    raise exception 'direct email change was not blocked';
  exception when others then
    if sqlerrm not ilike '%initiate_customer_email_change%' then
      raise exception 'unexpected: %', sqlerrm;
    end if;
  end;
  raise notice 'PASS: direct email change blocked for auth-linked customers';
end $$;

rollback;

\echo 'All 0003a tests completed successfully (rolled back).'
