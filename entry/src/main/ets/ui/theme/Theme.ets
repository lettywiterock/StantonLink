/**
 * 对比度按 WCAG 2.1 卡：正文 / 小字 >= 4.5:1，标题与图标 >= 3:1（华为上架检测同一口径）。
 * 括号里是最差情况，即落在最亮的卡片底色 CARD2 #141B23 上的比值。
 */
export class Pal {
  static readonly BG: string = '#05070A';
  static readonly CARD: string = '#0D1218';
  static readonly CARD2: string = '#141B23';
  static readonly LINE: string = '#1E2A36';
  static readonly TEXT: string = '#D7E3EE';       // 13.31:1
  static readonly DIM: string = '#8A9AAB';        // 6.02:1  次要标签
  static readonly SHIP: string = '#39D3FF';       // 9.86:1
  static readonly SHIP_DIM: string = '#2E8FB8';   // 4.74:1  青色的弱化档，仍要能读
  static readonly NORMAL: string = '#F2A33C';     // 8.32:1
  static readonly NORMAL_DIM: string = '#B5802F'; // 5.03:1  琥珀的弱化档
  static readonly OK: string = '#3DDC97';         // 9.81:1
  static readonly WARN: string = '#F5C542';       // 10.69:1
  static readonly BAD: string = '#FF5C5C';        // 5.73:1
  static readonly OFF: string = '#74859A';        // 4.60:1  最弱一档，不能再压，压下去就过不了检测
}

/** 定长小数格式化，NaN/Infinity 显示 -- */
export function fmt(v: number, d: number): string {
  if (!isFinite(v)) {
    return '--';
  }
  return v.toFixed(d);
}

/** 数据年龄 → 颜色：<120ms 绿，<300ms 黄，否则红 */
export function ageColor(ms: number): string {
  if (ms <= 0) {
    return Pal.DIM;
  } else if (ms < 120) {
    return Pal.OK;
  } else if (ms < 300) {
    return Pal.WARN;
  }
  return Pal.BAD;
}

/** 链路状态 → 颜色 */
export function linkColor(state: number): string {
  if (state === 2) {
    return Pal.OK;
  } else if (state === 1) {
    return Pal.WARN;
  } else if (state === 3) {
    return Pal.WARN;
  } else if (state === 4) {
    return Pal.BAD;
  }
  return Pal.OFF;
}

/** 通报灯等级 → 颜色：0 未知/关闭，1 正常，2 次要，3 严重 */
export function annColor(v: number): string {
  if (v === 1) {
    return Pal.OK;
  } else if (v === 3 || v === 4) {
    return Pal.WARN;
  } else if (v === 5 || v === 6) {
    return Pal.BAD;
  }
  return Pal.OFF;
}

/** 比例值（0~1）→ 颜色：低电量语汇 */
export function levelColor(r: number): string {
  if (r < 0.15) {
    return Pal.BAD;
  } else if (r < 0.35) {
    return Pal.WARN;
  }
  return Pal.OK;
}

/** 模式 → 主色 */
export function modeColor(mode: number): string {
  if (mode === 2) {
    return Pal.SHIP;
  } else if (mode === 1) {
    return Pal.NORMAL;
  }
  return Pal.DIM;
}
