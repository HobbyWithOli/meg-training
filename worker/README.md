# Cloudflare Worker: Oura steps, iPhone reminders and widget data

Oura's API can't be called directly from a web page, so this tiny worker signs Meg in
to Oura and hands daily steps to the app. Free Cloudflare plan is plenty.

1. **Cloudflare:** Workers & Pages → Create → Worker. Name it `meg-oura`, deploy, then
   Edit code, paste `oura-worker.js`, Deploy. Note the URL, e.g.
   `https://meg-oura.<you>.workers.dev`.
2. **Storage:** Storage & Databases → KV → Create namespace `meg-oura`. In the worker:
   Settings → Bindings → Add → KV namespace, variable name `OURA_KV`.
3. **Oura app:** cloud.ouraring.com/oauth/applications → create an application.
   Redirect URI: `https://meg-oura.<you>.workers.dev/callback`. Scope: daily.
4. **Worker settings → Variables and secrets:**
   - `OURA_CLIENT_ID` (text)
   - `OURA_CLIENT_SECRET` (secret)
   - `APP_URL` = `https://hobbywitholi.github.io/meg-training/`
5. **Reminders:** worker Settings → Triggers → Cron Triggers → add `*/15 * * * *`.
   (Reminder keys are created automatically on first use.)
6. Put the worker URL into `OURA_WORKER` in `index.html`, then in the app:
   Progress → Oura ring → Connect.
