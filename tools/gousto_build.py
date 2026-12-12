"""Build gousto.json: per-100g nutrition and portion size for every Gousto recipe.
Gousto's API can't be read from a web page (no CORS), so the app uses this snapshot.
Re-run to refresh; it reuses the previous file and only fetches recipes it hasn't seen."""
import json, os, sys, time, urllib.request, urllib.error
from concurrent.futures import ThreadPoolExecutor

API = 'https://production-api.gousto.co.uk/cmsreadbroker/v1'
OUT = sys.argv[1] if len(sys.argv) > 1 else 'gousto.json'
UA = {'User-Agent': 'meg-training-app/1.0 (personal nutrition tracker)'}

def get(url, tries=4):
    for i in range(tries):
        try:
            with urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=30) as r:
                return json.load(r)
        except urllib.error.HTTPError as e:
            if e.code in (400, 403, 404, 410): return None
            time.sleep(2 * (i + 1))
        except Exception:
            time.sleep(2 * (i + 1))
    return None

old = {}
if os.path.exists(OUT):
    for row in json.load(open(OUT)):
        old[row[7]] = row

first = get(f'{API}/recipes?limit=50&offset=0')
count = first['data']['count']
def page(off):
    d = first if off == 0 else get(f'{API}/recipes?limit=50&offset={off}')
    return [e['url'].strip('/') for e in (d['data']['entries'] if d else []) if e.get('url')]
with ThreadPoolExecutor(12) as ex:
    slugs = [s.split('/')[-1] for p in ex.map(page, range(0, count, 50)) for s in p]
print('recipes listed:', len(slugs), flush=True)

def one(slug):
    if slug in old: return old[slug]
    d = get(f'{API}/recipe/{slug}')
    try:
        e = d['data']['entry']; n = e['nutritional_information']
        h, p = n['per_hundred_grams'], n['per_portion']
        g = round(p['net_weight_mg'] / 1000)
        kcal = h['energy_kcal']
        if not kcal or not g: return None
        mg = lambda k: round(h.get(k, 0) / 1000, 1)
        return [e['title'].strip(), kcal, mg('protein_mg'), mg('carbs_mg'), mg('fat_mg'), mg('fibre_mg'), g, slug]
    except Exception:
        return None

rows, done = [], 0
with ThreadPoolExecutor(16) as ex:
    for r in ex.map(one, slugs):
        done += 1
        if r: rows.append(r)
        if done % 250 == 0: print(done, len(rows), flush=True)
# one row per title (keep the most recent listing first)
seen, out = set(), []
for r in rows:
    k = r[0].lower()
    if k in seen: continue
    seen.add(k); out.append(r)
json.dump(out, open(OUT, 'w'), separators=(',', ':'), ensure_ascii=False)
print('saved', len(out), flush=True)
