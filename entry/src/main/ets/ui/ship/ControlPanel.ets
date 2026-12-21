import { window } from '@kit.ArkUI';
import { vibrator } from '@kit.SensorServiceKit';
import { promptAction } from '@kit.ArkUI';
import { Catalog, RingDef, TileDef } from '../../core/model/Catalog';
import { Settings } from '../../core/config/Settings';
import { Pal, ageColor, fmt } from '../theme/Theme';

/** 外围壳上的一个按钮格：直接给绝对矩形，格子之间不留缝 */
interface SlotDef {
  x: number;
  y: number;
  w: number;
  h: number;
  /** 0 矩形 / 1 切右下 / 2 切左下 / 3 切右上 / 4 切左上 */
  kind: number;
}

/**
 * 飞船模式 = 操控面板（横屏 MFD）。
 *
 * 自内向外四层，与你给的德雷克操控逻辑一致：
 *   1. 中心：圆形模块，里面是三角电力分配（拖拽改武器/护盾/引擎权重）
 *   2. 第二层：护盾薄膜，四个方位（前后左右）各是一叠同心弧，厚度即血量，不写数字
 *   3. 第三层：速度 / 加速度，左右各一只半圆格栅表（赛车那种一格一格，不是圆环）
 *   4. 最外：次级操控按钮，按「两列满高 + 上下各三格」铺满屏幕，格子之间无缝
 *
 * 不做左右滑动分页：中心三角要拖拽，侧滑会抢手势。当前状态由面板自己判定，
 * 要钉死某个状态就去设置里选。
 *
 * 视觉：黑底；青蓝承载信息；橙只给告警与危险动作；细线几何、切角。
 */
@Component
export struct ControlPanel {
  @StorageProp('ui.modeText') modeText: string = '待进入游戏';
  @StorageProp('ui.modeSub') modeSub: string = '';
  @StorageProp('ui.link') link: number = 0;
  @StorageProp('ui.linkText') linkText: string = '离线';
  @StorageProp('ui.rtt') rtt: number = -1;
  @StorageProp('ui.age') age: number = 0;
  @StorageProp('ui.hz') hz: number = 0;
  @StorageProp('cfg.panel') panelPick: string = 'auto';
  @StorageProp('ui.s.name') shipName: string = '—';
  @StorageProp('ui.s.speed') @Watch('onData') speed: number = 0;
  @StorageProp('ui.s.alt') alt: number = 0;
  @StorageProp('ui.s.vspeed') vSpeed: number = 0;
  @StorageProp('ui.s.gear') gear: number = 0;
  @StorageProp('ui.s.vtol') vtol: number = 0;
  @StorageProp('ui.s.transform') wing: number = 0;
  @StorageProp('ui.s.lights') lights: boolean = false;
  @StorageProp('ui.s.doors') doors: number = 2;
  @StorageProp('ui.s.coupled') coupled: boolean = false;
  @StorageProp('ui.s.pwWpn') pwWpn: boolean = true;
  @StorageProp('ui.s.pwShd') pwShd: boolean = true;
  @StorageProp('ui.s.pwEng') pwEng: boolean = true;
  @StorageProp('ui.s.shield') @Watch('onData') shield: number = 0;
  @StorageProp('ui.s.shieldN') @Watch('onData') shieldN: number = 4;
  @StorageProp('ui.s.sf0') @Watch('onData') sf0: number = 0;
  @StorageProp('ui.s.sf1') @Watch('onData') sf1: number = 0;
  @StorageProp('ui.s.sf2') @Watch('onData') sf2: number = 0;
  @StorageProp('ui.s.sf3') @Watch('onData') sf3: number = 0;
  @StorageProp('ui.s.hp') hullHp: number = 0;
  @StorageProp('ui.s.hFuel') hFuel: number = 0;
  @StorageProp('ui.s.master') master: number = 0;
  /** 量子只关心开/关：3 对准中、4 航行中都算开 */
  @StorageProp('ui.s.qt') qt: number = 0;
  @StorageProp('ui.a.pwr') aPwr: number = 0;
  @StorageProp('ui.a.wpn') aWpn: number = 0;
  @StorageProp('ui.a.thr') aThr: number = 0;
  @StorageProp('ui.a.shld') aShld: number = 0;
  @StorageProp('ui.event') lastEvent: string = '';

  @State mode: number = 0;          // 0 巡航 1 战斗 2 采矿 3 打捞
  @State flash: string = '';
  /** 点按后本地先记一笔期望值，真实遥测追上就撤掉；把高亮延迟压到 0 */
  @State actVer: number = 0;
  private pendOn: Map<string, boolean> = new Map<string, boolean>();
  private pendAt: Map<string, number> = new Map<string, number>();
  @State headOut: boolean = false;    // 矿头是否已伸出
  // 货舱/坡道没有可靠回读：官方 doors.openState 只反映主舱门，开关货舱时它不变
  // 所以这里本地记状态，点击翻转；若真实主门开了则强制同步为开
  @State doorLocal: boolean = false;
  // 机翼变形：transformation 只在带变形机构的船上才上报，缺失时用本地记忆兜底
  @State wingLocal: boolean = false;
  @State lagLevel: number = 0;      // 三级链路柱，不报数字
  @State autoNote: string = '';     // 自动判定的理由，写清楚免得用户困惑
  @State accel: number = 0;         // 官方遥测没有加速度，由速度差分派生
  @State aW: number = 0.34;
  @State aS: number = 0.33;
  @State aE: number = 0.33;
  @State chain: boolean[] = [false, false, false, false];
  @State cw: number = 850;
  @State ch: number = 330;

  private lastSpeed: number = 0;
  @State private insL: number = 0;
  @State private insR: number = 0;
  private lastSpeedAt: number = 0;
  private lastDrawAt: number = 0;

  /** 遥测一到就算加速度并请求重绘；60ms 节流，18Hz 上报也不会打爆画布 */
  private onData(): void {
    const nowMs: number = Date.now();
    if (this.lastSpeedAt > 0) {
      const dt: number = (nowMs - this.lastSpeedAt) / 1000;
      if (dt > 0.02) {
        const raw: number = (this.speed - this.lastSpeed) / dt;
        this.accel = Math.abs(raw) < 1.5 ? 0 : this.accel * 0.85 + raw * 0.15;
      }
    }
    this.lastSpeed = this.speed;
    this.lastSpeedAt = nowMs;
    if (this.doors === 1 && !this.doorLocal) {
      this.doorLocal = true;

      if (this.wing >= 1) {

        this.wingLocal = this.deployed(this.wing);

      }    }
    this.syncPend();
    if (nowMs - this.lastDrawAt >= 60) {
      this.lastDrawAt = nowMs;
      this.drawScene();
    }
  }
  private miningAt: number = 0;
  private salvageAt: number = 0;
  private timerId: number = -1;
  private accelTimer: number = -1;

  // 三角几何：主区绝对坐标，重心锁在圆心
  private tw: number = 130;
  private th: number = 112;

  private holdTimer: number = -1;
  private scanTimer: number = -1;
  private scanStart: number = 0;
  private downMs: number = 0;
  private downX: number = 0;
  private downY: number = 0;
  private lampDownAt: number = 0;
  private lampLong: boolean = false;
  private touchMoved: boolean = false;
  /** 已下发的三组通断，避免拖拽途中重复发同一批命令 */
  private sentPw: string = '';
  private holdFired: boolean = false;

  /** PING：1.5 秒一次，冷却期间再点无效；pingFill 只用来画按钮上的盈满条 */
  @State pingFill: number = 0;
  private pingAt: number = 0;
  private pingTimer: number = -1;
  private static readonly PING_CD: number = 1500;

  /** 官方实测动作名：扫描/ping 就是 v_invoke_ping */
  private readonly SCAN_ACT: string = 'v_invoke_ping';

  @StorageProp('ui.ackAction') @Watch('onAck') ackAction: string = '';

  /**
   * 回执这里不再播波纹：波纹已经由 firePing 在点下去那一刻放出去了，
   * 再放一次会把动画拽回去重来。
   */
  private onAck(): void {
  }

  /** 长按生效的统一反馈：短震一下，设置里可关 */
  private buzz(ms: number): void {
    if (!Settings.vibrate()) {
      return;
    }
    try {
      vibrator.startVibration({ type: 'time', duration: ms },
        { id: 0, usage: 'notification' }).catch(() => {
      });
    } catch (e) {
    }
  }

  /** PING 生效后：全屏水波纹 + 震动（设置里可关）。按钮和长按三角中心共用这一套。 */
  private playScan(): void {
    this.scanStart = Date.now();
    this.flash = 'PING 回波 · 已触发';
    setTimeout(() => {
      if (this.flash.indexOf('PING') >= 0) {
        this.flash = '';
      }
    }, 2200);
    if (Settings.vibrate()) {
      try {
        vibrator.startVibration({ type: 'time', duration: 45 },
          { id: 0, usage: 'notification' }).catch(() => {
        });
      } catch (e) {
      }
    }
    if (this.scanTimer >= 0) {
      clearInterval(this.scanTimer);
    }
    this.scanTimer = setInterval(() => {
      if (Date.now() - this.scanStart > 1700) {
        clearInterval(this.scanTimer);
        this.scanTimer = -1;
      }
      this.drawScanFx();
    }, 32);
  }

  private triR(): number {
    return this.circR() * 0.66;
  }

  private triAx(): number {
    return this.cw / 2;
  }

  private triAy(): number {
    return this.ch / 2 - this.triR();
  }

  private triBx(): number {
    return this.cw / 2 - this.triR() * 0.866;
  }

  private triBy(): number {
    return this.ch / 2 + this.triR() * 0.5;
  }

  private triCx(): number {
    return this.cw / 2 + this.triR() * 0.866;
  }

  private triCy(): number {
    return this.ch / 2 + this.triR() * 0.5;
  }

  /** 扫描专用画布：铺在按钮层之上，波纹才能扫过按钮 */
  private sctx: CanvasRenderingContext2D =
    new CanvasRenderingContext2D(new RenderingContextSettings(true));

  private ctx: CanvasRenderingContext2D =
    new CanvasRenderingContext2D(new RenderingContextSettings(true));

  onCmd: (action: string, arg: number) => void = () => {
  };
  onSettings: () => void = () => {
  };

  /** 横屏时右侧有挖孔黑带，算出来避开，否则最右一列按钮会被切掉半截 */
  private async loadInset(): Promise<void> {
    try {
      const win: window.Window = await window.getLastWindow(getContext(this));
      const cut: window.AvoidArea = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_CUTOUT);
      const sys: window.AvoidArea = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM);
      this.insL = 0;
      this.insR = Math.max(px2vp(cut.rightRect.width), px2vp(sys.rightRect.width));
      console.info(`[MFD] insetL=${this.insL} insetR=${this.insR} cw=${this.cw} ch=${this.ch}`);
      this.drawScene();
    } catch (e) {
      this.insL = 0;
      this.insR = 0;
    }
  }

  aboutToAppear(): void {
    this.applyPick();
    this.loadInset();
    this.timerId = setInterval(() => {
      const r: number = this.rtt;
      if (r < 0) {
        this.lagLevel = 0;
      } else if (r < 60) {
        this.lagLevel = 1;
      } else if (r < 150) {
        this.lagLevel = 2;
      } else {
        this.lagLevel = 3;
      }
      this.applyPick();
      this.drawScene();
    }, 1000);

    // 兜底重绘：数据没变也要让链路灯/护盾薄膜跟上
    this.accelTimer = setInterval(() => {
      this.drawScene();
    }, 120);
  }

  aboutToDisappear(): void {
    this.endHold();
    if (this.scanTimer >= 0) {
      clearInterval(this.scanTimer);
      this.scanTimer = -1;
    }
    if (this.timerId >= 0) {
      clearInterval(this.timerId);
      this.timerId = -1;
    }
    if (this.accelTimer >= 0) {
      clearInterval(this.accelTimer);
      this.accelTimer = -1;
    }
  }

  /** 飞行只有一屏：不再按 巡航/战斗/作业 判定切布局 */
  private applyPick(): void {
    this.mode = 0;
    this.autoNote = '';
  }

  private clamp01(v: number): number {
    if (!isFinite(v)) {
      return 0.02;
    }
    if (v < 0.02) {
      return 0.02;
    } else if (v > 1) {
      return 1;
    }
    return v;
  }

  private ring(): RingDef {
    return Catalog.RINGS[this.mode];
  }

  // ---------- 外围壳的格子：两列满高 + 上下各三格，全部无间隙 ----------

  private slots(): SlotDef[] {
    const cw: number = this.cw;
    const ch: number = this.ch;
    const colW: number = cw * 0.278;      // 两列宽度（加宽吃掉腰侧留白）
    const topW: number = cw * 0.442;      // 四角块宽度
    const topH: number = ch * 0.235;      // 四角块高度
    const tailH: number = ch * 0.205;
    const tailIn: number = cw * 0.055;    // 底部两块离中线的内退
    const colTop: number = topH;
    const colH: number = (ch - topH) / 3;
    const cx: number = cw / 2;
    return [
      // 左上角：耦合，扩大后切右下角
      { x: 0, y: 0, w: topW, h: topH, kind: 1 },
      // 左列三格
      { x: 0, y: colTop, w: colW, h: colH, kind: 0 },
      { x: 0, y: colTop + colH, w: colW, h: colH, kind: 0 },
      { x: 0, y: colTop + colH * 2, w: colW, h: ch - colTop - colH * 2, kind: 0 },
      // 右上角：高级 HUD，切左下角
      { x: cw - topW, y: 0, w: topW, h: topH, kind: 2 },
      // 右列三格
      { x: cw - colW, y: colTop, w: colW, h: colH, kind: 0 },
      { x: cw - colW, y: colTop + colH, w: colW, h: colH, kind: 0 },
      { x: cw - colW, y: colTop + colH * 2, w: colW, h: ch - colTop - colH * 2, kind: 0 },
      // 底部两块：货舱 / 引擎，各自切内侧上角
      { x: colW, y: ch - tailH, w: cx - tailIn - colW, h: tailH, kind: 3 },
      { x: cx + tailIn, y: ch - tailH, w: cw - colW - cx - tailIn, h: tailH, kind: 4 }
    ];
  }

  /** 10 格：两列各 3 格 + 四角块（耦合 / HUD / 货舱 / 引擎） */
  private tileAt(i: number): TileDef {
    const r: RingDef = this.ring();
    if (i === 0) {
      return r.left[3];
    } else if (i < 4) {
      return r.left[i - 1];
    } else if (i === 4) {
      return r.right[3];
    } else if (i < 8) {
      return r.right[i - 5];
    }
    return Catalog.EXTRAS[i - 8];
  }

  private deployed(v: number): boolean {
    return v === 2 || v === 3;
  }

  /** 机翼变形文案：真实值优先（1 收起 / 2 展开中 / 3 展开 / 4 收起中），否则用本地记忆 */
  private wingWord(): string {
    if (this.wing === 1) {
      return '收起';
    } else if (this.wing === 2) {
      return '展开中';
    } else if (this.wing === 3) {
      return '展开';
    } else if (this.wing === 4) {
      return '收起中';
    }
    return this.wingLocal ? '展开' : '收起';
  }

  private gearWord(v: number): string {
    if (v === 1) {
      return '收起';
    } else if (v === 2) {
      return '放下中';
    } else if (v === 3) {
      return '放下';
    } else if (v === 4) {
      return '收起中';
    }
    return '未知';
  }

  private pwrWord(v: number): string {
    if (v === 1) {
      return '已通电';
    } else if (v >= 5) {
      return '离线';
    } else if (v >= 3) {
      return '异常';
    }
    return '待机';
  }

  private masterWord(): string {
    if (this.master === 1) {
      return 'NAV';
    } else if (this.master === 2) {
      return 'SCM';
    } else if (this.master === 3) {
      return 'STL';
    }
    return '--';
  }

  /** 文案也吃临时态，避免边框亮了字还是旧的 */
  private onOff(id: string, real: boolean, whenOn: string, whenOff: string): string {
    const p: number = this.pendVal(id);
    const on: boolean = p === 1 ? true : (p === 2 ? false : real);
    return on ? whenOn : whenOff;
  }

  private subOf(id: string): string {
    if (id === 'v_toggle_landing_system') {
      const pv: number = this.pendVal(id);
      if (pv > 0) {
        return pv === 1 ? '放下' : '收起';
      }
      return this.gearWord(this.gear);
    } else if (id === 'v_vtol_toggle') {
      return this.deployed(this.vtol) ? '已展开' : '收起';
    } else if (id === 'v_lights') {
      return this.onOff(id, this.lights, '开', '关');
    } else if (id === 'v_power_toggle') {
      const pv: number = this.pendVal(id);
      if (pv > 0) {
        return pv === 1 ? '已通电' : '未通电';
      }
      // 主电源 = 武器 + 护盾两组（引擎是独立的一组电源，可以单独关掉降落）
      const on: number = (this.pwWpn ? 1 : 0) + (this.pwShd ? 1 : 0);
      if (on === 2) {
        return '已通电';
      } else if (on === 0) {
        return '未通电';
      }
      return '部分 ' + on + '/2';
    } else if (id === 'power.weapons') {
      return this.onOff(id, this.pwWpn, '通电', '断电');
    } else if (id === 'power.engines') {
      return fmt(this.speed, 0) + ' m/s';
    } else if (id === 'power.shields') {
      return this.onOff(id, this.pwShd, '通电', '断电');
    } else if (id === 'self.destruct' || id === 'seat.eject') {
      return '长按 1.5 秒';
    } else if (id === 'emergency.exit') {
      return '长按 0.8 秒';
    } else if (id === 'mining.toggle') {
      return this.miningAt > 0 ? '作业中' : '待机';
    } else if (id === 'salvage.toggle') {
      return this.salvageAt > 0 ? '作业中' : '待机';
    } else if (id === 'v_weapon_staggered_fire_toggle') {
      return '连发';
    } else if (id === 'v_weapon_gimbals_state_set_locked') {
      return '锁定';
    } else if (id === 'v_invoke_ping' || id === 'v_scanning_trigger_scan' || id === 'scan.ping') {
      // 遥测不提供扫描半径，这里不再编一个假距离
      return this.pingFill > 0 ? '回波中' : '声呐';
    } else if (id === 'v_atc_request') {
      return '呼叫';
    } else if (id === 'v_power_toggle_thrusters') {
      return this.onOff(id, this.pwEng, '运转', '停机');
    } else if (id === 'v_set_mining_mode') {
      return this.headOut ? '伸出' : '收起';
    } else if (id === 'v_toggle_all_doors') {
      return this.doorLocal ? '已开' : '已闭';
    } else if (id === 'v_transform_cycle') {
      return this.wingWord();
    } else if (id === 'v_ifcs_vector_decoupling_toggle') {
      return this.onOff(id, this.coupled, '耦合', '解耦');
    }
    return '切换';
  }

  /** 这些是布尔开关，点下去就能预判下一态；呼叫、变形、ping 不预判 */
  private canPend(id: string): boolean {
    // 注意：这一串 || 不能断在行尾漏掉，否则 JS 会在换行处自动补分号，
    // 后半段比较变成一条废语句，起落架/引擎/采矿就永远没有预判反馈。
    return id === 'v_lights' || id === 'v_ifcs_vector_decoupling_toggle' ||
      id === 'v_power_toggle' || id === 'v_power_toggle_thrusters' ||
      id === 'power.engines' || id === 'power.weapons' || id === 'power.shields' ||
      id === 'v_toggle_landing_system' || id === 'v_set_mining_mode';
  }

  /** 门/货舱是机械动画，窗口给长一点，避免真实值还没到就先回弹 */
  private pendWin(id: string): number {
    return id === 'v_toggle_all_doors' ? 4000 : 1500;
  }

  /** 0 没有待确认 / 1 期望开 / 2 期望关（1.5s 内有效，超时自动放弃） */
  private pendVal(id: string): number {
    const v: number = this.actVer;
    const at: number | undefined = this.pendAt.get(id);
    if (v < 0 || at === undefined || Date.now() - at > this.pendWin(id)) {
      return 0;
    }
    const want: boolean | undefined = this.pendOn.get(id);
    return want === true ? 1 : 2;
  }

  private markPend(id: string, on: boolean): void {
    this.pendOn.set(id, on);
    this.pendAt.set(id, Date.now());
    this.actVer++;
  }

  /** 真实值追上期望就撤掉临时态 */
  private syncPend(): void {
    let dirty: boolean = false;
    this.pendAt.forEach((at: number, id: string) => {
      const want: boolean | undefined = this.pendOn.get(id);
      if (want === undefined) {
        return;
      }
      if (this.realActive(id) === want || Date.now() - at > this.pendWin(id)) {
        this.pendAt.delete(id);
        this.pendOn.delete(id);
        dirty = true;
      }
    });
    if (dirty) {
      this.actVer++;
    }
  }

  private activeOf(id: string): boolean {
    const p: number = this.pendVal(id);
    if (p > 0) {
      return p === 1;
    }
    return this.realActive(id);
  }

  private realActive(id: string): boolean {
    if (id === 'v_toggle_landing_system') {
      return this.deployed(this.gear);
    } else if (id === 'v_toggle_all_doors') {
      // 门 openState：1 开 / 2 闭
      return this.doorLocal;
    } else if (id === 'v_transform_cycle') {
      // 有真实变形状态就照它，没有（船不上报）就信本地记忆
      return this.wing >= 1 ? this.deployed(this.wing) : this.wingLocal;
    } else if (id === 'v_vtol_toggle') {
      return this.deployed(this.vtol);
    } else if (id === 'v_lights') {
      return this.lights;
    } else if (id === 'v_ifcs_vector_decoupling_toggle') {
      return this.coupled;
    } else if (id === 'v_power_toggle') {
      return this.pwWpn && this.pwShd;
    } else if (id === 'power.weapons') {
      return this.pwWpn;
    } else if (id === 'v_set_mining_mode') {
      return this.headOut;
    } else if (id === 'v_power_toggle_thrusters') {
      return this.pwEng;
    } else if (id === 'power.engines') {
      return this.pwEng;
    } else if (id === 'power.shields') {
      return this.pwShd;
    }
    return false;
  }

  private fire(t: TileDef): void {
    if (t.id === 'v_set_mining_mode' && this.headOut) {
      this.headOut = false;
      this.onCmd('v_set_flight_mode', 0);
      this.flash = '矿头收起 · 回飞行模式';
      return;
    }
    if (t.id === 'v_set_mining_mode') {
      this.headOut = true;
    }
    if (t.id === 'v_toggle_all_doors') {

      this.doorLocal = !this.doorLocal;

    }
    if (t.id === 'v_transform_cycle') {
      this.wingLocal = !this.wingLocal;
    }

    if (this.canPend(t.id)) {
      this.markPend(t.id, !this.realActive(t.id));
    }
    this.onCmd(t.id, 0);
    this.flash = '已发送 · ' + t.label;
    if (t.id === 'mining.toggle') {
      this.miningAt = this.miningAt > 0 ? 0 : Date.now();
      this.salvageAt = 0;
    } else if (t.id === 'salvage.toggle') {
      this.salvageAt = this.salvageAt > 0 ? 0 : Date.now();
      this.miningAt = 0;
    }
    this.applyPick();
  }

  // ---------- 三角电力分配：触点 → 三向权重 ----------

  private allocFrom(x: number, y: number): void {
    const ax: number = this.triAx();
    const ay: number = this.triAy();
    const bx: number = this.triBx();
    const by: number = this.triBy();
    const cx: number = this.triCx();
    const cy: number = this.triCy();
    const den: number = (by - cy) * (ax - cx) + (cx - bx) * (ay - cy);
    let wA: number = ((by - cy) * (x - cx) + (cx - bx) * (y - cy)) / den;
    let wB: number = ((cy - ay) * (x - cx) + (ax - cx) * (y - cy)) / den;
    let wC: number = 1 - wA - wB;
    if (wA < 0) {
      wA = 0;
    }
    if (wB < 0) {
      wB = 0;
    }
    if (wC < 0) {
      wC = 0;
    }
    const sum: number = wA + wB + wC;
    if (sum <= 0) {
      return;
    }
    const nW: number = wA / sum;
    const nS: number = wB / sum;
    const nE: number = wC / sum;
    const before: string = this.quotaKey();
    this.aW = nW;
    this.aS = nS;
    this.aE = nE;
    // 权重变了但整数配额没变，就只重画跟随线，不下发通断命令
    if (before !== this.quotaKey()) {
      this.commitPower();
    }
    this.drawScene();
  }

  /**
   * 把「权重」翻译成官方真能执行的东西：三组电源的通断。
   *
   * 官方遥测里 power 只有 9 组在线布尔，动作只有 set_xxx_on / off，
   * 没有"给引擎 60% 电力"这种指令；所以拖拽的语义是：
   * 谁的扇面够大就通电，被挤到几乎没有的那组断电。
   */
  private commitPower(): void {
    // 迟滞：已经开着的组要掉到 8% 以下才关，已经关掉的组要到 12% 才开，
    // 否则手指停在阈值线上会来回发命令，撞上官方那条"动作有严格限流"。
    const q: number[] = this.quotas();
    let onW: boolean = this.pwHoldQ(q[0]);
    let onS: boolean = this.pwHoldQ(q[1]);
    let onE: boolean = this.pwHoldQ(q[2]);
    // 三组不能全断，至少留配额最大的一组，否则船直接停机
    if (!onW && !onS && !onE) {
      if (q[0] >= q[1] && q[0] >= q[2]) {
        onW = true;
      } else if (q[1] >= q[2]) {
        onS = true;
      } else {
        onE = true;
      }
    }
    const want: boolean[] = [onW, onS, onE];
    const key: string = (onW ? '1' : '0') + (onS ? '1' : '0') + (onE ? '1' : '0');
    const prev: string = this.sentPw.length === 3 ? this.sentPw :
      ((this.pwWpn ? '1' : '0') + (this.pwShd ? '1' : '0') + (this.pwEng ? '1' : '0'));
    if (key === prev) {
      return;
    }
    this.sentPw = key;
    for (let i = 0; i < 3; i++) {
      if (prev.charAt(i) !== key.charAt(i)) {
        this.onCmd(want[i] ? Catalog.PWR_ON[i] : Catalog.PWR_OFF[i], 0);
      }
    }
    this.flash = '电力 ' + q[0] + '/' + q[1] + '/' + q[2] +
      ' · 武器' + (onW ? '开' : '断') + ' 护盾' + (onS ? '开' : '断') +
      ' 引擎' + (onE ? '开' : '断');
  }

  /**
   * 只要还分到格子就算通电，掉到 0 格才关这组电源。
   * 10 格粒度下 1 格 = 最低供电，不会因为少了一格就整组断电。
   */
  private pwHoldQ(q: number): boolean {
    return q >= 1;
  }

  /** 三角某个顶点此刻是不是通电（遥测回读，不猜） */
  private pwOn(i: number): boolean {
    if (i === 0) {
      return this.pwWpn;
    } else if (i === 1) {
      return this.pwShd;
    }
    return this.pwEng;
  }

  /** 电力池总格数：三组配额恒等于它，和永远不变 */
  private readonly PWR_SLOTS: number = 10;

  /**
   * 把归一化权重切成整数配额。
   * 均衡时 10/3 除不尽，余数按 W → S → E 顺序补，所以默认就是 4 / 3 / 3。
   */
  private quotas(): number[] {
    const w: number[] = [this.aW, this.aS, this.aE];
    const q: number[] = [0, 0, 0];
    let used: number = 0;
    for (let i = 0; i < 3; i++) {
      const f: number = w[i] * this.PWR_SLOTS;
      q[i] = Math.floor(f);
      used += q[i];
    }
    let left: number = this.PWR_SLOTS - used;
    while (left > 0) {
      let pick: number = 0;
      let best: number = -2;
      for (let i = 0; i < 3; i++) {
        const frac: number = w[i] * this.PWR_SLOTS - q[i];
        if (frac > best + 0.0001) {
          best = frac;
          pick = i;
        }
      }
      q[pick] = q[pick] + 1;
      left--;
    }
    return q;
  }

  private quotaAt(i: number): number {
    return this.quotas()[i];
  }

  private quotaKey(): string {
    const q: number[] = this.quotas();
    return q[0] + '/' + q[1] + '/' + q[2];
  }

  private knobX(): number {
    return this.aW * this.triAx() + this.aS * this.triBx() + this.aE * this.triCx();
  }

  private knobY(): number {
    return this.aW * this.triAy() + this.aS * this.triBy() + this.aE * this.triCy();
  }

  // ---------- 几何：中心圆 / 护盾椭圆 / 半圆表 ----------

  private circR(): number {
    const a: number = this.ch * 0.285;
    const b: number = this.cw * 0.118;
    return Math.min(a, b);
  }

  /** 护盾环最外层半轴：横向要比圆大一档，纵向同样 */
  private shRx(): number {
    return this.circR() + 12;
  }

  private shRy(): number {
    return this.circR() + 12;
  }

  /** 半圆表半径，贴着护盾环外侧 */
  private gaugeR(): number {
    const a: number = this.ch * 0.30;
    const b: number = this.cw * 0.12;
    return Math.min(a, b);
  }

  private cX(): number {
    return this.cw / 2;
  }

  private cY(): number {
    return this.ch / 2;
  }

  /** 盾型：1 泡罩 / 2 前后 / 4 四象限 */
  private faceCount(): number {
    const n: number = this.shieldN;
    if (n === 1 || n === 2) {
      return n;
    }
    return 4;
  }

  private faceVal(i: number): number {
    if (i === 0) {
      return this.clamp01(this.sf0);
    } else if (i === 1) {
      return this.clamp01(this.sf1);
    } else if (i === 2) {
      return this.clamp01(this.sf2);
    }
    return this.clamp01(this.sf3);
  }

  /** 面序 0 前 1 后 2 左 3 右；canvas 的 y 朝下，90° 指下方，故「前」= 238°~302° */
  private faceA0(i: number): number {
    const n: number = this.faceCount();
    if (n === 2) {
      return i === 0 ? 202 : 22;
    }
    if (i === 0) {
      return 238;
    } else if (i === 1) {
      return 58;
    } else if (i === 2) {
      return 148;
    }
    return 328;
  }

  private faceA1(i: number): number {
    const n: number = this.faceCount();
    if (n === 2) {
      return i === 0 ? 338 : 158;
    }
    if (i === 0) {
      return 302;
    } else if (i === 1) {
      return 122;
    } else if (i === 2) {
      return 212;
    }
    return 392;
  }

  private faceName(i: number): string {
    if (i === 0) {
      return '前';
    } else if (i === 1) {
      return '后';
    } else if (i === 2) {
      return '左';
    }
    return '右';
  }

  private faceColor(r: number): string {
    if (r < 0.12) {
      return Pal.BAD;
    } else if (r < 0.3) {
      return Pal.WARN;
    }
    return Pal.SHIP;
  }

  private faceLayers(r: number): number {
    // 0 就是 0 层；只要开始回充就有第一圈，避免 5% 看起来像完全没盾
    const v: number = this.clamp01(r);
    if (v <= 0.004) {
      return 0;
    }
    return Math.max(1, Math.ceil(v * 5));
  }

  // ---------- Canvas 绘制 ----------

  private drawScene(): void {
    const w: number = this.ctx.width;
    const h: number = this.ctx.height;
    if (w <= 0 || h <= 0) {
      return;
    }
    this.ctx.clearRect(0, 0, w, h);
    this.drawCenter(w, h);
    this.drawShield(w, h);
    // 速度 / 加速度：贴着第二层护盾环外沿的一列梯形火炬，自下而上点亮
    this.drawLadder(-1, 10, this.speed / 300, 'SPD', fmt(this.speed, 0));
    this.drawLadder(1, 10, Math.abs(this.accel) / 40, 'ACC',
      (this.accel >= 0 ? '+' : '') + fmt(this.accel, 1));
    if (this.mode !== 2 && this.mode !== 3) {
      this.drawTriangle();
    }
  }

  /** 中心圆：底色 + 双环，三角另由 ArkUI 叠在上面（要接拖拽手势） */
  private drawCenter(w: number, h: number): void {
    const cx: number = w / 2;
    const cy: number = h / 2;
    const r: number = Math.min(h * 0.245, w * 0.098);

    this.ctx.beginPath();
    this.ctx.arc(cx, cy, r, 0, Math.PI * 2);
    this.ctx.fillStyle = '#080C11';
    this.ctx.fill();
    this.ctx.strokeStyle = Pal.SHIP_DIM;
    this.ctx.lineWidth = 1.5;
    this.ctx.stroke();

    this.ctx.beginPath();
    this.ctx.arc(cx, cy, r - 7, 0, Math.PI * 2);
    this.ctx.strokeStyle = '#2039D3FF';
    this.ctx.lineWidth = 1;
    this.ctx.stroke();

    // 四个方向的短刻度，读起来像仪表而不是普通圆
    for (let k = 0; k < 24; k++) {
      const ang: number = k * Math.PI / 12;
      const len: number = k % 6 === 0 ? 7 : 3;
      this.ctx.beginPath();
      this.ctx.moveTo(cx + (r - 1) * Math.cos(ang), cy + (r - 1) * Math.sin(ang));
      this.ctx.lineTo(cx + (r - 1 - len) * Math.cos(ang), cy + (r - 1 - len) * Math.sin(ang));
      this.ctx.strokeStyle = k % 6 === 0 ? Pal.SHIP_DIM : Pal.LINE;
      this.ctx.lineWidth = 1;
      this.ctx.stroke();
    }
  }

  /** 护盾薄膜：四个方位各一叠同心弧，层数 = 该面剩余量 */
  private drawShield(w: number, h: number): void {
    const cx: number = w / 2;
    const cy: number = h / 2;
    const rx: number = Math.min(h * 0.245, w * 0.098) + 12;
    const ry: number = rx;

    const n: number = this.faceCount();
    // 护盾断电、或整体没充能：只留极暗的膜壳占位，不产生任何亮层
    let top: number = 0;
    for (let i = 0; i < n; i++) {
      const fv: number = this.faceVal(i);
      if (fv > top) {
        top = fv;
      }
    }
    if (!this.pwShd || top <= 0.004) {
      // 断电或空盾：整层不画，护盾层与真实值同步消失
      this.ctx.globalAlpha = 1;
      return;
    }
    for (let i = 0; i < n; i++) {
      const v: number = this.faceVal(i);
      const layers: number = this.faceLayers(v);
      const col: string = this.faceColor(v);
      const a0: number = this.faceA0(i) * Math.PI / 180;
      const a1: number = this.faceA1(i) * Math.PI / 180;
      for (let L = 0; L < layers; L++) {
        this.ctx.globalAlpha = 1 - L * 0.14;
        this.ctx.beginPath();
        if (n === 1) {
          this.ctx.ellipse(cx, cy, rx - L * 4, ry - L * 4, 0, 0, Math.PI * 2);
        } else {
          this.ctx.ellipse(cx, cy, rx - L * 4, ry - L * 4, 0, a0, a1);
        }
        this.ctx.strokeStyle = col;
        this.ctx.lineWidth = L === 0 ? 2.6 : 1.4;
        this.ctx.stroke();
      }
    }
    this.ctx.globalAlpha = 1;
  }

  /**
   * 半圆格栅表（赛车那味）：12 格沿 180° 排开，已用格亮青，未用格留暗线。
   * mirrored=true 表示表在中心右侧，弧朝外鼓。
   */
  /** 速度/加速度：贴环的梯形火炬柱（赛车紧凑表），不铺大字 */
  private drawLadder(side: number, cells: number, norm: number, cap: string,
    val: string): void {
    const cx: number = this.cw / 2;
    const cy: number = this.ch / 2;
    const inner: number = this.shRx() + 14;
    const pitch: number = Math.max(8, Math.min(12, this.ch * 0.036));
    const cellH: number = pitch * 0.55;
    const total: number = cells * pitch;
    const len: number = Math.max(14, Math.min(24, this.ch * 0.065));
    const lit: number = Math.round(this.clamp01(norm) * cells);
    const xIn: number = cx + side * inner;
    const xOut: number = cx + side * (inner + len);

    for (let k = 0; k < cells; k++) {
      const yc: number = cy + total / 2 - pitch * k - pitch / 2;
      const hIn: number = cellH * 0.30;
      const hOut: number = cellH * 0.55;
      this.ctx.beginPath();
      this.ctx.moveTo(xIn, yc - hIn);
      this.ctx.lineTo(xOut, yc - hOut);
      this.ctx.lineTo(xOut, yc + hOut);
      this.ctx.lineTo(xIn, yc + hIn);
      this.ctx.closePath();
      this.ctx.fillStyle = k < lit ? Pal.SHIP : '#1E39D3FF';
      this.ctx.fill();
    }

    // 外侧一根细竖线收口，读起来像刻度轨
    this.ctx.beginPath();
    this.ctx.moveTo(xOut + side * 2, cy - total / 2);
    this.ctx.lineTo(xOut + side * 2, cy + total / 2);
    this.ctx.strokeStyle = Pal.LINE;
    this.ctx.lineWidth = 1;
    this.ctx.stroke();

    this.ctx.textAlign = 'center';
    this.ctx.font = '8px sans-serif';
    this.ctx.fillStyle = Pal.DIM;
    this.ctx.fillText(cap, (xIn + xOut) / 2, cy - total / 2 - 6);
    this.ctx.font = '10px sans-serif';
    this.ctx.fillStyle = Pal.TEXT;
    this.ctx.fillText(val, (xIn + xOut) / 2, cy + total / 2 + 13);
  }

  /** 中心三角：三边固定，重心跟着电力权重走，三条跟随线同步 */
  private drawTriangle(): void {
    const ax: number = this.triAx();
    const ay: number = this.triAy();
    const bx: number = this.triBx();
    const by: number = this.triBy();
    const cx: number = this.triCx();
    const cy: number = this.triCy();
    const kx: number = this.knobX();
    const ky: number = this.knobY();

    this.ctx.beginPath();
    this.ctx.moveTo(ax, ay);
    this.ctx.lineTo(bx, by);
    this.ctx.lineTo(cx, cy);
    this.ctx.closePath();
    this.ctx.strokeStyle = Pal.SHIP_DIM;
    this.ctx.lineWidth = 1;
    this.ctx.stroke();

    const px: number[] = [ax, bx, cx];
    const py: number[] = [ay, by, cy];
    const w: number[] = [this.aW, this.aS, this.aE];
    for (let i = 0; i < 3; i++) {
      this.ctx.beginPath();
      this.ctx.moveTo(kx, ky);
      this.ctx.lineTo(px[i], py[i]);
      // 线宽仍按本地权重，颜色按游戏回读的通断：亮青=通电，灰=已断电
      const qi: number = this.quotaAt(i);
      this.ctx.strokeStyle = this.pwOn(i) ? (qi >= 4 ? Pal.SHIP : '#8C39D3FF') : '#4A4F55';
      this.ctx.lineWidth = qi >= 4 ? 2 : 1;
      this.ctx.stroke();
    }

    for (let i = 0; i < 3; i++) {
      this.ctx.fillStyle = this.pwOn(i) ? Pal.SHIP : '#4A4F55';
      this.ctx.fillRect(px[i] - 2.5, py[i] - 2.5, 5, 5);
    }

    this.ctx.beginPath();
    this.ctx.arc(kx, ky, 6, 0, Math.PI * 2);
    this.ctx.fillStyle = '#3339D3FF';
    this.ctx.fill();
    this.ctx.strokeStyle = Pal.SHIP;
    this.ctx.lineWidth = 2;
    this.ctx.stroke();
  }

  /** 扫描回波：画在覆盖层，从中心扩散到整块面板 */
  private drawScanFx(): void {
    this.sctx.clearRect(0, 0, this.cw, this.ch);
    if (this.scanStart <= 0) {
      return;
    }
    const t: number = (Date.now() - this.scanStart) / 1000;
    if (t > 1.3) {
      this.scanStart = 0;
      return;
    }
    const cx: number = this.cw / 2;
    const cy: number = this.ch / 2;
    const maxR: number = Math.sqrt(cx * cx + cy * cy);

    // 圆心高亮：先亮后散
    const glow: number = Math.max(0, 1 - t / 0.55);
    if (glow > 0) {
      const gr: number = this.circR() * (1 + (1 - glow) * 0.5);
      const g: CanvasGradient = this.sctx.createRadialGradient(cx, cy, 0, cx, cy, gr);
      g.addColorStop(0, `rgba(57,211,255,${(0.30 * glow).toFixed(2)})`);
      g.addColorStop(0.7, `rgba(57,211,255,${(0.10 * glow).toFixed(2)})`);
      g.addColorStop(1, 'rgba(57,211,255,0)');
      this.sctx.fillStyle = g;
      this.sctx.beginPath();
      this.sctx.arc(cx, cy, gr, 0, Math.PI * 2);
      this.sctx.fill();
    }

    // 三道扩散环，推出面板边界
    for (let i = 0; i < 3; i++) {
      const tt: number = t - i * 0.13;
      if (tt <= 0 || tt > 1) {
        continue;
      }
      const rr: number = maxR * tt;
      const a: number = 0.75 * (1 - tt);
      this.sctx.beginPath();
      this.sctx.arc(cx, cy, rr, 0, Math.PI * 2);
      this.sctx.strokeStyle = `rgba(57,211,255,${a.toFixed(2)})`;
      this.sctx.lineWidth = 4 - tt * 3.2;
      this.sctx.stroke();
    }

    // 整块面板一起泛一下光，像玻璃被扫过
    const edge: number = Math.max(0, 0.35 - t) / 0.35;
    if (edge > 0) {
      this.sctx.strokeStyle = `rgba(57,211,255,${(0.35 * edge).toFixed(2)})`;
      this.sctx.lineWidth = 2;
      this.sctx.strokeRect(1, 1, this.cw - 2, this.ch - 2);
    }
  }

  // ---------- 组件 ----------

  @Builder
  linkBars() {
    Row({ space: 2 }) {
      ForEach([0, 1, 2], (i: number) => {
        Column()
          .width(3)
          .height(6 + i * 4)
          .backgroundColor(i < this.lagLevel ?
            (this.lagLevel === 1 ? Pal.OK : (this.lagLevel === 2 ? Pal.WARN : Pal.BAD)) : Pal.OFF)
      }, (v: number, i: number) => i.toString())
    }
    .height(16)
    .alignItems(VerticalAlign.Bottom)
  }

  @Builder
  scanLayer() {
    Canvas(this.sctx)
      .width('100%')
      .height('100%')
      .hitTestBehavior(HitTestMode.None)
  }

  @Builder
  paintLayer() {
    Canvas(this.ctx)
      .width('100%')
      .height('100%')
      .onReady(() => {
        this.drawScene();
      })
  }

  /**
   * 中心三角的触摸层（三角本体由 Canvas 画，线才能跟着权重动）。
   * 点按 / 拖拽 = 电力分配；按住 1 秒不动 = 扫一次，不松手每秒再扫一次。
   */
  @Builder
  powerTriangle() {
    Stack()
      .width(this.circR() * 2)
      .height(this.circR() * 2)
      .position({ x: this.cw / 2 - this.circR(), y: this.ch / 2 - this.circR() })
      .onTouch((e: TouchEvent) => {
        if (e.touches.length === 0) {
          this.endHold();
          return;
        }
        const lx: number = e.touches[0].x;
        const ly: number = e.touches[0].y;
        const px: number = this.cw / 2 - this.circR() + lx;
        const py: number = this.ch / 2 - this.circR() + ly;
        if (e.type === TouchType.Down) {
          this.downMs = Date.now();
          this.downX = lx;
          this.downY = ly;
          this.touchMoved = false;
          this.holdFired = false;
          this.beginHold();
        } else if (e.type === TouchType.Move) {
          const dx: number = lx - this.downX;
          const dy: number = ly - this.downY;
          if (dx * dx + dy * dy > 64) {
            if (!this.touchMoved) {
              this.touchMoved = true;
              this.endHold();
            }
            this.allocFrom(px, py);
          }
        } else if (e.type === TouchType.Up) {
          const moved: boolean = this.touchMoved;
          const scanned: boolean = this.holdFired;
          this.endHold();
          if (!moved && !scanned) {
            this.allocFrom(px, py);
          }
          this.holdFired = false;
        } else {
          this.endHold();
        }
      })
  }

  /** 按住不动：1 秒后扫一次，之后每秒一次，直到松手 */
  private beginHold(): void {
    this.endHold();
    this.holdTimer = setInterval(() => {
      if (!this.touchMoved && Date.now() - this.downMs >= 900) {
        this.fireScan();
      }
    }, 1000);
  }

  private endHold(): void {
    if (this.holdTimer >= 0) {
      clearInterval(this.holdTimer);
      this.holdTimer = -1;
    }
  }

  /** 长按船灯：系统自检 + toast */
  private selftest(): void {
    this.onCmd('sys.selftest', 0);
    this.flash = '系统自检 · 开始巡检';
    try {
      promptAction.showToast({ message: '开始自检 · 全船系统巡检', duration: 1600 });
    } catch (e) {
    }
  }

  private fireScan(): void {
    this.holdFired = true;
    this.firePing();
  }

  /**
   * PING 只发一次、1.5 秒内不许重复：游戏那边一次声呐本来就要回波时间，
   * 连点只会打爆链路，所以这里用本地冷却卡住。
   */
  private firePing(): void {
    const now: number = Date.now();
    if (now - this.pingAt < ControlPanel.PING_CD) {
      const left: number = (ControlPanel.PING_CD - (now - this.pingAt)) / 1000;
      this.flash = 'PING 冷却 ' + left.toFixed(1) + 's';
      return;
    }
    this.pingAt = now;
    this.onCmd(this.SCAN_ACT, 0);
    // 水波纹不等回执：点下去立刻有反馈（长按三角中心走的也是这里）
    this.playScan();
    this.startPingFill();
  }

  /** 点击后的盈满：0 → 1 走完整个冷却，条满即归零，正好表示可以再点 */
  private startPingFill(): void {
    if (this.pingTimer >= 0) {
      clearInterval(this.pingTimer);
    }
    const t0: number = Date.now();
    this.pingFill = 0.001;
    this.pingTimer = setInterval(() => {
      const p: number = (Date.now() - t0) / ControlPanel.PING_CD;
      if (p >= 1) {
        this.pingFill = 0;
        clearInterval(this.pingTimer);
        this.pingTimer = -1;
      } else {
        this.pingFill = p;
      }
    }, 40);
  }


  /** 作业链：采矿/打捞时中心圆里换成一串可点工序 */
  @Builder
  workChain(steps: string[], title: string) {
    Column() {
      Text(title).fontSize(9).fontColor(Pal.SHIP_DIM).letterSpacing(1)
      Column({ space: 4 }) {
        ForEach(steps, (s: string, i: number) => {
          Row() {
            Text(s).fontSize(10).fontColor(this.chain[i] ? Pal.TEXT : Pal.DIM).layoutWeight(1)
            Text(this.chain[i] ? '运行' : '待机')
              .fontSize(8)
              .fontColor(this.chain[i] ? Pal.SHIP : Pal.OFF)
          }
          .width('100%')
          .padding({ left: 6, right: 6, top: 3, bottom: 3 })
          .backgroundColor(this.chain[i] ? '#1239D3FF' : Pal.CARD2)
          .borderRadius(4)
          .onClick(() => {
            const next: boolean[] = this.chain.slice();
            next[i] = !next[i];
            this.chain = next;
            this.flash = (next[i] ? '启用 · ' : '停用 · ') + s;
          })
        }, (s: string, i: number) => i.toString())
      }
      .width('100%')
      .margin({ top: 5 })
    }
    .width(this.tw * 0.82)
    .alignItems(HorizontalAlign.Center)
  }

  @Builder
  centerStage() {
    if (this.mode === 2) {
      this.workChain(['激光切割', '精炼', '刮除收集', '货舱'], '作业链')
    } else {
      this.powerTriangle()
    }
  }

  /** 外围格子：名字 + 自己的读数，格子之间无缝，读数贴在按钮上 */
  private tileCmd(kind: number, wv: number, hv: number): string {
    const w: number = vp2px(wv);
    const h: number = vp2px(hv);
    const c: number = Math.min(vp2px(56), Math.min(w, h) * 0.52);
    if (kind === 1) {
      return `M0 0 L${w} 0 L${w} ${h - c} L${w - c} ${h} L0 ${h} Z`;
    } else if (kind === 2) {
      return `M0 0 L${w} 0 L${w} ${h} L${c} ${h} L0 ${h - c} Z`;
    } else if (kind === 3) {
      return `M0 0 L${w - c} 0 L${w} ${c} L${w} ${h} L0 ${h} Z`;
    } else if (kind === 4) {
      return `M${c} 0 L${w} 0 L${w} ${h} L0 ${h} L0 ${c} Z`;
    }
    return `M0 0 L${w} 0 L${w} ${h} L0 ${h} Z`;
  }

  /** 异形块要把文字往没切的那边让 */
  private tilePad(kind: number): number {
    if (kind === 1 || kind === 3) {
      return 34;
    } else if (kind === 2 || kind === 4) {
      return 34;
    }
    return 0;
  }

  @Builder
  shellTile(t: TileDef, w: number, h: number, kind: number) {
    Stack({ alignContent: Alignment.BottomStart }) {
      // 底板：原来的卡片底色挪到这一层
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(this.activeOf(t.id) ? '#12212C' : '#07090B')
      // PING 的盈满条：点一下从底部长上来，1.5 秒铺满即消失
      if (t.id === this.SCAN_ACT && this.pingFill > 0) {
        Column()
          .width('100%')
          .height((this.pingFill * 100) + '%')
          .backgroundColor('#2E39D3FF')
      }
      Column() {
      Row() {
        Column()
          .width(4)
          .height(4)
          .backgroundColor(this.activeOf(t.id) ? Pal.SHIP : Pal.OFF)
          .margin({ right: 5 })
        Text(t.en).fontSize(7).fontColor(Pal.DIM).letterSpacing(0.5).layoutWeight(1)
        if (t.hold > 0) {
          Text('长按').fontSize(7).fontColor(Pal.WARN)
        }
      }
      .width('100%')

      Blank()

      Row() {
        Text(t.label)
          .fontSize(h > 80 ? 16 : 13)
          .fontWeight(FontWeight.Medium)
          .fontColor(t.hold > 0 ? Pal.WARN :
            (this.activeOf(t.id) ? Pal.SHIP : Pal.TEXT))
          .maxLines(1)
          .layoutWeight(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.subOf(t.id))
          .fontSize(8)
          .fontColor(this.activeOf(t.id) ? Pal.SHIP : Pal.DIM)
          .maxLines(1)
          .flexShrink(0)
          .margin({ left: 4 })
      }
      .width('100%')
      .alignItems(VerticalAlign.Bottom)

      Column()
        .width('100%')
        .height(2)
        .backgroundColor(this.activeOf(t.id) ? Pal.SHIP : Pal.LINE)
        .margin({ top: 5 })
    }
    .width('100%')
    .height('100%')
    .padding({ left: 9 + (kind === 2 || kind === 4 ? this.tilePad(kind) : 0),
      right: 8 + (kind === 1 || kind === 3 ? this.tilePad(kind) : 0),
      top: 6, bottom: 6 })
    }
    .width(w)
    .height(h)
    .border({ width: this.activeOf(t.id) ? 1 : 0.5,
      color: this.activeOf(t.id) ? Pal.SHIP : '#2A3238' })
    .shadow(this.activeOf(t.id) ?
      { radius: 10, color: '#5539D3FF', offsetX: 0, offsetY: 0 } : undefined)
    .clipShape(new Path({
      width: vp2px(w),
      height: vp2px(h),
      commands: this.tileCmd(kind, w, h)
    }))
    .onClick(() => {
      if (this.lampLong) {
        this.lampLong = false;
        return;
      }
      // PING 自带 1.5 秒冷却，走单独入口，不进通用开关流程
      if (t.id === this.SCAN_ACT) {
        this.firePing();
        return;
      }
      if (t.hold === 0) {
        this.fire(t);
      } else {
        this.flash = '需长按 · ' + t.label;
      }
    })
    .gesture(LongPressGesture({ repeat: false, duration: t.hold > 0 ? t.hold : 500 })
      .onAction(() => {
        if (t.hold > 0) {
          this.fire(t);
        } else if (t.id === 'v_set_mining_mode') {
          this.buzz(40);
          this.headOut = true;
          this.onCmd('v_set_salvage_mode', 0);
          this.flash = '切到打捞模式 · 回收头伸出';
        } else if (t.id === 'v_lights') {
          this.buzz(40);
          this.lampLong = true;
          this.selftest();
          setTimeout(() => {
            this.lampLong = false;
          }, 900);
        }
      }))
  }

  /** 护盾方位字：只标方向，不标数值 */
  @Builder
  faceTag(i: number) {
    Text(this.faceName(i))
      .fontSize(9)
      .fontColor(this.faceColor(this.faceVal(i)))
      .opacity(0.85)
      .width(16)
      .height(14)
      .textAlign(TextAlign.Center)
      .position({
        x: this.cX() + (this.shRx() - 6) * Math.cos((this.faceA0(i) + this.faceA1(i)) / 2 * Math.PI / 180) - 7,
        y: this.cY() + (this.shRy() - 6) * Math.sin((this.faceA0(i) + this.faceA1(i)) / 2 * Math.PI / 180) - 6
      })
  }

  build() {
    Column({ space: 2 }) {
      // ---- 抬头：状态 + 三级链路灯 + 船名 + 设置（不再单独占一条数值带）----
      Row() {
        Row() {
          Row()
            .width(5)
            .height(5)
            .backgroundColor(this.lagLevel === 3 ? Pal.BAD : Pal.SHIP)
            .margin({ right: 6 })
          Text('舰桥').fontSize(10).fontColor(Pal.SHIP).letterSpacing(1)
          Text('  ' + this.modeText).fontSize(8).fontColor(Pal.DIM)
          Text('  长按切步行').fontSize(7).fontColor(Pal.OFF)
        }
        .alignItems(VerticalAlign.Center)
        .padding({ left: 6, right: 8, top: 3, bottom: 3 })
        .gesture(LongPressGesture({ repeat: false, duration: 500 })
          .onAction(() => {
            this.buzz(40);
            AppStorage.setOrCreate<number>('ui.modeLocal', 1);
            Settings.setModePick('1');
            promptAction.showToast({ message: '步行面板', duration: 900 });
          }))

        Text(this.ring().name + ' · ' + this.ring().en)
          .gesture(LongPressGesture({ repeat: false, duration: 600 })
            .onAction(() => {
              AppStorage.setOrCreate<number>('ui.modeLocal', 1);
            }))
          .fontSize(9)
          .fontColor(Pal.SHIP)
          .letterSpacing(1.5)
          .margin({ left: 12 })
          .padding({ left: 8, right: 8, top: 2, bottom: 2 })
          .border({ width: 1, color: Pal.SHIP })
          .borderRadius(3)

        Text('  ' + this.autoNote).fontSize(7).fontColor(Pal.OFF)
        Text('  ' + this.masterWord()).fontSize(8).fontColor(Pal.SHIP)

        Blank()

        this.linkBars()
        Text('  ' + this.linkText).fontSize(8).fontColor(this.lagLevel === 1 ? Pal.OK :
          (this.lagLevel === 2 ? Pal.WARN : (this.lagLevel === 3 ? Pal.BAD : Pal.DIM)))
        Text('  ' + this.hz + 'Hz').fontSize(8).fontColor(Pal.DIM)
        Text('  ' + this.shipName).fontSize(8).fontColor(Pal.DIM).margin({ left: 8 })
        Text('设置')
          .fontSize(8)
          .fontColor(Pal.DIM)
          .margin({ left: 8 })
          .padding({ left: 8, right: 8, top: 3, bottom: 3 })
          .border({ width: 1, color: Pal.LINE })
          .borderRadius(3)
          .onClick(() => {
            this.onSettings();
          })
      }
      .width('100%')
      .height(22)
      .alignItems(VerticalAlign.Center)

      // ---- 主区：Canvas 画三层弧，外面铺满按钮格 ----
      Stack() {
        this.paintLayer()

        ForEach([0, 1, 2, 3], (i: number) => {
          if (i < this.faceCount()) {
            this.faceTag(i)
          }
        }, (i: number) => 'tag' + i.toString() + '_' + Math.round(this.cw))

        // 中心：三角分电（点按/拖拽）+ 长按连续扫描；采矿/打捞时换成作业链
        if (this.mode === 2) {
          Column() {
            this.centerStage()
          }
          .position({ x: this.cw / 2 - this.tw * 0.41, y: this.ch / 2 - this.th * 0.4 })
        } else {
          this.powerTriangle()
          Text(this.pwWpn ? '武器 ' + this.quotaAt(0) : '武器 断')
            .fontSize(9)
            .fontColor(this.pwWpn ? (this.aW > 0.4 ? Pal.SHIP : Pal.DIM) : '#5A6068')
            .position({ x: this.cw / 2 - 20, y: this.triAy() + 10 })
          Text(this.pwShd ? '护盾 ' + this.quotaAt(1) : '护盾 断')
            .fontSize(9)
            .fontColor(this.pwShd ? (this.aS > 0.4 ? Pal.SHIP : Pal.DIM) : '#5A6068')
            .position({ x: this.cw / 2 - this.triR() * 0.44 - 22, y: this.ch / 2 - this.triR() * 0.26 - 6 })
          Text(this.pwEng ? '引擎 ' + this.quotaAt(2) : '引擎 断')
            .fontSize(9)
            .fontColor(this.pwEng ? (this.aE > 0.4 ? Pal.SHIP : Pal.DIM) : '#5A6068')
            .position({ x: this.cw / 2 + this.triR() * 0.44 - 22, y: this.ch / 2 - this.triR() * 0.26 - 6 })
        }

        // 外围按钮壳
        ForEach(this.slots(), (s: SlotDef, i: number) => {
          Column() {
            this.shellTile(this.tileAt(i), s.w - 1, s.h - 1, s.kind)
          }
          .position({ x: s.x, y: s.y })
        }, (s: SlotDef, i: number) => i.toString() + '_' + Math.round(this.cw))

        // 扫描回波盖在所有按钮之上
        this.scanLayer()
      }
      .width('100%')
      .layoutWeight(1)
      .onAreaChange((oldV: Area, newV: Area) => {
        const w: number = Number(newV.width);
        const h: number = Number(newV.height);
        if (w > 0 && h > 0 && (Math.abs(w - this.cw) > 1 || Math.abs(h - this.ch) > 1)) {
          this.cw = w;
          this.ch = h;
          this.drawScene();
        }
      })

      Row() {
        Text('//').fontSize(8).fontColor(Pal.SHIP_DIM).margin({ right: 6 })
        Text(this.flash.length > 0 ? this.flash :
          (this.lastEvent.length > 0 ? this.lastEvent :
            '中心拖拽分电 · 壳上按钮即发 · 状态在设置里可手动锁定'))
          .fontSize(8)
          .fontColor(this.flash.length > 0 ? Pal.SHIP : Pal.DIM)
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .width('100%')
      .height(12)
    }
    .width('100%')
    .layoutWeight(1)
    .padding({ left: 6 + this.insL, right: 6 + this.insR, bottom: 3 })
  }
}
