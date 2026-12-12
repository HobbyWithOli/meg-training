// OGH Home Screen widget for the Scriptable app.
// Each OGH widget script draws one widget (see KIND below). You can still override it
// with the widget's Parameter: steps, calories, protein, fibre, workouts
// Tip: stack the calories, protein and fibre widgets on top of each other
// (drag one onto another) to swipe between them.
const BASE = '__BASE__';
const ID = '__ID__';
const KIND = '__KIND__'; // which widget this script draws
const TAP = `scriptable:///run/${encodeURIComponent(Script.name())}?tap=1`;
const APP = 'webapp://hobbywitholi.github.io/meg-training/'; // opens the Home Screen app, not Safari

// The app's colours
const C = {
  lime: new Color('#c8f43c'), mint: new Color('#bdefd8'), sky: new Color('#62b6ec'), pink: new Color('#f9cbe4'),
  white: new Color('#ffffff'), ink: new Color('#121310'), track: new Color('#121310', 0.14),
};
const F = { label: Font.semiboldSystemFont(13), big: Font.boldSystemFont(34), mid: Font.boldSystemFont(26), sub: Font.mediumSystemFont(12), btn: Font.semiboldSystemFont(13) };

async function data() {
  const cache = FileManager.local(), path = cache.joinPath(cache.documentsDirectory(), 'ogh-widget.json');
  try {
    const r = new Request(`${BASE}/widget?id=${ID}`); r.timeoutInterval = 12;
    const d = await r.loadJSON(); cache.writeString(path, JSON.stringify(d)); return d;
  } catch (e) {
    try { return JSON.parse(cache.readString(path)); } catch (e2) { return null; }
  }
}
const n = v => Math.round(Number(v || 0)).toLocaleString('en-GB');

function bar(pct, w, h, fill, track) {
  const c = new DrawContext(); c.size = new Size(w, h); c.opaque = false; c.respectScreenScale = true;
  const p1 = new Path(); p1.addRoundedRect(new Rect(0, 0, w, h), h / 2, h / 2); c.addPath(p1); c.setFillColor(track); c.fillPath();
  const fw = Math.max(h, Math.min(1, Math.max(0, pct)) * w), p2 = new Path(); p2.addRoundedRect(new Rect(0, 0, fw, h), h / 2, h / 2);
  c.addPath(p2); c.setFillColor(fill); c.fillPath();
  return c.getImage();
}
function text(stack, t, font, opacity) {
  const x = stack.addText(t); x.font = font; x.textColor = C.ink; if (opacity) x.textOpacity = opacity; x.lineLimit = 1; x.minimumScaleFactor = 0.5; return x;
}
function header(w, label, right) {
  const h = w.addStack(); h.centerAlignContent();
  text(h, label, F.label); h.addSpacer();
  if (right) text(h, right, Font.semiboldSystemFont(10), 0.55);
}
function progress(w, pct, fam, fill) {
  const width = fam === 'small' ? 126 : 290;
  const img = w.addImage(bar(pct, width, 8, fill || C.ink, C.track)); img.imageSize = new Size(width, 8);
}

function metricWidget(d, kind, fam) {
  const isToday = d && d.d === d.today;
  const M = {
    steps: { bg: C.lime, label: 'Steps', val: n(d.liveSteps != null ? d.liveSteps : (isToday ? d.steps : 0)), unit: '', goal: d.stepsGoal || 15000, sub: g => `of ${n(g)}`, url: APP },
    calories: { bg: C.white, label: 'Calories', val: n(isToday ? d.kcal : 0), unit: ' kcal', goal: d.kcalGoal || 1750, sub: (g, v) => v > g ? `${n(v - g)} over ${n(g)}` : `${n(g - v)} left of ${n(g)}`, url: TAP, fill: C.sky },
    protein: { bg: C.pink, label: 'Protein', val: n(isToday ? d.p : 0), unit: ' g', goal: d.pGoal || 130, sub: (g, v) => v >= g ? 'Target hit ✓' : `${n(g - v)} g to go of ${n(g)}`, url: TAP },
    fibre: { bg: C.mint, label: 'Fibre', val: n(isToday ? d.fib : 0), unit: ' g', goal: d.fibGoal || 30, sub: (g, v) => v >= g ? 'Target hit ✓' : `${n(g - v)} g to go of ${n(g)}`, url: TAP },
  }[kind];
  const raw = Number(String(M.val).replace(/,/g, '')) || 0;
  const w = new ListWidget(); w.backgroundColor = M.bg; if (M.url) w.url = M.url; w.setPadding(14, 14, 14, 14);
  header(w, M.label, fam === 'small' ? '' : 'OGH');
  w.addSpacer();
  const row = w.addStack(); row.bottomAlignContent();
  text(row, M.val, fam === 'small' ? F.mid : F.big);
  if (M.unit) text(row, M.unit, F.sub, 0.7);
  text(w, M.sub(M.goal, raw), F.sub, 0.7);
  w.addSpacer(8);
  progress(w, raw / M.goal, fam, M.fill);
  return w;
}

function workoutWidget(d, fam) {
  const isToday = d && d.d === d.today, done = isToday && d.wkToday, wk = d.wkWeek || 0, next = d.next || 'Push', key = (d.nextKey || next).toLowerCase();
  const w = new ListWidget(); w.backgroundColor = C.sky; w.setPadding(14, 14, 14, 14);
  w.url = done ? APP : TAP; // TAP asks OGH to start the workout, then opens it
  header(w, done ? 'Done today ✓' : 'Workout now', fam === 'small' ? '' : `${wk} of 3 this week`);
  w.addSpacer();
  text(w, done ? 'Nice work' : next, fam === 'small' ? F.mid : F.big);
  if (fam !== 'small') text(w, done ? `${wk} of 3 workouts this week` : `${d.nextSub || ''}`.trim() || 'About 45 minutes with warm-up', F.sub, 0.7);
  else text(w, `${wk} of 3 this week`, F.sub, 0.7);
  w.addSpacer(8);
  const b = w.addStack(); b.backgroundColor = C.ink; b.cornerRadius = 15; b.setPadding(7, 14, 7, 14); b.centerAlignContent();
  const t = b.addText(done ? 'Open OGH' : `Start ${next}`); t.font = F.btn; t.textColor = C.white;
  return w;
}

async function build() {
  const fam = config.widgetFamily || 'small';
  const kind = String(args.widgetParameter || KIND || 'steps').toLowerCase().trim().replace('fiber', 'fibre').replace('workout', 'workouts').replace('workoutss', 'workouts');
  const d = await data();
  if (!d || (!d.d && d.liveSteps == null)) {
    const w = new ListWidget(); w.backgroundColor = C.lime; w.url = APP;
    text(w, 'OGH', F.label); w.addSpacer(); text(w, 'Open OGH once to sync', F.sub); return w;
  }
  w0 = kind === 'workouts' ? workoutWidget(d, fam) : metricWidget(d, ['steps', 'calories', 'protein', 'fibre'].includes(kind) ? kind : 'steps', fam);
  w0.refreshAfterDate = new Date(Date.now() + 5 * 60 * 1000);
  return w0;
}

let w0;
if (!config.runsInWidget && args.queryParameters && args.queryParameters.tap) {
  // Tapped a widget: tell OGH what to open, then jump into the app.
  const kind = String(args.widgetParameter || KIND || '').toLowerCase().trim();
  let a = 'home';
  if (/calor|protein|fib/.test(kind)) a = 'food';
  if (/workout/.test(kind)) { const d = await data(); if (d && !(d.d === d.today && d.wkToday)) a = 'start-' + String(d.nextKey || 'push').toLowerCase(); }
  try { const r = new Request(`${BASE}/intent`); r.method = 'POST'; r.headers = { 'content-type': 'application/json' }; r.body = JSON.stringify({ id: ID, a }); r.timeoutInterval = 8; await r.loadJSON(); } catch (e) {}
  Safari.open(APP);
  Script.complete();
} else {
  const widget = await build();
  if (config.runsInWidget) Script.setWidget(widget); else await widget.presentSmall();
  Script.complete();
}
