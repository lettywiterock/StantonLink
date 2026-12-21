const path = require('path');
const fs = require('fs');
const grpc = require('@grpc/grpc-js');
const protoLoader = require('@grpc/proto-loader');

const cfg = JSON.parse(fs.readFileSync(path.join(__dirname, 'config.json'), 'utf8'));
const protoDir = path.resolve(__dirname, 'proto');
const pkgDef = protoLoader.loadSync(path.resolve(__dirname, cfg.protoPath), {
  includeDirs: [protoDir], keepCase: true, longs: Number, enums: Number, defaults: true, oneofs: true
});
const pkg = grpc.loadPackageDefinition(pkgDef);
const ctor = pkg.sc.game.telemetry.v1.GameTelemetryService;
const client = new ctor(cfg.grpcAddress, grpc.credentials.createInsecure());

const meta = new grpc.Metadata();
meta.add('authorization', 'Bearer ' + String(cfg.passphrase || '').trim());

client.ListTriggerableActions({}, meta, (err, res) => {
  if (err) {
    console.log('ERR', err.message);
    process.exit(1);
  }
  const list = (res && res.actions) || [];
  console.log('TOTAL', list.length);
  const re = /power|distribut|alloc|energy|capacitor|thrust|shield|weapon/i;
  for (const a of list) {
    const n = String(a.action_name || '');
    if (re.test(n)) {
      console.log(' -', n, '|', a.category || '', a.holdable ? '| holdable' : '');
    }
  }
  process.exit(0);
});
