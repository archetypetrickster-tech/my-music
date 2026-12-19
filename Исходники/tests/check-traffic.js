const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const path = require('node:path');
async function run(size) {
  const timers = {}, messages = [];
  const list = Array.from({length:size}, (_,i)=>({entity:{entityData:{meta:{
    id:i+1,title:'Track '+i,artists:[{name:'Artist'}],durationMs:120000,albums:[{id:2}]
  }}}}));
  const core = {entityList:{value:list},index:{value:0}};
  const root = {sonataState:{entityMeta:list[0].entity.entityData.meta,isVibeContext:false},fullscreenPlayer:{playQueue:{}}};
  const ctrl = {activePlayback:{value:{state:{queueState:core}}}};
  const node = {__reactFiber$t:{dependencies:{firstContext:{memoizedValue:root,next:{memoizedValue:{playbackController:ctrl}}}}}};
  const context = {
    performance, HTMLMediaElement:class{}, navigator:{mediaSession:{metadata:{title:'Track 0'},setActionHandler(){}}},
    location:{hostname:'music.yandex.ru',pathname:'/'},sessionStorage:{getItem(){}},
    document:{addEventListener(){},querySelector(){},querySelectorAll:s=>s.includes('CommonTrack_root')&&s.includes('button')?[node]:[]},
    setInterval(f,t){timers[t]=f},webkit:{messageHandlers:{music:{postMessage(o){messages.push(o)}}}}
  };
  context.window=context;
  for (const file of ['bridge.js','queue-engine.js'])
    vm.runInNewContext(fs.readFileSync(path.join(__dirname,'..',file),'utf8'),context);
  const tick = ()=>new Promise(resolve=>setImmediate(resolve));
  context.__moyaMusic.publish();
  context.__moyaQueue.watch(true);
  await tick();
  const batches=messages.filter(m=>m.queueBatch);
  assert.equal(batches.flatMap(m=>m.queueBatch).length,size);
  assert.ok(batches.every(m=>m.queueBatch.length<=400));
  messages.length=0;
  for(let t=200;t<=18000;t+=200){
    for(const period in timers) if(t%period===0) timers[period]();
    await tick();
  }
  assert.equal(messages.length,0);
  core.index.value=1;
  timers[1800](); await tick();
  assert.equal(messages.length,1);
  assert.equal(messages[0].queueIndex,1);
  messages.length=0;
  list.reverse();
  timers[1800](); await tick();
  assert.equal(messages.at(-1).queueSnapshot.total,size);
  console.log('TRAFFIC_OK',size,'tracks, stable 18s: 0 messages, index only on skip, reorder detected');
}
run(1000).then(()=>run(5000)).catch(e=>{console.error(e);process.exitCode=1});
