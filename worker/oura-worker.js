// Cloudflare Worker: connects Meg's training app to the Oura API.
// Oura's API can't be called straight from a web page, and the OAuth client secret
// must stay private, so this small worker does the login and fetches daily steps.
//
// Settings needed in Cloudflare (Workers > this worker > Settings > Variables):
//   OURA_CLIENT_ID      (text)    from cloud.ouraring.com/oauth/applications
//   OURA_CLIENT_SECRET  (secret)  from the same page
//   APP_URL             (text)    https://hobbywitholi.github.io/meg-training/
// And a KV namespace bound as OURA_KV.

const AUTH = 'https://cloud.ouraring.com/oauth/authorize';
const TOKEN = 'https://api.ouraring.com/oauth/token';
const API = 'https://api.ouraring.com/v2/usercollection/daily_activity';
const okKey = k => typeof k === 'string' && /^[a-z0-9]{16,64}$/.test(k);
const okDate = d => /^\d{4}-\d{2}-\d{2}$/.test(d || '');

export default {
  async fetch(req, env) {
    const url = new URL(req.url);
    const app = env.APP_URL || 'https://hobbywitholi.github.io/meg-training/';
    const cors = {
      'Access-Control-Allow-Origin': new URL(app).origin,
      'Access-Control-Allow-Methods': 'GET, OPTIONS',
      'Access-Control-Allow-Headers': 'content-type',
    };
    const json = (o, status = 200) => new Response(JSON.stringify(o), { status, headers: { ...cors, 'content-type': 'application/json' } });
    const page = (title, msg) => new Response(
      `<!doctype html><meta name="viewport" content="width=device-width,initial-scale=1"><title>${title}</title>
       <body style="font:18px system-ui;margin:0;display:grid;place-items:center;min-height:100vh;background:#eef0eb;color:#121310;text-align:center;padding:24px">
       <div><h1 style="font-size:30px">${title}</h1><p>${msg}</p><p><a href="${app}" style="display:inline-block;background:#121310;color:#fff;padding:14px 22px;border-radius:999px;text-decoration:none">Back to the app</a></p></div>`,
      { headers: { 'content-type': 'text/html;charset=utf-8' } });
    const redirectUri = url.origin + '/callback';

    if (req.method === 'OPTIONS') return new Response(null, { headers: cors });

    if (url.pathname === '/login') {
      const key = url.searchParams.get('key');
      if (!okKey(key)) return page('Something went wrong', 'Go back to the app and tap Connect Oura again.');
      const q = new URLSearchParams({ response_type: 'code', client_id: env.OURA_CLIENT_ID, redirect_uri: redirectUri, scope: 'daily', state: key });
      return Response.redirect(`${AUTH}?${q}`, 302);
    }

    if (url.pathname === '/callback') {
      const code = url.searchParams.get('code'), key = url.searchParams.get('state');
      if (!code || !okKey(key)) return page('Not connected', 'Oura did not finish the sign-in. Go back and try again.');
      const r = await fetch(TOKEN, {
        method: 'POST',
        headers: { 'content-type': 'application/x-www-form-urlencoded' },
        body: new URLSearchParams({ grant_type: 'authorization_code', code, redirect_uri: redirectUri, client_id: env.OURA_CLIENT_ID, client_secret: env.OURA_CLIENT_SECRET }),
      });
      if (!r.ok) return page('Not connected', 'Oura refused the sign-in. Go back and try again.');
      const t = await r.json();
      await env.OURA_KV.put(key, JSON.stringify({ a: t.access_token, r: t.refresh_token, exp: Date.now() + (t.expires_in || 86400) * 1000 - 60000 }));
      return page('Oura connected', 'Your steps will now fill in by themselves.');
    }

    if (url.pathname === '/steps') {
      const key = url.searchParams.get('key'), start = url.searchParams.get('start'), end = url.searchParams.get('end');
      if (!okKey(key) || !okDate(start) || !okDate(end)) return json({ error: 'bad request' }, 400);
      const raw = await env.OURA_KV.get(key);
      if (!raw) return json({ error: 'not connected' }, 404);
      let t = JSON.parse(raw);
      if (Date.now() > t.exp) {
        const r = await fetch(TOKEN, {
          method: 'POST',
          headers: { 'content-type': 'application/x-www-form-urlencoded' },
          body: new URLSearchParams({ grant_type: 'refresh_token', refresh_token: t.r, client_id: env.OURA_CLIENT_ID, client_secret: env.OURA_CLIENT_SECRET }),
        });
        if (!r.ok) { await env.OURA_KV.delete(key); return json({ error: 'reconnect' }, 401); }
        const n = await r.json();
        t = { a: n.access_token, r: n.refresh_token || t.r, exp: Date.now() + (n.expires_in || 86400) * 1000 - 60000 };
        await env.OURA_KV.put(key, JSON.stringify(t));
      }
      const r = await fetch(`${API}?start_date=${start}&end_date=${end}`, { headers: { Authorization: `Bearer ${t.a}` } });
      if (r.status === 401) return json({ error: 'reconnect' }, 401);
      if (!r.ok) return json({ error: 'oura ' + r.status }, 502);
      const d = await r.json(), steps = {};
      for (const x of d.data || []) if (x.day) steps[x.day] = x.steps || 0;
      return json({ steps });
    }

    if (url.pathname === '/disconnect') {
      const key = url.searchParams.get('key');
      if (okKey(key)) await env.OURA_KV.delete(key);
      return json({ ok: true });
    }

    return page('Meg’s training · Oura link', 'Nothing to see here.');
  },
};
