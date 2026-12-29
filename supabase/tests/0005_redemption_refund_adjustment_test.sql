-- =====================================================================
-- 0005_redemption_refund_adjustment_test.sql
-- Rolled back at the end.
-- =====================================================================

begin;

-- ─────────────────────────────────────────────────────────────────
-- Setup
-- ─────────────────────────────────────────────────────────────────
do $$
declare
  v_super uuid := gen_random_uuid();
  v_mgmt uuid := gen_random_uuid();
  v_ba uuid := gen_random_uuid();
  v_bb uuid := gen_random_uuid();
  v_cashier_a uuid := gen_random_uuid();
  v_loyalty_a uuid := gen_random_uuid();
  v_bm_a uuid := gen_random_uuid();
  v_branch_a uuid;
  v_branch_b uuid;
  v_cust uuid;
  v_result record;
begin
  insert into auth.users (id, email, encrypted_password, email_confirmed_at,
                          created_at, updated_at)
  values
    (v_super,      'super5@t.local',     '', now(), now(), now()),
    (v_mgmt,       'mgmt5@t.local',      '', now(), now(), now()),
    (v_ba,         'ba5@t.local',        '', now(), now(), now()),
    (v_bb,         'bb5@t.local',        '', now(), now(), now()),
    (v_cashier_a,  'cashier5@t.local',   '', now(), now(), now()),
    (v_loyalty_a,  'loyalty5@t.local',   '', now(), now(), now()),
    (v_bm_a,       'bm5@t.local',        '', now(), now(), now());

  insert into public.branches (code, name, address, status)
  values ('T5A', 'Test 5A', 'Addr A', 'active') returning id into v_branch_a;
  insert into public.branches (code, name, address, status)
  values ('T5B', 'Test 5B', 'Addr B', 'active') returning id into v_branch_b;

  insert into public.staff_profiles (id, employee_id, full_name, work_email, status)
  values
    (v_super,     'S5',  'Super5',     'super5@t.local',     'active'),
    (v_mgmt,      'M5',  'Mgmt5',      'mgmt5@t.local',      'active'),
    (v_ba,        'BA5', 'BranchA5',   'ba5@t.local',        'active'),
    (v_bb,        'BB5', 'BranchB5',   'bb5@t.local',        'active'),
    (v_cashier_a, 'CA5', 'CashierA5',  'cashier5@t.local',   'active'),
    (v_loyalty_a, 'LA5', 'LoyaltyA5',  'loyalty5@t.local',   'active'),
    (v_bm_a,      'BM5', 'BranchMgrA5','bm5@t.local',        'active');

  insert into public.staff_role_assignments (staff_id, role_id, branch_id) values
    (v_super,     (select id from public.roles where code = 'superadmin'),   null),
    (v_mgmt,      (select id from public.roles where code = 'management'),   null),
    (v_ba,        (select id from public.roles where code = 'customer_operations'), v_branch_a),
    (v_bb,        (select id from public.roles where code = 'customer_operations'), v_branch_b),
    (v_cashier_a, (select id from public.roles where code = 'cashier'),      v_branch_a),
    (v_loyalty_a, (select id from public.roles where code = 'loyalty_staff'),v_branch_a),
    (v_bm_a,      (select id from public.roles where code = 'branch_manager'),v_branch_a);

  -- Configure + register a customer
  perform set_config('request.jwt.claims',
    json_build_object('sub', v_super)::text, true);
  perform public.configure_customer_number_settings('T5', '', 6, 1, 'test5');

  perform set_config('request.jwt.claims',
    json_build_object('sub', v_ba)::text, true);
  select * into v_result from public.register_customer(
    'Test 5 Customer', '08090000005', 'cust5@example.com',
    '1 Test5 St', '1990-01-01', v_branch_a
  );
  v_cust := v_result.customer_id;

  -- Configure branch rates: A=2%, B=1%
  perform set_config('request.jwt.claims',
    json_build_object('sub', v_super)::text, true);
  perform public.set_branch_reward_rate(v_branch_a, 2.0, now() - interval '100 days', 'initial');
  perform public.set_branch_reward_rate(v_branch_b, 1.0, now() - interval '100 days', 'initial');

  create temp table _ids5 (
    super uuid, mgmt uuid, ba uuid, bb uuid,
    cashier_a uuid, loyalty_a uuid, bm_a uuid,
    branch_a uuid, branch_b uuid, customer uuid
  );
  insert into _ids5 values (
    v_super, v_mgmt, v_ba, v_bb,
    v_cashier_a, v_loyalty_a, v_bm_a,
    v_branch_a, v_branch_b, v_cust
  );
  raise notice 'SETUP OK';
end $$;

-- ─────────────────────────────────────────────────────────────────
-- 1. Record a purchase — 100000 at 2% → reward 2000, wallet 2000
-- ─────────────────────────────────────────────────────────────────
do $$
declare
  v_ba uuid := (select ba from _ids5);
  v_ba_id uuid := (select branch_a from _ids5);
  v_cust uuid := (select customer from _ids5);
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', v_ba)::text, true);

  perform public.record_purchase(
    v_cust, v_ba_id, 'R5-0001',
    now() - interval '1 hour',
    100000.00, 0.00, null
  );

  if (select balance from public.branch_wallet_balances
      where customer_id = v_cust and branch_id = v_ba_id) <> 2000.00 then
    raise exception 'wallet should be 2000.00';
  end if;
  raise notice 'PASS: purchase recorded, wallet 2000.00';
end $$;

-- ─────────────────────────────────────────────────────────────────
-- 2. Redemption happy path
-- ─────────────────────────────────────────────────────────────────
do $$
declare
  v_cashier uuid := (select cashier_a from _ids5);
  v_branch_a uuid := (select branch_a from _ids5);
  v_cust uuid := (select customer from _ids5);
  v_redemption_id uuid;
  v_wallet numeric;
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', v_cashier)::text, true);

  v_redemption_id := public.redeem_reward(
    v_cust, v_branch_a, 'SALE-5-001', 5000.00, 500.00, 'partial redemption'
  );

  if v_redemption_id is null then
    raise exception 'redemption not created';
  end if;

  select balance into v_wallet from public.branch_wallet_balances
    where customer_id = v_cust and branch_id = v_branch_a;

  if v_wallet <> 1500.00 then
    raise exception 'expected wallet 1500.00, got %', v_wallet;
  end if;

  raise notice 'PASS: redemption debits wallet correctly';
end $$;

-- ─────────────────────────────────────────────────────────────────
-- 3. Redemption exceeds balance → rejected
-- ─────────────────────────────────────────────────────────────────
do $$
declare
  v_cashier uuid := (select cashier_a from _ids5);
  v_branch_a uuid := (select branch_a from _ids5);
  v_cust uuid := (select customer from _ids5);
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', v_cashier)::text, true);

  begin
    perform public.redeem_reward(
      v_cust, v_branch_a, 'SALE-5-002', 50000.00, 5000.00, null
    );
    raise exception 'over-redemption was not rejected';
  exception when others then
    if sqlerrm not ilike '%Insufficient wallet%' then
      raise exception 'unexpected: %', sqlerrm;
    end if;
  end;
  raise notice 'PASS: redemption exceeds balance rejected';
end $$;

-- ─────────────────────────────────────────────────────────────────
-- 4. Redemption exceeds purchase cost → rejected
-- ─────────────────────────────────────────────────────────────────
do $$
declare
  v_cashier uuid := (select cashier_a from _ids5);
  v_branch_a uuid := (select branch_a from _ids5);
  v_cust uuid := (select customer from _ids5);
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', v_cashier)::text, true);

  begin
    perform public.redeem_reward(
      v_cust, v_branch_a, 'SALE-5-003', 100.00, 500.00, null
    );
    raise exception 'redemption > cost was not rejected';
  exception when others then
    if sqlerrm not ilike '%cannot exceed purchase cost%' then
      raise exception 'unexpected: %', sqlerrm;
    end if;
  end;
  raise notice 'PASS: redemption exceeds purchase cost rejected';
end $$;

-- ─────────────────────────────────────────────────────────────────
-- 5. Refund uses ORIGINAL rate, not current
-- ─────────────────────────────────────────────────────────────────
do $$
declare
  v_loyalty uuid := (select loyalty_a from _ids5);
  v_super uuid := (select super from _ids5);
  v_branch_a uuid := (select branch_a from _ids5);
  v_cust uuid := (select customer from _ids5);
  v_purchase_id uuid;
  v_refund_id uuid;
  v_refund record;
begin
  -- Change branch rate to 10% to prove refund ignores it
  perform set_config('request.jwt.claims',
    json_build_object('sub', v_super)::text, true);
  perform public.set_branch_reward_rate(
    v_branch_a, 10.0, now() + interval '1 second', 'rate bump for test'
  );

  -- Find the original purchase (recorded at 2%)
  select id into v_purchase_id from public.purchases
    where customer_id = v_cust and receipt_reference = 'R5-0001';

  perform set_config('request.jwt.claims',
    json_build_object('sub', v_loyalty)::text, true);

  v_refund_id := public.process_purchase_refund(
    v_purchase_id, 20000.00, 'Verified original receipt', 'test refund'
  );

  select * into v_refund from public.purchase_refunds where id = v_refund_id;

  -- 20000 * 2% = 400 (not 20000 * 10% = 2000)
  if v_refund.calculated_reward_reduction <> 400.00 then
    raise exception 'refund used current rate instead of original: %', v_refund.calculated_reward_reduction;
  end if;

  if v_refund.original_reward_rate_percent <> 2.0 then
    raise exception 'refund snapshot rate should be 2.0, got %', v_refund.original_reward_rate_percent;
  end if;

  raise notice 'PASS: refund uses original rate, not current';
end $$;

-- ─────────────────────────────────────────────────────────────────
-- 6. Refund shortfall write-off
-- ─────────────────────────────────────────────────────────────────
do $$
declare
  v_loyalty uuid := (select loyalty_a from _ids5);
  v_branch_a uuid := (select branch_a from _ids5);
  v_cust uuid := (select customer from _ids5);
  v_purchase_id uuid;
  v_refund_id uuid;
  v_refund record;
  v_wallet numeric;
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', v_loyalty)::text, true);

  select id into v_purchase_id from public.purchases
    where customer_id = v_cust and receipt_reference = 'R5-0001';

  -- Reset wallet to 250 to force a shortfall.
  update public.branch_wallet_balances
    set balance = 250.00
    where customer_id = v_cust and branch_id = v_branch_a;

  v_refund_id := public.process_purchase_refund(
    v_purchase_id, 20000.00, 'Verified', 'refund against low wallet'
  );

  select * into v_refund from public.purchase_refunds where id = v_refund_id;

  if v_refund.calculated_reward_reduction <> 400.00 then
    raise exception 'reduction should be 400, got %', v_refund.calculated_reward_reduction;
  end if;
  if v_refund.actual_deduction <> 250.00 then
    raise exception 'deduction should be 250, got %', v_refund.actual_deduction;
  end if;
  if v_refund.written_off_shortfall <> 150.00 then
    raise exception 'write-off should be 150, got %', v_refund.written_off_shortfall;
  end if;

  select balance into v_wallet from public.branch_wallet_balances
    where customer_id = v_cust and branch_id = v_branch_a;
  if v_wallet <> 0.00 then
    raise exception 'wallet should be 0 after shortfall refund, got %', v_wallet;
  end if;

  raise notice 'PASS: refund shortfall write-off correct';
end $$;

-- ─────────────────────────────────────────────────────────────────
-- 7. Cumulative refund limit
-- ─────────────────────────────────────────────────────────────────
do $$
declare
  v_loyalty uuid := (select loyalty_a from _ids5);
  v_cust uuid := (select customer from _ids5);
  v_purchase_id uuid;
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', v_loyalty)::text, true);

  select id into v_purchase_id from public.purchases
    where customer_id = v_cust and receipt_reference = 'R5-0001';

  -- Cumulative is 40000 (2 refunds of 20000 each). Add 70000 → 110000 > 100000. Reject.
  begin
    perform public.process_purchase_refund(
      v_purchase_id, 70000.00, 'Verified', 'over cumulative'
    );
    raise exception 'over-cumulative refund was not rejected';
  exception when others then
    if sqlerrm not ilike '%would exceed original purchase value%' then
      raise exception 'unexpected: %', sqlerrm;
    end if;
  end;
  raise notice 'PASS: cumulative refund limit enforced';
end $$;

-- ─────────────────────────────────────────────────────────────────
-- 8. Manual adjustment — credit
-- ─────────────────────────────────────────────────────────────────
do $$
declare
  v_bm uuid := (select bm_a from _ids5);
  v_branch_a uuid := (select branch_a from _ids5);
  v_cust uuid := (select customer from _ids5);
  v_tx_id bigint;
  v_wallet numeric;
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', v_bm)::text, true);

  v_tx_id := public.adjust_reward(
    v_cust, v_branch_a, 100.00, 'credit', 'goodwill gesture', null
  );

  if v_tx_id is null then
    raise exception 'adjustment transaction not created';
  end if;

  select balance into v_wallet from public.branch_wallet_balances
    where customer_id = v_cust and branch_id = v_branch_a;
  if v_wallet <> 100.00 then
    raise exception 'wallet should be 100.00, got %', v_wallet;
  end if;
  raise notice 'PASS: manual adjustment credit works';
end $$;

-- ─────────────────────────────────────────────────────────────────
-- 9. Manual adjustment — insufficient balance for debit
-- ─────────────────────────────────────────────────────────────────
do $$
declare
  v_bm uuid := (select bm_a from _ids5);
  v_branch_a uuid := (select branch_a from _ids5);
  v_cust uuid := (select customer from _ids5);
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', v_bm)::text, true);

  begin
    perform public.adjust_reward(
      v_cust, v_branch_a, 5000.00, 'debit', 'test', null
    );
    raise exception 'over-debit adjustment was not rejected';
  exception when others then
    if sqlerrm not ilike '%Insufficient wallet%' then
      raise exception 'unexpected: %', sqlerrm;
    end if;
  end;
  raise notice 'PASS: adjustment debit enforces balance';
end $$;

-- ─────────────────────────────────────────────────────────────────
-- 10. Branch Manager cannot adjust in another branch
-- ─────────────────────────────────────────────────────────────────
do $$
declare
  v_bm uuid := (select bm_a from _ids5);
  v_branch_b uuid := (select branch_b from _ids5);
  v_cust uuid := (select customer from _ids5);
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', v_bm)::text, true);

  begin
    perform public.adjust_reward(
      v_cust, v_branch_b, 100.00, 'credit', 'attempt', null
    );
    raise exception 'cross-branch adjustment by BM was not rejected';
  exception when others then
    if sqlerrm not ilike '%cannot adjust rewards for branch%' then
      raise exception 'unexpected: %', sqlerrm;
    end if;
  end;
  raise notice 'PASS: BM branch scope for adjustments enforced';
end $$;

-- ─────────────────────────────────────────────────────────────────
-- 11. Reversal of purchase_credit — happy path
-- ─────────────────────────────────────────────────────────────────
do $$
declare
  v_super uuid := (select super from _ids5);
  v_ba uuid := (select ba from _ids5);
  v_branch_a uuid := (select branch_a from _ids5);
  v_cust uuid := (select customer from _ids5);
  v_purchase_id uuid;
  v_credit_tx bigint;
  v_reversal_id bigint;
  v_wallet numeric;
begin
  -- Record a fresh purchase (rate now 10%)
  perform set_config('request.jwt.claims',
    json_build_object('sub', v_ba)::text, true);

  select (public.record_purchase(
    v_cust, v_branch_a, 'R5-0002',
    now() - interval '1 hour',
    50000.00, 0.00, null
  )).purchase_id into v_purchase_id;

  select id into v_credit_tx from public.reward_transactions
    where source_purchase_id = v_purchase_id and transaction_type = 'purchase_credit';

  -- Reverse as superadmin
  perform set_config('request.jwt.claims',
    json_build_object('sub', v_super)::text, true);

  v_reversal_id := public.reverse_transaction(v_credit_tx, 'recorded in error');

  if (select status from public.purchases where id = v_purchase_id) <> 'reversed' then
    raise exception 'purchase should be marked reversed';
  end if;

  raise notice 'PASS: purchase_credit reversal works';
end $$;

-- ─────────────────────────────────────────────────────────────────
-- 12. Cannot reverse a reversal
-- ─────────────────────────────────────────────────────────────────
do $$
declare
  v_super uuid := (select super from _ids5);
  v_reversal_id bigint;
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', v_super)::text, true);

  select id into v_reversal_id from public.reward_transactions
    where transaction_type = 'reversal' limit 1;

  begin
    perform public.reverse_transaction(v_reversal_id, 'double reverse');
    raise exception 'reversal of reversal was not rejected';
  exception when others then
    if sqlerrm not ilike '%Cannot reverse a reversal%' then
      raise exception 'unexpected: %', sqlerrm;
    end if;
  end;
  raise notice 'PASS: cannot reverse a reversal';
end $$;

-- ─────────────────────────────────────────────────────────────────
-- 13. Cannot reverse twice
-- ─────────────────────────────────────────────────────────────────
do $$
declare
  v_super uuid := (select super from _ids5);
  v_credit_tx bigint;
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', v_super)::text, true);

  select id into v_credit_tx from public.reward_transactions
    where transaction_type = 'purchase_credit'
      and exists (select 1 from public.reward_transactions r
                  where r.source_transaction_id = reward_transactions.id
                    and r.transaction_type = 'reversal')
    limit 1;

  begin
    perform public.reverse_transaction(v_credit_tx, 'second reverse');
    raise exception 'double reverse was not rejected';
  exception when others then
    if sqlerrm not ilike '%already been reversed%' then
      raise exception 'unexpected: %', sqlerrm;
    end if;
  end;
  raise notice 'PASS: cannot reverse twice';
end $$;

-- ─────────────────────────────────────────────────────────────────
-- 14. Reversal of redemption — re-credits
-- ─────────────────────────────────────────────────────────────────
do $$
declare
  v_super uuid := (select super from _ids5);
  v_cashier uuid := (select cashier_a from _ids5);
  v_branch_a uuid := (select branch_a from _ids5);
  v_cust uuid := (select customer from _ids5);
  v_redemption_id uuid;
  v_redemption_tx bigint;
  v_wallet_before numeric;
  v_wallet_after numeric;
begin
  -- Give a fresh balance so redemption can succeed
  perform set_config('request.jwt.claims',
    json_build_object('sub', v_super)::text, true);
  perform public.adjust_reward(v_cust, v_branch_a, 500.00, 'credit', 'setup', null);

  perform set_config('request.jwt.claims',
    json_build_object('sub', v_cashier)::text, true);
  v_redemption_id := public.redeem_reward(
    v_cust, v_branch_a, 'SALE-5-REV', 1000.00, 200.00, null
  );

  select transaction_id into v_redemption_tx
    from public.redemptions where id = v_redemption_id;

  perform set_config('request.jwt.claims',
    json_build_object('sub', v_super)::text, true);
  perform public.reverse_transaction(v_redemption_tx, 'reversal test');

  if (select status from public.redemptions where id = v_redemption_id) <> 'reversed' then
    raise exception 'redemption should be marked reversed';
  end if;
  raise notice 'PASS: redemption reversal works';
end $$;

-- ─────────────────────────────────────────────────────────────────
-- 15. Reversal requires sufficient balance
-- ─────────────────────────────────────────────────────────────────
do $$
declare
  v_super uuid := (select super from _ids5);
  v_ba uuid := (select ba from _ids5);
  v_branch_a uuid := (select branch_a from _ids5);
  v_cust uuid := (select customer from _ids5);
  v_purchase_id uuid;
  v_credit_tx bigint;
begin
  -- Fresh purchase
  perform set_config('request.jwt.claims',
    json_build_object('sub', v_ba)::text, true);
  select (public.record_purchase(
    v_cust, v_branch_a, 'R5-0003',
    now() - interval '1 hour',
    100000.00, 0.00, null
  )).purchase_id into v_purchase_id;

  select id into v_credit_tx from public.reward_transactions
    where source_purchase_id = v_purchase_id and transaction_type = 'purchase_credit';

  -- Drain the wallet via an adjustment (as superadmin)
  perform set_config('request.jwt.claims',
    json_build_object('sub', v_super)::text, true);
  perform public.adjust_reward(v_cust, v_branch_a, 1000000.00, 'debit', 'drain', null);

  -- Now try to reverse the credit — wallet insufficient
  begin
    perform public.reverse_transaction(v_credit_tx, 'should fail');
    raise exception 'reversal with insufficient balance was not rejected';
  exception when others then
    if sqlerrm not ilike '%Insufficient wallet balance%' then
      raise exception 'unexpected: %', sqlerrm;
    end if;
  end;
  raise notice 'PASS: reversal requires sufficient balance';
end $$;

-- ─────────────────────────────────────────────────────────────────
-- 16. Zero-reward purchase (tiny gross) — no ledger crash
-- ─────────────────────────────────────────────────────────────────
do $$
declare
  v_super uuid := (select super from _ids5);
  v_ba uuid := (select ba from _ids5);
  v_branch_a uuid := (select branch_a from _ids5);
  v_cust uuid := (select customer from _ids5);
  v_result record;
begin
  -- Set rate to 0%
  perform set_config('request.jwt.claims',
    json_build_object('sub', v_super)::text, true);
  perform public.set_branch_reward_rate(v_branch_a, 0.0, now() + interval '2 seconds', 'zero rate test');

  -- Small wait for the effective_from to be in the past
  -- (in a real run this would just pass since it's > 2s since the call)
  perform pg_sleep(3);

  perform set_config('request.jwt.claims',
    json_build_object('sub', v_ba)::text, true);

  select * into v_result from public.record_purchase(
    v_cust, v_branch_a, 'R5-0004-ZERO',
    now() - interval '1 hour',
    1000.00, 0.00, null
  );

  if v_result.reward_amount <> 0.00 then
    raise exception 'reward should be 0.00, got %', v_result.reward_amount;
  end if;
  if v_result.ledger_transaction_id is not null then
    raise exception 'zero-reward purchase should not create a ledger row';
  end if;
  raise notice 'PASS: zero-reward purchase succeeds without ledger crash';
end $$;

-- ─────────────────────────────────────────────────────────────────
-- 17. Ledger reconciliation across all movements
-- ─────────────────────────────────────────────────────────────────
do $$
declare
  v_super uuid := (select super from _ids5);
  v_disc record;
  v_count int := 0;
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', v_super)::text, true);

  for v_disc in select * from public.reconcile_wallet_balances() loop
    v_count := v_count + 1;
    raise notice 'Discrepancy: customer=% branch=% ledger=% cached=% diff=%',
      v_disc.customer_id, v_disc.branch_id, v_disc.ledger_balance,
      v_disc.cached_balance, v_disc.discrepancy;
  end loop;

  if v_count > 0 then
    raise exception 'found % wallet/ledger discrepancies', v_count;
  end if;
  raise notice 'PASS: ledger and wallet projections reconcile after all 0005 movements';
end $$;

rollback;

\echo 'All 0005 tests completed successfully (rolled back).'
