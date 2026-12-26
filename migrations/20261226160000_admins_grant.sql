-- The signed-in admin must be allowed to read the admins table, so the rules
-- that check it can see the row. The policy on the table limits the rows to the
-- signed-in user's own.
grant select on public.admins to authenticated;
