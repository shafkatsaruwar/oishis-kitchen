-- Push tokens for the iPad admin app. Only admins can read or write them.
create table if not exists public.device_tokens (
  token text primary key,
  environment text not null default 'development' check (environment in ('development', 'production')),
  updated_at timestamptz not null default now()
);

alter table public.device_tokens enable row level security;

grant select, insert, update, delete on public.device_tokens to authenticated;

create policy device_tokens_admin_all on public.device_tokens
  for all to authenticated
  using (public.is_admin())
  with check (public.is_admin());
