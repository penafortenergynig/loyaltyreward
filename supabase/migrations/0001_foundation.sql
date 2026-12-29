
-- =====================================================================
-- 0001_foundation.sql
-- Penafort Customer Loyalty and Rewards Management System
--
-- Foundation: organisation settings, roles, permissions, branches,
-- staff profiles, staff role assignments, audit logs.
--
-- Design notes:
--   * gen_random_uuid() is built into PostgreSQL 13+ (Supabase is PG15+).
--   * Staff identity == auth.users.id (one auth identity per staff member).
--   * One active role per staff enforced by partial unique index.
--   * Roles carry a branch_scope that validates assignments.
--   * Audit log is append-only via security-definer function.
--   * Customer tables arrive in 0003 — audit_logs.actor_customer_id
--     is intentionally a bare uuid until then.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 0. Shared helper: updated_at trigger
-- ---------------------------------------------------------------------
create or replace function public.set_updated_at()
returns trigger
language plpgsql
as $$
begin
  new.updated_at = now();
  return new;
end;
$$;

-- ---------------------------------------------------------------------
-- 1. organisation_settings (single row, id = 1)
-- ---------------------------------------------------------------------
create table if not exists public.organisation_settings (
  id smallint primary key default 1 check (id = 1),
  organisation_name text not null default 'Penafort',
  currency_code text not null default 'NGN',
  business_timezone text not null default 'Africa/Lagos',
  receipt_deadline_hours integer not null default 72
    check (receipt_deadline_hours > 0),
  cross_branch_redemption_enabled boolean not null default false,
  rewards_expire boolean not null default false,
  active_customer_definition text,
  active_customer_window_days integer
    check (active_customer_window_days is null or active_customer_window_days > 0),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

insert into public.organisation_settings (id) values (1)
on conflict (id) do nothing;

create trigger trg_organisation_settings_updated_at
  before update on public.organisation_settings
  for each row execute function public.set_updated_at();

alter table public.organisation_settings enable row level security;

-- ---------------------------------------------------------------------
-- 2. roles / permissions / role_permissions
-- ---------------------------------------------------------------------
create table if not exists public.roles (
  id uuid primary key default gen_random_uuid(),
  code text not null unique,
  name text not null,
  description text,
  is_system boolean not null default false,
  -- org_wide         -> assignment must have branch_id = null
  -- branch_required  -> assignment must have a branch_id
  -- branch_optional  -> assignment may have a branch_id or be org-wide
  branch_scope text not null default 'branch_required'
    check (branch_scope in ('org_wide','branch_required','branch_optional')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create trigger trg_roles_updated_at
  before update on public.roles
  for each row execute function public.set_updated_at();

create table if not exists public.permissions (
  id uuid primary key default gen_random_uuid(),
  code text not null unique,
  name text not null,
  category text not null,
  description text,
  created_at timestamptz not null default now()
);

create table if not exists public.role_permissions (
  role_id uuid not null references public.roles(id) on delete cascade,
  permission_id uuid not null references public.permissions(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (role_id, permission_id)
);

create index if not exists idx_role_permissions_permission
  on public.role_permissions (permission_id);

alter table public.roles enable row level security;
alter table public.permissions enable row level security;
alter table public.role_permissions enable row level security;

-- ---------------------------------------------------------------------
-- 3. branches
-- ---------------------------------------------------------------------
create table if not exists public.branches (
  id uuid primary key default gen_random_uuid(),
  code text not null unique,
  name text not null,
  address text not null,
  phone text,
  email text,
  manager_staff_id uuid,                 -- FK added after staff_profiles exists
  status text not null default 'active'
    check (status in ('active','inactive')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid references auth.users(id)
);

create trigger trg_branches_updated_at
  before update on public.branches
  for each row execute function public.set_updated_at();

alter table public.branches enable row level security;

-- ---------------------------------------------------------------------
-- 4. staff_profiles
-- ---------------------------------------------------------------------
create table if not exists public.staff_profiles (
  id uuid primary key references auth.users(id) on delete restrict,
  employee_id text not null unique,
  full_name text not null,
  work_email text not null unique,
  phone text,
  status text not null default 'invited'
    check (status in ('invited','active','suspended','deactivated')),
  invited_by uuid references auth.users(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create trigger trg_staff_profiles_updated_at
  before update on public.staff_profiles
  for each row execute function public.set_updated_at();

alter table public.staff_profiles enable row level security;

-- Now add the branches.manager_staff_id FK
alter table public.branches
  add constraint branches_manager_staff_id_fkey
  foreign key (manager_staff_id) references public.staff_profiles(id)
  on delete set null;

-- ---------------------------------------------------------------------
-- 5. staff_role_assignments
-- ---------------------------------------------------------------------
create table if not exists public.staff_role_assignments (
  id uuid primary key default gen_random_uuid(),
  staff_id uuid not null references public.staff_profiles(id) on delete restrict,
  role_id uuid not null references public.roles(id) on delete restrict,
  branch_id uuid references public.branches(id) on delete restrict,
  assigned_by uuid references auth.users(id),
  assigned_at timestamptz not null default now(),
  ended_at timestamptz,
  ended_by uuid references auth.users(id),
  reason text,
  check (ended_at is null or ended_at >= assigned_at)
);

-- One active role per staff member
create unique index if not exists staff_one_active_role
  on public.staff_role_assignments (staff_id)
  where ended_at is null;

create index if not exists idx_sra_branch
  on public.staff_role_assignments (branch_id)
  where ended_at is null;

create index if not exists idx_sra_role
  on public.staff_role_assignments (role_id);

-- Validate assignment against the role's branch_scope
create or replace function public.validate_role_assignment()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_scope text;
  v_code  text;
begin
  select branch_scope, code into v_scope, v_code
  from public.roles where id = new.role_id;

  if v_scope is null then
    raise exception 'Unknown role_id %', new.role_id;
  end if;

  if v_scope = 'org_wide' and new.branch_id is not null then
    raise exception 'Role % must be organisation-wide (branch_id must be null)', v_code;
  end if;

  if v_scope = 'branch_required' and new.branch_id is null then
    raise exception 'Role % requires a branch_id', v_code;
  end if;

  return new;
end;
$$;

create trigger trg_validate_role_assignment
  before insert or update on public.staff_role_assignments
  for each row execute function public.validate_role_assignment();

alter table public.staff_role_assignments enable row level security;

-- ---------------------------------------------------------------------
-- 6. audit_logs (append-only, written via security-definer function)
-- ---------------------------------------------------------------------
create table if not exists public.audit_logs (
  id bigint generated always as identity primary key,
  actor_user_id uuid references auth.users(id),
  actor_staff_id uuid references public.staff_profiles(id),
  actor_customer_id uuid,                -- FK added in 0003 once customers exist
  action text not null,
  entity_type text not null,
  entity_id uuid,
  branch_id uuid references public.branches(id),
  before_data jsonb,
  after_data jsonb,
  metadata jsonb,
  reason text,
  ip_address inet,
  user_agent text,
  created_at timestamptz not null default now()
);

create index if not exists idx_audit_entity
  on public.audit_logs (entity_type, entity_id);
create index if not exists idx_audit_actor_staff
  on public.audit_logs (actor_staff_id, created_at);
create index if not exists idx_audit_created
  on public.audit_logs (created_at);
create index if not exists idx_audit_branch
  on public.audit_logs (branch_id, created_at);

alter table public.audit_logs enable row level security;

-- Direct writes to audit_logs are forbidden; only the security-definer
-- function (owned by postgres) may insert.
revoke insert, update, delete on public.audit_logs from anon, authenticated;

-- ---------------------------------------------------------------------
-- 7. RLS helper functions (security definer — bypass RLS internally)
-- ---------------------------------------------------------------------
create or replace function public.current_role_code()
returns text
language sql stable security definer set search_path = public
as $$
  select r.code
  from public.staff_role_assignments sra
  join public.roles r on r.id = sra.role_id
  where sra.staff_id = auth.uid()
    and sra.ended_at is null
  limit 1;
$$;

create or replace function public.current_branch_id()
returns uuid
language sql stable security definer set search_path = public
as $$
  select sra.branch_id
  from public.staff_role_assignments sra
  where sra.staff_id = auth.uid()
    and sra.ended_at is null
  limit 1;
$$;

create or replace function public.is_active_staff()
returns boolean
language sql stable security definer set search_path = public
as $$
  select exists (
    select 1 from public.staff_profiles
    where id = auth.uid() and status = 'active'
  );
$$;

create or replace function public.is_org_wide()
returns boolean
language sql stable security definer set search_path = public
as $$
  select exists (
    select 1
    from public.staff_role_assignments sra
    join public.roles r on r.id = sra.role_id
    where sra.staff_id = auth.uid()
      and sra.ended_at is null
      and (r.branch_scope = 'org_wide' or sra.branch_id is null)
  );
$$;

create or replace function public.has_permission(p_code text)
returns boolean
language sql stable security definer set search_path = public
as $$
  select exists (
    select 1
    from public.staff_role_assignments sra
    join public.role_permissions rp on rp.role_id = sra.role_id
    join public.permissions p on p.id = rp.permission_id
    where sra.staff_id = auth.uid()
      and sra.ended_at is null
      and p.code = p_code
  );
$$;

create or replace function public.can_access_branch(p_branch_id uuid)
returns boolean
language sql stable security definer set search_path = public
as $$
  select public.is_org_wide()
      or public.current_branch_id() = p_branch_id;
$$;

create or replace function public.staff_in_my_branch(p_staff_id uuid)
returns boolean
language sql stable security definer set search_path = public
as $$
  select public.current_branch_id() is not null
     and exists (
       select 1 from public.staff_role_assignments sra
       where sra.staff_id = p_staff_id
         and sra.ended_at is null
         and sra.branch_id = public.current_branch_id()
     );
$$;

-- ---------------------------------------------------------------------
-- 8. Audit writer (security definer — the only path to insert)
-- ---------------------------------------------------------------------
create or replace function public.write_audit_log(
  p_action text,
  p_entity_type text,
  p_entity_id uuid default null,
  p_branch_id uuid default null,
  p_before jsonb default null,
  p_after jsonb default null,
  p_metadata jsonb default null,
  p_reason text default null
) returns bigint
language plpgsql
security definer
set search_path = public
as $$
declare
  v_id bigint;
begin
  insert into public.audit_logs (
    actor_user_id, actor_staff_id, action, entity_type, entity_id,
    branch_id, before_data, after_data, metadata, reason
  ) values (
    auth.uid(),
    (select id from public.staff_profiles where id = auth.uid()),
    p_action, p_entity_type, p_entity_id,
    p_branch_id, p_before, p_after, p_metadata, p_reason
  )
  returning id into v_id;
  return v_id;
end;
$$;

-- ---------------------------------------------------------------------
-- 9. RLS policies
-- ---------------------------------------------------------------------

-- ---- organisation_settings ----
create policy organisation_settings_select on public.organisation_settings
  for select to authenticated
  using (public.is_active_staff());

create policy organisation_settings_update on public.organisation_settings
  for update to authenticated
  using (public.has_permission('setting.manage'))
  with check (public.has_permission('setting.manage'));

-- ---- roles / permissions / role_permissions ----
create policy roles_select on public.roles
  for select to authenticated
  using (public.is_active_staff());

create policy roles_write on public.roles
  for all to authenticated
  using (public.has_permission('setting.manage'))
  with check (public.has_permission('setting.manage'));

create policy permissions_select on public.permissions
  for select to authenticated
  using (public.is_active_staff());

create policy permissions_write on public.permissions
  for all to authenticated
  using (public.has_permission('setting.manage'))
  with check (public.has_permission('setting.manage'));

create policy role_permissions_select on public.role_permissions
  for select to authenticated
  using (public.is_active_staff());

create policy role_permissions_write on public.role_permissions
  for all to authenticated
  using (public.has_permission('setting.manage'))
  with check (public.has_permission('setting.manage'));

-- ---- branches ----
create policy branches_select on public.branches
  for select to authenticated
  using (public.is_active_staff());

create policy branches_write on public.branches
  for all to authenticated
  using (public.has_permission('branch.manage'))
  with check (public.has_permission('branch.manage'));

-- ---- staff_profiles ----
create policy staff_profiles_select on public.staff_profiles
  for select to authenticated
  using (
    id = auth.uid()
    or public.is_org_wide()
    or public.staff_in_my_branch(id)
    or public.has_permission('staff.manage')
  );

create policy staff_profiles_insert on public.staff_profiles
  for insert to authenticated
  with check (public.has_permission('staff.manage'));

create policy staff_profiles_update on public.staff_profiles
  for update to authenticated
  using (public.has_permission('staff.manage'))
  with check (public.has_permission('staff.manage'));

-- ---- staff_role_assignments ----
create policy sra_select on public.staff_role_assignments
  for select to authenticated
  using (
    staff_id = auth.uid()
    or public.is_org_wide()
    or (branch_id is not null and branch_id = public.current_branch_id())
  );

create policy sra_insert on public.staff_role_assignments
  for insert to authenticated
  with check (public.has_permission('staff.manage'));

create policy sra_update on public.staff_role_assignments
  for update to authenticated
  using (public.has_permission('staff.manage'))
  with check (public.has_permission('staff.manage'));

-- ---- audit_logs ----
-- Read only for org-wide roles and holders of audit.view.
-- Writes happen exclusively through write_audit_log() (security definer).
create policy audit_logs_select on public.audit_logs
  for select to authenticated
  using (
    public.is_org_wide()
    or public.has_permission('audit.view')
  );

-- ---------------------------------------------------------------------
-- 10. Bootstrap: first superadmin
-- ---------------------------------------------------------------------
-- Creates the first staff_profiles row + superadmin assignment.
-- Guarded: only succeeds when staff_profiles is empty.
-- Executable only by service_role / postgres (SQL editor), NOT by
-- anon or authenticated.
create or replace function public.bootstrap_first_superadmin(
  p_user_id uuid,
  p_employee_id text,
  p_full_name text,
  p_work_email text,
  p_phone text default null
) returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_role_id uuid;
  v_assignment_id uuid;
begin
  if exists (select 1 from public.staff_profiles limit 1) then
    raise exception 'Bootstrap already completed: staff_profiles is not empty';
  end if;

  insert into public.staff_profiles
    (id, employee_id, full_name, work_email, phone, status)
  values
    (p_user_id, p_employee_id, p_full_name, p_work_email, p_phone, 'active');

  select id into v_role_id from public.roles where code = 'superadmin';

  insert into public.staff_role_assignments
    (staff_id, role_id, branch_id, assigned_by, reason)
  values
    (p_user_id, v_role_id, null, p_user_id, 'Initial superadmin bootstrap')
  returning id into v_assignment_id;

  perform public.write_audit_log(
    'bootstrap_superadmin', 'staff_profile', p_user_id, null,
    null,
    jsonb_build_object('employee_id', p_employee_id, 'work_email', p_work_email),
    jsonb_build_object('note', 'first superadmin bootstrap'),
    'Initial superadmin setup'
  );

  return v_assignment_id;
end;
$$;

revoke execute on function public.bootstrap_first_superadmin(uuid, text, text, text, text)
  from public;
-- postgres (SQL editor) and service_role retain execute via ownership/default grants.
