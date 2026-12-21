"""Project GAVO DR3 directions into each ESA/Hubble tangent plane. No depth estimate."""
import math, struct, csv, sys, urllib.parse, urllib.request
from pathlib import Path
out=Path(__file__).resolve().parents[1]/'Data'
# RA/Dec (deg), image width (arcmin), north (deg clockwise from up), search radius (deg)
frames=[(83.7905417,-5.4139778,30.03,0,.65),(275.1972500,-16.1556778,1.79,-177.6,.22),
        (258.4323333,-37.1034750,2.35,128.4,.22),(283.3967083,33.0289250,2.10,-11.7,.22)]
columns='source_id,ra,dec,phot_g_mean_mag,phot_bp_mean_mag,phot_rp_mean_mag'
seen=set()
for i,(ra,dec,w,rot,r) in enumerate(frames):
    limit=17 if i==0 else 21
    q=f"SELECT {columns} FROM gaia.dr3lite WHERE phot_g_mean_mag < {limit} AND 1=CONTAINS(POINT('ICRS',ra,dec),CIRCLE('ICRS',{ra:.7f},{dec:.7f},{r}))"
    path=Path('ParallaxField0.csv' if i==0 else f'ParallaxDeep{i}.csv')
    if len(sys.argv)>1: path=Path(sys.argv[1])/path
    else: urllib.request.urlretrieve('https://dc.g-vo.org/tap/sync?REQUEST=doQuery&LANG=ADQL&FORMAT=csv&MAXREC=400000&QUERY='+urllib.parse.quote(q),path)
    data=bytearray()
    a,b,t=map(math.radians,(ra,dec,rot))
    width=2*math.tan(math.radians(w/120))
    with path.open(newline='') as f:
        reader=csv.reader(f)
        assert next(reader)==columns.split(',')
        for row in reader:
            sid=int(row[0])
            assert sid not in seen
            seen.add(sid)
            lon,lat=map(lambda x:math.radians(float(x)),row[1:3])
            z=math.sin(lat)*math.sin(b)+math.cos(lat)*math.cos(b)*math.cos(lon-a)
            assert z>=math.cos(math.radians(r))-1e-10
            east=math.cos(lat)*math.sin(lon-a)/z
            north=(math.sin(lat)*math.cos(b)-math.cos(lat)*math.sin(b)*math.cos(lon-a))/z
            x=(-east*math.cos(t)+north*math.sin(t))/width
            y=(-east*math.sin(t)-north*math.cos(t))/width
            g,bp,rp=[float(v or 'nan') for v in row[3:]]
            assert g < limit
            data.extend(struct.pack('<ffffQ8x',x,y,g,bp-rp,sid))
    print(i,len(data)//32)
    assert len(data)//32==[2265,11630,21652,6806][i]
    (out/f'Field{i}.bin').write_bytes(data)
