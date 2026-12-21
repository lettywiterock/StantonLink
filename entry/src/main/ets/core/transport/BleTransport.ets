import { ble, constant } from '@kit.ConnectivityKit';
import { util } from '@kit.ArkTS';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { LinkState } from '../model/TelemetryModel';
import { ITransport, TransportSink } from './ITransport';

const TAG: string = 'SL-BleTransport';

/**
 * BLE GATT 客户端通道（手机作为 central，PC 中继作为 peripheral）。
 *
 * target 格式： "<MAC>|<serviceUuid>|<rxCharUuid>|<txCharUuid>"
 *   rx = 手机写入（App → PC）
 *   tx = 订阅通知（PC → App）
 *
 * 注意：BLE 有效吞吐通常只有 20~60 KB/s，20Hz 全量遥测撑不住。
 * 因此走 BLE 时必须让中继切「精简档」：只发变化字段 + 限制 5Hz（配置里 hz 调低）。
 */
export class BleTransport implements ITransport {
  private dev: ble.GattClientDevice | null = null;
  private sink: TransportSink | null = null;
  private online: boolean = false;

  private serviceUuid: string = '';
  private rxUuid: string = '';
  private txUuid: string = '';
  private rxChar: ble.BLECharacteristic | null = null;
  private txChar: ble.BLECharacteristic | null = null;

  kind(): string {
    return 'ble';
  }

  isConnected(): boolean {
    return this.online;
  }

  connect(target: string, sink: TransportSink): void {
    this.sink = sink;
    const parts: string[] = target.split('|');
    if (parts.length < 4) {
      this.emit(LinkState.OFFLINE, 'BLE 目标格式应为 MAC|service|rx|tx');
      return;
    }
    const mac: string = parts[0];
    this.serviceUuid = parts[1].toLowerCase();
    this.rxUuid = parts[2].toLowerCase();
    this.txUuid = parts[3].toLowerCase();

    this.emit(LinkState.CONNECTING, 'BLE ' + mac);

    const dev: ble.GattClientDevice = ble.createGattClientDevice(mac);
    this.dev = dev;

    dev.on('BLEConnectionStateChange', (st: ble.BLEConnectionChangeState) => {
      if (st.state === constant.ProfileConnectionState.STATE_CONNECTED) {
        this.emit(LinkState.ONLINE, 'BLE connected');
        this.discover(dev);
      } else if (st.state === constant.ProfileConnectionState.STATE_DISCONNECTED) {
        this.online = false;
        this.emit(LinkState.OFFLINE, 'BLE disconnected');
      }
    });

    dev.on('BLECharacteristicChange', (ch: ble.BLECharacteristic) => {
      if (ch.characteristicUuid.toLowerCase() !== this.txUuid) {
        return;
      }
      const text: string = this.bytesToString(new Uint8Array(ch.characteristicValue));
      if (this.sink !== null) {
        this.sink.onText(text);
      }
    });

    dev.connect();
  }

  private discover(dev: ble.GattClientDevice): void {
    dev.getServices().then((services: Array<ble.GattService>) => {
      for (let i = 0; i < services.length; i++) {
        const svc: ble.GattService = services[i];
        if (svc.serviceUuid.toLowerCase() !== this.serviceUuid) {
          continue;
        }
        for (let j = 0; j < svc.characteristics.length; j++) {
          const ch: ble.BLECharacteristic = svc.characteristics[j];
          const uuid: string = ch.characteristicUuid.toLowerCase();
          if (uuid === this.rxUuid) {
            this.rxChar = ch;
          } else if (uuid === this.txUuid) {
            this.txChar = ch;
          }
        }
      }
      const tx: ble.BLECharacteristic | null = this.txChar;
      if (tx === null) {
        this.emit(LinkState.OFFLINE, 'BLE 未找到 tx 特征');
        return;
      }
      dev.setCharacteristicChangeNotification(tx, true)
        .then(() => {
          this.online = true;
          hilog.info(0x0000, TAG, 'BLE notify enabled');
        })
        .catch((e: Error) => {
          hilog.error(0x0000, TAG, 'enable notify failed');
        });
    }).catch((e: Error) => {
      this.emit(LinkState.OFFLINE, 'BLE 服务发现失败');
    });
  }

  disconnect(): void {
    this.online = false;
    this.rxChar = null;
    this.txChar = null;
    const dev: ble.GattClientDevice | null = this.dev;
    this.dev = null;
    if (dev !== null) {
      dev.off('BLEConnectionStateChange');
      dev.off('BLECharacteristicChange');
      dev.disconnect();
      dev.close();
    }
  }

  send(text: string): boolean {
    const dev: ble.GattClientDevice | null = this.dev;
    const rx: ble.BLECharacteristic | null = this.rxChar;
    if (dev === null || rx === null || !this.online) {
      return false;
    }
    const payload: ble.BLECharacteristic = {
      serviceUuid: this.serviceUuid,
      characteristicUuid: this.rxUuid,
      characteristicValue: this.stringToBytes(text).buffer as ArrayBuffer,
      descriptors: new Array<ble.BLEDescriptor>(),
    };
    dev.writeCharacteristicValue(payload, ble.GattWriteType.WRITE_NO_RESPONSE)
      .catch((e: Error) => {
        hilog.warn(0x0000, TAG, 'BLE write failed');
      });
    return true;
  }

  private bytesToString(bytes: Uint8Array): string {
    const decoder: util.TextDecoder = util.TextDecoder.create('utf-8');
    return decoder.decodeToString(bytes);
  }

  private stringToBytes(text: string): Uint8Array {
    const encoder: util.TextEncoder = new util.TextEncoder();
    return encoder.encodeInto(text);
  }

  private emit(state: LinkState, detail: string): void {
    if (this.sink !== null) {
      this.sink.onState(state, detail);
    }
  }
}
