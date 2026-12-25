-- Run this once in your Supabase SQL Editor (project → SQL Editor → New query)
-- Creates the menu_items table and seeds all your current menu items

create table if not exists public.menu_items (
  id uuid default gen_random_uuid() primary key,
  category text not null,
  category_icon text not null default '🍽️',
  category_order integer not null default 0,
  name text not null,
  description text not null default '',
  price numeric(10,2) not null,
  spice_level integer not null default 0 check (spice_level between 0 and 3),
  options jsonb,
  tray_options jsonb,
  min_qty integer not null default 1,
  is_available boolean not null default true,
  display_order integer not null default 0,
  created_at timestamptz default now(),
  updated_at timestamptz default now()
);

alter table public.menu_items enable row level security;

-- Anyone can read (website uses anon key)
create policy "Public read" on public.menu_items for select using (true);

-- Admin app can write (also uses anon key)
create policy "Anon write" on public.menu_items for all using (true) with check (true);

-- Seed all menu items
insert into public.menu_items
  (category, category_icon, category_order, name, description, price, spice_level, options, tray_options, min_qty, display_order)
values
  -- Signature Biryani & Rice Dishes
  ('Signature Biryani & Rice Dishes','🍚',1,'Biryani',
   'Aromatic rice dish with your choice of protein - a celebration favorite.',
   7.99,3,
   '[{"name":"Chicken","price":7.99},{"name":"Beef","price":11.99},{"name":"Lamb/Kacchi","price":14.99},{"name":"Morog Polao","price":8.99}]',
   '[{"name":"Chicken Biryani","label":"Full Tray","price":180},{"name":"Beef Tehari","label":"Full Tray","price":190},{"name":"Beef Kacchi","label":"Full Tray","price":260},{"name":"Mutton Kacchi","label":"Full Tray","price":290}]',
   1,1),

  ('Signature Biryani & Rice Dishes','🍚',1,'Pulao','Fragrant spiced rice.',2.99,1,
   '[{"name":"Regular","price":2.99},{"name":"Per Large Aluminum Tray","price":74.99}]',null,1,2),

  ('Signature Biryani & Rice Dishes','🍚',1,'Desi Style Fried Rice',
   'Desi-style fried rice with your choice of protein.',5.99,1,
   '[{"name":"Chicken","price":6.99},{"name":"Shrimp","price":6.50},{"name":"Vegetable","price":5.99},{"name":"Egg","price":5.99}]',
   null,1,3),

  -- Entrées & Curries
  ('Entrées & Curries','🍛',2,'Beef Curry',
   'Beef curry cooked to perfection. Will remind of home.',4.99,2,
   '[{"name":"Regular","price":4.99},{"name":"With Potatoes","price":6.50},{"name":"Per Pound","price":12.99}]',
   '[{"name":"Beef Curry","label":"Full Tray","price":240}]',1,1),

  ('Entrées & Curries','🍛',2,'Chicken Roast',
   'Perfectly spiced chicken pieces in rich gravy. $3.25 per piece.',3.25,2,null,null,1,2),

  ('Entrées & Curries','🍛',2,'Chicken Yellow Curry','Mild, aromatic chicken curry.',2.99,1,
   '[{"name":"Hard Chicken (per 2 pieces)","price":2.99},{"name":"Whole Chicken","price":34.99}]',null,1,3),

  ('Entrées & Curries','🍛',2,'Egg Korma','Boiled eggs in creamy korma sauce.',1.99,2,null,null,1,4),
  ('Entrées & Curries','🍛',2,'Fish Curry (Rohu)','Traditional Bengali fish curry.',5.29,2,null,null,1,5),
  ('Entrées & Curries','🍛',2,'Fish Fillet Curry','Fish fillet in aromatic curry sauce.',5.25,2,null,null,1,6),
  ('Entrées & Curries','🍛',2,'Fish Bhuna/Dopyaja','Fish with caramelized onions.',5.25,2,null,null,1,7),
  ('Entrées & Curries','🍛',2,'Fish Curry w/ Vegetables','Fish curry with cauliflower, eggplant, and potatoes.',7.49,2,null,null,1,8),
  ('Entrées & Curries','🍛',2,'Kachki Mach','Small fish curry - Bengali specialty.',2.99,2,null,null,1,9),
  ('Entrées & Curries','🍛',2,'Daal','Home-style lentils.',2.99,1,null,null,1,10),
  ('Entrées & Curries','🍛',2,'Mixed Vegetable','Seasonal vegetables in light curry.',3.99,1,null,
   '[{"name":"Mixed Vegetable","label":"Full Tray","price":120},{"name":"Mixed Vegetable","label":"Half Tray","price":60}]',1,11),

  -- Kebabs & Grilled
  ('Kebabs & Grilled','🍢',3,'Beef Koobideh','Grilled beef skewers served with rice.',18.99,2,null,null,1,1),
  ('Kebabs & Grilled','🍢',3,'Kebab','Delicious kebabs with your choice of protein.',2.25,2,
   '[{"name":"Chicken Shami Kebab","price":2.25},{"name":"Beef Shami Kebab","price":2.75},{"name":"Tuna Kebab","price":1.99},{"name":"Chicken Boti Kebab","price":8.99}]',
   null,1,2),

  -- Appetizers & Snacks
  ('Appetizers & Snacks','🥟',4,'Shingara/Samosa','Crispy pastry filled with spiced vegetables.',1.99,1,null,null,1,1),
  ('Appetizers & Snacks','🥟',4,'Egg Aloo Chop','Egg and potato croquettes.',1.99,1,null,null,1,2),
  ('Appetizers & Snacks','🥟',4,'Vegetable Pakoda','Mixed vegetable fritters.',2.25,1,null,null,1,3),
  ('Appetizers & Snacks','🥟',4,'Fish Fillet Fry','Crispy fried fish fillets.',3.25,1,null,null,1,4),
  ('Appetizers & Snacks','🥟',4,'Chicken Kofta','Spiced chicken meatballs.',2.25,1,null,null,1,5),

  -- Sides & Bhorta
  ('Sides & Bhorta','🥗',5,'Plain Rice','Steamed white rice.',2.00,0,null,null,1,1),
  ('Sides & Bhorta','🥗',5,'Bhorta','Traditional mashed dishes with your choice.',2.50,2,
   '[{"name":"Broccoli","price":2.50},{"name":"Green Beans","price":2.50},{"name":"Eggplant","price":2.50},{"name":"Potato","price":2.50},{"name":"Tomato","price":2.50},{"name":"Lentil","price":2.50},{"name":"Egg","price":2.50}]',
   null,1,2),

  -- Desserts & Sweets
  ('Desserts & Sweets','🍮',6,'Bengali Roshmalai','Small milk curd balls dipped in 4 kinds of milk.',2.99,0,null,null,1,1),
  ('Desserts & Sweets','🍮',6,'Bengali Roshogolla','Milk curd balls dipped in sugar syrup.',1.99,0,null,null,1,2),
  ('Desserts & Sweets','🍮',6,'Jorda (Half Tray)','Sweet yellow rice with saffron and nuts.',50.00,0,null,null,1,3),
  ('Desserts & Sweets','🍮',6,'Payesh (Full Tray)','Traditional rice pudding with milk.',84.99,0,null,null,1,4),

  -- Beverages
  ('Beverages','🥤',7,'Borhani','Traditional spiced yogurt drink - perfect with biryani.',3.99,0,null,null,1,1);
