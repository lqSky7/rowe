#!/usr/bin/env python3
"""Independent structural + Quartz-page coverage oracle, runnable on Linux/Apple."""
import argparse, hashlib, json, pathlib, struct, zlib
import fitz
import numpy as np
root=pathlib.Path(__file__).resolve().parents[2];B=root/'RoweApp/RoweShared/Icons/Assets/RoweIconSe.bundle'
def pix(page,zoom=2):
 pm=page.get_pixmap(matrix=fitz.Matrix(zoom,zoom),alpha=False)
 rgb=np.frombuffer(pm.samples,dtype=np.uint8).reshape(pm.height,pm.width,3).astype('int16')
 black,white,surface=np.split(rgb,3,axis=1)
 w=np.rint(np.mean(white-black,axis=2)).clip(0,255);s=np.rint(np.mean(surface-black,axis=2)).clip(0,255)
 return black, np.minimum(w,255-s),255-s
def main():
 spec=json.loads((root/'tools/iconse/sources.json').read_text());m=json.loads((B/'catalog.json').read_text())
 sha='643df3e261c9f2b2b4cc2b9aa6581da0c3d9191f';lic=(B/'THIRD-PARTY.txt').read_bytes()
 assert hashlib.sha1(b'blob '+str(len(lic)).encode()+b'\0'+lic).hexdigest()==sha
 ming=(B/'MingCute-LICENSE.txt').read_bytes();assert hashlib.sha1(b'blob '+str(len(ming)).encode()+b'\0'+ming).hexdigest()=='d645695673349e3947e8e5ae42332d0ac3164cd7'
 assert (B/'MingCute-NOTICE.txt').is_file()
 assert m['aliases']==spec['aliases'] and set(m['glyphs'])==set(spec['sourceNames'])
 assert not (set(spec['aliases'])&set(spec['unmapped']))
 approved=spec['reviewedPublishedAliases']
 provenance=json.loads((B/'provenance.json').read_text())
 assert provenance['artwork']==spec['artwork'] and provenance['reviewedPublishedAliases']==approved
 for name,a in spec['artwork'].items():
  if a['status']=='verified':assert a['sources'],name
  else:assert a['status']=='unverified' and not a['sources'] and name in approved.values(),name
 assert all(m['aliases'][root][0]==name for root,name in approved.items())
 for system_key,name in {'house':'home','pin':'pin','gearshape':'settings','lock':'lock','magnifyingglass':'search','lock.open':'lock-open', 'lock.slash':'lock-slash'}.items():
  assert m['aliases'][system_key]==[name,0],system_key
 unique={name for r in m['glyphs'].values() for name in r[:3]};moves={name for r in m['glyphs'].values() if r[-1]>1 for name in r[:3]}
 assert unique=={f.stem for f in (B/'rest').glob('*.pdf')}; assert moves=={f.stem for f in (B/'motion').glob('*.rpdf')}
 checks=0
 # Promoted controls keep their previously shipped resting vector unchanged.
 # Full endpoints are intentionally stricter than the general old-bundle gate.
 exact_ends={'list', 'paperclip', 'doc-plaintext'} | set("""arrow-up-to-line arrowtriangle-right code decrease-indent document increase-indent key line-diagonal link list-number minus minus-rectangle paintbrush plus-square-on-square rectangle square-stack-3d-up tablecells-badge-ellipsis text-aligncenter text-alignright text-justify x-squareroot""".split())
 assert exact_ends <= moves
 for name in sorted(unique):
  d=fitz.open(B/'rest'/(name+'.pdf'));assert len(d)==1 and d[0].rect==fitz.Rect(0,0,90,30)
  b,w,a=pix(d[0]);assert np.count_nonzero(a>100)>8,name;checks+=1
  if name not in moves:continue
  f=(B/'motion'/(name+'.rpdf')).read_bytes();assert f[:4]==b'RIS1';pdf=zlib.decompress(f[8:],-15);assert len(pdf)==struct.unpack('<I',f[4:8])[0]
  x=fitz.open(stream=pdf,filetype='pdf');assert len(x)==85
  endpoints=[pix(x[i]) for i in (0,14,33,49,68,84)]
  for at,img in enumerate(endpoints): assert img[2].max()>=96 or np.max(img[0])>=64,(name,at)
  assert np.max(np.abs(a-endpoints[0][2]))<=8,(name,'rest-file')
  assert np.mean(np.abs(a-endpoints[-1][2]))<1.2,(name,'reset')
  assert any((np.abs(a-p[2]).sum()+np.abs(b-p[0]).sum())>64 for p in endpoints[1:-1]),(name,'still')
  if name in exact_ends:
   # Explicitly activated controls: the original resting file is
   # unchanged; all ink/pigment/surface plates must return *exactly* to it.
   for zoom in (1,2,3,4):
    prior=pix(d[0],zoom)
    for frame in (0,84):
     assert all(np.array_equal(v,w) for v,w in zip(prior,pix(x[frame],zoom))),(name,zoom,frame,'endpoint')
  checks+=6
 for key,source in [('list.bullet','list'),('paperclip','paperclip'),('doc.plaintext','doc-plaintext')]:
  assert m['aliases'][key]==[source,0] and m['glyphs'][source][-1]==85,(key,'inspector/tab motion')
 assert m['aliases']['calendar.badge.checkmark'][0]=='calendar-check'
 assert m['aliases']['checklist'][0]=='checklist' and m['aliases']['arrow.triangle.2.circlepath'][0]=='cloud-sync'
 assert m['aliases']['arrow.down.to.line']==['arrow-up-to-line',180]
 assert 'lock.icloud' not in m['aliases']
 total=sum(f.stat().st_size for f in B.rglob('*') if f.is_file() and 'frames' not in f.parts)
 print(f'PASS: {len(m["aliases"])} semantic roots, {len(m["glyphs"])} genuine sources, {len(moves)} animated masters, {len(spec["unmapped"])} explicit legacy/system gaps, {checks} vector/animated checks; {total:,} bundle bytes')
if __name__=='__main__': main()
