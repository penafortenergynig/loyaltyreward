
# Security

## Authentication

### Staff
- Supabase Auth with email + password.
- Employees establish their own credentials via invitation flow. Administrators never see passwords.
- `staff_profiles.id` = `auth.users.id` (one auth identity per staff member).
- `staff_profiles.status` gates access — inactive staff are blocked by `is_active_staff()` in every policy.

### Customers
- Supabase Auth with email + **magic link** (or OTP).
- A privately created 6-digit PIN is stored separately (in `customer_credentials`, bcrypt cost 10), **not as the account password**. PIN is used for additional verification only (`verify_customer_pin()`).
- Customers are registered by staff, never self-registered.
- `customers.auth_user_id` is UNIQUE — one auth user per customer.
- Linking a customer to an auth account requires `claim_customer_account()` which checks `auth.users.email = customers.email_normalized`. No user-editable metadata is trusted.

### Customer classification
- Customer identity is a **database fact**: a `customers` row exists with `auth_user_id = auth.uid()`.
- RLS policies use `public.current_customer_id() = ...` — never JWT claims.
- `auth.users.raw_user_meta_data` and `raw_app_meta_data` are **never** consulted for authorisation.

## Row-level security

RLS is enabled on all tables with customer or staff data. **SELECT-only** for authenticated clients on financial tables (no INSERT/UPDATE/DELETE policies, plus explicit `REVOKE`).

Key helper functions (all `SECURITY DEFINER`):
- `current_role_code()`, `current_branch_id()`, `is_active_staff()`, `is_org_wide()`, `current_customer_id()`
- `has_permission(code text)`, `can_access_branch(id uuid)`, `staff_in_my_branch(id uuid)`

## Writes are backend-only

All customer, purchase, ledger, wallet, redemption, refund, adjustment, reversal mutations go through `SECURITY DEFINER` functions. There is no client-side write path to any financial table.

`REVOKE INSERT/UPDATE/DELETE` on every financial table from `authenticated` and `anon`. Only `postgres` and `service_role` retain write.

## Sensitive operations and required permissions

| Function | Permission |
|---|---|
| `register_customer` | `customer.register` |
| `update_customer_profile` | `customer.update_profile` (+ branch scope) |
| `transfer_customer_home_branch` | `customer.transfer_branch` |
| `set_customer_pin` | `customer.register` (once) or customer self |
| `reset_customer_pin` | **customer self only** (recent auth required, 3/hour limit) |
| `initiate_customer_email_change` | `customer.update_profile` (+ branch scope) |
| `set_branch_reward_rate` | `reward_rate.manage` |
| `record_purchase` | `purchase.record` (+ branch scope) |
| `request_cross_branch_purchase` | `purchase.request_cross_branch` (+ branch scope) |
| `decide_cross_branch_purchase` | `purchase.approve_cross_branch` (Management/Superadmin only) |
| `redeem_reward` | `redemption.process` (+ branch scope) |
| `process_purchase_refund` | `refund.process` (+ branch scope) |
| `adjust_reward` | `adjustment.create` (+ branch scope) |
| `reverse_transaction` | `reversal.create` (+ branch scope) |
| `reconcile_wallet_balances` | `wallet.reconcile` |
| `sync_wallet_balance` | `wallet.reconcile` |

## Rate limiting

- **PIN verification**: 5 failures → 15-minute lockout.
- **PIN reset**: 3 attempts per hour per customer (counted via `audit_logs`).
- **PIN reset recent-auth gate**: `auth.users.last_sign_in_at` must be within 15 minutes.

## Audit logging

`audit_logs` is append-only. Clients cannot write to it (revoked). The only write path is `write_audit_log()` (SECURITY DEFINER), which is called at the end of every mutating function.

Records capture: `actor_user_id`, `actor_staff_id` (if staff), `actor_customer_id` (if customer), `action`, `entity_type`, `entity_id`, `branch_id`, `before_data`, `after_data`, `metadata`, `reason`, `created_at`.

## Secret management

- **Never expose `SUPABASE_SERVICE_ROLE_KEY` in frontend code.** Enforce via code review and by never prefixing it with `VITE_`.
- All secrets via environment variables. `.env.example` in repo, `.env.local` gitignored.
- Brevo API key server-side only.

## Database authorisation model

- `SECURITY DEFINER` functions run as their owner (`postgres`). They validate the caller's identity and permissions before doing anything.
- `has_permission()` checks: staff has an active assignment whose role has the permission. Branch scoping enforced via `can_access_branch()`.
- **No `SECURITY DEFINER` function trusts its arguments without validating them against the authenticated user.**

## Known deliberate omissions

- **No edge function for email change completion.** `initiate_customer_email_change` returns a token; `verify_email_change_token` + `complete_customer_email_change` exist. The orchestration (emailing the token, updating `auth.users.email` via Admin API) is a separate deliverable — deferred until the frontend lands.
- **Cross-branch redemption enabled path** — flag exists, function raises error if enabled. Not implemented.
