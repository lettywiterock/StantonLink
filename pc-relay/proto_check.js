const path = require('path');
const grpc = require('@grpc/grpc-js');
const protoLoader = require('@grpc/proto-loader');

const file = path.join(__dirname, 'proto', 'sc', 'game', 'telemetry', 'v1', 'api.proto');
const def = protoLoader.loadSync(file, {
  includeDirs: [path.join(__dirname, 'proto')],
  keepCase: true, longs: Number, enums: Number, defaults: true, oneofs: true
});
const pkg = grpc.loadPackageDefinition(def);
const svc = pkg.sc.game.telemetry.v1.GameTelemetryService;
console.log('service:', svc.serviceName);
console.log('methods:', Object.keys(svc.service));
const T = pkg.sc.game.telemetry.v1;
console.log('VehiclePowerState fields:', Object.keys(T.VehiclePowerState.type.field).map(function (k) {
  const f = T.VehiclePowerState.type.field[k];
  return f.name + ':' + f.type;
}).join(', '));
