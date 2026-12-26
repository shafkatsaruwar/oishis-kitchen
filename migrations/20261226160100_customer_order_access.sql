-- Customer order access, through narrow functions instead of open reads.

-- Track one order by its exact number (anyone with the number).
create or replace function public.track_order(p_order_number text)
returns setof public.orders
language sql stable security definer set search_path = ''
as $$
  select o.* from public.orders o where o.order_number = p_order_number
$$;
revoke all on function public.track_order(text) from public;
grant execute on function public.track_order(text) to anon, authenticated;

-- A signed-in customer's own orders, matched by the account's email.
create or replace function public.my_orders()
returns setof public.orders
language sql stable security definer set search_path = ''
as $$
  select o.* from public.orders o
  where lower(o.customer_email) = lower((select u.email from auth."user" u where u.id = auth.uid()))
  order by o.created_at desc
$$;
revoke all on function public.my_orders() from public;
grant execute on function public.my_orders() to authenticated;

-- A signed-in customer cancels one of their own orders.
create or replace function public.cancel_my_order(p_order_id uuid)
returns void
language plpgsql security definer set search_path = ''
as $$
begin
  update public.orders o set status = 'cancelled'
  where o.id = p_order_id
    and lower(o.customer_email) = lower((select u.email from auth."user" u where u.id = auth.uid()));
  if not found then
    raise exception 'order not found for this account';
  end if;
end
$$;
revoke all on function public.cancel_my_order(uuid) from public;
grant execute on function public.cancel_my_order(uuid) to authenticated;

-- Booked pickup slots only: no customer details.
create or replace function public.booked_pickup_slots()
returns table (pickup_date text, pickup_time text)
language sql stable security definer set search_path = ''
as $$
  select o.pickup_date, o.pickup_time from public.orders o
  where o.pickup_date is not null and o.pickup_time is not null
    and coalesce(o.status, '') <> 'cancelled'
$$;
revoke all on function public.booked_pickup_slots() from public;
grant execute on function public.booked_pickup_slots() to anon, authenticated;
