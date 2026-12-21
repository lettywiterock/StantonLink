import { TransportSink } from './ITransport';
import { WsTransport } from './WsTransport';

/**
 * USB 直连通道。
 *
 * 说明（重要）：手机的 USB 口本身不是网络口，HarmonyOS 侧没有"USB 直连 PC 的 socket"这种能力。
 * 现网可用的两条 USB 路线，本质都还是 TCP，所以直接复用 WsTransport：
 *
 *   A. USB 网络共享（推荐，零配置）
 *      手机开「USB 共享网络」→ PC 侧出现一块 RNDIS 网卡，手机网关固定 192.168.42.129
 *      → 连 ws://192.168.42.129:8765/link
 *
 *   B. hdc 端口反向映射（适合调试，不想开共享时）
 *      PC 上执行： hdc rport tcp:8765 tcp:8765
 *      → 手机连 ws://127.0.0.1:8765/link
 *
 * 之所以不做 usbManager 裸 bulk 传输：那样需要在 PC 侧写 libusb 驱动级程序，
 * 且 20Hz 遥测的吞吐要求远低于 TCP 能提供的量级，纯属自找麻烦。
 */
export class UsbTransport extends WsTransport {
  /** USB 共享网络下手机侧的固定网关 */
  static readonly RNDIS_TARGET: string = 'ws://192.168.42.129:8765/link';
  /** hdc rport 映射后的本地回环地址 */
  static readonly RPORT_TARGET: string = 'ws://127.0.0.1:8765/link';

  kind(): string {
    return 'usb';
  }

  connect(target: string, sink: TransportSink): void {
    let url: string = target;
    if (url.length === 0) {
      url = UsbTransport.RNDIS_TARGET;
    }
    super.connect(url, sink);
  }
}
