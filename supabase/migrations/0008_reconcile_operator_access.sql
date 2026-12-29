-- 0008_reconcile_operator_access.sql
-- Allow reconciliation functions to run from SQL Editor (operator context,
-- auth.uid() is NULL) as well as from an authenticated staff user with
-- the required permission.

create or replace function public.reconcile_wallet_balances()
returns table (
  customer_id uuid,
  branch_id uuid,
  ledger_balance numeric,
  cached_balance numeric,
  discrepancy numeric
)
language plpgsql
security definer
set search_path = public
as $$
begin
  if auth.uid() is not null and not public.has_permission('wallet.reconcile') then
    raise exception 'Permission denied: wallet.reconcile required';
  end if;
  if auth.uid() is not null and not public.is_active_staff() then
    raise exception 'Permission denied: staff account not active';
  end if;

  return query
  with ledger as (
    select rt.customer_id, rt.branch_id,
           sum(rt.amount)::numeric(14,2) as ledger_balance
      from public.reward_transactions rt
      group by rt.customer_id, rt.branch_id
  ),
  combined as (
    select coalesce(l.customer_id, w.customer_id) as customer_id,
           coalesce(l.branch_id, w.branch_id) as branch_id,
           coalesce(l.ledger_balance, 0) as ledger_balance,
           coalesce(w.balance, 0) as cached_balance
      from ledger l
      full outer join public.branch_wallet_balances w
        on w.customer_id = l.customer_id and w.branch_id = l.branch_id
  )
  select c.customer_id, c.branch_id, c.ledger_balance, c.cached_balance,
         c.ledger_balance - c.cached_balance
    from combined c
    where c.ledger_balance <> c.cached_balance
    order by c.customer_id, c.branch_id;
end;
$$;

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
  if auth.uid() is not null and not public.has_permission('wallet.reconcile') then
    raise exception 'Permission denied: wallet.reconcile required';
  end if;
  if auth.uid() is not null and not public.is_active_staff() then
    raise exception 'Permission denied: staff account not active';
  end if;

  return query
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

  select 'orphan_purchase_credit'::text,
         rt.customer_id, rt.branch_id, null::uuid, rt.id,
         jsonb_build_object('amount', rt.amount,
                            'source_purchase_id', rt.source_purchase_id)
    from public.reward_transactions rt
    left join public.purchases p on p.id = rt.source_purchase_id
    where rt.transaction_type = 'purchase_credit'
      and p.id is null

  union all

  select 'credit_amount_mismatch'::text,
         p.customer_id, p.branch_id, p.id, rt.id,
         jsonb_build_object('purchase_reward_amount', p.reward_amount,
                            'ledger_credit_amount', rt.amount)
    from public.purchases p
    join public.reward_transactions rt
      on rt.source_purchase_id = p.id
     and rt.transaction_type = 'purchase_credit'
    where p.reward_amount <> rt.amount;
end;
$$;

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
  if auth.uid() is not null and not public.has_permission('wallet.reconcile') then
    raise exception 'Permission denied: wallet.reconcile required';
  end if;
  if auth.uid() is not null and not public.is_active_staff() then
    raise exception 'Permission denied: staff account not active';
  end if;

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

grant execute on function public.reconcile_wallet_balances() to authenticated;
grant execute on function public.reconcile_ledger_integrity() to authenticated;
grant execute on function public.sync_wallet_balance(uuid, uuid) to authenticated;
