-- =====================================================================
-- 0009_admin_tools_and_reports.sql
-- Adds Staff admin RPCs, dashboard/report RPCs, CRM export audit,
-- tightens branch/rate/audit RLS for branch-scoped staff,
-- and allows Cashier redemption sales (redemption.process) to use
-- record_purchase when rewards_redeemed_amount > 0.
-- =====================================================================

-- 1. Tighten select policies
drop policy if exists branches_select on public.branches;
create policy branches_select on public.branches
  for select to authenticated
  using (
    public.is_active_staff()
    and (public.is_org_wide() or id = public.current_branch_id())
  );

drop policy if exists brs_select_staff on public.branch_reward_settings;
create policy brs_select_staff on public.branch_reward_settings
  for select to authenticated
  using (
    public.is_active_staff()
    and (public.is_org_wide() or branch_id = public.current_branch_id())
  );

drop policy if exists audit_logs_select on public.audit_logs;
create policy audit_logs_select on public.audit_logs
  for select to authenticated
  using (
    public.is_org_wide()
    or (
      public.has_permission('audit.view')
      and branch_id is not null
      and public.can_access_branch(branch_id)
    )
  );

-- 2. record_purchase: allow purchase.record OR (redemption.process with redemption)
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
  if not (
    public.has_permission('purchase.record')
    or (public.has_permission('redemption.process') and coalesce(p_rewards_redeemed_amount,0) > 0)
  ) then
    raise exception 'Permission denied: purchase.record (or redemption.process for a redemption sale) required';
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
  if not found then raise exception 'Customer not found'; end if;
  if v_customer.status <> 'active' then raise exception 'Customer is not active'; end if;

  select status into v_branch_status from public.branches where id = p_branch_id;
  if v_branch_status is null then raise exception 'Branch not found'; end if;
  if v_branch_status <> 'active' then raise exception 'Cannot record purchase for inactive branch'; end if;

  if v_customer.home_branch_id = p_branch_id then
    if p_authorisation_id is not null then
      raise exception 'Same-branch purchase must not supply an authorisation_id';
    end if;
  else
    if p_authorisation_id is null then
      raise exception 'Cross-branch purchase requires an approved authorisation.';
    end if;

    select * into v_auth from public.purchase_authorisations
      where id = p_authorisation_id for update;
    if not found then raise exception 'Authorisation not found'; end if;
    if v_auth.status <> 'approved' then raise exception 'Authorisation is not approved (status: %)', v_auth.status; end if;
    if v_auth.customer_id <> p_customer_id then raise exception 'Authorisation is for a different customer'; end if;
    if v_auth.purchasing_branch_id <> p_branch_id then raise exception 'Authorisation is for a different purchasing branch'; end if;
    if v_auth.home_branch_id <> v_customer.home_branch_id then raise exception 'Authorisation is stale: customer home branch changed'; end if;
    if v_auth.receipt_reference <> p_receipt_reference then raise exception 'Authorisation is for a different receipt reference'; end if;
    if v_auth.gross_amount <> p_gross_amount then raise exception 'Authorisation is for a different gross amount'; end if;
    if v_auth.rewards_redeemed_amount <> p_rewards_redeemed_amount then raise exception 'Authorisation is for a different rewards redeemed amount'; end if;
    if v_auth.actual_purchase_at <> p_actual_purchase_at then raise exception 'Authorisation is for a different purchase timestamp'; end if;
    if exists (select 1 from public.purchases where authorisation_id = p_authorisation_id) then
      raise exception 'Authorisation has already been used';
    end if;
  end if;

  perform public.lock_wallet(p_customer_id, p_branch_id);

  select balance into v_wallet_before from public.branch_wallet_balances
    where customer_id = p_customer_id and branch_id = p_branch_id;
  v_wallet_before := coalesce(v_wallet_before, 0);

  if p_rewards_redeemed_amount > 0 and v_wallet_before < p_rewards_redeemed_amount then
    raise exception 'Insufficient wallet balance for redemption. Available: %, requested: %',
      v_wallet_before, p_rewards_redeemed_amount;
  end if;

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
  returning purchases.id, purchases.reward_amount into v_purchase_id, v_reward;

  select id into v_staff_id from public.staff_profiles where id = auth.uid();

  if p_rewards_redeemed_amount > 0 then
    insert into public.reward_transactions (
      customer_id, branch_id, transaction_type, amount,
      source_purchase_id, actor_user_id, actor_staff_id, reason, metadata
    ) values (
      p_customer_id, p_branch_id, 'purchase_redemption', -p_rewards_redeemed_amount,
      v_purchase_id, auth.uid(), v_staff_id,
      'Reward redemption at point of sale',
      jsonb_build_object('purchase_id', v_purchase_id, 'receipt_reference', p_receipt_reference, 'gross_amount', p_gross_amount)
    ) returning id into v_redemption_ledger_id;

    insert into public.redemptions (
      purchase_id, customer_id, branch_id, amount,
      purchase_reference, purchase_cost, transaction_id, processed_by
    ) values (
      v_purchase_id, p_customer_id, p_branch_id, p_rewards_redeemed_amount,
      p_receipt_reference, p_gross_amount, v_redemption_ledger_id, auth.uid()
    ) returning id into v_redemption_id;

    v_last_ledger_id := v_redemption_ledger_id;
  end if;

  if v_reward > 0 then
    insert into public.reward_transactions (
      customer_id, branch_id, transaction_type, amount,
      source_purchase_id, actor_user_id, actor_staff_id, reason, metadata
    ) values (
      p_customer_id, p_branch_id, 'purchase_credit', v_reward,
      v_purchase_id, auth.uid(), v_staff_id,
      'Purchase reward credit',
      jsonb_build_object('receipt_reference', p_receipt_reference, 'gross_amount', p_gross_amount,
        'rewards_redeemed_amount', p_rewards_redeemed_amount, 'reward_rate_percent', v_rate)
    ) returning id into v_credit_ledger_id;

    v_last_ledger_id := v_credit_ledger_id;
  end if;

  v_wallet_after := v_wallet_before - p_rewards_redeemed_amount + v_reward;

  if v_last_ledger_id is not null then
    insert into public.branch_wallet_balances (customer_id, branch_id, balance, last_transaction_id)
    values (p_customer_id, p_branch_id, v_wallet_after, v_last_ledger_id)
    on conflict (customer_id, branch_id) do update
      set balance = excluded.balance,
          last_transaction_id = excluded.last_transaction_id,
          updated_at = now();
  end if;

  perform public.write_audit_log(
    'record_purchase', 'purchase', v_purchase_id, p_branch_id,
    null,
    jsonb_build_object(
      'customer_id', p_customer_id, 'receipt_reference', p_receipt_reference,
      'gross_amount', p_gross_amount, 'rewards_redeemed_amount', p_rewards_redeemed_amount,
      'eligible_amount', p_gross_amount - p_rewards_redeemed_amount,
      'reward_rate_percent', v_rate, 'reward_amount', v_reward,
      'wallet_before', v_wallet_before, 'wallet_after', v_wallet_after,
      'redemption_id', v_redemption_id, 'authorisation_id', p_authorisation_id
    ),
    jsonb_build_object('redemption_ledger_id', v_redemption_ledger_id, 'credit_ledger_id', v_credit_ledger_id),
    'Purchase recorded'
  );

  return query select v_purchase_id, v_reward, v_credit_ledger_id;

exception
  when unique_violation then
    raise exception 'Duplicate receipt: this receipt reference has already been recorded for this branch';
end;
$$;

-- 3. Staff admin RPCs
create or replace function public.create_staff_profile(
  p_email text,
  p_employee_id text,
  p_full_name text,
  p_phone text,
  p_role_code text,
  p_branch_id uuid,
  p_reason text default null
) returns uuid
language plpgsql
security definer
set search_path = public, auth
as $$
declare
  v_uid uuid;
  v_role record;
  v_branch_status text;
  v_staff_id uuid;
begin
  if auth.uid() is not null and not public.has_permission('staff.manage') then
    raise exception 'Permission denied: staff.manage required';
  end if;
  if auth.uid() is not null and not public.is_active_staff() then
    raise exception 'Permission denied: staff account not active';
  end if;
  if p_email is null or position('@' in p_email) = 0 then raise exception 'Valid email required'; end if;
  if p_employee_id is null or length(trim(p_employee_id)) = 0 then raise exception 'Employee ID required'; end if;
  if p_full_name is null or length(trim(p_full_name)) = 0 then raise exception 'Full name required'; end if;

  select id into v_uid from auth.users where lower(email) = lower(trim(p_email));
  if v_uid is null then
    raise exception 'No Supabase Auth user found for %. Create the user in Authentication → Users first, then add their staff profile here.', p_email;
  end if;
  if exists (select 1 from public.staff_profiles where id = v_uid) then
    raise exception 'Staff profile already exists for this user';
  end if;
  if exists (select 1 from public.staff_profiles where employee_id = trim(p_employee_id)) then
    raise exception 'Employee ID already in use';
  end if;

  select id, code, branch_scope, name into v_role from public.roles where code = p_role_code;
  if not found then raise exception 'Unknown role %', p_role_code; end if;

  if p_branch_id is not null then
    select status into v_branch_status from public.branches where id = p_branch_id;
    if v_branch_status is null then raise exception 'Branch not found'; end if;
    if v_branch_status <> 'active' then raise exception 'Branch is not active'; end if;
  end if;

  insert into public.staff_profiles (id, employee_id, full_name, work_email, phone, status, invited_by)
  values (v_uid, trim(p_employee_id), trim(p_full_name), lower(trim(p_email)), nullif(trim(p_phone), ''), 'active', auth.uid())
  returning id into v_staff_id;

  insert into public.staff_role_assignments (staff_id, role_id, branch_id, assigned_by, reason)
  values (v_staff_id, v_role.id, p_branch_id, auth.uid(), coalesce(p_reason, 'Staff profile created'));

  perform public.write_audit_log(
    'create_staff_profile', 'staff_profile', v_staff_id, p_branch_id,
    null,
    jsonb_build_object('employee_id', p_employee_id, 'work_email', p_email, 'role', p_role_code, 'branch_id', p_branch_id),
    null,
    coalesce(p_reason, 'Staff profile created')
  );
  return v_staff_id;
exception
  when unique_violation then
    raise exception 'Duplicate staff record (employee ID, work email, or user already exists)';
end;
$$;

create or replace function public.assign_staff_role(
  p_staff_id uuid,
  p_role_code text,
  p_branch_id uuid,
  p_reason text
) returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role record;
  v_branch_status text;
  v_existing record;
begin
  if auth.uid() is not null and not public.has_permission('staff.manage') then
    raise exception 'Permission denied: staff.manage required';
  end if;
  if auth.uid() is not null and not public.is_active_staff() then
    raise exception 'Permission denied: staff account not active';
  end if;
  if p_reason is null or length(trim(p_reason)) = 0 then raise exception 'Reason is required'; end if;
  if p_staff_id = auth.uid() then raise exception 'You cannot change your own role assignment'; end if;
  if not exists (select 1 from public.staff_profiles where id = p_staff_id) then
    raise exception 'Staff member not found';
  end if;

  select id, code, branch_scope, name into v_role from public.roles where code = p_role_code;
  if not found then raise exception 'Unknown role %', p_role_code; end if;

  if p_branch_id is not null then
    select status into v_branch_status from public.branches where id = p_branch_id;
    if v_branch_status is null then raise exception 'Branch not found'; end if;
    if v_branch_status <> 'active' then raise exception 'Branch is not active'; end if;
  end if;

  select * into v_existing from public.staff_role_assignments
    where staff_id = p_staff_id and ended_at is null limit 1;

  update public.staff_role_assignments
     set ended_at = now(),
         ended_by = auth.uid(),
         reason = coalesce(reason, '') || ' — replaced: ' || coalesce(p_reason, 'role change')
   where staff_id = p_staff_id and ended_at is null;

  insert into public.staff_role_assignments (staff_id, role_id, branch_id, assigned_by, reason)
  values (p_staff_id, v_role.id, p_branch_id, auth.uid(), p_reason);

  perform public.write_audit_log(
    'assign_staff_role', 'staff_profile', p_staff_id, p_branch_id,
    case when v_existing.id is not null then jsonb_build_object('role_id', v_existing.role_id, 'branch_id', v_existing.branch_id) else null end,
    jsonb_build_object('role_code', p_role_code, 'branch_id', p_branch_id),
    null,
    p_reason
  );
end;
$$;

-- 4. Organisation settings update
create or replace function public.update_organisation_settings(
  p_receipt_deadline_hours int,
  p_active_customer_definition text,
  p_active_customer_window_days int
) returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_before record;
begin
  if auth.uid() is not null and not public.has_permission('setting.manage') then
    raise exception 'Permission denied: setting.manage required';
  end if;
  if p_receipt_deadline_hours is null or p_receipt_deadline_hours < 1 or p_receipt_deadline_hours > 720 then
    raise exception 'Receipt deadline hours must be between 1 and 720';
  end if;
  if p_active_customer_window_days is not null and p_active_customer_window_days < 1 then
    raise exception 'Active customer window days must be >= 1';
  end if;

  select * into v_before from public.organisation_settings where id = 1;

  update public.organisation_settings
     set receipt_deadline_hours = p_receipt_deadline_hours,
         active_customer_definition = nullif(trim(p_active_customer_definition), ''),
         active_customer_window_days = p_active_customer_window_days,
         updated_at = now()
   where id = 1;

  perform public.write_audit_log(
    'update_organisation_settings', 'organisation_settings', null, null,
    jsonb_build_object(
      'receipt_deadline_hours', v_before.receipt_deadline_hours,
      'active_customer_definition', v_before.active_customer_definition,
      'active_customer_window_days', v_before.active_customer_window_days
    ),
    jsonb_build_object(
      'receipt_deadline_hours', p_receipt_deadline_hours,
      'active_customer_definition', nullif(trim(p_active_customer_definition), ''),
      'active_customer_window_days', p_active_customer_window_days
    ),
    null,
    'Organisation settings updated'
  );
end;
$$;

-- 5. CRM export audit log
create or replace function public.log_customer_export(
  p_filter_summary text,
  p_row_count int
) returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if auth.uid() is not null and not public.has_permission('crm.export') then
    raise exception 'Permission denied: crm.export required';
  end if;
  if auth.uid() is not null and not public.is_active_staff() then
    raise exception 'Permission denied: staff account not active';
  end if;
  perform public.write_audit_log(
    'crm_export', 'customer', null, null,
    null,
    jsonb_build_object('row_count', p_row_count, 'filter', p_filter_summary),
    null,
    'Customer CRM export'
  );
end;
$$;

-- 6. Dashboard metrics (branch-scoped)
create or replace function public.get_dashboard_metrics()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v jsonb;
  v_branch uuid;
begin
  if auth.uid() is not null and not public.is_active_staff() then
    raise exception 'Permission denied: active staff required';
  end if;
  if auth.uid() is not null and not public.is_org_wide() then
    v_branch := public.current_branch_id();
  end if;

  select jsonb_build_object(
    'branches', (select count(*) from public.branches b where (v_branch is null or b.id = v_branch)),
    'customers', (select count(*) from public.customers c where (v_branch is null or c.home_branch_id = v_branch or c.registration_branch_id = v_branch)),
    'purchases', (select count(*) from public.purchases p where (v_branch is null or p.branch_id = v_branch)),
    'purchase_value', (select coalesce(sum(p.gross_amount),0) from public.purchases p where (v_branch is null or p.branch_id = v_branch)),
    'rewards_issued', (select coalesce(sum(rt.amount),0) from public.reward_transactions rt where rt.transaction_type = 'purchase_credit' and (v_branch is null or rt.branch_id = v_branch)),
    'rewards_redeemed', (select coalesce(-sum(rt.amount),0) from public.reward_transactions rt where rt.transaction_type = 'purchase_redemption' and (v_branch is null or rt.branch_id = v_branch)),
    'wallet_liability', (select coalesce(sum(w.balance),0) from public.branch_wallet_balances w where (v_branch is null or w.branch_id = v_branch))
  ) into v;

  if auth.uid() is null or public.has_permission('wallet.reconcile') then
    v := v || jsonb_build_object('discrepancies', (select count(*) from public.reconcile_wallet_balances()));
  else
    v := v || jsonb_build_object('discrepancies', null);
  end if;

  return v;
end;
$$;

-- 7. Branch performance report (permission + branch-scoped)
create or replace function public.get_branch_performance(
  p_from timestamptz default null,
  p_to timestamptz default null
) returns table (
  branch_id uuid,
  branch_code text,
  branch_name text,
  customers_count bigint,
  purchases_count bigint,
  purchase_value numeric,
  rewards_issued numeric,
  rewards_redeemed numeric,
  refunds_total numeric,
  adjustments_net numeric,
  wallet_liability numeric
)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_from timestamptz := coalesce(p_from, now() - interval '30 days');
  v_to timestamptz := coalesce(p_to, now());
  v_branch uuid;
begin
  if auth.uid() is not null and not public.has_permission('report.view') then
    raise exception 'Permission denied: report.view required';
  end if;
  if auth.uid() is not null and not public.is_active_staff() then
    raise exception 'Permission denied: staff account not active';
  end if;
  if auth.uid() is not null and not public.is_org_wide() then
    v_branch := public.current_branch_id();
  end if;

  return query
  select b.id, b.code, b.name,
    (select count(*) from public.customers c
      where (c.home_branch_id = b.id or c.registration_branch_id = b.id)
        and c.created_at >= v_from and c.created_at < v_to)::bigint,
    (select count(*) from public.purchases p
      where p.branch_id = b.id and p.actual_purchase_at >= v_from and p.actual_purchase_at < v_to)::bigint,
    coalesce((select sum(p.gross_amount) from public.purchases p
      where p.branch_id = b.id and p.actual_purchase_at >= v_from and p.actual_purchase_at < v_to),0)::numeric,
    coalesce((select sum(rt.amount) from public.reward_transactions rt
      where rt.branch_id = b.id and rt.transaction_type = 'purchase_credit'
        and rt.created_at >= v_from and rt.created_at < v_to),0)::numeric,
    coalesce((select -sum(rt.amount) from public.reward_transactions rt
      where rt.branch_id = b.id and rt.transaction_type = 'purchase_redemption'
        and rt.created_at >= v_from and rt.created_at < v_to),0)::numeric,
    coalesce((select -sum(rt.amount) from public.reward_transactions rt
      where rt.branch_id = b.id and rt.transaction_type = 'purchase_refund'
        and rt.created_at >= v_from and rt.created_at < v_to),0)::numeric,
    coalesce((select sum(rt.amount) from public.reward_transactions rt
      where rt.branch_id = b.id and rt.transaction_type in ('manual_adjustment_credit','manual_adjustment_debit')
        and rt.created_at >= v_from and rt.created_at < v_to),0)::numeric,
    coalesce((select sum(w.balance) from public.branch_wallet_balances w
      where w.branch_id = b.id),0)::numeric
  from public.branches b
  where (v_branch is null or b.id = v_branch)
  order by b.name;
end;
$$;

-- 8. Grants (lock down public/anon; allow authenticated)
revoke execute on function public.record_purchase(uuid, uuid, text, timestamptz, numeric, numeric, uuid) from public, anon;
grant execute on function public.record_purchase(uuid, uuid, text, timestamptz, numeric, numeric, uuid) to authenticated;

revoke execute on function public.create_staff_profile(text, text, text, text, text, uuid, text) from public, anon;
grant execute on function public.create_staff_profile(text, text, text, text, text, uuid, text) to authenticated;

revoke execute on function public.assign_staff_role(uuid, text, uuid, text) from public, anon;
grant execute on function public.assign_staff_role(uuid, text, uuid, text) to authenticated;

revoke execute on function public.update_organisation_settings(int, text, int) from public, anon;
grant execute on function public.update_organisation_settings(int, text, int) to authenticated;

revoke execute on function public.log_customer_export(text, int) from public, anon;
grant execute on function public.log_customer_export(text, int) to authenticated;

revoke execute on function public.get_dashboard_metrics() from public, anon;
grant execute on function public.get_dashboard_metrics() to authenticated;

revoke execute on function public.get_branch_performance(timestamptz, timestamptz) from public, anon;
grant execute on function public.get_branch_performance(timestamptz, timestamptz) to authenticated;
