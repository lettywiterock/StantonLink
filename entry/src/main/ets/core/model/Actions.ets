/**
 * 下行动作名（手机 → 电脑中继 → 游戏动作）。
 * PC 端 pc-relay 必须与这里保持同一套字符串，改一处必须改两边。
 */
export class Actions {
  static readonly GEAR_TOGGLE: string = 'gear.toggle';
  static readonly VTOL_TOGGLE: string = 'vtol.toggle';
  static readonly LIGHTS_TOGGLE: string = 'lights.toggle';
  static readonly MASTER_NAV: string = 'master.nav';
  static readonly MASTER_SCM: string = 'master.scm';
  static readonly MASTER_STEALTH: string = 'master.stealth';
  static readonly QT_SPOOL: string = 'quantum.spool';
  static readonly QT_CALIBRATE: string = 'quantum.calibrate';
  static readonly PWR_WEAPONS: string = 'power.weapons';
  static readonly PWR_ENGINES: string = 'power.engines';
  static readonly PWR_SHIELDS: string = 'power.shields';
  static readonly PWR_LIFE: string = 'power.lifesupport';
  static readonly SEAT_EJECT: string = 'seat.eject';
}

/** 动作 → 中文名（用于错误提示与日志） */
export function actionLabel(a: string): string {
  if (a === Actions.GEAR_TOGGLE) {
    return '起落架';
  } else if (a === Actions.VTOL_TOGGLE) {
    return 'VTOL';
  } else if (a === Actions.LIGHTS_TOGGLE) {
    return '灯光';
  } else if (a === Actions.QT_SPOOL) {
    return '量子校准';
  } else if (a === Actions.MASTER_SCM) {
    return 'SCM';
  } else if (a === Actions.MASTER_NAV) {
    return 'NAV';
  }
  return a;
}
