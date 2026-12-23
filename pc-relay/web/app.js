/* StantonLink 网页面板（零依赖）
 *
 * 与 HarmonyOS 端共用同一套线协议：
 *   上：hello / ping / cmd
 *   下：welcome / snap / d / pong / ack / actions
 *
 * 设计取舍：
 *   - 不引框架：整个面板就一张页面 + 一块 DOM，用 60ms 定时器逐字段更新，
 *     比虚拟 DOM 重建更省事，也不会在 20Hz 数据下抖动。
 *   - 不做大号速度数字：沿用手机端结论，数据挂在控件（条/标签）上。
 *   - 断线必须能自己回来：指数退避重连 + 回到前台立即重连。
 */
'use strict';

(function () {

  // ================================================================ 字段路径
  // 与 entry/src/main/ets/core/model/TelemetryModel.ets 的 Paths 一一对应
  const P = {
    gameState: 'game.state',
    fps: 'game.debug.fps',
    shard: 'game.debug.shardName',

    loco: 'actor.state.locomotion',
    crewRole: 'actor.state.crewRole',
    opMode: 'actor.state.operatorMode',
    player: 'actor.state.playerName',
    uec: 'actor.state.uecBalance',
    armistice: 'actor.state.location.armisticeZone',
    jurisdiction: 'actor.state.location.jurisdiction.displayName',
    locPrefix: 'actor.state.location.hierarchy.',
    locSuffix: '.displayName',

    hpCur: 'actor.vitals.health.current',
    hpMax: 'actor.vitals.health.max',
    oxCur: 'actor.vitals.oxygen.current',
    oxMax: 'actor.vitals.oxygen.max',
    hunger: 'actor.vitals.hunger.current',
    hungerMax: 'actor.vitals.hunger.max',
    thirst: 'actor.vitals.thirst.current',
    thirstMax: 'actor.vitals.thirst.max',
    bodyTemp: 'actor.vitals.bodyTemperature.current',
    heart: 'actor.vitals.heartRate',
    gravity: 'actor.vitals.gravity',
    pressure: 'actor.vitals.pressure',
    intox: 'actor.vitals.intoxicationLevel',
    crime: 'actor.state.crimeStat',
    extTemp: 'actor.environment.externalTemperature',
    breathable: 'actor.environment.breathableAtmosphere',
    rad: 'actor.environment.ambientRadiationRate',

    shipName: 'vehicle.state.name',
    shipMaker: 'vehicle.state.manufacturer',
    shipType: 'vehicle.state.type',
    shipHp: 'vehicle.state.health',
    lights: 'vehicle.state.lightsEnabled',
    doors: 'vehicle.state.doors.openState',
    gear: 'vehicle.state.flight.state.gear',
    vtol: 'vehicle.state.flight.state.vtol',
    landed: 'vehicle.state.flight.state.isLanded',
    coupled: 'vehicle.state.flight.settings.ifcsCoupled',
    master: 'vehicle.state.masterMode.mode',
    speed: 'vehicle.state.flight.instruments.speed',
    alt: 'vehicle.state.flight.instruments.altitude',
    radAlt: 'vehicle.state.flight.instruments.radarAltitude',
    vspd: 'vehicle.state.flight.instruments.verticalSpeedIndicator',
    heading: 'vehicle.state.flight.instruments.heading',
    gCur: 'vehicle.state.flight.instruments.gMeter.current',
    gMax: 'vehicle.state.flight.instruments.gMeter.max',
    hFuel: 'vehicle.state.flight.instruments.hydrogenFuel',
    qFuel: 'vehicle.state.flight.instruments.quantumFuel',
    boost: 'vehicle.state.flight.instruments.boost.reserves',
    boostCrit: 'vehicle.state.flight.instruments.boost.critical',

    pwWpn: 'vehicle.state.power.weapons',
    pwShd: 'vehicle.state.power.shieldGenerators',
    pwEng: 'vehicle.state.power.engines',

    shield: 'vehicle.state.shields.level',
    shieldFaces: 'vehicle.state.shields.faces.',
    shieldN: 'vehicle.state.shields.count',

    qt: 'vehicle.state.quantumTravel.state',
    qtSpool: 'vehicle.state.quantumTravel.spoolRatio',
    qtDest: 'vehicle.state.quantumTravel.destination.displayName',

    ann: 'vehicle.state.annunciators.'
  };

  const ANN_KEYS = ['pwr', 'wpn', 'thr', 'shld', 'cool', 'qdrv', 'radr', 'prox', 'hit', 'misl'];
  const ANN_CN = {
    pwr: '电源', wpn: '武器', thr: '推进', shld: '护盾', cool: '散热',
    qdrv: '量子', radr: '雷达', prox: '近炸', hit: '受击', misl: '导弹'
  };

  const GEAR_TX = ['未知', '收起', '放下中', '已放下', '收起中'];
  const MASTER_TX = ['未知', 'NAV', 'SCM', '隐身'];
  const QT_TX = ['未知', '关闭', '待机', '对准中', '跃迁中', '冷却'];

  /** 30 个表情里挑常用的，面板宽度就这么多 */
  const EMOTES = [
    { cn: '挥手', en: 'WAVE', a: 'emote_wave' },
    { cn: '问候', en: 'GREET', a: 'emote_greet' },
    { cn: '同意', en: 'AGREE', a: 'emote_agree' },
    { cn: '敬礼', en: 'SALUTE', a: 'emote_salute' },
    { cn: '鼓掌', en: 'CLAP', a: 'emote_clap' },
    { cn: '欢呼', en: 'CHEER', a: 'emote_cheer' },
    { cn: '点头', en: 'ATTENTION', a: 'emote_attention' },
    { cn: '过来', en: 'COME', a: 'emote_come' },
    { cn: '等待', en: 'WAIT', a: 'emote_wait' },
    { cn: '大笑', en: 'LAUGH', a: 'emote_laugh' }
  ];

  const PW_MAP = {
    wpn: { flag: P.pwWpn, on: 'v_power_set_weapons_on', off: 'v_power_set_weapons_off' },
    shd: { flag: P.pwShd, on: 'v_power_set_shields_on', off: 'v_power_set_shields_off' },
    eng: { flag: P.pwEng, on: 'v_power_set_thrusters_on', off: 'v_power_set_thrusters_off' }
  };

  const HOLD_MS = 280;      // 模式迟滞，跟手机端一致
  const RENDER_MS = 60;     // UI 刷新节流
  const STALE_MS = 1600;
  const LOST_MS = 4500;
  const PING_CD = 1500;

  // ================================================================ 小工具

  const $ = (id) => document.getElementById(id);
  const now = () => (window.performance && performance.now) ? performance.now() : Date.now();

  function isNum(v) { return typeof v === 'number' && isFinite(v); }
  function fmt(v, d) { return isNum(v) ? v.toFixed(d) : '--'; }
  function clamp01(v) { return v > 0 ? (v > 1 ? 1 : v) : 0; }
  function pct(v) { return (clamp01(v) * 100).toFixed(0) + '%'; }

  /** 只在值真的变了才写 DOM，避免 60ms 一次的无谓重排 */
  function setTxt(el, v) {
    if (el && el.__t !== v) { el.textContent = v; el.__t = v; }
  }
  function setCls(el, name, on) {
    if (!el) { return; }
    if (el.__c === undefined) { el.__c = {}; }
    if (el.__c[name] !== on) {
      el.classList.toggle(name, !!on);
      el.__c[name] = on;
    }
  }
  function setVar(el, k, v) {
    if (!el) { return; }
    if (el.__v === undefined) { el.__v = {}; }
    if (el.__v[k] !== v) {
      el.style.setProperty(k, v);
      el.__v[k] = v;
    }
  }

  // ================================================================ 数据仓

  const D = { n: new Map(), s: new Map(), b: new Map() };

  const gn = (k, d) => { const v = D.n.get(k); return v === undefined ? (d === undefined ? 0 : d) : v; };
  const gs = (k, d) => { const v = D.s.get(k); return (v === undefined || v === '') ? (d === undefined ? '' : d) : v; };
  const gb = (k, d) => { const v = D.b.get(k); return v === undefined ? !!d : v; };

  function gauge(cur, max) {
    const c = D.n.get(cur);
    if (c === undefined) { return 0; }
    const m = D.n.get(max);
    if (m === undefined || m <= 0) { return clamp01(c); }
    return clamp01(c / m);
  }

  function applyFrame(f) {
    const put = (arr, map) => {
      if (!arr) { return; }
      for (let i = 0; i < arr.length; i++) { map.set(arr[i].k, arr[i].v); }
    };
    put(f.n, D.n);
    put(f.s, D.s);
    put(f.b, D.b);
  }

  // ================================================================ 配置

  const DEF = { host: '', hz: 15 };
  let cfg = Object.assign({}, DEF);
  try {
    cfg = Object.assign(cfg, JSON.parse(localStorage.getItem('sl.cfg') || '{}'));
  } catch (e) { /* 坏数据就当没有 */ }
  cfg.hz = Math.max(5, Math.min(20, Number(cfg.hz) || 15));

  function saveCfg() {
    try { localStorage.setItem('sl.cfg', JSON.stringify(cfg)); } catch (e) { /* 隐私模式可能不让写 */ }
  }

  function normHost(h) {
    let v = String(h || '').trim().replace(/^wss?:\/\//i, '').replace(/\/.*$/, '');
    if (!v) { return location.host; }
    if (v.indexOf(':') < 0) { v += ':' + (location.port || '8765'); }
    return v;
  }

  function wsUrl() {
    const proto = location.protocol === 'https:' ? 'wss:' : 'ws:';
    return proto + '//' + normHost(cfg.host) + '/link';
  }

  // ================================================================ 链路

  const L = {
    ws: null,
    state: 'off',      // off | connecting | online
    everOn: false,
    rtt: 0,
    lastAt: 0,
    rxCount: 0,
    rxHz: 0,
    lastHzAt: 0,
    seq: 0,
    gap: 0,
    frames: 0,
    retry: 0,
    retryTimer: 0,
    hzSrv: 0,
    ver: 0,
    url: ''
  };

  const pending = new Map();
  let cmdSeq = 0;

  function connect() {
    if (L.retryTimer) { clearTimeout(L.retryTimer); L.retryTimer = 0; }
    if (L.ws) {
      try { L.ws.onclose = null; L.ws.close(); } catch (e) { /* 忽略 */ }
      L.ws = null;
    }
    L.url = wsUrl();
    L.state = 'connecting';
    D.n.clear(); D.s.clear(); D.b.clear();
    pending.clear();

    let ws;
    try {
      ws = new WebSocket(L.url);
    } catch (e) {
      scheduleRetry();
      return;
    }
    L.ws = ws;

    ws.onopen = () => {
      L.state = 'online';
      L.everOn = true;
      L.retry = 0;
      L.seq = 0;
      L.gap = 0;
      ws.send(JSON.stringify({ op: 'hello', ver: 1, hz: cfg.hz, want: ['vitals', 'ship'] }));
      toast('已连上中继 · ' + normHost(cfg.host));
    };

    ws.onmessage = (ev) => {
      let f;
      try { f = JSON.parse(ev.data); } catch (e) { return; }
      if (!f || !f.op) { return; }
      L.lastAt = now();
      L.rxCount++;
      L.frames++;

      if (f.op === 'welcome') {
        L.hzSrv = f.hz || 0;
        L.ver = f.ver || 0;
      } else if (f.op === 'snap') {
        D.n.clear(); D.s.clear(); D.b.clear();
        applyFrame(f);
        trackSeq(f.seq);
      } else if (f.op === 'd') {
        applyFrame(f);
        trackSeq(f.seq);
      } else if (f.op === 'pong') {
        L.rtt = Math.max(0, Date.now() - f.ts);
      } else if (f.op === 'ack') {
        onAck(f);
      }
    };

    ws.onclose = () => {
      L.state = 'off';
      L.ws = null;
      scheduleRetry();
    };

    ws.onerror = () => {
      // onclose 一定会跟着来，这里不重复处理
    };
  }

  function trackSeq(seq) {
    if (!isNum(seq)) { return; }
    if (L.seq && seq > L.seq + 1) { L.gap += seq - L.seq - 1; }
    L.seq = seq;
  }

  function scheduleRetry() {
    if (L.retryTimer) { return; }
    L.retry++;
    // 1s → 1.6s → 2.6s → 4s 封顶，别把手机电池和路由器折腾坏
    const wait = Math.min(8000, Math.round(1000 * Math.pow(1.6, Math.min(4, L.retry - 1))));
    L.retryTimer = setTimeout(() => {
      L.retryTimer = 0;
      connect();
    }, wait);
  }

  // 心跳：2s 一次，用来算 RTT（数据的"新鲜度"另由 lastAt 判断）
  setInterval(() => {
    if (L.ws && L.ws.readyState === 1) {
      try { L.ws.send(JSON.stringify({ op: 'ping', ts: Date.now() })); } catch (e) { /* 忽略 */ }
    }
  }, 2000);

  // 回到前台立刻重连 + 立刻重算频率
  document.addEventListener('visibilitychange', () => {
    if (document.visibilityState === 'visible') {
      L.lastHzAt = now();
      if (!L.ws || L.ws.readyState > 1) { connect(); }
    }
  });

  window.addEventListener('online', () => { if (!L.ws) { connect(); } });

  function linkAge() {
    return L.lastAt ? now() - L.lastAt : 1e9;
  }

  function linkState() {
    if (!L.ws) { return 'off'; }
    if (L.ws.readyState === 0) { return 'conn'; }
    const age = linkAge();
    if (age > LOST_MS) { return 'lost'; }
    if (age > STALE_MS) { return 'stale'; }
    return 'on';
  }

  // ================================================================ 模式

  const M = { stable: 0, cand: 0, since: 0 };   // 0 BOOT / 1 NORMAL / 2 SHIP

  function isShipOp(m) {
    return m === 2 || m === 3 || m === 4 || m === 5 || m === 6 || m === 7 || m === 8 || m === 9 || m === 11;
  }

  function resolveMode(t) {
    const gameState = gn(P.gameState, 0);
    const loco = gn(P.loco, 0);
    const role = gn(P.crewRole, 0);
    const op = gn(P.opMode, 0);
    const hasShip = gs(P.shipName, '') !== '';

    let want;
    if (gameState !== 3) {
      want = 0;
    } else if (loco === 3 && isShipOp(op)) {
      want = 2;
    } else if (loco === 3 && role === 1) {
      want = 2;
    } else if (loco === 3 && hasShip) {
      want = 2;
    } else {
      want = 1;
    }

    if (want === M.stable) {
      M.cand = want; M.since = t;
      return M.stable;
    }
    if (want !== M.cand) { M.cand = want; M.since = t; }
    if (M.stable === 0) { M.stable = want; M.since = t; return M.stable; }
    if (t - M.since >= HOLD_MS) { M.stable = M.cand; }
    return M.stable;
  }

  function subLabel() {
    const loco = gn(P.loco, 0);
    const role = gn(P.crewRole, 0);
    if (loco === 3) {
      if (role === 1) { return '驾驶位'; }
      if (role === 2) { return '炮塔位'; }
      return '座位';
    }
    if (loco === 2) { return '舱外活动'; }
    if (loco === 1) { return '步行'; }
    return '';
  }

  // ================================================================ 指令

  function fire(action, arg, btn, opts) {
    if (!L.ws || L.ws.readyState !== 1) {
      toast('还没连上中继', true);
      return false;
    }
    const o = opts || {};
    const id = 'c' + (++cmdSeq);
    try {
      L.ws.send(JSON.stringify({ op: 'cmd', id: id, action: action, arg: arg || 0 }));
    } catch (e) {
      toast('发送失败', true);
      return false;
    }
    pending.set(id, {
      action: action,
      label: o.label || '',
      okText: o.okText || '',
      at: now(),
      btn: btn || null
    });
    return true;
  }

  function onAck(f) {
    const rec = pending.get(f.id);
    if (rec) { pending.delete(f.id); }
    const name = rec ? (rec.label || rec.action) : (f.id || '动作');
    if (f.ok) {
      toast(rec && rec.okText ? rec.okText : ('已发送 · ' + name));
    } else {
      toast((f.err || '动作失败') + (name ? (' · ' + name) : ''), true);
    }
  }

  // 1.2s 没等到 ack 就提示，避免界面像卡住
  setInterval(() => {
    const t = now();
    pending.forEach((rec, id) => {
      if (t - rec.at > 1200) {
        pending.delete(id);
        toast('动作无回执 · ' + (rec.label || rec.action), true);
      }
    });
  }, 500);

  // ================================================================ toast

  let toastTimer = 0;
  function toast(msg, bad) {
    const el = $('toast');
    if (!el) { return; }
    el.textContent = msg;
    el.classList.toggle('bad', !!bad);
    el.classList.add('on');
    if (toastTimer) { clearTimeout(toastTimer); }
    toastTimer = setTimeout(() => { el.classList.remove('on'); }, 1600);
  }

  // ================================================================ DOM 构建

  function el(tag, cls, text) {
    const e = document.createElement(tag);
    if (cls) { e.className = cls; }
    if (text !== undefined) { e.textContent = text; }
    return e;
  }

  const ui = {};

  function buildAnn() {
    const box = $('annGrid');
    ui.ann = {};
    ANN_KEYS.forEach((k) => {
      const b = el('button', '', ANN_CN[k]);
      b.type = 'button';
      box.appendChild(b);
      ui.ann[k] = b;
    });
  }

  function buildActs() {
    const box = $('actGrid');
    ui.acts = {};
    const defs = [
      { a: 'v_toggle_landing_system', cn: '起落架', en: 'GEAR' },
      { a: 'v_lights', cn: '船灯', en: 'LIGHTS' },
      { a: 'v_power_toggle', cn: '主电源', en: 'MASTER' },
      { a: 'v_ifcs_vector_decoupling_toggle', cn: '耦合', en: 'COUPLED' },
      { a: 'v_toggle_all_doors', cn: '货舱', en: 'CARGO' },
      { a: 'v_power_toggle_thrusters', cn: '引擎', en: 'ENGINES' },
      { a: 'v_transform_cycle', cn: '机翼变形', en: 'WING' },
      { a: 'v_atc_request', cn: '呼叫塔台', en: 'ATC' },
      { a: 'v_set_mining_mode', cn: '作业模式', en: 'MINING' },
      { a: 'v_invoke_ping', cn: 'PING', en: 'PING', ping: true }
    ];
    defs.forEach((d) => {
      const b = el('button', 'act' + (d.ping ? ' ping' : ''));
      b.type = 'button';
      const t = el('b', '', d.cn);
      const s = el('em', '', d.en);
      b.appendChild(t);
      b.appendChild(s);
      b.addEventListener('click', () => {
        if (d.ping) { doPing(b, s); return; }
        if (fire(d.a, 0, b, { label: d.cn })) {
          b.classList.add('flash');
          setTimeout(() => b.classList.remove('flash'), 560);
        }
      });
      box.appendChild(b);
      ui.acts[d.a] = { btn: b, sub: s, cn: d.cn, en: d.en, ping: !!d.ping };
    });
  }

  function buildEmotes() {
    const box = $('emoteGrid');
    EMOTES.forEach((m) => {
      const b = el('button', 'act');
      b.type = 'button';
      b.appendChild(el('b', '', m.cn));
      b.appendChild(el('em', '', m.en));
      b.addEventListener('click', () => {
        if (fire(m.a, 0, b, { label: m.cn })) {
          b.classList.add('flash');
          setTimeout(() => b.classList.remove('flash'), 560);
        }
      });
      box.appendChild(b);
    });
  }

  function gaugeRow(cn, withBar) {
    const row = el('div', 'gauge');
    const l = el('span', '', cn);
    const v = el('b', '', '—');
    row.appendChild(l);
    if (withBar) {
      const bar = el('span', 'bar');
      const fill = el('i');
      bar.appendChild(fill);
      row.appendChild(v);
      row.appendChild(bar);
      return { row: row, val: v, fill: fill, bar: bar };
    }
    row.classList.add('plain');
    const bar = el('span', 'bar');
    const fill = el('i');
    bar.appendChild(fill);
    row.appendChild(v);
    row.appendChild(bar);
    return { row: row, val: v, fill: fill, bar: bar };
  }

  function buildInst() {
    const box = $('instGrid');
    ui.inst = {
      speed: gaugeRow('速度', true),
      alt: gaugeRow('高度', false),
      vspd: gaugeRow('垂直', false),
      heading: gaugeRow('航向', false),
      g: gaugeRow('G 值', true)
    };
    Object.keys(ui.inst).forEach((k) => box.appendChild(ui.inst[k].row));
  }

  function buildFuel() {
    const box = $('fuelGrid');
    ui.fuel = {
      h: gaugeRow('氢燃料', true),
      q: gaugeRow('量子', true),
      b: gaugeRow('推进器', true)
    };
    Object.keys(ui.fuel).forEach((k) => box.appendChild(ui.fuel[k].row));
  }

  function buildVitals() {
    const box = $('vitalsGrid');
    ui.vit = {
      hp: el('div', 'vital'),
      ox: el('div', 'vital'),
      hu: el('div', 'vital'),
      th: el('div', 'vital'),
      tp: el('div', 'vital'),
      hr: el('div', 'vital')
    };
    const defs = [['hp', '生命'], ['ox', '氧气'], ['hu', '饥饿'], ['th', '口渴'], ['tp', '体温'], ['hr', '心率']];
    defs.forEach(([k, cn]) => {
      const row = ui.vit[k];
      const bar = el('span', 'bar');
      const fill = el('i');
      bar.appendChild(fill);
      row.appendChild(el('span', '', cn));
      row.appendChild(bar);
      const val = el('b', '', '—');
      row.appendChild(val);
      row.__fill = fill;
      row.__val = val;
      box.appendChild(row);
    });
  }

  buildAnn();
  buildActs();
  buildEmotes();
  buildInst();
  buildFuel();
  buildVitals();

  // 量子卡里补一个按钮（HTML 骨架里只有进度条与目的地）
  (function addQuantumBtn() {
    const card = $('qCard');
    const b = el('button', 'act');
    b.type = 'button';
    b.style.marginTop = '6px';
    b.appendChild(el('b', '', '引擎过载'));
    b.appendChild(el('em', '', 'TOGGLE QDRIVE'));
    b.addEventListener('click', () => {
      if (fire('v_toggle_qdrive_engagement', 0, b, { label: '量子引擎' })) {
        b.classList.add('flash');
        setTimeout(() => b.classList.remove('flash'), 560);
      }
    });
    card.appendChild(b);
  })();

  // ================================================================ PING

  let pingUntil = 0;

  function ripple() {
    const box = $('pingFx');
    if (!box) { return; }
    box.innerHTML = '';
    for (let i = 0; i < 3; i++) {
      const r = el('div', 'ring');
      box.appendChild(r);
    }
    setTimeout(() => { box.innerHTML = ''; }, 1500);
  }

  function doPing(btn, subEl) {
    const t = now();
    if (t < pingUntil) {
      toast('PING 冷却 ' + ((pingUntil - t) / 1000).toFixed(1) + 's');
      return;
    }
    pingUntil = t + PING_CD;
    ripple();
    btn.classList.add('flash');
    setTimeout(() => btn.classList.remove('flash'), 600);
    // 回执文案由 ack 带回来，这里不再重复 toast，免得一句话闪两遍
    fire('v_invoke_ping', 0, btn, { label: 'PING', okText: 'PING 回波 · 已触发' });
    if (navigator.vibrate) { try { navigator.vibrate(30); } catch (e) { /* 忽略 */ } }
  }

  // ================================================================ 交互

  Array.prototype.forEach.call(document.querySelectorAll('.tri-btn'), (b) => {
    b.addEventListener('click', () => {
      const key = b.getAttribute('data-pw');
      const m = PW_MAP[key];
      if (!m) { return; }
      const on = gb(m.flag, true);
      const cn = { wpn: '武器', shd: '护盾', eng: '引擎' }[key] || key;
      fire(on ? m.off : m.on, 0, b, { label: cn + (on ? ' 断电' : ' 通电') });
      b.classList.add('flash');
      setTimeout(() => b.classList.remove('flash'), 560);
    });
  });

  // 设置抽屉
  function openSheet() {
    $('cfgHost').value = cfg.host;
    $('cfgHz').value = cfg.hz;
    $('cfgHzVal').textContent = cfg.hz;
    $('sheetMeta').textContent = '协议 v' + (L.ver || '?') + ' · 连接 ' + L.url +
      '\n帧 ' + L.frames + ' · 丢帧 ' + L.gap + ' · 服务器 ' + (L.hzSrv || '?') + ' Hz';
    $('sheet').hidden = false;
    $('sheetMask').hidden = false;
  }
  function closeSheet() {
    $('sheet').hidden = true;
    $('sheetMask').hidden = true;
  }

  $('btnCfg').addEventListener('click', openSheet);
  $('btnSheetClose').addEventListener('click', closeSheet);
  $('sheetMask').addEventListener('click', closeSheet);

  $('cfgHz').addEventListener('input', () => {
    $('cfgHzVal').textContent = $('cfgHz').value;
  });

  $('btnReconnect').addEventListener('click', () => {
    cfg.host = $('cfgHost').value.trim();
    cfg.hz = Number($('cfgHz').value) || 15;
    saveCfg();
    closeSheet();
    L.retry = 0;
    connect();
  });

  $('btnReset').addEventListener('click', () => {
    cfg = Object.assign({}, DEF);
    saveCfg();
    $('cfgHost').value = '';
    $('cfgHz').value = cfg.hz;
    $('cfgHzVal').textContent = cfg.hz;
    toast('已恢复默认，点重连生效');
  });

  $('btnRetry').addEventListener('click', () => {
    L.retry = 0;
    connect();
  });

  // ================================================================ 渲染

  function annLevel(v) {
    if (v === 1) { return 1; }
    if (v === 2 || v === 0) { return 0; }
    if (v === 3 || v === 4) { return 2; }
    if (v === 5 || v === 6) { return 3; }
    return 0;
  }

  function levelOf(r) {
    if (r < 0.15) { return 'bad'; }
    if (r < 0.35) { return 'warn'; }
    return '';
  }

  function renderTop(mode, ls) {
    const badge = $('badge');
    const label = $('modeLabel');

    badge.className = 'badge';
    if (ls === 'off') { badge.classList.add('offline'); }
    else if (ls === 'stale') { badge.classList.add('stale'); }
    else if (ls === 'lost') { badge.classList.add('lost'); }

    let text;
    if (ls === 'off') { text = '未连接'; }
    else if (ls === 'lost') { text = '信号中断'; }
    else if (mode === 2) { text = '飞船模式'; }
    else if (mode === 1) { text = '常态模式'; }
    else { text = '待进入游戏'; }

    const sub = mode === 2 ? subLabel() : '';
    setTxt(label, sub ? (text + ' · ' + sub) : text);

    if (mode === 2) {
      setTxt($('identMain'), gs(P.shipName, '—'));
      const maker = gs(P.shipMaker, '');
      const type = gs(P.shipType, '');
      setTxt($('identSub'), [maker, type].filter(Boolean).join(' · ') || '—');
    } else if (mode === 1) {
      setTxt($('identMain'), gs(P.player, '—'));
      let place = '—';
      for (let i = 0; i < 6; i++) {
        const nm = gs(P.locPrefix + i + P.locSuffix, '');
        if (nm) { place = nm.split('\n')[0]; }
      }
      setTxt($('identSub'), place);
    } else {
      setTxt($('identMain'), gs(P.player, '—'));
      setTxt($('identSub'), '等待进入游戏');
    }

    // 链路三格
    const age = linkAge();
    setTxt($('lRtt'), 'RTT ' + (L.rtt > 0 ? L.rtt + ' ms' : '--'));
    setTxt($('lAge'), 'AGE ' + (age < 1e8 ? Math.round(age) + ' ms' : '--'));
    setTxt($('lHz'), (L.rxHz || 0) + ' Hz');
    setCls($('lRtt'), 'g', L.rtt > 0 && L.rtt < 80);
    setCls($('lRtt'), 'y', L.rtt >= 80 && L.rtt < 200);
    setCls($('lRtt'), 'r', L.rtt >= 200);
    setCls($('lAge'), 'g', age < 120);
    setCls($('lAge'), 'y', age >= 120 && age < 300);
    setCls($('lAge'), 'r', age >= 300);
  }

  function renderShip() {
    // 护盾：faces 的条数决定是泡罩 / 前后 / 四分
    let fn = 0;
    for (let i = 0; i < 4; i++) {
      if (D.n.has(P.shieldFaces + i)) { fn = i + 1; }
    }
    if (!fn) { fn = Math.round(gn(P.shieldN, 1)) || 1; }

    const dial = $('shieldDial');
    setCls(dial, 'one', fn <= 1);
    setCls(dial, 'two', fn === 2);
    setTxt($('shieldType'), fn <= 1 ? '整体' : (fn === 2 ? '前 / 后' : '四向'));

    const lvl = clamp01(gn(P.shield, 0));
    setTxt($('shieldPct'), Math.round(lvl * 100).toString());

    const faces = dial.querySelectorAll('.face');
    const order = ['front', 'back', 'left', 'right'];
    for (let i = 0; i < 4; i++) {
      const f = faces[i];
      if (!f) { continue; }
      const v = i < fn ? clamp01(gn(P.shieldFaces + i, lvl)) : 0;
      setVar(f.querySelector('i'), '--v', (v * 100).toFixed(1) + '%');
    }

    setTxt($('hullPct'), isNum(D.n.get(P.shipHp)) ? (gn(P.shipHp, 0) * 100).toFixed(0) + '%' : '—');

    // 通报灯
    ANN_KEYS.forEach((k) => {
      const b = ui.ann[k];
      const lv = annLevel(gn(P.ann + k, 0));
      setCls(b, 'lv1', lv === 1);
      setCls(b, 'lv2', lv === 2);
      setCls(b, 'lv3', lv === 3);
    });

    // 电力
    Array.prototype.forEach.call(document.querySelectorAll('.tri-btn'), (b) => {
      const k = b.getAttribute('data-pw');
      const m = PW_MAP[k];
      const on = gb(m.flag, true);
      setCls(b, 'on', on);
      b.querySelector('em').textContent = on ? 'ON' : 'OFF';
    });
    setTxt($('pwShdTxt'), gb(P.pwShd, true) ? '通电' : '断电');

    // 动作格的状态小字（英文小标在有状态时让位给中文状态）
    const gear = gn(P.gear, 0);
    setSub('v_toggle_landing_system', GEAR_TX[gear] || '未知');
    setSub('v_lights', gb(P.lights, false) ? '已开' : '已关');
    setSub('v_power_toggle', gb(P.pwEng, true) || gb(P.pwWpn, true) ? '运转' : '停机');
    setSub('v_ifcs_vector_decoupling_toggle', gb(P.coupled, false) ? '耦合' : '解耦');
    const doors = gn(P.doors, 2);
    setSub('v_toggle_all_doors', doors === 1 ? '已开' : '已闭');
    setSub('v_power_toggle_thrusters', gb(P.pwEng, true) ? '通电' : '断电');
    setSub('v_atc_request', '呼叫');
    setSub('v_set_mining_mode', '');

    // PING 冷却态
    const pt = ui.acts['v_invoke_ping'];
    if (pt) {
      const left = pingUntil - now();
      setCls(pt.btn, 'cool', left > 0);
      setTxt(pt.sub, left > 0 ? (left / 1000).toFixed(1) + 's' : 'PING');
    }

    // 量子
    const qt = gn(P.qt, 0);
    const qCard = $('qCard');
    setTxt($('qState'), QT_TX[qt] || '未知');
    setCls(qCard, 'align', qt === 3);
    setCls(qCard, 'travel', qt === 4);
    const spool = clamp01(gn(P.qtSpool, 0));
    setVar($('qSpool'), 'width', (spool * 100).toFixed(0) + '%');
    setTxt($('qDest'), gs(P.qtDest, '—'));

    // 仪表
    const sp = gn(P.speed, 0);
    setTxt(ui.inst.speed.val, fmt(sp, 0) + ' m/s');
    setVar(ui.inst.speed.fill, 'width', (Math.min(1, sp / 600) * 100).toFixed(0) + '%');

    setTxt(ui.inst.alt.val, isNum(D.n.get(P.alt)) ? fmt(gn(P.alt, 0), 0) + ' m' : '—');
    const vs = gn(P.vspd, 0);
    setTxt(ui.inst.vspd.val, (vs >= 0 ? '+' : '') + fmt(vs, 1));
    setTxt(ui.inst.heading.val, fmt(gn(P.heading, 0), 0) + '°');
    const g = gn(P.gCur, 0);
    setTxt(ui.inst.g.val, fmt(g, 1) + ' G');
    setVar(ui.inst.g.fill, 'width', (Math.min(1, g / (gn(P.gMax, 9.5) || 9.5)) * 100).toFixed(0) + '%');

    // 燃料
    const hf = gn(P.hFuel, 0);
    const qf = gn(P.qFuel, 0);
    const bo = gn(P.boost, 0);
    setFuel(ui.fuel.h, hf);
    setFuel(ui.fuel.q, qf);
    setFuel(ui.fuel.b, bo);
    setCls(ui.fuel.b.row, 'warn', gb(P.boostCrit, false));

    // 构型
    setTxt($('stGear'), GEAR_TX[gear] || '未知');
    setTxt($('stMaster'), MASTER_TX[gn(P.master, 0)] || '未知');
    setTxt($('stCoupled'), gb(P.coupled, false) ? '耦合' : '解耦');
    setTxt($('stLights'), gb(P.lights, false) ? '开' : '关');
  }

  function setSub(action, text) {
    const a = ui.acts[action];
    if (a) { setTxt(a.sub, text || a.en); }
  }

  function setFuel(row, v) {
    const r = clamp01(v / 100);
    setTxt(row.val, fmt(v, 0) + '%');
    setVar(row.fill, 'width', (r * 100).toFixed(0) + '%');
    setCls(row.fill, 'warn', r > 0.15 && r < 0.35);
    setCls(row.fill, 'bad', r <= 0.15);
  }

  function renderNormal() {
    const v = ui.vit;
    setVital(v.hp, gauge(P.hpCur, P.hpMax));
    setVital(v.ox, gauge(P.oxCur, P.oxMax));
    setVital(v.hu, gauge(P.hunger, P.hungerMax));
    setVital(v.th, gauge(P.thirst, P.thirstMax));
    v.tp.__val.textContent = isNum(D.n.get(P.bodyTemp)) ? fmt(gn(P.bodyTemp, 0), 1) + '°C' : '—';
    v.tp.__fill.style.width = '0%';
    v.hr.__val.textContent = isNum(D.n.get(P.heart)) ? Math.round(gn(P.heart, 0)) + ' bpm' : '—';
    v.hr.__fill.style.width = '0%';

    setTxt($('nExtTemp'), isNum(D.n.get(P.extTemp)) ? fmt(gn(P.extTemp, 0), 1) + '°C' : '—');
    setTxt($('nPressure'), isNum(D.n.get(P.pressure)) ? fmt(gn(P.pressure, 0), 2) + ' atm' : '—');
    setTxt($('nRad'), isNum(D.n.get(P.rad)) ? fmt(gn(P.rad, 0), 3) : '—');
    setTxt($('nBreathable'), gb(P.breathable, true) ? '可呼吸' : '不可呼吸');
    setTxt($('nArmistice'), gb(P.armistice, false) ? '是' : '否');
    setTxt($('nJurisdiction'), gs(P.jurisdiction, '—'));

    setTxt($('nSystem'), gs(P.locPrefix + '0' + P.locSuffix, '—'));
    let place = '—';
    for (let i = 0; i < 6; i++) {
      const nm = gs(P.locPrefix + i + P.locSuffix, '');
      if (nm) { place = nm.split('\n')[0]; }
    }
    setTxt($('nPlace'), place);
    const uec = gn(P.uec, 0);
    setTxt($('nUec'), uec > 0 ? uec.toLocaleString('en-US') + ' aUEC' : '—');
    const crime = gn(P.crime, 0);
    setTxt($('nCrime'), crime > 0 ? String(crime) : '无');

    setTxt($('nPlayer'), gs(P.player, '—'));
    setTxt($('nGravity'), isNum(D.n.get(P.gravity)) ? fmt(gn(P.gravity, 0), 2) + ' g' : '—');
    setTxt($('nIntox'), isNum(D.n.get(P.intox)) ? fmt(gn(P.intox, 0), 0) : '—');
  }

  function setVital(row, r) {
    if (!row) { return; }
    setVar(row.__fill, 'width', (clamp01(r) * 100).toFixed(0) + '%');
    setTxt(row.__val, Math.round(clamp01(r) * 100) + '%');
    setCls(row, 'good', r >= 0.55);
    setCls(row, 'warn', r >= 0.25 && r < 0.55);
    setCls(row, 'bad', r < 0.25);
  }

  function renderBoot(mode, ls) {
    const boot = $('boot');
    const show = (ls === 'off' || ls === 'conn' || !L.everOn) && ls !== 'on' && ls !== 'stale' && ls !== 'lost';
    setCls(boot, 'hide', !show);
    if (show) {
      setTxt($('bootText'), L.state === 'connecting' ? '正在连接本地中继…' : '未连上中继，稍后自动重试');
      setTxt($('bootAddr'), wsUrl());
      $('btnRetry').hidden = L.state === 'connecting';
    }
  }

  function setModeView(mode) {
    const ship = $('vShip');
    const normal = $('vNormal');
    const onShip = mode === 2;
    const onNormal = mode === 1;
    setCls(ship, 'on', onShip);
    setCls(normal, 'on', onNormal);
    // BOOT 阶段不显示空面板，让遮罩占住整屏
    if (mode === 0) { setCls(ship, 'on', false); setCls(normal, 'on', false); }
    document.documentElement.style.setProperty('--accent', onNormal ? 'var(--normal)' : 'var(--ship)');
    document.documentElement.style.setProperty('--accent-dim', onNormal ? 'var(--normal-dim)' : 'var(--ship-dim)');
  }

  // ================================================================ 主循环

  let lastTick = 0;

  function tick() {
    const t = now();

    // 接收频率：滑动 1 秒窗口
    if (t - L.lastHzAt >= 1000) {
      L.rxHz = Math.round(L.rxCount * 1000 / Math.max(1, t - L.lastHzAt));
      L.rxCount = 0;
      L.lastHzAt = t;
    }

    if (t - lastTick < RENDER_MS) { return; }
    lastTick = t;

    const ls = linkState();
    const mode = resolveMode(t);

    setModeView(mode);
    renderTop(mode, ls);

    if (mode === 2) { renderShip(); }
    else if (mode === 1) { renderNormal(); }

    renderBoot(mode, ls);

    // 设置面板开着时同步 meta，方便排查
    if (!$('sheet').hidden) {
      $('sheetMeta').textContent = '协议 v' + (L.ver || '?') + ' · 连接 ' + L.url +
        '\n帧 ' + L.frames + ' · 丢帧 ' + L.gap + ' · 服务器 ' + (L.hzSrv || '?') + ' Hz' +
        '\nRTT ' + (L.rtt || '--') + ' ms · AGE ' + (L.lastAt ? Math.round(linkAge()) + ' ms' : '--');
    }
  }

  setInterval(tick, 30);
  tick();

  // ================================================================ 起

  connect();

})();
