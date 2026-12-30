#!/usr/bin/env node
// Independent browser evidence: pixels from the upstream factory, never from the PDFs.
const fs=require('node:fs'),path=require('node:path'),{chromium}=require('playwright-core');
(async()=>{
const src=process.argv[2],out=process.argv[3]; if(!out)throw Error('usage: CHROME_PATH=... node reference.cjs DIST OUT');
fs.mkdirSync(out,{recursive:true});const browser=await chromium.launch({executablePath:process.env.CHROME_PATH,args:['--no-sandbox','--disable-gpu','--disable-dev-shm-usage'],headless:true});
const scale=Number(process.env.ICONSE_REFERENCE_SCALE||'3');
if (![3,12].includes(scale)) throw Error('approved reference scales: 3x or 12x');
const page=await browser.newPage({viewport:{width:40,height:40},deviceScaleFactor:scale});
await page.setContent('<style>html,body{position:relative;padding:0;margin:0;width:40px;height:40px;overflow:hidden}svg{position:absolute;top:8px;left:8px}</style>');await page.addScriptTag({path:path.join(src,'iconse.js')});
let samples=0;const list=[];
const names=process.env.ICONSE_NAMES ? process.env.ICONSE_NAMES.split(',').filter(Boolean) : ['checklist','apple-calendar','square-and-pencil','cloud-sync','book-pages','pin-slash','folder','star-circle','share'];
for(const name of names){
 for(const frame of [0,17,43,72,84])for(const [ink,surface] of [['#172637','#f0f2ef'],['#e4ebfb','#1b1c24'],['#932e84','#e1cd9a']]){
  await page.evaluate(({name,frame,ink,surface})=>{document.body.replaceChildren();document.body.style.backgroundColor=surface;document.body.style.setProperty('--iconse-surface',surface);let i=iconSe.create(name,{size:24,color:ink});i.seek(frame*1000/60);document.body.append(i.svg)},{name,frame,ink,surface});
  const fn=[name,frame,ink.slice(1),surface.slice(1)].join('_')+'.png';await page.screenshot({path:path.join(out,fn),timeout:10000});list.push({name,frame,ink,surface,fn});samples++
 }
}await browser.close();fs.writeFileSync(path.join(out,'index.json'),JSON.stringify(list));console.log(samples+' browser reference frames');
})().catch(e=>{console.error(e);process.exit(1)});
