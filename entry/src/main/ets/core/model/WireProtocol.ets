import { IBoolKV, INumKV, IStrKV } from './TelemetryModel';

/**
 * 手机 ↔ 电脑中继 的线协议（WebSocket 文本帧，一帧一条 JSON）
 *
 * 上行（App → PC）
 *   {"op":"hello","ver":1,"hz":10,"want":["vitals","ship"]}
 *   {"op":"ping","ts":1730000000000}
 *   {"op":"cmd","id":"c-17","action":"gear","arg":1}
 *
 * 下行（PC → App）
 *   {"op":"welcome","ver":1,"hz":20,"caps":["snap","delta"]}
 *   {"op":"snap","seq":1,"t":1730000000123,"n":[...],"s":[...],"b":[...]}   // 全量，连接/重同步时
 *   {"op":"d","seq":2,"t":1730000000173,"n":[...],"b":[...]}               // 增量，仅变化字段
 *   {"op":"pong","ts":1730000000000,"ts2":1730000000003}
 *   {"op":"ack","id":"c-17","ok":true}
 *
 * 设计要点：
 *   - 数值/字符串/布尔分三组发送，避免 union 类型在 ArkTS 侧带来的解析成本
 *   - 只发变化字段（delta），20Hz 全量在 BLE 上不可行
 *   - 用 t（游戏侧时间戳）与 ping 分别度量「数据年龄」与「链路 RTT」
 */
export class Ops {
  static readonly HELLO: string = 'hello';
  static readonly WELCOME: string = 'welcome';
  static readonly SNAP: string = 'snap';
  static readonly DELTA: string = 'd';
  static readonly PING: string = 'ping';
  static readonly PONG: string = 'pong';
  static readonly CMD: string = 'cmd';
  static readonly ACK: string = 'ack';
  static readonly EVT: string = 'evt';
}

/** 协议版本，升级不兼容字段时 +1 */
export const PROTO_VERSION: number = 1;

/** 一帧的通用结构，按 op 取用其中的字段 */
export interface WireFrame {
  op: string;
  ver?: number;
  seq?: number;
  t?: number;
  ts?: number;
  ts2?: number;
  hz?: number;
  id?: string;
  ok?: boolean;
  err?: string;
  action?: string;
  arg?: number;
  n?: INumKV[];
  s?: IStrKV[];
  b?: IBoolKV[];
}

/** 构建 hello 帧 */
export function buildHello(hz: number): string {
  const f: WireFrame = { op: Ops.HELLO, ver: PROTO_VERSION, hz: hz };
  return JSON.stringify(f);
}

/** 构建 ping 帧 */
export function buildPing(ts: number): string {
  const f: WireFrame = { op: Ops.PING, ts: ts };
  return JSON.stringify(f);
}

/** 构建命令帧 */
export function buildCmd(id: string, action: string, arg: number): string {
  const f: WireFrame = { op: Ops.CMD, id: id, action: action, arg: arg };
  return JSON.stringify(f);
}
