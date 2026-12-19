import { useState } from 'react';
import { motion } from 'framer-motion';
import { Card, CardContent } from '@/components/ui/card';
import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/input';
import { Trash2, Plus, Minus, ArrowRight, AlertCircle } from 'lucide-react';
import { useCart } from '../components/ordering/CartContext';
import { Link } from 'react-router-dom';
import { createPageUrl } from '../utils';
import { useAuth } from '@/lib/AuthContext';
import { ADMIN_EMAIL } from '@/lib/supabase';
import { toast } from 'sonner';

/** Admin-only: put anything in the cart at any price, then check out as usual. */
function AdminCustomItem() {
  const { addToCart } = useCart();
  const [name, setName] = useState('');
  const [price, setPrice] = useState('');
  const amount = parseFloat(price);
  const valid = name.trim() !== '' && amount > 0;

  const add = () => {
    if (!valid) return;
    addToCart({
      name: name.trim(),
      price: Math.round(amount * 100) / 100,
      quantity: 1,
      minQty: 1,
      special_instructions: '',
    });
    toast.success(`Added ${name.trim()} to cart`);
    setName('');
    setPrice('');
  };

  return (
    <Card className="border-2 border-dashed border-amber-300 bg-amber-50/60 shadow-none text-left">
      <CardContent className="p-5">
        <p className="text-xs font-bold tracking-wide text-amber-700 mb-1">ADMIN · CUSTOM ITEM</p>
        <p className="text-sm text-gray-600 mb-3">
          Only you see this. Add anything at any price, then check out.
        </p>
        <div className="flex gap-2">
          <Input
            value={name}
            onChange={(e) => setName(e.target.value)}
            placeholder="e.g. Catering setup fee"
            aria-label="Custom item name"
            className="flex-1 bg-white"
          />
          <Input
            type="number"
            inputMode="decimal"
            step="0.01"
            min="0"
            value={price}
            onChange={(e) => setPrice(e.target.value)}
            onKeyDown={(e) => e.key === 'Enter' && add()}
            placeholder="$0.00"
            aria-label="Custom item price"
            className="w-28 bg-white"
          />
          <Button
            onClick={add}
            disabled={!valid}
            className="bg-amber-500 hover:bg-amber-600 text-white"
          >
            Add
          </Button>
        </div>
      </CardContent>
    </Card>
  );
}

export default function Cart() {
  const { cart, updateQuantity, removeFromCart, getCartTotal, clearCart } = useCart();
  const { user } = useAuth();
  const isAdmin = user?.email === ADMIN_EMAIL;

  const TAX_RATE = 0; // taxes removed
  const subtotal = getCartTotal();
  const tax = subtotal * TAX_RATE;
  const total = subtotal + tax;

  if (cart.length === 0) {
    return (
      <div className="min-h-screen bg-gradient-to-b from-gray-50 to-white flex items-center justify-center px-6">
        <motion.div
          initial={{ opacity: 0, scale: 0.9 }}
          animate={{ opacity: 1, scale: 1 }}
          className="text-center"
        >
          <div className="text-8xl mb-6">🛒</div>
          <h1 className="text-4xl font-bold text-gray-900 mb-4">Your Cart is Empty</h1>
          <p className="text-xl text-gray-600 mb-8">
            Add some delicious items to get started!
          </p>
          <Link to={createPageUrl('OrderOnline')}>
            <Button size="lg" className="bg-gradient-to-r from-cyan-600 to-blue-700 hover:from-cyan-700 hover:to-blue-800">
              Browse Menu
            </Button>
          </Link>
          {isAdmin && (
            <div className="mt-10 max-w-lg mx-auto">
              <AdminCustomItem />
            </div>
          )}
        </motion.div>
      </div>
    );
  }

  return (
    <div className="min-h-screen bg-gradient-to-b from-gray-50 to-white">
      <div className="max-w-6xl mx-auto px-6 py-12">
        <motion.div
          initial={{ opacity: 0, y: -20 }}
          animate={{ opacity: 1, y: 0 }}
        >
          <h1 className="text-5xl font-bold mb-4">
            <span className="text-gray-900">Your</span> <span className="text-cyan-600">Cart</span>
          </h1>
          <p className="text-xl text-gray-700 mb-8">Review your order before checkout</p>
        </motion.div>

        <div className="grid lg:grid-cols-3 gap-8">
          {/* Cart Items */}
          <div className="lg:col-span-2 space-y-4">
            {cart.map((item, idx) => (
              <motion.div
                key={item.name}
                initial={{ opacity: 0, x: -20 }}
                animate={{ opacity: 1, x: 0 }}
                transition={{ delay: idx * 0.1 }}
              >
                <Card className="border-0 shadow-lg">
                  <CardContent className="p-6">
                    <div className="flex items-start gap-4">
                      <div className="flex-1">
                        <h3 className="text-xl font-bold text-gray-900 mb-1">{item.name}</h3>
                        <p className="text-lg text-amber-700 font-semibold">${item.price.toFixed(2)} each</p>
                        {item.minQty > 1 && item.quantity < item.minQty && (
                          <p className="text-sm text-red-500 font-semibold mt-1">⚠ Minimum order: {item.minQty}</p>
                        )}
                        {item.minQty > 1 && item.quantity >= item.minQty && (
                          <p className="text-sm text-gray-500 mt-1">Minimum quantity: {item.minQty}</p>
                        )}
                      </div>

                      <div className="flex items-center gap-4">
                        <div className="flex items-center gap-2 bg-gray-100 rounded-lg p-1">
                          <Button
                            size="icon"
                            variant="ghost"
                            onClick={() => updateQuantity(item.name, item.quantity - 1)}
                            disabled={item.quantity <= (item.minQty || 1)}
                            className="h-8 w-8"
                          >
                            <Minus className="w-4 h-4" />
                          </Button>
                          <span className="w-12 text-center font-semibold">{item.quantity}</span>
                          <Button
                            size="icon"
                            variant="ghost"
                            onClick={() => updateQuantity(item.name, item.quantity + 1)}
                            className="h-8 w-8"
                          >
                            <Plus className="w-4 h-4" />
                          </Button>
                        </div>

                        <div className="text-right">
                          <p className="text-xl font-bold text-gray-900">
                            ${(item.price * item.quantity).toFixed(2)}
                          </p>
                        </div>

                        <Button
                          size="icon"
                          variant="ghost"
                          onClick={() => removeFromCart(item.name)}
                          className="text-red-500 hover:text-red-700 hover:bg-red-50"
                        >
                          <Trash2 className="w-5 h-5" />
                        </Button>
                      </div>
                    </div>
                  </CardContent>
                </Card>
              </motion.div>
            ))}

            {isAdmin && <AdminCustomItem />}

            <div className="flex justify-between items-center pt-4">
              <Link to={createPageUrl('OrderOnline')}>
                <Button variant="outline" size="lg">
                  ← Continue Shopping
                </Button>
              </Link>
              <Button
                variant="ghost"
                onClick={clearCart}
                className="text-red-600 hover:text-red-700 hover:bg-red-50"
              >
                Clear Cart
              </Button>
            </div>
          </div>

          {/* Order Summary */}
          <div className="lg:col-span-1">
            <motion.div
              initial={{ opacity: 0, x: 20 }}
              animate={{ opacity: 1, x: 0 }}
              className="sticky top-24"
            >
              <Card className="border-0 shadow-2xl">
                <CardContent className="p-8">
                  <h2 className="text-2xl font-bold text-gray-900 mb-6">Order Summary</h2>

                  <div className="space-y-4 mb-6">
                    <div className="flex justify-between text-lg">
                      <span className="text-gray-600">Subtotal</span>
                      <span className="font-semibold">${subtotal.toFixed(2)}</span>
                    </div>
                    {tax > 0 && (
                      <div className="flex justify-between text-lg">
                        <span className="text-gray-600">Tax</span>
                        <span className="font-semibold">${tax.toFixed(2)}</span>
                      </div>
                    )}
                    <div className="border-t-2 border-gray-200 pt-4">
                      <div className="flex justify-between text-2xl font-bold">
                        <span>Total</span>
                        <span className="text-cyan-600">${total.toFixed(2)}</span>
                      </div>
                    </div>
                  </div>

                  <div className="bg-amber-50 rounded-xl p-4 mb-6 border border-amber-200">
                    <div className="flex items-start gap-2">
                      <AlertCircle className="w-5 h-5 text-amber-700 flex-shrink-0 mt-0.5" />
                      <div className="text-sm text-gray-700">
                        <p className="font-semibold mb-1">Pickup Only</p>
                        <p>We do not offer delivery. Orders must be picked up at our location.</p>
                      </div>
                    </div>
                  </div>

                  <Link to={createPageUrl('Checkout')}>
                    <Button size="lg" className="w-full bg-gradient-to-r from-blue-600 to-blue-700 hover:from-blue-700 hover:to-blue-800 text-lg py-6">
                      Proceed to Checkout
                      <ArrowRight className="w-5 h-5 ml-2" />
                    </Button>
                  </Link>

                  <p className="text-xs text-gray-500 text-center mt-4">
                    Most items ready in 2 hours. Large orders may take longer.
                  </p>
                </CardContent>
              </Card>
            </motion.div>
          </div>
        </div>
      </div>
    </div>
  );
}