const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const path = require('node:path');
const messages = [], storage = new Map(), timers = new Map();
const session = {metadata:{title:'Song'},playbackState:'playing',setActionHandler(){}};
let poll;
const ctx = {
  performance, HTMLMediaElement:class{}, navigator:{mediaSession:session},
  location:{hostname:'music.yandex.ru',pathname:'/',assign(){throw Error('Cancelled navigation fired')}},
  sessionStorage:{getItem:k=>storage.get(k),setItem:(k,v)=>storage.set(k,v),removeItem:k=>storage.delete(k)},
  document:{addEventListener(){},querySelector(){},querySelectorAll:()=>[]},
  setInterval(f){poll=f},setTimeout(f,delay){timers.set(f,delay);return f},clearTimeout(f){timers.delete(f)},
  webkit:{messageHandlers:{music:{postMessage(o){messages.push(o)}}}}
};
ctx.window=ctx;
vm.runInNewContext(fs.readFileSync(path.join(__dirname,'..','bridge.js'),'utf8'),ctx);
(async()=>{
  const bridge=ctx.__moyaMusic;
  ctx.__moyaEpoch='beforeSleep';
  await bridge.command('likes');
  ctx.__moyaEpoch='afterSleep';
  bridge.startPendingSource(true);
  assert(!storage.has('moyaPending'));
  await bridge.command('likes');
  bridge.silence();
  assert(!storage.has('moyaPending'));
  assert.equal(ctx.__moyaPlaybackAllowed,false);
  await bridge.command('likes');
  assert(storage.has('moyaPending'));
  bridge.cancelSource();
  assert(!storage.has('moyaPending'));
  for(const fn of timers.keys()) fn();
  messages.length=0;
  bridge.state();
  assert.equal(messages.length,0);
  session.metadata.title='Other';
  for(let i=0;i<4;i++)poll();
  assert.equal(messages[0].title,'Other');
  bridge.setVisible(false);
  session.metadata.title='Background';
  for(let i=0;i<4;i++)poll();
  assert.equal(messages.length,1);
  for(let i=0;i<8;i++)poll();
  assert.equal(messages.at(-1).title,'Background');
  console.log('BRIDGE_OK: cancellation, silent state reads, background cadence');
})().catch(err=>{console.error(err);process.exitCode=1});
