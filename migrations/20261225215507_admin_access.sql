-- Admin access: a table of admin user ids, and rules that use it.
-- Admins are listed in public.admins, never read from a token claim.

create table if not exists public.admins (
  user_id text primary key
);
alter table public.admins enable row level security;
drop policy if exists admins_read_self on public.admins;
create policy admins_read_self on public.admins
  for select to authenticated using (user_id = (select auth.uid()));

-- Owner's Google account (created by Google sign-in on this backend).
insert into public.admins (user_id) values ('r5asjp4TogQm1VPskO46mrFRe995vfRg')
  on conflict do nothing;

create or replace function public.is_admin()
returns boolean
language sql
stable
as $$
  select exists (select 1 from public.admins a where a.user_id = (select auth.uid()))
$$;
grant execute on function public.is_admin() to anon, authenticated;

-- orders: visitors may place an order; only admins read, change or delete.
grant insert on public.orders to anon, authenticated;
grant select, update, delete on public.orders to authenticated;
drop policy if exists orders_public_insert on public.orders;
create policy orders_public_insert on public.orders for insert to anon, authenticated with check (true);
drop policy if exists orders_admin_all on public.orders;
create policy orders_admin_all on public.orders for all to authenticated
  using (public.is_admin()) with check (public.is_admin());

-- menu_items: visitors read; admins change.
grant select on public.menu_items to anon;
grant insert, update, delete on public.menu_items to authenticated;
drop policy if exists menu_items_admin_write on public.menu_items;
create policy menu_items_admin_write on public.menu_items for all to authenticated
  using (public.is_admin()) with check (public.is_admin());

-- reviews: visitors read and submit (pending only); admins change.
grant select, insert on public.reviews to anon;
grant select, insert, update, delete on public.reviews to authenticated;
drop policy if exists reviews_public_read on public.reviews;
create policy reviews_public_read on public.reviews for select to anon, authenticated using (true);
drop policy if exists reviews_public_submit on public.reviews;
create policy reviews_public_submit on public.reviews for insert to anon, authenticated
  with check (status = 'pending' or public.is_admin());
drop policy if exists reviews_admin_write on public.reviews;
create policy reviews_admin_write on public.reviews for all to authenticated
  using (public.is_admin()) with check (public.is_admin());

-- event_requests: visitors submit; admins read and change.
grant insert on public.event_requests to anon, authenticated;
grant select, update, delete on public.event_requests to authenticated;
drop policy if exists event_requests_public_insert on public.event_requests;
create policy event_requests_public_insert on public.event_requests for insert to anon, authenticated with check (true);
drop policy if exists event_requests_admin_all on public.event_requests;
create policy event_requests_admin_all on public.event_requests for all to authenticated
  using (public.is_admin()) with check (public.is_admin());

-- Admin-only tables: no visitor grant at all.
grant select, insert, update, delete on public.grocery_items, public.ingredients, public.tasks,
  public.pos_favorites, public.pos_settings, public.pos_tickets to authenticated;
drop policy if exists grocery_items_admin on public.grocery_items;
create policy grocery_items_admin on public.grocery_items for all to authenticated
  using (public.is_admin()) with check (public.is_admin());
drop policy if exists ingredients_admin on public.ingredients;
create policy ingredients_admin on public.ingredients for all to authenticated
  using (public.is_admin()) with check (public.is_admin());
drop policy if exists tasks_admin on public.tasks;
create policy tasks_admin on public.tasks for all to authenticated
  using (public.is_admin()) with check (public.is_admin());
drop policy if exists pos_favorites_admin on public.pos_favorites;
create policy pos_favorites_admin on public.pos_favorites for all to authenticated
  using (public.is_admin()) with check (public.is_admin());
drop policy if exists pos_settings_admin on public.pos_settings;
create policy pos_settings_admin on public.pos_settings for all to authenticated
  using (public.is_admin()) with check (public.is_admin());
drop policy if exists pos_tickets_admin on public.pos_tickets;
create policy pos_tickets_admin on public.pos_tickets for all to authenticated
  using (public.is_admin()) with check (public.is_admin());
