// Cloudflare Worker for the OGH app: Oura steps, scheduled iPhone reminders and Home Screen widget data.
// Oura's API can't be called straight from a web page, and the OAuth client secret
// must stay private, so this small worker does the login and fetches daily steps.
//
// Settings needed in Cloudflare (Workers > this worker > Settings > Variables):
//   OURA_CLIENT_ID      (text)    from cloud.ouraring.com/oauth/applications
//   OURA_CLIENT_SECRET  (secret)  from the same page
//   APP_URL             (text)    https://hobbywitholi.github.io/meg-training/
// And a KV namespace bound as OURA_KV, plus a Cron Trigger: */15 * * * *

const AUTH = 'https://cloud.ouraring.com/oauth/authorize';
const TOKEN = 'https://api.ouraring.com/oauth/token';
const API = 'https://api.ouraring.com/v2/usercollection/daily_activity';
const okKey = k => typeof k === 'string' && /^[a-z0-9]{16,64}$/.test(k);
const okDate = d => /^\d{4}-\d{2}-\d{2}$/.test(d || '');
function applyTick(st, t) {
  const hw = st.hw;
  if (hw && Array.isArray(hw.it) && okDate(hw.wk)) {
    let i = Math.round((Date.parse(t.d + 'T12:00:00Z') - Date.parse(hw.wk + 'T12:00:00Z')) / 86400000);
    if (i >= 7 && i < 14) { // a new week has started since the app last synced
      hw.wk = new Date(Date.parse(hw.wk + 'T12:00:00Z') + 7 * 86400000).toISOString().slice(0, 10);
      hw.it.forEach(x => { x.dn = [false, false, false, false, false, false, false]; x.sc = [true, true, true, true, true, true, true]; });
      i -= 7;
    }
    const h = hw.it.find(x => x.id === t.h);
    if (h && i >= 0 && i < 7 && Array.isArray(h.dn)) h.dn[i] = t.v;
  }
  if (st.hlD !== t.d && st.hlTomD === t.d && Array.isArray(st.hlTom)) { st.hl = st.hlTom; st.hlD = t.d; }
  if (st.hlD !== t.d || !Array.isArray(st.hl)) return;
  const h = st.hl.find(x => x.id === t.h);
  if (h) h.v = t.v;
}

export default {
  async fetch(req, env) {
    const url = new URL(req.url);
    const app = env.APP_URL || 'https://hobbywitholi.github.io/meg-training/';
    const cors = {
      'Access-Control-Allow-Origin': new URL(app).origin,
      'Access-Control-Allow-Methods': 'GET, POST, OPTIONS',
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
        headers: { 'content-type': 'application/x-www-form-urlencoded', 'User-Agent': 'OGH/1.0' },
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
      const r = await ouraSteps(env, key, start, end);
      return r.error ? json({ error: r.error }, r.status) : json({ steps: r.steps });
    }

    if (url.pathname === '/disconnect') {
      const key = url.searchParams.get('key');
      if (okKey(key)) await env.OURA_KV.delete(key);
      return json({ ok: true });
    }

    // ---------- reminders ----------
    if (url.pathname === '/vapid') return json({ key: (await vapid(env)).pub });
    if (url.pathname === '/subscribe' && req.method === 'POST') {
      const b = await req.json().catch(() => ({}));
      if (!okKey(b.id) || !b.sub || !b.sub.endpoint) return json({ error: 'bad request' }, 400);
      const old = JSON.parse((await env.OURA_KV.get('sub:' + b.id)) || '{}');
      await env.OURA_KV.put('sub:' + b.id, JSON.stringify({ ...old, sub: b.sub, prefs: b.prefs || old.prefs || {}, sent: old.sent || {} }));
      return json({ ok: true });
    }
    if (url.pathname === '/state' && req.method === 'POST') {
      const b = await req.json().catch(() => ({}));
      if (!okKey(b.id)) return json({ error: 'bad request' }, 400);
      const st = { ...(b.state || {}), at: Date.now() };
      // widget ticks the app hasn't picked up yet still count
      const tk = (await env.OURA_KV.get('tk:' + b.id, 'json')) || [];
      tk.forEach(t => applyTick(st, t));
      const old = (await env.OURA_KV.get('st:' + b.id, 'json')) || {};
      if (old.oDay) { st.oSteps = old.oSteps; st.oAt = old.oAt; st.oDay = old.oDay; }
      await env.OURA_KV.put('st:' + b.id, JSON.stringify(st));
      return json({ ok: true });
    }
    // Habits widget: tick or untick a habit
    if (url.pathname === '/tick' && req.method === 'POST') {
      const b = await req.json().catch(() => ({}));
      if (!okKey(b.id) || !/^[a-z0-9]{1,24}$/i.test(b.h || '') || !okDate(b.d)) return json({ error: 'bad request' }, 400);
      const t = { h: b.h, d: b.d, v: !!b.v, at: Date.now() };
      const tk = ((await env.OURA_KV.get('tk:' + b.id, 'json')) || []).filter(x => !(x.h === t.h && x.d === t.d)).concat(t).slice(-60);
      await env.OURA_KV.put('tk:' + b.id, JSON.stringify(tk), { expirationTtl: 7 * 86400 });
      const st = (await env.OURA_KV.get('st:' + b.id, 'json')) || {};
      applyTick(st, t);
      await env.OURA_KV.put('st:' + b.id, JSON.stringify(st));
      return json({ ok: true });
    }
    if (url.pathname === '/ticks') {
      const id = url.searchParams.get('id');
      if (!okKey(id)) return json({ error: 'bad request' }, 400);
      const tk = (await env.OURA_KV.get('tk:' + id, 'json')) || [];
      if (tk.length) await env.OURA_KV.delete('tk:' + id);
      return json({ t: tk });
    }
    if (url.pathname === '/intent') {
      if (req.method === 'POST') {
        const b = await req.json().catch(() => ({}));
        if (!okKey(b.id) || !/^(start-(push|pull|legs)|food|home)$/.test(b.a || '')) return json({ error: 'bad request' }, 400);
        await env.OURA_KV.put('in:' + b.id, JSON.stringify({ a: b.a, at: Date.now() }), { expirationTtl: 300 });
        return json({ ok: true });
      }
      const id = url.searchParams.get('id');
      if (!okKey(id)) return json({ error: 'bad request' }, 400);
      const v = await env.OURA_KV.get('in:' + id, 'json');
      if (v) await env.OURA_KV.delete('in:' + id);
      return json(v && Date.now() - v.at < 3 * 60 * 1000 ? v : {});
    }
    if (url.pathname === '/widget') {
      const id = url.searchParams.get('id');
      if (!okKey(id)) return json({ error: 'bad request' }, 400);
      const st = (await env.OURA_KV.get('st:' + id, 'json')) || {};
      const now = london();
      if (st.ouraKey && okKey(st.ouraKey)) {
        if (!st.oAt || Date.now() - st.oAt > 10 * 60 * 1000 || st.oDay !== now.date) {
          const tomorrow = new Date(Date.parse(now.date + 'T12:00:00Z') + 86400000).toISOString().slice(0, 10);
          const r = await ouraSteps(env, st.ouraKey, now.date, tomorrow);
          if (!r.error) { st.oSteps = r.steps[now.date] || 0; st.oAt = Date.now(); st.oDay = now.date; await env.OURA_KV.put('st:' + id, JSON.stringify(st)); }
        }
        if (st.oDay === now.date) st.liveSteps = Math.max(st.oSteps || 0, st.d === now.date ? (st.steps || 0) : 0);
      }
      st.today = now.date;
      return json(st);
    }
    if (url.pathname === '/prefs' && req.method === 'POST') {
      const b = await req.json().catch(() => ({}));
      if (!okKey(b.id)) return json({ error: 'bad request' }, 400);
      const raw = await env.OURA_KV.get('sub:' + b.id);
      if (!raw) return json({ error: 'not subscribed' }, 404);
      const r = JSON.parse(raw);
      r.prefs = b.prefs || {};
      await env.OURA_KV.put('sub:' + b.id, JSON.stringify(r));
      return json({ ok: true });
    }
    if (url.pathname === '/unsubscribe' && req.method === 'POST') {
      const b = await req.json().catch(() => ({}));
      if (okKey(b.id)) await env.OURA_KV.delete('sub:' + b.id);
      return json({ ok: true });
    }
    if (url.pathname === '/msg') {
      const id = url.searchParams.get('id');
      if (!okKey(id)) return json({ error: 'bad request' }, 400);
      const r = JSON.parse((await env.OURA_KV.get('sub:' + id)) || '{}');
      return json(r.msg || { title: "Meg's training", body: 'Time for a quick check-in.' });
    }
    if (url.pathname === '/test' && req.method === 'POST') {
      const b = await req.json().catch(() => ({}));
      if (!okKey(b.id)) return json({ error: 'bad request' }, 400);
      const raw = await env.OURA_KV.get('sub:' + b.id);
      if (!raw) return json({ error: 'not subscribed' }, 404);
      const r = JSON.parse(raw);
      r.msg = { title: 'Notifications are on', body: "This is how Meg's training reminders will look.", tag: 'test' };
      await env.OURA_KV.put('sub:' + b.id, JSON.stringify(r));
      const st = await sendPush(env, r.sub);
      return json({ ok: st < 300, status: st });
    }

    return page('Meg’s training · link', 'Nothing to see here.');
  },

  async scheduled(event, env, ctx) {
    ctx.waitUntil(runReminders(env));
  },
};


async function ouraSteps(env, key, start, end) {
  const raw = await env.OURA_KV.get(key);
  if (!raw) return { error: 'not connected', status: 404 };
  let t = JSON.parse(raw);
  if (Date.now() > t.exp) {
    const r = await fetch(TOKEN, {
      method: 'POST',
      headers: { 'content-type': 'application/x-www-form-urlencoded', 'User-Agent': 'OGH/1.0' },
      body: new URLSearchParams({ grant_type: 'refresh_token', refresh_token: t.r, client_id: env.OURA_CLIENT_ID, client_secret: env.OURA_CLIENT_SECRET }),
    });
    if (!r.ok) { await env.OURA_KV.delete(key); return { error: 'reconnect', status: 401 }; }
    const n = await r.json();
    t = { a: n.access_token, r: n.refresh_token || t.r, exp: Date.now() + (n.expires_in || 86400) * 1000 - 60000 };
    await env.OURA_KV.put(key, JSON.stringify(t));
  }
  const r = await fetch(`${API}?start_date=${start}&end_date=${end}`, { headers: { Authorization: `Bearer ${t.a}`, 'User-Agent': 'OGH/1.0' } });
  if (r.status === 401) return { error: 'reconnect', status: 401 };
  if (!r.ok) return { error: 'oura ' + r.status, status: 502 };
  const d = await r.json(), steps = {};
  for (const x of d.data || []) if (x.day) steps[x.day] = x.steps || 0;
  return { steps };
}

// ---------- reminder schedule ----------
const b64u = buf => btoa(String.fromCharCode(...new Uint8Array(buf))).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
const enc = o => b64u(new TextEncoder().encode(JSON.stringify(o)));

async function vapid(env) {
  let v = await env.OURA_KV.get('vapid', 'json');
  if (!v) {
    const k = await crypto.subtle.generateKey({ name: 'ECDSA', namedCurve: 'P-256' }, true, ['sign', 'verify']);
    v = { priv: await crypto.subtle.exportKey('jwk', k.privateKey), pub: b64u(await crypto.subtle.exportKey('raw', k.publicKey)) };
    await env.OURA_KV.put('vapid', JSON.stringify(v));
  }
  return v;
}

async function sendPush(env, sub) {
  const v = await vapid(env);
  const key = await crypto.subtle.importKey('jwk', v.priv, { name: 'ECDSA', namedCurve: 'P-256' }, false, ['sign']);
  const aud = new URL(sub.endpoint).origin;
  const unsigned = enc({ typ: 'JWT', alg: 'ES256' }) + '.' + enc({ aud, exp: Math.floor(Date.now() / 1000) + 12 * 3600, sub: 'mailto:hobbywitholimail@gmail.com' });
  const sig = await crypto.subtle.sign({ name: 'ECDSA', hash: 'SHA-256' }, key, new TextEncoder().encode(unsigned));
  const r = await fetch(sub.endpoint, { method: 'POST', headers: { TTL: '3600', Urgency: 'normal', Authorization: `vapid t=${unsigned}.${b64u(sig)}, k=${v.pub}` } });
  return r.status;
}

function london() {
  const parts = Object.fromEntries(new Intl.DateTimeFormat('en-GB', { timeZone: 'Europe/London', year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit', weekday: 'short', hourCycle: 'h23' }).formatToParts(new Date()).map(p => [p.type, p.value]));
  return { date: `${parts.year}-${parts.month}-${parts.day}`, mins: +parts.hour * 60 + +parts.minute, dow: ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'].indexOf(parts.weekday) };
}
const toMins = t => { const [h, m] = String(t || '').split(':').map(Number); return h * 60 + (m || 0); };

function dueMessages(r, state, now) {
  const p = r.prefs || {}, st = (state && state.d === now.date) ? state : {}, out = [];
  const at = (t) => { const m = toMins(t); return now.mins >= m && now.mins < m + 15; };
  const L = v => v >= 1000 ? (v / 1000).toFixed(2).replace(/\.?0+$/, '') + ' L' : v + ' ml';
  if (p.morning?.on && at(p.morning.t) && !st.gm) out.push(['morning', 'Good morning, Meg', 'Your weigh-in and morning routine are ready.']);
  if (p.water?.on) (p.water.t || []).forEach((t, i) => { if (at(t) && !((st.water || 0) >= (st.waterGoal || 2000))) out.push(['water' + i, 'Water check', `${L(st.water || 0)} of ${L(st.waterGoal || 2000)} so far today.`]); });
  if (p.workout?.on && at(p.workout.t) && (p.workout.days || []).includes(now.dow) && !st.wkToday && (st.wkWeek || 0) < 3) out.push(['workout', 'Workout time', st.next ? `${st.next} is up next. About 45 minutes, or Quick 20 if you're short on time.` : 'Time for a workout.']);
  if (p.evening?.on && at(p.evening.t) && !st.ge) out.push(['evening', 'Good evening, Meghan', 'Time to wind down with your evening routine.']);
  if (p.checkin?.on && now.dow === 6 && at(p.checkin.t) && !st.ck) out.push(['checkin', 'Saturday check-in', 'Pilates count and measurements. Two minutes.']);
  if (p.habits?.on && at(p.habits.t) && (st.habitsLeft || []).length) out.push(['habits', 'Daily habits', `Still to do today: ${st.habitsLeft.slice(0, 3).join(', ')}${st.habitsLeft.length > 3 ? '…' : ''}.`]);
  return out;
}

async function runReminders(env) {
  const now = london();
  let cursor;
  do {
    const list = await env.OURA_KV.list({ prefix: 'sub:', cursor });
    for (const k of list.keys) {
      const r = JSON.parse((await env.OURA_KV.get(k.name)) || '{}');
      if (!r.sub) continue;
      r.sent = r.sent || {};
      const sentToday = r.sent[now.date] || [];
      const state = await env.OURA_KV.get('st:' + k.name.slice(4), 'json');
      const due = dueMessages(r, state, now).filter(m => !sentToday.includes(m[0]));
      if (!due.length) continue;
      const [tag, title, body] = due[0];
      r.msg = { title, body, tag };
      r.sent = { [now.date]: sentToday.concat(due.map(m => m[0])) };
      await env.OURA_KV.put(k.name, JSON.stringify(r));
      const st = await sendPush(env, r.sub);
      if (st === 404 || st === 410) await env.OURA_KV.delete(k.name);
    }
    cursor = list.list_complete ? null : list.cursor;
  } while (cursor);
}
