/**
 * StantonLink - 遥测数据模型
 *
 * 字段路径严格对应 RSI 官方 Star Citizen SDK 5.0.0 Telemetry API 的 proto 字段，
 * 采用「扁平化点路径」表示，例如 vehicle.state.flight.instruments.speed。
 * proto 中的嵌套 message 展开为 a.b.current / a.b.max，repeated 展开为 a.b.0.c。
 */

/** 关键遥测字段路径常量（仅列出本工程消费的部分，其余按需追加） */
export class Paths {
  // ---- Game ----
  static readonly GAME_STATE: string = 'game.state';
  static readonly GAME_MODE: string = 'game.gameMode';
  static readonly GAME_FPS: string = 'game.debug.fps';
  static readonly SHARD_NAME: string = 'game.debug.shardName';
  static readonly NET_PING: string = 'game.debug.network.pingMs';

  // ---- Actor / Player ----
  static readonly LOCOMOTION: string = 'actor.state.locomotion';
  static readonly CREW_ROLE: string = 'actor.state.crewRole';
  static readonly OPERATOR_MODE: string = 'actor.state.operatorMode';
  static readonly PLAYER_NAME: string = 'actor.state.playerName';
  static readonly SEAT_NAME: string = 'actor.state.seatName';
  static readonly UEC: string = 'actor.state.uecBalance';
  static readonly ARMISTICE: string = 'actor.state.location.armisticeZone';
  static readonly JURISDICTION: string = 'actor.state.location.jurisdiction.displayName';

  static readonly HEALTH_CUR: string = 'actor.vitals.health.current';
  static readonly HEALTH_MAX: string = 'actor.vitals.health.max';
  static readonly OXYGEN_CUR: string = 'actor.vitals.oxygen.current';
  static readonly OXYGEN_MAX: string = 'actor.vitals.oxygen.max';
  static readonly HUNGER_CUR: string = 'actor.vitals.hunger.current';
  static readonly THIRST_CUR: string = 'actor.vitals.thirst.current';
  static readonly BODY_TEMP: string = 'actor.vitals.bodyTemperature.current';
  static readonly HEART_RATE: string = 'actor.vitals.heartRate';
  static readonly GRAVITY: string = 'actor.vitals.gravity';

  static readonly ENV_TEMP: string = 'actor.environment.externalTemperature';
  static readonly ENV_BREATHABLE: string = 'actor.environment.breathableAtmosphere';
  static readonly ENV_RADIATION: string = 'actor.environment.ambientRadiationRate';

  static readonly PRESSURE: string = 'actor.vitals.pressure';
  static readonly INTOX: string = 'actor.vitals.intoxicationLevel';
  static readonly CRIME: string = 'actor.state.crimeStat';

  // 位置层级 repeated：0=星系 1=恒星/行星 2=卫星/站点 3=本地
  static readonly LOC_PREFIX: string = 'actor.state.location.hierarchy.';
  static readonly LOC_SUFFIX: string = '.displayName';

  // 当前追踪合同（details 只在 revision 变化时下发，relay/App 需缓存累积）
  static readonly C_TITLE: string = 'actor.state.trackedContract.details.title';
  static readonly C_OBJ: string = 'actor.state.trackedContract.details.currentObjective.text';
  static readonly C_DONE: string = 'actor.state.trackedContract.details.objectivesCompleted';
  static readonly C_ALL: string = 'actor.state.trackedContract.details.objectivesTotal';
  static readonly C_END: string = 'actor.state.trackedContract.details.endsAtUnixMs';

  // ---- Vehicle 身份 ----
  static readonly SHIP_NAME: string = 'vehicle.state.name';
  static readonly SHIP_CLASS: string = 'vehicle.state.className';
  static readonly SHIP_MAKER: string = 'vehicle.state.manufacturer';
  static readonly SHIP_TYPE: string = 'vehicle.state.type';
  static readonly SHIP_LIGHTS: string = 'vehicle.state.lightsEnabled';
  // 门/货舱：openState 1=开 2=闭；lockState 1=未锁 2=锁
  static readonly DOORS_OPEN: string = 'vehicle.state.doors.openState';
  static readonly DOORS_LOCK: string = 'vehicle.state.doors.lockState';
  static readonly SHIP_HEALTH: string = 'vehicle.state.health';

  // ---- 飞行状态 ----
  static readonly IS_LANDED: string = 'vehicle.state.flight.state.isLanded';
  static readonly GEAR: string = 'vehicle.state.flight.state.gear';
  static readonly VTOL: string = 'vehicle.state.flight.state.vtol';
  static readonly TRANSFORM: string = 'vehicle.state.flight.state.transformation';
  // 耦合/解耦：官方是 Availability 消息 { enabled, active }，active=true 表示耦合中
  static readonly COUPLED: string = 'vehicle.state.flight.settings.ifcsCoupled.active';
  static readonly MASTER_MODE: string = 'vehicle.state.masterMode.mode';
  static readonly SPOOLED: string = 'vehicle.state.masterMode.spooled';

  // ---- 仪表 ----
  static readonly SPEED: string = 'vehicle.state.flight.instruments.speed';
  static readonly H_FUEL: string = 'vehicle.state.flight.instruments.hydrogenFuel';
  static readonly Q_FUEL: string = 'vehicle.state.flight.instruments.quantumFuel';
  static readonly G_CUR: string = 'vehicle.state.flight.instruments.gMeter.current';
  static readonly G_MAX: string = 'vehicle.state.flight.instruments.gMeter.max';
  static readonly ALTITUDE: string = 'vehicle.state.flight.instruments.altitude';
  static readonly RADAR_ALT: string = 'vehicle.state.flight.instruments.radarAltitude';
  static readonly V_SPEED: string = 'vehicle.state.flight.instruments.verticalSpeedIndicator';
  static readonly ATMOS_DENSITY: string = 'vehicle.state.flight.instruments.atmosphericDensity';
  static readonly HEADING: string = 'vehicle.state.flight.instruments.heading';

  // ---- Boost ----
  static readonly BOOST_ENGAGED: string = 'vehicle.state.flight.instruments.boost.engaged';
  static readonly BOOST_OUTPUT: string = 'vehicle.state.flight.instruments.boost.output';
  static readonly BOOST_RESERVES: string = 'vehicle.state.flight.instruments.boost.reserves';
  static readonly BOOST_CRITICAL: string = 'vehicle.state.flight.instruments.boost.critical';

  // ---- 电源子系统（双向控制） ----
  static readonly PWR_POWERPLANTS: string = 'vehicle.state.power.powerplants';
  static readonly PWR_ENGINES: string = 'vehicle.state.power.engines';
  static readonly PWR_WEAPONS: string = 'vehicle.state.power.weapons';
  static readonly PWR_COOLERS: string = 'vehicle.state.power.coolers';
  static readonly PWR_LIFE_SUPPORT: string = 'vehicle.state.power.lifeSupport';
  static readonly PWR_GRAVITY: string = 'vehicle.state.power.gravityGenerators';
  static readonly PWR_SENSORS: string = 'vehicle.state.power.sensors';
  static readonly PWR_SHIELD_GEN: string = 'vehicle.state.power.shieldGenerators';
  static readonly PWR_SHIELD_EMIT: string = 'vehicle.state.power.shieldEmitters';

  // ---- 护盾 / 量子 ----
  static readonly SHIELD_LEVEL: string = 'vehicle.state.shields.level';
  /** 分方位护盾：faces.0..3 = 前/后/左/右，count=1|2|4 表示盾型 */
  static readonly SHIELD_FACES: string = 'vehicle.state.shields.faces.';
  static readonly SHIELD_COUNT: string = 'vehicle.state.shields.count';
  static readonly QT_STATE: string = 'vehicle.state.quantumTravel.state';
  static readonly QT_SPOOL: string = 'vehicle.state.quantumTravel.spoolRatio';
  static readonly QT_CALIB: string = 'vehicle.state.quantumTravel.calibrationRatio';
  static readonly QT_DEST: string = 'vehicle.state.quantumTravel.destination.displayName';
  static readonly QT_ETA: string = 'vehicle.state.quantumTravel.etaSeconds';

  // ---- 通报灯（10 个） ----
  static readonly ANN_PWR: string = 'vehicle.state.annunciators.pwr';
  static readonly ANN_WPN: string = 'vehicle.state.annunciators.wpn';
  static readonly ANN_THR: string = 'vehicle.state.annunciators.thr';
  static readonly ANN_SHLD: string = 'vehicle.state.annunciators.shld';
  static readonly ANN_COOL: string = 'vehicle.state.annunciators.cool';
  static readonly ANN_QDRV: string = 'vehicle.state.annunciators.qdrv';
  static readonly ANN_RADR: string = 'vehicle.state.annunciators.radr';
  static readonly ANN_PROX: string = 'vehicle.state.annunciators.prox';
  static readonly ANN_HIT: string = 'vehicle.state.annunciators.hit';
  static readonly ANN_MISL: string = 'vehicle.state.annunciators.misl';
}

/** 线协议里的数值型键值对 */
export interface INumKV {
  k: string;
  v: number;
}

/** 线协议里的字符串型键值对 */
export interface IStrKV {
  k: string;
  v: string;
}

/** 线协议里的布尔型键值对 */
export interface IBoolKV {
  k: string;
  v: boolean;
}

/** UI 工作模式：常态（FPS/地面）与飞船驾驶 */
export enum UiMode {
  BOOT = 0,
  NORMAL = 1,
  SHIP = 2
}

/** 链路状态 */
export enum LinkState {
  OFFLINE = 0,
  CONNECTING = 1,
  ONLINE = 2,
  STALE = 3,
  LOST = 4
}

/** game.state 枚举镜像 */
export enum GameState {
  UNSPECIFIED = 0,
  FRONT_END = 1,
  LOADING = 2,
  IN_GAME = 3
}

/** actor.state.locomotion 枚举镜像 */
export enum Locomotion {
  UNSPECIFIED = 0,
  ON_FOOT = 1,
  EVA = 2,
  SEATED = 3
}

/** actor.state.crewRole 枚举镜像 */
export enum CrewRole {
  UNSPECIFIED = 0,
  PILOT = 1,
  GUNNER = 2,
  CREW = 3
}

/** actor.state.operatorMode 枚举镜像 */
export enum OperatorMode {
  UNSPECIFIED = 0,
  INACTIVE = 1,
  FLIGHT = 2,
  COMBAT = 3,
  TURRET = 4,
  MISSILE = 5,
  SCANNING = 6,
  MINING = 7,
  QUANTUM_NAVIGATION = 8,
  REFUEL = 9,
  SALVAGE = 11
}

/** 子系统通报灯枚举镜像 */
export enum Annunciator {
  UNSPECIFIED = 0,
  NOMINAL = 1,
  OFF = 2,
  MINOR_FLASHING = 3,
  MINOR_ON = 4,
  MAJOR_FLASHING = 5,
  MAJOR_ON = 6
}

/** 起落架 / VTOL 部署状态枚举镜像 */
export enum Deployment {
  UNSPECIFIED = 0,
  RETRACTED = 1,
  DEPLOYING = 2,
  DEPLOYED = 3,
  RETRACTING = 4
}

/** 量子航行状态枚举镜像 */
export enum QuantumTravel {
  UNSPECIFIED = 0,
  OFF = 1,
  IDLE = 2,
  ALIGNING = 3,
  TRAVELING = 4,
  COOLDOWN = 5
}

/** 主模式枚举镜像 */
export enum MasterMode {
  UNSPECIFIED = 0,
  NAVIGATION = 1,
  SCM = 2,
  STEALTH = 3
}
