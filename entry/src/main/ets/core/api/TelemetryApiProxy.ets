import { hilog } from '@kit.PerformanceAnalysisKit';
import { buildPing, Ops, PROTO_VERSION, WireFrame } from '../model/WireProtocol';
import {
  CrewRole, GameState, IBoolKV, INumKV, IStrKV, LinkState, Locomotion, OperatorMode, Paths, UiMode
} from '../model/TelemetryModel';
import { TransportSink } from '../transport/ITransport';
import { transportManager } from '../transport/TransportManager';
import { Settings } from '../config/Settings';
import { CommandBus, FrameSender } from './CommandBus';
import { LinkQuality } from './LinkQuality';
import { ModeResolver } from '../state/ModeResolver';
import { UiBridge } from '../state/UiBridge';

const TAG: string = 'SL-Proxy';

/**
 * API 代理层（核心）。
 *
 * 职责边界：
 *   - 唯一持有「当前遥测状态」（三张 Map），是全 App 的数据源真相
 *   - 吃掉中继下来的每一帧（可能是 20Hz），但只按 UI_INTERVAL_MS(100ms) 向上推
 *     → 这就是「防止高频刷新」的实现位置：数据进来不限速，界面刷新限速
 *   - 维护链路质量（rtt / age / 入帧率 / 丢帧），供 UI 做延迟动态效果
 *   - 承载下行命令（CommandBus），ack / 超时 / 重发都在这里闭环
 *   - 模式判定（FPS / 飞船）也在这里做，UI 拿到的是已经算好的模式
 *
 * 为什么不让 UI 直接读 socket：UI 组件数量多、可见性会变，
 * 一旦各自订阅 20Hz 数据，重渲染次数会随组件数线性放大。
 */
export class TelemetryApiProxy implements TransportSink, FrameSender {
  /** 数据超过这个时间没有更新 → STALE */
  static readonly STALE_MS: number = 1200;
  /** 再超过这个时间 → LOST */
  static readonly LOST_MS: number = 5000;
  /** ping 间隔 */
  static readonly PING_MS: number = 2000;
  /** 心跳/看门狗间隔 */
  static readonly TICK_MS: number = 500;

  readonly lq: LinkQuality = new LinkQuality();
  readonly cmd: CommandBus = new CommandBus();

  private nums: Map<string, number> = new Map<string, number>();
  private strs: Map<string, string> = new Map<string, string>();
  private flags: Map<string, boolean> = new Map<string, boolean>();

  private mode: ModeResolver = new ModeResolver();
  private linkState: LinkState = LinkState.OFFLINE;
  private lastFrameAt: number = 0;
  private frameCount: number = 0;
  private dropped: number = 0;
  private lastEvent: string = '';

  private uiTimer: number = 0;
  private tickTimer: number = 0;
  private pingTimer: number = 0;
  private running: boolean = false;

  // 自动重连：断线后退避重开 transport（2s → 4s → 8s → 10s 封顶）
  private startedAt: number = 0;
  private retries: number = 0;
  private retryGapMs: number = 0;
  private nextRetryAt: number = 0;

  // ---------------- 生命周期 ----------------

  start(): void {
    if (this.running) {
      this.stop();
    }
    const kind: string = Settings.kind();
    const target: string = Settings.target();
    hilog.info(0x0000, TAG, 'start kind=%{public}s target=%{public}s', kind, target);

    this.cmd.attach(this);
    transportManager.setListener(this);
    this.linkState = LinkState.CONNECTING;
    this.running = true;
    this.startedAt = Date.now();
    this.retries = 0;
    this.retryGapMs = 0;
    this.nextRetryAt = 0;

    transportManager.open(kind, target);

    if (this.tickTimer === 0) {
      this.tickTimer = setInterval(() => {
        this.tick();
      }, TelemetryApiProxy.TICK_MS);
    }
    if (this.pingTimer === 0) {
      this.pingTimer = setInterval(() => {
        transportManager.send(buildPing(Date.now()));
      }, TelemetryApiProxy.PING_MS);
    }
  }

  stop(): void {
    this.running = false;
    transportManager.close();
    if (this.tickTimer !== 0) {
      clearInterval(this.tickTimer);
      this.tickTimer = 0;
    }
    if (this.pingTimer !== 0) {
      clearInterval(this.pingTimer);
      this.pingTimer = 0;
    }
    if (this.uiTimer !== 0) {
      clearTimeout(this.uiTimer);
      this.uiTimer = 0;
    }
    this.linkState = LinkState.OFFLINE;
    this.cmd.reset();
    this.lq.reset();
    this.pushUi();
  }

  isRunning(): boolean {
    return this.running;
  }

  currentLink(): LinkState {
    return this.linkState;
  }

  // ---------------- TransportSink ----------------

  onText(text: string): void {
    let f: WireFrame | null = null;
    try {
      f = JSON.parse(text) as WireFrame;
    } catch (e) {
      this.dropped++;
      return;
    }
    if (f === null || f.op === undefined) {
      this.dropped++;
      return;
    }

    const now: number = Date.now();
    this.lastFrameAt = now;
    if (this.linkState === LinkState.STALE || this.linkState === LinkState.LOST) {
      this.linkState = LinkState.ONLINE;
    }

    if (f.op === Ops.SNAP) {
      this.nums.clear();
      this.strs.clear();
      this.flags.clear();
    }
    this.mergeNums(f.n);
    this.mergeStrs(f.s);
    this.mergeFlags(f.b);

    if (f.seq !== undefined) {
      this.lq.onFrame(f.seq, now);
    } else {
      this.lq.onFrame(0, now);
    }
    if (f.t !== undefined) {
      this.lq.onFrameStamp(f.t, now);
    }
    this.frameCount++;

    if (f.op === Ops.PONG) {
      if (f.ts !== undefined) {
        this.lq.onRtt(now - f.ts);
      }
    } else if (f.op === Ops.ACK) {
      let id: string = '';
      if (f.id !== undefined) {
        id = f.id;
      }
      let ok: boolean = false;
      if (f.ok !== undefined) {
        ok = f.ok;
      }
      const ackErr: string = f.err === undefined ? '' : f.err;
      const ackAction: string = this.cmd.onAck(id, ok, ackErr);
      if (ok && ackAction.length > 0) {
        AppStorage.setOrCreate<string>('ui.ackAction', ackAction + '|' + Date.now());
      }
    } else if (f.op === Ops.EVT) {
      if (f.action !== undefined) {
        this.lastEvent = f.action;
      }
    } else if (f.op === Ops.WELCOME) {
      this.lastEvent = 'relay 已握手 ver=' + PROTO_VERSION;
    }

    this.scheduleUi();
  }

  onState(state: LinkState, detail: string): void {
    hilog.info(0x0000, TAG, 'link %{public}d %{public}s', state, detail);
    this.linkState = state;
    if (state === LinkState.ONLINE) {
      const now: number = Date.now();
      this.lastFrameAt = now;
      this.lq.markOnline(now);
      transportManager.send(`{"op":"hello","ver":${PROTO_VERSION},"hz":${Settings.hz()}}`);
    }
    this.pushUi();
  }

  // ---------------- FrameSender ----------------

  sendText(text: string): boolean {
    if (this.linkState !== LinkState.ONLINE) {
      return false;
    }
    return transportManager.send(text);
  }

  // ---------------- 数据合并 ----------------

  private mergeNums(arr: INumKV[] | undefined): void {
    if (arr === undefined) {
      return;
    }
    for (let i = 0; i < arr.length; i++) {
      this.nums.set(arr[i].k, arr[i].v);
    }
  }

  private mergeStrs(arr: IStrKV[] | undefined): void {
    if (arr === undefined) {
      return;
    }
    for (let i = 0; i < arr.length; i++) {
      this.strs.set(arr[i].k, arr[i].v);
    }
  }

  private mergeFlags(arr: IBoolKV[] | undefined): void {
    if (arr === undefined) {
      return;
    }
    for (let i = 0; i < arr.length; i++) {
      this.flags.set(arr[i].k, arr[i].v);
    }
  }

  private n(k: string, d: number): number {
    const v: number | undefined = this.nums.get(k);
    return v === undefined ? d : v;
  }

  private s(k: string, d: string): string {
    const v: string | undefined = this.strs.get(k);
    return v === undefined ? d : v;
  }

  // ---------------- UI 节流推送 ----------------

  private scheduleUi(): void {
    if (this.uiTimer !== 0) {
      return;
    }
    this.uiTimer = setTimeout(() => {
      this.uiTimer = 0;
      this.pushUi();
    }, UiBridge.UI_INTERVAL_MS);
  }

  private pushUi(): void {
    const now: number = Date.now();
    const gs: number = this.n(Paths.GAME_STATE, GameState.UNSPECIFIED);
    const loco: number = this.n(Paths.LOCOMOTION, Locomotion.UNSPECIFIED);
    const crew: number = this.n(Paths.CREW_ROLE, CrewRole.UNSPECIFIED);
    const opm: number = this.n(Paths.OPERATOR_MODE, OperatorMode.UNSPECIFIED);
    const shipName: string = this.s(Paths.SHIP_NAME, '');

    const mode: UiMode = this.mode.resolve(now, gs, loco, crew, opm, shipName.length > 0);
    UiBridge.apply(
      this.nums, this.strs, this.flags,
      mode as number,
      this.mode.modeLabel(mode),
      this.mode.subLabel(loco, crew),
      this.linkState as number,
      this.lq,
      transportManager.activeKind(),
      'snap+delta',
      this.lastEvent
    );
  }

  // ---------------- 看门狗 ----------------

  private tick(): void {
    const now: number = Date.now();
    this.cmd.tick(now);

    if (this.running && this.lastFrameAt > 0) {
      const age: number = now - this.lastFrameAt;
      if (age > TelemetryApiProxy.LOST_MS && this.linkState === LinkState.STALE) {
        this.linkState = LinkState.LOST;
      } else if (age > TelemetryApiProxy.STALE_MS && this.linkState === LinkState.ONLINE) {
        this.linkState = LinkState.STALE;
      }
      this.lq.ageMs = this.lq.ageMs + TelemetryApiProxy.TICK_MS;
    }
    this.autoReconnect(now);
    this.pushUi();
  }

  /**
   * 中继重启、游戏重启、Wi-Fi 抖动都会把长连接弄断，而手机上没人愿意每次去点「重连」。
   * 这里做退避重连：只要还在跑却没数据，就按 2s/4s/8s/10s 重新开一次 transport。
   * 只在"确认死透"（超 LOST_MS）后动手，避免 20Hz 正常帧流被自己打断。
   */
  private autoReconnect(now: number): void {
    if (!this.running) {
      return;
    }
    const base: number = this.lastFrameAt > 0 ? this.lastFrameAt : this.startedAt;
    const silent: number = now - base;
    if (silent < TelemetryApiProxy.LOST_MS) {
      if (this.retries !== 0) {
        this.retries = 0;
        this.retryGapMs = 0;
        this.nextRetryAt = 0;
      }
      return;
    }
    if (now < this.nextRetryAt) {
      return;
    }
    this.retries++;
    this.retryGapMs = Math.min(10000, 2000 * this.retries);
    this.nextRetryAt = now + this.retryGapMs;
    hilog.info(0x0000, TAG, 'auto reconnect #%{public}d', this.retries);
    this.linkState = LinkState.CONNECTING;
    transportManager.close();
    transportManager.open(Settings.kind(), Settings.target());
    this.lastEvent = '自动重连 · 第 ' + this.retries + ' 次';
  }

  // ---------------- 给调试面板用 ----------------

  stats(): string {
    return 'frames=' + this.frameCount + ' drop=' + this.dropped
      + ' rtt=' + Math.round(this.lq.rttMs) + 'ms'
      + ' age=' + Math.round(this.lq.ageMs) + 'ms'
      + ' hz=' + this.lq.rxHz
      + ' gap=' + this.lq.seqGap;
  }
}

/** 全局单例：全 App 一份遥测 */
export const telemetry: TelemetryApiProxy = new TelemetryApiProxy();
