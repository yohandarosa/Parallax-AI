"""Pack the GAVO GCNS supplement in the exact order of the app catalogue."""
from pathlib import Path
import math, struct, csv, sys, hashlib, urllib.parse, urllib.request
out=Path(__file__).resolve().parents[1]/'Data'
keys='source_id,dist_16,dist_84,pmra,pmdec,parallax,parallax_error,ra,dec'
if len(sys.argv)>1:
    path=Path(sys.argv[1])
else:
    path=Path('astrometry.csv')
    urllib.request.urlretrieve('https://dc.g-vo.org/tap/sync?REQUEST=doQuery&LANG=ADQL&FORMAT=csv&MAXREC=400000&QUERY='+urllib.parse.quote('SELECT '+keys+' FROM gcns.main'),path)
rows={}
with path.open(newline='') as f:
    reader=csv.reader(f)
    assert next(reader)==keys.split(',')
    for row in reader:
        assert len(row)==9 and int(row[0]) not in rows
        rows[int(row[0])]=tuple(float(x or 'nan') for x in row[1:])
assert len(rows)==331312
data=bytearray()
nulls=[0]*8
for sid,x,y,z,kpc in struct.iter_unpack('<Q4f16x',(out/'GCNS.bin').read_bytes()):
    r=rows.pop(sid)
    assert r[0]-1e-7 <= kpc <= r[1]+1e-7
    assert 0<=r[6]<360 and -90<=r[7]<=90
    for j,value in enumerate(r): nulls[j]+=int(not math.isfinite(value))
    data.extend(struct.pack('<8f',*r))
assert not rows
print('nulls',nulls,'sha256',hashlib.sha256(data).hexdigest())
(out/'Astrometry.bin').write_bytes(data)
