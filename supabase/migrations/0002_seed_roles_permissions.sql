-- =====================================================================
-- 0002_seed_roles_permissions.sql
-- System roles, permission catalogue, and the role-permission matrix.
-- Idempotent: safe to re-run.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Roles
-- ---------------------------------------------------------------------
insert into public.roles (code, name, description, is_system, branch_scope) values
  ('superadmin','Superadmin','Full organisation-wide system authority', true, 'org_wide'),
  ('management','Management','Organisation-wide oversight and authorised approvals', true, 'org_wide'),
  ('branch_manager','Branch Manager','Branch-level management and corrections', true, 'branch_required'),
  ('registration_staff','Registration Staff','Customer registration and permitted profile operations', true, 'branch_required'),
  ('purchase_recording_staff','Purchase Recording Staff','Purchase entry and reward processing', true, 'branch_required'),
  ('branch_operations','Branch Operations Staff','Combined registration and purchase recording for the same-branch workflow', true, 'branch_required'),
  ('cashier','Cashier','Reward redemption at physical stores', true, 'branch_required'),
  ('loyalty_staff','Loyalty Staff','Purchase refunds and corresponding reward deductions', true, 'branch_required'),
  ('birthday_crm_staff','Birthday/CRM Staff','Customer filtering and permitted exports', true, 'branch_optional'),
  ('auditor','Auditor','Read-only access to records and reports', true, 'branch_optional')
on conflict (code) do nothing;

-- ---------------------------------------------------------------------
-- 2. Permissions
-- ---------------------------------------------------------------------
insert into public.permissions (code, name, category) values
  ('customer.register','Register customers','customer'),
  ('customer.view','View customer records','customer'),
  ('customer.search','Search customers (minimal identification)','customer'),
  ('customer.update_profile','Update customer profile','customer'),
  ('customer.transfer_branch','Transfer customer home branch','customer'),

  ('branch.manage','Create / edit / deactivate branches','branch'),

  ('staff.manage','Create staff, assign roles, change branch','staff'),

  ('reward_rate.manage','Configure branch reward rates','configuration'),
  ('setting.manage','Configure organisation settings and roles','configuration'),

  ('purchase.record','Record purchases','purchase'),
  ('purchase.view','View purchases','purchase'),
  ('purchase.request_cross_branch','Request cross-branch purchase authorisation','purchase'),
  ('purchase.approve_cross_branch','Approve or reject cross-branch purchase authorisation','purchase'),

  ('redemption.process','Process reward redemptions','redemption'),
  ('redemption.view','View redemptions','redemption'),

  ('refund.process','Process purchase refunds and reward deductions','refund'),
  ('refund.view','View purchase refunds','refund'),

  ('adjustment.create','Create manual reward adjustments','adjustment'),
  ('adjustment.view','View manual reward adjustments','adjustment'),

  ('wallet.view','View customer branch wallets','wallet'),
  ('wallet.reconcile','Run wallet-ledger reconciliation','wallet'),

  ('report.view','View reports and dashboards','report'),
  ('report.export','Export reports','report'),

  ('crm.filter','Filter customers for CRM','crm'),
  ('crm.export','Export customer CRM data','crm'),

  ('audit.view','View audit logs','audit')
on conflict (code) do nothing;

-- ---------------------------------------------------------------------
-- 3. Role → permission matrix
-- ---------------------------------------------------------------------
with mapping(role_code, permission_code) as (
  values
    -- Management
    ('management','customer.view'),
    ('management','customer.search'),
    ('management','customer.transfer_branch'),
    ('management','purchase.view'),
    ('management','purchase.approve_cross_branch'),
    ('management','redemption.view'),
    ('management','refund.view'),
    ('management','adjustment.create'),
    ('management','adjustment.view'),
    ('management','wallet.view'),
    ('management','report.view'),
    ('management','report.export'),
    ('management','crm.filter'),
    ('management','crm.export'),
    ('management','audit.view'),

    -- Branch Manager
    ('branch_manager','customer.view'),
    ('branch_manager','customer.search'),
    ('branch_manager','customer.update_profile'),
    ('branch_manager','purchase.view'),
    ('branch_manager','redemption.view'),
    ('branch_manager','refund.view'),
    ('branch_manager','adjustment.create'),
    ('branch_manager','adjustment.view'),
    ('branch_manager','wallet.view'),
    ('branch_manager','report.view'),
    ('branch_manager','report.export'),

    -- Registration Staff
    ('registration_staff','customer.register'),
    ('registration_staff','customer.view'),
    ('registration_staff','customer.search'),
    ('registration_staff','customer.update_profile'),

    -- Purchase Recording Staff
    ('purchase_recording_staff','customer.view'),
    ('purchase_recording_staff','customer.search'),
    ('purchase_recording_staff','purchase.record'),
    ('purchase_recording_staff','purchase.view'),
    ('purchase_recording_staff','purchase.request_cross_branch'),
    ('purchase_recording_staff','wallet.view'),

    -- Branch Operations Staff (combined registration + purchase recording)
    ('branch_operations','customer.register'),
    ('branch_operations','customer.view'),
    ('branch_operations','customer.search'),
    ('branch_operations','customer.update_profile'),
    ('branch_operations','purchase.record'),
    ('branch_operations','purchase.view'),
    ('branch_operations','purchase.request_cross_branch'),
    ('branch_operations','wallet.view'),

    -- Cashier
    ('cashier','customer.search'),
    ('cashier','redemption.process'),
    ('cashier','redemption.view'),
    ('cashier','wallet.view'),

    -- Loyalty Staff
    ('loyalty_staff','customer.view'),
    ('loyalty_staff','customer.search'),
    ('loyalty_staff','purchase.view'),
    ('loyalty_staff','refund.process'),
    ('loyalty_staff','refund.view'),
    ('loyalty_staff','wallet.view'),

    -- Birthday / CRM Staff
    ('birthday_crm_staff','customer.view'),
    ('birthday_crm_staff','customer.search'),
    ('birthday_crm_staff','crm.filter'),
    ('birthday_crm_staff','crm.export'),

    -- Auditor
    ('auditor','customer.view'),
    ('auditor','purchase.view'),
    ('auditor','redemption.view'),
    ('auditor','refund.view'),
    ('auditor','adjustment.view'),
    ('auditor','wallet.view'),
    ('auditor','report.view'),
    ('auditor','audit.view')
)
insert into public.role_permissions (role_id, permission_id)
select r.id, p.id
from mapping m
join public.roles r on r.code = m.role_code
join public.permissions p on p.code = m.permission_code
on conflict do nothing;

-- Superadmin: every permission
insert into public.role_permissions (role_id, permission_id)
select r.id, p.id
from public.roles r
cross join public.permissions p
where r.code = 'superadmin'
on conflict do nothing;
