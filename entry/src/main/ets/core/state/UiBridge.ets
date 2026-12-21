import { LinkQuality } from '../api/LinkQuality';
import {
  Deployment, LinkState, MasterMode, Paths, QuantumTravel, UiMode
} from '../model/TelemetryModel';

/** UI 使用的 AppStorage 键 */
export class UiKeys {
  static readonly MODE: string = 'ui.mode';
  static readonly MODE_TEXT: string = 'ui.modeText';
  static readonly MODE_SUB: string = 'ui.modeSub';
  static readonly LINK: string = 'ui.link';
  static readonly LINK_TEXT: string = 'ui.linkText';
  static readonly RTT: string = 'ui.rtt';
  static readonly AGE: string = 'ui.age';
  static readonly HZ: string = 'ui.hz';
  static readonly GAP: string = 'ui.gap';
  static readonly KIND: string = 'ui.kind';
  static readonly PROTO: string = 'ui.proto';
  static readonly EVENT: string = 'ui.event';

  // 人物
  static readonly H_HEALTH: string = 'ui.h.health';
  static readonly H_OXYGEN: string = 'ui.h.oxygen';
  static readonly H_HUNGER: string = 'ui.h.hunger';
  static readonly H_THIRST: string = 'ui.h.thirst';
  static readonly H_TEMP: string = 'ui.h.temp';
  static readonly H_HEART: string = 'ui.h.heart';
  static readonly H_GRAVITY: string = 'ui.h.gravity';
  static readonly H_ARMISTICE: string = 'ui.h.armistice';
  static readonly H_BREATHABLE: string = 'ui.h.breathable';
  static readonly H_JURISDICTION: string = 'ui.h.jurisdiction';
  static readonly H_RAD: string = 'ui.h.rad';
  static readonly H_EXT_TEMP: string = 'ui.h.extTemp';
  static readonly H_PRESSURE: string = 'ui.h.pressure';
  static readonly H_INTOX: string = 'ui.h.intox';
  static readonly H_CRIME: string = 'ui.h.crime';
  static readonly H_UEC: string = 'ui.h.uec';
  static readonly H_PLACE: string = 'ui.h.place';
  static readonly H_SYSTEM: string = 'ui.h.system';
  static readonly H_PLAYER: string = 'ui.h.player';

  // 合同
  static readonly C_TITLE: string = 'ui.c.title';
  static readonly C_OBJ: string = 'ui.c.obj';
  static readonly C_DONE: string = 'ui.c.done';
  static readonly C_ALL: string = 'ui.c.all';
  static readonly C_END: string = 'ui.c.end';

  // 飞船
  static readonly S_NAME: string = 'ui.s.name';
  static readonly S_SPEED: string = 'ui.s.speed';
  static readonly S_ALT: string = 'ui.s.alt';
  static readonly S_RADAR_ALT: string = 'ui.s.radarAlt';
  static readonly S_VSPEED: string = 'ui.s.vspeed';
  static readonly S_HEADING: string = 'ui.s.heading';
  static readonly S_G: string = 'ui.s.g';
  static readonly S_H_FUEL: string = 'ui.s.hFuel';
  static readonly S_Q_FUEL: string = 'ui.s.qFuel';
  static readonly S_BOOST: string = 'ui.s.boost';
  static readonly S_BOOST_CRIT: string = 'ui.s.boostCrit';
  static readonly S_SHIELD: string = 'ui.s.shield';
  static readonly S_SHIELD_N: string = 'ui.s.shieldN';
  static readonly S_SF: string = 'ui.s.sf';
  static readonly S_MASTER: string = 'ui.s.master';
  static readonly S_GEAR: string = 'ui.s.gear';
  static readonly S_VTOL: string = 'ui.s.vtol';
  static readonly S_TRANSFORM: string = 'ui.s.transform';
  static readonly S_LANDED: string = 'ui.s.landed';
  static readonly S_LIGHTS: string = 'ui.s.lights';
  static readonly S_DOORS: string = 'ui.s.doors';
  static readonly S_COUPLED: string = 'ui.s.coupled';
  static readonly S_PW_WPN: string = 'ui.s.pwWpn';
  static readonly S_PW_SHD: string = 'ui.s.pwShd';
  static readonly S_PW_ENG: string = 'ui.s.pwEng';
  static readonly S_QT: string = 'ui.s.qt';
  static readonly S_QT_SPOOL: string = 'ui.s.qtSpool';
  static readonly S_QT_CALIB: string = 'ui.s.qtCalib';
  static readonly S_QT_DEST: string = 'ui.s.qtDest';
  static readonly S_SHIP_HP: string = 'ui.s.hp';
  static readonly S_CHARGE: string = 'ui.s.charge';

  // 通报灯
  static readonly A_PREFIX: string = 'ui.a.';
}

/**
 * UI 桥接层：唯一往 AppStorage 写数据的地方。
 *
 * 为什么要这层：
 *   1. UI 只认 @StorageProp('键名')，字段改名/换数据源时 UI 不用动
 *   2. 写前比对旧值 + 数值量化，避免 20Hz 数据把 10Hz 的 UI 刷新变成 20Hz 重绘
 *   3. 数值格式化语义（枚举转文案）集中在一处，多个页面不会各写一遍
 */
export class UiBridge {
  /** UI 刷新节流：100ms 一次，10fps 对仪表盘足够，且远低于游戏 20Hz */
  static readonly UI_INTERVAL_MS: number = 60;

  /** Gauge 型字段：current / max；缺 max 时把 current 当比例 */
  private static ratio(m: Map<string, number>, curKey: string, maxKey: string): number {
    const c: number | undefined = m.get(curKey);
    if (c === undefined) {
      return 0;
    }
    const mx: number | undefined = m.get(maxKey);
    if (mx === undefined || mx <= 0) {
      return Math.max(0, Math.min(1, c));
    }
    return Math.max(0, Math.min(1, c / mx));
  }

  private static clamp01(v: number): number {
    if (!(v > 0)) {
      return 0;
    }
    return v > 1 ? 1 : v;
  }

  private static num(m: Map<string, number>, k: string, d: number): number {
    const v: number | undefined = m.get(k);
    return v === undefined ? d : v;
  }

  private static txt(m: Map<string, string>, k: string, d: string): string {
    const v: string | undefined = m.get(k);
    return v === undefined || v.length === 0 ? d : v;
  }

  private static flag(m: Map<string, boolean>, k: string, d: boolean): boolean {
    const v: boolean | undefined = m.get(k);
    return v === undefined ? d : v;
  }

  /** 数值量化后写入，值没变就不写，避免无谓重渲染 */
  private static setNum(key: string, value: number, digits: number): void {
    let v: number = value;
    if (digits >= 0) {
      const p: number = Math.pow(10, digits);
      v = Math.round(value * p) / p;
    }
    const old: number | undefined = AppStorage.get<number>(key);
    if (old === undefined || old !== v) {
      AppStorage.setOrCreate<number>(key, v);
    }
  }

  private static setStr(key: string, value: string): void {
    const old: string | undefined = AppStorage.get<string>(key);
    if (old === undefined || old !== value) {
      AppStorage.setOrCreate<string>(key, value);
    }
  }

  private static setBool(key: string, value: boolean): void {
    const old: boolean | undefined = AppStorage.get<boolean>(key);
    if (old === undefined || old !== value) {
      AppStorage.setOrCreate<boolean>(key, value);
    }
  }

  static apply(nums: Map<string, number>, strs: Map<string, string>, flags: Map<string, boolean>,
    mode: number, modeText: string, modeSub: string,
    link: number, lq: LinkQuality, kind: string, protoLabel: string, event: string): void {

    // ---- 链路与模式 ----
    UiBridge.setNum(UiKeys.MODE, mode, 0);
    UiBridge.setStr(UiKeys.MODE_TEXT, modeText);
    UiBridge.setStr(UiKeys.MODE_SUB, modeSub);
    UiBridge.setNum(UiKeys.LINK, link, 0);
    UiBridge.setStr(UiKeys.LINK_TEXT, lq.stateLabel(link));
    UiBridge.setNum(UiKeys.RTT, Math.round(lq.rttMs), 0);
    UiBridge.setNum(UiKeys.AGE, Math.round(lq.ageMs), 0);
    UiBridge.setNum(UiKeys.HZ, lq.rxHz, 0);
    UiBridge.setNum(UiKeys.GAP, lq.seqGap, 0);
    UiBridge.setStr(UiKeys.KIND, kind);
    UiBridge.setStr(UiKeys.PROTO, protoLabel);
    if (event.length > 0) {
      UiBridge.setStr(UiKeys.EVENT, event);
    }

    // ---- 人物 ----
    // 官方给的是 Gauge（current + max），不是 0~1：血量 99.69/100、氧气 1/1。
    // 当比例直接乘 100 会放大一百倍，面板上就会挤出 996 那种数字，所以统一除 max。
    UiBridge.setNum(UiKeys.H_HEALTH,
      UiBridge.ratio(nums, Paths.HEALTH_CUR, Paths.HEALTH_MAX), 3);
    UiBridge.setNum(UiKeys.H_OXYGEN,
      UiBridge.ratio(nums, Paths.OXYGEN_CUR, Paths.OXYGEN_MAX), 3);
    UiBridge.setNum(UiKeys.H_HUNGER,
      UiBridge.ratio(nums, Paths.HUNGER_CUR, 'actor.vitals.hunger.max'), 3);
    UiBridge.setNum(UiKeys.H_THIRST,
      UiBridge.ratio(nums, Paths.THIRST_CUR, 'actor.vitals.thirst.max'), 3);
    UiBridge.setNum(UiKeys.H_TEMP, UiBridge.num(nums, Paths.BODY_TEMP, 0), 1);
    UiBridge.setNum(UiKeys.H_HEART, UiBridge.num(nums, Paths.HEART_RATE, 0), 0);
    UiBridge.setNum(UiKeys.H_GRAVITY, UiBridge.num(nums, Paths.GRAVITY, 0), 2);
    UiBridge.setBool(UiKeys.H_ARMISTICE, UiBridge.flag(flags, Paths.ARMISTICE, false));
    UiBridge.setBool(UiKeys.H_BREATHABLE, UiBridge.flag(flags, Paths.ENV_BREATHABLE, true));
    UiBridge.setStr(UiKeys.H_JURISDICTION, UiBridge.txt(strs, Paths.JURISDICTION, '—'));

    // 生存环境：辐射 0~（rad/s 量级）、外部温度 °C、气压 atm、中毒 0~3、犯罪星级、UEC
    UiBridge.setNum(UiKeys.H_RAD, UiBridge.num(nums, Paths.ENV_RADIATION, 0), 3);
    UiBridge.setNum(UiKeys.H_EXT_TEMP, UiBridge.num(nums, Paths.ENV_TEMP, 0), 1);
    UiBridge.setNum(UiKeys.H_PRESSURE, UiBridge.num(nums, Paths.PRESSURE, 0), 2);
    UiBridge.setNum(UiKeys.H_INTOX, UiBridge.num(nums, Paths.INTOX, 0), 0);
    UiBridge.setNum(UiKeys.H_CRIME, UiBridge.num(nums, Paths.CRIME, 0), 0);
    UiBridge.setNum(UiKeys.H_UEC, UiBridge.num(nums, Paths.UEC, 0), 0);
    UiBridge.setStr(UiKeys.H_PLAYER, UiBridge.txt(strs, Paths.PLAYER_NAME, '—'));

    // 位置层级是 repeated（0=星系 … 末位=本地站点），下标不固定，取最后一个非空
    UiBridge.setStr(UiKeys.H_SYSTEM,
      UiBridge.txt(strs, Paths.LOC_PREFIX + '0' + Paths.LOC_SUFFIX, '—'));
    let place: string = '—';
    for (let li = 0; li < 6; li++) {
      const nm: string = UiBridge.txt(strs, Paths.LOC_PREFIX + li + Paths.LOC_SUFFIX, '');
      if (nm.length > 0) {
        place = nm;
      }
    }
    // 站点名常是「中文\nEnglish」两行，单行显示只留第一段
    const nl: number = place.indexOf('\n');
    if (nl > 0) {
      place = place.substring(0, nl);
    }
    UiBridge.setStr(UiKeys.H_PLACE, place);

    // 当前合同（details 只在 revision 变化时下发，落地缓存由中继累积）
    UiBridge.setStr(UiKeys.C_TITLE, UiBridge.txt(strs, Paths.C_TITLE, ''));
    UiBridge.setStr(UiKeys.C_OBJ, UiBridge.txt(strs, Paths.C_OBJ, ''));
    UiBridge.setNum(UiKeys.C_DONE, UiBridge.num(nums, Paths.C_DONE, 0), 0);
    UiBridge.setNum(UiKeys.C_ALL, UiBridge.num(nums, Paths.C_ALL, 0), 0);
    UiBridge.setNum(UiKeys.C_END, UiBridge.num(nums, Paths.C_END, 0), 0);

    // ---- 飞船 ----
    UiBridge.setStr(UiKeys.S_NAME, UiBridge.txt(strs, Paths.SHIP_NAME, '—'));
    UiBridge.setNum(UiKeys.S_SPEED, UiBridge.num(nums, Paths.SPEED, 0), 1);
    UiBridge.setNum(UiKeys.S_ALT, UiBridge.num(nums, Paths.ALTITUDE, 0), 0);
    UiBridge.setNum(UiKeys.S_RADAR_ALT, UiBridge.num(nums, Paths.RADAR_ALT, 0), 0);
    UiBridge.setNum(UiKeys.S_VSPEED, UiBridge.num(nums, Paths.V_SPEED, 0), 1);
    UiBridge.setNum(UiKeys.S_HEADING, UiBridge.num(nums, Paths.HEADING, 0), 0);
    UiBridge.setNum(UiKeys.S_G, UiBridge.num(nums, Paths.G_CUR, 0), 2);
    UiBridge.setNum(UiKeys.S_H_FUEL, UiBridge.num(nums, Paths.H_FUEL, 0), 1);
    UiBridge.setNum(UiKeys.S_Q_FUEL, UiBridge.num(nums, Paths.Q_FUEL, 0), 1);
    UiBridge.setNum(UiKeys.S_BOOST, UiBridge.num(nums, Paths.BOOST_RESERVES, 0), 1);
    UiBridge.setBool(UiKeys.S_BOOST_CRIT, UiBridge.flag(flags, Paths.BOOST_CRITICAL, false));
    // 护盾：官方 shields.level 与 faces[] 都是 0.0-1.0；faces 长度由盾型决定（1 泡泡 / 2 前后 / 4 四分）
    const shLvl: number = UiBridge.clamp01(UiBridge.num(nums, Paths.SHIELD_LEVEL, 0));
    UiBridge.setNum(UiKeys.S_SHIELD, shLvl, 3);
    let faceN: number = 0;
    for (let i = 0; i < 4; i++) {
      if (nums.has(Paths.SHIELD_FACES + i)) {
        faceN = i + 1;
      }
    }
    if (faceN === 0) {
      faceN = Math.round(UiBridge.num(nums, Paths.SHIELD_COUNT, 1));
    }
    if (faceN < 1) {
      faceN = 1;
    }
    UiBridge.setNum(UiKeys.S_SHIELD_N, faceN, 0);
    for (let i = 0; i < 4; i++) {
      if (i < faceN) {
        // 有面值用面值，官方只报整体 level 时跟整体走，不再拿满盾兜底
        UiBridge.setNum(UiKeys.S_SF + i,
          UiBridge.clamp01(UiBridge.num(nums, Paths.SHIELD_FACES + i, shLvl)), 3);
      } else {
        UiBridge.setNum(UiKeys.S_SF + i, 0, 3);
      }
    }
    UiBridge.setNum(UiKeys.S_SHIP_HP, UiBridge.num(nums, Paths.SHIP_HEALTH, 0), 2);
    UiBridge.setNum(UiKeys.S_GEAR, UiBridge.num(nums, Paths.GEAR, Deployment.UNSPECIFIED), 0);
    UiBridge.setNum(UiKeys.S_VTOL, UiBridge.num(nums, Paths.VTOL, Deployment.UNSPECIFIED), 0);
  UiBridge.setNum(UiKeys.S_TRANSFORM, UiBridge.num(nums, Paths.TRANSFORM, Deployment.UNSPECIFIED), 0);
    UiBridge.setNum(UiKeys.S_LANDED, UiBridge.num(nums, Paths.IS_LANDED, 0), 0);
    UiBridge.setNum(UiKeys.S_MASTER, UiBridge.num(nums, Paths.MASTER_MODE, MasterMode.UNSPECIFIED), 0);
    UiBridge.setNum(UiKeys.S_QT, UiBridge.num(nums, Paths.QT_STATE, QuantumTravel.UNSPECIFIED), 0);
    UiBridge.setNum(UiKeys.S_QT_SPOOL, UiBridge.num(nums, Paths.QT_SPOOL, 0), 2);
    UiBridge.setNum(UiKeys.S_QT_CALIB, UiBridge.num(nums, Paths.QT_CALIB, 0), 2);
    UiBridge.setStr(UiKeys.S_QT_DEST, UiBridge.txt(strs, Paths.QT_DEST, '—'));
    UiBridge.setBool(UiKeys.S_LIGHTS, UiBridge.flag(flags, Paths.SHIP_LIGHTS, false));
    UiBridge.setNum(UiKeys.S_DOORS, UiBridge.num(nums, Paths.DOORS_OPEN, 2), 0);
    UiBridge.setBool(UiKeys.S_COUPLED, UiBridge.flag(flags, Paths.COUPLED, false));
    UiBridge.setBool(UiKeys.S_PW_WPN, UiBridge.flag(flags, Paths.PWR_WEAPONS, true));
    UiBridge.setBool(UiKeys.S_PW_SHD, UiBridge.flag(flags, Paths.PWR_SHIELD_GEN, true));
    UiBridge.setBool(UiKeys.S_PW_ENG, UiBridge.flag(flags, Paths.PWR_ENGINES, true));

    // ---- 通报灯 ----
    UiBridge.setNum(UiKeys.A_PREFIX + 'pwr', UiBridge.num(nums, Paths.ANN_PWR, 0), 0);
    UiBridge.setNum(UiKeys.A_PREFIX + 'wpn', UiBridge.num(nums, Paths.ANN_WPN, 0), 0);
    UiBridge.setNum(UiKeys.A_PREFIX + 'thr', UiBridge.num(nums, Paths.ANN_THR, 0), 0);
    UiBridge.setNum(UiKeys.A_PREFIX + 'shld', UiBridge.num(nums, Paths.ANN_SHLD, 0), 0);
    UiBridge.setNum(UiKeys.A_PREFIX + 'cool', UiBridge.num(nums, Paths.ANN_COOL, 0), 0);
    UiBridge.setNum(UiKeys.A_PREFIX + 'qdrv', UiBridge.num(nums, Paths.ANN_QDRV, 0), 0);
    UiBridge.setNum(UiKeys.A_PREFIX + 'radr', UiBridge.num(nums, Paths.ANN_RADR, 0), 0);
    UiBridge.setNum(UiKeys.A_PREFIX + 'prox', UiBridge.num(nums, Paths.ANN_PROX, 0), 0);
    UiBridge.setNum(UiKeys.A_PREFIX + 'hit', UiBridge.num(nums, Paths.ANN_HIT, 0), 0);
    UiBridge.setNum(UiKeys.A_PREFIX + 'misl', UiBridge.num(nums, Paths.ANN_MISL, 0), 0);
  }

  /** 通报灯 → 颜色语义：0 未知 / 1 正常 / 2 关闭 / 3-4 次要 / 5-6 严重 */
  static annLevel(v: number): number {
    if (v === 1) {
      return 1;
    } else if (v === 2 || v === 0) {
      return 0;
    } else if (v === 3 || v === 4) {
      return 2;
    } else if (v === 5 || v === 6) {
      return 3;
    }
    return 0;
  }
}
