-- =====================================================================
-- 0004_purchases_and_rewards.sql
--
-- The purchase and reward-issuance engine.
--
-- Tables:
--   branch_reward_settings      effective-dated reward rates per branch
--   purchase_authorisations     cross-branch approval records
--   purchases                   recorded purchases with rate snapshots
--   reward_transactions         permanent ledger — financial source of truth
--   branch_wallet_balances      cached projection (reconcilable with ledger)
--
-- Enforced business rules:
--   * Effective-dated rates, no overlap per branch.
--   * Reward rate is a snapshot on the purchase. Never recalculated.
--   * Strict 72h deadline computed from actual_purchase_at, server-side.
--   * Duplicate receipts rejected via UNIQUE(branch_id, receipt_reference).
--   * Cross-branch purchases require Management/Superadmin approval.
--   * Branch Manager cannot approve cross-branch (no permission).
--   * Reward credited to purchasing branch wallet at purchasing branch rate.
--   * Atomic purchase + ledger + wallet write in one function.
--   * NUMERIC currency, half-up rounding to 2 dp.
--   * Ledger is authoritative; wallet balance is a projection.
-- =====================================================================

create extension if not exists btree_gist;

-- =====================================================================
-- 1. branch_reward_settings
-- =====================================================================
create table if not exists public.branch_reward_settings (
  id uuid primary key default gen_random_uuid(),
  branch_id uuid not null references public.branches(id) on delete restrict,
  rate_percent numeric(6,4) not null
    check (rate_percent >= 0 and rate_percent <= 100),
  effective_from timestamptz not null,
  effective_to timestamptz,
  created_by uuid references auth.users(id),
  created_at timestamptz not null default now(),
  reason text,
  constraint brs_period_valid
    check (effective_to is null or effective_to > effective_from),
  constraint brs_no_overlap
    exclude using gist (
      branch_id with =,
      tstzrange(effective_from, effective_to, '[)') with &&
    )
);

create index if not exists idx_brs_branch_from
  on public.branch_reward_settings (branch_id, effective_from);

alter table public.branch_reward_settings enable row level security;

create policy brs_select_staff on public.branch_reward_settings
  for select to authenticated
  using (public.is_active_staff());

revoke insert, update, delete on public.branch_reward_settings from authenticated;
revoke all on public.branch_reward_settings from anon;
grant select on public.branch_reward_settings to authenticated;

-- =====================================================================
-- 2. purchase_authorisations (cross-branch)
-- =====================================================================
create table if not exists public.purchase_authorisations (
  id uuid primary key default gen_random_uuid(),
  customer_id uuid not null references public.customers(id) on delete restrict,
  home_branch_id uuid not null references public.branches(id) on delete restrict,
  purchasing_branch_id uuid not null references public.branches(id) on delete restrict,
  receipt_reference text not null check (length(trim(receipt_reference)) > 0),
  gross_amount numeric(14,2) not null check (gross_amount > 0),
  rewards_redeemed_amount numeric(14,2) not null default 0
    check (rewards_redeemed_amount >= 0),
  actual_purchase_at timestamptz not null,
  status text not null default 'pending'
    check (status in ('pending', 'approved', 'rejected', 'cancelled')),
  requested_by uuid references auth.users(id),
  requested_at timestamptz not null default now(),
  requested_reason text,
  decided_by uuid references auth.users(id),
  decided_at timestamptz,
  decision_notes text,
  constraint pa_cross_branch_valid
    check (home_branch_id <> purchasing_branch_id),
  constraint pa_redeemed_le_gross
    check (rewards_redeemed_amount <= gross_amount)
);

create index if not exists idx_pa_customer
  on public.purchase_authorisations (customer_id);
create index if not exists idx_pa_status
  on public.purchase_authorisations (status, requested_at desc);

alter table public.purchase_authorisations enable row level security;

create policy pa_select_customer on public.purchase_authorisations
  for select to authenticated
  using (public.current_customer_id() = customer_id);

create policy pa_select_staff on public.purchase_authorisations
  for select to authenticated
  using (
    public.is_active_staff()
    and (
      public.has_permission('purchase.approve_cross_branch')
      or (
        public.has_permission('purchase.view')
        and (
          public.is_org_wide()
          or public.can_access_branch(purchasing_branch_id)
          or public.can_access_branch(home_branch_id)
        )
      )
    )
  );

revoke insert, update, delete on public.purchase_authorisations from authenticated;
revoke all on public.purchase_authorisations from anon;
grant select on public.purchase_authorisations to authenticated;

-- =====================================================================
-- 3. purchases
-- =====================================================================
create table if not exists public.purchases (
  id uuid primary key default gen_random_uuid(),
  customer_id uuid not null references public.customers(id) on delete restrict,
  branch_id uuid not null references public.branches(id) on delete restrict,
  receipt_reference text not null check (length(trim(receipt_reference)) > 0),
  actual_purchase_at timestamptz not null,
  recorded_at timestamptz not null default now(),
  gross_amount numeric(14,2) not null check (gross_amount > 0),
  rewards_redeemed_amount numeric(14,2) not null default 0
    check (rewards_redeemed_amount >= 0),
  eligible_amount numeric(14,2) generated always as
    (gross_amount - rewards_redeemed_amount) stored,
  reward_rate_percent numeric(6,4) not null
    check (reward_rate_percent >= 0 and reward_rate_percent <= 100),
  reward_amount numeric(14,2) generated always as (
    round(
      (gross_amount - rewards_redeemed_amount) * reward_rate_percent / 100,
      2
    )
  ) stored,
  recorded_by uuid references auth.users(id),
  authorisation_id uuid references public.purchase_authorisations(id),
  status text not null default 'active'
    check (status in ('active', 'reversed')),
  created_at timestamptz not null default now(),
  constraint purchases_redeemed_le_gross
    check (rewards_redeemed_amount <= gross_amount)
);

-- Duplicate receipt prevention — one receipt per branch
create unique index if not exists purchases_receipt_branch_unique
  on public.purchases (branch_id, receipt_reference);

-- One approval authorisation, one purchase
create unique index if not exists purchases_authorisation_unique
  on public.purchases (authorisation_id)
  where authorisation_id is not null;

create index if not exists idx_purchases_customer
  on public.purchases (customer_id, recorded_at desc);
create index if not exists idx_purchases_branch_date
  on public.purchases (branch_id, actual_purchase_at desc);
create index if not exists idx_purchases_recorded_by
  on public.purchases (recorded_by, recorded_at desc);

alter table public.purchases enable row level security;

create policy purchases_select_customer on public.purchases
  for select to authenticated
  using (public.current_customer_id() = customer_id);

create policy purchases_select_staff on public.purchases
  for select to authenticated
  using (
    public.is_active_staff()
    and public.has_permission('purchase.view')
    and (
      public.is_org_wide()
      or public.can_access_branch(branch_id)
    )
  );

revoke insert, update, delete on public.purchases from authenticated;
revoke all on public.purchases from anon;
grant select on public.purchases to authenticated;

-- =====================================================================
-- 4. reward_transactions (ledger — financial source of truth)
-- =====================================================================
do $$ begin
  create type public.reward_transaction_type as enum (
    'purchase_credit',
    'purchase_redemption',
    'purchase_refund',
    'manual_adjustment_credit',
    'manual_adjustment_debit',
    'reversal'
  );
exception when duplicate_object then null;
end $$;

create table if not exists public.reward_transactions (
  id bigint generated always as identity primary key,
  customer_id uuid not null references public.customers(id) on delete restrict,
  branch_id uuid not null references public.branches(id) on delete restrict,
  transaction_type public.reward_transaction_type not null,
  -- Signed amount: positive = credit, negative = debit.
  amount numeric(14,2) not null,
  -- Reporting field for refund shortfalls (populated by 0005 refunds).
  written_off_amount numeric(14,2),
  source_purchase_id uuid references public.purchases(id),
  source_transaction_id bigint references public.reward_transactions(id),
  actor_user_id uuid references auth.users(id),
  actor_staff_id uuid references public.staff_profiles(id),
  reason text,
  metadata jsonb,
  created_at timestamptz not null default now(),
  constraint rt_amount_nonzero check (amount <> 0),
  constraint rt_amount_sign check (
    (transaction_type = 'purchase_credit' and amount > 0)
    or (transaction_type = 'purchase_redemption' and amount < 0)
    or (transaction_type = 'purchase_refund' and amount <= 0)
    or (transaction_type = 'manual_adjustment_credit' and amount > 0)
    or (transaction_type = 'manual_adjustment_debit' and amount < 0)
    or (transaction_type = 'reversal')
  )
);

create index if not exists idx_rt_customer_branch
  on public.reward_transactions (customer_id, branch_id, created_at desc);
create index if not exists idx_rt_type
  on public.reward_transactions (transaction_type, created_at desc);
create index if not exists idx_rt_source_purchase
  on public.reward_transactions (source_purchase_id)
  where source_purchase_id is not null;

alter table public.reward_transactions enable row level security;

create policy rt_select_customer on public.reward_transactions
  for select to authenticated
  using (public.current_customer_id() = customer_id);

create policy rt_select_staff on public.reward_transactions
  for select to authenticated
  using (
    public.is_active_staff()
    and public.has_permission('wallet.view')
    and (
      public.is_org_wide()
      or public.can_access_branch(branch_id)
    )
  );

revoke insert, update, delete on public.reward_transactions from authenticated;
revoke all on public.reward_transactions from anon;
grant select on public.reward_transactions to authenticated;

-- =====================================================================
-- 5. branch_wallet_balances (projection — derived from ledger)
-- =====================================================================
create table if not exists public.branch_wallet_balances (
  customer_id uuid not null references public.customers(id) on delete cascade,
  branch_id uuid not null references public.branches(id) on delete restrict,
  balance numeric(14,2) not null default 0 check (balance >= 0),
  last_transaction_id bigint references public.reward_transactions(id),
  updated_at timestamptz not null default now(),
  primary key (customer_id, branch_id)
);

create index if not exists idx_bwb_branch
  on public.branch_wallet_balances (branch_id);

alter table public.branch_wallet_balances enable row level security;

create policy bwb_select_customer on public.branch_wallet_balances
  for select to authenticated
  using (public.current_customer_id() = customer_id);

create policy bwb_select_staff on public.branch_wallet_balances
  for select to authenticated
  using (
    public.is_active_staff()
    and public.has_permission('wallet.view')
    and (
      public.is_org_wide()
      or public.can_access_branch(branch_id)
    )
  );

revoke insert, update, delete on public.branch_wallet_balances from authenticated;
revoke all on public.branch_wallet_balances from anon;
grant select on public.branch_wallet_balances to authenticated;

-- =====================================================================
-- 6. Reward rate configuration functions
-- =====================================================================

-- ---- set_branch_reward_rate -------------------------------------------
-- Auto-closes the currently open rate (if any) at the new effective_from,
-- then inserts the new rate. Exclusion constraint rejects any residual
-- overlap with historical rates.
create or replace function public.set_branch_reward_rate(
  p_branch_id uuid,
  p_rate_percent numeric,
  p_effective_from timestamptz,
  p_reason text
) returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_id uuid;
  v_branch_status text;
begin
  if not public.has_permission('reward_rate.manage') then
    raise exception 'Permission denied: reward_rate.manage required';
  end if;
  if not public.is_active_staff() then
    raise exception 'Permission denied: staff account not active';
  end if;

  if p_rate_percent is null or p_rate_percent < 0 or p_rate_percent > 100 then
    raise exception 'Rate percent must be between 0 and 100';
  end if;
  if p_effective_from is null then
    raise exception 'effective_from is required';
  end if;
  if p_reason is null or length(trim(p_reason)) = 0 then
    raise exception 'Reason is required for reward rate changes';
  end if;

  select status into v_branch_status from public.branches where id = p_branch_id;
  if v_branch_status is null then
    raise exception 'Branch not found';
  end if;
  if v_branch_status <> 'active' then
    raise exception 'Cannot configure rate for inactive branch';
  end if;

  -- Auto-close any currently open-ended rate whose window contains or
  -- precedes p_effective_from. If there is a rate that already ends
  -- before p_effective_from, it stays untouched.
  update public.branch_reward_settings
     set effective_to = p_effective_from
   where branch_id = p_branch_id
     and effective_to is null
     and effective_from < p_effective_from;

  -- Insert the new rate. Exclusion constraint will reject if we still
  -- overlap an existing window (e.g. p_effective_from is inside a closed
  -- historical window).
  insert into public.branch_reward_settings (
    branch_id, rate_percent, effective_from, created_by, reason
  ) values (
    p_branch_id, p_rate_percent, p_effective_from, auth.uid(), p_reason
  )
  returning id into v_id;

  perform public.write_audit_log(
    'set_branch_reward_rate', 'branch_reward_setting', v_id, p_branch_id,
    null,
    jsonb_build_object(
      'rate_percent', p_rate_percent,
      'effective_from', p_effective_from
    ),
    null,
    p_reason
  );

  return v_id;
end;
$$;

grant execute on function
  public.set_branch_reward_rate(uuid, numeric, timestamptz, text)
  to authenticated;

-- ---- get_active_reward_rate -------------------------------------------
create or replace function public.get_active_reward_rate(
  p_branch_id uuid,
  p_at timestamptz
) returns numeric
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_rate numeric;
begin
  select rate_percent into v_rate
    from public.branch_reward_settings
    where branch_id = p_branch_id
      and effective_from <= p_at
      and (effective_to is null or effective_to > p_at)
    order by effective_from desc
    limit 1;

  if v_rate is null then
    raise exception 'No reward rate configured for branch % at %', p_branch_id, p_at;
  end if;

  return v_rate;
end;
$$;

grant execute on function
  public.get_active_reward_rate(uuid, timestamptz)
  to authenticated;

-- =====================================================================
-- 7. Cross-branch authorisation functions
-- =====================================================================

-- ---- request_cross_branch_purchase ------------------------------------
create or replace function public.request_cross_branch_purchase(
  p_customer_id uuid,
  p_purchasing_branch_id uuid,
  p_receipt_reference text,
  p_actual_purchase_at timestamptz,
  p_gross_amount numeric,
  p_rewards_redeemed_amount numeric,
  p_reason text
) returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_auth_id uuid;
  v_customer record;
  v_branch_status text;
begin
  if not public.has_permission('purchase.request_cross_branch') then
    raise exception 'Permission denied: purchase.request_cross_branch required';
  end if;
  if not public.is_active_staff() then
    raise exception 'Permission denied: staff account not active';
  end if;
  if not public.can_access_branch(p_purchasing_branch_id) then
    raise exception 'Permission denied: cannot request authorisation for branch %', p_purchasing_branch_id;
  end if;

  if p_reason is null or length(trim(p_reason)) = 0 then
    raise exception 'Reason is required for cross-branch authorisation requests';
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

  select * into v_customer from public.customers where id = p_customer_id;
  if not found then
    raise exception 'Customer not found';
  end if;

  if v_customer.home_branch_id = p_purchasing_branch_id then
    raise exception 'Customer''s home branch matches the purchasing branch — no authorisation needed';
  end if;

  select status into v_branch_status from public.branches where id = p_purchasing_branch_id;
  if v_branch_status is null then
    raise exception 'Branch not found';
  end if;
  if v_branch_status <> 'active' then
    raise exception 'Cannot request authorisation for inactive branch';
  end if;

  if p_actual_purchase_at > now() + interval '5 minutes' then
    raise exception 'Purchase timestamp is in the future';
  end if;

  insert into public.purchase_authorisations (
    customer_id, home_branch_id, purchasing_branch_id,
    receipt_reference, gross_amount, rewards_redeemed_amount,
    actual_purchase_at, requested_by, requested_reason
  ) values (
    p_customer_id, v_customer.home_branch_id, p_purchasing_branch_id,
    p_receipt_reference, p_gross_amount, p_rewards_redeemed_amount,
    p_actual_purchase_at, auth.uid(), p_reason
  )
  returning id into v_auth_id;

  perform public.write_audit_log(
    'request_cross_branch_purchase', 'purchase_authorisation', v_auth_id,
    p_purchasing_branch_id,
    null,
    jsonb_build_object(
      'customer_id', p_customer_id,
      'home_branch_id', v_customer.home_branch_id,
      'purchasing_branch_id', p_purchasing_branch_id,
      'receipt_reference', p_receipt_reference,
      'gross_amount', p_gross_amount
    ),
    null,
    p_reason
  );

  return v_auth_id;
end;
$$;

grant execute on function
  public.request_cross_branch_purchase(uuid, uuid, text, timestamptz, numeric, numeric, text)
  to authenticated;

-- ---- decide_cross_branch_purchase -------------------------------------
create or replace function public.decide_cross_branch_purchase(
  p_authorisation_id uuid,
  p_decision text,   -- 'approved' or 'rejected'
  p_notes text default null
) returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_auth record;
begin
  if not public.has_permission('purchase.approve_cross_branch') then
    raise exception 'Permission denied: purchase.approve_cross_branch required '
      '(only Management and Superadmin can approve cross-branch purchases)';
  end if;
  if not public.is_active_staff() then
    raise exception 'Permission denied: staff account not active';
  end if;

  if p_decision not in ('approved', 'rejected') then
    raise exception 'Decision must be ''approved'' or ''rejected''';
  end if;

  select * into v_auth
    from public.purchase_authorisations
    where id = p_authorisation_id
    for update;

  if not found then
    raise exception 'Authorisation not found';
  end if;
  if v_auth.status <> 'pending' then
    raise exception 'Authorisation % is not pending (current status: %)', p_authorisation_id, v_auth.status;
  end if;

  update public.purchase_authorisations
     set status = p_decision,
         decided_by = auth.uid(),
         decided_at = now(),
         decision_notes = p_notes
   where id = p_authorisation_id;

  perform public.write_audit_log(
    'decide_cross_branch_purchase', 'purchase_authorisation', p_authorisation_id,
    v_auth.purchasing_branch_id,
    jsonb_build_object('status', 'pending'),
    jsonb_build_object('status', p_decision),
    jsonb_build_object('decision_notes', p_notes),
    coalesce(p_notes, 'Cross-branch decision')
  );
end;
$$;

grant execute on function
  public.decide_cross_branch_purchase(uuid, text, text)
  to authenticated;

-- =====================================================================
-- 8. record_purchase — the atomic financial operation
-- =====================================================================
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
    -- Same branch — no authorisation should be supplied.
    if p_authorisation_id is not null then
      raise exception 'Same-branch purchase must not supply an authorisation_id';
    end if;
  else
    -- Cross-branch — must supply a valid approved authorisation.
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

    -- Ensure the authorisation has not been used already.
    if exists (select 1 from public.purchases where authorisation_id = p_authorisation_id) then
      raise exception 'Authorisation has already been used to record a purchase';
    end if;
  end if;

  -- ── Fetch the rate snapshot ───────────────────────────────────────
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

-- =====================================================================
-- 9. Wallet read helpers and reconciliation
-- =====================================================================

-- ---- get_customer_wallet_balance --------------------------------------
create or replace function public.get_customer_wallet_balance(
  p_customer_id uuid,
  p_branch_id uuid
) returns numeric
language sql stable security definer set search_path = public
as $$
  select coalesce(balance, 0)
    from public.branch_wallet_balances
    where customer_id = p_customer_id and branch_id = p_branch_id;
$$;

grant execute on function
  public.get_customer_wallet_balance(uuid, uuid)
  to authenticated;

-- ---- reconcile_wallet_balances ----------------------------------------
-- Compares ledger sum (authoritative) vs. projection (cached).
-- Returns only discrepancies.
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
  if not public.has_permission('wallet.reconcile') then
    raise exception 'Permission denied: wallet.reconcile required';
  end if;
  if not public.is_active_staff() then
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

grant execute on function public.reconcile_wallet_balances() to authenticated;

-- ---- sync_wallet_balance ----------------------------------------------
-- Force-recomputes the cached balance from the ledger.
-- Only run after reconcile confirms drift (or after data correction).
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
