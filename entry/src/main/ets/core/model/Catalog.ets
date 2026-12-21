/**
 * 操控面板的动作目录。
 *
 * 设计依据：官方遥测的动作是约 191 个「离散开关」，没有摇杆/油门这类连续轴，
 * 所以面板只做开关类操作，不做驾驶。
 *
 * 屏幕结构（横屏 MFD）：
 *   中心 = 主功能（三角电力分配 + 护盾膜 + 速度/加速度火炬）
 *   两侧 = 环绕小开关（起落架、VTOL、船灯、主电源这类）
 *   中心与两侧都不分页、不分状态：飞行只有一套面板，作业功能用「矿头」按需伸出。
 */
export interface TileDef {
  id: string;      // 下行动作名，PC 中继按同名透传给游戏
  label: string;   // 中文主标
  en: string;      // 英文小标（舰载件都带英文，便于形成肌肉记忆）
  hold: number;    // 长按确认时长（毫秒），0 表示单击即发
  spark: string;   // 该按钮上挂哪条历史曲线：shield / speed / fuel / 空=无
}

/** 一个状态的完整布局：左右各一列环绕按钮（2 行 × 2 列） */
export interface RingDef {
  mode: number;          // 0 巡航 1 战斗 2 采矿 3 打捞
  name: string;
  en: string;
  left: TileDef[];
  right: TileDef[];
}

export class Catalog {
  /** 飞行（唯一一套）：构型 + 常规系统 + 作业入口 */
  static readonly CRUISE: RingDef = {
    mode: 0,
    name: '飞行',
    en: 'FLIGHT',
    left: [
      { id: 'v_toggle_landing_system', label: '起落架', en: 'GEAR', hold: 0, spark: '' },
      { id: 'v_atc_request', label: '呼叫塔台', en: 'ATC', hold: 0, spark: '' },
      { id: 'v_transform_cycle', label: '机翼变形', en: 'WING', hold: 0, spark: '' },
      { id: 'v_ifcs_vector_decoupling_toggle', label: '耦合模式', en: 'COUPLED', hold: 0, spark: '' }
    ],
    right: [
      { id: 'v_power_toggle', label: '主电源', en: 'MASTER PWR', hold: 0, spark: 'fuel' },
      { id: 'v_toggle_qdrive_engagement', label: '量子', en: 'QUANTUM', hold: 0, spark: '' },
      { id: 'v_lights', label: '船灯', en: 'LIGHTS', hold: 0, spark: '' },
      { id: 'v_set_mining_mode', label: '矿头', en: 'MINING MODE', hold: 0, spark: '' }
    ]
  };

  /** 飞行只有一屏：不再按 巡航/战斗/作业 切布局 */
  static readonly RINGS: RingDef[] = [Catalog.CRUISE];

  /** 壳上空出来的四格给常驻次要功能，不随状态变化（自定义槽位后续接这里） */
  static readonly EXTRAS: TileDef[] = [
    { id: 'v_toggle_all_doors', label: '货舱', en: 'CARGO', hold: 0, spark: '' },
    { id: 'v_power_toggle_thrusters', label: '引擎', en: 'ENGINES', hold: 0, spark: 'speed' }
  ];

  /**
   * 三角的三条通道，顺序即顶点顺序：上=武器，左下=护盾，右下=引擎。
   *
   * 官方接口没有「电力百分比」这回事（遥测 power 只有 9 组在线布尔，
   * 动作也只有 set_on/off 与 toggle），所以拖拽只能落到「这一组通不通电」：
   * 权重过阈值就当开，低于阈值就当关。
   */
  static readonly PWR_LABELS: string[] = ['WPN', 'SHD', 'ENG'];
  static readonly PWR_ON: string[] = ['v_power_set_weapons_on', 'v_power_set_shields_on',
    'v_power_set_thrusters_on'];
  static readonly PWR_OFF: string[] = ['v_power_set_weapons_off', 'v_power_set_shields_off',
    'v_power_set_thrusters_off'];
}
