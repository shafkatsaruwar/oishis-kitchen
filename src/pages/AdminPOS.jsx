import { useMemo, useState } from 'react';
import { useQuery } from '@tanstack/react-query';
import { backend as supabase } from '@/lib/backend';
import { ADMIN_EMAIL } from '@/lib/supabase';
import { useAuth } from '@/lib/AuthContext';
import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/input';
import { Dialog, DialogContent, DialogHeader, DialogTitle } from '@/components/ui/dialog';
import { createPhoneOrder, round2, TAX_RATE } from '@/lib/orderMutations';
import { Link } from 'react-router-dom';
import { createPageUrl } from '@/utils';
import {
  Search,
  SlidersHorizontal,
  Minus,
  Plus,
  ArrowLeft,
  BarChart3,
  QrCode,
  UtensilsCrossed,
  Boxes,
  User,
  Banknote,
  Star,
  Trash2,
} from 'lucide-react';
import { cn } from '@/lib/utils';
import { toast } from 'sonner';

const METHODS = [
  { id: 'cash', label: 'Cash', glyph: '💵' },
  { id: 'venmo', label: 'Venmo', glyph: '💙' },
  { id: 'zelle', label: 'Zelle', glyph: '💜' },
];
const QUICK = [10, 20, 50, 100];

/**
 * The notes a customer is likely to hand over for this total, the way Toast's
 * quick-cash keys work: next dollar, next $5, next $10, next $20, then $50/$100.
 * $13.50 → $14 $15 $20 $50. Each one finishes the sale in a single tap.
 */
function quickBills(total) {
  const up = (step) => Math.ceil(total / step) * step;
  const out = [];
  for (const amount of [up(1), up(5), up(10), up(20), 50, 100]) {
    if (amount > total && !out.includes(amount)) out.push(amount);
  }
  return out.slice(0, 4);
}

// QR screenshots live on the register device, same model as the iOS Payments tab.
const QR_KEYS = { venmo: 'ok_pos_venmo_qr', zelle: 'ok_pos_zelle_qr' };

// Favourites are the high-runners you tap all day. Kept on the register device,
// same as the QR codes — no setup, works the moment you star something.
const FAV_KEY = 'ok_pos_favorites';
const readFavorites = () => {
  try {
    return new Set(JSON.parse(localStorage.getItem(FAV_KEY) || '[]'));
  } catch {
    return new Set();
  }
};
const readQR = (method) => {
  try {
    return localStorage.getItem(QR_KEYS[method]) || null;
  } catch {
    return null;
  }
};

/** Every orderable variant of a dish, flattened for one-tap ringing. */
function variantsFor(item) {
  const out = [];
  for (const opt of item.options || []) {
    out.push({
      key: `opt:${opt.name}`,
      chip: opt.name,
      lineName: `${item.name} - ${opt.name}`,
      price: opt.price,
      isTray: /tray/i.test(`${opt.name} ${item.name}`),
    });
  }
  for (const tray of item.tray_options || []) {
    out.push({
      key: `tray:${tray.name}:${tray.label}`,
      chip: tray.name === item.name ? tray.label : tray.name,
      lineName: `${tray.name} (${tray.label})`,
      price: tray.price,
      isTray: true,
    });
  }
  if (out.length === 0) {
    out.push({
      key: 'base',
      chip: '',
      lineName: item.name,
      price: item.price,
      isTray: /tray/i.test(item.name),
    });
  }
  return out;
}

/** A dish tile's stand-in for a photo — first letter on a warm wash. */
function DishThumb({ name, size = 'lg' }) {
  const letter = (name || '?').trim().charAt(0).toUpperCase();
  return (
    <div
      className={cn(
        'flex items-center justify-center rounded-xl bg-gradient-to-br from-amber-100 to-orange-100 text-amber-700 font-bold flex-none',
        size === 'lg' ? 'hidden md:flex w-full h-20 text-2xl' : 'w-12 h-12 text-lg'
      )}
    >
      {letter}
    </div>
  );
}

/** Where the last sale stands: still saving, saved, held on the device, or failed. */
function SaleStatus({ sale, compact = false }) {
  const text = {
    saving: 'Saving…',
    saved: compact ? `#${sale.orderNumber} ✓` : `Saved · #${sale.orderNumber}`,
    queued: compact ? 'Saved on device' : 'No signal: saved on this device, sends when back online',
    failed: compact ? 'NOT SAVED' : 'Did not save. Write it down',
  }[sale.status];
  return (
    <p
      data-testid="pos-sale-status"
      className={cn(
        compact ? 'flex-none' : 'mt-1 text-xs',
        sale.status === 'failed' ? 'text-red-600 font-semibold' : 'text-ink-400'
      )}
    >
      {text}
    </p>
  );
}

/**
 * Sizes live here rather than as chips on the tile. Packed chips put four
 * targets inside a card's width, which is how you ring up a kebab when you
 * meant a polao; a full-width row is impossible to mis-hit. Stays open so a
 * mela run of eight chicken biryani is eight taps, not eight reopens.
 */
function VariantPicker({ item, lines, onAdd, onClose }) {
  if (!item) return null;
  const opts = variantsFor(item);
  return (
    <Dialog open onOpenChange={onClose}>
      <DialogContent className="bg-white max-w-md">
        <DialogHeader>
          <DialogTitle className="text-2xl font-bold text-ink-900 leading-tight">
            {item.name}
          </DialogTitle>
        </DialogHeader>
        <p className="-mt-2 text-sm text-ink-500">Tap a size. Tap again to add another.</p>
        <div className="space-y-2 max-h-[55vh] overflow-y-auto py-1">
          {opts.map((o) => {
            const q =
              lines.find((l) => l.itemId === item.id && l.variantKey === o.key)?.quantity || 0;
            return (
              <button
                key={o.key}
                onClick={() => onAdd(item, o)}
                data-testid={`pos-variant-${o.key}`}
                className={cn(
                  'w-full min-h-[64px] px-4 py-3 rounded-xl border-2 flex items-center gap-3 text-left transition-colors',
                  q > 0
                    ? 'border-amber-400 bg-amber-50'
                    : 'border-gray-200 bg-white hover:border-amber-300'
                )}
              >
                <span className="flex-1 font-semibold text-ink-900 leading-snug">
                  {o.chip || item.name}
                </span>
                <span
                  className={cn(
                    'text-lg font-bold tabular-nums',
                    o.isTray ? 'text-purple-600' : 'text-ink-900'
                  )}
                >
                  ${o.price.toFixed(2)}
                </span>
                <span className="w-9 h-9 rounded-full bg-ink-900 text-white flex items-center justify-center flex-none">
                  {q > 0 ? <span className="text-sm font-bold">{q}</span> : <Plus className="w-4 h-4" />}
                </span>
              </button>
            );
          })}
        </div>
        <Button
          onClick={onClose}
          data-testid="pos-variant-done"
          className="w-full h-12 rounded-xl bg-ink-900 hover:bg-ink-700 text-white text-base font-semibold"
        >
          Done
        </Button>
      </DialogContent>
    </Dialog>
  );
}

/** Today's takings, split the way you'd count the drawer. */
function EndOfDayDialog({ isOpen, onClose }) {
  const { data, isLoading } = useQuery({
    queryKey: ['eod-orders'],
    queryFn: async () => {
      const start = new Date();
      start.setHours(0, 0, 0, 0);
      const { data, error } = await supabase
        .from('orders')
        .select('*')
        .gte('created_at', start.toISOString());
      if (error) throw error;
      return data;
    },
    enabled: isOpen,
    refetchOnMount: 'always',
  });

  const rows = (data || []).filter((o) => o.is_test !== true);
  const paid = rows.filter((o) => o.payment_status === 'paid');
  const sum = (list) => round2(list.reduce((s, o) => s + (o.total || 0), 0));
  const unpaid = rows.filter((o) => o.payment_status !== 'paid' && o.status !== 'cancelled');

  return (
    <Dialog open={isOpen} onOpenChange={onClose}>
      <DialogContent className="bg-white max-w-sm">
        <DialogHeader>
          <DialogTitle className="text-2xl font-bold text-gray-900">End of day</DialogTitle>
        </DialogHeader>
        {isLoading ? (
          <p className="text-center text-gray-500 py-8">Counting…</p>
        ) : (
          <div className="space-y-4">
            <div className="bg-amber-50 rounded-xl p-4 text-center">
              <p className="text-xs font-semibold text-amber-700">COLLECTED TODAY</p>
              <p className="text-4xl font-black text-amber-600 tabular-nums">
                ${sum(paid).toFixed(2)}
              </p>
              <p className="text-xs text-gray-500 mt-1">
                {paid.length} paid order{paid.length === 1 ? '' : 's'}
              </p>
            </div>
            <div className="space-y-2">
              {METHODS.map((m) => {
                const list = paid.filter((o) => (o.payment_method || 'cash') === m.id);
                return (
                  <div
                    key={m.id}
                    className="flex justify-between items-center p-3 rounded-lg bg-gray-50 text-sm"
                  >
                    <span className="text-gray-700">
                      {m.glyph} {m.label}
                      <span className="text-gray-400"> · {list.length}</span>
                    </span>
                    <span className="font-bold tabular-nums">${sum(list).toFixed(2)}</span>
                  </div>
                );
              })}
            </div>
            {unpaid.length > 0 && (
              <div className="flex justify-between items-center p-3 rounded-lg bg-orange-50 text-sm">
                <span className="text-orange-700">
                  Still owed ({unpaid.length} unpaid)
                </span>
                <span className="font-bold text-orange-700 tabular-nums">
                  ${sum(unpaid).toFixed(2)}
                </span>
              </div>
            )}
          </div>
        )}
      </DialogContent>
    </Dialog>
  );
}

/** Register settings: payment QR codes and doors to menu and inventory. */
function SettingsDialog({ isOpen, onClose, onQRChange }) {
  const [venmoQR, setVenmoQR] = useState(() => readQR('venmo'));
  const [zelleQR, setZelleQR] = useState(() => readQR('zelle'));

  const upload = (method, setter) => (e) => {
    const file = e.target.files?.[0];
    if (!file) return;
    const reader = new FileReader();
    reader.onload = () => {
      try {
        localStorage.setItem(QR_KEYS[method], reader.result);
        setter(reader.result);
        onQRChange();
        toast.success(`${method} QR saved on this device`);
      } catch {
        toast.error('Image too large to store — crop the screenshot tighter.');
      }
    };
    reader.readAsDataURL(file);
  };

  return (
    <Dialog open={isOpen} onOpenChange={onClose}>
      <DialogContent className="bg-white max-w-md">
        <DialogHeader>
          <DialogTitle className="text-2xl font-bold text-gray-900">Register settings</DialogTitle>
        </DialogHeader>
        <div>
          <p className="text-xs font-semibold text-gray-500 mb-2">PAYMENT QR CODES</p>
          <p className="text-xs text-gray-500 mb-3">
            Screenshot your QR in the Venmo / Zelle app and upload it. Stored on this device and
            shown to the customer at payment.
          </p>
          <div className="grid grid-cols-2 gap-3">
            {[
              ['venmo', venmoQR, setVenmoQR, '💙 Venmo'],
              ['zelle', zelleQR, setZelleQR, '💜 Zelle'],
            ].map(([method, img, setter, label]) => (
              <div key={method} className="border border-gray-200 rounded-xl p-3 text-center">
                <p className="text-sm font-semibold mb-2">{label}</p>
                {img ? (
                  <>
                    <img src={img} alt={`${method} QR`} className="w-full rounded-lg mb-2" />
                    <button
                      onClick={() => {
                        localStorage.removeItem(QR_KEYS[method]);
                        setter(null);
                        onQRChange();
                      }}
                      className="text-xs text-red-500 underline"
                    >
                      Remove
                    </button>
                  </>
                ) : (
                  <label className="block cursor-pointer">
                    <div className="border-2 border-dashed border-gray-200 rounded-lg py-6 text-gray-400">
                      <QrCode className="w-8 h-8 mx-auto mb-1" />
                      <span className="text-xs">Upload QR image</span>
                    </div>
                    <input type="file" accept="image/*" className="hidden" onChange={upload(method, setter)} />
                  </label>
                )}
              </div>
            ))}
          </div>
        </div>
        <div>
          <p className="text-xs font-semibold text-gray-500 mb-2">MANAGE</p>
          <div className="grid grid-cols-2 gap-2">
            <Link
              to={createPageUrl('AdminMenu')}
              className="flex items-center gap-2 p-3 rounded-lg border border-gray-200 hover:border-amber-400 text-sm text-gray-800"
            >
              <UtensilsCrossed className="w-4 h-4 text-amber-600" />
              Menu &amp; prices
            </Link>
            <Link
              to={createPageUrl('AdminInventory')}
              className="flex items-center gap-2 p-3 rounded-lg border border-gray-200 hover:border-amber-400 text-sm text-gray-800"
            >
              <Boxes className="w-4 h-4 text-amber-600" />
              Inventory
            </Link>
          </div>
        </div>
      </DialogContent>
    </Dialog>
  );
}

/**
 * The terminal. Items fill the screen, the ticket lives on the right and stays
 * put through payment — the customer's order never leaves view.
 */
export default function AdminPOS() {
  const { user } = useAuth();
  const isAdmin = user?.email === ADMIN_EMAIL;

  // 'items' → 'payment' (only for an odd cash amount or showing a QR)
  const [stage, setStage] = useState('items');
  const [lines, setLines] = useState([]);
  const [pickerItem, setPickerItem] = useState(null);
  const [category, setCategory] = useState(null);
  const [search, setSearch] = useState('');
  const [customName, setCustomName] = useState('');
  const [customPrice, setCustomPrice] = useState('');
  const [showCustom, setShowCustom] = useState(false);

  const [method, setMethod] = useState('cash');
  const [tenderedText, setTenderedText] = useState('');
  // The sale just rung up — its change due and whether it reached the server.
  const [lastSale, setLastSale] = useState(null);

  const [showEOD, setShowEOD] = useState(false);
  const [showSettings, setShowSettings] = useState(false);
  const [qrVersion, setQrVersion] = useState(0);
  const [favorites, setFavorites] = useState(readFavorites);
  const [confirmClear, setConfirmClear] = useState(false);

  const { data: menu = [] } = useQuery({
    queryKey: ['admin-menu-items'],
    queryFn: async () => {
      const { data, error } = await supabase
        .from('menu_items')
        .select('*')
        .order('category_order')
        .order('display_order');
      if (error) throw error;
      return data;
    },
    enabled: isAdmin,
  });

  const categories = useMemo(() => {
    const map = new Map();
    for (const item of menu) {
      if (!map.has(item.category)) {
        map.set(item.category, { name: item.category, icon: item.category_icon, items: [] });
      }
      map.get(item.category).items.push(item);
    }
    return [...map.values()];
  }, [menu]);

  const shownItems = useMemo(() => {
    const pool =
      category === 'favorites'
        ? menu.filter((i) => favorites.has(i.id))
        : category
          ? categories.find((c) => c.name === category)?.items || []
          : menu;
    return pool.filter(
      (i) => i.is_available && (!search || i.name.toLowerCase().includes(search.toLowerCase()))
    );
  }, [menu, categories, category, search, favorites]);

  // Starred items ride at the top of whatever is on screen.
  const [starredItems, otherItems] = useMemo(() => {
    if (category === 'favorites') return [shownItems, []];
    return [
      shownItems.filter((i) => favorites.has(i.id)),
      shownItems.filter((i) => !favorites.has(i.id)),
    ];
  }, [shownItems, favorites, category]);

  const subtotal = round2(lines.reduce((s, l) => s + l.price * l.quantity, 0));
  const tax = round2(subtotal * TAX_RATE);
  const total = round2(subtotal + tax);
  const itemCount = lines.reduce((s, l) => s + l.quantity, 0);

  const tendered = tenderedText === '' ? null : Number(tenderedText);
  const change = tendered == null ? null : round2(tendered - total);
  const canTake = lines.length > 0 && (method !== 'cash' || (change != null && change >= 0));
  const bills = quickBills(total);

  // eslint-disable-next-line react-hooks/exhaustive-deps
  const activeQR = useMemo(() => readQR(method), [method, qrVersion]);

  const toggleFavorite = (id) =>
    setFavorites((prev) => {
      const next = new Set(prev);
      next.has(id) ? next.delete(id) : next.add(id);
      try {
        localStorage.setItem(FAV_KEY, JSON.stringify([...next]));
      } catch {
        /* a full quota shouldn't break ringing up a sale */
      }
      return next;
    });

  const addOne = (item, variant) =>
    setLines((prev) => {
      const idx = prev.findIndex((l) => l.itemId === item.id && l.variantKey === variant.key);
      if (idx >= 0) {
        const next = [...prev];
        next[idx] = { ...next[idx], quantity: next[idx].quantity + 1 };
        return next;
      }
      return [
        ...prev,
        {
          itemId: item.id,
          variantKey: variant.key,
          name: variant.lineName,
          price: variant.price,
          quantity: 1,
        },
      ];
    });

  const bump = (idx, delta) =>
    setLines((prev) =>
      prev
        .map((l, i) => (i === idx ? { ...l, quantity: l.quantity + delta } : l))
        .filter((l) => l.quantity > 0)
    );

  const addCustom = () => {
    const price = parseFloat(customPrice);
    if (!customName.trim() || Number.isNaN(price)) return;
    setLines((prev) => [
      ...prev,
      {
        itemId: `custom-${Date.now()}`,
        variantKey: 'custom',
        name: customName.trim(),
        price: round2(price),
        quantity: 1,
      },
    ]);
    setCustomName('');
    setCustomPrice('');
    setShowCustom(false);
  };

  /**
   * One tap closes the sale and the register is ready for the next customer at
   * once. The write runs behind it: waiting on a festival's cell signal before
   * the next person could be served is what made checkout slow. With no signal
   * createPhoneOrder saves to the device and syncs later; a real failure stays
   * on screen until dismissed so the sale can be written down.
   */
  const completeSale = (payMethod, tenderedAmount = null) => {
    if (lines.length === 0) return;
    const sold = lines;
    const saleTotal = total;
    const id = Date.now();
    setLastSale({
      id,
      method: payMethod,
      total: saleTotal,
      change: payMethod === 'cash' && tenderedAmount != null ? round2(tenderedAmount - saleTotal) : 0,
      status: 'saving',
    });
    newSale();

    const now = new Date();
    const settle = (patch) => setLastSale((s) => (s?.id === id ? { ...s, ...patch } : s));
    createPhoneOrder({
      source: 'pos',
      customerName: 'Walk-in',
      customerPhone: '',
      customerEmail: '',
      items: sold.map((l) => ({
        name: l.name,
        price: l.price,
        quantity: l.quantity,
        special_instructions: '',
      })),
      pickupDate: now.toISOString().slice(0, 10),
      pickupTime: now.toTimeString().slice(0, 5),
      specialRequests: null,
      paidNow: true,
      paymentMethod: payMethod,
      status: 'completed',
    })
      .then((order) =>
        settle({ orderNumber: order.order_number, status: order._queued ? 'queued' : 'saved' })
      )
      .catch((err) => {
        settle({ status: 'failed' });
        toast.error(
          `$${saleTotal.toFixed(2)} ${payMethod} sale did not save: ${err.message || 'unknown error'}. Write it down.`,
          { duration: Infinity, closeButton: true }
        );
      });
  };

  // Two taps, not a blocking confirm() — a modal dialog stalls the whole
  // register, and at a counter you want the undo to be visual, not modal.
  const clearTicket = () => {
    if (lines.length === 0) return;
    if (!confirmClear) {
      setConfirmClear(true);
      setTimeout(() => setConfirmClear(false), 3000);
      return;
    }
    setLines([]);
    setStage('items');
    setTenderedText('');
    setConfirmClear(false);
  };

  const newSale = () => {
    setLines([]);
    setStage('items');
    setTenderedText('');
    setMethod('cash');
    setSearch('');
  };

  // Given a `variant`, the tile is that one size: tapping it rings it straight up.
  const itemCard = (item, variant = null) => {
    const opts = variant ? [variant] : variantsFor(item);
    const multi = opts.length > 1;
    // One number for the tile: how many of this dish (or this size) are on the ticket.
    const qty = lines.reduce(
      (n, l) => (l.itemId === item.id && (!variant || l.variantKey === variant.key) ? n + l.quantity : n),
      0
    );
    const starred = favorites.has(item.id);
    const low = Math.min(...opts.map((o) => o.price));
    const ring = opts[0];
    const open = () => (multi ? setPickerItem(item) : addOne(item, ring));
    return (
      <div
        key={variant ? `${item.id}:${variant.key}` : item.id}
        role="button"
        tabIndex={0}
        onClick={open}
        onKeyDown={(e) => {
          if (e.key === 'Enter' || e.key === ' ') {
            e.preventDefault();
            open();
          }
        }}
        data-testid={variant ? `pos-add-${item.id}-${variant.key}` : `pos-add-${item.id}`}
        aria-label={multi ? `${item.name}, ${opts.length} sizes` : `Add ${ring.lineName}`}
        className={cn(
          'relative bg-white rounded-2xl p-3 flex flex-col cursor-pointer transition-shadow',
          'focus:outline-none focus-visible:ring-2 focus-visible:ring-amber-500',
          qty > 0 ? 'ring-2 ring-amber-400 shadow-md' : 'hover:shadow-md'
        )}
      >
        <button
          onClick={(e) => {
            e.stopPropagation();
            toggleFavorite(item.id);
          }}
          aria-label={starred ? `Unfavourite ${item.name}` : `Favourite ${item.name}`}
          data-testid={`pos-fav-${item.id}`}
          className="absolute top-2 right-2 z-10 w-8 h-8 rounded-full bg-white/90 backdrop-blur flex items-center justify-center shadow-sm"
        >
          <Star
            className={cn(
              'w-4 h-4 transition-colors',
              starred ? 'fill-amber-500 text-amber-500' : 'text-ink-300'
            )}
          />
        </button>

        <DishThumb name={item.name} />
        <p className="pr-8 md:pr-0 md:mt-2.5 text-base font-semibold text-ink-900 leading-snug line-clamp-2">
          {item.name}
        </p>
        {multi && (
          <p className="mt-1 text-xs font-medium text-ink-400">{opts.length} sizes</p>
        )}
        {variant?.chip && (
          <p className="mt-0.5 text-sm font-bold text-amber-700 leading-snug">{variant.chip}</p>
        )}
        <div className="mt-auto pt-3 flex items-center justify-between">
          <span
            className={cn(
              'text-lg font-bold tabular-nums',
              ring.isTray && !multi ? 'text-purple-600' : 'text-ink-900'
            )}
          >
            {multi && <span className="text-xs font-semibold text-ink-400 mr-1">from</span>}
            ${low.toFixed(2)}
          </span>
          {/* Decoration, not a control — the whole tile is the target. */}
          <span
            aria-hidden="true"
            className="w-9 h-9 rounded-full bg-ink-900 text-white flex items-center justify-center flex-none relative"
          >
            <Plus className="w-4 h-4" />
            {qty > 0 && (
              <span className="absolute -top-1.5 -right-1.5 bg-amber-500 text-white text-[10px] font-bold w-5 h-5 rounded-full flex items-center justify-center">
                {qty}
              </span>
            )}
          </span>
        </div>
      </div>
    );
  };

  if (!isAdmin) {
    return (
      <div className="h-full flex items-center justify-center">
        <p className="text-xl text-gray-700">Admin access only.</p>
      </div>
    );
  }

  return (
    // Side by side on a tablet; on a phone the ticket stacks under the dishes,
    // since a 340px ticket beside the rail left the dish grid no width at all.
    <div className="h-full flex flex-col md:flex-row gap-2 md:gap-4 p-2 md:p-4 overflow-hidden">
      {/* ─────────── Items / payment ─────────── */}
      <section className="flex-1 min-h-0 min-w-0 flex flex-col overflow-hidden">
        {stage === 'items' && (
          <>
            <header className="flex-none">
              <div className="flex items-center gap-2 md:gap-3 mb-3">
                <h1 className="hidden sm:block text-2xl font-bold text-ink-900 truncate">
                  {category === 'favorites' ? 'Favourites' : category || 'All items'}
                </h1>
                <div className="flex-1" />
                <div className="relative w-full max-w-md">
                  <Search className="absolute left-3 top-1/2 -translate-y-1/2 w-4 h-4 text-gray-400" />
                  <Input
                    value={search}
                    onChange={(e) => setSearch(e.target.value)}
                    placeholder="Search"
                    className="pl-9 h-11 rounded-xl bg-white border-gray-200"
                    data-testid="pos-search"
                  />
                </div>
                <button
                  onClick={() => setShowSettings(true)}
                  className="w-11 h-11 rounded-xl bg-white border border-gray-200 flex items-center justify-center text-ink-500 hover:border-amber-400 flex-none"
                  aria-label="Register settings"
                >
                  <SlidersHorizontal className="w-4 h-4" />
                </button>
                <button
                  onClick={() => setShowEOD(true)}
                  className="w-11 h-11 rounded-xl bg-white border border-gray-200 flex items-center justify-center text-ink-500 hover:border-amber-400 flex-none"
                  aria-label="End of day"
                >
                  <BarChart3 className="w-4 h-4" />
                </button>
              </div>

              {/* Wraps rather than scrolls: a half-sliced chip at the edge reads as
                  a glitch, and a category you cannot see is one you will not use. */}
              <div className="flex flex-wrap gap-1.5 md:gap-2 pb-2 md:pb-3">
                <button
                  onClick={() => setCategory(null)}
                  className={cn(
                    'px-3 py-1.5 text-xs md:px-5 md:py-2.5 rounded-full md:text-sm font-semibold whitespace-nowrap transition-colors',
                    !category ? 'bg-ink-900 text-white' : 'bg-white text-ink-600 hover:bg-ink-50'
                  )}
                >
                  All
                </button>
                {favorites.size > 0 && (
                  <button
                    onClick={() => setCategory('favorites')}
                    data-testid="pos-cat-favorites"
                    className={cn(
                      'px-3 py-1.5 text-xs md:px-5 md:py-2.5 rounded-full md:text-sm font-semibold whitespace-nowrap transition-colors flex items-center gap-1.5',
                      category === 'favorites'
                        ? 'bg-ink-900 text-white'
                        : 'bg-white text-ink-600 hover:bg-ink-50'
                    )}
                  >
                    <Star
                      className={cn(
                        'w-3.5 h-3.5',
                        category === 'favorites' ? 'fill-white' : 'fill-amber-500 text-amber-500'
                      )}
                    />
                    Favourites
                  </button>
                )}
                {categories.map((c) => (
                  <button
                    key={c.name}
                    onClick={() => setCategory(c.name)}
                    className={cn(
                      'px-3 py-1.5 text-xs md:px-5 md:py-2.5 rounded-full md:text-sm font-semibold whitespace-nowrap transition-colors',
                      category === c.name
                        ? 'bg-ink-900 text-white'
                        : 'bg-white text-ink-600 hover:bg-ink-50'
                    )}
                  >
                    {c.name}
                  </button>
                ))}
              </div>
            </header>

            <div className="flex-1 overflow-y-auto pr-1">
              {starredItems.length > 0 && (
                <>
                  {/* Only worth labelling when both groups are on screen at once —
                      inside a filter the chip and the heading already said it. */}
                  {!category && (
                    <p className="flex items-center gap-1.5 text-xs font-bold text-amber-600 mb-2 tracking-wide">
                      <Star className="w-3.5 h-3.5 fill-amber-500 text-amber-500" />
                      FAVOURITES
                    </p>
                  )}
                  {/* A starred dish with sizes gets a tile per size, so the mela
                      menu is one tap per item instead of tile, size, Done. */}
                  <div className="grid grid-cols-2 md:grid-cols-3 xl:grid-cols-4 gap-2 md:gap-4 pb-5">
                    {starredItems.flatMap((item) => {
                      const opts = variantsFor(item);
                      return opts.length > 1 ? opts.map((o) => itemCard(item, o)) : [itemCard(item)];
                    })}
                  </div>
                </>
              )}
              {otherItems.length > 0 && (
                <>
                  {starredItems.length > 0 && !category && (
                    <p className="text-xs font-bold text-ink-400 mb-2 tracking-wide">
                      EVERYTHING ELSE
                    </p>
                  )}
                  <div className="grid grid-cols-2 md:grid-cols-3 xl:grid-cols-4 gap-2 md:gap-4 pb-4">
                    {otherItems.map((item) => itemCard(item))}
                  </div>
                </>
              )}
              {shownItems.length === 0 && (
                <p className="text-center text-ink-400 py-16">
                  {category === 'favorites'
                    ? 'No favourites yet — tap the star on any item.'
                    : 'Nothing matches.'}
                </p>
              )}
            </div>
          </>
        )}

        {stage === 'payment' && (
          <div className="flex-1 overflow-y-auto">
            <button
              onClick={() => setStage('items')}
              className="flex items-center gap-2 text-ink-600 mb-6 hover:text-ink-900"
            >
              <ArrowLeft className="w-5 h-5" />
              <span className="font-medium">Back</span>
            </button>

            <h1 className="text-3xl font-bold text-ink-900 mb-1">Payment Methods</h1>
            <p className="text-ink-500 mb-6">Choose payment method</p>

            <div className="grid grid-cols-3 gap-5 max-w-4xl">
              {METHODS.map((m) => (
                <button
                  key={m.id}
                  onClick={() => {
                    setMethod(m.id);
                    setTenderedText('');
                  }}
                  data-testid={`pos-method-${m.id}`}
                  className={cn(
                    'rounded-3xl px-6 py-10 text-center transition-all border-2',
                    method === m.id
                      ? 'bg-ink-900 text-white border-ink-900 shadow-lg'
                      : 'bg-white border-gray-200 hover:border-gray-300'
                  )}
                >
                  <div className="text-5xl mb-3">{m.glyph}</div>
                  <div className="text-xl font-bold">{m.label}</div>
                </button>
              ))}
            </div>

            <div className="mt-10 max-w-4xl">
              {method === 'cash' ? (
                <>
                  <p className="text-sm font-bold text-gray-500 mb-3 tracking-wide">CASH RECEIVED</p>
                  <Input
                    type="number"
                    inputMode="decimal"
                    step="0.01"
                    value={tenderedText}
                    onChange={(e) => setTenderedText(e.target.value)}
                    placeholder="0.00"
                    className="!text-4xl font-bold h-20 rounded-2xl bg-white px-6"
                    data-testid="pos-tendered"
                    autoFocus
                  />
                  <div className="flex gap-3 flex-wrap mt-4">
                    <button
                      onClick={() => setTenderedText(total.toFixed(2))}
                      className="px-8 py-4 rounded-2xl bg-white border-2 border-gray-200 text-lg font-semibold hover:border-ink-900"
                    >
                      Exact
                    </button>
                    {QUICK.map((v) => (
                      <button
                        key={v}
                        onClick={() => setTenderedText(v.toFixed(2))}
                        className="px-8 py-4 rounded-2xl bg-white border-2 border-gray-200 text-lg font-semibold hover:border-ink-900"
                      >
                        ${v}
                      </button>
                    ))}
                  </div>
                  {change != null && (
                    <div
                      className={cn(
                        'mt-5 px-8 py-6 rounded-2xl flex justify-between items-center font-bold',
                        change >= 0 ? 'bg-orange-50 text-orange-700' : 'bg-red-50 text-red-600'
                      )}
                    >
                      <span className="text-xl">{change >= 0 ? 'Change to give' : 'Short by'}</span>
                      <span className="text-5xl tabular-nums">${Math.abs(change).toFixed(2)}</span>
                    </div>
                  )}
                </>
              ) : activeQR ? (
                <div className="text-center">
                  <p className="text-xs font-semibold text-gray-500 mb-3">
                    CUSTOMER SCANS TO PAY ${total.toFixed(2)}
                  </p>
                  <img
                    src={activeQR}
                    alt={`${method} QR code`}
                    className="w-80 mx-auto rounded-2xl border border-gray-200 bg-white p-3"
                  />
                </div>
              ) : (
                <button
                  onClick={() => setShowSettings(true)}
                  className="w-full p-6 rounded-2xl border-2 border-dashed border-gray-200 text-gray-400"
                >
                  <QrCode className="w-8 h-8 mx-auto mb-2" />
                  No {method} QR on this device — tap to add it
                </button>
              )}
            </div>
          </div>
        )}

      </section>

      {/* ─────────── Current Order ─────────── */}
      <aside className="w-full md:w-[340px] flex-none max-h-[60%] md:max-h-none bg-white rounded-2xl flex flex-col overflow-hidden">
        <div className="p-3 md:p-5 pb-2 md:pb-3 flex-none">
          <div className="flex items-center justify-between md:mb-3">
            <h2 className="text-lg md:text-xl font-bold text-ink-900">Current Order</h2>
            {lines.length > 0 && (
              <button
                onClick={clearTicket}
                data-testid="pos-clear"
                aria-label="Clear ticket"
                className={cn(
                  'flex items-center gap-1.5 px-2.5 py-1.5 rounded-lg text-xs font-semibold transition-colors',
                  confirmClear ? 'bg-red-500 text-white' : 'text-red-500 hover:bg-red-50'
                )}
              >
                <Trash2 className="w-3.5 h-3.5" />
                {confirmClear ? 'Tap to confirm' : 'Clear'}
              </button>
            )}
          </div>
          <div className="hidden md:flex items-center gap-2 text-sm text-ink-600">
            <div className="w-7 h-7 rounded-full bg-amber-100 flex items-center justify-center">
              <User className="w-4 h-4 text-amber-700" />
            </div>
            Walk-in
          </div>
        </div>

        <div className="flex-1 overflow-y-auto px-3 md:px-5 space-y-3" data-testid="pos-ticket">
          {/* The last sale stays up — change due in big type — until the next
              customer's first item, so it can be counted out while they order. */}
          {lastSale && lines.length === 0 && (
            <div
              data-testid="pos-last-sale"
              className={cn(
                'rounded-2xl p-4 text-center',
                lastSale.change > 0 ? 'bg-orange-50' : 'bg-green-50'
              )}
            >
              {lastSale.change > 0 ? (
                <>
                  <p className="text-xs font-bold tracking-wide text-orange-700">GIVE CHANGE</p>
                  <p
                    className="text-5xl font-black text-orange-600 tabular-nums"
                    data-testid="pos-change-due"
                  >
                    ${lastSale.change.toFixed(2)}
                  </p>
                </>
              ) : (
                <p className="text-2xl font-bold text-green-700">✓ Paid</p>
              )}
              <p className="mt-2 text-sm text-ink-600">
                {METHODS.find((m) => m.id === lastSale.method)?.label} · ${lastSale.total.toFixed(2)}
              </p>
              <SaleStatus sale={lastSale} />
            </div>
          )}
          {lastSale && lines.length > 0 && (
            <div className="flex items-center justify-between gap-2 rounded-lg bg-gray-50 px-3 py-1.5 text-xs text-ink-500">
              <span>
                Last sale ${lastSale.total.toFixed(2)}
                {lastSale.change > 0 && ` · change $${lastSale.change.toFixed(2)}`}
              </span>
              <SaleStatus sale={lastSale} compact />
            </div>
          )}
          {!lastSale && lines.length === 0 && (
            <p className="text-sm text-gray-400 text-center py-6 md:py-10">
              Tap items to start an order.
            </p>
          )}
          {lines.map((l, idx) => (
            <div key={`${l.itemId}-${l.variantKey}`} className="flex items-center gap-3">
              <DishThumb name={l.name} size="sm" />
              <div className="flex-1 min-w-0">
                <p className="text-sm text-ink-900 truncate">{l.name}</p>
                <p className="text-sm font-bold text-ink-900 tabular-nums">
                  ${round2(l.price * l.quantity).toFixed(2)}
                </p>
              </div>
              {stage === 'items' ? (
                <div className="flex items-center gap-2 flex-none">
                  <button
                    onClick={() => bump(idx, -1)}
                    className="w-7 h-7 rounded-full bg-gray-100 flex items-center justify-center text-ink-600"
                    aria-label={`One fewer ${l.name}`}
                  >
                    <Minus className="w-3.5 h-3.5" />
                  </button>
                  <span className="w-4 text-center text-sm font-semibold tabular-nums">
                    {l.quantity}
                  </span>
                  <button
                    onClick={() => bump(idx, 1)}
                    className="w-7 h-7 rounded-full bg-gray-100 flex items-center justify-center text-ink-600"
                    aria-label={`One more ${l.name}`}
                  >
                    <Plus className="w-3.5 h-3.5" />
                  </button>
                </div>
              ) : (
                <span className="text-sm text-ink-500 flex-none">x{l.quantity}</span>
              )}
            </div>
          ))}

          {stage === 'items' && (
            <div className="pt-2">
              {showCustom ? (
                <div className="flex gap-1.5">
                  <Input
                    value={customName}
                    onChange={(e) => setCustomName(e.target.value)}
                    placeholder="Name"
                    className="flex-1 h-9"
                    autoFocus
                  />
                  <Input
                    value={customPrice}
                    onChange={(e) => setCustomPrice(e.target.value)}
                    type="number"
                    step="0.01"
                    placeholder="$"
                    className="w-20 h-9"
                    onKeyDown={(e) => e.key === 'Enter' && addCustom()}
                  />
                  <Button
                    onClick={addCustom}
                    className="h-9 px-3 bg-ink-900 hover:bg-ink-700 text-white"
                  >
                    Add
                  </Button>
                </div>
              ) : (
                <button
                  onClick={() => setShowCustom(true)}
                  className="text-xs text-amber-600 font-medium hover:underline"
                >
                  + Custom amount
                </button>
              )}
            </div>
          )}
        </div>

        <div className="p-3 md:p-5 pt-2 md:pt-3 flex-none">
          <div className="bg-gray-50 rounded-xl px-4 py-2.5 md:py-4 space-y-2 text-sm">
            {tax > 0 && (
              <>
                <div className="flex justify-between text-ink-500">
                  <span>Subtotal</span>
                  <span className="tabular-nums" data-testid="pos-subtotal">
                    ${subtotal.toFixed(2)}
                  </span>
                </div>
                <div className="flex justify-between text-ink-500">
                  <span>Tax</span>
                  <span className="tabular-nums">${tax.toFixed(2)}</span>
                </div>
              </>
            )}
            <div
              className={cn(
                'flex justify-between font-bold text-ink-900',
                tax > 0 && 'pt-2 border-t border-gray-200'
              )}
            >
              <span>Total</span>
              <span className="text-lg tabular-nums" data-testid="pos-total">
                ${total.toFixed(2)}
              </span>
            </div>
          </div>

          {/* Payment is one tap from here, like Toast's Fast cash: the exact
              amount, the notes they're likely holding, or a Venmo/Zelle they've
              shown you. Each closes the sale; the old payment screen is kept
              for an odd amount or putting the QR in front of the customer. */}
          {stage === 'items' && lines.length > 0 && (
            <div className="mt-3 space-y-2" data-testid="pos-pay">
              <Button
                onClick={() => completeSale('cash', total)}
                data-testid="pos-pay-exact"
                className="w-full h-14 rounded-xl bg-green-600 hover:bg-green-700 text-white text-lg font-bold"
              >
                <Banknote className="w-5 h-5 mr-2" />
                Exact cash ${total.toFixed(2)}
              </Button>
              {bills.length > 0 && (
                <div className="grid grid-cols-4 gap-2">
                  {bills.map((b) => (
                    <button
                      key={b}
                      onClick={() => completeSale('cash', b)}
                      data-testid={`pos-pay-bill-${b}`}
                      aria-label={`Paid with $${b}, change $${round2(b - total).toFixed(2)}`}
                      className="h-12 rounded-xl border-2 border-green-600 text-green-700 text-lg font-bold hover:bg-green-50 tabular-nums"
                    >
                      ${b}
                    </button>
                  ))}
                </div>
              )}
              <div className="grid grid-cols-2 gap-2">
                {METHODS.filter((m) => m.id !== 'cash').map((m) => (
                  <button
                    key={m.id}
                    onClick={() => completeSale(m.id)}
                    data-testid={`pos-pay-${m.id}`}
                    className="h-12 rounded-xl border-2 border-gray-200 bg-white font-semibold text-ink-900 hover:border-ink-900"
                  >
                    {m.glyph} {m.label} paid
                  </button>
                ))}
              </div>
              <button
                onClick={() => setStage('payment')}
                data-testid="pos-more-payment"
                className="w-full text-xs text-ink-500 hover:text-ink-900 py-1"
              >
                Other amount · show Venmo/Zelle QR
              </button>
            </div>
          )}
          {stage === 'payment' && (
            <Button
              onClick={() => completeSale(method, method === 'cash' ? tendered : null)}
              disabled={!canTake}
              data-testid="pos-take-payment"
              className="w-full h-13 py-4 mt-4 rounded-xl bg-green-600 hover:bg-green-700 text-white text-base font-semibold"
            >
              <Banknote className="w-5 h-5 mr-2" />
              {method === 'cash' ? `Take $${total.toFixed(2)}` : `They paid $${total.toFixed(2)}`}
            </Button>
          )}
          {itemCount > 0 && stage === 'items' && (
            <p className="hidden md:block text-center text-xs text-gray-400 mt-2">
              {itemCount} item{itemCount === 1 ? '' : 's'}
            </p>
          )}
        </div>
      </aside>

      <VariantPicker
        item={pickerItem}
        lines={lines}
        onAdd={addOne}
        onClose={() => setPickerItem(null)}
      />
      <EndOfDayDialog isOpen={showEOD} onClose={() => setShowEOD(false)} />
      <SettingsDialog
        isOpen={showSettings}
        onClose={() => setShowSettings(false)}
        onQRChange={() => setQrVersion((v) => v + 1)}
      />
    </div>
  );
}
