(() => {
  if (window.__moyaMusic) return;
  const handlers = new Map();
  const session = navigator.mediaSession;
  let activeMedia = null, positionState = null;
  const contexts = new Set();
  // Keep the site mixer and the system volume independent of the widget.
  let volume = window.__moyaVolume ?? 1;
  const masters = new WeakMap(), routed = new WeakSet(), plain = new WeakMap();
  const audioNode = window.AudioNode?.prototype;
  if (audioNode && /^music\.yandex\.(ru|com|by|kz|uz)$/.test(location.hostname)) {
    const connect = audioNode.connect, disconnect = audioNode.disconnect;
    audioNode.connect = function(target, ...args) {
      if (target !== this.context.destination || !contexts.has(this.context)) return connect.call(this,target,...args);
      let gain = masters.get(this.context);
      if (!gain) {
        gain = this.context.createGain();
        gain.gain.value = volume;
        connect.call(gain,target);
        masters.set(this.context,gain);
      }
      connect.call(this,gain,...args);
      return target;
    };
    audioNode.disconnect = function(...args) {
      if (args[0] === this.context.destination && masters.has(this.context)) args[0] = masters.get(this.context);
      return disconnect.apply(this,args);
    };
  }
  function applyLevel(a) {
    if (!a || routed.has(a)) return;
    if (!plain.has(a)) plain.set(a, a.volume);
    a.volume = plain.get(a) * volume;
  }
  function setVolume(value) {
    if (!Number.isFinite(value)) return;
    volume = Math.min(1,Math.max(0,value));
    for (const ctx of contexts) {
      const gain = masters.get(ctx);
      if (gain) gain.gain.setTargetAtTime(volume,ctx.currentTime,0.008);
    }
    applyLevel(media());
  }
  let stopAtEnd = false, endID = '';
  function untilEnd(enabled) {
    stopAtEnd = enabled;
    endID = enabled ? window.__moyaQueue?.trackID?.() : '';
  }
  function timerEnded() {
    if (!stopAtEnd) return;
    untilEnd(false);
    silence();
    window.webkit?.messageHandlers?.music?.postMessage({timerEnded:true});
    schedule();
  }
  for (const name of ['AudioContext', 'webkitAudioContext']) {
    const Constructor = window[name];
    if (Constructor) window[name] = new Proxy(Constructor, {construct(target, args) {
      const context = Reflect.construct(target, args); contexts.add(context);
      context.addEventListener('statechange', () => { if (context.state === 'closed') contexts.delete(context); });
      if (audioNode && context.createMediaElementSource && isMusic()) {
        const source = context.createMediaElementSource.bind(context);
        context.createMediaElementSource = a => {
          const result = source(a);
          routed.add(a);
          if (plain.has(a)) a.volume = plain.get(a);
          return result;
        };
      }
      const resume = context.resume.bind(context);
      context.resume = () => window.__moyaPlaybackAllowed ? resume() : Promise.resolve();
      if (!window.__moyaPlaybackAllowed) context.suspend().catch(()=>{});
      return context;
    }});
  }
  const events = ['playing','pause','ended','seeked','loadedmetadata','durationchange','ratechange','waiting'];
  const observed = new WeakSet();
  const nativePlay = HTMLMediaElement.prototype.play;
  HTMLMediaElement.prototype.play = function(...args) {
    if (!observed.has(this)) {
      observed.add(this);
      this.addEventListener('ended', () => { if (this === activeMedia) timerEnded(); });
      for (const event of events) this.addEventListener(event, schedule);
    }
    activeMedia = this;
    if (isMusic()) applyLevel(this);
    if (!window.__moyaPlaybackAllowed) {
      this.pause();
      return Promise.reject(new DOMException('Нажмите воспроизведение в плеере', 'NotAllowedError'));
    }
    return nativePlay.apply(this, args);
  };
  if (session) {
    const original = session.setActionHandler.bind(session);
    session.setActionHandler = (action, handler) => {
      original(action, handler && action === "play" ? details => {
        if (window.__moyaPlaybackAllowed) handler(details);
      } : handler);
      if (handler) handlers.set(action, handler); else handlers.delete(action);
    };
    if (session.setPositionState) {
      const originalPosition = session.setPositionState.bind(session);
      session.setPositionState = data => {
        originalPosition(data);
        positionState = data ? {...data, stamp: performance.now()} : null;
      };
    }
  }
  // Yandex creates its audio element outside the document tree.
  const media = () => activeMedia || [...document.querySelectorAll('audio,video')].find(a => !a.paused)
    || document.querySelector('audio,video');
  const isMusic = () => /^music\.yandex\.(ru|com|by|kz|uz)$/.test(location.hostname);
  const playerScope = '[data-test-id="VIBE_PLAYERBAR"], [data-test-id="PLAYERBAR_DESKTOP"], [class*="PlayerBar"], [class*="Playerbar"], [class*="PlayerControls"]';
  const names = {
    LIKE_BUTTON: /^(нравится|мне нравится|убрать из (любимого|избранного)|снять лайк|добавить в (любимое|избранное)|like|unlike)$/i,
    DISLIKE_BUTTON: /^(не нравится|не рекомендовать( трек| песню)?|dislike)$/i,
    REPEAT_BUTTON_NO_REPEAT: /повтор|repeat/i
  };
  let cachedControls = [], controlsStamp = -Infinity;
  function playerControls() {
    if (performance.now() - controlsStamp > 1300 || cachedControls.some(b => !b.isConnected)) {
      cachedControls = [...new Set([...document.querySelectorAll(playerScope)].flatMap(root => [...root.querySelectorAll('button,[role="button"]')]))];
      controlsStamp = performance.now();
    }
    return cachedControls;
  }
  const control = id => playerControls()
    .find(b => b.dataset.testId === id || names[id]?.test(b.getAttribute('aria-label') || b.title || ''));
  const repeatIDs = new Set(['REPEAT_BUTTON_NO_REPEAT','REPEAT_BUTTON_REPEAT_ONE','REPEAT_BUTTON_REPEAT_CONTEXT']);
  const repeatControl = () => {
    const scoped = playerControls().filter(b => repeatIDs.has(b.dataset.testId));
    const buttons = scoped.length ? scoped : [...document.querySelectorAll('[data-test-id^="REPEAT_BUTTON_"]')]
      .filter(b => repeatIDs.has(b.dataset.testId));
    return buttons.find(b => !b.disabled && b.getAttribute('aria-disabled') !== 'true') || buttons[0];
  };
  const pressed = b => !!b && b.getAttribute('aria-pressed') === 'true';
  function state() {
    const m = session?.metadata, a = media();
    const playing = !!window.__moyaPlaybackAllowed && (session?.playbackState === 'playing' || !!(a && !a.paused));
    let duration = a && Number.isFinite(a.duration) ? a.duration : positionState?.duration || 0;
    let position = a && Number.isFinite(a.currentTime) ? a.currentTime : positionState?.position || 0;
    if (!a && positionState && playing) position += (performance.now() - positionState.stamp) / 1000 * (positionState.playbackRate || 1);
    if (duration > 0) position = Math.max(0, Math.min(position, duration));
    const art = m?.artwork?.slice().sort((x,y) => parseInt(y.sizes || '0') - parseInt(x.sizes || '0'))[0];
    const like = control('LIKE_BUTTON'), dislike = control('DISLIKE_BUTTON'), repeat = repeatControl();
    const repeatID = repeat?.getAttribute('data-test-id');
    const engineRepeat = window.__moyaQueue?.repeatState?.();
    const result = {
      trackID: window.__moyaQueue?.trackID?.() || '',
      title: m?.title || '', artist: m?.artist || '', album: m?.album || '', artwork: art?.src || '',
      source: sessionStorage.getItem('moyaSource') || (location.pathname === '/' ? 'wave' : ''),
      playing, position, duration, ready: !!m?.title, music: isMusic(),
      liked: pressed(like), disliked: pressed(dislike),
      ...(window.__moyaQueue?.shuffleState?.() || {canShuffle:false,shuffle:false}),
      canLike: !!like && !like.disabled, canDislike: !!dislike && !dislike.disabled,
      canRepeat: !!m?.title && (!!engineRepeat?.canRepeat || (!!repeat && !repeat.disabled && repeat.getAttribute('aria-disabled') !== 'true')),
      repeat: engineRepeat?.repeat ?? (repeatID === 'REPEAT_BUTTON_REPEAT_ONE' ? 'one' : repeatID === 'REPEAT_BUTTON_REPEAT_CONTEXT' ? 'all' : 'off')
    };
    result.rate = a ? (a.readyState < 3 || a.paused ? 0 : a.playbackRate) : positionState?.playbackRate ?? 1;
    return result;
  }
  function allowPlayback() { window.__moyaPlaybackAllowed = true; }
  function silence() {
    window.__moyaPlaybackAllowed = false;
    clearTimeout(navigationTimer);
    clearTimeout(sourceRetry); sourceRetry = null;
    sessionStorage.removeItem('moyaPending'); sessionStorage.removeItem('moyaQueuePlay');
    media()?.pause();
    for (const element of document.querySelectorAll('audio,video')) element.pause?.();
    try { handlers.get('pause')?.({action:'pause'}); } catch {}
    if (session) session.playbackState = 'paused';
    for (const context of contexts) context.suspend().catch(()=>{});
  }
  document.addEventListener('click', e => {
    const button = e.target.closest?.('button,[role="button"]');
    if (e.isTrusted && button && (/воспроиз|слушать|продолжить|play/i.test(button.getAttribute('aria-label') || button.title || '') || /playButton/i.test(button.className))) {
      window.webkit?.messageHandlers?.music?.postMessage({playGesture:window.__moyaEpoch});
      allowPlayback();
    }
  }, true);
  let navigationTimer, sourceRetry;
  function likesLink() {
    return [...document.querySelectorAll('a[href]')].find(a => {
      const title = a.getAttribute('aria-label') || a.getAttribute('title') || a.textContent || '';
      return /^(мне нравится|понравившиеся треки|любимые треки)/i.test(title.trim()) &&
        new URL(a.href).origin === location.origin;
    });
  }
  function cancelSource() {
    clearTimeout(navigationTimer);
    clearTimeout(sourceRetry);
    sessionStorage.removeItem('moyaPending');
  }
  function selectSource(source) {
    cancelSource();
    const link = source === 'likes' ? likesLink() : null;
    const target = link ? new URL(link.href).pathname : source === 'wave' ? '/' : '/collection';
    sessionStorage.removeItem('moyaQueuePlay');
    sessionStorage.setItem('moyaPending', JSON.stringify({source, target, playlist:!!link, epoch:window.__moyaEpoch, stamp:Date.now()}));
    if (location.pathname !== target) navigationTimer = setTimeout(() => location.assign(target), 120);
    else startPendingSource(true);
    return 'source';
  }
  function startPendingSource(nativeGesture = false) {
    const raw = sessionStorage.getItem('moyaPending');
    if (!raw) return;
    let pending;
    try { pending = JSON.parse(raw); } catch { sessionStorage.removeItem('moyaPending'); return; }
    if (pending.epoch !== window.__moyaEpoch) { cancelSource(); return; }
    if (Date.now() - pending.stamp > 30000) { sessionStorage.removeItem('moyaPending'); window.webkit?.messageHandlers?.music?.postMessage({sourceFailed:true}); return; }
    clearTimeout(sourceRetry);
    sourceRetry = setTimeout(() => startPendingSource(), 250);
    if (location.pathname !== pending.target) return;
    if (pending.source === 'likes' && !pending.playlist) {
      const link = likesLink();
      if (!link) return;
      pending.playlist = true; pending.target = new URL(link.href).pathname;
      sessionStorage.setItem('moyaPending', JSON.stringify(pending));
      if (location.pathname !== pending.target) { location.assign(link.href); return; }
    }
    const root = pending.source === 'wave'
      ? document.querySelector('[class*="VibePage"], [class*="VibePlayerBar"]')
      : document.querySelector('main,[role="main"],[class*="CollectionShelf"]');
    if (!root) return;
    if (pending.clickedAt) {
      if (session?.metadata?.title && state().playing) {
        sessionStorage.setItem('moyaSource', pending.source);
        window.webkit?.messageHandlers?.music?.postMessage({sourceReady:pending.source});
        sessionStorage.removeItem('moyaPending'); return;
      }
      if (Date.now() - pending.clickedAt < 5000 || pending.tries >= 2) return;
    }
    const buttons = [...root.querySelectorAll('button,[role="button"]')];
    const waveToggle = pending.source === 'wave' ? document.querySelector('[class*=VibePlayerControls_playButton]') : null;
    const play = waveToggle ? (/пауза|pause/i.test(waveToggle.getAttribute('aria-label') || '') ? null : waveToggle) : buttons.find(b => !b.disabled && /^(воспроизвести|воспроизведение|слушать|воспроизвести все|слушать плейлист|воспроизвести плейлист|продолжить воспроизведение|play)$/i.test(b.getAttribute('aria-label') || b.title || ''));
    const pause = buttons.find(b => /^(пауза|приостановить|pause)$/i.test(b.getAttribute('aria-label') || b.title || ''));
    if (!play && !pause) return;
    if (!nativeGesture) { window.webkit?.messageHandlers?.music?.postMessage({startSource:true}); return; }
    allowPlayback();
    for (const context of contexts) if (context.state === 'suspended') context.resume().catch(() => {});
    if (play) play.click();
    pending.tries = (pending.tries || 0) + 1;
    pending.clickedAt = Date.now();
    sessionStorage.setItem('moyaPending', JSON.stringify(pending));
    setTimeout(publish, 200);
  }
  async function command(action, value) {
    if (!isMusic() && location.protocol !== 'file:') return 'unavailable';
    schedule();
    if (action === 'toggle') action = state().playing ? 'pause' : 'play';
    if (['play','wave','likes','nexttrack','previoustrack'].includes(action)) {
      allowPlayback();
      for (const context of contexts) if (context.state === 'suspended') context.resume().catch(() => {});
    }
    const a = media();
    controlsStamp = -Infinity;
    if (action === 'wave' || action === 'likes') return selectSource(action);
    if (action === 'like' || action === 'dislike') {
      const button = control(action === 'like' ? 'LIKE_BUTTON' : 'DISLIKE_BUTTON');
      if (!button || button.disabled) return 'unavailable';
      button.click(); setTimeout(publish, 150); return 'button';
    }
    if (action === 'shuffle') { const result = window.__moyaQueue?.toggleShuffle?.() || 'unavailable'; setTimeout(publish,150); return result; }
    if (action === 'repeat') {
      const result = await window.__moyaQueue?.toggleRepeat?.();
      if (result && result !== 'unavailable') { state(); setTimeout(publish, 150); return result; }
      const button = repeatControl();
      if (!button || button.disabled || button.getAttribute('aria-disabled') === 'true') return 'unavailable';
      button.click(); controlsStamp = -Infinity; state(); setTimeout(publish, 150); return 'button';
    }
    if (handlers.has(action)) {
      // Yandex ignores an exact zero in its MediaSession seek handler. One millisecond
      // selects the beginning without skipping an audible part of the track.
      const seekTime = action === 'seekto' && value === 0 ? 0.001 : value;
      handlers.get(action)({action, ...(action === 'seekto' ? {seekTime, fastSeek: false} : {})});
      return 'handler';
    }
    if (a && action === 'play') { await a.play(); return 'media'; }
    if (a && action === 'pause') { a.pause(); return 'media'; }
    if (a && action === 'seekto') { a.currentTime = value; return 'media'; }
    const labels = {
      play: /^(воспроизвести|воспроизведение|продолжить воспроизведение|play)$/i,
      pause: /^(пауза|приостановить|pause)$/i,
      nexttrack: /^(следующий трек|следующая песня|следующий|next track)$/i,
      previoustrack: /^(предыдущий трек|предыдущая песня|предыдущий|previous track)$/i
    };
    const button = [...document.querySelectorAll('button')].find(b => b.closest(playerScope) && labels[action]?.test(b.getAttribute('aria-label') || b.title));
    if (button) { button.click(); return 'button'; }
    return 'unavailable';
  }
  // Never start audio on recovery. Seek only if both the queue and metadata match.
  function restorePosition(id, title, artist, seconds) {
    const current = state();
    if (!id || id !== current.trackID || title !== current.title || artist !== current.artist ||
        !Number.isFinite(seconds) || seconds <= 0 || seconds >= current.duration) return false;
    const seek = handlers.get('seekto');
    if (seek) seek({action:'seekto',seekTime:seconds,fastSeek:false});
    else if (media()) media().currentTime = seconds;
    else return false;
    schedule();
    return true;
  }
  let last = '', lastPosition = -1, queued = false, foreground = true;
  function publish() {
    if (!isMusic()) return;
    const value = state();
    if (stopAtEnd && value.trackID) {
      if (endID && value.trackID !== endID) { timerEnded(); return; }
      endID = value.trackID;
    }
    const {position, ...metadata} = value;
    const key = JSON.stringify(metadata);
    if (key !== last) {
      last = key;
      window.webkit?.messageHandlers?.music?.postMessage(value);
    } else if (position !== lastPosition) {
      window.webkit?.messageHandlers?.music?.postMessage({clock:position, rate:value.rate});
    }
    lastPosition = position;
  }
  function schedule() {
    if (queued) return;
    queued = true;
    setTimeout(() => { queued = false; controlsStamp = -Infinity; publish(); }, 60);
  }
  function setVisible(value) {
    foreground = value;
    if (value) { lastPosition = -1; schedule(); }
  }
  document.addEventListener('click', schedule, true);
  document.addEventListener('DOMContentLoaded', schedule);
  window.__moyaMusic = {isVisible: () => foreground, setVolume, untilEnd, restorePosition, cancelSource, setVisible, publish, allowPlayback, silence, state, command, startPendingSource, wakeAudio: () => { for (const context of contexts) if (context.state === 'suspended') context.resume().catch(() => {}); }};
  let ticks = 0;
  setInterval(() => {
    if (!isMusic()) return;
    ticks++;
    if (sessionStorage.getItem('moyaPending')) { if (!sourceRetry) startPendingSource(); publish(); }
    else if (ticks % (foreground ? 4 : 16) === 0) publish();
  }, 400);
})();
