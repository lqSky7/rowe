#!/usr/bin/env node
// Build-time only. No JS runtime, web view, network or SVG decoder enters either app.
const fs=require('node:fs'),path=require('node:path'),crypto=require('node:crypto');
const {chromium}=require('playwright-core');
const input=process.argv[2],out=process.argv[3],only=(process.env.ONLY||'').split(',').filter(Boolean);
const spec=require('./sources.json'), PDF=path.join(out,'frames'),hash=x=>crypto.createHash('sha256').update(x).digest('hex');
if(!input||!out) throw Error('usage: CHROME_PATH=/path/to/chrome node export.cjs DIST OUTPUT_BUNDLE');
const bytes=fs.readFileSync(path.join(input,'iconse.js'));if(crypto.createHash('sha1').update('blob '+bytes.length+'\0').update(bytes).digest('hex')!==spec.blobIDs['iconse.js'])throw Error('Unexpected upstream');
fs.mkdirSync(PDF,{recursive:true}); const prevPath=path.join(out,'catalog.json'), prev=fs.existsSync(prevPath)?JSON.parse(fs.readFileSync(prevPath,'utf8')).glyphs:{};
const metadata={},FPS=60,D=1400;
async function run(){
 const browser=await chromium.launch({executablePath:process.env.CHROME_PATH,headless:true,args:['--disable-dev-shm-usage','--no-sandbox','--disable-gpu','--disable-setuid-sandbox','--disable-web-security','--font-render-hinting=none']});
 const page=await browser.newPage({viewport:{width:120,height:40},deviceScaleFactor:1});await page.emulateMedia({media:'print',reducedMotion:'no-preference'});
 await page.setContent('<style>@page{size:120px 40px;margin:0}*{box-sizing:border-box}html,body{margin:0;padding:0; -webkit-print-color-adjust:exact;print-color-adjust:exact}.sheet{display:flex;width:120px;height:40px;break-after:page;overflow:hidden}.sheet:last-child{break-after:auto}.plate{position:relative;flex:none;width:40px;height:40px;overflow:hidden}.plate>svg{position:absolute;left:8px;top:8px}</style>');
 await page.addScriptTag({content:bytes.toString('utf8')});if(await page.evaluate(()=>iconSe.names.length)!==1170)throw Error('missing names');
 for(const [i,name] of spec.sourceNames.entries()){
  if(only.length&&!only.includes(name))continue;
  if(process.env.RESUME==='1' && prev[name] && prev[name][3]===(spec.motion.includes(name)?85:1) && prev[name].slice(0,3).every(n=>fs.existsSync(path.join(PDF,n+'.pdf')))){metadata[name]=prev[name];continue}
  const moving=spec.motion.includes(name),record={}; const seen=new Map();
  for(const size of [24,16,40]) {
   const fingerprint=await page.evaluate(({name,size,moving})=>{
    const inst=iconSe.create(name,{size}),snap=[];
    // Canonicalize only local IDs and outer point size (not geometry).
    const normalized=svg=>{const c=svg.cloneNode(true);c.setAttribute('width','24');c.setAttribute('height','24');let s=c.outerHTML;const ids=[...c.querySelectorAll('[id]')].map(x=>x.id).sort((a,b)=>b.length-a.length);ids.forEach((id,k)=>s=s.split('id="'+id+'"').join('id="id'+k+'"').split('url(#'+id+')').join('url(#id'+k+')'));return s};
    for(const t of (moving?[0,250,500,750,1000,1250,1400]:[0])){inst.seek(t);snap.push(normalized(inst.svg))}
    return snap.join('\0')
   },{name,size,moving});
   const key=hash(fingerprint); if(seen.has(key)){record[size]=seen.get(key);continue}
   const base=name+(size===24?'':'-'+size), dest=path.join(PDF,base+'.pdf');
   const n=await page.evaluate(({name,size,moving,FPS,D})=>{
    document.querySelectorAll('.sheet').forEach(e=>e.remove());const inst=iconSe.create(name,{size}),samples=moving?Math.round(D*FPS/1000)+1:1;
    const fragment=document.createDocumentFragment();
    for(let frame=0;frame<samples;frame++){
     inst.seek(frame*1000/FPS);const root=document.createElement('div');root.className='sheet';
     // Three independent plates: black ink/black surface, white ink/black surface,
     // black ink/white surface. Together they preserve sRGB ink mixtures, full-colour
     // accents, opacity, masks, dashes, negative space and adaptive host tints.
     for(let j=0;j<3;j++){
      const box=document.createElement('div');box.className='plate';
      const fg=j===1?'#fff':'#000',bg=j===2?'#fff':'#000';box.style.backgroundColor=bg;box.style.setProperty('--iconse-surface',bg);
      // Identical local SVG URLs must not resolve into another frame/plate in this print document.
      const c=inst.svg.cloneNode(true);let markup=c.outerHTML;
      for(const el of c.querySelectorAll('[id]')){const id=el.id,uid='f'+frame+'p'+j+'_'+id;markup=markup.split('id="'+id+'"').join('id="'+uid+'"').split('url(#'+id+')').join('url(#'+uid+')')}
      box.innerHTML=markup;const svg=box.firstElementChild;svg.setAttribute('width','24');svg.setAttribute('height','24');svg.style.color=fg;svg.style.overflow='visible';root.append(box);
     }fragment.append(root)
    }document.body.append(fragment);return samples
   },{name,size,moving,FPS,D});
   const pdf=await page.pdf({preferCSSPageSize:true,printBackground:true,scale:1,tagged:false,outline:false,omitBackground:false});
   fs.writeFileSync(dest,pdf);record[size]=base;seen.set(key,base);
   if(!n||pdf.length<400)throw Error('empty render '+name)
  } metadata[name]=[record[16],record[24],record[40],moving?85:1];
  if((i+1)%15===0)console.log((i+1)+'/'+spec.sourceNames.length)
 }
 await browser.close();
 if(!only.length){
  fs.writeFileSync(path.join(out,'catalog.json'),JSON.stringify({version:1,fps:FPS,duration:D,aliases:spec.aliases,glyphs:metadata}));
  fs.writeFileSync(path.join(out,'provenance.json'),JSON.stringify({upstream:spec.upstream,mainCommit:spec.mainCommit,galleryCommit:spec.galleryCommit,distTree:spec.distTree,blobIDs:spec.blobIDs,reviewedPublishedAliases:spec.reviewedPublishedAliases,artwork:spec.artwork,animation:spec.animation}));
 }
}run().catch(e=>{console.error(e);process.exit(1)});
