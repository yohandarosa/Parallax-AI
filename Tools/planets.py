"""Rebuild the bundled snapshot with Python 3. Pass the original TAP CSV as argv[1]."""
import collections, csv, hashlib, json, math, re, struct, sys, urllib.request
from pathlib import Path

root = Path(__file__).resolve().parents[1]
columns = ('pl_name,hostname,gaia_dr3_id,pl_orbper,pl_orbperlim,pl_orbsmax,pl_orbsmaxlim,'
           'pl_rade,pl_radelim,pl_insol,pl_insollim,st_teff,st_tefflim,st_lum,st_lumlim,'
           'pl_orbeccen,pl_orbeccenlim,tran_flag,cb_flag,pl_controv_flag,disc_year,'
           'discoverymethod,st_logg,st_logglim,pl_rade_reflink')
url = ('https://exoplanetarchive.ipac.caltech.edu/TAP/sync?query=select+' + columns +
       '+from+pscomppars+where+gaia_dr3_id+is+not+null&format=csv')
source = Path(sys.argv[1]) if len(sys.argv)>1 else root/'.build/inputs/NASA-PS-20261220.txt'
if len(sys.argv)==1 and not source.exists():
    source.parent.mkdir(parents=True,exist_ok=True)
    urllib.request.urlretrieve(url,source)

def sha(b):
    return hashlib.sha256(b).hexdigest()

def eccentricity(row):
    # A reported zero is meaningful. Never promote upper limits to point estimates.
    if not row['pl_orbeccen'] or row['pl_orbeccenlim']!='0':
        return None
    e=float(row['pl_orbeccen'])
    if not 0 <= e < 1:
        raise ValueError((row['pl_name'],e))
    return e

def quantity(row,field):
    # Reject one-sided constraints. Flux rounded to zero is unusable.
    if not row[field] or row[field+'lim']!='0':
        return None
    x=float(row[field])
    if not math.isfinite(x):
        raise ValueError(field)
    if field=='st_lum' or x>0:
        return x
    return None

keys = {i:j for j,(i,) in enumerate(struct.iter_unpack('<Q32x',(root/'Data/GCNS.bin').read_bytes()))}
assert len(keys)==331312
groups=collections.defaultdict(list)
names=set()
with source.open(encoding='utf-8-sig',newline='') as f:
    rows=csv.DictReader(f,strict=True)
    if rows.fieldnames!=columns.split(','):
        raise ValueError('Unexpected NASA table')
    for row in rows:
        m=re.fullmatch(r'Gaia DR3 ([0-9]+)',row['gaia_dr3_id'])
        if not m or None in row or not row['hostname'] or row['pl_name'] in names:
            raise ValueError(row)
        names.add(row['pl_name'])
        key=int(m[1])
        if key in keys:
            groups[key].append(row)
hosts=[]
skipped=collections.Counter()
for key in sorted(groups,key=keys.get):
    rows=groups[key]
    if len(set(r['hostname'] for r in rows))!=1:
        skipped['ambiguous']+=len(rows)
        continue
    members=[]
    for r in rows:
        if r['pl_controv_flag']!='0' or r['cb_flag']!='0':
            skipped['contested' if r['pl_controv_flag']!='0' else 'circumbinary']+=1
            continue
        radius=quantity(r,'pl_rade')
        reference=r['pl_rade_reflink'] or ''
        # Only display published radii. Do not assign radii using the mass-radius relation.
        if not reference or 'CALCULATED' in reference.upper():
            radius=None
        members.append(dict(name=r['pl_name'],period=quantity(r,'pl_orbper'),
                            axis=quantity(r,'pl_orbsmax'),radius=radius,flux=quantity(r,'pl_insol'),
                            year=int(r['disc_year']),method=r['discoverymethod'],eccentricity=eccentricity(r)))
    if not members:
        continue
    members.sort(key=lambda p:(p['axis'] or math.inf,p['name']))
    # Avoid merging different stellar parameters into a single habitable-zone estimate.
    parameters=set((quantity(r,'st_teff'),quantity(r,'st_lum'),quantity(r,'st_logg')) for r in rows)
    temp,lum,gravity=next(iter(parameters)) if len(parameters)==1 else (None,None,None)
    hosts.append(dict(id=str(key),host=rows[0]['hostname'],teff=temp,logL=lum,logG=gravity,planets=members))
n=sum(len(h['planets']) for h in hosts)
print(len(names),'rows,',len(groups),'matches by host.',skipped,len(hosts),'unique sources,',n,'planets')
orbits=[p for h in hosts for p in h['planets'] if p['axis'] and p['period']]
counts=collections.Counter('unknown' if p['eccentricity'] is None else 'circle' if p['eccentricity']==0 else 'ellipse' for p in orbits)
print('Orbits',len(orbits),counts)
if counts != dict(ellipse=1009,circle=196,unknown=208):
    raise ValueError('Check orbital data against the pinned NASA snapshot.')
if len(hosts)!=1070 or n!=1571:
    raise ValueError('Snapshot changed. Review counts, provenance, SHA and tests before release.')
out=(json.dumps(hosts,ensure_ascii=False,allow_nan=False,separators=(',',':'))+'\n').encode()
print('Source',sha(source.read_bytes()),'export',sha(out))
(root/'Data/Planets.json').write_bytes(out)
