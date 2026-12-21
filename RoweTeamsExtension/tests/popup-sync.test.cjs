const {test} = require('node:test');
const assert = require('node:assert/strict');
const {readFileSync} = require('node:fs');
const {runInNewContext} = require('node:vm');
const code = readFileSync(require('node:path').join(__dirname,'../popup/popup.js'),'utf8');

for (const [result,label] of [[{ok:true,result:{}},'Synced'],[{ok:true,skipped:'no_assignments'},'No items'],
    [{ok:true,skipped:'unchanged'},'Up to date'],[{ok:false,error:'Server offline'},'Try again']]) {
  test('popup reports '+label+' once', async () => {
    const nodes=new Map(), events=new Map(), timers=new Map(); let finish, sends=0, next=0;
    function node(id) {
      if(!nodes.has(id)) nodes.set(id,{classList:{add(){},remove(){}},querySelector:()=>node('label'),
        setAttribute(k,v){this[k]=v;},addEventListener:(k,f)=>events.set(id+'-'+k,f)});
      return nodes.get(id);
    }
    runInNewContext(code,{document:{getElementById:node},chrome:{runtime:{sendMessage:(m,cb)=>{
      if(m.type==='ROWE_SYNC_NOW'){sends++;finish=cb;}else cb({ok:false});
    }}},setTimeout:f=>{timers.set(++next,f);return next},clearTimeout:id=>timers.delete(id)});
    const click=events.get('syncNowBtn-click'), pending=click(); await click();
    assert.equal(sends,1);assert.equal(node('label').textContent,'Syncing…');assert.equal(node('syncNowBtn').disabled,true);
    finish(result);await pending;assert.equal(node('syncAnnouncement').textContent,label);
    assert.equal(node('syncNowBtn').disabled,false);
    if(result.error) assert.equal(node('syncError').textContent,result.error);
    [...timers.values()][0]();assert.equal(node('label').textContent,'Sync Now');
  });
}
