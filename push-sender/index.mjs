// Sends an iPad push for each new real order. Runs once a minute on a schedule.
// Reads orders and device tokens through the Amplify data API as the admin
// push account, so orders stay locked to admins.
import http2 from 'node:http2';
import crypto from 'node:crypto';
import { SecretsManagerClient, GetSecretValueCommand } from '@aws-sdk/client-secrets-manager';
import { SSMClient, GetParameterCommand, PutParameterCommand } from '@aws-sdk/client-ssm';

const BACKEND = 'https://oishis-kitchen.backend.amplify.app';
const PUBLISHABLE_KEY = process.env.PUBLISHABLE_KEY;
const SECRET_ID = 'oishi/push-sender';
const CURSOR_PARAM = '/oishi/push/last_seen';
const region = 'us-east-2';

const sm = new SecretsManagerClient({ region });
const ssm = new SSMClient({ region });

async function loadSecret() {
  const r = await sm.send(new GetSecretValueCommand({ SecretId: SECRET_ID }));
  return JSON.parse(r.SecretString);
}

async function signIn(email, password) {
  const res = await fetch(`${BACKEND}/auth/sign-in/email`, {
    method: 'POST',
    headers: { 'content-type': 'application/json', apikey: PUBLISHABLE_KEY, Origin: 'oishiadmin://auth' },
    body: JSON.stringify({ email, password }),
  });
  if (!res.ok) throw new Error(`sign-in failed: HTTP ${res.status}`);
  // Keep only name=value of each cookie; drop Path/Expires/etc.
  const cookie = res.headers.getSetCookie().map((c) => c.split(';')[0]).join('; ');
  const tok = await fetch(`${BACKEND}/auth/token`, { headers: { cookie, apikey: PUBLISHABLE_KEY, Origin: 'oishiadmin://auth' } });
  if (!tok.ok) throw new Error(`token failed: HTTP ${tok.status}`);
  return (await tok.json()).token;
}

async function rest(path, jwt) {
  const res = await fetch(`${BACKEND}/rest/${path}`, {
    headers: { apikey: PUBLISHABLE_KEY, Authorization: `Bearer ${jwt}` },
  });
  if (!res.ok) throw new Error(`${path} failed: HTTP ${res.status}`);
  return res.json();
}

function apnsJWT(keyId, teamId, p8) {
  const b64 = (o) => Buffer.from(JSON.stringify(o)).toString('base64url');
  const head = b64({ alg: 'ES256', kid: keyId });
  const body = b64({ iss: teamId, iat: Math.floor(Date.now() / 1000) });
  const sig = crypto.sign('sha256', Buffer.from(`${head}.${body}`), {
    key: p8, dsaEncoding: 'ieee-p1363',
  }).toString('base64url');
  return `${head}.${body}.${sig}`;
}

function sendPush(host, token, jwt, bundleId, payload) {
  return new Promise((resolve) => {
    const client = http2.connect(`https://${host}`);
    client.on('error', () => resolve({ status: 0 }));
    const req = client.request({
      ':method': 'POST',
      ':path': `/3/device/${token}`,
      authorization: `bearer ${jwt}`,
      'apns-topic': bundleId,
      'apns-push-type': 'alert',
      'content-type': 'application/json',
    });
    let status = 0;
    req.on('response', (h) => { status = h[':status']; });
    req.on('data', () => {});
    req.on('end', () => { client.close(); resolve({ status }); });
    req.on('error', () => { client.close(); resolve({ status: 0 }); });
    req.end(JSON.stringify(payload));
  });
}

export const handler = async () => {
  const s = await loadSecret();
  const jwt = await signIn(s.email, s.password);

  // First run only records "now", so old orders don't trigger alerts.
  let cursor;
  try {
    cursor = (await ssm.send(new GetParameterCommand({ Name: CURSOR_PARAM }))).Parameter.Value;
  } catch {
    cursor = new Date().toISOString();
    await ssm.send(new PutParameterCommand({ Name: CURSOR_PARAM, Value: cursor, Type: 'String', Overwrite: true }));
    return { started: true };
  }

  const orders = await rest(
    `orders?select=order_number,customer_name,total,created_at&is_test=neq.true&created_at=gt.${encodeURIComponent(cursor)}&order=created_at.asc`,
    jwt,
  );
  if (orders.length === 0) return { sent: 0 };

  const devices = await rest('device_tokens?select=token,environment', jwt);
  const apnsKey = crypto.createPrivateKey(s.apns_p8);
  const auth = apnsJWT(s.apns_key_id, s.apns_team_id, apnsKey);

  let sent = 0;
  for (const o of orders) {
    const payload = {
      aps: {
        alert: {
          title: '🛍️ New Order!',
          body: `${o.customer_name || 'New customer'} placed an order for $${Number(o.total).toFixed(2)}`,
        },
        sound: 'default',
      },
      order_number: o.order_number,
    };
    for (const d of devices) {
      // A token belongs to one push service. Try the stored one first, then the other.
      const first = d.environment === 'production' ? 'api.push.apple.com' : 'api.sandbox.push.apple.com';
      const second = first === 'api.push.apple.com' ? 'api.sandbox.push.apple.com' : 'api.push.apple.com';
      let r = await sendPush(first, d.token, auth, s.bundle_id, payload);
      if (r.status !== 200) r = await sendPush(second, d.token, auth, s.bundle_id, payload);
      if (r.status === 200) sent++;
      if (r.status === 410 || r.status === 400) {
        // Token no longer valid: remove it so we stop trying.
        await fetch(`${BACKEND}/rest/device_tokens?token=eq.${d.token}`, {
          method: 'DELETE',
          headers: { apikey: PUBLISHABLE_KEY, Authorization: `Bearer ${jwt}` },
        });
      }
    }
  }

  const newest = orders[orders.length - 1].created_at;
  await ssm.send(new PutParameterCommand({ Name: CURSOR_PARAM, Value: newest, Type: 'String', Overwrite: true }));
  return { orders: orders.length, sent };
};
