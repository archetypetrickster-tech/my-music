// No network, account, browser, or audio output is used.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const engine = fs.readFileSync(path.join(__dirname, '..', 'queue-engine.js'), 'utf8');
function fixture({wave = true, playing = true, canRepeat = true} = {}) {
  const meta = id => ({id, title: id, durationMs: 100000, artists: [{name: 'Artist'}], albums: [{id: 1}]});
  const root = {sonataState: {entityMeta: meta('now'), isVibeContext: wave, canChangeRepeatMode: canRepeat}, fullscreenPlayer: {playQueue: {}}};
  let resumeCount = 0;
  const queue = {repeat: {value: 'none'}, entityList: {value: ['now', 'next'].map(id => ({entity: {entityData: {meta: meta(id)}}}))}, order: {value: [0, 1]}, index: {value: 0}};
  const playback = {
    state: {queueState: queue},
    async setRepeatMode(mode) { queue.repeat.value = mode; },
    async setEntityByIndex(index) { queue.index.value = index; },
    async resume() { resumeCount++; }
  };
  const controller = {activePlayback: {value: playback}};
  const node = {__reactFiber$test: {dependencies: {firstContext: {memoizedValue: root, next: {memoizedValue: {playbackController: controller}}}}}};
  const context = {
    document: {querySelectorAll: selector => selector.includes('CommonTrack_root') && selector.includes('button') ? [node] : []},
    location: {assign(url) { this.target = url; }},
    setInterval() {},
    sessionStorage: {getItem: () => null, setItem() {}},
    __moyaMusic: {state: () => ({ready: true, source: 'wave', title: 'now', artist: 'Artist', playing, duration: 100}), allowPlayback() {},wakeAudio() {}},
    __moyaQueueHistory: ['old0', 'old1', 'old1'].map(id => ({id, title: id, artist: 'Artist'}))
  };
  context.window = context;
  vm.runInNewContext(engine, context);
  return {queue: context.__moyaQueue, resumes: () => resumeCount, core: queue, root};
}
(async () => {
  const wave = fixture();
  assert.equal(await wave.queue.select('123', -1, '/album/42/track/123'), 'navigating');
  assert.equal(await wave.queue.select('123', -1, 'https://example.com/track/123'), 'unavailable');
  assert.equal(await wave.queue.resumeSaved('123'), 'navigating');
  assert.equal(await wave.queue.resumeSaved('../123'), 'unavailable');
  const saved = fixture({playing:false});
  saved.core.entityList.value[1].entity.entityData.meta.id = 42;
  assert.equal(await saved.queue.resumeSaved('42'), 'selected');
  assert.equal(saved.core.index.value,1);
  assert.equal(saved.resumes(),1);
  const snapshot = wave.queue.snapshot();
  assert.deepEqual(Array.from(snapshot.tracks, t => t.id), ['old0', 'old1', 'now', 'next']);
  assert.equal(snapshot.source, 'wave');
  assert.equal(fixture({wave: false}).queue.snapshot().source, 'likes');
  await wave.queue.select('next', 1, '/album/1/track/next');
  assert.equal(wave.resumes(), 0);
  const paused = fixture({playing: false});
  await paused.queue.select('next', 1, '/album/1/track/next');
  assert.equal(paused.resumes(), 1);
  const mine = fixture({wave: false, playing: false});
  for (const expected of ['all', 'one', 'off', 'all']) {
    assert.equal(await mine.queue.toggleRepeat(), 'repeat');
    assert.equal(mine.queue.repeatState().repeat, expected);
  }
  assert.equal(mine.resumes(), 0, 'Repeat must never resume playback');
  mine.core.repeat.value = 'one';
  assert.equal(mine.queue.repeatState().repeat, 'one', 'External site changes must be reflected');
  mine.root.sonataState.canChangeRepeatMode = false;
  assert.equal(await mine.queue.toggleRepeat(), 'unavailable');
  assert.equal(mine.core.repeat.value, 'one');
  for (const expected of ['one', 'off']) {
    await wave.queue.toggleRepeat();
    assert.equal(wave.queue.repeatState().repeat, expected);
  }
  console.log('REPEAT_CHECK_OK: playlist/track/off cycle, site changes, Wave cycle, disabled repeat and no resume');
  console.log('QUEUE_CHECK_OK: history order, deduplication, source detection, resume while paused');
})().catch(error => { console.error(error); process.exitCode = 1; });
