const WebSocket = require('ws');
const ws = new WebSocket('ws://192.168.1.207:8765/link');
let n = 0;
ws.on('open', () => { console.log('OPEN'); ws.send(JSON.stringify({ op: 'hello', hz: 5 })); });
ws.on('message', (d) => { n++; if (n <= 2) console.log('MSG', String(d).slice(0, 160)); });
ws.on('error', (e) => console.log('ERR', e.message));
ws.on('close', (c) => console.log('CLOSE', c));
setTimeout(() => { console.log('frames', n); process.exit(0); }, 4000);
