CREATE TABLE IF NOT EXISTS grocery_items (
    id          uuid DEFAULT gen_random_uuid() PRIMARY KEY,
    name        text NOT NULL,
    quantity    text,
    price       decimal(10,2),
    is_checked  boolean DEFAULT false,
    created_at  timestamptz DEFAULT now()
);

-- If the table already exists, just add the price column:
ALTER TABLE grocery_items ADD COLUMN IF NOT EXISTS price decimal(10,2);

ALTER TABLE grocery_items ENABLE ROW LEVEL SECURITY;
CREATE POLICY "admin_all" ON grocery_items FOR ALL USING (true) WITH CHECK (true);
