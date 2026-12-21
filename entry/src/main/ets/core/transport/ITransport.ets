import { LinkState } from '../model/TelemetryModel';

/**
 * 传输层统一抽象。
 *
 * 上层（TelemetryApiProxy）只认这一层，不关心底下是 WiFi / 蓝牙 / USB。
 * 每种通道负责：建立连接、把收到的文本帧原样交给 sink、把发送失败的信号如实返回。
 */
export interface ITransport {
  /** 通道标识：wifi / usb / ble */
  kind(): string;

  /** 建立连接。target 的语义由具体通道解释（URL / MAC+UUID 组合串） */
  connect(target: string, sink: TransportSink): void;

  /** 断开并释放资源 */
  disconnect(): void;

  /** 发送一帧文本，返回是否已交给底层 */
  send(text: string): boolean;

  /** 当前是否可用 */
  isConnected(): boolean;
}

/** 通道向上层回调的出口 */
export interface TransportSink {
  /** 收到一帧文本 */
  onText(text: string): void;

  /** 通道状态变化 */
  onState(state: LinkState, detail: string): void;
}
