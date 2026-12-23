'use strict';

/**
 * StantonLink PC 端中继。
 *
 * 为什么必须有它：Star Citizen 的遥测 gRPC 只监听 127.0.0.1:2942，
 * 手机在局域网里连不上（这是游戏的硬约束，不是网络配置问题）。
 * 所以由这台 PC 当桥：
 *
 *   [游戏进程] --gRPC 双向流(20Hz)--> [本中继] --WebSocket(JSON, 可限速)--> [手机 HAP]
 *
 * 中继做三件有价值的事（不是单纯转发）：
 *   1. 频率收敛：游戏推 20Hz，中继按每个客户端的 hz 推（BLE 客户端可只要 5Hz）
 *   2. 增量下发：只发变化的字段，减少 60%~90% 流量
 *   3. 协议归一：把 proto 的嵌套结构压成「点路径 + 标量」，手机端就无需 proto 依赖
 *
 * 用法：
 *   npm install
 *   npm start           // 按 config.json 的 mock 值决定
 *   node relay.js --mock   // 无游戏也能跑通全链路（模拟数据）
 *   node relay.js --live   // 连真实游戏，需要 proto 文件
 */

const fs = require('fs');
const path = require('path');
const http = require('http');
const WebSocket = require('ws');

const cfgPath = path.join(__dirname, 'config.json');

/**
 * 读 JSON 配置。
 * 注意：记事本「另存为 UTF-8」、PowerShell 的 Out-File、部分打包脚本都会写出带 BOM 的文件，
 * 而 JSON.parse 不认 BOM，会直接抛 "Unexpected token '﻿'" 整个中继起不来。
 * 所以在解析前统一剥掉 BOM，并给出能看懂的报错。
 */
function readJsonConfig(file) {
  let text;
  try {
    text = fs.readFileSync(file, 'utf8');
  } catch (e) {
    console.error('[relay] 读不到配置文件 ' + file + '：' + e.message);
    process.exit(2);
  }
  try {
    return JSON.parse(text.replace(/^\uFEFF/, ''));
  } catch (e) {
    console.error('[relay] config.json 不是合法 JSON：' + e.message);
    console.error('[relay] 常见原因：括号不配对、用了中文引号、末尾多逗号、文件被截断');
    process.exit(2);
  }
}

const cfg = readJsonConfig(cfgPath);

const argv = process.argv.slice(2);
let mock = cfg.mock;
if (argv.includes('--mock')) {
  mock = true;
}
if (argv.includes('--live')) {
  mock = false;
}
const hzArg = argv.find((a) => a.startsWith('--hz='));
const MAX_HZ = Math.min(hzArg ? Number(hzArg.split('=')[1]) : cfg.maxHz, cfg.maxHz);
const portArg = argv.find((a) => a.startsWith('--port='));
const PORT = portArg ? Number(portArg.split('=')[1]) : cfg.port;
const protoArg = argv.find((a) => a.startsWith('--proto='));
const PROTO_PATH = protoArg ? protoArg.slice('--proto='.length) : cfg.protoPath;
const WS_PATH = cfg.wsPath;

/**
 * 虚拟网卡：Hyper-V / WSL / Docker / VMware / 蓝牙 等。
 * 这些地址本机自己有，但手机连不到，绝不能出现在「该填什么」和发现应答里。
 */
const VIRTUAL_NIC = /vethernet|hyper-?v|wsl|docker|virtualbox|vmware|vmnet|tailscale|zerotier|tap-|tun\d|npcap|loopback|bluetooth|蓝牙|虚拟/i;

/** 本机局域网 IPv4 + 网卡名，日志里带上名字才能和外壳的「网卡」下拉对上 */
function lanAddrs() {
  const os = require('os');
  const out = [];
  const ifaces = os.networkInterfaces();
  for (const name of Object.keys(ifaces)) {
    if (VIRTUAL_NIC.test(name)) {
      continue;
    }
    for (const ni of ifaces[name] || []) {
      if (ni.family === 'IPv4' && !ni.internal) {
        out.push({ ip: ni.address, name });
      }
    }
  }
  return out;
}

/** 本机局域网 IPv4，用于告诉用户手机上该填什么 */
function lanIPs() {
  return lanAddrs().map((a) => a.ip);
}

// ---------------------------------------------------------------- 状态

const nums = new Map();
const strs = new Map();
const flags = new Map();
let seq = 0;

function setNum(k, v) {
  if (typeof v !== 'number' || !isFinite(v)) {
    return;
  }
  if (nums.get(k) !== v) {
    nums.set(k, v);
  }
}

function setStr(k, v) {
  if (typeof v !== 'string') {
    return;
  }
  if (strs.get(k) !== v) {
    strs.set(k, v);
  }
}

function setBool(k, v) {
  if (typeof v !== 'boolean') {
    return;
  }
  if (flags.get(k) !== v) {
    flags.set(k, v);
  }
}

// ---------------------------------------------------------------- proto 扁平化

function camel(s) {
  return s.replace(/_([a-z])/g, (_, c) => c.toUpperCase());
}

/** 把嵌套消息压成「点路径 → 标量」，数组按索引展开 */
function flatten(value, prefix, out) {
  if (value === null || value === undefined) {
    return;
  }
  if (Array.isArray(value)) {
    value.forEach((item, i) => flatten(item, prefix ? prefix + '.' + i : String(i), out));
    return;
  }
  if (value instanceof Uint8Array || value instanceof Buffer) {
    return;
  }
  if (typeof value === 'object') {
    for (const key of Object.keys(value)) {
      const k = camel(key);
      flatten(value[key], prefix ? prefix + '.' + k : k, out);
    }
    return;
  }
  if (prefix) {
    out.push([prefix, value]);
  }
}

function ingest(obj) {
  const pairs = [];
  flatten(obj, '', pairs);
  for (const [k, v] of pairs) {
    if (typeof v === 'number') {
      setNum(k, v);
    } else if (typeof v === 'string') {
      setStr(k, v);
    } else if (typeof v === 'boolean') {
      setBool(k, v);
    }
  }
}

// ---------------------------------------------------------------- HTTP + WebSocket 服务
//
// 同一个端口同时干两件事：
//   http://<ip>:<port>/         → pc-relay/web 下的网页面板（手机浏览器打开就能用）
//   ws://<ip>:<port>/link       → 遥测流（网页端与 HarmonyOS App 共用同一条协议）
//
// 为什么要网页端：手机装上任何东西都得签名、要审核、要备案；改成浏览器打开，
// 玩家只下中继就够了，Android / iOS / 鸿蒙 / 桌面浏览器通吃，改一行前端刷新即生效。

const MIME = {
  '.html': 'text/html; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.js': 'text/javascript; charset=utf-8',
  '.mjs': 'text/javascript; charset=utf-8',
  '.json': 'application/json; charset=utf-8',
  '.webmanifest': 'application/manifest+json; charset=utf-8',
  '.png': 'image/png',
  '.svg': 'image/svg+xml',
  '.ico': 'image/x-icon',
  '.woff2': 'font/woff2',
  '.txt': 'text/plain; charset=utf-8'
};

const WEB_ROOT = path.join(__dirname, 'web');

function serveStatic(req, res) {
  let rel = '/';
  try {
    rel = decodeURIComponent((req.url || '/').split('?')[0]) || '/';
  } catch (e) {
    res.writeHead(400, { 'Content-Type': 'text/plain; charset=utf-8' });
    res.end('bad url');
    return;
  }
  if (rel === '/' || rel.endsWith('/')) {
    rel += 'index.html';
  }
  // 目录穿越防护：resolve 之后必须还在 WEB_ROOT 之内
  const target = path.resolve(WEB_ROOT, '.' + rel);
  if (target !== WEB_ROOT && target.indexOf(WEB_ROOT + path.sep) !== 0) {
    res.writeHead(403, { 'Content-Type': 'text/plain; charset=utf-8' });
    res.end('forbidden');
    return;
  }
  fs.stat(target, (err, st) => {
    if (err || !st.isFile()) {
      res.writeHead(404, { 'Content-Type': 'text/plain; charset=utf-8' });
      res.end('404 ' + rel);
      return;
    }
    const ext = path.extname(target).toLowerCase();
    res.writeHead(200, {
      'Content-Type': MIME[ext] || 'application/octet-stream',
      'Content-Length': st.size,
      // 中继是随包升级的，网页也跟着中继走，所以不做长缓存：改完刷新就是新版
      'Cache-Control': 'no-cache'
    });
    fs.createReadStream(target).pipe(res).on('error', () => res.destroy());
  });
}

const httpServer = http.createServer((req, res) => {
  const p = (req.url || '/').split('?')[0];
  if (p === WS_PATH) {
    // 用 http:// 直接访问 WS 路径时给个能看懂的提示，而不是挂在 upgrade 上不响应
    res.writeHead(400, { 'Content-Type': 'text/plain; charset=utf-8' });
    res.end('这里是 WebSocket 端点，请用 ws:// 连接');
    return;
  }
  serveStatic(req, res);
});

const wss = new WebSocket.Server({ server: httpServer, path: WS_PATH, perMessageDeflate: false });
const clients = new Set();

function sendFrame(ws, frame) {
  if (ws.readyState !== WebSocket.OPEN) {
    return;
  }
  try {
    ws.send(JSON.stringify(frame));
  } catch (e) {
    // 单客户端发送失败不影响其他客户端
  }
}

httpServer.on('listening', () => {
  console.log(`[relay] WebSocket 监听 ws://${cfg.host}:${PORT}${WS_PATH}`);
  console.log(`[relay] 数据源：${mock ? 'MOCK（模拟遥测）' : 'LIVE gRPC ' + cfg.grpcAddress}`);
  if (!fs.existsSync(path.join(WEB_ROOT, 'index.html'))) {
    console.warn('[relay] 缺少 web/index.html，网页面板不可用（不影响手机 App 连接）');
  }
  const addrs = lanAddrs();
  const ips = addrs.map((a) => a.ip);
  if (ips.length === 0) {
    console.log('[relay] 未检测到局域网 IPv4，请检查网络');
  } else {
    console.log('[relay] ------------------------------------------------------------');
    console.log('[relay] 手机 / 平板不用装 App：浏览器打开下面这个地址');
    for (const a of addrs) {
      // 只有一块网卡时不标名字，省得看起来像必须选；多网卡时标出来，和外壳的下拉对得上
      console.log(`[relay]     http://${a.ip}:${PORT}/${ips.length > 1 ? '   (' + a.name + ')' : ''}`);
    }
    console.log('[relay] 想当 App 用：浏览器菜单 → 添加到主屏幕，之后全屏打开');
    if (ips.length > 1) {
      console.log('[relay] 上面有几行说明本机有多块网卡：手机和 PC 连同一个路由器/热点，就用同网段那条');
    }
    console.log('[relay] ------------------------------------------------------------');
    // App 靠 UDP 自动发现中继，不用人抄 WS 地址，所以默认不逐条打；
    // 排查连接问题时设 STANTONLINK_DEBUG=1 再看
    if (process.env.STANTONLINK_DEBUG) {
      for (const ip of ips) {
        console.log(`[relay] App 直连（调试）：ws://${ip}:${PORT}${WS_PATH}`);
      }
    }
  }
  startDiscovery();
});

httpServer.listen(PORT, cfg.host);

// ---------------------------------------------------------------- 局域网自动发现（UDP）
//
// 目的：手机端不用手输 IP。手机广播一个 8 字节探测包，这里原路回一个小 JSON。
// 关键取舍：只在「收到探测」时才回包，不做周期广播、没有定时器 ——
// 空闲时就是一个等待数据的 UDP socket，CPU 占用为 0，网络占用为 0 字节/秒。

const DISCOVERY_PORT = (() => {
  // 优先 --udp=；否则跟随 --port=（外壳固定传这个，避免 config 里的旧端口让手机发现不到）
  for (const flag of ['--udp=', '--port=']) {
    const a = argv.find((x) => x.startsWith(flag));
    if (a) {
      const n = Number(a.split('=')[1]);
      if (n > 0 && n < 65536) {
        return n;
      }
    }
  }
  const raw = cfg.discoveryPort || PORT;
  return raw > 0 && raw < 65536 ? raw : PORT;
})();

let udpSock = null;

/** 选一个「和手机同网段」的本机 IP，避免多网卡（虚拟机/蓝牙）时回错地址 */
function bestLocalIpFor(remote) {
  const ips = lanIPs();
  if (ips.length === 0) {
    return remote;
  }
  const pref = String(remote).split('.').slice(0, 3).join('.') + '.';
  // 1) 优先与探测源同 /24 的物理网卡地址
  for (const ip of ips) {
    if (ip.indexOf(pref) === 0) {
      return ip;
    }
  }
  // 2) 退而求其次：常见家用私有段；仍然优先 192.168 而不是 172.x（后者常是虚拟网段）
  const priv = ips.filter((ip) => /^(192\.168\.|10\.|172\.(1[6-9]|2\d|3[01])\.)/.test(ip));
  const home = priv.filter((ip) => ip.indexOf('192.168.') === 0);
  if (home.length > 0) {
    return home[0];
  }
  return priv.length > 0 ? priv[0] : ips[0];
}

function startDiscovery() {
  if (cfg.discovery === false || argv.includes('--no-discover')) {
    console.log('[relay] 自动发现已关闭（手机端需手动填地址）');
    return;
  }
  const dgram = require('dgram');
  const os = require('os');
  udpSock = dgram.createSocket({ type: 'udp4', reuseAddr: true });
  udpSock.on('error', (e) => {
    console.error('[relay] 发现服务错误：' + e.message);
    try {
      udpSock.close();
    } catch (e2) {
      // 忽略
    }
    udpSock = null;
  });
  udpSock.on('message', (msg, rinfo) => {
    if (msg.length > 32 || msg.toString().indexOf('SLINK?') !== 0) {
      return;
    }
    const ip = bestLocalIpFor(rinfo.address);
    const payload = {
      svc: 'stantonlink.relay',
      ver: 1,
      // 名字写死，不要用 os.hostname()：电脑名默认就是 Windows 用户名，
      // 而且很多玩家拿同一个名字当游戏 ID，等于把身份广播给整个局域网。
      name: 'StantonLink 中继',
      ws: `ws://${ip}:${PORT}${WS_PATH}`,
      host: ip,
      port: PORT,
      mode: mock ? 'mock' : 'live',
      hz: MAX_HZ,
      alts: lanIPs()
    };
    try {
      udpSock.send('SLINK!' + JSON.stringify(payload), rinfo.port, rinfo.address);
      console.log(`[relay] 已应答发现请求 ← ${rinfo.address}`);
    } catch (e) {
      // 回包失败不影响主链路
    }
  });
  udpSock.bind(DISCOVERY_PORT, '0.0.0.0', () => {
    console.log(`[relay] 自动发现已开启：UDP ${DISCOVERY_PORT}（手机端不用填 IP）`);
  });
}

wss.on('connection', (ws, req) => {
  ws.hz = Math.min(cfg.defaultHz, MAX_HZ);
  ws.lastPush = 0;
  ws.needSnap = true;
  ws.sentNums = new Map();
  ws.sentStrs = new Map();
  ws.sentFlags = new Map();
  clients.add(ws);
  console.log(`[relay] 客户端接入 ${req.socket.remoteAddress}（当前 ${clients.size} 个）`);

  ws.on('message', (raw) => {
    let frame;
    try {
      frame = JSON.parse(raw.toString());
    } catch (e) {
      return;
    }
    if (!frame || !frame.op) {
      return;
    }
    if (frame.op === 'hello') {
      const want = Number(frame.hz);
      if (isFinite(want) && want > 0) {
        ws.hz = Math.min(want, MAX_HZ);
      }
      ws.needSnap = true;
      sendFrame(ws, { op: 'welcome', ver: 1, hz: ws.hz, caps: ['snap', 'delta', 'cmd'] });
    } else if (frame.op === 'ping') {
      sendFrame(ws, { op: 'pong', ts: frame.ts, ts2: Date.now() });
    } else if (frame.op === 'cmd') {
      handleCmd(ws, frame);
    }
  });

  ws.on('close', () => {
    clients.delete(ws);
    console.log(`[relay] 客户端断开（剩余 ${clients.size} 个）`);
  });

  ws.on('error', () => {
    clients.delete(ws);
  });
});

// ---------------------------------------------------------------- 推送循环

setInterval(() => {
  const now = Date.now();
  for (const ws of clients) {
    const interval = 1000 / Math.max(1, Math.min(ws.hz, MAX_HZ));
    if (now - ws.lastPush < interval) {
      continue;
    }
    ws.lastPush = now;
    seq++;

    const n = [];
    const s = [];
    const b = [];
    if (ws.needSnap) {
      nums.forEach((v, k) => n.push({ k, v }));
      strs.forEach((v, k) => s.push({ k, v }));
      flags.forEach((v, k) => b.push({ k, v }));
      ws.sentNums = new Map(nums);
      ws.sentStrs = new Map(strs);
      ws.sentFlags = new Map(flags);
      ws.needSnap = false;
      sendFrame(ws, { op: 'snap', seq, t: now, n, s, b });
      continue;
    }

    nums.forEach((v, k) => {
      if (ws.sentNums.get(k) !== v) {
        n.push({ k, v });
        ws.sentNums.set(k, v);
      }
    });
    strs.forEach((v, k) => {
      if (ws.sentStrs.get(k) !== v) {
        s.push({ k, v });
        ws.sentStrs.set(k, v);
      }
    });
    flags.forEach((v, k) => {
      if (ws.sentFlags.get(k) !== v) {
        b.push({ k, v });
        ws.sentFlags.set(k, v);
      }
    });
    if (n.length === 0 && s.length === 0 && b.length === 0) {
      continue;
    }
    sendFrame(ws, { op: 'd', seq, t: now, n, s, b });
  }
}, 20);

// ---------------------------------------------------------------- 下行命令

let grpcStream = null;
let grpcClient = null;
let grpcMeta = null;
let latestActions = [];
const ListMethod = 'ListTriggerableActions';
const TriggerMethod = 'TriggerGameAction';

// TriggerGameActionStatus → 给手机看的中文
const ACT_STATUS = [
  '未指定', '成功', '未知动作', '动作当前不可用', '触发太频繁', '游戏侧执行失败',
  '该动作不支持长按', '游戏当前屏蔽了该动作'
];

function handleCmd(ws, frame) {
  const id = frame.id || '';
  const action = frame.action || '';
  const arg = typeof frame.arg === 'number' ? frame.arg : 0;

  if (!action) {
    sendFrame(ws, { op: 'ack', id, ok: false, err: '空动作名' });
    return;
  }

  if (mock) {
    mockApply(action, arg);
    sendFrame(ws, { op: 'ack', id, ok: true });
    return;
  }

  if (!grpcClient) {
    sendFrame(ws, { op: 'ack', id, ok: false, err: 'gRPC 未连接' });
    return;
  }

  // 官方 TriggerGameAction 是 unary：action_name + 可选 hold_ms（<=10s）。
  // 以前往遥测流里 write({action}) 是错的，动作根本到不了游戏。
  const req = { action_name: action };
  if (arg > 0) {
    req.hold_ms = Math.min(Math.round(arg), 10000);
  }
  try {
    grpcClient[TriggerMethod](req, grpcMeta, (err, res) => {
      if (err) {
        sendFrame(ws, { op: 'ack', id, ok: false, err: err.message || String(err) });
        return;
      }
      const st = res && typeof res.status === 'number' ? res.status : 0;
      if (st === 1) {
        sendFrame(ws, { op: 'ack', id, ok: true });
      } else {
        sendFrame(ws, { op: 'ack', id, ok: false, err: ACT_STATUS[st] || ('状态 ' + st) });
      }
      console.log('[relay][act] ' + action + (arg > 0 ? (' hold=' + arg + 'ms') : '') +
        ' -> ' + (ACT_STATUS[st] || st) + (res && res.message ? (' / ' + res.message) : ''));
    });
  } catch (e) {
    sendFrame(ws, { op: 'ack', id, ok: false, err: String(e && e.message ? e.message : e) });
  }
}

// ---------------------------------------------------------------- MOCK 数据源

const mockState = {
  ship: true,
  gear: 1,
  vtol: 1,
  lights: false,
  coupled: 1,
  pwWpn: 1,
  pwShd: 1,
  pwEng: 1,
  power: 1,
  hatch: 0,
  master: 2,
  qt: 2,
  qtSpool: 0,
  quantum: 100,
  hydrogen: 100,
  boost: 100,
  shield: 1,
  health: 0.93,
  oxygen: 0.97,
  hunger: 0.62,
  thirst: 0.55,
  gearBusyUntil: 0,
  vtolBusyUntil: 0,
};

// 护盾方位布局：CIG 遥测里 faces 是 repeated float，顺序固定 Front/Back/Left/Right，
// 数量取决于船型：1=整体泡罩，2=前后两面，4=四象限。
// 用 MOCK_SHIELD=1|2|4 可以钉住布局，验证手机端两种显示是否都对。
const SHIELD_LAYOUT = (() => {
  const v = Number(process.env.MOCK_SHIELD || 4);
  return v === 1 || v === 2 ? v : 4;
})();

/** 单面盾的示意曲线：被打掉 → 回充，四个面相位错开，肉眼能看出各自增减 */
function mockFace(i, ts) {
  const period = 14 + i * 3;
  const ph = (ts + i * 5) % period;
  let v = 0.82 + 0.18 * Math.sin(ts / 3 + i);
  if (ph < 3) {
    v = 0.18 + ph * 0.24;
  }
  return Math.max(0.05, Math.min(1, v));
}

// 面板现在直接发官方动作名；mock 只关心状态变化，先归一化到内部名
const MOCK_ALIAS = {
  v_toggle_landing_system: 'gear.toggle',
  v_deploy_landing_system: 'gear.deploy',
  v_retract_landing_system: 'gear.retract',
  v_vtol_toggle: 'vtol.toggle',
  v_lights: 'lights.toggle',
  v_lights_on: 'lights.on',
  v_lights_off: 'lights.off',
  v_toggle_qdrive_engagement: 'quantum.spool',
  v_ifcs_vector_decoupling_toggle: 'coupled.toggle',
  v_power_toggle: 'power.toggle',
  v_power_set_weapons_on: 'wpn.on',
  v_power_set_weapons_off: 'wpn.off',
  v_power_set_shields_on: 'shd.on',
  v_power_set_shields_off: 'shd.off',
  v_power_set_thrusters_on: 'eng.on',
  v_power_set_thrusters_off: 'eng.off',
  v_toggle_all_doors: 'cargo.open',
  // 5.0 主模式：只有 NAV / SCM / 循环，没有 stealth
  v_master_mode_set_nav: 'master.nav',
  v_master_mode_set_scm: 'master.scm',
  v_master_mode_cycle: 'master.cycle',
  // 面板用的是"切换"版动作名（点一下开关），不是 set_on / set_off
  v_power_toggle_weapons: 'wpn.toggle',
  v_power_toggle_shields: 'shd.toggle',
  v_power_toggle_thrusters: 'eng.toggle',
  v_eject: 'seat.eject'
};

/**
 * MOCK 专用的量子开关：点一下就在"开启 / 关闭"之间翻，不做对准、航行、冷却那套过程。
 * LIVE 下这段完全不走，状态由游戏自己给。
 */
function mockApplyQuantumSpool() {
  const on = mockState.qt === 3 || mockState.qt === 4;
  mockState.qt = on ? 2 : 4;
  mockState.qtSpool = on ? 0 : 1;
}

function mockApply(action, arg) {
  const now = Date.now();
  const raw = action;
  action = MOCK_ALIAS[action] || action;
  if (action === 'gear.toggle') {
    mockState.gear = mockState.gear === 3 ? 4 : 2;
    mockState.gearBusyUntil = now + 1200;
    setTimeout(() => {
      mockState.gear = mockState.gear === 2 ? 3 : 1;
    }, 1200);
  } else if (action === 'vtol.toggle') {
    mockState.vtol = mockState.vtol === 3 ? 4 : 2;
    mockState.vtolBusyUntil = now + 1200;
    setTimeout(() => {
      mockState.vtol = mockState.vtol === 2 ? 3 : 1;
    }, 1200);
  } else if (action === 'lights.toggle') {
    mockState.lights = !mockState.lights;
  } else if (action === 'master.nav') {
    mockState.master = 1;
  } else if (action === 'master.scm') {
    mockState.master = 2;
  } else if (action === 'master.stealth') {
    mockState.master = 3;
  } else if (action === 'master.cycle') {
    mockState.master = mockState.master === 1 ? 2 : 1;
  } else if (action === 'quantum.spool') {
    mockApplyQuantumSpool(now);
  } else if (action === 'quantum.calibrate') {
    mockState.quantum = Math.max(5, mockState.quantum - 15);
  } else if (action === 'wpn.toggle') {
    mockState.pwWpn = mockState.pwWpn === 1 ? 0 : 1;
  } else if (action === 'shd.toggle') {
    mockState.pwShd = mockState.pwShd === 1 ? 0 : 1;
  } else if (action === 'eng.toggle') {
    mockState.pwEng = mockState.pwEng === 1 ? 0 : 1;
  } else if (action === 'wpn.on') {
    mockState.pwWpn = 1;
  } else if (action === 'wpn.off') {
    mockState.pwWpn = 0;
  } else if (action === 'shd.on') {
    mockState.pwShd = 1;
  } else if (action === 'shd.off') {
    mockState.pwShd = 0;
  } else if (action === 'eng.on') {
    mockState.pwEng = 1;
  } else if (action === 'eng.off') {
    mockState.pwEng = 0;
  } else if (action === 'coupled.toggle') {
    mockState.coupled = mockState.coupled === 1 ? 0 : 1;
  } else if (action === 'power.toggle') {
    mockState.power = mockState.power === 1 ? 0 : 1;
  } else if (action === 'cargo.open') {
    mockState.hatch = mockState.hatch === 1 ? 0 : 1;
  }
  console.log(`[relay][mock] 执行动作 ${raw} -> ${action} arg=${arg}`);
}

function mockTick() {
  const t = process.hrtime.bigint() / 1000000n;
  const ts = Number(t) / 1000;

  setNum('game.state', 3);
  setNum('game.debug.fps', 60 + Math.round(Math.sin(ts) * 4));
  setStr('game.debug.shardName', 'MOCK-SHARD');

  // 默认每 30 秒在飞船/步行之间切换，用来验证手机端双模式自动切换；
  // 调试单一界面时可用 MOCK_ONFOOT=1（锁步行）/ MOCK_ONFOOT=0（锁船内）钉住
  const pin = process.env.MOCK_ONFOOT;
  if (pin === '1') {
    mockState.ship = false;
  } else if (pin === '0') {
    mockState.ship = true;
  } else {
    mockState.ship = Math.floor(ts / 30) % 2 === 0;
  }
  const onFoot = !mockState.ship;
  setNum('actor.state.locomotion', onFoot ? 1 : 3);
  setNum('actor.state.crewRole', onFoot ? 3 : 1);
  setNum('actor.state.operatorMode', onFoot ? 1 : 2);
  setStr('actor.state.playerName', 'Mock Pilot');
  setNum('actor.state.uecBalance', 1250000);
  // 追踪合同（网页步行面板「当前合同」卡的验证数据；文案保持中性，不带任何游戏专名）
  if (!mockState.cEnd) { mockState.cEnd = Date.now() + 42 * 60 * 1000; }
  setStr('actor.state.trackedContract.details.title', '货运合同 · 补给');
  setStr('actor.state.trackedContract.details.currentObjective.text', '把 6 箱货物送到指定空间站');
  setNum('actor.state.trackedContract.details.objectivesCompleted', 2);
  setNum('actor.state.trackedContract.details.objectivesTotal', 5);
  setNum('actor.state.trackedContract.details.endsAtUnixMs', mockState.cEnd);
  setBool('actor.state.location.armisticeZone', !onFoot);
  // 地点层级与辖区（mock 文案一律中性，不带任何具体游戏的世界观专名）
  setStr('actor.state.location.hierarchy.0.displayName', '示例星系');
  setStr('actor.state.location.hierarchy.1.displayName', '一号行星');
  setStr('actor.state.location.hierarchy.2.displayName', '着陆区 A');
  setStr('actor.state.location.jurisdiction.displayName', '示例管辖区');

  setNum('actor.vitals.health.current', mockState.health);
  setNum('actor.vitals.health.max', 1);
  setNum('actor.vitals.oxygen.current', mockState.oxygen);
  setNum('actor.vitals.oxygen.max', 1);
  setNum('actor.vitals.hunger.current', mockState.hunger);
  setNum('actor.vitals.thirst.current', mockState.thirst);
  setNum('actor.vitals.bodyTemperature.current', 36.6 + Math.sin(ts / 5) * 0.2);
  setNum('actor.vitals.heartRate', 72 + Math.round(Math.sin(ts / 2) * 6));
  setNum('actor.vitals.gravity', 1);
  setNum('actor.environment.externalTemperature', 12.5);
  setBool('actor.environment.breathableAtmosphere', true);
  setNum('actor.environment.ambientRadiationRate', 0.002);

  setStr('vehicle.state.name', '示例船 · 中型多用途');
  setStr('vehicle.state.className', 'DEMO_MEDIUM_MULTIROLE');
  setStr('vehicle.state.manufacturer', '示例制造商');
  setStr('vehicle.state.type', 'Multi-role');
  setBool('vehicle.state.lightsEnabled', mockState.lights);
  setBool('flight.settings.ifcsCoupled', mockState.coupled !== 0);
  setBool('vehicle.state.power.weapons', mockState.pwWpn === 1);
  setBool('vehicle.state.power.shieldGenerators', mockState.pwShd === 1);
  setBool('vehicle.state.power.engines', mockState.pwEng === 1);
  setNum('vehicle.state.health', 0.88);
  setNum('vehicle.state.flight.state.isLanded', mockState.gear === 3 && onFoot ? 1 : 0);
  setNum('vehicle.state.flight.state.gear', mockState.gear);
  setNum('vehicle.state.flight.state.vtol', mockState.vtol);
  setNum('vehicle.state.masterMode.mode', mockState.master);
  setBool('vehicle.state.masterMode.spooled', mockState.master === 2);

  const speed = onFoot ? 0 : 190 + Math.sin(ts / 3) * 110;
  setNum('vehicle.state.flight.instruments.speed', speed);
  setNum('vehicle.state.flight.instruments.hydrogenFuel', mockState.hydrogen);
  setNum('vehicle.state.flight.instruments.quantumFuel', mockState.quantum);
  setNum('vehicle.state.flight.instruments.gMeter.current', 1 + Math.abs(Math.sin(ts)) * 5);
  setNum('vehicle.state.flight.instruments.gMeter.max', 9.5);
  setNum('vehicle.state.flight.instruments.altitude', onFoot ? 0 : 14800 + Math.sin(ts / 7) * 900);
  setNum('vehicle.state.flight.instruments.radarAltitude', onFoot ? 0 : 14600 + Math.sin(ts / 7) * 900);
  setNum('vehicle.state.flight.instruments.verticalSpeedIndicator', onFoot ? 0 : Math.cos(ts / 7) * 32);
  setNum('vehicle.state.flight.instruments.heading', (ts * 6) % 360);
  setBool('vehicle.state.flight.instruments.boost.engaged', !onFoot && Math.sin(ts) > 0.7);
  setNum('vehicle.state.flight.instruments.boost.reserves', mockState.boost);
  setBool('vehicle.state.flight.instruments.boost.critical', mockState.boost < 20);

  // 护盾：整体 level + 分方位 faces（前 后 左 右），布局按 SHIELD_LAYOUT
  const f4 = [mockFace(0, ts), mockFace(1, ts), mockFace(2, ts), mockFace(3, ts)];
  let emitFaces;
  if (SHIELD_LAYOUT === 1) {
    emitFaces = [(f4[0] + f4[1] + f4[2] + f4[3]) / 4];
  } else if (SHIELD_LAYOUT === 2) {
    emitFaces = [f4[0], f4[1]];
  } else {
    emitFaces = f4;
  }
  let faceSum = 0;
  for (let i = 0; i < emitFaces.length; i++) {
    faceSum += emitFaces[i];
    setNum('vehicle.state.shields.faces.' + i, emitFaces[i]);
  }
  setNum('vehicle.state.shields.count', emitFaces.length);
  mockState.shield = faceSum / emitFaces.length;
  setNum('vehicle.state.shields.level', mockState.shield);

  if (mockState.qt === 3) {
    mockState.qtSpool = Math.min(1, mockState.qtSpool + 0.02);
    if (mockState.qtSpool >= 1) {
      mockState.qt = 4;
    }
  } else if (mockState.qt === 4) {
    mockState.qtSpool = Math.max(0, mockState.qtSpool - 0.01);
    if (mockState.qtSpool <= 0) {
      mockState.qt = 2;
    }
  }
  setNum('vehicle.state.quantumTravel.state', mockState.qt);
  setNum('vehicle.state.quantumTravel.spoolRatio', mockState.qtSpool);
  setNum('vehicle.state.quantumTravel.calibrationRatio', 1);
  setStr('vehicle.state.quantumTravel.destination.displayName', '示例空间站');
  setNum('vehicle.state.quantumTravel.etaSeconds', 42);

  const ann = ['pwr', 'wpn', 'thr', 'shld', 'cool', 'qdrv', 'radr', 'prox', 'hit', 'misl'];
  ann.forEach((name, i) => {
    let v = 1;
    if (name === 'hit' && Math.sin(ts / 4) > 0.95) {
      v = 5;
    }
    if (name === 'prox' && Math.sin(ts / 6) > 0.9) {
      v = 3;
    }
    setNum('vehicle.state.annunciators.' + name, v);
  });

  // 缓慢消耗，便于观察进度条动画
  mockState.hydrogen = Math.max(6, mockState.hydrogen - 0.02);
  mockState.boost = Math.max(8, mockState.boost - 0.05);
  mockState.health = Math.max(0.4, mockState.health - 0.0004);
}

if (mock) {
  setInterval(mockTick, 50);
  mockTick();
}

// ---------------------------------------------------------------- LIVE gRPC

function startGrpc() {
  let grpc;
  let protoLoader;
  try {
    grpc = require('@grpc/grpc-js');
    protoLoader = require('@grpc/proto-loader');
  } catch (e) {
    console.error('[relay] 缺少依赖，请先执行： npm install');
    process.exit(1);
  }

  const protoFile = path.resolve(__dirname, PROTO_PATH);
  if (!fs.existsSync(protoFile)) {
    console.error('[relay] 找不到 proto：' + protoFile);
    console.error('  · 这个路径来自 config.json 的 protoPath，当前值是：' + PROTO_PATH);
    console.error('  · 解压后应存在 relaypayload\\proto\\sc\\game\\telemetry\\v1\\api.proto');
    console.error('  · 如果只看到 proto\\api.proto，说明包里的目录结构被打平了，请换回官方 zip');
    console.error('  · 手头没有 proto 时，可以把数据源切到 MOCK 先用手机端验证链路');
    process.exit(1);
  }

  const protoDir = path.resolve(__dirname, 'proto');
  const pkgDef = protoLoader.loadSync(protoFile, {
    includeDirs: [protoDir],
    keepCase: true,
    longs: Number,
    enums: Number,
    defaults: true,
    oneofs: true
  });

  const parts = cfg.serviceName.split('.');
  let ctor = grpc.loadPackageDefinition(pkgDef);
  for (const p of parts) {
    ctor = ctor[p];
    if (!ctor) {
      console.error('[relay] proto 里找不到服务 ' + cfg.serviceName);
      process.exit(1);
    }
  }

  const pass = String(cfg.passphrase || '').trim();
  if (!pass) {
    console.warn('[relay] config.json 里 passphrase 为空 —— 游戏会直接回 UNAUTHENTICATED。');
    console.warn('        取值：游戏内 Options > Comms, FOIP, VR & Head Tracking >');
    console.warn('        Game Telemetry Passphrase（形如 canal-iris-diamond）。');
  }
  const meta = new grpc.Metadata();
  if (pass) {
    meta.add('authorization', 'Bearer ' + pass);
  }

  const client = new ctor(cfg.grpcAddress, grpc.credentials.createInsecure());
  grpcClient = client;
  grpcMeta = meta;
  grpcStream = client[cfg.methodName]({}, meta);

  grpcStream.on('data', (msg) => {
    ingest(msg);
  });
  grpcStream.on('error', (e) => {
    console.error('[relay] gRPC 流错误：' + e.message);
  });
  grpcStream.on('end', () => {
    console.log('[relay] gRPC 流结束（游戏退出？）');
    grpcStream = null;
  });

  // 官方在 proto 注释里写明：动作清单随飞船/座位/游戏状态变化。
  // 连上先拉一份，手机侧据此把当前不可用的按钮灰掉。
  try {
    client[ListMethod]({}, meta, (err, res) => {
      if (err) {
        console.warn('[relay] ListTriggerableActions 失败：' + err.message);
        return;
      }
      const list = (res && res.actions) || [];
      console.log('[relay] 可触发动作 ' + list.length + ' 条');
      const pow = list.filter((a) => String(a.action_name || '').indexOf('power') >= 0);
      for (const a of pow) {
        console.log('        ' + a.action_name + '  [' + (a.category || '') + ']' + (a.holdable ? ' holdable' : ''));
      }
      latestActions = list.map((a) => ({
        a: a.action_name,
        c: a.category || '',
        h: !!a.holdable
      }));
      for (const ws of clients) {
        sendFrame(ws, { op: 'actions', n: latestActions });
      }
    });
  } catch (e) {
    console.warn('[relay] 动作清单不可用：' + e.message);
  }

  console.log('[relay] 已连接游戏遥测 ' + cfg.grpcAddress);
  console.log('[relay] 若一直无数据，请确认 user.cfg 中：');
  console.log('        grpc.client.server.enabled = 1');
  console.log('        grpc.client.server.port = 2942');
  console.log('        server.game.telemetry.enabled = 1');
}

if (!mock) {
  startGrpc();
}

// ---------------------------------------------------------------- 心跳日志

setInterval(() => {
  if (clients.size === 0) {
    return;
  }
  console.log(`[relay] clients=${clients.size} nums=${nums.size} strs=${strs.size} flags=${flags.size}`);
}, 15000);

process.on('SIGINT', () => {
  console.log('\n[relay] 退出');
  process.exit(0);
});
