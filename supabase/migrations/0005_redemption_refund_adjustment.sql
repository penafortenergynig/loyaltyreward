-- =====================================================================
-- 0005_redemption_refund_adjustment.sql
--
-- The deduct-side financial phase:
--   * Physical-store reward redemption (inline in record_purchase)
--   * Purchase refunds with shortfall write-off
--   * Manual reward adjustments
--   * Financial reversals
--
-- All mutations atomic. Ledger is source of truth. No negative balances.
-- Cross-branch redemption remains disabled; function raises if enabled.
-- =====================================================================

-- =====================================================================
-- 1. Permission: reversal.create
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
-- 2. Ledger schema adjustments
-- =====================================================================

-- Allow zero-amount purchase_refund when a write-off is recorded.
alter table public.reward_transactions
  drop constraint if exists rt_amount_nonzero;
alter table public.reward_transactions
  add constraint rt_amount_nonzero check (
    amount <> 0
    or (transaction_type = 'purchase_refund' and coalesce(written_off_amount, 0) > 0)
  );

-- One reversal per source transaction.
create unique index if not exists rt_one_reversal_per_source
  on public.reward_transactions (source_transaction_id)
  where transaction_type = 'reversal';

-- Reversal metadata on purchases.
alter table public.purchases
  add column if not exists reversed_at timestamptz;
alter table public.purchases
  add column if not exists reversed_by_transaction_id bigint
    references public.reward_transactions(id);

-- =====================================================================
-- 3. New tables
-- =====================================================================

create table if not exists public.redemptions (
  id uuid primary key default gen_random_uuid(),
  purchase_id uuid not null unique references public.purchases(id) on delete restrict,
  customer_id uuid not null references public.customers(id) on delete restrict,
  branch_id uuid not null references public.branches(id) on delete restrict,
  amount numeric(14,2) not null check (amount > 0),
  purchase_reference text not null check (length(trim(purchase_reference)) > 0),
  purchase_cost numeric(14,2) not null check (purchase_cost > 0),
  transaction_id bigint not null references public.reward_transactions(id),
  processed_by uuid references auth.users(id),
  processed_at timestamptz not null default now(),
  notes text,
  status text not null default 'completed'
    check (status in ('completed', 'reversed')),
  reversed_at timestamptz,
  reversed_by_transaction_id bigint references public.reward_transactions(id),
  created_at timestamptz not null default now(),
  constraint redemption_amount_le_cost check (amount <= purchase_cost)
);
create index if not exists idx_redemptions_customer
  on public.redemptions (customer_id, processed_at desc);
create index if not exists idx_redemptions_branch
  on public.redemptions (branch_id, processed_at desc);

alter table public.redemptions enable row level security;

create policy redemptions_select_self on public.redemptions
  for select to authenticated
  using (public.current_customer_id() = customer_id);

create policy redemptions_select_staff on public.redemptions
  for select to authenticated
  using (
    public.is_active_staff()
    and public.has_permission('redemption.view')
    and (public.is_org_wide() or public.can_access_branch(branch_id))
  );

revoke insert, update, delete on public.redemptions from authenticated, anon;
grant select on public.redemptions to authenticated;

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
  written_off_shortfall numeric(14,2) not null check (written_off_shortfall >= 0),
  transaction_id bigint references public.reward_transactions(id),
  receipt_verification_notes text not null,
  processed_by uuid references auth.users(id),
  processed_at timestamptz not null default now(),
  notes text,
  status text not null default 'completed'
    check (status in ('completed', 'reversed')),
  reversed_at timestamptz,
  reversed_by_transaction_id bigint references public.reward_transactions(id),
  created_at timestamptz not null default now(),
  constraint refund_deduction_plus_writeoff
    check (actual_deduction + written_off_shortfall = calculated_reward_reduction)
);
create index if not exists idx_refunds_original_purchase
  on public.purchase_refunds (original_purchase_id) where status = 'completed';
create index if not exists idx_refunds_customer
  on public.purchase_refunds (customer_id, processed_at desc);

alter table public.purchase_refunds enable row level security;

create policy refunds_select_self on public.purchase_refunds
  for select to authenticated
  using (public.current_customer_id() = customer_id);

create policy refunds_select_staff on public.purchase_refunds
  for select to authenticated
  using (
    public.is_active_staff()
    and public.has_permission('refund.view')
    and (public.is_org_wide() or public.can_access_branch(branch_id))
  );

revoke insert, update, delete on public.purchase_refunds from authenticated, anon;
grant select on public.purchase_refunds to authenticated;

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
  status text not null default 'active'
    check (status in ('active', 'reversed')),
  reversed_at timestamptz,
  reversed_by_transaction_id bigint references public.reward_transactions(id),
  created_at timestamptz not null default now()
);
create index if not exists idx_adjustments_customer
  on public.manual_adjustments (customer_id, processed_at desc);
create index if not exists idx_adjustments_branch
  on public.manual_adjustments (branch_id, processed_at desc);

alter table public.manual_adjustments enable row level security;

create policy adjustments_select_self on public.manual_adjustments
  for select to authenticated
  using (public.current_customer_id() = customer_id);

create policy adjustments_select_staff on public.manual_adjustments
  for select to authenticated
  using (
    public.is_active_staff()
    and public.has_permission('adjustment.view')
    and (public.is_org_wide() or public.can_access_branch(branch_id))
  );

revoke insert, update, delete on public.manual_adjustments from authenticated, anon;
grant select on public.manual_adjustments to authenticated;

-- =====================================================================
-- 4. record_purchase — now handles redemption inline
-- =====================================================================
-- Replaces the 0004b version. Guard removed. When
-- p_rewards_redeemed_amount > 0, the redemption ledger debit and
-- redemption record are created in the same transaction as the
-- purchase. The purchase's generated eligible_amount and
-- reward_amount reflect the redemption, so "no double earning" holds.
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

  -- ── Cross-branch redemption disabled ──────────────────────────────
  if p_rewards_redeemed_amount > 0 then
    select cross_branch_redemption_enabled into v_cross_branch_enabled
      from public.organisation_settings where id = 1;
    if v_cross_branch_enabled then
      raise exception 'Cross-branch redemption is enabled but not yet implemented. '
        'Disable cross_branch_redemption_enabled before processing redemptions.';
    end if;
  end if;

  -- ── 72-hour deadline ──────────────────────────────────────────────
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

  -- ── Cross-branch gate ─────────────────────────────────────────────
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
      raise exception 'Authorisation is stale: customer home branch changed since authorisation was granted';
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

  -- ── Wallet lock ───────────────────────────────────────────────────
  perform public.lock_wallet(p_customer_id, p_branch_id);

  select balance into v_wallet_before
    from public.branch_wallet_balances
    where customer_id = p_customer_id and branch_id = p_branch_id;
  v_wallet_before := coalesce(v_wallet_before, 0);

  -- ── Verify sufficient balance for redemption ──────────────────────
  if p_rewards_redeemed_amount > 0 then
    if v_wallet_before < p_rewards_redeemed_amount then
      raise exception 'Insufficient wallet balance for redemption. Available: %, requested: %',
        v_wallet_before, p_rewards_redeemed_amount;
    end if;
  end if;

  -- ── Insert purchase (eligible & reward are generated) ─────────────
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

  select id into v_staff_id from public.staff_profiles where id = auth.uid();

  -- ── Redemption ledger + record (only when redeemed > 0) ───────────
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

  -- ── Purchase reward credit (only when reward > 0) ─────────────────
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

  -- ── Update wallet projection ──────────────────────────────────────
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

-- =====================================================================
-- 5. process_purchase_refund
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

  -- Original purchase reward rate, never current.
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
    p_purchase_id, auth.uid(),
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

  v_wallet_after := v_wallet_before - v_actual_deduction;
  if v_actual_deduction > 0 then
    update public.branch_wallet_balances
      set balance = v_wallet_after,
          last_transaction_id = v_ledger_id,
          updated_at = now()
      where customer_id = v_purchase.customer_id and branch_id = v_purchase.branch_id;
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
-- 6. adjust_reward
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
  if not found then raise exception 'Customer not found'; end if;
  if v_customer.status <> 'active' then raise exception 'Customer is not active'; end if;

  select * into v_branch from public.branches where id = p_branch_id;
  if not found then raise exception 'Branch not found'; end if;
  if v_branch.status <> 'active' then raise exception 'Cannot adjust rewards for inactive branch'; end if;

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
    jsonb_build_object('supporting_reference', p_supporting_reference, 'direction', p_direction)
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

  insert into public.branch_wallet_balances (customer_id, branch_id, balance, last_transaction_id)
  values (p_customer_id, p_branch_id, v_wallet_after, v_ledger_id)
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
-- 7. reverse_transaction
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
    where source_transaction_id = p_transaction_id and transaction_type = 'reversal'
  ) then
    raise exception 'Transaction % has already been reversed', p_transaction_id;
  end if;
  if not public.is_org_wide() and not public.can_access_branch(v_orig.branch_id) then
    raise exception 'Permission denied: cannot reverse transactions in branch %', v_orig.branch_id;
  end if;

  v_reversal_amount := -v_orig.amount;

  perform public.lock_wallet(v_orig.customer_id, v_orig.branch_id);

  select balance into v_wallet_before
    from public.branch_wallet_balances
    where customer_id = v_orig.customer_id and branch_id = v_orig.branch_id;
  v_wallet_before := coalesce(v_wallet_before, 0);

  if v_reversal_amount < 0 and v_wallet_before < abs(v_reversal_amount) then
    raise exception 'Insufficient wallet balance to reverse. Available: %, required: %.',
      v_wallet_before, abs(v_reversal_amount);
  end if;

  insert into public.reward_transactions (
    customer_id, branch_id, transaction_type, amount,
    source_transaction_id, actor_user_id, actor_staff_id, reason, metadata
  ) values (
    v_orig.customer_id, v_orig.branch_id, 'reversal', v_reversal_amount,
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

  insert into public.branch_wallet_balances (customer_id, branch_id, balance, last_transaction_id)
  values (v_orig.customer_id, v_orig.branch_id, v_wallet_after, v_reversal_id)
  on conflict (customer_id, branch_id) do update
    set balance = excluded.balance,
        last_transaction_id = excluded.last_transaction_id,
        updated_at = now();

  -- Update source record status
  if v_orig.transaction_type = 'purchase_credit' and v_orig.source_purchase_id is not null then
    update public.purchases
       set status = 'reversed', reversed_at = now(),
           reversed_by_transaction_id = v_reversal_id
     where id = v_orig.source_purchase_id;
  elsif v_orig.transaction_type = 'purchase_redemption' then
    update public.redemptions
       set status = 'reversed', reversed_at = now(),
           reversed_by_transaction_id = v_reversal_id
     where transaction_id = p_transaction_id;
  elsif v_orig.transaction_type = 'purchase_refund' then
    update public.purchase_refunds
       set status = 'reversed', reversed_at = now(),
           reversed_by_transaction_id = v_reversal_id
     where transaction_id = p_transaction_id;
  elsif v_orig.transaction_type in ('manual_adjustment_credit', 'manual_adjustment_debit') then
    update public.manual_adjustments
       set status = 'reversed', reversed_at = now(),
           reversed_by_transaction_id = v_reversal_id
     where transaction_id = p_transaction_id;
  end if;

  perform public.write_audit_log(
    'reverse_transaction', 'reward_transaction', null, v_orig.branch_id,
    jsonb_build_object('transaction_id', p_transaction_id,
                       'amount', v_orig.amount,
                       'type', v_orig.transaction_type::text),
    jsonb_build_object('reversal_id', v_reversal_id,
                       'reversal_amount', v_reversal_amount),
    jsonb_build_object('wallet_before', v_wallet_before,
                       'wallet_after', v_wallet_after),
    p_reason
  );

  return v_reversal_id;
end;
$$;

grant execute on function public.reverse_transaction(bigint, text) to authenticated;
