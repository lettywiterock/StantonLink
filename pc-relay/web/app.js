/* StantonLink 网页面板（零依赖）
 *
 * 与 HarmonyOS 端共用同一套线协议：
 *   上：hello / ping / cmd
 *   下：welcome / snap / d / pong / ack
 *
 * 结构对齐 entry/src/main/ets：
 *   飞行 = ControlPanel：外围 10 格（起落架/ATC/机翼/耦合 | 主电源/PING/船灯/矿头 | 货舱/引擎）
 *          + 中心圆盘（刻度 / 四向护盾膜 / 速度火炬 / 三角分电）
 *   步行 = NormalMode：体征 28 / 同心环 44 / 环境 28，表情走轮盘
 *   顶栏 = StatusBar + 舰桥抬头：模式胶囊 / 延迟三柱 / 链路文字 / 船名 / 设置
 *
 * 设计取舍：
 *   - 不引框架：一张页面一块 DOM，60ms 逐字段更新；canvas 只在脏的时候重绘。
 *   - 不报 RTT 数字（App 也只报三级柱），避免同机 0ms 被误读成"没连上"。
 *   - 断线自己回来：指数退避重连 + 回到前台立即重连。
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

    cTitle: 'actor.state.trackedContract.details.title',
    cObj: 'actor.state.trackedContract.details.currentObjective.text',
    cDone: 'actor.state.trackedContract.details.objectivesCompleted',
    cAll: 'actor.state.trackedContract.details.objectivesTotal',
    cEnd: 'actor.state.trackedContract.details.endsAtUnixMs',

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
    transform: 'vehicle.state.flight.state.transformation',
    vtol: 'vehicle.state.flight.state.vtol',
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

  const GEAR_TX = ['未知', '收起', '放下中', '已放下', '收起中'];
  const QT_TX = ['未知', '关闭', '待机', '对准中', '跃迁中', '冷却'];

  /** 三角的三路：顺序即顶点顺序（上 / 左下 / 右下） */
  const PW = [
    { k: 'wpn', flag: P.pwWpn, on: 'v_power_set_weapons_on', off: 'v_power_set_weapons_off', cn: '武器' },
    { k: 'shd', flag: P.pwShd, on: 'v_power_set_shields_on', off: 'v_power_set_shields_off', cn: '护盾' },
    { k: 'eng', flag: P.pwEng, on: 'v_power_set_thrusters_on', off: 'v_power_set_thrusters_off', cn: '引擎' }
  ];

  /** 10 格外壳，顺序 = ControlPanel.slots() 的顺序；文案逐条对齐 App 的 subOf() */
  const TILES = [
    { a: 'v_ifcs_vector_decoupling_toggle', cn: '耦合模式', en: 'COUPLED', kind: 1, sub: () => gb(P.coupled, false) ? '耦合' : '解耦' },
    { a: 'v_toggle_landing_system', cn: '起落架', en: 'GEAR', kind: 0, sub: () => GEAR_TX[gn(P.gear, 0)] || '未知' },
    { a: 'v_atc_request', cn: '呼叫塔台', en: 'ATC', kind: 0, sub: () => '呼叫' },
    { a: 'v_transform_cycle', cn: '机翼变形', en: 'WING', kind: 0, sub: () => wingWord() },
    { a: 'v_set_mining_mode', cn: '矿头', en: 'MINING MODE', kind: 2, sub: () => headOut ? '伸出' : '收起' },
    { a: 'v_power_toggle', cn: '主电源', en: 'MASTER PWR', kind: 0, sub: () => {
      const on = (gb(P.pwWpn, true) ? 1 : 0) + (gb(P.pwShd, true) ? 1 : 0);
      return on === 2 ? '已通电' : (on === 0 ? '未通电' : '部分 ' + on + '/2');
    } },
    { a: 'v_invoke_ping', cn: 'PING', en: 'PING', kind: 0, ping: true, sub: () => '声呐' },
    { a: 'v_lights', cn: '船灯', en: 'LIGHTS', kind: 0, sub: () => gb(P.lights, false) ? '开' : '关' },
    { a: 'v_toggle_all_doors', cn: '货舱', en: 'CARGO', kind: 3, sub: () => gn(P.doors, 2) === 1 ? '已开' : '已闭' },
    { a: 'v_power_toggle_thrusters', cn: '引擎', en: 'ENGINES', kind: 4, sub: () => gb(P.pwEng, true) ? '运转' : '停机' }
  ];

  /** 电力池 10 格：与 App 的 quotas() 完全同一套整数化规则（余数按 W→S→E 补） */
  const WGT = [1 / 3, 1 / 3, 1 / 3];
  function quotas() {
    const q = [0, 0, 0];
    let used = 0;
    for (let i = 0; i < 3; i++) { q[i] = Math.floor(WGT[i] * 10); used += q[i]; }
    let left = 10 - used;
    while (left > 0) {
      let pick = 0, best = -2;
      for (let i = 0; i < 3; i++) {
        const f = WGT[i] * 10 - q[i];
        if (f > best + 0.0001) { best = f; pick = i; }
      }
      q[pick] += 1; left -= 1;
    }
    return q;
  }

  /** 表情：只用端上已确认存在的动作名，不猜 */
  const EMOTES = [
    { cn: '挥手', en: 'WAVE', a: 'emote_wave' },
    { cn: '问候', en: 'GREET', a: 'emote_greet' },
    { cn: '同意', en: 'AGREE', a: 'emote_agree' },
    { cn: '反对', en: 'DISAGREE', a: 'emote_disagree' },
    { cn: '敬礼', en: 'SALUTE', a: 'emote_salute' },
    { cn: '鼓掌', en: 'CLAP', a: 'emote_clap' },
    { cn: '欢呼', en: 'CHEER', a: 'emote_cheer' },
    { cn: '大笑', en: 'LAUGH', a: 'emote_laugh' },
    { cn: '注意', en: 'ATTENTION', a: 'emote_attention' },
    { cn: '指点', en: 'POINT', a: 'emote_point' },
    { cn: '过来', en: 'COME', a: 'emote_come' },
    { cn: '等待', en: 'WAIT', a: 'emote_wait' }
  ];
  const EMOTE_PER_PAGE = 8;   // 与 App emotePages() 一致：每页 8 格

  const HOLD_MS = 280;      // 模式迟滞，跟手机端一致
  const RENDER_MS = 60;
  const STALE_MS = 1600;
  const LOST_MS = 4500;
  const PING_CD = 1500;
  const LONG_MS = 900;      // 三角长按 = PING

  // ================================================================ 小工具

  const $ = (id) => document.getElementById(id);
  const now = () => (window.performance && performance.now) ? performance.now() : Date.now();

  function isNum(v) { return typeof v === 'number' && isFinite(v); }
  function fmt(v, d) { return isNum(v) ? v.toFixed(d) : '--'; }
  function clamp01(v) { return v > 0 ? (v > 1 ? 1 : v) : 0; }
  function clamp(v, a, b) { return v < a ? a : (v > b ? b : v); }

  function setTxt(el, v) {
    if (el && el.__t !== v) { el.textContent = v; el.__t = v; }
  }
  function setCls(el, name, on) {
    if (!el) { return; }
    if (el.__c === undefined) { el.__c = {}; }
    if (el.__c[name] !== on) { el.classList.toggle(name, !!on); el.__c[name] = on; }
  }
  function setVar(el, k, v) {
    if (!el) { return; }
    if (el.__v === undefined) { el.__v = {}; }
    if (el.__v[k] !== v) { el.style.setProperty(k, v); el.__v[k] = v; }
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
    put(f.n, D.n); put(f.s, D.s); put(f.b, D.b);
  }

  // ================================================================ 配置

  const DEF = { host: '', hz: 15 };
  let cfg = Object.assign({}, DEF);
  try { cfg = Object.assign(cfg, JSON.parse(localStorage.getItem('sl.cfg') || '{}')); } catch (e) { /* 坏数据当没有 */ }
  cfg.hz = Math.max(5, Math.min(20, Number(cfg.hz) || 15));

  function saveCfg() {
    try { localStorage.setItem('sl.cfg', JSON.stringify(cfg)); } catch (e) { /* 隐私模式可能不让写 */ }
  }

  function normHost(h) {
    let v = String(h || '').trim().replace(/^wss?:\/\//i, '').replace(/\/.*$/, '');
    if (!v) { return location.host; }
    if (v.indexOf(':') < 0) { v += ':' + (location.port || '28765'); }
    return v;
  }

  function wsUrl() {
    const proto = location.protocol === 'https:' ? 'wss:' : 'ws:';
    return proto + '//' + normHost(cfg.host) + '/link';
  }

  // ================================================================ 链路

  const L = {
    ws: null, state: 'off', everOn: false,
    rtt: -1, lastAt: 0, rxCount: 0, rxHz: 0, lastHzAt: 0,
    seq: 0, gap: 0, frames: 0, retry: 0, retryTimer: 0, hzSrv: 0, ver: 0, url: ''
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
    try { ws = new WebSocket(L.url); } catch (e) { scheduleRetry(); return; }
    L.ws = ws;

    ws.onopen = () => {
      L.state = 'online';
      L.everOn = true;
      L.retry = 0; L.seq = 0; L.gap = 0;
      L.rtt = -1;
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
        mfdDirty = true;
      } else if (f.op === 'd') {
        applyFrame(f);
        trackSeq(f.seq);
        mfdDirty = true;
      } else if (f.op === 'pong') {
        // 用 performance 时钟算发送到收到的差值：同机回环真的是 0.x ms，
        // 拿 Date.now() 相减会被取整成 0，看起来像"没通"。
        if (pingSentAt > 0) {
          const dt = now() - pingSentAt;
          if (dt >= 0 && dt < 5000) { L.rtt = Math.round(dt * 10) / 10; }
        }
      } else if (f.op === 'ack') {
        onAck(f);
      }
    };

    ws.onclose = () => {
      L.state = 'off';
      L.ws = null;
      L.rtt = -1;
      scheduleRetry();
    };
    ws.onerror = () => { /* onclose 会跟着来 */ };
  }

  function trackSeq(seq) {
    if (!isNum(seq)) { return; }
    if (L.seq && seq > L.seq + 1) { L.gap += seq - L.seq - 1; }
    L.seq = seq;
  }

  function scheduleRetry() {
    if (L.retryTimer) { return; }
    L.retry++;
    const wait = Math.min(8000, Math.round(1000 * Math.pow(1.6, Math.min(4, L.retry - 1))));
    L.retryTimer = setTimeout(() => { L.retryTimer = 0; connect(); }, wait);
  }

  // 心跳：2s 一次。ts 用 Date.now()（服务端原样回传），但 RTT 用 performance.now 差值算，
  // 这样同一台机器上 0.x ms 也能显示，不会因为四舍五入成 0 而被当成"没通"。
  let pingSentAt = 0;
  setInterval(() => {
    if (L.ws && L.ws.readyState === 1) {
      pingSentAt = now();
      try { L.ws.send(JSON.stringify({ op: 'ping', ts: Date.now() })); } catch (e) { /* 忽略 */ }
    }
  }, 2000);

  document.addEventListener('visibilitychange', () => {
    if (document.visibilityState === 'visible') {
      L.lastHzAt = now();
      if (!L.ws || L.ws.readyState > 1) { connect(); }
    }
  });
  window.addEventListener('online', () => { if (!L.ws) { connect(); } });

  function linkAge() { return L.lastAt ? now() - L.lastAt : 1e9; }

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

  // 调试用：URL 带 ?force=ship / ?force=walk 时钉住视图，
  // 不传就跟游戏真实状态走（默认行为）
  const FORCE_VIEW = (function () {
    try {
      const f = new URLSearchParams(location.search).get('force');
      return f === 'ship' ? 2 : (f === 'walk' ? 1 : 0);
    } catch (e) { return 0; }
  })();

  function isShipOp(m) {
    return m === 2 || m === 3 || m === 4 || m === 5 || m === 6 || m === 7 || m === 8 || m === 9 || m === 11;
  }

  function resolveMode(t) {
    if (FORCE_VIEW) { M.stable = FORCE_VIEW; M.cand = FORCE_VIEW; M.since = t; return FORCE_VIEW; }
    const gameState = gn(P.gameState, 0);
    const loco = gn(P.loco, 0);
    const role = gn(P.crewRole, 0);
    const op = gn(P.opMode, 0);
    const hasShip = gs(P.shipName, '') !== '';

    let want;
    if (gameState !== 3) { want = 0; }
    else if (loco === 3 && isShipOp(op)) { want = 2; }
    else if (loco === 3 && role === 1) { want = 2; }
    else if (loco === 3 && hasShip) { want = 2; }
    else { want = 1; }

    if (want === M.stable) { M.cand = want; M.since = t; return M.stable; }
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

  function masterWord() {
    return gb(P.pwEng, true) || gb(P.pwWpn, true) ? '运转' : '停机';
  }

  // 机翼变形：transformation 只在带变形机构的船上才上报，缺失时用本地记忆兜底（同 App）
  let wingLocal = false;
  let headOut = false;

  function deployed(v) { return v === 2 || v === 3; }

  function wingWord() {
    const v = gn(P.transform, 0);
    if (v === 1) { return '收起'; }
    if (v === 2) { return '展开中'; }
    if (v === 3) { return '展开'; }
    if (v === 4) { return '收起中'; }
    return wingLocal ? '展开' : '收起';
  }

  /** 同 App 的 activeOf()：真实状态优先，机械件用本地记忆兜底 */
  function activeOf(id) {
    if (id === 'v_toggle_landing_system') { return deployed(gn(P.gear, 0)); }
    if (id === 'v_toggle_all_doors') { return gn(P.doors, 2) === 1; }
    if (id === 'v_transform_cycle') {
      const v = gn(P.transform, 0);
      return v >= 1 ? deployed(v) : wingLocal;
    }
    if (id === 'v_lights') { return gb(P.lights, false); }
    if (id === 'v_ifcs_vector_decoupling_toggle') { return gb(P.coupled, false); }
    if (id === 'v_power_toggle') { return gb(P.pwWpn, true) && gb(P.pwShd, true); }
    if (id === 'v_power_toggle_thrusters') { return gb(P.pwEng, true); }
    if (id === 'v_set_mining_mode') { return headOut; }
    return false;
  }

  // ================================================================ 指令

  function fire(action, arg, opts) {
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
    pending.set(id, { action: action, label: o.label || '', okText: o.okText || '', at: now() });
    return true;
  }

  function onAck(f) {
    const rec = pending.get(f.id);
    if (rec) { pending.delete(f.id); }
    const name = rec ? (rec.label || rec.action) : (f.id || '动作');
    if (f.ok) {
      flash = rec && rec.okText ? rec.okText : ('已发送 · ' + name);
      toast(flash);
    } else {
      flash = (f.err || '动作失败') + (name ? (' · ' + name) : '');
      toast(flash, true);
    }
  }

  setInterval(() => {
    const t = now();
    pending.forEach((rec, id) => {
      if (t - rec.at > 1200) {
        pending.delete(id);
        toast('动作无回执 · ' + (rec.label || rec.action), true);
      }
    });
  }, 500);

  // ================================================================ toast / 状态行

  let flash = '';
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

  // ================================================================ 顶栏

  function renderTop(mode, ls) {
    const pill = $('modePill');

    pill.className = 'pill';
    if (ls === 'off' || ls === 'conn') { pill.classList.add('offline'); }
    else if (ls === 'stale') { pill.classList.add('stale'); }
    else if (ls === 'lost') { pill.classList.add('lost'); }

    let text;
    if (ls === 'off') { text = '未连接'; }
    else if (ls === 'conn') { text = '连接中'; }
    else if (ls === 'lost') { text = '信号中断'; }
    else if (mode === 2) { text = '飞船模式'; }
    else if (mode === 1) { text = '步行模式'; }
    else { text = '待进入游戏'; }

    setTxt($('modeLabel'), text);
    setCls($('bridge'), 'bad', ls === 'off' || ls === 'lost');
    const sub = mode === 2 ? subLabel() : '';
    setTxt($('modeSub'), sub);

    setCls(pill, 'shipmode', mode === 2);
    setCls(pill, 'walkmode', mode === 1);

    if (mode === 2) {
      setTxt($('ringTag'), '飞行 · FLIGHT');
      setTxt($('note'), gn(P.qt, 0) ? ('量子 ' + (QT_TX[gn(P.qt, 0)] || '—')) : '');
      setTxt($('masterWord'), masterWord());
      setTxt($('shipName'), gs(P.shipName, ''));
    } else {
      setTxt($('ringTag'), '步行 · ON FOOT');
      setTxt($('note'), '');
      setTxt($('masterWord'), '');
      setTxt($('shipName'), '');
    }

    // 延迟三柱（App 也只报三级，不报数字）
    const r = L.rtt;
    const lv = r < 0 ? 0 : (r < 60 ? 1 : (r < 150 ? 2 : 3));
    const bars = $('lagBars');
    bars.className = 'bars' + (lv ? ' lv' + lv : '');

    // 链路文字 + 频率
    const lt = $('linkText');
    let ltxt = '离线', lcls = '';
    if (ls === 'on') { ltxt = '已连接'; lcls = 'on'; }
    else if (ls === 'stale') { ltxt = '延迟偏高'; lcls = 'stale'; }
    else if (ls === 'lost') { ltxt = '数据中断'; lcls = 'lost'; }
    else if (ls === 'conn') { ltxt = '连接中'; }
    setTxt(lt, ltxt);
    lt.className = 'lk' + (lcls ? ' ' + lcls : '');
    setTxt($('lHz'), (L.rxHz || 0) + ' Hz');
  }

  // ================================================================ 飞行：10 格外壳

  const ui = { tiles: {} };
  let cw = 0, ch = 0;          // 操控台尺寸（CSS 像素）
  let mfdDirty = true;

  /** 按 ControlPanel.slots() 的比例算十个格子的像素位置 */
  function slots(w, h) {
    const colW = w * 0.278;
    const topW = w * 0.442;
    const topH = h * 0.235;
    const tailH = h * 0.205;
    const tailIn = w * 0.055;
    const colTop = topH;
    const colH = (h - topH) / 3;
    const cx = w / 2;
    return [
      { x: 0, y: 0, w: topW, h: topH },
      { x: 0, y: colTop, w: colW, h: colH },
      { x: 0, y: colTop + colH, w: colW, h: colH },
      { x: 0, y: colTop + colH * 2, w: colW, h: h - colTop - colH * 2 },
      { x: w - topW, y: 0, w: topW, h: topH },
      { x: w - colW, y: colTop, w: colW, h: colH },
      { x: w - colW, y: colTop + colH, w: colW, h: colH },
      { x: w - colW, y: colTop + colH * 2, w: colW, h: h - colTop - colH * 2 },
      { x: colW, y: h - tailH, w: cx - tailIn - colW, h: tailH },
      { x: cx + tailIn, y: h - tailH, w: w - colW - cx - tailIn, h: tailH }
    ];
  }

  /** 切角多边形：kind 1 切右下 / 2 切左下 / 3 切右上 / 4 切左上 */
  function cutPath(kind, w, h, c) {
    const cc = Math.max(0, Math.min(c, Math.min(w, h) * 0.5));
    if (kind === 1) { return 'polygon(0 0, 100% 0, 100% ' + (h - cc) + 'px, ' + (w - cc) + 'px 100%, 0 100%)'; }
    if (kind === 2) { return 'polygon(0 0, 100% 0, 100% 100%, ' + cc + 'px 100%, 0 ' + (h - cc) + 'px)'; }
    if (kind === 3) { return 'polygon(0 0, ' + (w - cc) + 'px 0, 100% ' + cc + 'px, 100% 100%, 0 100%)'; }
    if (kind === 4) { return 'polygon(' + cc + 'px 0, 100% 0, 100% 100%, 0 100%, 0 ' + cc + 'px)'; }
    return 'polygon(0 0, 100% 0, 100% 100%, 0 100%)';
  }

  /** 格子内部结构照 App 的 shellTile：小方点 + 英文小标（顶）/ 主名 + 状态小字（底）/ 2px 底线 */
  function buildTiles() {
    const layer = $('tileLayer');
    layer.innerHTML = '';
    ui.tiles = {};
    TILES.forEach((d) => {
      const b = document.createElement('button');
      b.type = 'button';
      b.className = 'tile k' + d.kind;

      const f = document.createElement('span');
      f.className = 'tf';

      const head = document.createElement('span');
      head.className = 'thead';
      const dot = document.createElement('i');
      dot.className = 'dot';
      const en = document.createElement('em');
      en.className = 'en';
      en.textContent = d.en;
      head.appendChild(dot);
      head.appendChild(en);

      const main = document.createElement('span');
      main.className = 'tmain';
      const cn = document.createElement('b');
      cn.className = 'cn';
      cn.textContent = d.cn;
      const sub = document.createElement('em');
      sub.className = 'sub';
      main.appendChild(cn);
      main.appendChild(sub);

      const bar = document.createElement('i');
      bar.className = 'bar';

      f.appendChild(head);
      f.appendChild(main);
      f.appendChild(bar);
      b.appendChild(f);

      // 触屏优先：pointerdown 立即响应。手机浏览器里 click 可能被横向手势、
      // 双击缩放延迟或页面滚动判成 pointercancel 后吞掉，按下即触发才稳。
      const act = () => {
        if (d.ping) { doPing(b); return; }
        if (d.a === 'v_transform_cycle') { wingLocal = !wingLocal; }
        if (d.a === 'v_set_mining_mode') { headOut = true; }
        if (fire(d.a, 0, { label: d.cn })) {
          b.classList.add('flash');
          setTimeout(() => b.classList.remove('flash'), 560);
        }
      };
      let lastAct = -1e9;
      const once = () => {
        const t = now();
        if (t - lastAct < 260) { return; }   // pointerdown 与随后的 click 只算一次
        lastAct = t;
        act();
      };
      b.addEventListener('pointerdown', (e) => {
        if (e.button && e.button !== 0) { return; }
        once();
      });
      b.addEventListener('click', (e) => {
        e.preventDefault();
        once();                              // 键盘 Enter/Space 走这里
      });
      layer.appendChild(b);
      ui.tiles[d.a] = { btn: b, sub: sub, cn: d.cn, en: d.en, ping: !!d.ping, def: d };
    });
  }

  function layoutTiles() {
    const deck = $('vShip');
    const w = deck.clientWidth;
    const h = deck.clientHeight;
    if (w <= 0 || h <= 0) { return; }
    if (Math.abs(w - cw) < 1 && Math.abs(h - ch) < 1) { return; }
    cw = w; ch = h;

    // App 传的是 s.w - 1 / s.h - 1：格子之间留 1px 缝，靠缝显示卡片底
    const s = slots(w, h);
    TILES.forEach((d, i) => {
      const t = ui.tiles[d.a];
      if (!t) { return; }
      const g = s[i];
      const bw = Math.max(2, g.w - 1);
      const bh = Math.max(2, g.h - 1);
      const c = Math.min(56, Math.min(bw, bh) * 0.52);
      const el = t.btn;
      el.style.left = g.x + 'px';
      el.style.top = g.y + 'px';
      el.style.width = bw + 'px';
      el.style.height = bh + 'px';
      el.style.setProperty('--cut', cutPath(d.kind, bw, bh, c));
      el.style.setProperty('--cut-in', cutPath(d.kind, bw - 1.6, bh - 1.6, c - 1));

      // 字号跟着格子走（App 是 h > 80 用 16px，否则 13px），窄格再压一档防截断
      let fs = bh > 80 ? 16 : (bh > 56 ? 13 : 11);
      if (bw < 110) { fs = Math.min(fs, 12); }
      el.style.setProperty('--cn-fs', fs + 'px');
      el.style.setProperty('--sub-fs', (fs >= 16 ? 8 : 7) + 'px');
      el.classList.toggle('flat', bh < 56);
    });

    mfdDirty = true;
    drawMfd();
  }

  // ================================================================ 飞行：圆盘绘制

  function mfdCtx() {
    const cv = $('mfd');
    if (!cv) { return null; }
    const dpr = Math.min(2.5, window.devicePixelRatio || 1);
    const w = Math.max(1, Math.round(cw * dpr));
    const h = Math.max(1, Math.round(ch * dpr));
    if (cv.width !== w || cv.height !== h) { cv.width = w; cv.height = h; }
    const ctx = cv.getContext('2d');
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    return ctx;
  }

  const C_SHIP = '#39D3FF';
  const C_SHIP_DIM = '#14546A';
  const C_LINE = '#1E2A36';
  const C_TEXT = '#D7E3EE';
  const C_DIM = '#6B7C8F';
  const C_OK = '#3DDC97';
  const C_WARN = '#F5C542';
  const C_BAD = '#FF5C5C';
  const C_OFF = '#26313C';

  function annLevel(v) {
    if (v === 1) { return 1; }
    if (v === 3 || v === 4) { return 2; }
    if (v === 5 || v === 6) { return 3; }
    return 0;
  }

  // 几何：全部照 ControlPanel 的 circR / shRx / triR / drawLadder 参数，
  // 一字不改地搬过来，网页与 App 才是同一张面板而不是"差不多"。
  function geo() {
    const circR = Math.min(ch * 0.285, cw * 0.118);
    return {
      cx: cw / 2,
      cy: ch / 2,
      circR: circR,                                // 三角触摸区半径
      diskR: Math.min(ch * 0.245, cw * 0.098),     // 中心圆半径（比护盾环小一档）
      shR: circR + 12,                             // 护盾环半轴
      triR: circR * 0.66
    };
  }

  const TAU = Math.PI * 2;

  // ---------- 护盾：四面各一叠同心弧，厚度=剩余量，不写数字 ----------

  function faceCount() {
    const n = Math.round(gn(P.shieldN, 1));
    return (n === 1 || n === 2) ? n : 4;
  }

  function faceVal(i) {
    return clamp01(gn(P.shieldFaces + i, gn(P.shield, 0)));
  }

  /** 面序 0 前 1 后 2 左 3 右；canvas 的 y 朝下，90° 指下方，故「前」= 238°~302° */
  function faceA0(n, i) {
    if (n === 2) { return i === 0 ? 202 : 22; }
    return [238, 58, 148, 328][i];
  }

  function faceA1(n, i) {
    if (n === 2) { return i === 0 ? 338 : 158; }
    return [302, 122, 212, 392][i];
  }

  function faceName(i) { return ['前', '后', '左', '右'][i]; }

  function faceColor(v) {
    if (v < 0.12) { return C_BAD; }
    if (v < 0.3) { return C_WARN; }
    return C_SHIP;
  }

  function faceLayers(v) {
    const x = clamp01(v);
    if (x <= 0.004) { return 0; }
    return Math.max(1, Math.ceil(x * 5));
  }

  function drawShield(ctx, g) {
    const n = faceCount();
    let top = 0;
    for (let i = 0; i < n; i++) { const v = faceVal(i); if (v > top) { top = v; } }
    // 护盾断电、或整体没充能：整层不画（App 也是直接 return，不留占位壳）
    if (!gb(P.pwShd, true) || top <= 0.004) { ctx.globalAlpha = 1; return; }

    for (let i = 0; i < n; i++) {
      const v = faceVal(i);
      const layers = faceLayers(v);
      const col = faceColor(v);
      const a0 = faceA0(n, i) * Math.PI / 180;
      const a1 = faceA1(n, i) * Math.PI / 180;
      for (let L = 0; L < layers; L++) {
        ctx.globalAlpha = 1 - L * 0.14;
        ctx.beginPath();
        if (n === 1) {
          ctx.arc(g.cx, g.cy, g.shR - L * 4, 0, TAU);
        } else {
          ctx.ellipse(g.cx, g.cy, g.shR - L * 4, g.shR - L * 4, 0, a0, a1);
        }
        ctx.strokeStyle = col;
        ctx.lineWidth = L === 0 ? 2.6 : 1.4;
        ctx.stroke();
      }
    }
    ctx.globalAlpha = 1;

    // 方位字：只标方向，不标数值
    ctx.textAlign = 'center';
    ctx.textBaseline = 'middle';
    ctx.font = '9px system-ui, sans-serif';
    for (let i = 0; i < n; i++) {
      const mid = (faceA0(n, i) + faceA1(n, i)) / 2 * Math.PI / 180;
      ctx.fillStyle = faceColor(faceVal(i));
      ctx.globalAlpha = 0.85;
      ctx.fillText(faceName(i), g.cx + (g.shR - 6) * Math.cos(mid), g.cy + (g.shR - 6) * Math.sin(mid));
    }
    ctx.globalAlpha = 1;
  }

  // ---------- 速度 / 加速度：贴护盾环外沿的梯形火炬柱，不铺大字 ----------

  function drawLadder(ctx, g, side, norm, cap, val) {
    const cells = 10;
    const inner = g.shR + 14;
    const pitch = Math.max(8, Math.min(12, ch * 0.036));
    const cellH = pitch * 0.55;
    const total = cells * pitch;
    const len = Math.max(14, Math.min(24, ch * 0.065));
    const lit = Math.round(clamp01(norm) * cells);
    const xIn = g.cx + side * inner;
    const xOut = g.cx + side * (inner + len);

    for (let k = 0; k < cells; k++) {
      const yc = g.cy + total / 2 - pitch * k - pitch / 2;
      const hIn = cellH * 0.30;
      const hOut = cellH * 0.55;
      ctx.beginPath();
      ctx.moveTo(xIn, yc - hIn);
      ctx.lineTo(xOut, yc - hOut);
      ctx.lineTo(xOut, yc + hOut);
      ctx.lineTo(xIn, yc + hIn);
      ctx.closePath();
      ctx.fillStyle = k < lit ? C_SHIP : 'rgba(30,57,211,0.10)';
      ctx.fill();
    }

    // 外侧细竖线收口，读起来像刻度轨
    ctx.beginPath();
    ctx.moveTo(xOut + side * 2, g.cy - total / 2);
    ctx.lineTo(xOut + side * 2, g.cy + total / 2);
    ctx.strokeStyle = C_LINE;
    ctx.lineWidth = 1;
    ctx.stroke();

    ctx.textAlign = 'center';
    ctx.textBaseline = 'alphabetic';
    ctx.font = '8px system-ui, sans-serif';
    ctx.fillStyle = C_DIM;
    ctx.fillText(cap, (xIn + xOut) / 2, g.cy - total / 2 - 6);
    ctx.font = '10px system-ui, sans-serif';
    ctx.fillStyle = C_TEXT;
    ctx.fillText(val, (xIn + xOut) / 2, g.cy + total / 2 + 13);
  }

  // ---------- 中心三角：三边固定，重心跟着电力权重走 ----------

  function triVerts(g) {
    return [
      [g.cx, g.cy - g.triR],                          // 上 = 武器
      [g.cx - g.triR * 0.866, g.cy + g.triR * 0.5],   // 左下 = 护盾
      [g.cx + g.triR * 0.866, g.cy + g.triR * 0.5]    // 右下 = 引擎
    ];
  }

  function drawTri(ctx, g) {
    const V = triVerts(g);
    const kx = WGT[0] * V[0][0] + WGT[1] * V[1][0] + WGT[2] * V[2][0];
    const ky = WGT[0] * V[0][1] + WGT[1] * V[1][1] + WGT[2] * V[2][1];
    const q = quotas();

    ctx.beginPath();
    ctx.moveTo(V[0][0], V[0][1]);
    ctx.lineTo(V[1][0], V[1][1]);
    ctx.lineTo(V[2][0], V[2][1]);
    ctx.closePath();
    ctx.strokeStyle = C_SHIP_DIM;
    ctx.lineWidth = 1;
    ctx.stroke();

    for (let i = 0; i < 3; i++) {
      const on = gb(PW[i].flag, true);
      ctx.beginPath();
      ctx.moveTo(kx, ky);
      ctx.lineTo(V[i][0], V[i][1]);
      // 线宽按本地权重，颜色按游戏回读的通断：亮青=通电，灰=已断电
      ctx.strokeStyle = on ? (q[i] >= 4 ? C_SHIP : '#8C39D3FF') : '#4A4F55';
      ctx.lineWidth = q[i] >= 4 ? 2 : 1;
      ctx.stroke();
    }

    // 顶点是 5×5 方点（App 用 fillRect 不画圆）
    for (let i = 0; i < 3; i++) {
      ctx.fillStyle = gb(PW[i].flag, true) ? C_SHIP : '#4A4F55';
      ctx.fillRect(V[i][0] - 2.5, V[i][1] - 2.5, 5, 5);
    }

    // 重心手柄
    ctx.beginPath();
    ctx.arc(kx, ky, 6, 0, TAU);
    ctx.fillStyle = 'rgba(51,57,211,0.20)';
    ctx.fill();
    ctx.strokeStyle = C_SHIP;
    ctx.lineWidth = 2;
    ctx.stroke();

    // 三路配额字：App 是 ArkUI 的 Text 叠层（锚点在文本框左上角），
    // canvas 用 middle 基线，所以纵向下压约半个字高才对得上
    ctx.font = '9px system-ui, sans-serif';
    ctx.textBaseline = 'middle';
    ctx.textAlign = 'center';
    const items = [
      { t: gb(PW[0].flag, true) ? '武器 ' + q[0] : '武器 断', x: g.cx, y: V[0][1] + 15, i: 0 },
      { t: gb(PW[1].flag, true) ? '护盾 ' + q[1] : '护盾 断', x: g.cx - g.triR * 0.44, y: g.cy - g.triR * 0.26, i: 1 },
      { t: gb(PW[2].flag, true) ? '引擎 ' + q[2] : '引擎 断', x: g.cx + g.triR * 0.44, y: g.cy - g.triR * 0.26, i: 2 }
    ];
    items.forEach((it) => {
      const on = gb(PW[it.i].flag, true);
      ctx.fillStyle = on ? (WGT[it.i] > 0.4 ? C_SHIP : C_DIM) : '#5A6068';
      ctx.fillText(it.t, it.x, it.y);
    });
  }

  function drawMfd() {
    const ctx = mfdCtx();
    if (!ctx || cw <= 0 || ch <= 0) { return mfdDirty = false; }
    const g = geo();
    ctx.clearRect(0, 0, cw, ch);

    // 1) 中心圆盘：底 + 一圈细内环 + 24 条刻度
    const r = g.diskR;
    ctx.beginPath();
    ctx.arc(g.cx, g.cy, r, 0, TAU);
    ctx.fillStyle = '#080C11';
    ctx.fill();
    ctx.strokeStyle = C_SHIP_DIM;
    ctx.lineWidth = 1.5;
    ctx.stroke();

    ctx.beginPath();
    ctx.arc(g.cx, g.cy, r - 7, 0, TAU);
    ctx.strokeStyle = 'rgba(57,211,255,0.125)';
    ctx.lineWidth = 1;
    ctx.stroke();

    for (let k = 0; k < 24; k++) {
      const ang = k * Math.PI / 12;
      const len = k % 6 === 0 ? 7 : 3;
      ctx.beginPath();
      ctx.moveTo(g.cx + (r - 1) * Math.cos(ang), g.cy + (r - 1) * Math.sin(ang));
      ctx.lineTo(g.cx + (r - 1 - len) * Math.cos(ang), g.cy + (r - 1 - len) * Math.sin(ang));
      ctx.strokeStyle = k % 6 === 0 ? C_SHIP_DIM : C_LINE;
      ctx.lineWidth = 1;
      ctx.stroke();
    }

    // 2) 护盾膜
    drawShield(ctx, g);

    // 3) 速度 / 加速度火炬（左 SPD，右 ACC，都是贴环的小柱不是大字）
    const spd = gn(P.speed, 0);
    const acc = gn(P.accel, 0);
    drawLadder(ctx, g, -1, spd / 300, 'SPD', isNum(D.n.get(P.speed)) ? String(Math.round(spd)) : '--');
    drawLadder(ctx, g, 1, Math.abs(acc) / 40, 'ACC', isNum(D.n.get(P.accel)) ? ((acc >= 0 ? '+' : '') + acc.toFixed(1)) : '--');

    // 4) 三角分电
    drawTri(ctx, g);

    mfdDirty = false;
  }

  // ================================================================ 飞行：三角交互（点按分电 / 长按 PING）

  let triDownAt = 0;
  let triDownX = 0;
  let triDownY = 0;
  let triMoved = false;
  let triHoldFired = false;
  let triTimer = 0;

  function triGeom() {
    const g = geo();
    return { cx: g.cx, cy: g.cy, R: g.diskR, triR: g.triR };
  }

  /** 点在三角内 → 返回 0/1/2（武器/护盾/引擎），否则 -1 */
  function triZone(px, py) {
    const g = triGeom();
    const dx = px - g.cx;
    const dy = py - g.cy;
    const d = Math.sqrt(dx * dx + dy * dy);
    if (d > g.triR * 1.05) { return -1; }
    const ang = Math.atan2(dy, dx) * 180 / Math.PI;   // -180..180
    // 顶点方向：上 = -90，左下 = 150，右下 = 30
    const dirs = [-90, 150, 30];
    let best = 0, bestD = 999;
    for (let i = 0; i < 3; i++) {
      let diff = Math.abs(ang - dirs[i]);
      if (diff > 180) { diff = 360 - diff; }
      if (diff < bestD) { bestD = diff; best = i; }
    }
    return best;
  }

  function bindTriangle() {
    const deck = $('vShip');

    deck.addEventListener('pointerdown', (e) => {
      if (e.target.closest && e.target.closest('.tile')) { return; }
      triDownAt = now();
      triDownX = e.clientX;
      triDownY = e.clientY;
      triMoved = false;
      triHoldFired = false;
      if (triTimer) { clearInterval(triTimer); }
      triTimer = setInterval(() => {
        if (!triMoved && !triHoldFired && now() - triDownAt >= LONG_MS) {
          triHoldFired = true;
          doPing(null);
        }
      }, 120);
    });

    deck.addEventListener('pointermove', (e) => {
      if (!triDownAt) { return; }
      const dx = e.clientX - triDownX;
      const dy = e.clientY - triDownY;
      if (dx * dx + dy * dy > 64) { triMoved = true; }
    });

    deck.addEventListener('pointerup', (e) => {
      const down = triDownAt;
      triDownAt = 0;
      if (triTimer) { clearInterval(triTimer); triTimer = 0; }
      if (!down || triMoved || triHoldFired) { return; }
      if (now() - down > LONG_MS) { return; }
      if (e.target.closest && e.target.closest('.tile')) { return; }

      const r = deck.getBoundingClientRect();
      const px = e.clientX - r.left;
      const py = e.clientY - r.top;
      const z = triZone(px, py);
      if (z < 0) { return; }

      const p = PW[z];
      const on = gb(p.flag, true);
      if (fire(on ? p.off : p.on, 0, { label: p.cn + (on ? ' 断电' : ' 通电') })) {
        toast(p.cn + (on ? ' 断电' : ' 通电'));
      }
    });

    deck.addEventListener('pointercancel', () => {
      triDownAt = 0;
      if (triTimer) { clearInterval(triTimer); triTimer = 0; }
    });
  }

  // ================================================================ PING

  let pingUntil = 0;

  function ripple() {
    const box = $('pingFx');
    if (!box) { return; }
    box.innerHTML = '';
    for (let i = 0; i < 3; i++) {
      const r = document.createElement('div');
      r.className = 'ring';
      box.appendChild(r);
    }
    setTimeout(() => { box.innerHTML = ''; }, 1600);
  }

  function doPing(btn) {
    const t = now();
    if (t < pingUntil) {
      toast('PING 冷却 ' + ((pingUntil - t) / 1000).toFixed(1) + 's');
      return;
    }
    pingUntil = t + PING_CD;
    ripple();
    // 系统开了「减少动态效果」时 CSS 会把 ripple 动画整个关掉，
    // 这里补一层不依赖 animation 的边框亮起，保证点下去一定看得见反应
    const deck = $('vShip');
    if (deck) {
      deck.classList.add('ping-hit');
      setTimeout(() => deck.classList.remove('ping-hit'), 240);
    }
    if (btn) {
      btn.classList.add('flash');
      setTimeout(() => btn.classList.remove('flash'), 600);
    }
    fire('v_invoke_ping', 0, { label: 'PING', okText: 'PING 回波 · 已触发' });
    if (navigator.vibrate) { try { navigator.vibrate(30); } catch (e) { /* 忽略 */ } }
  }

  // ================================================================ 飞行：状态刷新

  function renderShip() {
    // 外壳按钮的状态小字
    TILES.forEach((d) => {
      const t = ui.tiles[d.a];
      if (!t) { return; }
      let txt = '';
      try { txt = d.sub ? d.sub() : ''; } catch (e) { txt = ''; }
      setTxt(t.sub, txt);
      setCls(t.btn, 'on', activeOf(d.a));
    });

    // PING 冷却：状态字换成秒数，点下去就有反应；中继断了直接写「离线」，别让人以为点了没反应
    const pt = ui.tiles['v_invoke_ping'];
    if (pt) {
      const left = pingUntil - now();
      setCls(pt.btn, 'on', left > 0);
      setTxt(pt.sub, left > 0 ? (left / 1000).toFixed(1) + 's' : (linkState() === 'on' ? '声呐' : '离线'));
    }

    mfdDirty = true;
  }

  // ================================================================ 步行：同心环

  function ringCtx() {
    const cv = $('ringCv');
    if (!cv) { return null; }
    const box = cv.parentElement;
    const w = Math.max(1, box.clientWidth);
    const h = Math.max(1, box.clientHeight);
    const dpr = Math.min(2.5, window.devicePixelRatio || 1);
    if (cv.width !== Math.round(w * dpr) || cv.height !== Math.round(h * dpr)) {
      cv.width = Math.round(w * dpr);
      cv.height = Math.round(h * dpr);
    }
    const ctx = cv.getContext('2d');
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    return { ctx: ctx, w: w, h: h, box: box };
  }

  /** 0 安全 / 1 注意 / 2 危险 / 3 危机 —— 阈值与 App NormalMode.level() 逐条一致 */
  function level() {
    const hp = gauge(P.hpCur, P.hpMax);
    const o2 = gauge(P.oxCur, P.oxMax);
    const hu = gn(P.hunger, 1);
    const th = gn(P.thirst, 1);
    const rad = gn(P.rad, 0);
    const intox = gn(P.intox, 0);
    const press = gn(P.pressure, 1);
    const hr = gn(P.heart, 72);
    const bt = gn(P.bodyTemp, 36.6);
    let lv = 0;
    if (hp < 0.7 || o2 < 0.7 || hu < 0.3 || th < 0.3 || rad > 0.01 ||
      intox >= 1 || press < 0.95 || hr > 120) { lv = 1; }
    if (hp < 0.4 || o2 < 0.4 || rad >= 0.1 || press < 0.6 ||
      bt < 35 || bt > 39 || intox >= 2) { lv = 2; }
    if (hp < 0.2 || o2 < 0.2 || rad >= 0.5 || press < 0.2 ||
      bt < 33 || bt > 40.5 || intox >= 3) { lv = 3; }
    return lv;
  }

  function levelWord() {
    const lv = level();
    if (lv === 3) { return '危急'; }
    if (lv === 2) { return '危险'; }
    if (lv === 1) { return '注意'; }
    return '安全';
  }

  function levelColor() {
    const lv = level();
    if (lv === 3) { return C_BAD; }
    if (lv === 2) { return '#FF7A3D'; }
    if (lv === 1) { return C_WARN; }
    return C_OK;
  }

  /** HP 主环色：<0.3 红 / <0.6 橙 / 其余绿 */
  function hpColor() {
    const r = gauge(P.hpCur, P.hpMax);
    if (r < 0.3) { return C_BAD; }
    if (r < 0.6) { return '#FF7A3D'; }
    return C_OK;
  }

  function drawRing() {
    const r = ringCtx();
    if (!r) { return; }
    const ctx = r.ctx;
    const cx = r.w / 2;
    const cy = r.h / 2;
    // 与 App NormalMode.draw() 一致：R = min(w,h) * 0.44，刻度/辐射弧都挂在 R 上
    const R = Math.min(r.w, r.h) * 0.44;

    // 中心大字：App 固定 40vp，相对环半径约 0.25R；面板缩小时按环等比缩，才不会压住等级字
    if (r.box) {
      const fz = Math.max(20, Math.round(R * 0.32));
      if (r.box.__fz !== fz) {
        r.box.style.setProperty('--hp-size', fz + 'px');
        r.box.__fz = fz;
      }
    }
    ctx.clearRect(0, 0, r.w, r.h);

    const hp = gauge(P.hpCur, P.hpMax);
    const ox = gauge(P.oxCur, P.oxMax);
    const hu = gauge(P.hunger, P.hungerMax);
    const th = gauge(P.thirst, P.thirstMax);
    const li = { lv: level() };
    const rad = gn(P.rad, 0);

    // 底盘 + 72 条刻度（每 6 条一根长刻度）
    ctx.beginPath();
    ctx.arc(cx, cy, R * 1.06, 0, Math.PI * 2);
    ctx.strokeStyle = '#101820';
    ctx.lineWidth = 1;
    ctx.stroke();

    for (let i = 0; i < 72; i++) {
      const a = (Math.PI * 2 * i) / 72 - Math.PI / 2;
      const long = i % 6 === 0;
      const r1 = R * (long ? 1.02 : 1.045);
      const r2 = R * 1.065;
      ctx.beginPath();
      ctx.moveTo(cx + Math.cos(a) * r1, cy + Math.sin(a) * r1);
      ctx.lineTo(cx + Math.cos(a) * r2, cy + Math.sin(a) * r2);
      ctx.strokeStyle = long ? '#1E3140' : '#141E26';
      ctx.lineWidth = long ? 1.4 : 1;
      ctx.stroke();
    }

    // 四层体征环：半径 1 / 0.86 / 0.72 / 0.59，宽度 9 / 7 / 5 / 4
    const rings = [
      { v: hp, c: hpColor(), w: 9, r: R },
      { v: ox, c: '#39D3FF', w: 7, r: R * 0.86 },
      { v: hu, c: '#C79A4B', w: 5, r: R * 0.72 },
      { v: th, c: '#8B7BE8', w: 4, r: R * 0.59 }
    ];
    rings.forEach((ring) => {
      ctx.beginPath();
      ctx.arc(cx, cy, ring.r, 0, Math.PI * 2);
      ctx.strokeStyle = '#141C24';
      ctx.lineWidth = ring.w;
      ctx.stroke();
      if (ring.v > 0.001) {
        ctx.beginPath();
        ctx.arc(cx, cy, ring.r, -Math.PI / 2, -Math.PI / 2 + Math.PI * 2 * clamp01(ring.v));
        ctx.strokeStyle = ring.c;
        ctx.lineWidth = ring.w;
        ctx.lineCap = 'butt';
        ctx.stroke();
      }
    });

    // 辐射环：rad>0.001 时最外圈按 rad/0.5 比例出弧
    if (rad > 0.001) {
      const pr = clamp01(rad / 0.5);
      ctx.beginPath();
      ctx.arc(cx, cy, R * 1.12, -Math.PI / 2, -Math.PI / 2 + Math.PI * 2 * pr);
      ctx.strokeStyle = li.lv >= 2 ? C_BAD : C_WARN;
      ctx.lineWidth = 3;
      ctx.stroke();
    }

    // 危险级：环内压一层径向红光
    if (li.lv >= 2) {
      const g = ctx.createRadialGradient(cx, cy, 0, cx, cy, R);
      g.addColorStop(0, 'rgba(255,60,60,0.16)');
      g.addColorStop(1, 'rgba(255,60,60,0)');
      ctx.fillStyle = g;
      ctx.beginPath();
      ctx.arc(cx, cy, R, 0, Math.PI * 2);
      ctx.fill();
    }
  }

  // ================================================================ 步行：状态刷新

  function setVital(key, r) {
    const box = document.querySelector('.vbar[data-k="' + key + '"]');
    if (!box) { return; }
    const fill = box.querySelector('.track b');
    const val = box.querySelector('.vb b');
    setVar(fill, 'width', (clamp01(r) * 100).toFixed(0) + '%');
    setTxt(val, Math.round(clamp01(r) * 100).toString());
    setCls(box, 'warn', r < 0.55 && r >= 0.25);
    setCls(box, 'bad', r < 0.25);
  }

  function issues() {
    const out = [];
    const hp = gauge(P.hpCur, P.hpMax);
    const ox = gauge(P.oxCur, P.oxMax);
    const hu = gn(P.hunger, 1);
    const th = gn(P.thirst, 1);
    const rad = gn(P.rad, 0);
    const press = gn(P.pressure, 1);
    const intox = gn(P.intox, 0);
    const hr = gn(P.heart, 72);
    const bt = gn(P.bodyTemp, 36.6);
    if (ox < 0.5) { out.push('缺氧 ' + Math.round(ox * 100) + '%'); }
    if (hp < 0.6) { out.push('失血 ' + Math.round(hp * 100) + '%'); }
    if (th < 0.3) { out.push('脱水'); }
    if (hu < 0.3) { out.push('饥饿'); }
    if (bt < 35) { out.push('失温 ' + fmt(bt, 1) + '°C'); }
    else if (bt > 38.5) { out.push('发热 ' + fmt(bt, 1) + '°C'); }
    if (rad > 0.01) { out.push('辐射 ' + fmt(rad, 2)); }
    if (press < 0.6) { out.push('失压 ' + fmt(press, 2) + 'atm'); }
    if (intox >= 1) { out.push(intox === 1 ? '微醺' : (intox === 2 ? '醉酒' : '中毒')); }
    if (!gb(P.breathable, true)) { out.push('大气不可呼吸'); }
    if (hr > 120) { out.push('心率过速'); }
    if (gn(P.crime, 0) >= 1) { out.push('犯罪 ' + gn(P.crime, 0) + ' 级'); }
    return out;
  }

  function headline() {
    const lv = level();
    if (lv === 0) { return ''; }
    const list = issues();
    if (list.length === 0) { return levelWord(); }
    return levelWord() + ' · ' + list[0];
  }

  /** 合同倒计时：与 App countdown() 同样的口径 */
  function countdown() {
    const end = gn(P.cEnd, 0);
    if (end <= 0) { return ''; }
    const left = end - Date.now();
    if (left <= 0) { return '已超时'; }
    const min = Math.floor(left / 60000);
    if (min >= 60) { return Math.floor(min / 60) + ' 小时 ' + (min % 60) + ' 分'; }
    return min + ' 分';
  }

  function renderNormal() {
    setVital('hp', gauge(P.hpCur, P.hpMax));
    setVital('ox', gauge(P.oxCur, P.oxMax));
    setVital('food', gauge(P.hunger, P.hungerMax));
    setVital('water', gauge(P.thirst, P.thirstMax));

    const temp = isNum(D.n.get(P.bodyTemp)) ? gn(P.bodyTemp, 0) : null;
    setTxt($('wTemp'), temp === null ? '—' : fmt(temp, 1) + '°C');
    setCls($('wTemp'), 'bad', temp !== null && (temp < 35 || temp > 38.5));

    const hr = isNum(D.n.get(P.heart)) ? gn(P.heart, 0) : null;
    setTxt($('wHeart'), hr === null ? '—' : Math.round(hr) + ' bpm');
    setCls($('wHeart'), 'bad', hr !== null && hr > 120);

    const hp = gauge(P.hpCur, P.hpMax);
    const li = { lv: level(), word: levelWord(), color: levelColor() };
    setTxt($('wHp'), isNum(D.n.get(P.hpCur)) ? Math.round(hp * 100).toString() : '—');
    $('wHp').style.color = li.color;
    const lvEl = $('wLevel');
    setTxt(lvEl, li.word);
    lvEl.style.color = li.color;

    // 状态标签
    const box = $('wTags');
    const list = issues();
    const key = list.join('|') || 'OK';
    if (box.__k !== key) {
      box.__k = key;
      box.innerHTML = '';
      if (list.length === 0) {
        const s = document.createElement('span');
        s.className = 'ok';
        s.textContent = '体征稳定';
        box.appendChild(s);
      } else {
        list.forEach((txt) => {
          const s = document.createElement('span');
          s.className = li.lv >= 2 ? 'bad' : 'warn';
          s.textContent = txt;
          box.appendChild(s);
        });
      }
    }

    // 体征异常卡：无异常显示 OK 无异常项，否则逐条 ▲
    const ib = $('wIssues');
    if (ib.__k !== key) {
      ib.__k = key;
      ib.innerHTML = '';
      if (list.length === 0) {
        const s = document.createElement('span');
        s.className = 'ok';
        s.textContent = 'OK 无异常项';
        ib.appendChild(s);
      } else {
        list.forEach((txt) => {
          const s = document.createElement('span');
          if (li.lv >= 2) { s.className = 'bad'; }
          s.textContent = '▲ ' + txt;
          ib.appendChild(s);
        });
      }
    }

    // 红光告警边（level>=1 才亮）
    const glow = $('wGlow');
    if (glow) {
      const gk = 'lv' + (li.lv >= 2 ? 2 : (li.lv >= 1 ? 1 : 0));
      if (glow.__k !== gk) {
        glow.__k = gk;
        glow.className = 'walk-glow ' + (li.lv >= 2 ? 'lv2' : (li.lv >= 1 ? 'lv1' : ''));
      }
    }

    // 头顶一行
    setTxt($('wSystem'), gs(P.locPrefix + '0' + P.locSuffix, '—'));
    let place = '—';
    for (let i = 0; i < 6; i++) {
      const nm = gs(P.locPrefix + i + P.locSuffix, '');
      if (nm) { place = nm.split('\n')[0]; }
    }
    setTxt($('wPlace'), place);

    const juris = gs(P.jurisdiction, '—');
    const jc = $('wJuris');
    setTxt(jc, juris);
    const arm = gb(P.armistice, false);
    // 与 App 顶条同色规则：停战区=OK / 无政府=WARN / 其他有政府=SHIP
    setCls(jc, 'ok', arm);
    setCls(jc, 'gov', !arm && juris === '无政府');

    setTxt($('wArmistice'), arm ? '停战区' : '非停战区');

    const br = gb(P.breathable, true);
    const air = $('wAir');
    setTxt(air, br ? '大气可呼吸' : '大气不可呼吸');
    setCls(air, 'ok', br);
    setCls(air, 'bad', !br);

    const alertEl = $('wAlert');
    if (li.lv >= 1) {
      setTxt(alertEl, '⚠ ' + headline());
      setCls(alertEl, 'hot', li.lv >= 2);
    } else {
      setTxt(alertEl, '');
      setCls(alertEl, 'hot', false);
    }

    setTxt($('wPlayer'), gs(P.player, '—'));

    // 右列
    setTxt($('wExtTemp'), isNum(D.n.get(P.extTemp)) ? fmt(gn(P.extTemp, 0), 1) + '°C' : '—');
    setTxt($('wPressure'), isNum(D.n.get(P.pressure)) ? fmt(gn(P.pressure, 0), 2) + ' atm' : '—');
    setCls($('wPressure'), 'bad', isNum(D.n.get(P.pressure)) && gn(P.pressure, 0) < 0.6);

    const rad = isNum(D.n.get(P.rad)) ? gn(P.rad, 0) : null;
    setTxt($('wRad'), rad === null ? '—' : fmt(rad, 3));
    setCls($('wRad'), 'bad', rad !== null && rad >= 0.5);
    setCls($('wRad'), 'warn', rad !== null && rad > 0.01 && rad < 0.5);

    setTxt($('wGravity'), isNum(D.n.get(P.gravity)) ? fmt(gn(P.gravity, 0), 2) + ' g' : '—');
    setTxt($('wIntox'), isNum(D.n.get(P.intox)) ? fmt(gn(P.intox, 0), 0) : '—');

    const uec = gn(P.uec, 0);
    // 只显示数字：不带任何游戏内货币缩写（提交审核要求匿名）
    setTxt($('wUec'), uec > 0 ? uec.toLocaleString('en-US') : '—');

    // 当前合同
    const ct = gs(P.cTitle, '');
    setTxt($('wCTitle'), ct || '无追踪合同');
    setTxt($('wCObj'), ct ? (gs(P.cObj, '') || '—') : '—');
    if (ct) {
      const done = gn(P.cDone, 0);
      const all = gn(P.cAll, 0);
      setTxt($('wCProg'), all > 0 ? ('目标 ' + done + ' / ' + all) : '目标 —');
      setTxt($('wCEnd'), countdown());
    } else {
      setTxt($('wCProg'), '—');
      setTxt($('wCEnd'), '');
    }

    drawRing();
  }

  // ================================================================ 表情轮盘
  // 与 App emoteWheel() 同构：280×280 舞台、8 格绕圆心 (140,140) 半径 94、卡片 74×42，
  // 左右拖动整盘跟手位移，松手过阈值翻页（点圆点也能翻）。

  let wheelPage = 0;
  let wheelAnimating = false;
  const wheelPages = Math.max(1, Math.ceil(EMOTES.length / EMOTE_PER_PAGE));

  /** 点某个表情格：pointerup 与 click 两个通道都汇到这里，300ms 内只发一次 */
  function wheelPick(b) {
    if (!b || b.disabled || !b.__m) { return; }
    const t = now();
    if (t - b.__handled < 300) { return; }
    b.__handled = t;
    const m = b.__m;
    if (fire(m.a, 0, { label: m.cn })) {
      b.classList.add('flash');
      setTimeout(() => b.classList.remove('flash'), 500);
      closeWheel();
    }
  }

  function buildWheel() {
    const ring = $('wheelGrid');
    ring.innerHTML = '';
    const stage = ring.parentElement;
    const ws = stage.clientWidth || 280;
    const R = ws * (94 / 280);
    const bw = ws * (74 / 280);
    const bh = ws * (42 / 280);
    const start = wheelPage * EMOTE_PER_PAGE;

    for (let i = 0; i < EMOTE_PER_PAGE; i++) {
      const m = EMOTES[start + i];
      const a = (-90 + i * 45) * Math.PI / 180;
      const b = document.createElement('button');
      b.type = 'button';
      b.style.left = (ws / 2 + R * Math.cos(a) - bw / 2).toFixed(1) + 'px';
      b.style.top = (ws / 2 + R * Math.sin(a) - bh / 2).toFixed(1) + 'px';
      b.style.width = bw.toFixed(1) + 'px';
      b.style.height = bh.toFixed(1) + 'px';
      if (!m) {
        b.disabled = true;
        b.style.opacity = '0.25';
        const dash = document.createElement('b');
        dash.textContent = '—';
        b.appendChild(dash);
      } else {
        const t = document.createElement('b');
        t.textContent = m.cn;
        const s = document.createElement('em');
        s.textContent = m.en;
        b.appendChild(t); b.appendChild(s);
        b.__m = m;
        b.__handled = -1e9;
        b.addEventListener('click', (e) => {
          e.preventDefault();
          if (b.__dragged) { return; }
          wheelPick(b);
        });
      }
      ring.appendChild(b);
    }

    const dots = $('wheelDots');
    dots.innerHTML = '';
    for (let p = 0; p < wheelPages; p++) {
      const d = document.createElement('i');
      if (p === wheelPage) { d.className = 'on'; }
      d.addEventListener('click', () => { goWheelPage(p, p > wheelPage ? 1 : -1); });
      dots.appendChild(d);
    }
    setTxt($('wheelPage'), (wheelPage + 1) + ' / ' + wheelPages);
    setTxt($('wheelPageC'), String(wheelPage + 1));
    setTxt($('wheelPageN'), '/ ' + wheelPages);
  }

  /** 翻页：旧盘滑出去，新盘滑进来（方向 +1 = 内容左移，看下一页） */
  function goWheelPage(page, dir) {
    if (wheelAnimating || page === wheelPage) {
      wheelPage = page;
      buildWheel();
      resetWheelOffset();
      return;
    }
    const ring = $('wheelGrid');
    const stage = ring.parentElement;
    const ws = stage.clientWidth || 280;
    wheelAnimating = true;
    ring.style.transition = 'transform 180ms ease-out, opacity 180ms ease-out';
    ring.style.transform = 'translateX(' + (-dir * ws * 0.6) + 'px)';
    ring.style.opacity = '0';
    setTimeout(() => {
      wheelPage = page;
      buildWheel();
      ring.style.transition = 'none';
      ring.style.transform = 'translateX(' + (dir * ws * 0.6) + 'px)';
      // 强制回流后再滑回中间
      void ring.offsetWidth;
      ring.style.transition = 'transform 180ms ease-out, opacity 180ms ease-out';
      ring.style.transform = 'translateX(0)';
      ring.style.opacity = '1';
      setTimeout(() => {
        ring.style.transition = '';
        ring.style.transform = '';
        ring.style.opacity = '';
        wheelAnimating = false;
      }, 200);
    }, 180);
  }

  function resetWheelOffset() {
    const ring = $('wheelGrid');
    ring.style.transition = '';
    ring.style.transform = '';
    ring.style.opacity = '';
    ring.__dx = 0;
  }

  let wheelOpenAt = 0;

  function openWheel() {
    wheelOpenAt = now();
    wheelPage = 0;
    wheelAnimating = false;
    $('wheel').hidden = false;
    buildWheel();
    resetWheelOffset();
  }
  function closeWheel() {
    if (now() - wheelOpenAt < 300) { return; }
    $('wheel').hidden = true;
  }

  // 左右拖动翻页：pointer 事件 + touch-action:none（否则手机上浏览器会把手势吃掉）
  // 注意：这里绝不能 stage.setPointerCapture()——指针被捕获后，pointerup/click 的 target
  // 会被重定向到 stage，按钮自己永远收不到 click，表现就是「轮盘点哪都没反应」。
  (function bindWheelSwipe() {
    const stage = $('wheelGrid').parentElement;
    const ring = $('wheelGrid');
    let sx = 0, sy = 0, dx = 0, dy = 0, tracking = false, pid = -1;

    const onDown = (e) => {
      if (wheelAnimating) { return; }
      if (!e.target.closest('.wheel-stage')) { return; }
      tracking = true;
      pid = e.pointerId;
      sx = e.clientX; sy = e.clientY; dx = 0; dy = 0;
      ring.style.transition = 'none';
    };

    const onMove = (e) => {
      if (!tracking || e.pointerId !== pid) { return; }
      dx = e.clientX - sx;
      dy = e.clientY - sy;
      // 横向主导才算翻页手势，纵向留给页面（这里其实也没纵向可滚）
      if (Math.abs(dx) > Math.abs(dy) && Math.abs(dx) > 6) {
        ring.style.transform = 'translateX(' + (dx * 0.55).toFixed(1) + 'px)';
        ring.style.opacity = String(Math.max(0.35, 1 - Math.abs(dx) / 420));
      }
    };

    const onUp = (e) => {
      if (!tracking) { return; }
      if (e.pointerId !== undefined && pid >= 0 && e.pointerId !== pid) { return; }
      tracking = false;
      const moved = (Math.abs(dx) > 8 || Math.abs(dy) > 8);
      const ws = stage.clientWidth || 280;
      const thr = Math.max(36, ws * 0.16);
      ring.style.transition = 'transform 160ms ease-out, opacity 160ms ease-out';
      if (Math.abs(dx) > thr && Math.abs(dx) > Math.abs(dy) && wheelPages > 1) {
        ring.style.transform = 'translateX(' + (dx < 0 ? -ws * 0.4 : ws * 0.4) + 'px)';
        ring.style.opacity = '0';
        // 标记这次是拖拽，别让松手后的 click 误发表情
        const hit = e.target && e.target.closest ? e.target.closest('button') : null;
        if (hit) {
          hit.__dragged = true;
          setTimeout(() => { hit.__dragged = false; }, 320);
        }
        const dir = dx < 0 ? 1 : -1;
        const next = (wheelPage + dir + wheelPages) % wheelPages;
        setTimeout(() => {
          wheelPage = next;
          buildWheel();
          ring.style.transition = 'none';
          ring.style.transform = 'translateX(' + (-dir * ws * 0.4) + 'px)';
          void ring.offsetWidth;
          ring.style.transition = 'transform 160ms ease-out, opacity 160ms ease-out';
          ring.style.transform = 'translateX(0)';
          ring.style.opacity = '1';
          setTimeout(() => { ring.style.transition = ''; ring.style.transform = ''; ring.style.opacity = ''; }, 180);
        }, 140);
      } else {
        ring.style.transform = 'translateX(0)';
        ring.style.opacity = '1';
        setTimeout(() => { ring.style.transition = ''; ring.style.transform = ''; ring.style.opacity = ''; }, 180);
      }
      if (Math.abs(dx) > 10) {
        const hit = e.target && e.target.closest ? e.target.closest('button') : null;
        if (hit) {
          hit.__dragged = true;
          setTimeout(() => { hit.__dragged = false; }, 320);
        }
      }
      // 没拖动就当「点了一下」：这里直接落子，不依赖 click。
      // 手机浏览器在 touch-action:none 的容器里也可能把 click 吞掉。
      if (!moved) {
        const el = document.elementFromPoint(e.clientX, e.clientY);
        const hit = el && el.closest ? el.closest('.wheel-ring button') : null;
        if (hit) { wheelPick(hit); }
      }
      dx = 0; dy = 0; pid = -1;
    };

    stage.addEventListener('pointerdown', onDown);
    // move/up 挂在 window：手指滑出圆盘也能继续跟手，而且不会再抢走按钮的 click
    window.addEventListener('pointermove', onMove);
    window.addEventListener('pointerup', onUp);
    window.addEventListener('pointercancel', (e) => {
      if (!tracking) { return; }
      tracking = false; dx = 0; dy = 0; pid = -1;
      resetWheelOffset();
    });
    // 鼠标滚轮左右滑也能翻页（PC 上顺手）
    stage.addEventListener('wheel', (e) => {
      if (wheelPages <= 1) { return; }
      if (Math.abs(e.deltaX) < 8) { return; }
      e.preventDefault();
      goWheelPage((wheelPage + (e.deltaX > 0 ? 1 : -1) + wheelPages) % wheelPages, e.deltaX > 0 ? 1 : -1);
    }, { passive: false });
  })();

  // 键盘左右翻页（PC）
  window.addEventListener('keydown', (e) => {
    if ($('wheel').hidden) { return; }
    if (e.key === 'ArrowRight') { goWheelPage((wheelPage + 1) % wheelPages, 1); }
    if (e.key === 'ArrowLeft') { goWheelPage((wheelPage - 1 + wheelPages) % wheelPages, -1); }
    if (e.key === 'Escape') { $('wheel').hidden = true; }
  });

  // ================================================================ 设置

  function openSheet() {
    $('cfgHost').value = cfg.host;
    $('cfgHz').value = cfg.hz;
    $('cfgHzVal').textContent = cfg.hz;
    $('sheetMeta').textContent = '协议 v' + (L.ver || '?') + ' · 连接 ' + L.url +
      '\n帧 ' + L.frames + ' · 丢帧 ' + L.gap + ' · 服务器 ' + (L.hzSrv || '?') + ' Hz' +
      '\nRTT ' + (L.rtt >= 0 ? L.rtt + ' ms' : '--') + ' · AGE ' + (L.lastAt ? Math.round(linkAge()) + ' ms' : '--');
    $('sheet').hidden = false;
    $('sheetMask').hidden = false;
  }
  function closeSheet() {
    $('sheet').hidden = true;
    $('sheetMask').hidden = true;
  }

  // ================================================================ 视图切换

  function setModeView(mode) {
    setCls($('vShip'), 'on', mode === 2);
    setCls($('vNormal'), 'on', mode === 1);
    const onNormal = mode === 1;
    document.documentElement.classList.toggle('walkmode', onNormal);
    $('btnEmote').hidden = !onNormal;
    document.documentElement.style.setProperty('--accent', onNormal ? 'var(--normal)' : 'var(--ship)');
    document.documentElement.style.setProperty('--accent-dim', onNormal ? 'var(--normal-dim)' : 'var(--ship-dim)');
    if (mode === 2) { layoutTiles(); }
    if (mode === 1) { drawRing(); }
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

  function renderStatusLine(mode, ls) {
    let txt;
    if (ls === 'off' || ls === 'conn') { txt = '中继未连接 · ' + wsUrl(); }
    else if (ls === 'lost') { txt = '数据中断，正在自动重连…'; }
    else if (flash) { txt = flash; }
    else if (mode === 2) {
      const qt = QT_TX[gn(P.qt, 0)] || '—';
      const dest = gs(P.qtDest, '');
      txt = '量子 ' + qt + (dest ? (' · ' + dest) : '') + ' · 点三角分电，长按三角 PING';
    } else if (mode === 1) {
      txt = '地点 ' + gs(P.locPrefix + '0' + P.locSuffix, '—') + ' · 表情点右下';
    } else {
      txt = '等待进入游戏…';
    }
    setTxt($('statusText'), txt);
  }

  // ================================================================ 主循环

  let lastTick = 0;
  let lastMode = -1;

  function tick() {
    const t = now();

    if (t - L.lastHzAt >= 1000) {
      L.rxHz = Math.round(L.rxCount * 1000 / Math.max(1, t - L.lastHzAt));
      L.rxCount = 0;
      L.lastHzAt = t;
    }

    if (t - lastTick < RENDER_MS) { return; }
    lastTick = t;

    const ls = linkState();
    const mode = resolveMode(t);

    if (mode !== lastMode) { lastMode = mode; }
    setModeView(mode);
    renderTop(mode, ls);

    if (mode === 2) { renderShip(); }
    else if (mode === 1) { renderNormal(); }

    renderBoot(mode, ls);
    renderStatusLine(mode, ls);

    if (mode === 2 && mfdDirty) {
      mfdDirty = false;
      drawMfd();
    }

    if (!$('sheet').hidden) {
      $('sheetMeta').textContent = '协议 v' + (L.ver || '?') + ' · 连接 ' + L.url +
        '\n帧 ' + L.frames + ' · 丢帧 ' + L.gap + ' · 服务器 ' + (L.hzSrv || '?') + ' Hz' +
        '\nRTT ' + (L.rtt >= 0 ? L.rtt + ' ms' : '--') + ' · AGE ' + (L.lastAt ? Math.round(linkAge()) + ' ms' : '--');
    }
  }

  // ================================================================ 事件绑定与启动

  buildTiles();
  // 面板比例 → html.wide / html.tall / html.short，CSS 的方向规则挂在这两个类上
  function syncAspect() {
    const app = document.querySelector('.app');
    if (!app) { return; }
    const w = app.clientWidth;
    const h = app.clientHeight;
    const wide = w >= h * 1.2;
    const root = document.documentElement;
    if (root.classList.contains('wide') !== wide) { root.classList.toggle('wide', wide); }
    if (root.classList.contains('tall') !== !wide) { root.classList.toggle('tall', !wide); }
    const short = h < 380;
    if (root.classList.contains('short') !== short) { root.classList.toggle('short', short); }
    const nano = h < 300;
    if (root.classList.contains('nano') !== nano) { root.classList.toggle('nano', nano); }
  }
  window.addEventListener('resize', syncAspect);
  window.addEventListener('orientationchange', () => setTimeout(syncAspect, 120));

  // 竖屏提示：点一下就收起，不挡操作
  (function () {
    const tip = $('rotTip');
    if (!tip) { return; }
    tip.addEventListener('click', () => tip.classList.add('hide'));
  })();

  syncAspect();
  bindTriangle();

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

  $('btnRetry').addEventListener('click', () => { L.retry = 0; connect(); });

  // 模式胶囊：点一下在飞行 / 步行之间手动翻（App 是长按，这里点击更顺手）
  $('modePill').addEventListener('click', () => {
    const cur = M.stable;
    const next = cur === 1 ? 2 : 1;
    M.stable = next; M.cand = next; M.since = now();
    setModeView(next);
    toast(next === 2 ? '飞船面板' : '步行面板');
  });

  // 表情按钮：与 App emoteButton() 一致 —— 长按 400ms 开轮盘，单击直接挥手
  (function bindEmoteBtn() {
    const btn = $('btnEmote');
    let timer = 0, down = false, wheelFired = false;
    const cancel = () => { down = false; clearTimeout(timer); timer = 0; };
    btn.addEventListener('pointerdown', (e) => {
      e.preventDefault();
      if (down) { return; }
      down = true;
      wheelFired = false;
      timer = setTimeout(() => {
        wheelFired = true;
        openWheel();
      }, 400);
    });
    btn.addEventListener('pointerup', () => {
      if (!down) { return; }
      const quick = !wheelFired;
      cancel();
      if (quick) {
        const m = EMOTES[0];
        if (fire(m.a, 0, { label: m.cn })) { toast('表情 · ' + m.cn); }
      }
    });
    btn.addEventListener('pointercancel', cancel);
    btn.addEventListener('pointerleave', () => { if (down && !wheelFired) { cancel(); } });
    // 手机上系统手势打断时 pointerup 可能永远不来，down 会卡在 true，
    // 之后长按就再也弹不出轮盘——这里用 window 兜底复位（btn 自己的 up 已先 cancel，无副作用）
    window.addEventListener('pointerup', () => { if (down) { cancel(); } });
    window.addEventListener('pointercancel', () => { if (down) { cancel(); } });
    btn.addEventListener('contextmenu', (e) => { e.preventDefault(); });
  })();
  $('wheelMask').addEventListener('click', closeWheel);

  window.addEventListener('resize', () => {
    cw = 0; ch = 0;
    if (M.stable === 2) { layoutTiles(); }
    if (M.stable === 1) { drawRing(); }
  });
  window.addEventListener('orientationchange', () => {
    setTimeout(() => { cw = 0; ch = 0; layoutTiles(); drawRing(); }, 260);
  });

  setInterval(tick, 30);
  tick();
  layoutTiles();

  connect();

})();
