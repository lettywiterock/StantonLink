import { CrewRole, GameState, Locomotion, OperatorMode, UiMode } from '../model/TelemetryModel';

/**
 * 双模式状态机。
 *
 * 判定依据（优先级从高到低）：
 *   1. operatorMode 明确处于飞行/炮塔/采矿等舰载操作 → 飞船模式
 *   2. locomotion = SEATED 且 crewRole = PILOT → 飞船模式（PTU 未给 operatorMode 时的兜底）
 *   3. locomotion = SEATED 且有载具名 → 飞船模式（坐在座位上就算在船上）
 *   4. 其余 → 常态模式（FPS / EVA / 地面）
 *
 * 迟滞（hysteresis）是必须的：上下船的过程里字段会连跳几帧，
 * 若直接跟随会看到界面反复横跳。这里要求候选状态稳定保持 HOLD_MS 才真正切换。
 */
export class ModeResolver {
  /** 候选状态需稳定多久才切换 */
  static readonly HOLD_MS: number = 280;

  private stable: UiMode = UiMode.BOOT;
  private candidate: UiMode = UiMode.BOOT;
  private candidateSince: number = 0;

  current(): UiMode {
    return this.stable;
  }

  reset(): void {
    this.stable = UiMode.BOOT;
    this.candidate = UiMode.BOOT;
    this.candidateSince = 0;
  }

  resolve(now: number, gameState: number, locomotion: number, crewRole: number,
    operatorMode: number, hasVehicleName: boolean): UiMode {
    let want: UiMode = UiMode.BOOT;

    if (gameState !== GameState.IN_GAME) {
      want = UiMode.BOOT;
    } else if (locomotion === Locomotion.SEATED && this.isShipOperatorMode(operatorMode)) {
      // operatorMode 只在坐着时有效；下车后它会残留上一次的模式（实测残留 COMBAT=3），
      // 不跟着 locomotion 一起判断就会把人锁死在飞船面板上。
      want = UiMode.SHIP;
    } else if (locomotion === Locomotion.SEATED && crewRole === CrewRole.PILOT) {
      want = UiMode.SHIP;
    } else if (locomotion === Locomotion.SEATED && hasVehicleName) {
      want = UiMode.SHIP;
    } else {
      want = UiMode.NORMAL;
    }

    if (want === this.stable) {
      this.candidate = want;
      this.candidateSince = now;
      return this.stable;
    }

    if (want !== this.candidate) {
      this.candidate = want;
      this.candidateSince = now;
    }

    // BOOT → 任意状态：不等待，避免开局空白太久
    if (this.stable === UiMode.BOOT) {
      this.stable = want;
      this.candidateSince = now;
      return this.stable;
    }

    if (now - this.candidateSince >= ModeResolver.HOLD_MS) {
      this.stable = this.candidate;
    }
    return this.stable;
  }

  private isShipOperatorMode(m: number): boolean {
    return m === OperatorMode.FLIGHT
      || m === OperatorMode.COMBAT
      || m === OperatorMode.TURRET
      || m === OperatorMode.MISSILE
      || m === OperatorMode.SCANNING
      || m === OperatorMode.MINING
      || m === OperatorMode.QUANTUM_NAVIGATION
      || m === OperatorMode.REFUEL
      || m === OperatorMode.SALVAGE;
  }

  /** 头部展示用的模式名 */
  modeLabel(mode: UiMode): string {
    if (mode === UiMode.SHIP) {
      return '飞船模式';
    } else if (mode === UiMode.NORMAL) {
      return '常态模式';
    }
    return '待进入游戏';
  }

  /** 二次信息：座舱/步行/EVA */
  subLabel(locomotion: number, crewRole: number): string {
    if (locomotion === Locomotion.SEATED) {
      if (crewRole === CrewRole.PILOT) {
        return '驾驶位';
      } else if (crewRole === CrewRole.GUNNER) {
        return '炮塔位';
      }
      return '座位';
    } else if (locomotion === Locomotion.EVA) {
      return '舱外活动';
    } else if (locomotion === Locomotion.ON_FOOT) {
      return '步行';
    }
    return '';
  }
}
