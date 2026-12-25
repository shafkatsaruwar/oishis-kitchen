-- Run this in your Supabase SQL Editor to add VIP and Test flags to orders

ALTER TABLE orders ADD COLUMN IF NOT EXISTS is_test boolean DEFAULT false;
ALTER TABLE orders ADD COLUMN IF NOT EXISTS is_vip  boolean DEFAULT false;
