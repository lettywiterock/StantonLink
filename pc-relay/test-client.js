'use strict';

/**
 * 中继自测脚本（不需要手机、不需要游戏）。
 * 验证四件事：snap 全量 → d 增量 → ping/pong → cmd/ack 且状态真的变了。
 *
 *   node test-client.js
 */

const WebSocket = require('ws');

const url = process.argv[2] || 'ws://127.0.0.1:8765/link';
const ws = new WebSocket(url);

let snapKeys = 0;
let sawDelta = false;
let sawPong = false;
let gearBefore = null;
let gearAfter = null;
let acked = false;
let phase = 0;

const fail = (msg) => {
  console.error('[test] FAIL: ' + msg);
  process.exit(1);
};

const timer = setTimeout(() => {
  fail('超时（15s）未完成验证，phase=' + phase);
}, 15000);

ws.on('open', () => {
  console.log('[test] connected ' + url);
  ws.send(JSON.stringify({ op: 'hello', ver: 1, hz: 10 }));
  ws.send(JSON.stringify({ op: 'ping', ts: Date.now() }));
});

ws.on('message', (raw) => {
  const f = JSON.parse(raw.toString());

  if (f.op === 'welcome') {
    console.log('[test] welcome hz=' + f.hz);
  } else if (f.op === 'snap') {
    snapKeys = (f.n ? f.n.length : 0) + (f.s ? f.s.length : 0) + (f.b ? f.b.length : 0);
    console.log('[test] snap seq=' + f.seq + ' keys=' + snapKeys);
    if (snapKeys < 20) {
      fail('snap 字段太少：' + snapKeys);
    }
    gearBefore = pickGear(f);
    phase = 1;
    ws.send(JSON.stringify({ op: 'cmd', id: 'c-test-1', action: 'gear.toggle', arg: 1 }));
  } else if (f.op === 'd') {
    sawDelta = true;
    const g = pickGear(f);
    if (g !== null && g !== gearBefore) {
      gearAfter = g;
    }
  } else if (f.op === 'pong') {
    sawPong = true;
    console.log('[test] pong rtt=' + (Date.now() - f.ts) + 'ms');
  } else if (f.op === 'ack') {
    acked = true;
    console.log('[test] ack id=' + f.id + ' ok=' + f.ok + (f.err ? ' err=' + f.err : ''));
  }
});

function pickGear(f) {
  if (!f.n) {
    return null;
  }
  const hit = f.n.find((kv) => kv.k === 'vehicle.state.flight.state.gear');
  return hit ? hit.v : null;
}

function finish() {
  const checks = [
    ['snap 收到', snapKeys > 20],
    ['增量收到', sawDelta],
    ['pong 收到', sawPong],
    ['ack 收到', acked],
    ['geat 状态变化', gearAfter !== null && gearAfter !== gearBefore]
  ];
  let ok = true;
  for (const [name, pass] of checks) {
    console.log((pass ? '[test] OK   ' : '[test] FAIL ') + name);
    if (!pass) {
      ok = false;
    }
  }
  console.log('[test] gear ' + gearBefore + ' -> ' + gearAfter);
  clearTimeout(timer);
  ws.close();
  process.exit(ok ? 0 : 1);
}

// 给足两帧时间观察 gear 的动作中/到位
ws.on('open', () => {
  setTimeout(finish, 5000);
});
