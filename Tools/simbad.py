"""Offline-only import. python Tools/simbad.py /path/to/Parquet (PyArrow 26)."""
import collections, hashlib, struct, sys, urllib.request
from pathlib import Path
import pyarrow as pa
import pyarrow.compute as pc
import pyarrow.parquet as pq

root = Path(__file__).resolve().parents[1]
folder = Path(sys.argv[1]) if len(sys.argv)>1 else root/'.build'/'simbad'
revision = '6dcc4f415bc96034a41125031f4460316570a91f'
manifest = {
    'ident': (73082603,'5de84fe944efd3ba58e58e5e89b66865e9f99989a74ae4e1ab1db23a2923d54e'),
    'basic': (22163492,'320f22bdd5cb30e28549be28236617e94d1d439e00e2bdfb6c2adb617a575eba'),
    'otypedef': (226,'ba070b26db020185a4980ae27efe27e8c482560d1fe03f275685d69d7e423e94'),
}
def table(name):
    file = folder / f'{name}-00000.parquet'
    if not file.exists() and len(sys.argv)==1:
        folder.mkdir(parents=True,exist_ok=True)
        url = f'https://huggingface.co/datasets/phanerozoic/SIMBAD/resolve/{revision}/data/{name}/{file.name}'
        urllib.request.urlretrieve(url,file)
    rows,sha = manifest[name]
    with file.open('rb') as f:
        if hashlib.file_digest(f,'sha256').hexdigest()!=sha:
            raise ValueError(f'Unexpected checksum for {name}')
    t = pq.ParquetFile(file)
    if t.metadata.num_rows!=rows: raise ValueError('Unexpected row count')
    return t

def clean(value):
    return ' '.join((value or '').split())

def build():
    raw = (root/'Data/GCNS.bin').read_bytes()
    ids = {i[0]:index for index,i in enumerate(struct.iter_unpack('<Q32x',raw))}
    assert len(ids)==331312
    matches, names = {},collections.defaultdict(set)
    ambiguous=set()
    # Do not use fuzzy matches, positions, DR2 identifiers or aliases of companions.
    for batch in table('ident').iter_batches(500000,columns=['id','oidref']):
        part=batch.filter(pc.match_substring_regex(batch.column(0),r'^(Gaia DR3 [0-9]+$|NAME )'))
        for label,oid in zip(part.column(0).to_pylist(),part.column(1).to_pylist()):
            if label.startswith('NAME '):
                if clean(label[5:]): names[oid].add(clean(label[5:]))
            else:
                sid=int(label[9:])
                if sid in ids and matches.setdefault(sid,oid)!=oid: ambiguous.add(sid)
    counts=collections.Counter(matches.values())
    links={oid:sid for sid,oid in matches.items() if sid not in ambiguous and counts[oid]==1}
    print('Exact identifiers',len(matches),'unambiguous',len(links),'conflicts',len(ambiguous),'shared objects',sum(n>1 for n in counts.values()),flush=True)
    types={clean(r['otype']):clean(r['description']) for r in table('otypedef').read().to_pylist()}
    rows={}
    targets=pa.array(list(links),type=pa.int64())
    for batch in table('basic').iter_batches(500000,columns=['oid','main_id','otype','sp_type','sp_bibcode']):
        sub=batch.filter(pc.is_in(batch.column(0),value_set=targets))
        for oid,main,kind,sp,ref in zip(*(c.to_pylist() for c in sub.columns)):
            sid=links[oid]
            assert sid not in rows
            # Prefer a NAME explicitly used as main identifier. Otherwise preserve
            # the component of a multiple star, then a spelled-out stellar name.
            choices=names.get(oid,set())
            main=clean(main)
            component=main.split()[-1]
            def preference(x):
                return (main=='NAME '+x, component in ('A','B','C') and x.endswith(' '+component),
                        x.lower().endswith(' star'),len(x),x)
            alias=max(choices,key=preference,default='')
            kind=clean(kind)
            rows[sid]=(alias,clean(main),kind,types.get(kind,''),clean(sp),clean(ref))
    assert len(rows)==len(links) and rows[5853498713190525696][0]=='Proxima Centauri'
    print('Populated columns', [sum(bool(row[j]) for row in rows.values()) for j in range(6)])
    print('Shared object IDs excluded', [sid for sid,oid in matches.items() if counts[oid]>1])
    print('Nearest', sorted(((ids[k],v) for k,v in rows.items()))[:8])
    print('Longest', [max((r[j] for r in rows.values()),key=len) for j in range(6)])
    print('Within 10/30 pc', [sum(ids[k]<limit for k in rows) for limit in [310,8703]])
    print('Aliases',[(ids[k],v[0]) for k,v in sorted(rows.items(),key=lambda x:ids[x[0]]) if v[0]][:30])
    # Sorted UInt64 Gaia key + UInt32 start/end offsets into the UTF8 text block.
    index=bytearray(struct.pack('<4sI',b'SIM1',len(rows)))
    body=bytearray()
    for sid,values in sorted(rows.items()):
        offset=len(body)
        body.extend('\t'.join(values).encode('utf-8'))
        index.extend(struct.pack('<QII',sid,offset,len(body)))
    result=index+body
    path=root/'Data/SIMBAD.bin'
    path.write_bytes(result)
    print(len(result),'bytes',hashlib.sha256(result).hexdigest())
if __name__=='__main__': build()
