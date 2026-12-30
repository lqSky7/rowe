#!/usr/bin/env python3
"""Package thumbnails separately; inflate one timeline only in response to an interaction."""
import hashlib, json, pathlib, re, shutil, struct, sys, zlib
import fitz
bundle=pathlib.Path(sys.argv[1]); manifest=json.loads((bundle/'catalog.json').read_text())
rawdir=bundle/'frames'; rest=bundle/'rest'; motion=bundle/'motion'
for p in [rest,motion]:p.mkdir(exist_ok=True)
# A build may prune an alias or optical master. Never retain previous unreferenced assets.
needed={n for r in manifest['glyphs'].values() for n in r[:3]}
for p in list(rest.glob('*.pdf'))+list(motion.glob('*.rpdf')):
 if p.stem not in needed:p.unlink()
total=0
for key,rec in manifest['glyphs'].items():
 for stem in set(rec[:3]):
  f=rawdir/(stem+'.pdf');d=fitz.open(f);assert len(d)==rec[3],(stem,len(d),rec[3])
  doc=fitz.open();doc.insert_pdf(d,from_page=0,to_page=0)
  data=doc.tobytes(garbage=4,deflate=True,no_new_id=True)
  (rest/(stem+'.pdf')).write_bytes(data)
  if len(d)>1:
   # Normalize Chrome's creation time without disturbing PDF xref offsets.
   source=re.sub(rb'D:[0-9]{14}',b'D:20000101000000',f.read_bytes())
   compressor=zlib.compressobj(level=9,wbits=-15);payload=compressor.compress(source)+compressor.flush()
   assert zlib.decompress(payload,-15)==source
   (motion/(stem+'.rpdf')).write_bytes(b'RIS1'+struct.pack('<I',len(source))+payload)
   total+=len(payload)
  else:(motion/(stem+'.rpdf')).unlink(missing_ok=True)
print(f'{len(needed)} rest masters, {len(list(motion.glob("*.rpdf")))} lazy motion files, {total:,} compressed motion bytes')
# This directory is external to the distributable. Pass --keep only for inspection.
if '--keep' not in sys.argv[2:]:
 shutil.rmtree(rawdir)
