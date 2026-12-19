const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const messages = [];
class Media {
  volume = 0.8;
  paused = true;
  callbacks = {};
  addEventListener(name,fn){ (this.callbacks[name] ??= []).push(fn); }
  play(){ this.paused=false; return Promise.resolve(); }
  pause(){this.paused=true}
}
class AudioNode {
  constructor(context){this.context=context}
  connect(to){this.target=to;return to}
  disconnect(to){assert.equal(this.target,to);this.target=null}
}
class AudioContext {
  destination = new AudioNode(this);
  addEventListener(){}
  resume(){ this.state='running';return Promise.resolve() }
  suspend(){ this.state='suspended';return Promise.resolve() }
  createGain(){const g=new AudioNode(this);g.gain={setTargetAtTime(v){this.value=v}};return g}
  createMediaElementSource(){return new AudioNode(this)}
}
const ctx={
  window:null, AudioNode,AudioContext,HTMLMediaElement:Media, __moyaPlaybackAllowed:true,
  __moyaVolume:0.5, performance, location:{hostname:'music.yandex.ru',pathname:'/'},
  navigator:{}, document:{addEventListener(){},querySelector(){},querySelectorAll(){return []}},
  sessionStorage:{getItem(){},removeItem(){}},setTimeout(){},clearTimeout(){},setInterval(){},
  webkit:{messageHandlers:{music:{postMessage(o){messages.push(o)}}}}
};
ctx.window=ctx;
vm.runInNewContext(fs.readFileSync(path.join(__dirname,'..','bridge.js'),'utf8'),ctx);
(async()=>{
  const player=ctx.__moyaMusic;
  const audio=new Media();
  await audio.play();
  assert.equal(audio.volume,0.4);
  player.setVolume(0);assert.equal(audio.volume,0);
  player.setVolume(1);assert.equal(audio.volume,0.8);
  const context=new ctx.AudioContext();
  const node=context.createMediaElementSource(audio);
  assert.equal(node.connect(context.destination),context.destination);
  player.setVolume(0.35);
  assert.equal(node.target.gain.value,0.35);
  assert.equal(audio.volume,0.8);
  node.disconnect(context.destination);
  player.untilEnd(true);player.untilEnd(false);
  audio.callbacks.ended.forEach(f=>f());assert(!audio.paused);
  player.untilEnd(true);audio.callbacks.ended.forEach(f=>f());
  assert(audio.paused);assert.equal(messages.filter(m=>m.timerEnded).length,1);
  await player.command('play');
  assert(!audio.paused);assert.equal(context.state,'running');
  console.log('SOUND_OK: player level, mute, Web Audio gain, timer cancel/end and replay');
})().catch(err=>{console.error(err);process.exitCode=1});
