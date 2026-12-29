-- =====================================================================
-- 0005_redemption_refund_adjustment.sql
--
-- The deduct-side financial phase:
--   * Physical-store reward redemption (atomic, single-wallet for now)
--   * Purchase refunds with shortfall write-off
--   * Manual reward adjustments
--   * Financial reversals (undo any non-reversal ledger entry)
--
-- Preserves every rule from 0004/0004a/0004b:
--   * Ledger is source of truth; wallet is projection
--   * No negative balances
--   * Atomic wallet ops via advisory lock + transaction
--   * Original rate used for refunds, never current rate
--   * Shortfall write-off recorded on the refund and ledger
--   * Cross-branch redemption disabled (flag enforced; enabled path
--     not implemented — raises clear error if flag is true)
-- =====================================================================

-- =====================================================================
-- 1. Supporting schema changes to reward_transactions
-- =====================================================================

-- Allow zero-amount purchase_refund when a write-off accompanies it.
-- rt_amount_sign already allows purchase_refund amount <= 0;
-- rt_amount_nonzero currently rejects amount = 0. Relax for that case.
alter table public.reward_transactions
  drop constraint if exists rt_amount_nonzero;

alter table public.reward_transactions
  add constraint rt_amount_nonzero check (
    amount <> 0
    or (transaction_type = 'purchase_refund' and coalesce(written_off_amount, 0) > 0)
  );

-- One reversal per source ledger entry.
create unique index if not exists rt_one_reversal_per_source
  on public.reward_transactions (source_transaction_id)
  where transaction_type = 'reversal';

-- =====================================================================
-- 2. Permission for reversals
-- =====================================================================
insert into public.permissions (code, name, category) values
  ('reversal.create', 'Reverse completed financial transactions', 'reversal')
on conflict (code) do nothing;

insert into public.role_permissions (role_id, permission_id)
select r.id, p.id
from public.roles r, public.permissions p
where r.code in ('superadmin', 'management', 'branch_manager')
  and p.code = 'reversal.create'
on conflict do nothing;

-- =====================================================================
-- 3. New tables
-- =====================================================================

-- ---- redemptions -----------------------------------------------------
create table if not exists public.redemptions (
  id uuid primary key default gen_random_uuid(),
  customer_id uuid not null references public.customers(id) on delete restrict,
  branch_id uuid not null references public.branches(id) on delete restrict,
  amount numeric(14,2) not null check (amount > 0),
  purchase_reference text not null check (length(trim(purchase_reference)) > 0),
  purchase_cost numeric(14,2) not null check (purchase_cost > 0),
  transaction_id bigint not null references public.reward_transactions(id),
  processed_by uuid references auth.users(id),
  processed_at timestamptz not null default now(),
  notes text,
  status text not null default 'completed' check (status in ('completed', 'reversed')),
  reversed_at timestamptz,
  reversed_by_transaction_id bigint references public.reward_transactions(id),
  created_at timestamptz not null default now(),
  constraint redemption_amount_le_cost check (amount <= purchase_cost)
);

create index if not exists idx_redemptions_customer
  on public.redemptions (customer_id, processed_at desc);
create index if not exists idx_redemptions_branch
  on public.redemptions (branch_id, processed_at desc);
create index if not exists idx_redemptions_tx
  on public.redemptions (transaction_id);

alter table public.redemptions enable row level security;

create policy redemptions_select_self on public.redemptions
  for select to authenticated
  using (public.current_customer_id() = customer_id);

create policy redemptions_select_staff on public.redemptions
  for select to authenticated
  using (
    public.is_active_staff()
    and public.has_permission('redemption.view')
    and (
      public.is_org_wide()
      or public.can_access_branch(branch_id)
    )
  );

revoke insert, update, delete on public.redemptions from authenticated, anon;
grant select on public.redemptions to authenticated;

-- ---- purchase_refunds ------------------------------------------------
create table if not exists public.purchase_refunds (
  id uuid primary key default gen_random_uuid(),
  original_purchase_id uuid not null references public.purchases(id) on delete restrict,
  customer_id uuid not null references public.customers(id) on delete restrict,
  branch_id uuid not null references public.branches(id) on delete restrict,
  returned_value numeric(14,2) not null check (returned_value > 0),
  original_reward_rate_percent numeric(6,4) not null
    check (original_reward_rate_percent >= 0 and original_reward_rate_percent <= 100),
  calculated_reward_reduction numeric(14,2) not null
    check (calculated_reward_reduction >= 0),
  actual_deduction numeric(14,2) not null check (actual_deduction >= 0),
  written_off_shortfall numeric(14,2) not null
    check (written_off_shortfall >= 0),
  transaction_id bigint references public.reward_transactions(id),
  receipt_verification_notes text,
  processed_by uuid references auth.users(id),
  processed_at timestamptz not null default now(),
  notes text,
  status text not null default 'completed' check (status in ('completed', 'reversed')),
  reversed_at timestamptz,
  reversed_by_transaction_id bigint references public.reward_transactions(id),
  created_at timestamptz not null default now(),
  constraint refund_deduction_plus_writeoff check
    (actual_deduction + written_off_shortfall = calculated_reward_reduction)
);

create index if not exists idx_refunds_original_purchase
  on public.purchase_refunds (original_purchase_id)
  where status = 'completed';
create index if not exists idx_refunds_customer
  on public.purchase_refunds (customer_id, processed_at desc);
create index if not exists idx_refunds_tx
  on public.purchase_refunds (transaction_id);

alter table public.purchase_refunds enable row level security;

create policy refunds_select_self on public.purchase_refunds
  for select to authenticated
  using (public.current_customer_id() = customer_id);

create policy refunds_select_staff on public.purchase_refunds
  for select to authenticated
  using (
    public.is_active_staff()
    and public.has_permission('refund.view')
    and (
      public.is_org_wide()
      or public.can_access_branch(branch_id)
    )
  );

revoke insert, update, delete on public.purchase_refunds from authenticated, anon;
grant select on public.purchase_refunds to authenticated;

-- ---- manual_adjustments ----------------------------------------------
create table if not exists public.manual_adjustments (
  id uuid primary key default gen_random_uuid(),
  customer_id uuid not null references public.customers(id) on delete restrict,
  branch_id uuid not null references public.branches(id) on delete restrict,
  amount numeric(14,2) not null check (amount > 0),
  direction text not null check (direction in ('credit', 'debit')),
  reason text not null check (length(trim(reason)) > 0),
  supporting_reference text,
  transaction_id bigint not null references public.reward_transactions(id),
  processed_by uuid references auth.users(id),
  processed_at timestamptz not null default now(),
  status text not null default 'active' check (status in ('active', 'reversed')),
  reversed_at timestamptz,
  reversed_by_transaction_id bigint references public.reward_transactions(id),
  created_at timestamptz not null default now()
);

create index if not exists idx_adjustments_customer
  on public.manual_adjustments (customer_id, processed_at desc);
create index if not exists idx_adjustments_branch
  on public.manual_adjustments (branch_id, processed_at desc);
create index if not exists idx_adjustments_tx
  on public.manual_adjustments (transaction_id);

alter table public.manual_adjustments enable row level security;

create policy adjustments_select_self on public.manual_adjustments
  for select to authenticated
  using (public.current_customer_id() = customer_id);

create policy adjustments_select_staff on public.manual_adjustments
  for select to authenticated
  using (
    public.is_active_staff()
    and public.has_permission('adjustment.view')
    and (
      public.is_org_wide()
      or public.can_access_branch(branch_id)
    )
  );

revoke insert, update, delete on public.manual_adjustments from authenticated, anon;
grant select on public.manual_adjustments to authenticated;

-- =====================================================================
-- 4. purchases: reversal metadata columns
-- =====================================================================
alter table public.purchases
  add column if not exists reversed_at timestamptz;

alter table public.purchases
  add column if not exists reversed_by_transaction_id bigint
    references public.reward_transactions(id);

-- =====================================================================
-- 5. redeem_reward — atomic reward redemption at physical store
-- =====================================================================
create or replace function public.redeem_reward(
  p_customer_id uuid,
  p_branch_id uuid,
  p_purchase_reference text,
  p_purchase_cost numeric,
  p_redemption_amount numeric,
  p_notes text default null
) returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_customer record;
  v_branch record;
  v_wallet_before numeric(14,2);
  v_wallet_after numeric(14,2);
  v_ledger_id bigint;
  v_redemption_id uuid;
  v_cross_branch_enabled boolean;
begin
  if not public.has_permission('redemption.process') then
    raise exception 'Permission denied: redemption.process required';
  end if;
  if not public.is_active_staff() then
    raise exception 'Permission denied: staff account not active';
  end if;
  if not public.can_access_branch(p_branch_id) then
    raise exception 'Permission denied: cannot process redemption for branch %', p_branch_id;
  end if;

  if p_purchase_reference is null or length(trim(p_purchase_reference)) = 0 then
    raise exception 'Purchase reference is required';
  end if;
  if p_purchase_cost is null or p_purchase_cost <= 0 then
    raise exception 'Purchase cost must be greater than zero';
  end if;
  if p_redemption_amount is null or p_redemption_amount <= 0 then
    raise exception 'Redemption amount must be greater than zero';
  end if;
  if p_redemption_amount > p_purchase_cost then
    raise exception 'Redemption amount (%) cannot exceed purchase cost (%)',
      p_redemption_amount, p_purchase_cost;
  end if;

  select cross_branch_redemption_enabled into v_cross_branch_enabled
    from public.organisation_settings where id = 1;

  if v_cross_branch_enabled then
    raise exception 'Cross-branch redemption is enabled but not yet implemented. '
      'Disable cross_branch_redemption_enabled before processing redemptions.';
  end if;

  select * into v_customer from public.customers where id = p_customer_id;
  if not found then
    raise exception 'Customer not found';
  end if;
  if v_customer.status <> 'active' then
    raise exception 'Customer is not active';
  end if;

  select * into v_branch from public.branches where id = p_branch_id;
  if not found then
    raise exception 'Branch not found';
  end if;
  if v_branch.status <> 'active' then
    raise exception 'Cannot process redemption for inactive branch';
  end if;

  perform public.lock_wallet(p_customer_id, p_branch_id);

  select balance into v_wallet_before
    from public.branch_wallet_balances
    where customer_id = p_customer_id and branch_id = p_branch_id;
  v_wallet_before := coalesce(v_wallet_before, 0);

  if v_wallet_before < p_redemption_amount then
    raise exception 'Insufficient wallet balance at this branch. Available: %, requested: %',
      v_wallet_before, p_redemption_amount;
  end if;

  insert into public.reward_transactions (
    customer_id, branch_id, transaction_type, amount,
    actor_user_id, actor_staff_id,
    reason, metadata
  ) values (
    p_customer_id, p_branch_id, 'purchase_redemption', -p_redemption_amount,
    auth.uid(),
    (select id from public.staff_profiles where id = auth.uid()),
    'Reward redemption at physical store',
    jsonb_build_object(
      'purchase_reference', p_purchase_reference,
      'purchase_cost', p_purchase_cost
    )
  )
  returning id into v_ledger_id;

  insert into public.redemptions (
    customer_id, branch_id, amount, purchase_reference, purchase_cost,
    transaction_id, processed_by, notes
  ) values (
    p_customer_id, p_branch_id, p_redemption_amount, p_purchase_reference, p_purchase_cost,
    v_ledger_id, auth.uid(), p_notes
  )
  returning id into v_redemption_id;

  v_wallet_after := v_wallet_before - p_redemption_amount;
  update public.branch_wallet_balances
    set balance = v_wallet_after,
        last_transaction_id = v_ledger_id,
        updated_at = now()
    where customer_id = p_customer_id and branch_id = p_branch_id;

  perform public.write_audit_log(
    'redeem_reward', 'redemption', v_redemption_id, p_branch_id,
    null,
    jsonb_build_object(
      'customer_id', p_customer_id,
      'amount', p_redemption_amount,
      'purchase_reference', p_purchase_reference,
      'purchase_cost', p_purchase_cost,
      'wallet_before', v_wallet_before,
      'wallet_after', v_wallet_after
    ),
    jsonb_build_object('ledger_transaction_id', v_ledger_id),
    coalesce(p_notes, 'Reward redemption processed')
  );

  return v_redemption_id;
end;
$$;

grant execute on function
  public.redeem_reward(uuid, uuid, text, numeric, numeric, text)
  to authenticated;

-- =====================================================================
-- 6. process_purchase_refund — atomic refund with shortfall write-off
-- =====================================================================
create or replace function public.process_purchase_refund(
  p_purchase_id uuid,
  p_returned_value numeric,
  p_receipt_verification_notes text,
  p_notes text default null
) returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_purchase record;
  v_refund_id uuid;
  v_rate numeric(6,4);
  v_reduction numeric(14,2);
  v_available numeric(14,2);
  v_actual_deduction numeric(14,2);
  v_written_off numeric(14,2);
  v_ledger_id bigint;
  v_wallet_before numeric(14,2);
  v_wallet_after numeric(14,2);
  v_cumulative_before numeric(14,2);
  v_cumulative_after numeric(14,2);
begin
  if not public.has_permission('refund.process') then
    raise exception 'Permission denied: refund.process required';
  end if;
  if not public.is_active_staff() then
    raise exception 'Permission denied: staff account not active';
  end if;

  if p_returned_value is null or p_returned_value <= 0 then
    raise exception 'Returned value must be greater than zero';
  end if;
  if p_receipt_verification_notes is null or length(trim(p_receipt_verification_notes)) = 0 then
    raise exception 'Receipt verification notes are required';
  end if;

  -- Lock the purchase row — prevents concurrent refunds racing past
  -- the cumulative cap.
  select * into v_purchase from public.purchases
    where id = p_purchase_id for update;
  if not found then
    raise exception 'Original purchase not found';
  end if;
  if v_purchase.status <> 'active' then
    raise exception 'Cannot refund a purchase that is not active (status: %)', v_purchase.status;
  end if;

  if not public.is_org_wide() and not public.can_access_branch(v_purchase.branch_id) then
    raise exception 'Permission denied: cannot process refunds for branch %', v_purchase.branch_id;
  end if;

  select coalesce(sum(returned_value), 0) into v_cumulative_before
    from public.purchase_refunds
    where original_purchase_id = p_purchase_id and status = 'completed';

  v_cumulative_after := v_cumulative_before + p_returned_value;
  if v_cumulative_after > v_purchase.gross_amount then
    raise exception 'Cumulative refund value (%) would exceed original purchase value (%)',
      v_cumulative_after, v_purchase.gross_amount;
  end if;

  -- Use the ORIGINAL purchase reward rate, never the current branch rate.
  v_rate := v_purchase.reward_rate_percent;
  v_reduction := round(p_returned_value * v_rate / 100, 2);

  perform public.lock_wallet(v_purchase.customer_id, v_purchase.branch_id);

  select balance into v_wallet_before
    from public.branch_wallet_balances
    where customer_id = v_purchase.customer_id and branch_id = v_purchase.branch_id;
  v_wallet_before := coalesce(v_wallet_before, 0);

  if v_wallet_before >= v_reduction then
    v_actual_deduction := v_reduction;
    v_written_off := 0;
  else
    v_actual_deduction := v_wallet_before;
    v_written_off := v_reduction - v_wallet_before;
  end if;

  insert into public.purchase_refunds (
    original_purchase_id, customer_id, branch_id,
    returned_value, original_reward_rate_percent,
    calculated_reward_reduction, actual_deduction, written_off_shortfall,
    receipt_verification_notes, processed_by, notes
  ) values (
    p_purchase_id, v_purchase.customer_id, v_purchase.branch_id,
    p_returned_value, v_rate,
    v_reduction, v_actual_deduction, v_written_off,
    p_receipt_verification_notes, auth.uid(), p_notes
  )
  returning id into v_refund_id;

  insert into public.reward_transactions (
    customer_id, branch_id, transaction_type, amount,
    written_off_amount, source_purchase_id,
    actor_user_id, actor_staff_id,
    reason, metadata
  ) values (
    v_purchase.customer_id, v_purchase.branch_id,
    'purchase_refund', -v_actual_deduction,
    case when v_written_off > 0 then v_written_off else null end,
    p_purchase_id,
    auth.uid(),
    (select id from public.staff_profiles where id = auth.uid()),
    'Purchase refund reward deduction',
    jsonb_build_object(
      'refund_id', v_refund_id,
      'returned_value', p_returned_value,
      'original_rate_percent', v_rate,
      'calculated_reduction', v_reduction
    )
  )
  returning id into v_ledger_id;

  update public.purchase_refunds
    set transaction_id = v_ledger_id
    where id = v_refund_id;

  if v_actual_deduction > 0 then
    v_wallet_after := v_wallet_before - v_actual_deduction;
    update public.branch_wallet_balances
      set balance = v_wallet_after,
          last_transaction_id = v_ledger_id,
          updated_at = now()
      where customer_id = v_purchase.customer_id and branch_id = v_purchase.branch_id;
  else
    v_wallet_after := v_wallet_before;
  end if;

  perform public.write_audit_log(
    'process_purchase_refund', 'purchase_refund', v_refund_id, v_purchase.branch_id,
    null,
    jsonb_build_object(
      'original_purchase_id', p_purchase_id,
      'returned_value', p_returned_value,
      'original_rate', v_rate,
      'calculated_reduction', v_reduction,
      'actual_deduction', v_actual_deduction,
      'written_off', v_written_off,
      'wallet_before', v_wallet_before,
      'wallet_after', v_wallet_after,
      'cumulative_before', v_cumulative_before,
      'cumulative_after', v_cumulative_after
    ),
    jsonb_build_object('ledger_transaction_id', v_ledger_id),
    coalesce(p_notes, 'Purchase refund processed')
  );

  return v_refund_id;
end;
$$;

grant execute on function
  public.process_purchase_refund(uuid, numeric, text, text)
  to authenticated;

-- =====================================================================
-- 7. adjust_reward — manual adjustment
-- =====================================================================
create or replace function public.adjust_reward(
  p_customer_id uuid,
  p_branch_id uuid,
  p_amount numeric,
  p_direction text,
  p_reason text,
  p_supporting_reference text default null
) returns bigint
language plpgsql
security definer
set search_path = public
as $$
declare
  v_customer record;
  v_branch record;
  v_wallet_before numeric(14,2);
  v_wallet_after numeric(14,2);
  v_ledger_id bigint;
  v_adjustment_id uuid;
  v_ledger_type public.reward_transaction_type;
  v_signed_amount numeric(14,2);
begin
  if not public.has_permission('adjustment.create') then
    raise exception 'Permission denied: adjustment.create required';
  end if;
  if not public.is_active_staff() then
    raise exception 'Permission denied: staff account not active';
  end if;

  if p_direction not in ('credit', 'debit') then
    raise exception 'Direction must be credit or debit';
  end if;
  if p_amount is null or p_amount <= 0 then
    raise exception 'Amount must be greater than zero';
  end if;
  if p_reason is null or length(trim(p_reason)) = 0 then
    raise exception 'Reason is required for manual adjustments';
  end if;

  if not public.can_access_branch(p_branch_id) then
    raise exception 'Permission denied: cannot adjust rewards for branch %', p_branch_id;
  end if;

  select * into v_customer from public.customers where id = p_customer_id;
  if not found then
    raise exception 'Customer not found';
  end if;
  if v_customer.status <> 'active' then
    raise exception 'Customer is not active';
  end if;

  select * into v_branch from public.branches where id = p_branch_id;
  if not found then
    raise exception 'Branch not found';
  end if;
  if v_branch.status <> 'active' then
    raise exception 'Cannot adjust rewards for inactive branch';
  end if;

  perform public.lock_wallet(p_customer_id, p_branch_id);

  select balance into v_wallet_before
    from public.branch_wallet_balances
    where customer_id = p_customer_id and branch_id = p_branch_id;
  v_wallet_before := coalesce(v_wallet_before, 0);

  if p_direction = 'credit' then
    v_ledger_type := 'manual_adjustment_credit';
    v_signed_amount := p_amount;
    v_wallet_after := v_wallet_before + p_amount;
  else
    v_ledger_type := 'manual_adjustment_debit';
    v_signed_amount := -p_amount;
    if v_wallet_before < p_amount then
      raise exception 'Insufficient wallet balance. Available: %, requested debit: %',
        v_wallet_before, p_amount;
    end if;
    v_wallet_after := v_wallet_before - p_amount;
  end if;

  insert into public.reward_transactions (
    customer_id, branch_id, transaction_type, amount,
    actor_user_id, actor_staff_id, reason, metadata
  ) values (
    p_customer_id, p_branch_id, v_ledger_type, v_signed_amount,
    auth.uid(),
    (select id from public.staff_profiles where id = auth.uid()),
    p_reason,
    jsonb_build_object(
      'supporting_reference', p_supporting_reference,
      'direction', p_direction
    )
  )
  returning id into v_ledger_id;

  insert into public.manual_adjustments (
    customer_id, branch_id, amount, direction, reason, supporting_reference,
    transaction_id, processed_by
  ) values (
    p_customer_id, p_branch_id, p_amount, p_direction, p_reason, p_supporting_reference,
    v_ledger_id, auth.uid()
  )
  returning id into v_adjustment_id;

  insert into public.branch_wallet_balances (
    customer_id, branch_id, balance, last_transaction_id
  ) values (p_customer_id, p_branch_id, v_wallet_after, v_ledger_id)
  on conflict (customer_id, branch_id) do update
    set balance = excluded.balance,
        last_transaction_id = excluded.last_transaction_id,
        updated_at = now();

  perform public.write_audit_log(
    'adjust_reward', 'manual_adjustment', v_adjustment_id, p_branch_id,
    null,
    jsonb_build_object(
      'customer_id', p_customer_id,
      'amount', p_amount,
      'direction', p_direction,
      'wallet_before', v_wallet_before,
      'wallet_after', v_wallet_after
    ),
    jsonb_build_object('ledger_transaction_id', v_ledger_id),
    p_reason
  );

  return v_ledger_id;
end;
$$;

grant execute on function
  public.adjust_reward(uuid, uuid, numeric, text, text, text)
  to authenticated;

-- =====================================================================
-- 8. reverse_transaction — undo a completed financial transaction
-- =====================================================================
create or replace function public.reverse_transaction(
  p_transaction_id bigint,
  p_reason text
) returns bigint
language plpgsql
security definer
set search_path = public
as $$
declare
  v_orig record;
  v_reversal_id bigint;
  v_reversal_amount numeric(14,2);
  v_wallet_before numeric(14,2);
  v_wallet_after numeric(14,2);
  v_customer_id uuid;
  v_branch_id uuid;
begin
  if not public.has_permission('reversal.create') then
    raise exception 'Permission denied: reversal.create required';
  end if;
  if not public.is_active_staff() then
    raise exception 'Permission denied: staff account not active';
  end if;
  if p_reason is null or length(trim(p_reason)) = 0 then
    raise exception 'Reason is required for reversals';
  end if;

  select * into v_orig from public.reward_transactions
    where id = p_transaction_id for update;
  if not found then
    raise exception 'Transaction % not found', p_transaction_id;
  end if;

  if v_orig.transaction_type = 'reversal' then
    raise exception 'Cannot reverse a reversal. Create a new compensating entry if needed.';
  end if;

  if v_orig.amount = 0 then
    raise exception 'Cannot reverse a zero-amount transaction (only a written-off refund).';
  end if;

  if exists (
    select 1 from public.reward_transactions
    where source_transaction_id = p_transaction_id
      and transaction_type = 'reversal'
  ) then
    raise exception 'Transaction % has already been reversed', p_transaction_id;
  end if;

  if not public.is_org_wide() and not public.can_access_branch(v_orig.branch_id) then
    raise exception 'Permission denied: cannot reverse transactions in branch %', v_orig.branch_id;
  end if;

  v_reversal_amount := -v_orig.amount;
  v_customer_id := v_orig.customer_id;
  v_branch_id := v_orig.branch_id;

  perform public.lock_wallet(v_customer_id, v_branch_id);

  select balance into v_wallet_before
    from public.branch_wallet_balances
    where customer_id = v_customer_id and branch_id = v_branch_id;
  v_wallet_before := coalesce(v_wallet_before, 0);

  if v_reversal_amount < 0 then
    if v_wallet_before < abs(v_reversal_amount) then
      raise exception 'Insufficient wallet balance to reverse. Available: %, required: %. Consider processing a refund instead.',
        v_wallet_before, abs(v_reversal_amount);
    end if;
  end if;

  insert into public.reward_transactions (
    customer_id, branch_id, transaction_type, amount,
    source_transaction_id, actor_user_id, actor_staff_id,
    reason, metadata
  ) values (
    v_customer_id, v_branch_id, 'reversal', v_reversal_amount,
    p_transaction_id, auth.uid(),
    (select id from public.staff_profiles where id = auth.uid()),
    p_reason,
    jsonb_build_object(
      'original_type', v_orig.transaction_type::text,
      'original_amount', v_orig.amount,
      'original_source_purchase_id', v_orig.source_purchase_id
    )
  )
  returning id into v_reversal_id;

  v_wallet_after := v_wallet_before + v_reversal_amount;

  insert into public.branch_wallet_balances (
    customer_id, branch_id, balance, last_transaction_id
  ) values (v_customer_id, v_branch_id, v_wallet_after, v_reversal_id)
  on conflict (customer_id, branch_id) do update
    set balance = excluded.balance,
        last_transaction_id = excluded.last_transaction_id,
        updated_at = now();

  if v_orig.transaction_type = 'purchase_credit' and v_orig.source_purchase_id is not null then
    update public.purchases
       set status = 'reversed',
           reversed_at = now(),
           reversed_by_transaction_id = v_reversal_id
     where id = v_orig.source_purchase_id;

  elsif v_orig.transaction_type = 'purchase_redemption' then
    update public.redemptions
       set status = 'reversed',
           reversed_at = now(),
           reversed_by_transaction_id = v_reversal_id
     where transaction_id = p_transaction_id;

  elsif v_orig.transaction_type = 'purchase_refund' then
    update public.purchase_refunds
       set status = 'reversed',
           reversed_at = now(),
           reversed_by_transaction_id = v_reversal_id
     where transaction_id = p_transaction_id;

  elsif v_orig.transaction_type in ('manual_adjustment_credit', 'manual_adjustment_debit') then
    update public.manual_adjustments
       set status = 'reversed',
           reversed_at = now(),
           reversed_by_transaction_id = v_reversal_id
     where transaction_id = p_transaction_id;
  end if;

  perform public.write_audit_log(
    'reverse_transaction', 'reward_transaction', null, v_branch_id,
    jsonb_build_object(
      'transaction_id', p_transaction_id,
      'amount', v_orig.amount,
      'type', v_orig.transaction_type::text
    ),
    jsonb_build_object(
      'reversal_id', v_reversal_id,
      'reversal_amount', v_reversal_amount
    ),
    jsonb_build_object(
      'wallet_before', v_wallet_before,
      'wallet_after', v_wallet_after
    ),
    p_reason
  );

  return v_reversal_id;
end;
$$;

grant execute on function public.reverse_transaction(bigint, text) to authenticated;
