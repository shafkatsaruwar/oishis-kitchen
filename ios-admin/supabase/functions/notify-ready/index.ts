import { serve } from "https://deno.land/std@0.168.0/http/server.ts";

serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", {
      headers: {
        "Access-Control-Allow-Origin": "*",
        "Access-Control-Allow-Headers": "authorization, content-type",
      },
    });
  }

  try {
    const { customerName, customerEmail, orderNumber, pickupDate, pickupTime, items, total } =
      await req.json();

    if (!customerEmail) {
      return new Response(JSON.stringify({ error: "No customer email" }), { status: 400 });
    }

    const itemsHtml = (items ?? [])
      .map(
        (item: { name: string; quantity?: number; price?: number }) =>
          `<tr>
            <td style="padding:8px 0;border-bottom:1px solid #f0ebe3;color:#3d2b1f;font-size:14px;">${item.name}</td>
            <td style="padding:8px 0;border-bottom:1px solid #f0ebe3;color:#3d2b1f;font-size:14px;text-align:center;">×${item.quantity ?? 1}</td>
            <td style="padding:8px 0;border-bottom:1px solid #f0ebe3;color:#3d2b1f;font-size:14px;text-align:right;">$${((item.price ?? 0) * (item.quantity ?? 1)).toFixed(2)}</td>
          </tr>`
      )
      .join("");

    const pickupInfo = [pickupDate, pickupTime].filter(Boolean).join(" at ");

    const html = `
<!DOCTYPE html>
<html>
<head><meta charset="UTF-8"><meta name="viewport" content="width=device-width,initial-scale=1"></head>
<body style="margin:0;padding:0;background:#faf8f5;font-family:Georgia,serif;">
  <table width="100%" cellpadding="0" cellspacing="0" style="background:#faf8f5;padding:40px 20px;">
    <tr><td align="center">
      <table width="100%" cellpadding="0" cellspacing="0" style="max-width:540px;">

        <!-- Header -->
        <tr><td style="background:#1a1208;padding:32px 40px;text-align:center;border-radius:4px 4px 0 0;">
          <p style="margin:0;color:#c9973a;font-size:12px;letter-spacing:3px;text-transform:uppercase;font-family:Arial,sans-serif;">Oishi's Kitchen Catering</p>
          <h1 style="margin:12px 0 0;color:#fff;font-size:28px;font-weight:normal;">Your order is ready! 🎉</h1>
        </td></tr>

        <!-- Body -->
        <tr><td style="background:#fff;padding:36px 40px;">
          <p style="margin:0 0 20px;color:#3d2b1f;font-size:16px;line-height:1.6;">
            Hi <strong>${customerName}</strong>,
          </p>
          <p style="margin:0 0 28px;color:#3d2b1f;font-size:16px;line-height:1.6;">
            Your order <strong>#${orderNumber}</strong> is freshly prepared and ready for pickup. Come on over!
          </p>

          ${pickupInfo ? `
          <!-- Pickup box -->
          <table width="100%" cellpadding="0" cellspacing="0" style="background:#faf8f5;border:1px solid #e8dfd0;border-radius:4px;margin-bottom:28px;">
            <tr><td style="padding:20px 24px;">
              <p style="margin:0;color:#6b4f2e;font-size:12px;letter-spacing:2px;text-transform:uppercase;font-family:Arial,sans-serif;">Pickup</p>
              <p style="margin:6px 0 0;color:#1a1208;font-size:18px;font-weight:bold;">${pickupInfo}</p>
            </td></tr>
          </table>` : ""}

          <!-- Items -->
          <p style="margin:0 0 12px;color:#6b4f2e;font-size:12px;letter-spacing:2px;text-transform:uppercase;font-family:Arial,sans-serif;">Your order</p>
          <table width="100%" cellpadding="0" cellspacing="0">
            ${itemsHtml}
            <tr>
              <td colspan="2" style="padding:12px 0 0;color:#1a1208;font-size:15px;font-weight:bold;">Total</td>
              <td style="padding:12px 0 0;color:#c9973a;font-size:18px;font-weight:bold;text-align:right;">$${Number(total).toFixed(2)}</td>
            </tr>
          </table>

          <hr style="border:none;border-top:1px solid #f0ebe3;margin:28px 0;">

          <p style="margin:0;color:#8a7060;font-size:14px;line-height:1.6;">
            Questions? Call or text us at <a href="tel:+17815794965" style="color:#c9973a;">(781) 579-4965</a> or reach us on <a href="https://wa.me/17815794965" style="color:#c9973a;">WhatsApp</a>.
          </p>
        </td></tr>

        <!-- Footer -->
        <tr><td style="background:#f0ebe3;padding:20px 40px;text-align:center;border-radius:0 0 4px 4px;">
          <p style="margin:0;color:#8a7060;font-size:12px;font-family:Arial,sans-serif;">
            Oishi's Kitchen Catering · (781) 579-4965
          </p>
        </td></tr>

      </table>
    </td></tr>
  </table>
</body>
</html>`;

    const resendRes = await fetch("https://api.resend.com/emails", {
      method: "POST",
      headers: {
        Authorization: `Bearer ${Deno.env.get("RESEND_API_KEY")}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify({
        from: "Oishi's Kitchen <orders@oishiskitchen.com>",
        to: customerEmail,
        subject: `Your order #${orderNumber} is ready for pickup! 🎉`,
        html,
      }),
    });

    if (!resendRes.ok) {
      const err = await resendRes.text();
      return new Response(JSON.stringify({ error: err }), { status: 500 });
    }

    return new Response(JSON.stringify({ sent: true }), {
      status: 200,
      headers: { "Content-Type": "application/json" },
    });
  } catch (e) {
    return new Response(JSON.stringify({ error: String(e) }), { status: 500 });
  }
});
