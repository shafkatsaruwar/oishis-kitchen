import { useMemo, useState } from 'react';
import { useQuery } from '@tanstack/react-query';
import { backend as supabase } from '@/lib/backend';
import { ADMIN_EMAIL } from '@/lib/supabase';
import { useAuth } from '@/lib/AuthContext';
import { Card, CardContent } from '@/components/ui/card';
import { Input } from '@/components/ui/input';
import { Button } from '@/components/ui/button';
import { Store, Receipt, Search, Download } from 'lucide-react';
import InvoiceDialog from '@/components/admin/InvoiceDialog';
import { isWalkIn } from '@/lib/orderSource';
import { cn } from '@/lib/utils';
import { toast } from 'sonner';

const money = (n) => `$${Number(n || 0).toFixed(2)}`;

/** Local midnight, so "today" means today here rather than in UTC. */
const startOfToday = () => {
  const d = new Date();
  d.setHours(0, 0, 0, 0);
  return d;
};

/** A timestamp's calendar day here, as yyyy-mm-dd — what a date input holds. */
const localDay = (when) => {
  const d = new Date(when);
  const pad = (n) => String(n).padStart(2, '0');
  return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`;
};

/** "Dec 19, 2026" for a yyyy-mm-dd, read as a local date rather than UTC midnight. */
const dayLabel = (day) => {
  const [y, m, d] = day.split('-').map(Number);
  return new Date(y, m - 1, d).toLocaleDateString(undefined, {
    month: 'short',
    day: 'numeric',
    year: 'numeric',
  });
};

const methodLabel = { cash: '💵 Cash', venmo: '💙 Venmo', zelle: '💜 Zelle' };
const methodName = { cash: 'Cash', venmo: 'Venmo', zelle: 'Zelle' };

const MONEY = '$#,##0.00';
const bold = (value) => ({ value, fontWeight: 'bold' });

/**
 * One row per dish, so the sheet can be sorted and summed by dish. The order
 * total sits on each order's first row only: repeated on every line, summing
 * the column would count an order once per dish.
 *
 * Excel has no time zones, so the date is written as the local wall-clock time
 * — an 11:17 PM sale stays on its own day instead of moving to tomorrow (UTC).
 */
async function exportWalkInsToExcel(orders, fileName) {
  const { default: writeExcelFile } = await import('write-excel-file/browser');

  const header = [
    'Date', 'Time', 'Order #', 'Dish', 'Qty', 'Unit price', 'Line total',
    'Order total', 'Payment', 'Customer', 'Notes',
  ].map(bold);
  const rows = [header];
  let grandTotal = 0;

  // Oldest first reads like the day happened.
  for (const order of [...orders].reverse()) {
    const at = new Date(order.created_at);
    const wallClock = new Date(Date.UTC(at.getFullYear(), at.getMonth(), at.getDate(), at.getHours(), at.getMinutes()));
    const time = at.toLocaleTimeString(undefined, { hour: 'numeric', minute: '2-digit' });
    const items = order.items?.length ? order.items : [{ name: '(no items)', quantity: 0, price: 0 }];
    grandTotal += Number(order.total || 0);

    items.forEach((item, i) => {
      const first = i === 0;
      const notes = [item.special_instructions, first ? order.special_requests : null]
        .filter(Boolean)
        .join(' · ');
      const qty = Number(item.quantity || 0);
      const price = Number(item.price || 0);
      rows.push([
        { value: wallClock, type: Date, format: 'mmm d, yyyy' },
        time,
        order.order_number,
        item.name,
        { value: qty, type: Number },
        { value: price, type: Number, format: MONEY },
        { value: Math.round(qty * price * 100) / 100, type: Number, format: MONEY },
        first ? { value: Number(order.total || 0), type: Number, format: MONEY } : null,
        first ? methodName[order.payment_method] || order.payment_method || '' : null,
        first ? order.customer_name || '' : null,
        notes || null,
      ]);
    });
  }

  rows.push([
    bold('Total'), null, bold(`${orders.length} sale${orders.length === 1 ? '' : 's'}`), null, null, null, null,
    { value: Math.round(grandTotal * 100) / 100, type: Number, format: MONEY, fontWeight: 'bold' },
    null, null, null,
  ]);

  const columns = [
    { width: 14 }, { width: 10 }, { width: 10 }, { width: 32 }, { width: 6 }, { width: 11 },
    { width: 11 }, { width: 12 }, { width: 10 }, { width: 18 }, { width: 36 },
  ];
  await writeExcelFile(rows, { columns, sheet: 'Walk-ins', stickyRowsCount: 1 }).toFile(fileName);
}

/**
 * Counter sales, kept out of Orders.
 *
 * A walk-in is finished the moment it is rung up — there is nothing to confirm,
 * prepare or hand over — so it only clutters a queue that exists to track work
 * in progress. This is a log: what was sold, when, for how much.
 */
export default function AdminWalkIns() {
  const { user } = useAuth();
  const [search, setSearch] = useState('');
  const [invoiceOrder, setInvoiceOrder] = useState(null);
  // 'today' | 'all' | 'day' (the date picked in `day`, yyyy-mm-dd)
  const [view, setView] = useState('today');
  const [day, setDay] = useState('');

  const isAdmin = user?.email === ADMIN_EMAIL;

  const { data: orders = [], isLoading } = useQuery({
    queryKey: ['walk-in-orders'],
    queryFn: async () => {
      const { data, error } = await supabase
        .from('orders')
        .select('*')
        .order('created_at', { ascending: false });
      if (error) throw error;
      return data;
    },
    enabled: isAdmin,
    // Sales also come from the iPad register; a tab left open picks them up.
    refetchInterval: 30_000,
  });

  const walkIns = useMemo(
    () => orders.filter((o) => isWalkIn(o) && o.is_test !== true),
    [orders]
  );

  const today = useMemo(() => {
    const start = startOfToday();
    return walkIns.filter((o) => new Date(o.created_at) >= start);
  }, [walkIns]);

  const shown = useMemo(() => {
    const base =
      view === 'all'
        ? walkIns
        : view === 'day'
          ? walkIns.filter((o) => localDay(o.created_at) === day)
          : today;
    const q = search.trim().toLowerCase();
    if (!q) return base;
    return base.filter(
      (o) =>
        o.order_number?.toLowerCase().includes(q) ||
        o.items?.some((i) => i.name?.toLowerCase().includes(q))
    );
  }, [walkIns, today, view, day, search]);

  const period = view === 'all' ? 'all time' : view === 'day' ? `on ${dayLabel(day)}` : 'today';

  const takings = useMemo(
    () => shown.reduce((sum, o) => sum + Number(o.total || 0), 0),
    [shown]
  );

  const [exporting, setExporting] = useState(false);
  // Exports exactly what is on screen: the chosen day (or all) and any search.
  const exportShown = async () => {
    const fileDay = view === 'day' ? day : localDay(new Date());
    const fileName = view === 'all' ? `walk-ins-all-to-${fileDay}.xlsx` : `walk-ins-${fileDay}.xlsx`;
    setExporting(true);
    try {
      await exportWalkInsToExcel(shown, fileName);
    } catch (err) {
      toast.error(`Could not export: ${err.message || 'unknown error'}`);
    } finally {
      setExporting(false);
    }
  };

  if (!isAdmin) {
    return (
      <div className="min-h-screen flex items-center justify-center">
        <p className="text-xl text-gray-700">Admin access only.</p>
      </div>
    );
  }

  return (
    <div className="min-h-screen bg-gray-50 py-10">
      <div className="max-w-3xl mx-auto px-4">
        <div className="flex flex-wrap items-center gap-3 mb-6">
          <Store className="w-7 h-7 text-amber-600" />
          <h1 className="text-3xl font-bold text-gray-900">Walk-ins</h1>
          <span className="ml-auto text-right">
            <span className="block text-2xl font-bold text-amber-600 tabular-nums">
              {money(takings)}
            </span>
            <span className="text-xs text-gray-500">
              {shown.length} sale{shown.length === 1 ? '' : 's'} {period}
            </span>
          </span>
        </div>

        <Card className="bg-white mb-6">
          <CardContent className="p-4 flex flex-wrap gap-2">
            <div className="relative flex-1 min-w-[12rem]">
              <Search className="w-4 h-4 text-gray-400 absolute left-3 top-1/2 -translate-y-1/2" />
              <Input
                value={search}
                onChange={(e) => setSearch(e.target.value)}
                placeholder="Order # or dish"
                className="pl-9"
              />
            </div>
            <Button
              variant="outline"
              onClick={() => {
                setView('today');
                setDay('');
              }}
              className={cn('border-gray-300', view === 'today' && 'bg-gray-900 text-white border-gray-900')}
            >
              Today
            </Button>
            <Input
              type="date"
              value={day}
              max={localDay(new Date())}
              onChange={(e) => {
                setDay(e.target.value);
                setView(e.target.value ? 'day' : 'today');
              }}
              aria-label="Show one date"
              className={cn('w-auto', view === 'day' && 'border-gray-900 ring-1 ring-gray-900')}
            />
            <Button
              variant="outline"
              onClick={() => {
                setView('all');
                setDay('');
              }}
              className={cn('border-gray-300', view === 'all' && 'bg-gray-900 text-white border-gray-900')}
            >
              All
            </Button>
            <Button
              onClick={exportShown}
              disabled={exporting || shown.length === 0}
              className="bg-green-700 hover:bg-green-800 text-white"
            >
              <Download className="w-4 h-4 mr-1.5" />
              {exporting ? 'Exporting…' : 'Export to Excel'}
            </Button>
          </CardContent>
        </Card>

        {isLoading ? (
          <p className="text-center text-gray-600 py-10">Loading…</p>
        ) : shown.length === 0 ? (
          <p className="text-center text-gray-600 py-10">
            {view === 'all' ? 'No counter sales yet.' : `No counter sales ${period}.`}
          </p>
        ) : (
          <Card className="bg-white">
            <CardContent className="p-0 divide-y divide-gray-100">
              {shown.map((order) => (
                <div key={order.id} className="flex items-center gap-3 p-3">
                  <div className="flex-1 min-w-0">
                    <div className="flex items-center gap-2">
                      <span className="font-medium text-gray-900">#{order.order_number}</span>
                      <span className="text-xs text-gray-500">
                        {methodLabel[order.payment_method] || order.payment_method}
                      </span>
                    </div>
                    <div className="text-sm text-gray-500 truncate">
                      {new Date(order.created_at).toLocaleString(undefined, {
                        month: 'short',
                        day: 'numeric',
                        hour: 'numeric',
                        minute: '2-digit',
                      })}
                      {' · '}
                      {order.items?.length || 0} item{(order.items?.length || 0) === 1 ? '' : 's'}
                    </div>
                  </div>
                  <span className="font-semibold text-gray-900 tabular-nums">
                    {money(order.total)}
                  </span>
                  <button
                    onClick={() => setInvoiceOrder(order)}
                    className="text-gray-300 hover:text-amber-600"
                    aria-label={`Receipt for ${order.order_number}`}
                  >
                    <Receipt className="w-4 h-4" />
                  </button>
                </div>
              ))}
            </CardContent>
          </Card>
        )}
      </div>

      <InvoiceDialog
        order={invoiceOrder}
        isOpen={!!invoiceOrder}
        onClose={() => setInvoiceOrder(null)}
      />
    </div>
  );
}
