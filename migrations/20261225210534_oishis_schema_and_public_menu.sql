-- Oishi's Kitchen schema (copied from the Supabase layout) and public menu read.
-- Only menu_items is readable by visitors. Every other table stays closed.

create table if not exists event_requests (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  email text not null,
  phone text,
  event_type text,
  event_date text,
  guest_count text,
  budget text,
  message text,
  created_at timestamptz default now()
);

create table if not exists grocery_items (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  quantity text,
  price numeric,
  is_checked boolean default false,
  created_at timestamptz default now(),
  store text
);

create table if not exists ingredients (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  quantity numeric not null default 0,
  unit text not null default 'x',
  low_threshold numeric not null default 1,
  created_at timestamptz not null default now(),
  barcode text
);

create table if not exists menu_items (
  id uuid primary key default gen_random_uuid(),
  category text not null,
  category_icon text not null default '🍽️',
  category_order integer not null default 0,
  name text not null,
  description text not null default '',
  price numeric not null,
  spice_level integer not null default 0,
  options jsonb,
  tray_options jsonb,
  min_qty integer not null default 8,
  is_available boolean not null default true,
  display_order integer not null default 0,
  created_at timestamptz default now(),
  updated_at timestamptz default now(),
  stock_qty integer,
  low_stock_threshold integer default 5,
  show_on_register boolean not null default true
);

create table if not exists orders (
  id uuid primary key default gen_random_uuid(),
  order_number text not null,
  customer_name text not null,
  customer_email text not null,
  customer_phone text,
  items jsonb not null default '[]'::jsonb,
  subtotal numeric,
  tax numeric,
  total numeric,
  pickup_date text,
  pickup_time text,
  special_requests text,
  status text default 'pending',
  payment_method text,
  payment_status text,
  created_at timestamptz default now(),
  is_test boolean default false,
  is_vip boolean default false,
  source text,
  tip numeric not null default 0
);

create table if not exists pos_favorites (
  menu_item_id uuid not null,
  created_at timestamptz not null default now()
);

create table if not exists pos_settings (
  key text primary key,
  value text,
  updated_at timestamptz not null default now()
);

create table if not exists pos_tickets (
  id uuid primary key,
  lines jsonb not null default '[]'::jsonb,
  customer_name text,
  updated_at timestamptz not null default now(),
  updated_by text
);

create table if not exists reviews (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  email text not null,
  review_text text not null,
  rating integer default 5,
  status text default 'pending',
  created_at timestamptz default now()
);

create table if not exists tasks (
  id uuid primary key default gen_random_uuid(),
  title text not null,
  due_date date,
  is_done boolean not null default false,
  created_at timestamptz not null default now()
);

alter table public.event_requests enable row level security;
alter table public.grocery_items enable row level security;
alter table public.ingredients enable row level security;
alter table public.menu_items enable row level security;
alter table public.orders enable row level security;
alter table public.pos_favorites enable row level security;
alter table public.pos_settings enable row level security;
alter table public.pos_tickets enable row level security;
alter table public.reviews enable row level security;
alter table public.tasks enable row level security;

grant select on public.menu_items to anon, authenticated;
drop policy if exists menu_items_public_read on public.menu_items;
create policy menu_items_public_read on public.menu_items for select to anon, authenticated using (true);
