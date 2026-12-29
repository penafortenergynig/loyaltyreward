# Penafort Customer Loyalty and Rewards Management System

Multi-branch loyalty platform: central customer identity, per-branch reward wallets,
purchase recording, physical-store redemption, refunds, manual adjustments,
management reporting, and a read-only customer portal.

## Stack
- React + TypeScript + Vite + Tailwind (frontend — Phase 3+)
- Supabase PostgreSQL + Auth + RLS (backend)
- Supabase Edge Functions / SQL RPCs for atomic financial operations
- Brevo (or equivalent) for transactional email

## Repository layout
See `docs/ARCHITECTURE.md` and `docs/DATABASE.md`.

## Local setup
1. `supabase init` (if not already initialised)
2. `supabase link --project-ref <ref>`
3. `supabase db push` — applies `supabase/migrations/*.sql` in order
4. Create the first superadmin:
   - Create the auth user (Supabase dashboard or admin API)
   - Run, in the SQL editor as `postgres`:
     ```sql
     select public.bootstrap_first_superadmin(
       '<auth_user_id>'::uuid,
       'EMP-0001',
       'Full Name',
       'admin@penafort.example'
     );
