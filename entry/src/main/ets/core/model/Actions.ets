/**
 * 下行动作名（手机 → 电脑中继 → 游戏动作）。
 *
 * 这些字符串是直接交给游戏 TriggerGameAction 的 action_name，必须逐字等于
 * 游戏 ListTriggerableActions 返回的名字（v_ 开头的官方动作名）。
 * 以前这里写的是 quantum.spool 这类内部短名，mock 能认（中继自己解释），
 * 但 LIVE 下游戏一律回"未知动作"，表现就是按钮点了没反应。
 *
 * 已对照 sc-5.0.4 实测清单（191 条）核对，不要凭印象再加名字。
 */
export class Actions {
  static readonly GEAR_TOGGLE: string = 'v_toggle_landing_system';
  static readonly VTOL_TOGGLE: string = 'v_vtol_toggle';
  static readonly LIGHTS_TOGGLE: string = 'v_lights';
  static readonly MASTER_NAV: string = 'v_master_mode_set_nav';
  static readonly MASTER_SCM: string = 'v_master_mode_set_scm';
  /** 5.0 的清单里已经没有 stealth 主模式，只剩 NAV / SCM 和"循环" */
  static readonly MASTER_CYCLE: string = 'v_master_mode_cycle';
  static readonly QT_SPOOL: string = 'v_toggle_qdrive_engagement';
  /** 声呐 ping：官方 5.0 里唯一真正下发的扫描动作名 */
  static readonly PING: string = 'v_invoke_ping';
  /**
   * 官方没有"量子校准"这个动作：对准是按住量子键后由飞船自己推进的，
   * 所以目标那块只做展示，空串表示不可下发。
   */
  static readonly QT_CALIBRATE: string = '';
  static readonly PWR_WEAPONS: string = 'v_power_toggle_weapons';
  static readonly PWR_ENGINES: string = 'v_power_toggle_thrusters';
  static readonly PWR_SHIELDS: string = 'v_power_toggle_shields';
  /** 清单里没有独立的生命支持动作，留空免得点了发个假动作 */
  static readonly PWR_LIFE: string = '';
  static readonly SEAT_EJECT: string = 'v_eject';
  static readonly DOORS_TOGGLE: string = 'v_toggle_all_doors';
  static readonly COUPLED_TOGGLE: string = 'v_ifcs_vector_decoupling_toggle';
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
    return '量子';
  } else if (a === Actions.MASTER_SCM) {
    return 'COMBAT';
  } else if (a === Actions.MASTER_NAV) {
    return 'NAV';
  }
  return a;
}
