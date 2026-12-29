-- =====================================================================
-- 0004a_record_purchase_guard.sql
--
-- Corrections to 0004 identified during review.
--
-- 1. record_purchase rejects rewards_redeemed_amount > 0 until 0005.
--    A purchase must not reduce its eligible reward-earning amount
--    based on rewards that have not actually been debited.
--
-- 2. Wallet concurrency lock: both record_purchase and sync_wallet_balance
--    now acquire the same transaction-scoped advisory lock on
--    (customer_id, branch_id) before touching the ledger or projection.
--    This closes a race where sync_wallet_balance could overwrite a
--    concurrent record_purchase's projection update with a stale sum.
--
-- 3. reconcile_ledger_integrity() detects structural ledger issues
--    (missing / duplicate / orphan / amount-mismatch purchase credits),
--    not only sum differences.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. lock_wallet helper (advisory, transaction-scoped)
-- ---------------------------------------------------------------------
create or replace function public.lock_wallet(
  p_customer_id uuid,
  p_branch_id uuid
) returns void
language sql
security definer
set search_path = public
as $$
  select pg_advisory_xact_lock(
    hashtext('wallet:' || p_customer_id::text || ':' || p_branch_id::text)::bigint
  );
$$;

revoke execute on function public.lock_wallet(uuid, uuid) from public;

-- ---------------------------------------------------------------------
-- 2. record_purchase — with rewards_redeemed_amount guard + advisory lock
-- ---------------------------------------------------------------------
create or replace function public.record_purchase(
  p_customer_id uuid,
  p_branch_id uuid,
  p_receipt_reference text,
  p_actual_purchase_at timestamptz,
  p_gross_amount numeric,
  p_rewards_redeemed_amount numeric,
  p_authorisation_id uuid default null
) returns table (
  purchase_id uuid,
  reward_amount numeric,
  ledger_transaction_id bigint
)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_customer record;
  v_branch_status text;
  v_rate numeric;
  v_reward numeric;
  v_purchase_id uuid;
  v_ledger_id bigint;
  v_auth record;
  v_branch_wallet_before numeric;
  v_branch_wallet_after numeric;
begin
  -- ── Permission checks ─────────────────────────────────────────────
  if not public.has_permission('purchase.record') then
    raise exception 'Permission denied: purchase.record required';
  end if;
  if not public.is_active_staff() then
    raise exception 'Permission denied: staff account not active';
  end if;
  if not public.can_access_branch(p_branch_id) then
    raise exception 'Permission denied: cannot record purchase for branch %', p_branch_id;
  end if;

  -- ── Input validation ──────────────────────────────────────────────
  if p_receipt_reference is null or length(trim(p_receipt_reference)) = 0 then
    raise exception 'Receipt reference is required';
  end if;
  if p_gross_amount is null or p_gross_amount <= 0 then
    raise exception 'Gross amount must be greater than zero';
  end if;
  if p_rewards_redeemed_amount is null or p_rewards_redeemed_amount < 0 then
    raise exception 'Rewards redeemed amount must be >= 0';
  end if;
  if p_rewards_redeemed_amount > p_gross_amount then
    raise exception 'Rewards redeemed cannot exceed gross amount';
  end if;

  -- ── Guard: redemption is not yet implemented ──────────────────────
  -- A purchase must not reduce its eligible reward-earning amount
  -- based on rewards that have not actually been debited. The wallet
  -- debit for redemption will be implemented in migration 0005 via
  -- the cashier workflow.
  if p_rewards_redeemed_amount > 0 then
    raise exception 'Rewards redemption is not yet implemented. '
      'Record the purchase with rewards_redeemed_amount = 0; '
      'redemption will be processed through the cashier workflow in migration 0005.';
  end if;

  -- ── 72-hour deadline (strict elapsed-time) ────────────────────────
  if p_actual_purchase_at is null then
    raise exception 'Actual purchase timestamp is required';
  end if;
  if p_actual_purchase_at > now() + interval '5 minutes' then
    raise exception 'Purchase timestamp is in the future';
  end if;
  if now() - p_actual_purchase_at > interval '72 hours' then
    raise exception 'Receipt submission deadline exceeded. Receipts must be submitted within 72 hours of purchase.';
  end if;

  -- ── Lookups ───────────────────────────────────────────────────────
  select * into v_customer from public.customers where id = p_customer_id;
  if not found then
    raise exception 'Customer not found';
  end if;
  if v_customer.status <> 'active' then
    raise exception 'Customer is not active';
  end if;

  select status into v_branch_status from public.branches where id = p_branch_id;
  if v_branch_status is null then
    raise exception 'Branch not found';
  end if;
  if v_branch_status <> 'active' then
    raise exception 'Cannot record purchase for inactive branch';
  end if;

  -- ── Cross-branch vs same-branch gate ──────────────────────────────
  if v_customer.home_branch_id = p_branch_id then
    if p_authorisation_id is not null then
      raise exception 'Same-branch purchase must not supply an authorisation_id';
    end if;
  else
    if p_authorisation_id is null then
      raise exception 'Cross-branch purchase requires an approved authorisation. Call request_cross_branch_purchase() first, then record_purchase() with the approved authorisation_id.';
    end if;

    select * into v_auth
      from public.purchase_authorisations
      where id = p_authorisation_id
      for update;

    if not found then
      raise exception 'Authorisation not found';
    end if;
    if v_auth.status <> 'approved' then
      raise exception 'Authorisation is not approved (status: %)', v_auth.status;
    end if;
    if v_auth.customer_id <> p_customer_id then
      raise exception 'Authorisation is for a different customer';
    end if;
    if v_auth.purchasing_branch_id <> p_branch_id then
      raise exception 'Authorisation is for a different purchasing branch';
    end if;
    if v_auth.receipt_reference <> p_receipt_reference then
      raise exception 'Authorisation is for a different receipt reference';
    end if;
    if v_auth.gross_amount <> p_gross_amount then
      raise exception 'Authorisation is for a different gross amount';
    end if;
    if v_auth.rewards_redeemed_amount <> p_rewards_redeemed_amount then
      raise exception 'Authorisation is for a different rewards redeemed amount';
    end if;
    if v_auth.actual_purchase_at <> p_actual_purchase_at then
      raise exception 'Authorisation is for a different purchase timestamp';
    end if;

    if exists (select 1 from public.purchases where authorisation_id = p_authorisation_id) then
      raise exception 'Authorisation has already been used to record a purchase';
    end if;
  end if;

  -- ── Wallet concurrency lock ───────────────────────────────────────
  -- Serialises all wallet-affecting operations on this (customer, branch).
  -- Ensures the audit wallet_before/wallet_after values are accurate and
  -- that sync_wallet_balance cannot race with this transaction.
  perform public.lock_wallet(p_customer_id, p_branch_id);

  -- ── Fetch the rate snapshot ───────────────────────────────────────
  -- Rate is looked up by actual_purchase_at (purchase-time rate).
  -- See Part 2 item 2 for the interpretation and the outstanding question.
  v_rate := public.get_active_reward_rate(p_branch_id, p_actual_purchase_at);

  -- ── Insert purchase (reward_amount and eligible_amount are generated) ─
  insert into public.purchases (
    customer_id, branch_id, receipt_reference, actual_purchase_at,
    gross_amount, rewards_redeemed_amount, reward_rate_percent,
    recorded_by, authorisation_id, status
  ) values (
    p_customer_id, p_branch_id, p_receipt_reference, p_actual_purchase_at,
    p_gross_amount, p_rewards_redeemed_amount, v_rate,
    auth.uid(), p_authorisation_id, 'active'
  )
  returning id, reward_amount into v_purchase_id, v_reward;

  -- ── Ledger credit ─────────────────────────────────────────────────
  insert into public.reward_transactions (
    customer_id, branch_id, transaction_type, amount,
    source_purchase_id, actor_user_id, actor_staff_id,
    reason, metadata
  ) values (
    p_customer_id, p_branch_id, 'purchase_credit', v_reward,
    v_purchase_id, auth.uid(),
    (select id from public.staff_profiles where id = auth.uid()),
    'Purchase reward credit',
    jsonb_build_object(
      'receipt_reference', p_receipt_reference,
      'gross_amount', p_gross_amount,
      'rewards_redeemed_amount', p_rewards_redeemed_amount,
      'reward_rate_percent', v_rate
    )
  )
  returning id into v_ledger_id;

  -- ── Wallet projection update ──────────────────────────────────────
  select balance into v_branch_wallet_before
    from public.branch_wallet_balances
    where customer_id = p_customer_id and branch_id = p_branch_id;

  insert into public.branch_wallet_balances (
    customer_id, branch_id, balance, last_transaction_id
  ) values (
    p_customer_id, p_branch_id, v_reward, v_ledger_id
  )
  on conflict (customer_id, branch_id) do update
    set balance = branch_wallet_balances.balance + excluded.balance,
        last_transaction_id = excluded.last_transaction_id,
        updated_at = now();

  select balance into v_branch_wallet_after
    from public.branch_wallet_balances
    where customer_id = p_customer_id and branch_id = p_branch_id;

  -- ── Audit ─────────────────────────────────────────────────────────
  perform public.write_audit_log(
    'record_purchase', 'purchase', v_purchase_id, p_branch_id,
    null,
    jsonb_build_object(
      'customer_id', p_customer_id,
      'receipt_reference', p_receipt_reference,
      'gross_amount', p_gross_amount,
      'rewards_redeemed_amount', p_rewards_redeemed_amount,
      'eligible_amount', p_gross_amount - p_rewards_redeemed_amount,
      'reward_rate_percent', v_rate,
      'reward_amount', v_reward,
      'wallet_before', v_branch_wallet_before,
      'wallet_after', v_branch_wallet_after,
      'authorisation_id', p_authorisation_id
    ),
    jsonb_build_object('ledger_transaction_id', v_ledger_id),
    'Purchase recorded'
  );

  return query select v_purchase_id, v_reward, v_ledger_id;

exception
  when unique_violation then
    raise exception 'Duplicate receipt: this receipt reference has already been recorded for this branch';
end;
$$;

grant execute on function
  public.record_purchase(uuid, uuid, text, timestamptz, numeric, numeric, uuid)
  to authenticated;

-- ---------------------------------------------------------------------
-- 3. sync_wallet_balance — with advisory lock
-- ---------------------------------------------------------------------
create or replace function public.sync_wallet_balance(
  p_customer_id uuid,
  p_branch_id uuid
) returns numeric
language plpgsql
security definer
set search_path = public
as $$
declare
  v_ledger_sum numeric(14,2);
  v_last_tx bigint;
begin
  if not public.has_permission('wallet.reconcile') then
    raise exception 'Permission denied: wallet.reconcile required';
  end if;
  if not public.is_active_staff() then
    raise exception 'Permission denied: staff account not active';
  end if;

  -- Acquire the same advisory lock used by record_purchase (and, later,
  -- by redemption/refund/adjustment). This serialises the ledger sum
  -- read with any concurrent wallet mutation.
  perform public.lock_wallet(p_customer_id, p_branch_id);

  select coalesce(sum(amount), 0), max(id)
    into v_ledger_sum, v_last_tx
    from public.reward_transactions
    where customer_id = p_customer_id and branch_id = p_branch_id;

  if v_ledger_sum < 0 then
    raise exception 'Ledger sum is negative (%). Cannot sync.', v_ledger_sum;
  end if;

  insert into public.branch_wallet_balances (
    customer_id, branch_id, balance, last_transaction_id, updated_at
  ) values (
    p_customer_id, p_branch_id, v_ledger_sum, v_last_tx, now()
  )
  on conflict (customer_id, branch_id) do update
    set balance = excluded.balance,
        last_transaction_id = excluded.last_transaction_id,
        updated_at = now();

  perform public.write_audit_log(
    'sync_wallet_balance', 'branch_wallet_balance', null, p_branch_id,
    null,
    jsonb_build_object('customer_id', p_customer_id, 'balance', v_ledger_sum),
    jsonb_build_object('last_transaction_id', v_last_tx),
    'Manual reconciliation from ledger'
  );

  return v_ledger_sum;
end;
$$;

grant execute on function
  public.sync_wallet_balance(uuid, uuid)
  to authenticated;

-- ---------------------------------------------------------------------
-- 4. reconcile_ledger_integrity — structural checks
-- ---------------------------------------------------------------------
-- Detects:
--   * missing_purchase_credit — active purchase with no purchase_credit row
--   * duplicate_purchase_credit — more than one purchase_credit per purchase
--   * orphan_purchase_credit — purchase_credit pointing to missing purchase
--   * credit_amount_mismatch — purchase.reward_amount <> credit.amount
-- Complements reconcile_wallet_balances (which detects sum differences).
create or replace function public.reconcile_ledger_integrity()
returns table (
  issue_type text,
  customer_id uuid,
  branch_id uuid,
  purchase_id uuid,
  transaction_id bigint,
  details jsonb
)
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.has_permission('wallet.reconcile') then
    raise exception 'Permission denied: wallet.reconcile required';
  end if;
  if not public.is_active_staff() then
    raise exception 'Permission denied: staff account not active';
  end if;

  return query
  -- Missing purchase_credit
  select 'missing_purchase_credit'::text,
         p.customer_id, p.branch_id, p.id, null::bigint,
         jsonb_build_object('reward_amount', p.reward_amount,
                            'receipt_reference', p.receipt_reference)
    from public.purchases p
    left join public.reward_transactions rt
      on rt.source_purchase_id = p.id
     and rt.transaction_type = 'purchase_credit'
    where p.status = 'active' and rt.id is null

  union all

  -- Duplicate purchase_credit
  select 'duplicate_purchase_credit'::text,
         p.customer_id, p.branch_id, p.id, null::bigint,
         jsonb_build_object('credit_count', count(rt.id),
                            'total_credited', sum(rt.amount))
    from public.purchases p
    join public.reward_transactions rt
      on rt.source_purchase_id = p.id
     and rt.transaction_type = 'purchase_credit'
    group by p.customer_id, p.branch_id, p.id
    having count(rt.id) > 1

  union all

  -- Orphan purchase_credit
  select 'orphan_purchase_credit'::text,
         rt.customer_id, rt.branch_id, null::uuid, rt.id,
         jsonb_build_object('amount', rt.amount,
                            'source_purchase_id', rt.source_purchase_id)
    from public.reward_transactions rt
    left join public.purchases p on p.id = rt.source_purchase_id
    where rt.transaction_type = 'purchase_credit'
      and p.id is null

  union all

  -- Credit amount mismatch
  select 'credit_amount_mismatch'::text,
         p.customer_id, p.branch_id, p.id, rt.id,
         jsonb_build_object(
           'purchase_reward_amount', p.reward_amount,
           'ledger_credit_amount', rt.amount
         )
    from public.purchases p
    join public.reward_transactions rt
      on rt.source_purchase_id = p.id
     and rt.transaction_type = 'purchase_credit'
    where p.reward_amount <> rt.amount;
end;
$$;

grant execute on function public.reconcile_ledger_integrity() to authenticated;
