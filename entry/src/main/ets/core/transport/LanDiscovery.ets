import { socket, connection } from '@kit.NetworkKit';
import { buffer } from '@kit.ArkTS';
import { hilog } from '@kit.PerformanceAnalysisKit';

const TAG: string = 'SL-LanDiscovery';

/**
 * 局域网中继自动发现（UDP 广播）。
 *
 * 协议与 pc-relay/relay.js 的 startDiscovery() 对齐：
 *   手机 → 广播  "SLINK?"（≤32 字节）
 *   中继 → 单播  "SLINK!" + JSON {svc,ver,name,ws,host,port,mode,hz,alts}
 *
 * 为什么不用 mDNS：中继是纯 Node 脚本、要能在 Windows 上裸跑，dgram 零依赖；
 * mDNS 得在 PC 侧额外装 bonjour 服务，且部分路由器屏蔽 5353。
 *
 * 空转成本：只在 scan() 的两秒内开 socket，结束立刻 close，不在后台常驻。
 */

export interface RelayCandidate {
  host: string;
  port: number;
  name: string;
  mode: string;
  hz: number;
  ws: string;
}

/** 中继回包结构（字段全部可选，缺了就用兜底值） */
interface RelayReply {
  svc?: string;
  ver?: number;
  name?: string;
  ws?: string;
  host?: string;
  port?: number;
  mode?: string;
  hz?: number;
  alts?: string[];
}

export class LanDiscovery {
  /** 探测包内容，必须和中继端 startDiscovery 里的判断一致 */
  static readonly PROBE: string = 'SLINK?';
  static readonly REPLY_PREFIX: string = 'SLINK!';
  static readonly SVC: string = 'stantonlink.relay';
  static readonly DEFAULT_PORT: number = 8765;

  /** 取本机局域网 IPv4，用来推算定向广播地址；失败返回空串 */
  static async localIp(): Promise<string> {
    try {
      const net: connection.NetHandle = await connection.getDefaultNet();
      if (net === null || net.netId === 0) {
        return '';
      }
      const props: connection.ConnectionProperties = await connection.getConnectionProperties(net);
      if (props.linkAddresses === undefined) {
        return '';
      }
      for (const la of props.linkAddresses) {
        const ip: string = la.address.address;
        if (ip.indexOf('.') > 0 && ip.indexOf('127.') !== 0) {
          return ip;
        }
      }
    } catch (e) {
      hilog.warn(0x0001, TAG, 'localIp failed');
    }
    return '';
  }

  /** 广播目标：全局广播 + 本网段定向广播（有些系统丢 255.255.255.255） */
  private static targets(localIp: string): string[] {
    const list: string[] = ['255.255.255.255'];
    const parts: string[] = localIp.split('.');
    if (parts.length === 4 && localIp.length > 0) {
      const subnet: string = parts[0] + '.' + parts[1] + '.' + parts[2] + '.255';
      if (list.indexOf(subnet) < 0) {
        list.push(subnet);
      }
    }
    return list;
  }

  private static sleep(ms: number): Promise<void> {
    return new Promise<void>((resolve: () => void) => {
      setTimeout(() => {
        resolve();
      }, ms);
    });
  }

  /**
   * 扫描局域网里的中继。
   * @param port     探测与回包用的 UDP 端口（与中继端口一致，默认 8765）
   * @param timeoutMs 收集窗口，默认 2000ms
   */
  static async scan(port: number, timeoutMs: number): Promise<RelayCandidate[]> {
    const p: number = (port > 0 && port < 65536) ? port : LanDiscovery.DEFAULT_PORT;
    const window: number = (timeoutMs > 0) ? timeoutMs : 2000;
    const local: string = await LanDiscovery.localIp();
    const bcasts: string[] = LanDiscovery.targets(local);
    const found: Map<string, RelayCandidate> = new Map<string, RelayCandidate>();

    let udp: socket.UDPSocket | null = null;
    try {
      udp = socket.constructUDPSocketInstance();
      await udp.bind({ address: '0.0.0.0', port: 0, family: 1 });
      await udp.setExtraOptions({ broadcast: true });
    } catch (e) {
      hilog.warn(0x0001, TAG, 'udp bind failed');
      return [];
    }

    udp.on('message', (info: socket.SocketMessageInfo) => {
      let txt: string = '';
      try {
        txt = buffer.from(info.message).toString('utf-8');
      } catch (e) {
        return;
      }
      if (txt.indexOf(LanDiscovery.REPLY_PREFIX) !== 0) {
        return;
      }
      let r: RelayReply | null = null;
      try {
        r = JSON.parse(txt.substring(LanDiscovery.REPLY_PREFIX.length)) as RelayReply;
      } catch (e) {
        return;
      }
      if (r === null || r.svc === undefined || r.svc !== LanDiscovery.SVC) {
        return;
      }
      const host: string = (r.host !== undefined && r.host.length > 0) ? r.host : info.remoteInfo.address;
      const rport: number = (r.port !== undefined && r.port > 0) ? r.port : p;
      const key: string = host + ':' + rport;
      if (found.has(key)) {
        return;
      }
      const cand: RelayCandidate = {
        host: host,
        port: rport,
        name: (r.name !== undefined && r.name.length > 0) ? r.name : host,
        mode: (r.mode !== undefined) ? r.mode : 'live',
        hz: (r.hz !== undefined) ? r.hz : 0,
        ws: (r.ws !== undefined) ? r.ws : ''
      };
      found.set(key, cand);
      hilog.info(0x0001, TAG, 'found relay %{public}s', key);
    });

    const deadline: number = Date.now() + window;
    while (Date.now() < deadline) {
      for (const t of bcasts) {
        try {
          await udp.send({
            data: LanDiscovery.PROBE,
            address: { address: t, port: p, family: 1 }
          });
        } catch (e) {
          // 某个广播地址不可用不影响其它地址
        }
      }
      await LanDiscovery.sleep(320);
    }

    try {
      udp.off('message');
    } catch (e) {
      // 忽略
    }
    try {
      udp.close();
    } catch (e) {
      // 忽略
    }

    const out: RelayCandidate[] = [];
    found.forEach((v: RelayCandidate) => {
      out.push(v);
    });
    hilog.info(0x0001, TAG, 'scan done, local=%{public}s, hits=%{public}d', local, out.length);
    return out;
  }
}
