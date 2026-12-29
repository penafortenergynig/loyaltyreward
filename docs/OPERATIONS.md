# Operations

## One-time setup

### Configure customer number generation (blocking)

Customer registration is **blocked** until this is done. Run in Supabase SQL Editor as `postgres`:

```sql
-- 1. Inspect the existing dataset (do NOT share the personal output, only the numbers)
select public.inspect_customer_number_pattern();
