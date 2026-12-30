create table if not exists public.email_outbox (
  id uuid primary key default gen_random_uuid(),
  idempotency_key text not null unique,
  email_type text not null check (email_type in ('customer_welcome', 'email_change_verification')),
  recipient_email text not null,
  customer_id uuid references public.customers(id) on delete set null,
  email_change_request_id uuid,
  subject text not null,
  template_data jsonb not null default '{}'::jsonb,
  status text not null default 'pending' check (status in ('pending', 'processing', 'sent', 'failed', 'dead')),
  attempts int not null default 0,
  max_attempts int not null default 5,
  next_attempt_at timestamptz not null default now(),
  provider_message_id text,
  last_error text,
  sent_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists idx_email_outbox_status_next_attempt
  on public.email_outbox (status, next_attempt_at);

alter table public.email_outbox enable row level security;

-- Staff with audit.view or setting.manage can inspect outbox status (no tokens stored)
drop policy if exists email_outbox_staff_select on public.email_outbox;
create policy email_outbox_staff_select on public.email_outbox
  for select to authenticated
  using (
    public.is_active_staff()
    and (public.has_permission('audit.view') or public.has_permission('setting.manage'))
  );

create or replace function public.enqueue_email_outbox(
  p_idempotency_key text,
  p_email_type text,
  p_recipient_email text,
  p_customer_id uuid default null,
  p_email_change_request_id uuid default null,
  p_subject text default '',
  p_template_data jsonb default '{}'::jsonb
) returns uuid
language plpgsql
security definer
set search_path to 'public'
as $$
declare
  v_id uuid;
begin
  insert into public.email_outbox (
    idempotency_key, email_type, recipient_email, customer_id,
    email_change_request_id, subject, template_data
  ) values (
    p_idempotency_key, p_email_type, lower(trim(p_recipient_email)), p_customer_id,
    p_email_change_request_id, p_subject, coalesce(p_template_data, '{}'::jsonb)
  )
  on conflict (idempotency_key) do nothing
  returning id into v_id;

  if v_id is null then
    select id into v_id from public.email_outbox where idempotency_key = p_idempotency_key;
  end if;

  return v_id;
end;
$$;

revoke all on function public.enqueue_email_outbox(text,text,text,uuid,uuid,text,jsonb) from public, anon, authenticated;
grant execute on function public.enqueue_email_outbox(text,text,text,uuid,uuid,text,jsonb) to service_role;
