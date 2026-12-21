"""Pack Gaia DR3 GSP-Phot radii in GCNS order. Optionally pass the TAP CSV."""
from pathlib import Path
import csv, hashlib, math, struct, sys, urllib.parse, urllib.request

root = Path(__file__).resolve().parents[1]
query = ('SELECT g.source_id, a.radius_gspphot, a.radius_flame FROM external.gaiaedr3_gcns_main_1 AS g '
         'LEFT OUTER JOIN gaiadr3.astrophysical_parameters AS a ON g.source_id=a.source_id')
src = Path(sys.argv[1]) if len(sys.argv)>1 else root/'.build/inputs/Radii.csv'
if not src.exists() and len(sys.argv)==1:
    src.parent.mkdir(parents=True,exist_ok=True)
    urllib.request.urlretrieve('https://gea.esac.esa.int/tap-server/tap/sync?REQUEST=doQuery&LANG=ADQL&FORMAT=csv&MAXREC=400000&QUERY='+urllib.parse.quote(query),src)
values = {}
with src.open(newline='') as f:
    rows=csv.DictReader(f,strict=True)
    assert rows.fieldnames==['source_id','radius_gspphot','radius_flame']
    for row in rows:
        key=int(row['source_id'])
        assert key not in values
        # The zero sentinel is exclusively for missing entries in the packed file.
        x=row['radius_gspphot']
        assert x=='' or (math.isfinite(float(x)) and float(x)>0)
        values[key]=float(x or 0)
ids=[i for (i,) in struct.iter_unpack('<Q32x',(root/'Data/GCNS.bin').read_bytes())]
assert len(ids)==len(values)==331312 and set(ids)==values.keys()
count=sum(r>0 for r in values.values())
assert count==125619
data=b''.join(struct.pack('<f',values[i]) for i in ids)
print(count, 'GSP-Phot radii',hashlib.sha256(data).hexdigest())
(root/'Data/Radii.bin').write_bytes(data)
