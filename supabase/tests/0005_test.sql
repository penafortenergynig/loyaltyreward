-- =====================================================================
-- 0005_test.sql  (rolled back)
-- =====================================================================
begin;

-- Setup: superadmin, management, branch ops × 2, loyalty staff, branch manager
do $$
declare
  v_super uuid := gen_random_uuid();
  v_mgmt uuid := gen_random_uuid();
  v_ba uuid := gen_random_uuid();
  v_bb uuid := gen_random_uuid();
  v_loyalty uuid := gen_random_uuid();
  v_bm uuid := gen_random_uuid();
  v_branch_a uuid;
  v_branch_b uuid;
  v_result record;
begin
  insert into auth.users (id, email, encrypted_password, email_confirmed_at, created_at, updated_at)
  values
    (v_super,   'super5@t.local',   '', now(), now(), now()),
    (v_mgmt,    'mgmt5@t.local',    '', now(), now(), now()),
    (v_ba,      'ba5@t.local',      '', now(), now(), now()),
    (v_bb,      'bb5@t.local',      '', now(), now(), now()),
    (v_loyalty, 'loyalty5@t.local', '', now(), now(), now()),
    (v_bm,      'bm5@t.local',      '', now(), now(), now());

  insert into public.branches (code, name, address, status)
  values ('T5A','Branch A','A','active') returning id into v_branch_a;
  insert into public.branches (code, name, address, status)
  values ('T5B','Branch B','B','active') returning id into v_branch_b;

  insert into public.staff_profiles (id, employee_id, full_name, work_email, status)
  values
    (v_super,   'S5',  'Super',     'super5@t.local',   'active'),
    (v_mgmt,    'M5',  'Mgmt',      'mgmt5@t.local',    'active'),
    (v_ba,      'BA5', 'BranchAOps','ba5@t.local',      'active'),
    (v_bb,      'BB5', 'BranchBOps','bb5@t.local',      'active'),
    (v_loyalty, 'L5',  'LoyaltyA',  'loyalty5@t.local', 'active'),
    (v_bm,      'BM5', 'BranchMgrA','bm5@t.local',      'active');

  insert into public.staff_role_assignments (staff_id, role_id, branch_id) values
    (v_super,   (select id from public.roles where code='superadmin'),   null),
    (v_mgmt,    (select id from public.roles where code='management'),   null),
    (v_ba,      (select id from public.roles where code='customer_operations'), v_branch_a),
    (v_bb,      (select id from public.roles where code='customer_operations'), v_branch_b),
    (v_loyalty, (select id from public.roles where code='loyalty_staff'), v_branch_a),
    (v_bm,      (select id from public.roles where code='branch_manager'), v_branch_a);

  perform set_config('request.jwt.claims', json_build_object('sub', v_super)::text, true);
  perform public.configure_customer_number_settings('T5', '', 6, 1, 'test5');

  perform set_config('request.jwt.claims', json_build_object('sub', v_ba)::text, true);
  select * into v_result from public.register_customer(
    'Cust 5', '08050000500', 'c5@t.local', '1 Test St', '1990-01-01', v_branch_a);

  perform set_config('request.jwt.claims', json_build_object('sub', v_super)::text, true);
  perform public.set_branch_reward_rate(v_branch_a, 2.0, now() - interval '100 days', 'init');
  perform public.set_branch_reward_rate(v_branch_b, 1.0, now() - interval '100 days', 'init');

  create temp table _ids5 (super uuid, mgmt uuid, ba uuid, bb uuid,
                           loyalty uuid, bm uuid, branch_a uuid, branch_b uuid, cust uuid);
  insert into _ids5 values (v_super, v_mgmt, v_ba, v_bb, v_loyalty, v_bm,
                            v_branch_a, v_branch_b, v_result.customer_id);
  raise notice 'SETUP OK';
end $$;

-- ─────────────────────────────────────────────────────────────────
-- 1. Purchase at 2% on 100,000 → reward 2000; wallet 2000
-- ─────────────────────────────────────────────────────────────────
do $$
declare v_ba uuid; v_bra uuid; v_cust uuid;
begin
  select ba, branch_a, cust into v_ba, v_bra, v_cust from _ids5;
  perform set_config('request.jwt.claims', json_build_object('sub', v_ba)::text, true);
  perform public.record_purchase(v_cust, v_bra, 'R5-0001',
    now() - interval '1 hour', 100000.00, 0.00, null);
  if (select balance from public.branch_wallet_balances
      where customer_id = v_cust and branch_id = v_bra) <> 2000.00 then
    raise exception 'wallet should be 2000';
  end if;
  raise notice 'PASS: purchase at 2%% → wallet 2000';
end $$;

-- ─────────────────────────────────────────────────────────────────
-- 2. Purchase WITH redemption — one atomic operation
--    gross=10,000, redeemed=3,000 → eligible=7,000, reward=140
--    wallet: 2000 - 3000 + 140 = need more wallet first
-- ─────────────────────────────────────────────────────────────────
do $$
declare v_ba uuid; v_bra uuid; v_cust uuid; v_res record;
begin
  select ba, branch_a, cust into v_ba, v_bra, v_cust from _ids5;
  perform set_config('request.jwt.claims', json_build_object('sub', v_ba)::text, true);

  -- Top up wallet to cover redemption
  perform set_config('request.jwt.claims',
    json_build_object('sub', (select super from _ids5))::text, true);
  perform public.adjust_reward(v_cust, v_bra, 1500.00, 'credit', 'setup');

  perform set_config('request.jwt.claims', json_build_object('sub', v_ba)::text, true);
  select * into v_res from public.record_purchase(
    v_cust, v_bra, 'R5-REDEEM-1',
    now() - interval '1 hour',
    10000.00, 3000.00, null
  );

  if v_res.reward_amount <> 140.00 then
    raise exception 'reward should be 140 (7000 × 2%%), got %', v_res.reward_amount;
  end if;

  -- Wallet: 3500 - 3000 + 140 = 640
  if (select balance from public.branch_wallet_balances
      where customer_id = v_cust and branch_id = v_bra) <> 640.00 then
    raise exception 'wallet should be 640, got %',
      (select balance from public.branch_wallet_balances
       where customer_id = v_cust and branch_id = v_bra);
  end if;

  -- Redemption recorded and linked to purchase
  if not exists (
    select 1 from public.redemptions
    where purchase_id = v_res.purchase_id and amount = 3000.00
  ) then
    raise exception 'redemption record missing or not linked';
  end if;

  -- Two ledger entries: redemption (-3000) and credit (+140)
  if (select count(*) from public.reward_transactions
      where source_purchase_id = v_res.purchase_id) <> 2 then
    raise exception 'expected 2 ledger entries';
  end if;

  raise notice 'PASS: redemption inline at point of sale';
end $$;

-- ─────────────────────────────────────────────────────────────────
-- 3. Redemption exceeds wallet balance → rejected, purchase not created
-- ─────────────────────────────────────────────────────────────────
do $$
declare v_ba uuid; v_bra uuid; v_cust uuid; v_before int;
begin
  select ba, branch_a, cust into v_ba, v_bra, v_cust from _ids5;
  perform set_config('request.jwt.claims', json_build_object('sub', v_ba)::text, true);

  select count(*) into v_before from public.purchases where customer_id = v_cust;

  begin
    perform public.record_purchase(v_cust, v_bra, 'R5-INSUFF',
      now() - interval '1 hour', 10000.00, 5000.00, null);
    raise exception 'insufficient wallet accepted';
  exception when others then
    if sqlerrm not ilike '%Insufficient wallet%' then
      raise exception 'unexpected: %', sqlerrm;
    end if;
  end;

  if (select count(*) from public.purchases where customer_id = v_cust) <> v_before then
    raise exception 'purchase was created despite failed redemption';
  end if;
  raise notice 'PASS: insufficient wallet blocks redemption (purchase rolled back)';
end $$;

-- ─────────────────────────────────────────────────────────────────
-- 4. Refund uses ORIGINAL rate, not current
-- ─────────────────────────────────────────────────────────────────
do $$
declare v_super uuid; v_loyalty uuid; v_bra uuid; v_cust uuid;
        v_pid uuid; v_rid uuid; v_ref record;
begin
  select super, loyalty, branch_a, cust into v_super, v_loyalty, v_bra, v_cust from _ids5;

  -- Bump rate to 10%
  perform set_config('request.jwt.claims', json_build_object('sub', v_super)::text, true);
  perform public.set_branch_reward_rate(v_bra, 10.0, now() + interval '1 second', 'bump');
  perform pg_sleep(2);

  select id into v_pid from public.purchases
    where customer_id = v_cust and receipt_reference = 'R5-0001';

  perform set_config('request.jwt.claims', json_build_object('sub', v_loyalty)::text, true);
  v_rid := public.process_purchase_refund(v_pid, 20000.00, 'verified', 'test');
  select * into v_ref from public.purchase_refunds where id = v_rid;

  if v_ref.calculated_reward_reduction <> 400.00 then
    raise exception 'should be 20000 × 2%% = 400, got %', v_ref.calculated_reward_reduction;
  end if;
  raise notice 'PASS: refund uses original rate';
end $$;

-- ─────────────────────────────────────────────────────────────────
-- 5. Refund shortfall write-off
-- ─────────────────────────────────────────────────────────────────
do $$
declare v_super uuid; v_loyalty uuid; v_bra uuid; v_cust uuid;
        v_pid uuid; v_rid uuid; v_ref record;
begin
  select super, loyalty, branch_a, cust into v_super, v_loyalty, v_bra, v_cust from _ids5;

  -- Set wallet to 250 to force shortfall
  perform set_config('request.jwt.claims', json_build_object('sub', v_super)::text, true);
  update public.branch_wallet_balances set balance = 250.00
    where customer_id = v_cust and branch_id = v_bra;

  select id into v_pid from public.purchases
    where customer_id = v_cust and receipt_reference = 'R5-0001';

  perform set_config('request.jwt.claims', json_build_object('sub', v_loyalty)::text, true);
  v_rid := public.process_purchase_refund(v_pid, 20000.00, 'verified', 'shortfall test');
  select * into v_ref from public.purchase_refunds where id = v_rid;

  if v_ref.calculated_reward_reduction <> 400.00 then raise exception 'calc should be 400'; end if;
  if v_ref.actual_deduction <> 250.00 then raise exception 'actual should be 250'; end if;
  if v_ref.written_off_shortfall <> 150.00 then raise exception 'writeoff should be 150'; end if;

  if (select balance from public.branch_wallet_balances
      where customer_id = v_cust and branch_id = v_bra) <> 0.00 then
    raise exception 'wallet should be 0';
  end if;
  raise notice 'PASS: refund shortfall write-off';
end $$;

-- ─────────────────────────────────────────────────────────────────
-- 6. Cumulative refund limit
-- ─────────────────────────────────────────────────────────────────
do $$
declare v_loyalty uuid; v_cust uuid; v_pid uuid;
begin
  select loyalty, cust into v_loyalty, v_cust from _ids5;
  select id into v_pid from public.purchases
    where customer_id = v_cust and receipt_reference = 'R5-0001';

  perform set_config('request.jwt.claims', json_build_object('sub', v_loyalty)::text, true);
  begin
    -- Cumulative is 40000 so far, +70000 = 110000 > 100000
    perform public.process_purchase_refund(v_pid, 70000.00, 'verified', 'over');
    raise exception 'cumulative limit not enforced';
  exception when others then
    if sqlerrm not ilike '%would exceed original%' then
      raise exception 'unexpected: %', sqlerrm;
    end if;
  end;
  raise notice 'PASS: cumulative refund limit';
end $$;

-- ─────────────────────────────────────────────────────────────────
-- 7. Manual adjustment — credit + branch scope
-- ─────────────────────────────────────────────────────────────────
do $$
declare v_bm uuid; v_bra uuid; v_brb uuid; v_cust uuid;
begin
  select bm, branch_a, branch_b, cust into v_bm, v_bra, v_brb, v_cust from _ids5;
  perform set_config('request.jwt.claims', json_build_object('sub', v_bm)::text, true);

  perform public.adjust_reward(v_cust, v_bra, 100.00, 'credit', 'goodwill', null);

  begin
    perform public.adjust_reward(v_cust, v_brb, 100.00, 'credit', 'cross-branch', null);
    raise exception 'BM adjusted outside branch';
  exception when others then
    if sqlerrm not ilike '%cannot adjust rewards for branch%' then
      raise exception 'unexpected: %', sqlerrm;
    end if;
  end;
  raise notice 'PASS: manual adjustment + BM branch scope';
end $$;

-- ─────────────────────────────────────────────────────────────────
-- 8. Reversal — purchase_credit
-- ─────────────────────────────────────────────────────────────────
do $$
declare v_super uuid; v_ba uuid; v_bra uuid; v_cust uuid;
        v_pid uuid; v_credit_tx bigint;
begin
  select super, ba, branch_a, cust into v_super, v_ba, v_bra, v_cust from _ids5;

  perform set_config('request.jwt.claims', json_build_object('sub', v_ba)::text, true);
  select (public.record_purchase(v_cust, v_bra, 'R5-REV-1',
    now() - interval '1 hour', 50000.00, 0.00, null)).purchase_id into v_pid;

  select id into v_credit_tx from public.reward_transactions
    where source_purchase_id = v_pid and transaction_type = 'purchase_credit';

  perform set_config('request.jwt.claims', json_build_object('sub', v_super)::text, true);
  perform public.reverse_transaction(v_credit_tx, 'recorded in error');

  if (select status from public.purchases where id = v_pid) <> 'reversed' then
    raise exception 'purchase should be reversed';
  end if;

  -- Cannot reverse twice
  begin
    perform public.reverse_transaction(v_credit_tx, 'double');
    raise exception 'double reverse accepted';
  exception when others then
    if sqlerrm not ilike '%already been reversed%' then
      raise exception 'unexpected: %', sqlerrm;
    end if;
  end;

  -- Cannot reverse a reversal
  begin
    perform public.reverse_transaction(
      (select id from public.reward_transactions
       where source_transaction_id = v_credit_tx and transaction_type = 'reversal'),
      'reversal of reversal');
    raise exception 'reversal of reversal accepted';
  exception when others then
    if sqlerrm not ilike '%Cannot reverse a reversal%' then
      raise exception 'unexpected: %', sqlerrm;
    end if;
  end;

  raise notice 'PASS: reversal + guards';
end $$;

-- ─────────────────────────────────────────────────────────────────
-- 9. Ledger reconciliation — no discrepancies
-- ─────────────────────────────────────────────────────────────────
do $$
declare v_super uuid; v_disc record; v_count int := 0;
begin
  select super into v_super from _ids5;
  perform set_config('request.jwt.claims', json_build_object('sub', v_super)::text, true);

  for v_disc in select * from public.reconcile_wallet_balances() loop
    v_count := v_count + 1;
    raise notice 'Discrepancy: cust=% branch=% ledger=% cached=%',
      v_disc.customer_id, v_disc.branch_id, v_disc.ledger_balance, v_disc.cached_balance;
  end loop;
  if v_count > 0 then
    raise exception '% wallet/ledger discrepancies', v_count;
  end if;
  raise notice 'PASS: ledger and wallet reconcile';
end $$;

rollback;
\echo 'All 0005 tests completed successfully (rolled back).'
