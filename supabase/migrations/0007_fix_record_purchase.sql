-- 0007_fix_record_purchase.sql
-- Fix: qualify column names in RETURNING to remove ambiguity with OUT params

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
  v_credit_ledger_id bigint;
  v_redemption_ledger_id bigint;
  v_redemption_id uuid;
  v_last_ledger_id bigint;
  v_auth record;
  v_wallet_before numeric(14,2);
  v_wallet_after numeric(14,2);
  v_staff_id uuid;
  v_cross_branch_enabled boolean;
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

  if p_rewards_redeemed_amount > 0 then
    select cross_branch_redemption_enabled into v_cross_branch_enabled
      from public.organisation_settings where id = 1;
    if v_cross_branch_enabled then
      raise exception 'Cross-branch redemption is enabled but not yet implemented.';
    end if;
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
    if v_auth.home_branch_id <> v_customer.home_branch_id then
      raise exception 'Authorisation is stale: customer home branch changed';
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
      raise exception 'Authorisation has already been used';
    end if;
  end if;

  perform public.lock_wallet(p_customer_id, p_branch_id);

  select balance into v_wallet_before
    from public.branch_wallet_balances
    where customer_id = p_customer_id and branch_id = p_branch_id;
  v_wallet_before := coalesce(v_wallet_before, 0);

  if p_rewards_redeemed_amount > 0 then
    if v_wallet_before < p_rewards_redeemed_amount then
      raise exception 'Insufficient wallet balance for redemption. Available: %, requested: %',
        v_wallet_before, p_rewards_redeemed_amount;
    end if;
  end if;

  v_rate := public.get_active_reward_rate(p_branch_id, p_actual_purchase_at);

  -- THE FIX IS ON THIS NEXT LINE: columns are qualified with `purchases.`
  insert into public.purchases (
    customer_id, branch_id, receipt_reference, actual_purchase_at,
    gross_amount, rewards_redeemed_amount, reward_rate_percent,
    recorded_by, authorisation_id, status
  ) values (
    p_customer_id, p_branch_id, p_receipt_reference, p_actual_purchase_at,
    p_gross_amount, p_rewards_redeemed_amount, v_rate,
    auth.uid(), p_authorisation_id, 'active'
  )
  returning purchases.id, purchases.reward_amount into v_purchase_id, v_reward;

  select id into v_staff_id from public.staff_profiles where id = auth.uid();

  if p_rewards_redeemed_amount > 0 then
    insert into public.reward_transactions (
      customer_id, branch_id, transaction_type, amount,
      source_purchase_id, actor_user_id, actor_staff_id,
      reason, metadata
    ) values (
      p_customer_id, p_branch_id, 'purchase_redemption', -p_rewards_redeemed_amount,
      v_purchase_id, auth.uid(), v_staff_id,
      'Reward redemption at point of sale',
      jsonb_build_object(
        'purchase_id', v_purchase_id,
        'receipt_reference', p_receipt_reference,
        'gross_amount', p_gross_amount
      )
    )
    returning id into v_redemption_ledger_id;

    insert into public.redemptions (
      purchase_id, customer_id, branch_id, amount,
      purchase_reference, purchase_cost,
      transaction_id, processed_by
    ) values (
      v_purchase_id, p_customer_id, p_branch_id, p_rewards_redeemed_amount,
      p_receipt_reference, p_gross_amount,
      v_redemption_ledger_id, auth.uid()
    )
    returning id into v_redemption_id;

    v_last_ledger_id := v_redemption_ledger_id;
  end if;

  if v_reward > 0 then
    insert into public.reward_transactions (
      customer_id, branch_id, transaction_type, amount,
      source_purchase_id, actor_user_id, actor_staff_id,
      reason, metadata
    ) values (
      p_customer_id, p_branch_id, 'purchase_credit', v_reward,
      v_purchase_id, auth.uid(), v_staff_id,
      'Purchase reward credit',
      jsonb_build_object(
        'receipt_reference', p_receipt_reference,
        'gross_amount', p_gross_amount,
        'rewards_redeemed_amount', p_rewards_redeemed_amount,
        'reward_rate_percent', v_rate
      )
    )
    returning id into v_credit_ledger_id;

    v_last_ledger_id := v_credit_ledger_id;
  end if;

  v_wallet_after := v_wallet_before - p_rewards_redeemed_amount + v_reward;

  if v_last_ledger_id is not null then
    insert into public.branch_wallet_balances (
      customer_id, branch_id, balance, last_transaction_id
    ) values (p_customer_id, p_branch_id, v_wallet_after, v_last_ledger_id)
    on conflict (customer_id, branch_id) do update
      set balance = excluded.balance,
          last_transaction_id = excluded.last_transaction_id,
          updated_at = now();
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
      'wallet_before', v_wallet_before,
      'wallet_after', v_wallet_after,
      'redemption_id', v_redemption_id,
      'authorisation_id', p_authorisation_id
    ),
    jsonb_build_object(
      'redemption_ledger_id', v_redemption_ledger_id,
      'credit_ledger_id', v_credit_ledger_id
    ),
    'Purchase recorded'
  );

  return query select v_purchase_id, v_reward, v_credit_ledger_id;

exception
  when unique_violation then
    raise exception 'Duplicate receipt: this receipt reference has already been recorded for this branch';
end;
$$;

grant execute on function
  public.record_purchase(uuid, uuid, text, timestamptz, numeric, numeric, uuid)
  to authenticated;
