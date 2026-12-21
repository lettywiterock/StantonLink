'use strict';

/**
 * 自动发现自测（模拟手机端行为）。
 *
 *   node discover-test.js [timeoutMs] [targetIp] [discoveryPort]
 *
 * 不带参数时向 255.255.255.255:8765 广播一次（发两遍降低丢包影响），
 * 打印收到的中继应答。有应答退出码 0，没有退出码 2。
 */

const dgram = require('dgram');

const timeout = Number(process.argv[2] || 900);
const target = process.argv[3] || '255.255.255.255';
const port = Number(process.argv[4] || 8765);

const found = [];
const sock = dgram.createSocket('udp4');

sock.on('error', (e) => {
  console.error('[test] socket 错误：' + e.message);
  process.exit(3);
});

sock.on('message', (msg, rinfo) => {
  const text = msg.toString();
  if (text.indexOf('SLINK!') !== 0) {
    return;
  }
  try {
    const o = JSON.parse(text.slice('SLINK!'.length));
    found.push({ from: rinfo.address, info: o });
  } catch (e) {
    // 坏包忽略
  }
});

sock.bind(0, () => {
  try {
    sock.setBroadcast(true);
  } catch (e) {
    // 单播目标时不需要
  }
  const probe = Buffer.from('SLINK?1');
  sock.send(probe, port, target);
  setTimeout(() => {
    try {
      sock.send(probe, port, target);
    } catch (e) {
      // 忽略
    }
  }, 120);

  setTimeout(() => {
    console.log('[test] 目标 ' + target + ':' + port + ' 收到 ' + found.length + ' 个应答');
    for (const f of found) {
      console.log('  name=' + f.info.name + '  ws=' + f.info.ws + '  mode=' + f.info.mode
        + '  hz=' + f.info.hz + '  from=' + f.from);
    }
    sock.close();
    process.exit(found.length > 0 ? 0 : 2);
  }, timeout);
});
