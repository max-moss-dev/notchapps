// Pomodoro in the island: the page, the closed island's countdown, and a "done" activity that waits for the user.
(function () {
  'use strict';
  const P = window.Pomo;
  const notch = window.notch;
  const island = notch?.island;
  const $ = id => document.getElementById(id);
  const CIRCUMFERENCE = 282.74;

  const ICONS = {
    play: '<svg viewBox="0 0 16 16" fill="currentColor"><path d="M4.5 2.8v10.4c0 .6.6.9 1.1.6l8.2-5.2a.7.7 0 0 0 0-1.2L5.6 2.2c-.5-.3-1.1 0-1.1.6Z"/></svg>',
    pause: '<svg viewBox="0 0 16 16" fill="currentColor"><rect x="3.5" y="2.5" width="3.2" height="11" rx="1"/><rect x="9.3" y="2.5" width="3.2" height="11" rx="1"/></svg>',
    reset: '<svg viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round"><path d="M2.8 8a5.2 5.2 0 1 0 1.6-3.8"/><path d="M2.6 2.4v3h3"/></svg>',
    skip: '<svg viewBox="0 0 16 16" fill="currentColor"><path d="M2.5 3.3v9.4c0 .5.6.8 1 .5l6.6-4.7a.6.6 0 0 0 0-1L3.5 2.8c-.4-.3-1 0-1 .5Z"/><rect x="11.3" y="2.6" width="2.2" height="10.8" rx=".8"/></svg>',
    gear: '<svg viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.5"><circle cx="8" cy="8" r="2.2"/><path d="M8 1.6v1.8M8 12.6v1.8M1.6 8h1.8M12.6 8h1.8M3.5 3.5l1.3 1.3M11.2 11.2l1.3 1.3M3.5 12.5l1.3-1.3M11.2 4.8l1.3-1.3" stroke-linecap="round"/></svg>',
    minus: '<svg viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"><path d="M3.5 8h9"/></svg>',
    plus: '<svg viewBox="0 0 16 16" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"><path d="M3.5 8h9M8 3.5v9"/></svg>'
  };

  $('reset').innerHTML = ICONS.reset;
  $('skip').innerHTML = ICONS.skip;
  $('openSettings').innerHTML = ICONS.gear;

  // MARK: Page

  function render() {
    const s = P.read();
    const ms = P.left(s);
    const isBreak = s.phase !== 'focus';
    $('time').textContent = P.format(ms);
    $('phaseLabel').textContent = s.running ? P.LABELS[s.phase] : (ms === s.duration ? 'Ready' : 'Paused');
    const done = 1 - ms / s.duration;
    $('bar').style.strokeDashoffset = String(CIRCUMFERENCE * (1 - Math.max(0, Math.min(1, done))));
    $('dial').classList.toggle('break', isBreak);
    $('dial').classList.toggle('paused', !s.running);
    $('toggle').innerHTML = s.running ? ICONS.pause + 'Pause' : ICONS.play + (ms === s.duration ? 'Start' : 'Resume');
    $('reset').disabled = !s.running && ms === s.duration;
    for (const button of $('phases').querySelectorAll('button')) {
      button.setAttribute('aria-pressed', String(button.dataset.phase === s.phase));
      button.disabled = s.running && button.dataset.phase !== s.phase;
    }
    const inCycle = s.completed % P.CYCLE;
    const dots = [];
    for (let i = 0; i < P.CYCLE; i++) {
      const now = s.phase === 'focus' && i === inCycle;
      dots.push('<i class="' + (i < inCycle ? 'on' : '') + (now ? ' now' : '') + '"></i>');
    }
    $('dots').innerHTML = dots.join('');
    $('cycleText').textContent = s.today ? s.today + (s.today === 1 ? ' session today' : ' sessions today') : 'No sessions yet today';
  }

  // MARK: Settings

  function renderSettings() {
    $('rows').innerHTML = '';
    for (const phase of ['focus', 'short', 'long']) {
      const row = document.createElement('div');
      row.className = 'row';
      row.innerHTML = '<span>' + P.LABELS[phase] + '</span><div class="stepper"><button class="round" data-step="-1">' + ICONS.minus +
        '</button><span class="value num"></span><button class="round" data-step="1">' + ICONS.plus + '</button></div>';
      const value = row.querySelector('.value');
      const show = () => { value.textContent = P.minutes(phase) + ' min'; };
      show();
      row.querySelectorAll('button').forEach(button => button.addEventListener('click', () => {
        const [min, max] = P.LIMITS[phase];
        const step = phase === 'focus' ? 5 : 1;
        const current = P.minutes(phase);
        const nextValue = Math.max(min, Math.min(max, current + Number(button.dataset.step) * step));
        if (nextValue === current) return;
        Promise.resolve(notch?.settings?.set(phase, nextValue)).catch(console.error).finally(() => { show(); P.durationsChanged(); render(); });
      }));
      $('rows').appendChild(row);
    }
    $('auto').setAttribute('aria-checked', String(notch?.settings?.get('auto') === true));
  }

  function showSettings(on) {
    $('timer').hidden = on;
    $('settings').hidden = !on;
    if (on) renderSettings();
    $(on ? 'settings' : 'timer').classList.add('fade-in');
    resize();
  }

  $('openSettings').addEventListener('click', () => showSettings(true));
  $('closeSettings').addEventListener('click', () => showSettings(false));
  $('auto').addEventListener('click', () => {
    const on = notch?.settings?.get('auto') !== true;
    $('auto').setAttribute('aria-checked', String(on));
    Promise.resolve(notch?.settings?.set('auto', on)).catch(console.error);
  });

  // MARK: Controls

  function run(action) {
    try { P.act(action); } catch (e) { console.error(e); }
    sync();
  }

  $('toggle').addEventListener('click', () => run('toggle'));
  $('reset').addEventListener('click', () => run('reset'));
  $('skip').addEventListener('click', () => run('skip'));
  $('phases').addEventListener('click', event => {
    const phase = event.target.closest('button')?.dataset.phase;
    if (phase) run('phase:' + phase);
  });
  document.addEventListener('keydown', event => {
    if (event.code === 'Space' && !$('timer').hidden) { event.preventDefault(); run('toggle'); }
  });

  // MARK: Sound

  function chime() {
    try {
      const ctx = new AudioContext();
      [[880, 0], [1320, 0.16]].forEach(([freq, at]) => {
        const osc = ctx.createOscillator(), gain = ctx.createGain();
        osc.type = 'sine'; osc.frequency.value = freq;
        gain.gain.setValueAtTime(0, ctx.currentTime + at);
        gain.gain.linearRampToValueAtTime(0.18, ctx.currentTime + at + 0.02);
        gain.gain.exponentialRampToValueAtTime(0.0001, ctx.currentTime + at + 0.9);
        osc.connect(gain).connect(ctx.destination);
        osc.start(ctx.currentTime + at); osc.stop(ctx.currentTime + at + 1);
      });
      setTimeout(() => ctx.close(), 1500);
    } catch (e) { console.error(e); }
  }

  // MARK: Island status

  let lastStatus = '';
  let statusShown = false;
  let waiting = false;
  const safely = promise => Promise.resolve(promise).catch(console.error);

  function announceFinished(finished, s) {
    chime();
    if (!island) return;
    const next = P.LABELS[s.phase];
    waiting = !s.running;
    if (!waiting) return;
    safely(island.update({
      id: 'done', level: 'attention',
      title: P.LABELS[finished.phase] + ' done',
      subtitle: 'Next: ' + next.toLowerCase(),
      icon: finished.phase === 'focus' ? 'checkmark.circle.fill' : 'cup.and.saucer.fill',
      tint: finished.phase === 'focus' ? '#ED795B' : '#5FD38D',
      actions: [{ id: 'start-next', title: 'Start ' + next.toLowerCase(), icon: 'play.fill' }]
    }));
  }

  function publish(s) {
    if (!island) return;
    if (s.running && waiting) { waiting = false; safely(island.end('done')); }
    const paused = !s.running && s.remaining < s.duration;
    if (!s.running && !paused) {
      if (statusShown) { safely(island.end('main')); statusShown = false; lastStatus = ''; }
      return;
    }
    const ms = P.left(s);
    const status = {
      title: P.LABELS[s.phase] + (paused ? ' · paused' : ''),
      subtitle: s.today ? s.today + ' done today' : undefined,
      icon: s.phase === 'focus' ? 'timer' : 'cup.and.saucer.fill',
      trailing: P.format(ms),
      progress: Math.max(0, Math.min(1, 1 - ms / s.duration)),
      tint: s.phase === 'focus' ? '#ED795B' : '#5FD38D',
      actions: [
        s.running ? { id: 'toggle', title: 'Pause', icon: 'pause.fill' } : { id: 'toggle', title: 'Resume', icon: 'play.fill' },
        { id: 'skip', title: 'Skip', icon: 'forward.end.fill' }
      ]
    };
    const json = JSON.stringify(status);
    if (json !== lastStatus) { lastStatus = json; statusShown = true; safely(island.update(status)); }
  }

  function sync() {
    const [s, finished] = P.tick();
    if (finished) announceFinished(finished, s);
    publish(s);
    render();
  }

  if (island) {
    island.on('action', event => {
      if (event.activity === 'done') {
        waiting = false;
        if (event.id === 'start-next') run('start');
        return;
      }
      if (event.id === 'toggle' || event.id === 'skip') run(event.id);
    });
  }
  notch?.settings?.on(() => { P.durationsChanged(); if (!$('settings').hidden) renderSettings(); render(); });

  // MARK: Size

  let lastHeight = 0;
  function resize() {
    const height = Math.max(60, Math.min(480, Math.ceil($('app').getBoundingClientRect().height)));
    if (height !== lastHeight && island) { lastHeight = height; safely(island.resize(height)); }
  }
  new ResizeObserver(resize).observe($('app'));

  window.addEventListener('pomochange', render);
  window.addEventListener('storage', render);
  const interval = setInterval(sync, 1000);
  sync();
  resize();
  window.addEventListener('pagehide', () => { clearInterval(interval); if (island) safely(island.end()); });
})();
