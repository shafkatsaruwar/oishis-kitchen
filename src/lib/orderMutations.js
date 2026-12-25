import { backend as supabase } from '@/lib/backend';
import { enqueueInsert, isNetworkError, isOnline, throwIfCannotWrite } from '@/lib/offline';
import emailjs from '@emailjs/browser';

/**
 * Every write here asks PostgREST for the updated row back and throws when
 * nothing comes back.
 *
 * Without `.select()`, an UPDATE that matches zero rows returns 204 — exactly
 * like a successful one. The iOS app had this bug: reversing a payment appeared
 * to work, the UI showed it, and the next refresh silently restored "paid"
 * because the write had never landed.
 */
async function updateOrder(orderId, patch) {
  throwIfCannotWrite('This order update');
  const { data, error } = await supabase
    .from('orders')
    .update(patch)
    .eq('id', orderId)
    .select();

  if (error) throw error;
  if (!data || data.length === 0) {
    throw new Error("The database didn't update any order. Nothing was saved — please try again.");
  }
  return data[0];
}

export const setOrderStatus = (orderId, status) => updateOrder(orderId, { status });

export const recordPayment = (orderId, method) =>
  updateOrder(orderId, { payment_status: 'paid', payment_method: method });

export const reversePayment = (orderId) =>
  updateOrder(orderId, { payment_status: null, payment_method: null });

export const setOrderFlags = (orderId, { isTest, isVip }) =>
  updateOrder(orderId, { is_test: isTest, is_vip: isVip });

/**
 * Removes or reinstates tax on an order that already exists — a website order
 * from a customer who turns out to be tax-exempt, say.
 *
 * The subtotal is recomputed from the line items rather than trusted from the
 * row, so an order saved before subtotal was stored still totals correctly.
 */
export function orderSubtotal(order) {
  if (typeof order.subtotal === 'number') return round2(order.subtotal);
  return round2((order.items || []).reduce((sum, i) => sum + (i.price || 0) * (i.quantity || 0), 0));
}

/**
 * Replaces an order's line items and recomputes its totals. Lines carry
 * { name, price, quantity, special_instructions } — the same shape checkout
 * writes — so labels, invoices and receipts keep working on edited orders.
 * Tax follows the current rate (0 since 2026-08-16).
 */
export const updateOrderItems = (order, items, pickup) => {
  const subtotal = round2(items.reduce((sum, i) => sum + i.price * i.quantity, 0));
  const tax = round2(subtotal * TAX_RATE);
  return updateOrder(order.id, {
    items,
    subtotal,
    tax,
    total: round2(subtotal + tax),
    ...pickup,
  });
};

export const setOrderTaxExempt = (order, exempt) => {
  const subtotal = orderSubtotal(order);
  const tax = exempt ? 0 : round2(subtotal * TAX_RATE);
  return updateOrder(order.id, {
    subtotal,
    tax,
    total: round2(subtotal + tax),
  });
};

export async function deleteOrder(orderId) {
  throwIfCannotWrite('Deleting this order');
  const { error } = await supabase.from('orders').delete().eq('id', orderId);
  if (error) throw error;
}

/** Six base-36 characters, uppercased — same format the checkout generates. */
export function generateOrderNumber() {
  const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';
  return Array.from({ length: 6 }, () => alphabet[Math.floor(Math.random() * alphabet.length)]).join('');
}

// Taxes removed 2026-08-16 — orders store tax 0 so totals stay subtotal + tax.
export const TAX_RATE = 0;

export const round2 = (n) => Math.round(n * 100) / 100;

/** Creates an order taken over the phone, matching the web checkout's shape. */
export async function createPhoneOrder({
  customerName,
  customerPhone,
  customerEmail,
  items,
  pickupDate,
  pickupTime,
  specialRequests,
  paidNow,
  paymentMethod,
  noTax = false,
  // 'confirmed' for phone orders; the register writes 'completed' — the sale is
  // done the moment it's rung up
  status = 'confirmed',
  // A phone order joins the queue like a website order; the register passes
  // 'pos' because a counter sale is already finished.
  source = 'online',
}) {
  const subtotal = round2(items.reduce((sum, i) => sum + i.price * i.quantity, 0));
  // Tax-exempt orders still store a tax of 0 rather than null, so every total
  // downstream stays subtotal + tax without special cases.
  const tax = noTax ? 0 : round2(subtotal * TAX_RATE);
  const total = round2(subtotal + tax);

  const row = {
    order_number: generateOrderNumber(),
    customer_name: (customerName || 'Walk-in').trim(),
    customer_email: (customerEmail || '').trim(),
    customer_phone: (customerPhone || '').trim(),
    items,
    subtotal,
    tax,
    total,
    pickup_date: pickupDate,
    pickup_time: pickupTime,
    special_requests: specialRequests?.trim() || null,
    status,
    payment_method: paidNow ? paymentMethod : 'pay_on_pickup',
    payment_status: paidNow ? 'paid' : 'pending',
    source,
  };

  const insert = async () => {
    const { data, error } = await supabase.from('orders').insert(row).select();
    if (error) throw error;
    if (!data || data.length === 0) throw new Error('The order was not saved — please try again.');
    return data[0];
  };

  if (!isOnline()) {
    enqueueInsert('orders', row, `Phone order ${row.order_number}`);
    return { ...row, _queued: true };
  }

  try {
    return await insert();
  } catch (error) {
    if (isNetworkError(error)) {
      enqueueInsert('orders', row, `Phone order ${row.order_number}`);
      return { ...row, _queued: true };
    }
    throw error;
  }
}

/**
 * The same confirmation email checkout sends, for an order that already
 * exists — a phone order just taken, or a resend from the admin dashboard.
 * Throws when there's no email on file or EmailJS isn't configured, so
 * callers can toast the reason instead of failing silently.
 */
export async function sendOrderConfirmationEmail(order) {
  const customerEmail = (order.customer_email || '').trim();
  if (!customerEmail) throw new Error('This order has no email on file.');

  const serviceId = import.meta.env.VITE_EMAILJS_SERVICE_ID;
  const templateId = import.meta.env.VITE_EMAILJS_TEMPLATE_ID;
  const publicKey = import.meta.env.VITE_EMAILJS_PUBLIC_KEY;
  if (!serviceId || !templateId || !publicKey) {
    throw new Error('Email is not configured for this site.');
  }

  return emailjs.send(
    serviceId,
    templateId,
    {
      to_name: order.customer_name,
      to_email: customerEmail,
      order_number: order.order_number,
      pickup_date: order.pickup_date,
      pickup_time: order.pickup_time,
      total: `$${Number(order.total).toFixed(2)}`,
      items_list: (order.items || [])
        .map((i) => `${i.quantity}x ${i.name} — $${(i.price * i.quantity).toFixed(2)}`)
        .join('\n'),
      payment_method:
        order.payment_status === 'paid'
          ? `Paid via ${order.payment_method}`
          : 'Pay on Pickup (Cash / Venmo / Zelle)',
      special_requests: order.special_requests || 'None',
      track_url: `${window.location.origin}/TrackOrder?orderNumber=${order.order_number}`,
      customer_name: order.customer_name,
      customer_email: customerEmail,
      customer_phone: order.customer_phone,
    },
    publicKey
  );
}
