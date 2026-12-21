const WebSocket = require('ws');
const ws = new WebSocket('ws://127.0.0.1:8765/link');
let n = 0;
let first = null;
ws.on('open', () => { ws.send(JSON.stringify({ op: 'hello', hz: 5 })); });
ws.on('message', (d) => {
  const f = JSON.parse(String(d));
  if (f.op === 'welcome') { console.log('WELCOME', JSON.stringify(f)); return; }
  if (f.op === 'actions') { console.log('ACTIONS', f.n.length, JSON.stringify(f.n.slice(0, 4))); return; }
  n++;
  if (n === 1) {
    first = f;
    const nums = (f.n || []).slice(0, 12).map((x) => x.k + '=' + x.v);
    const strs = (f.s || []).slice(0, 10).map((x) => x.k + '=' + x.v);
    const bools = (f.b || []).slice(0, 12).map((x) => x.k + '=' + x.v);
    console.log('N=' + (f.n || []).length + ' S=' + (f.s || []).length + ' B=' + (f.b || []).length);
    console.log('NUM:', nums.join(' | '));
    console.log('STR:', strs.join(' | '));
    console.log('BOOL:', bools.join(' | '));
  }
});
ws.on('error', (e) => console.log('ERR', e.message));
setTimeout(() => {
  if (n === 0) { console.log('NO FRAMES —— 中继没拿到游戏数据'); process.exit(0); }
  const keys = (first.n || []).map((x) => x.k);
  console.log('has power keys:', keys.filter((k) => k.indexOf('power') >= 0).join(', ') || '(none)');
  console.log('total frames in 5s:', n);
  process.exit(0);
}, 5000);
