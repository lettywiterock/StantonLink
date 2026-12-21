import { webSocket } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { LinkState } from '../model/TelemetryModel';
import { ITransport, TransportSink } from './ITransport';

const TAG: string = 'SL-WsTransport';

/**
 * WiFi 局域网 / USB 网络共享 通道。
 *
 * 两者本质都是 TCP，因此共用同一实现：
 *   - WiFi：ws://<电脑局域网IP>:8765/link
 *   - USB ：手机开启「USB 网络共享」后，网关固定，走 ws://192.168.42.129:8765/link
 *           （或用 hdc rport 把 PC 端口映射到本地后连 ws://127.0.0.1:8765/link）
 */
export class WsTransport implements ITransport {
  private ws: webSocket.WebSocket | null = null;
  private sink: TransportSink | null = null;
  private online: boolean = false;

  kind(): string {
    return 'wifi';
  }

  isConnected(): boolean {
    return this.online;
  }

  connect(target: string, sink: TransportSink): void {
    this.sink = sink;
    this.emit(LinkState.CONNECTING, target);

    const ws: webSocket.WebSocket = webSocket.createWebSocket();
    this.ws = ws;

    ws.on('open', (err: BusinessError, value: Object) => {
      this.online = true;
      this.emit(LinkState.ONLINE, 'connected');
    });

    ws.on('message', (err: BusinessError, value: string | ArrayBuffer) => {
      if (typeof value === 'string') {
        if (this.sink !== null) {
          this.sink.onText(value);
        }
      }
    });

    ws.on('close', (err: BusinessError, value: webSocket.CloseResult) => {
      this.online = false;
      let code: number = -1;
      if (value !== undefined && value !== null) {
        code = value.code;
      }
      this.emit(LinkState.OFFLINE, 'closed code=' + code);
    });

    ws.on('error', (err: BusinessError) => {
      this.online = false;
      hilog.warn(0x0000, TAG, 'ws error: %{public}s', JSON.stringify(err));
      this.emit(LinkState.OFFLINE, 'socket error');
    });

    ws.connect(target, (err: BusinessError, ok: boolean) => {
      if (err) {
        this.online = false;
        this.emit(LinkState.OFFLINE, 'connect failed: ' + err.code);
      }
    });
  }

  disconnect(): void {
    this.online = false;
    const ws: webSocket.WebSocket | null = this.ws;
    this.ws = null;
    if (ws !== null) {
      ws.off('open');
      ws.off('message');
      ws.off('close');
      ws.off('error');
      ws.close((err: BusinessError, ok: boolean) => {
        hilog.info(0x0000, TAG, 'ws closed');
      });
    }
  }

  send(text: string): boolean {
    const ws: webSocket.WebSocket | null = this.ws;
    if (ws === null || !this.online) {
      return false;
    }
    ws.send(text, (err: BusinessError, ok: boolean) => {
      if (err) {
        hilog.warn(0x0000, TAG, 'send failed: %{public}d', err.code);
      }
    });
    return true;
  }

  private emit(state: LinkState, detail: string): void {
    if (this.sink !== null) {
      this.sink.onState(state, detail);
    }
  }
}
