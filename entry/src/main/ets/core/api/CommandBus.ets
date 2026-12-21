import { hilog } from '@kit.PerformanceAnalysisKit';
import { buildCmd } from '../model/WireProtocol';

/** 发送一帧文本的能力（由 API 代理层注入，避免命令总线直接依赖传输层） */
export interface FrameSender {
  sendText(text: string): boolean;
}

/** 一条待确认的命令 */
class PendingCmd {
  id: string = '';
  action: string = '';
  arg: number = 0;
  sentAt: number = 0;
  retried: boolean = false;
}

/**
 * 命令总线：把 UI 的点击变成可靠的一次下发。
 *
 * 解决三个真实问题：
 *   1. 连点去抖 —— 起落架那种开关，200ms 内重复点没有意义，还会把中继搞乱
 *   2. 弱网重发 —— 800ms 没有 ack 就重发一次，1.6s 仍无 ack 判失败
 *   3. 失败可见 —— UI 能拿到 lastError，做一次性红闪，而不是静默丢失
 *
 * 全部命令都是「幂等动作」语义（toggle / set），所以重发是安全的。
 */
export class CommandBus {
  /** 同动作去抖窗口 */
  static readonly DEBOUNCE_MS: number = 180;
  /** 首次重发阈值 */
  static readonly RETRY_MS: number = 800;
  /** 判定失败阈值 */
  static readonly TIMEOUT_MS: number = 1600;

  private sender: FrameSender | null = null;
  private seq: number = 0;
  private pending: Map<string, PendingCmd> = new Map<string, PendingCmd>();
  private lastSentAt: Map<string, number> = new Map<string, number>();

  /** 成功/失败计数，供 UI 显示 */
  ackOk: number = 0;
  ackFail: number = 0;
  lastError: string = '';
  lastAction: string = '';

  attach(sender: FrameSender): void {
    this.sender = sender;
  }

  /** 提交一条命令；返回命令 id，空串表示被去抖丢弃 */
  submit(action: string, arg: number): string {
    const s: FrameSender | null = this.sender;
    if (s === null) {
      this.lastError = '链路未就绪';
      return '';
    }
    const now: number = Date.now();
    const last: number | undefined = this.lastSentAt.get(action);
    if (last !== undefined && now - last < CommandBus.DEBOUNCE_MS) {
      return '';
    }
    this.lastSentAt.set(action, now);

    this.seq++;
    const id: string = 'c-' + this.seq;
    const p: PendingCmd = new PendingCmd();
    p.id = id;
    p.action = action;
    p.arg = arg;
    p.sentAt = now;
    p.retried = false;
    this.pending.set(id, p);
    this.lastAction = action;

    const ok: boolean = s.sendText(buildCmd(id, action, arg));
    if (!ok) {
      this.pending.delete(id);
      this.lastError = '发送失败：通道未连接';
      this.ackFail++;
      return '';
    }
    return id;
  }

  /** 收到 ack；返回该 id 对应的动作名，UI 靠它判断是不是自己那条回了 */
  onAck(id: string, ok: boolean, err: string): string {
    const p: PendingCmd | undefined = this.pending.get(id);
    this.pending.delete(id);
    const act: string = p === undefined ? '?' : p.action;
    if (ok) {
      this.ackOk++;
      this.lastError = '';
      hilog.info(0x0000, 'stantonlink', 'ack OK   %{public}s  ok=%{public}d fail=%{public}d',
        act, this.ackOk, this.ackFail);
    } else {
      this.ackFail++;
      this.lastError = err.length > 0 ? ('命令被拒绝: ' + act + ' / ' + err) : ('命令被拒绝: ' + act);
      hilog.error(0x0000, 'stantonlink', 'ack FAIL %{public}s  reason=%{public}s',
        act, err.length > 0 ? err : '未知');
    }
    return p === undefined ? '' : p.action;
  }

  /** 心跳驱动：处理超时重发与失败判定 */
  tick(now: number): void {
    const s: FrameSender | null = this.sender;
    if (s === null) {
      return;
    }
    const expired: string[] = [];
    this.pending.forEach((p: PendingCmd, key: string) => {
      const elapsed: number = now - p.sentAt;
      if (elapsed >= CommandBus.TIMEOUT_MS) {
        expired.push(key);
        return;
      }
      if (!p.retried && elapsed >= CommandBus.RETRY_MS) {
        p.retried = true;
        p.sentAt = now;
        s.sendText(buildCmd(p.id, p.action, p.arg));
      }
    });
    for (let i = 0; i < expired.length; i++) {
      const key: string = expired[i];
      this.pending.delete(key);
      this.ackFail++;
      this.lastError = '命令超时未确认';
    }
  }

  pendingCount(): number {
    return this.pending.size;
  }

  reset(): void {
    this.pending.clear();
    this.lastSentAt.clear();
    this.lastError = '';
  }
}
