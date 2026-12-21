import { LinkState } from '../model/TelemetryModel';
import { ITransport, TransportSink } from './ITransport';
import { WsTransport } from './WsTransport';
import { BleTransport } from './BleTransport';
import { UsbTransport } from './UsbTransport';

/**
 * 传输层统一出口。
 *
 * 上层（API 代理层）只调用 open / send / close，绝不 import 具体通道实现。
 * 换 WiFi、USB、蓝牙只是换一个 kind 字符串，代理层代码零改动 —— 这就是
 * 用户要的"放数据从一个统一模块出来"。
 */
export class TransportManager implements TransportSink {
  private listener: TransportSink | null = null;
  private current: ITransport | null = null;
  private currentKind: string = '';
  private wifi: WsTransport = new WsTransport();
  private usb: UsbTransport = new UsbTransport();
  private ble: BleTransport = new BleTransport();

  /** 注册上层监听（API 代理层） */
  setListener(sink: TransportSink): void {
    this.listener = sink;
  }

  /** 打开通道。kind: wifi / usb / ble */
  open(kind: string, target: string): void {
    this.close();
    let t: ITransport = this.wifi;
    if (kind === 'usb') {
      t = this.usb;
    } else if (kind === 'ble') {
      t = this.ble;
    }
    this.current = t;
    this.currentKind = t.kind();
    t.connect(target, this);
  }

  /** 关闭当前通道 */
  close(): void {
    const t: ITransport | null = this.current;
    this.current = null;
    this.currentKind = '';
    if (t !== null) {
      t.disconnect();
    }
  }

  /** 发送一帧文本，返回是否已交给通道 */
  send(text: string): boolean {
    const t: ITransport | null = this.current;
    if (t === null) {
      return false;
    }
    return t.send(text);
  }

  isOpen(): boolean {
    const t: ITransport | null = this.current;
    if (t === null) {
      return false;
    }
    return t.isConnected();
  }

  activeKind(): string {
    return this.currentKind;
  }

  // ---- TransportSink ----

  onText(text: string): void {
    if (this.listener !== null) {
      this.listener.onText(text);
    }
  }

  onState(state: LinkState, detail: string): void {
    if (this.listener !== null) {
      this.listener.onState(state, detail);
    }
  }
}

/** 全局单例：全 App 只有一条数据管道 */
export const transportManager: TransportManager = new TransportManager();
