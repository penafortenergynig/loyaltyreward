-- =====================================================================
-- 0004b_purchase_engine_fixes.sql
--
-- Bug fixes identified during review of 0004/0004a.
--
--   Bug 1: record_purchase fails for zero-reward purchases because
--          reward_transactions requires amount <> 0. A purchase with
--          a very small gross, or a branch rate of 0%, produces
--          reward = 0 and rolls the whole transaction back.
--          Fix: skip the ledger insert when reward = 0; skip wallet
--          update too. The purchase is still recorded (with reward 0).
--
--   Bug 2: cross-branch authorisation was not checked against the
--          customer's *current* home_branch_id at record_purchase
--          time. If the customer transferred after the authorisation
--          was granted, the stale authorisation could still be used.
--          Fix: verify v_auth.home_branch_id = v_customer.home_branch_id.
--
--   Bug 3: reconcile_ledger_integrity flags zero-reward purchases as
--          missing_purchase_credit. Fix: skip reward_amount = 0.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. record_purchase — bugs 1 + 2 fixed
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
  if not public.has_permission('purchase.record') then
    raise exception 'Permission denied: purchase.record required';
  end if;
  if not public.is_active_staff() then
    raise exception 'Permission denied: staff account not active';
  end if;
  if not public.can_access_branch(p_branch_id) then
    raise exception 'Permission denied: cannot record purchase for branch %', p_branch_id;
  end if;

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

  -- Guard from 0004a — redemption not yet implemented
  if p_rewards_redeemed_amount > 0 then
    raise exception 'Rewards redemption is not yet implemented. Record the purchase with rewards_redeemed_amount = 0.';
  end if;

  if p_actual_purchase_at is null then
    raise exception 'Actual purchase timestamp is required';
  end if;
  if p_actual_purchase_at > now() + interval '5 minutes' then
    raise exception 'Purchase timestamp is in the future';
  end if;
  if now() - p_actual_purchase_at > interval '72 hours' then
    raise exception 'Receipt submission deadline exceeded. Receipts must be submitted within 72 hours of purchase.';
  end if;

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

  if v_customer.home_branch_id = p_branch_id then
    if p_authorisation_id is not null then
      raise exception 'Same-branch purchase must not supply an authorisation_id';
    end if;
  else
    if p_authorisation_id is null then
      raise exception 'Cross-branch purchase requires an approved authorisation.';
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

    -- BUG 2 FIX: the authorisation is stale if the customer's home
    -- branch has changed since it was granted.
    if v_auth.home_branch_id <> v_customer.home_branch_id then
      raise exception 'Authorisation is stale: customer home branch changed since authorisation was granted (was %, is now %)',
        v_auth.home_branch_id, v_customer.home_branch_id;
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

  perform public.lock_wallet(p_customer_id, p_branch_id);

  v_rate := public.get_active_reward_rate(p_branch_id, p_actual_purchase_at);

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

  -- BUG 1 FIX: skip the ledger insert when reward_amount = 0. The
  -- ledger requires amount <> 0; a zero-reward purchase has no credit
  -- to record. The purchase itself records the transaction.
  if v_reward > 0 then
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
  else
    -- No credit; wallet unchanged.
    select balance into v_branch_wallet_before
      from public.branch_wallet_balances
      where customer_id = p_customer_id and branch_id = p_branch_id;
    v_branch_wallet_after := v_branch_wallet_before;
    v_ledger_id := null;
  end if;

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
      'authorisation_id', p_authorisation_id,
      'zero_reward', v_reward = 0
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
-- 2. reconcile_ledger_integrity — skip zero-reward purchases (bug 3)
-- ---------------------------------------------------------------------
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
  -- Missing purchase_credit — skip zero-reward purchases
  select 'missing_purchase_credit'::text,
         p.customer_id, p.branch_id, p.id, null::bigint,
         jsonb_build_object('reward_amount', p.reward_amount,
                            'receipt_reference', p.receipt_reference)
    from public.purchases p
    left join public.reward_transactions rt
      on rt.source_purchase_id = p.id
     and rt.transaction_type = 'purchase_credit'
    where p.status = 'active'
      and p.reward_amount > 0
      and rt.id is null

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
