"""Rebuild from the Gaia Collaboration GCNS via GAVO TAP. Standard library only."""
import csv, hashlib, math, struct, sys, urllib.parse, urllib.request
from pathlib import Path
fields = 'source_id,xcoord_50,ycoord_50,zcoord_50,dist_50,phot_g_mean_mag,phot_bp_mean_mag,phot_rp_mean_mag'
base = 'https://dc.g-vo.org/tap/sync?REQUEST=doQuery&LANG=ADQL&FORMAT=csv&MAXREC=400000&QUERY='
def read(n, expected):
    query = 'SELECT '+ ('TOP 10000 ' if n else '')+fields+' FROM gcns.main'+(' ORDER BY dist_50' if n else '')
    path = Path(sys.argv[n+1]) if len(sys.argv)>1 else Path(['all.csv','nearest.csv'][n])
    if len(sys.argv)==1:
        urllib.request.urlretrieve(base+urllib.parse.quote(query),path)
    print(query,hashlib.sha256(path.read_bytes()).hexdigest(),flush=True)
    with path.open(newline='') as f:
        reader = csv.reader(f)
        assert next(reader)==fields.split(',')
        rows = {}
        for r in reader:
            sid = int(r[0])
            assert len(r)==8 and sid>0 and sid not in rows
            rows[sid]=tuple(r[1:])
        assert len(rows)==expected
        return rows
all_rows=read(0,331312)
near=read(1,10000)
assert near.items() <= all_rows.items()
ordered=sorted(all_rows,key=lambda k:(float(all_rows[k][3]), k))
assert set(ordered[:10000])==set(near)
data=bytearray()
missing=[0]*3
maxerr=0
for sid in ordered:
    row=all_rows[sid]
    x,y,z,d=map(float,row[:4])
    err=abs(math.hypot(x,y,z)-1000*d)
    maxerr=max(err,maxerr)
    assert d>0 and err<0.001,(sid,err)
    phot=[]
    for i,s in enumerate(row[4:]):
        if not s: missing[i]+=1
        else: assert math.isfinite(float(s))
        phot.append(float(s or 'nan'))
    data.extend(struct.pack('<Q7f4x',sid,x,y,z,d,*phot))
out=Path(__file__).resolve().parents[1]/'Data'/'GCNS.bin'
print('missing G BP RP',missing,'max distance delta (pc)',maxerr,'sha256',hashlib.sha256(data).hexdigest())
out.write_bytes(data)
