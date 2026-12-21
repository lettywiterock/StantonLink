import { LinkState } from '../model/TelemetryModel';

/**
 * 链路质量度量。
 *
 * 三个指标分开算，因为它们回答不同问题，混在一起就不可诊断了：
 *   rtt   —— 链路往返（ping/pong），反映网络本身
 *   age   —— 数据年龄（本地 now - 游戏侧时间戳 t），反映"我看到的画面落后现实多久"
 *   rxHz  —— 实际入帧速率，反映代理层节流是否生效、有没有被压垮
 */
export class LinkQuality {
  /** 平滑后的往返时延，ms；-1 表示尚未测到 */
  rttMs: number = -1;
  /** 抖动：相邻两次 RTT 的绝对差（EMA） */
  jitterMs: number = 0;
  /** 数据年龄，ms */
  ageMs: number = 0;
  /** 实际入帧速率 */
  rxHz: number = 0;
  /** 序号断档累计（丢帧数） */
  seqGap: number = 0;
  /** 连接建立时刻 */
  onlineSince: number = 0;

  private lastSeq: number = -1;
  private rxCount: number = 0;
  private windowStart: number = 0;
  private lastRtt: number = -1;

  reset(): void {
    this.rttMs = -1;
    this.jitterMs = 0;
    this.ageMs = 0;
    this.rxHz = 0;
    this.seqGap = 0;
    this.lastSeq = -1;
    this.rxCount = 0;
    this.windowStart = 0;
    this.lastRtt = -1;
  }

  markOnline(now: number): void {
    this.onlineSince = now;
    this.windowStart = now;
    this.rxCount = 0;
    this.lastSeq = -1;
  }

  /** 收到一帧：更新序号断档与入帧率 */
  onFrame(seq: number, now: number): void {
    if (seq > 0) {
      if (this.lastSeq >= 0 && seq > this.lastSeq + 1) {
        this.seqGap += (seq - this.lastSeq - 1);
      }
      this.lastSeq = seq;
    }
    this.rxCount++;
    if (this.windowStart === 0) {
      this.windowStart = now;
    }
    const span: number = now - this.windowStart;
    if (span >= 1000) {
      this.rxHz = Math.round(this.rxCount * 1000 / span);
      this.rxCount = 0;
      this.windowStart = now;
    }
  }

  /** 收到 pong：EMA 平滑 RTT，α=0.25 */
  onRtt(rtt: number): void {
    if (rtt < 0) {
      return;
    }
    if (this.rttMs < 0) {
      this.rttMs = rtt;
    } else {
      this.rttMs = this.rttMs * 0.75 + rtt * 0.25;
    }
    if (this.lastRtt >= 0) {
      const d: number = Math.abs(rtt - this.lastRtt);
      this.jitterMs = this.jitterMs * 0.8 + d * 0.2;
    }
    this.lastRtt = rtt;
  }

  /** 用帧里的游戏时间戳更新数据年龄 */
  onFrameStamp(frameT: number, now: number): void {
    if (frameT > 0) {
      const age: number = now - frameT;
      this.ageMs = age < 0 ? 0 : age;
    }
  }

  stateLabel(state: LinkState): string {
    if (state === LinkState.ONLINE) {
      return '在线';
    } else if (state === LinkState.CONNECTING) {
      return '连接中';
    } else if (state === LinkState.STALE) {
      return '数据停滞';
    } else if (state === LinkState.LOST) {
      return '已断开';
    }
    return '离线';
  }
}
