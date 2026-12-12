// OGH Home Screen widget for the Scriptable app.
// Long-press the widget > Edit Widget > Parameter to choose what it shows:
//   all (medium widget), workouts, calories, steps, habits
const BASE = '__BASE__';
const ID = '__ID__';
const APP = 'https://hobbywitholi.github.io/meg-training/';

const C = { bg: new Color('#121310'), card: new Color('#1d1f1a'), ink: new Color('#f1f2ec'), mut: new Color('#a3a69c'),
  lime: new Color('#c8f43c'), sky: new Color('#62b6ec'), pink: new Color('#f9a8d4'), mint: new Color('#bdefd8') };

async function data() {
  try { const r = new Request(`${BASE}/widget?id=${ID}`); r.timeoutInterval = 10; return await r.loadJSON(); }
  catch (e) { return null; }
}
const today = () => { const d = new Date(); return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`; };
const k = v => v >= 10000 ? (v / 1000).toFixed(1).replace(/\.0$/, '') + 'k' : Number(v || 0).toLocaleString();

function bar(pct, color, w, h) {
  const c = new DrawContext(); c.size = new Size(w, h); c.opaque = false; c.respectScreenScale = true;
  const bg = new Path(); bg.addRoundedRect(new Rect(0, 0, w, h), h / 2, h / 2); c.addPath(bg); c.setFillColor(C.card); c.fillPath();
  const fw = Math.max(h, Math.min(1, pct) * w), fg = new Path(); fg.addRoundedRect(new Rect(0, 0, fw, h), h / 2, h / 2);
  c.addPath(fg); c.setFillColor(color); c.fillPath();
  return c.getImage();
}
function metric(s, label, value, sub, pct, color, big) {
  const t = s.addText(label); t.font = Font.semiboldSystemFont(big ? 13 : 11); t.textColor = C.mut;
  s.addSpacer(big ? 4 : 2);
  const v = s.addText(value); v.font = Font.boldRoundedSystemFont(big ? 30 : 20); v.textColor = C.ink; v.minimumScaleFactor = 0.6; v.lineLimit = 1;
  if (sub) { const u = s.addText(sub); u.font = Font.systemFont(big ? 12 : 10); u.textColor = C.mut; u.lineLimit = 1; }
  s.addSpacer(big ? 8 : 5);
  const img = s.addImage(bar(pct, color, big ? 130 : 120, big ? 8 : 6)); img.imageSize = new Size(big ? 130 : 120, big ? 8 : 6);
}
const VIEWS = {
  workouts: d => ['Workouts', `${d.wkWeek || 0}/3`, d.wkToday ? 'Done today ✓' : `Next: ${d.next || 'Push'}`, (d.wkWeek || 0) / 3, C.sky],
  calories: d => ['Calories', k(d.kcal || 0), `of ${k(d.kcalGoal || 1750)} · ${d.p || 0}g protein`, (d.kcal || 0) / (d.kcalGoal || 1750), C.lime],
  steps: d => ['Steps', k(d.steps || 0), `of ${k(d.stepsGoal || 15000)}`, (d.steps || 0) / (d.stepsGoal || 15000), C.mint],
  habits: d => ['Habits', `${d.habitsDone || 0}/${d.habitsTotal || 0}`, (d.habitsLeft || []).length ? 'Next: ' + d.habitsLeft[0] : 'All done ✓', d.habitsTotal ? (d.habitsDone || 0) / d.habitsTotal : 0, C.pink],
};

async function build() {
  const d = await data(), w = new ListWidget(), fam = config.widgetFamily || 'medium';
  w.backgroundColor = C.bg; w.url = APP; w.setPadding(14, 14, 14, 14);
  w.refreshAfterDate = new Date(Date.now() + 15 * 60 * 1000);
  const param = String(args.widgetParameter || (fam === 'small' ? 'calories' : 'all')).toLowerCase().trim();
  const head = w.addStack(); head.centerAlignContent();
  const logo = head.addText('OGH'); logo.font = Font.heavyRoundedSystemFont(13); logo.textColor = C.lime;
  head.addSpacer();
  if (!d || !d.d) {
    w.addSpacer(); const t = w.addText('Open OGH once to sync'); t.font = Font.semiboldSystemFont(13); t.textColor = C.ink; w.addSpacer(); return w;
  }
  const stale = d.d !== today();
  const tm = head.addText(stale ? 'Open to update' : new Date(d.at || Date.now()).toLocaleTimeString('en-GB', { hour: '2-digit', minute: '2-digit' }));
  tm.font = Font.systemFont(10); tm.textColor = C.mut;
  w.addSpacer(8);
  if (stale) Object.assign(d, { kcal: 0, p: 0, steps: 0, water: 0, wkToday: false, habitsDone: 0 });
  if (param === 'all' && fam !== 'small') {
    const keys = ['workouts', 'calories', 'steps', 'habits'];
    for (let r = 0; r < 2; r++) {
      const row = w.addStack();
      for (let c = 0; c < 2; c++) {
        const cell = row.addStack(); cell.layoutVertically(); cell.size = new Size(140, 0);
        metric(cell, ...VIEWS[keys[r * 2 + c]](d), false);
        if (c === 0) row.addSpacer();
      }
      if (r === 0) w.addSpacer(10);
    }
  } else {
    const v = VIEWS[param] || VIEWS.calories;
    const s = w.addStack(); s.layoutVertically(); metric(s, ...v(d), true);
  }
  return w;
}

const widget = await build();
if (config.runsInWidget) Script.setWidget(widget); else await widget.presentMedium();
Script.complete();
