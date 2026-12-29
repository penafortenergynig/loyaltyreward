# Database Schema

PostgreSQL (Supabase). All monetary values are `numeric(14,2)`. All timestamps are `timestamptz`, business interpretation in `Africa/Lagos`.

## Table inventory

| Table | Purpose |
|---|---|
| `organisation_settings` | Single-row global config (`id = 1`) |
| `roles` | Role catalogue with `branch_scope` (`org_wide` / `branch_required` / `branch_optional`) |
| `permissions` | Permission catalogue |
| `role_permissions` | Role ↔ permission matrix |
| `branches` | Branch records |
| `staff_profiles` | Staff identity, bound to `auth.users.id` |
| `staff_role_assignments` | One active role per staff (partial unique index) + history |
| `audit_logs` | Append-only; written via `write_audit_log()` security-definer |
| `customer_number_settings` | Single-row config for customer number generation |
| `customers` | Central customer identity |
| `customer_credentials` | PIN hash (no client access) |
| `customer_profile_changes` | Per-field history |
| `customer_email_change_requests` | Pending email change workflow |
| `branch_reward_settings` | Effective-dated reward rates (GiST exclusion) |
| `purchases` | Recorded purchases with reward rate snapshot |
| `purchase_authorisations` | Cross-branch approval records |
| `reward_transactions` | **Permanent ledger** — financial source of truth |
| `branch_wallet_balances` | Cached projection (derived from ledger) |
| `redemptions` | Physical-store reward redemptions |
| `purchase_refunds` | Refunds with shortfall write-off |
| `manual_adjustments` | Manual reward credits/debits |

## Key relationships

- One `customers` row ↔ zero or one `auth.users` row (via `customers.auth_user_id` UNIQUE).
- One `customers` row ↔ N `purchases`, N `reward_transactions`, N `branch_wallet_balances`.
- One `purchases` row → 0..1 `reward_transactions` (`purchase_credit`), 0..N `purchase_refunds`.
- One `purchases` row → 0..1 `purchase_authorisations` (unique index on `purchases.authorisation_id`).
- One `redemptions` row → 1 `reward_transactions` (`purchase_redemption`).
- One `purchase_refunds` row → 1 `reward_transactions` (`purchase_refund`).
- One `manual_adjustments` row → 1 `reward_transactions` (`manual_adjustment_credit|debit`).
- One `reward_transactions` row → 0..1 `reward_transactions` reversal (via `source_transaction_id`, unique where type = 'reversal').

## Generated columns

`customers`:
- `phone_normalized` — `normalize_phone(phone)` (IMMUTABLE)
- `email_normalized` — `lower(trim(email))`

`purchases`:
- `eligible_amount` — `gross_amount - rewards_redeemed_amount`
- `reward_amount` — `round((gross_amount - rewards_redeemed_amount) * reward_rate_percent / 100, 2)`

## Constraints worth knowing

- `branch_reward_settings`: exclusion constraint (GiST) — one active rate per branch at any point in time. Half-open interval `[effective_from, effective_to)`.
- `purchases`: unique `(branch_id, receipt_reference)` — duplicate receipt prevention.
- `purchases`: unique `(authorisation_id)` where not null — one purchase per authorisation.
- `reward_transactions`: sign CHECK per type (e.g. `purchase_credit` must be > 0, `purchase_redemption` < 0); `amount = 0` allowed only for `purchase_refund` with `written_off_amount > 0`; `written_off_amount` records the shortfall.
- `reward_transactions`: partial unique on `source_transaction_id` where `transaction_type = 'reversal'` — one reversal per source.
- `redemptions`: `amount <= purchase_cost`.
- `purchase_refunds`: `actual_deduction + written_off_shortfall = calculated_reward_reduction`.
- `branch_wallet_balances`: `balance >= 0`.

## Wallet reconciliation

The ledger (`reward_transactions`) is authoritative. `branch_wallet_balances` is a cached projection.

- `reconcile_wallet_balances()` — returns rows where ledger sum ≠ cached balance.
- `reconcile_ledger_integrity()` — returns structural issues: missing purchase credits, duplicate credits, orphan credits, amount mismatches.
- `sync_wallet_balance(customer_id, branch_id)` — recomputes the projection from the ledger. Takes the same advisory lock as `record_purchase` / `redeem_reward` / `process_purchase_refund` / `adjust_reward` / `reverse_transaction`.

## Migration inventory

| Migration | Contents |
|---|---|
| `0001_foundation.sql` | Settings, roles, permissions, branches, staff, audit log, RLS helpers |
| `0002_seed_roles_permissions.sql` | System roles and permission matrix |
| `0003_customers.sql` | Customers, credentials, profile change history, customer number generation |
| `0003a_customer_security_refinements.sql` | PIN reset, email change workflow |
| `0004_purchases_and_rewards.sql` | Rate settings, purchases, authorisations, ledger, wallet projection |
| `0004a_record_purchase_guard.sql` | Guard `rewards_redeemed_amount > 0`; wallet advisory lock; ledger integrity check |
| `0004b_purchase_engine_fixes.sql` | Zero-reward purchases; stale cross-branch authorisation check |
| `0005_redemption_refund_adjustment.sql` | Redemption, refund, adjustment, reversal |
