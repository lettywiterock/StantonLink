import { Pal } from '../theme/Theme';
import { vibrator } from '@kit.SensorServiceKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { Settings } from '../../core/config/Settings';

/**
 * 步行模式（FPS / 地面 / EVE / 驾驶位但非飞船面板）——横屏。
 *
 * 设计目标：这不是操控台，是「生存状态仪表」。玩家低头看一眼就知道
 *   我还能撑多久（血/O₂/饿/渴）、外面能不能活（气压/温度/辐射/大气）、
 *   身上有没有毛病（负面状态）、要不要跑（危机等级）。
 *
 * 所以：
 *   - 操作只留「表情」一个入口（长按开轮盘，左右拖拽翻页，34 个官方 emote_*）
 *   - 其余全部是读数：左列体征条、中央体征环、右列环境与合同
 *   - HP 或 O₂ 见底、辐射/失压超标 → 全屏红光脉冲 + 顶部横幅
 *
 * 数据全部来自官方 ActorFrame（actor.vitals / environment / state），
 * 阈值是面板本地判定（游戏不给「危险」这种结论）。
 */

/** 表情：中文 / 英文 / 官方动作名（ListTriggerableActions 里 player_emotes 共 34 个） */
interface Emo {
  cn: string;
  en: string;
  act: string;
}

@Component
export struct NormalMode {
  onCmd: (action: string, arg: number) => void = () => {
  };

  // ---- 体征 ----
  @StorageProp('ui.h.health') @Watch('onData') health: number = 1;
  @StorageProp('ui.h.oxygen') @Watch('onData') oxygen: number = 1;
  @StorageProp('ui.h.hunger') @Watch('onData') hunger: number = 1;
  @StorageProp('ui.h.thirst') @Watch('onData') thirst: number = 1;
  @StorageProp('ui.h.temp') bodyTemp: number = 36.5;
  @StorageProp('ui.h.heart') heartRate: number = 0;
  @StorageProp('ui.h.gravity') gravity: number = 1;
  // ---- 环境 ----
  @StorageProp('ui.h.rad') @Watch('onData') rad: number = 0;
  @StorageProp('ui.h.extTemp') extTemp: number = 0;
  @StorageProp('ui.h.pressure') pressure: number = 1;
  @StorageProp('ui.h.intox') intox: number = 0;
  // ---- 身份 / 地点 ----
  @StorageProp('ui.h.armistice') armistice: boolean = false;
  @StorageProp('ui.h.breathable') breathable: boolean = true;
  @StorageProp('ui.h.jurisdiction') jurisdiction: string = '—';
  @StorageProp('ui.h.place') place: string = '—';
  @StorageProp('ui.h.system') system: string = '—';
  @StorageProp('ui.h.player') player: string = '—';
  @StorageProp('ui.h.crime') crime: number = 0;
  @StorageProp('ui.h.uec') uec: number = 0;
  // ---- 合同 ----
  @StorageProp('ui.c.title') cTitle: string = '';
  @StorageProp('ui.c.obj') cObj: string = '';
  @StorageProp('ui.c.done') cDone: number = 0;
  @StorageProp('ui.c.all') cAll: number = 0;
  @StorageProp('ui.c.end') cEnd: number = 0;

  @State cw: number = 1000;
  @State ch: number = 520;
  @State pulse: boolean = false;
  @State nowMs: number = 0;
  @State showEmote: boolean = false;
  @State emotePage: number = 0;
  @State flash: string = '';

  private pctx: CanvasRenderingContext2D =
    new CanvasRenderingContext2D(new RenderingContextSettings(true));
  private lastDraw: number = 0;
  private pulseTimer: number = -1;
  private clockTimer: number = -1;
  private emoteCtl: SwiperController = new SwiperController();
  /** 打开轮盘的时刻：长按松手那一下会被遮罩误判成"点空白关闭"，用它挡掉 */
  private emoteOpenAt: number = 0;
  private pressTimer: number = -1;
  private longFired: boolean = false;

  private emotes: Emo[] = [
    { cn: '挥手', en: 'WAVE', act: 'emote_wave' },
    { cn: '问候', en: 'GREET', act: 'emote_greet' },
    { cn: '同意', en: 'AGREE', act: 'emote_agree' },
    { cn: '反对', en: 'DISAGREE', act: 'emote_disagree' },
    { cn: '敬礼', en: 'SALUTE', act: 'emote_salute' },
    { cn: '鼓掌', en: 'CLAP', act: 'emote_clap' },
    { cn: '欢呼', en: 'CHEER', act: 'emote_cheer' },
    { cn: '大笑', en: 'LAUGH', act: 'emote_laugh' },
    { cn: '点头', en: 'ATTENTION', act: 'emote_attention' },
    { cn: '指向', en: 'POINT', act: 'emote_point' },
    { cn: '过来', en: 'COME', act: 'emote_come' },
    { cn: '等待', en: 'WAIT', act: 'emote_wait' },
    { cn: '鞠躬', en: 'BOW', act: 'emote_bow' },
    { cn: '坐下', en: 'SIT', act: 'emote_sit' },
    { cn: '睡觉', en: 'SLEEP', act: 'emote_sleep' },
    { cn: '放松', en: 'AT EASE', act: 'emote_atease' },
    { cn: '生气', en: 'ANGRY', act: 'emote_angry' },
    { cn: '嘲讽', en: 'TAUNT', act: 'emote_taunt' },
    { cn: '威胁', en: 'THREATEN', act: 'emote_threaten' },
    { cn: '粗鲁', en: 'RUDE', act: 'emote_rude' },
    { cn: '胆小鬼', en: 'CHICKEN', act: 'emote_chicken' },
    { cn: '敷衍', en: 'BLAH', act: 'emote_blah' },
    { cn: '无聊', en: 'BORED', act: 'emote_bored' },
    { cn: '惊呼', en: 'GASP', act: 'emote_gasp' },
    { cn: '哭泣', en: 'CRY', act: 'emote_cry' },
    { cn: '失败', en: 'FAILURE', act: 'emote_failure' },
    { cn: '得意', en: 'GLOAT', act: 'emote_gloat' },
    { cn: '秀肌肉', en: 'FLEX', act: 'emote_flex' },
    { cn: '调情', en: 'FLIRT', act: 'emote_flirt' },
    { cn: '跳舞', en: 'DANCE', act: 'emote_dance' },
    { cn: '吹口哨', en: 'WHISTLE', act: 'emote_whistle' },
    { cn: '打嗝', en: 'BURP', act: 'emote_burp' },
    { cn: '闻一下', en: 'SMELL', act: 'emote_smell' },
    { cn: '出发', en: 'LAUNCH', act: 'emote_launch' }
  ];

  aboutToAppear(): void {
    this.nowMs = Date.now();
    this.clockTimer = setInterval(() => {
      this.nowMs = Date.now();
    }, 1000);
    this.pulseTimer = setInterval(() => {
      const lv: number = this.level();
      if (lv < 2) {
        if (this.pulse) {
          this.pulse = false;
        }
        return;
      }
      this.pulse = !this.pulse;
    }, 520);
  }

  aboutToDisappear(): void {
    if (this.clockTimer >= 0) {
      clearInterval(this.clockTimer);
      this.clockTimer = -1;
    }
    if (this.pulseTimer >= 0) {
      clearInterval(this.pulseTimer);
      this.pulseTimer = -1;
    }
  }

  // ---------- 取值与判定 ----------

  private c01(v: number): number {
    if (!isFinite(v)) {
      return 0;
    }
    if (v < 0) {
      return 0;
    } else if (v > 1) {
      return 1;
    }
    return v;
  }

  private hp(): number {
    return this.c01(this.health);
  }

  private o2(): number {
    return this.c01(this.oxygen);
  }

  /** 0 安全 / 1 注意 / 2 危险 / 3 危机（面板本地阈值） */
  private level(): number {
    let lv: number = 0;
    if (this.hp() < 0.7 || this.o2() < 0.7 || this.hunger < 0.3 || this.thirst < 0.3 ||
      this.rad > 0.01 || this.intox >= 1 || this.pressure < 0.95 || this.heartRate > 120) {
      lv = 1;
    }
    if (this.hp() < 0.4 || this.o2() < 0.4 || this.rad >= 0.1 || this.pressure < 0.6 ||
      this.bodyTemp < 35 || this.bodyTemp > 39 || this.intox >= 2) {
      lv = 2;
    }
    if (this.hp() < 0.2 || this.o2() < 0.2 || this.rad >= 0.5 || this.pressure < 0.2 ||
      this.bodyTemp < 33 || this.bodyTemp > 40.5 || this.intox >= 3) {
      lv = 3;
    }
    return lv;
  }

  private levelWord(): string {
    const lv: number = this.level();
    if (lv === 3) {
      return '危急';
    } else if (lv === 2) {
      return '危险';
    } else if (lv === 1) {
      return '注意';
    }
    return '安全';
  }

  private levelColor(): string {
    const lv: number = this.level();
    if (lv === 3) {
      return Pal.BAD;
    } else if (lv === 2) {
      return '#FF7A3D';
    } else if (lv === 1) {
      return Pal.WARN;
    }
    return Pal.OK;
  }

  private hpColor(): string {
    const r: number = this.hp();
    if (r < 0.3) {
      return Pal.BAD;
    } else if (r < 0.6) {
      return '#FF7A3D';
    } else if (r < 0.85) {
      return Pal.WARN;
    }
    return Pal.OK;
  }

  /** 负面状态清单（面板本地判定，空则显示「体征稳定」） */
  private issues(): string[] {
    const a: string[] = [];
    if (this.o2() < 0.5) {
      a.push('缺氧 ' + (this.o2() * 100).toFixed(0) + '%');
    }
    if (this.hp() < 0.6) {
      a.push('失血 ' + (this.hp() * 100).toFixed(0) + '%');
    }
    if (this.thirst < 0.3) {
      a.push('脱水');
    }
    if (this.hunger < 0.3) {
      a.push('饥饿');
    }
    if (this.bodyTemp < 35) {
      a.push('失温 ' + this.bodyTemp.toFixed(1) + '°C');
    } else if (this.bodyTemp > 38.5) {
      a.push('发热 ' + this.bodyTemp.toFixed(1) + '°C');
    }
    if (this.rad > 0.01) {
      a.push('辐射 ' + this.rad.toFixed(2));
    }
    if (this.pressure < 0.6) {
      a.push('失压 ' + this.pressure.toFixed(2) + 'atm');
    }
    if (this.intox >= 1) {
      a.push(this.intox === 1 ? '微醺' : (this.intox === 2 ? '醉酒' : '中毒'));
    }
    if (!this.breathable) {
      a.push('大气不可呼吸');
    }
    if (this.heartRate > 120) {
      a.push('心率过速');
    }
    if (this.crime >= 1) {
      a.push('犯罪 ' + this.crime + ' 级');
    }
    return a;
  }

  /** 顶部横幅：最要命的那条 */
  private headline(): string {
    const lv: number = this.level();
    if (lv === 0) {
      return '';
    }
    const list: string[] = this.issues();
    if (list.length === 0) {
      return this.levelWord();
    }
    return this.levelWord() + ' · ' + list[0];
  }

  private fmtUec(): string {
    const v: number = Math.round(this.uec);
    let s: string = v.toString();
    let out: string = '';
    let c: number = 0;
    for (let i = s.length - 1; i >= 0; i--) {
      out = s.charAt(i) + out;
      c++;
      if (c % 3 === 0 && i > 0) {
        out = ',' + out;
      }
    }
    return out + ' aUEC';
  }

  private countdown(): string {
    if (this.cEnd <= 0) {
      return '';
    }
    const left: number = this.cEnd - this.nowMs;
    if (left <= 0) {
      return '已超时';
    }
    const min: number = Math.floor(left / 60000);
    if (min >= 60) {
      return Math.floor(min / 60) + ' 小时 ' + (min % 60) + ' 分';
    }
    return min + ' 分';
  }

  // ---------- 绘制 ----------

  private onData(): void {
    const now: number = Date.now();
    if (now - this.lastDraw < 60) {
      return;
    }
    this.lastDraw = now;
    this.draw();
  }

  private ring(ctx: CanvasRenderingContext2D, cx: number, cy: number, r: number,
    v: number, color: string, w: number): void {
    const a0: number = -Math.PI / 2;
    ctx.beginPath();
    ctx.arc(cx, cy, r, a0, a0 + Math.PI * 2, false);
    ctx.strokeStyle = '#141C24';
    ctx.lineWidth = w;
    ctx.stroke();
    const len: number = Math.max(0, Math.min(1, v)) * Math.PI * 2;
    if (len > 0.001) {
      ctx.beginPath();
      ctx.arc(cx, cy, r, a0, a0 + len, false);
      ctx.strokeStyle = color;
      ctx.lineWidth = w;
      ctx.lineCap = 'butt';
      ctx.stroke();
    }
  }

  private draw(): void {
    const w: number = this.cw;
    const h: number = this.ch;
    if (w <= 10 || h <= 10) {
      return;
    }
    const ctx: CanvasRenderingContext2D = this.pctx;
    ctx.clearRect(0, 0, w, h);
    const cx: number = w / 2;
    const cy: number = h / 2;
    const R: number = Math.min(w, h) * 0.44;

    // 底盘：三圈刻度，SC 那种淡淡的仪表盘
    ctx.beginPath();
    ctx.arc(cx, cy, R * 1.06, 0, Math.PI * 2, false);
    ctx.strokeStyle = '#101820';
    ctx.lineWidth = 1;
    ctx.stroke();
    for (let i = 0; i < 72; i++) {
      const a: number = (Math.PI * 2 / 72) * i - Math.PI / 2;
      const long: boolean = i % 6 === 0;
      const r0: number = R * (long ? 1.02 : 1.045);
      const r1: number = R * 1.065;
      ctx.beginPath();
      ctx.moveTo(cx + Math.cos(a) * r0, cy + Math.sin(a) * r0);
      ctx.lineTo(cx + Math.cos(a) * r1, cy + Math.sin(a) * r1);
      ctx.strokeStyle = long ? '#1E3140' : '#141E26';
      ctx.lineWidth = long ? 1.4 : 1;
      ctx.stroke();
    }

    // 四层体征环：HP / O₂ / 饥饿 / 口渴
    this.ring(ctx, cx, cy, R, this.hp(), this.hpColor(), 9);
    this.ring(ctx, cx, cy, R * 0.86, this.o2(), Pal.SHIP, 7);
    this.ring(ctx, cx, cy, R * 0.72, this.c01(this.hunger), '#C79A4B', 5);
    this.ring(ctx, cx, cy, R * 0.59, this.c01(this.thirst), '#8B7BE8', 4);

    // 辐射：外圈红色短弧（越高越满）
    if (this.rad > 0.001) {
      const rv: number = Math.min(1, this.rad / 0.5);
      ctx.beginPath();
      ctx.arc(cx, cy, R * 1.12, -Math.PI / 2, -Math.PI / 2 + Math.PI * 2 * rv, false);
      ctx.strokeStyle = this.rad >= 0.5 ? Pal.BAD : Pal.WARN;
      ctx.lineWidth = 3;
      ctx.stroke();
    }

    // 危机时整盘泛红光（弱，只做氛围，真正的告警边框由 ArkUI 叠层做）
    if (this.level() >= 2) {
      const gr = ctx.createRadialGradient(cx, cy, R * 0.2, cx, cy, R * 1.1);
      gr.addColorStop(0, 'rgba(255,60,60,0)');
      gr.addColorStop(1, 'rgba(255,60,60,0.16)');
      ctx.fillStyle = gr;
      ctx.beginPath();
      ctx.arc(cx, cy, R * 1.1, 0, Math.PI * 2, false);
      ctx.fill();
    }
  }

  // ---------- 交互 ----------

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

  private emotePages(): number {
    return Math.ceil(this.emotes.length / 8);
  }

  private emoteAt(page: number, slot: number): number {
    return page * 8 + slot;
  }

  private sendEmote(idx: number): void {
    if (idx < 0 || idx >= this.emotes.length) {
      return;
    }
    const e: Emo = this.emotes[idx];
    this.onCmd(e.act, 0);
    this.flash = '已发送 · ' + e.cn;
    this.buzz(30);
  }

  private emoteRingPos(slot: number): number[] {
    // 8 格环：0 上, 1 右上, 2 右, 3 右下, 4 下, 5 左下, 6 左, 7 左上
    const pos: number[][] = [
      [1, 0], [2, 1], [2, 2], [2, 3], [1, 3], [0, 2], [0, 1], [0, 0]
    ];
    return pos[slot];
  }

  // ---------- UI ----------

  @Builder
  vitalBar(label: string, sub: string, v: number, color: string, txt: string) {
    Column({ space: 4 }) {
      Row() {
        Text(label).fontSize(11).fontColor(Pal.TEXT).letterSpacing(0.5)
        Text(' ' + sub).fontSize(8).fontColor(Pal.OFF)
        Blank()
        Text(txt).fontSize(17).fontColor(color)
      }
      .width('100%')
      .alignItems(VerticalAlign.Bottom)

      Stack({ alignContent: Alignment.Start }) {
        Row()
          .width('100%')
          .height(7)
          .backgroundColor('#151D25')
          .borderRadius(1)
        Row()
          .width((Math.max(0.004, Math.min(1, v)) * 100).toFixed(1) + '%')
          .height(7)
          .backgroundColor(color)
          .borderRadius(1)
      }
      .width('100%')
    }
    .width('100%')
    .padding({ left: 10, right: 10, top: 6, bottom: 6 })
    .backgroundColor('#0A1015')
    .border({ width: 1, color: '#16202A' })
  }

  @Builder
  envRow(label: string, value: string, unit: string, color: string) {
    Row() {
      Text(label).fontSize(9).fontColor(Pal.DIM)
      Blank()
      Text(value).fontSize(13).fontColor(color)
      Text('  ' + unit).fontSize(8).fontColor(Pal.OFF)
    }
    .width('100%')
    .padding({ top: 3, bottom: 3 })
  }

  @Builder
  emoteButton() {
    Row({ space: 8 }) {
      Text('EMOTE').fontSize(8).fontColor(Pal.NORMAL_DIM).letterSpacing(1)
      Text('表情').fontSize(15).fontColor(Pal.TEXT)
      Text('长按').fontSize(8).fontColor(Pal.NORMAL)
    }
    .padding({ left: 14, right: 14, top: 8, bottom: 8 })
    .backgroundColor('#141B23')
    .borderRadius(10)
    .border({ width: 1, color: Pal.NORMAL_DIM })
    // 自己计时：按下 400ms 开轮盘，抬手没到 400ms 就当单击挥手。
    // 用 onTouch 而不是 LongPressGesture，避免和系统点击手势抢同一串事件。
    .onTouch((e: TouchEvent) => {
      if (e.type === TouchType.Down) {
        hilog.info(0x0000, 'stantonlink', 'emote down');
        this.longFired = false;
        this.pressTimer = setTimeout(() => {
          hilog.info(0x0000, 'stantonlink', 'emote long fired');
          this.longFired = true;
          this.buzz(35);
          this.emoteOpenAt = Date.now();
          this.showEmote = true;
        }, 400);
      } else if (e.type === TouchType.Up || e.type === TouchType.Cancel) {
        hilog.info(0x0000, 'stantonlink', 'emote up fired=%{public}d', this.longFired ? 1 : 0);
        if (this.pressTimer >= 0) {
          clearTimeout(this.pressTimer);
          this.pressTimer = -1;
        }
        if (!this.longFired) {
          this.sendEmote(0);
        }
        this.longFired = false;
      }
    })
  }

  /** 环形 8 格坐标：正上方起顺时针 */
  private slotX(i: number): number {
    const rad: number = (-90 + i * 45) * Math.PI / 180;
    return 140 + 94 * Math.cos(rad) - 37;
  }

  private slotY(i: number): number {
    const rad: number = (-90 + i * 45) * Math.PI / 180;
    return 140 + 94 * Math.sin(rad) - 21;
  }

  private pageList(): number[] {
    const out: number[] = [];
    const n: number = this.emotePages();
    for (let i = 0; i < n; i++) {
      out.push(i);
    }
    return out;
  }

  @Builder
  emoteSlot(page: number, slot: number) {
    Column({ space: 1 }) {
      Text(this.emoteAt(page, slot) < this.emotes.length ?
        this.emotes[this.emoteAt(page, slot)].cn : '—')
        .fontSize(12)
        .fontColor(this.emoteAt(page, slot) < this.emotes.length ? Pal.TEXT : Pal.OFF)
      Text(this.emoteAt(page, slot) < this.emotes.length ?
        this.emotes[this.emoteAt(page, slot)].en : '')
        .fontSize(7)
        .fontColor(Pal.OFF)
    }
    .width(74)
    .height(42)
    .justifyContent(FlexAlign.Center)
    .backgroundColor('#0E151C')
    .borderRadius(8)
    .border({ width: 1, color: '#1B2833' })
    .position({ x: this.slotX(slot), y: this.slotY(slot) })
    .onClick(() => {
      if (this.emoteAt(page, slot) < this.emotes.length) {
        this.sendEmote(this.emoteAt(page, slot));
        this.showEmote = false;
      }
    })
  }

  @Builder
  emotePageView(page: number) {
    Stack({ alignContent: Alignment.TopStart }) {
      ForEach([0, 1, 2, 3, 4, 5, 6, 7], (slot: number) => {
        if (this.emoteAt(page, slot) < this.emotes.length) {
          this.emoteSlot(page, slot)
        }
      }, (slot: number) => 'es' + page.toString() + '_' + slot.toString())

      Column({ space: 2 }) {
        Text('表情 ' + (page + 1)).fontSize(10).fontColor(Pal.NORMAL)
        Text('/ ' + this.emotePages()).fontSize(8).fontColor(Pal.OFF)
      }
      .width(100)
      .height(44)
      .justifyContent(FlexAlign.Center)
      .position({ x: 95, y: 118 })
      .hitTestBehavior(HitTestMode.None)
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  emoteWheel() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('rgba(3,6,9,0.86)')
        .onClick(() => {
          hilog.info(0x0000, 'stantonlink', 'mask click gap=%{public}d', Date.now() - this.emoteOpenAt);
          if (Date.now() - this.emoteOpenAt > 350) {
            this.showEmote = false;
          }
        })

      Column({ space: 6 }) {
        Row() {
          Text('表情轮盘').fontSize(11).fontColor(Pal.NORMAL).letterSpacing(1)
          Text('  滑动翻页').fontSize(8).fontColor(Pal.OFF)
          Blank()
          Text((this.emotePage + 1) + ' / ' + this.emotePages())
            .fontSize(10)
            .fontColor(Pal.TEXT)
        }
        .width(300)

        Swiper(this.emoteCtl) {
          ForEach(this.pageList(), (p: number) => {
            this.emotePageView(p)
          }, (p: number) => 'ep' + p.toString())
        }
        .width(280)
        .height(280)
        .index(this.emotePage)
        .indicator(false)
        .loop(true)
        .duration(260)
        .curve(Curve.EaseOut)
        .cachedCount(1)
        .onChange((idx: number) => {
          if (idx !== this.emotePage) {
            this.emotePage = idx;
            this.buzz(10);
          }
        })

        Row({ space: 6 }) {
          ForEach(this.pageList(), (p: number) => {
            Column()
              .width(p === this.emotePage ? 16 : 6)
              .height(4)
              .backgroundColor(p === this.emotePage ? Pal.NORMAL : '#2A3946')
              .borderRadius(2)
              .onClick(() => {
                this.emotePage = p;
              })
          }, (p: number) => 'pg' + p.toString())
        }

        Text('左右滑动翻页 · 点空白关闭').fontSize(8).fontColor(Pal.OFF)
      }
      .padding({ left: 12, right: 12, top: 8, bottom: 8 })
      .backgroundColor('#070C11')
      .borderRadius(14)
      .border({ width: 1, color: '#1E2A36' })
    }
    .width('100%')
    .height('100%')
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor(Pal.BG)

      Column({ space: 6 }) {
        // ---- 顶部：地点 / 执法 / 大气 + 危机横幅 ----
        Row({ space: 10 }) {
          Text(this.system).fontSize(9).fontColor(Pal.DIM)
          Text('›').fontSize(9).fontColor(Pal.OFF)
          Text(this.place).fontSize(11).fontColor(Pal.TEXT).maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis }).constraintSize({ maxWidth: '36%' })
          Text(this.jurisdiction).fontSize(9)
            .fontColor(this.armistice ? Pal.OK : (this.jurisdiction === '无政府' ? Pal.WARN : Pal.SHIP))
          Text(this.armistice ? '停战区' : '非停战区').fontSize(9).fontColor(Pal.DIM)
          Text(this.breathable ? '大气可呼吸' : '大气不可呼吸')
            .fontSize(9).fontColor(this.breathable ? Pal.OK : Pal.BAD)

          Blank()

          if (this.level() >= 1) {
            Text('⚠ ' + this.headline())
              .fontSize(10)
              .fontColor(this.level() >= 2 ? Pal.BAD : Pal.WARN)
              .opacity(this.level() >= 2 ? (this.pulse ? 1 : 0.45) : 1)
          }
          Text(this.player).fontSize(9).fontColor(Pal.OFF)
        }
        .width('100%')
        .padding({ left: 10, right: 10, top: 5, bottom: 5 })
        .backgroundColor('#080D12')
        .border({ width: 1, color: '#141E26' })

        // ---- 主体三区 ----
        Row({ space: 8 }) {
          // 左：体征条
          Column({ space: 5 }) {
            Text('生命体征').fontSize(9).fontColor(Pal.DIM).letterSpacing(1)
              .width('100%').padding({ left: 2 })
            this.vitalBar('生命', 'HP', this.hp(), this.hpColor(),
              (this.hp() * 100).toFixed(0) + '%')
            this.vitalBar('血氧', 'O₂', this.o2(), Pal.SHIP,
              (this.o2() * 100).toFixed(0) + '%')
            this.vitalBar('饥饿', 'FOOD', this.c01(this.hunger), '#C79A4B',
              (this.c01(this.hunger) * 100).toFixed(0) + '%')
            this.vitalBar('口渴', 'WATER', this.c01(this.thirst), '#8B7BE8',
              (this.c01(this.thirst) * 100).toFixed(0) + '%')
            Row({ space: 8 }) {
              Column({ space: 1 }) {
                Text('体温').fontSize(9).fontColor(Pal.DIM)
                Text(this.bodyTemp.toFixed(1) + '°C').fontSize(15)
                  .fontColor(this.bodyTemp < 35 || this.bodyTemp > 38.5 ? Pal.BAD : Pal.TEXT)
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Start)
              .padding({ left: 8, top: 4, bottom: 4 })
              .backgroundColor('#0A1015')
              .border({ width: 1, color: '#16202A' })

              Column({ space: 1 }) {
                Text('心率').fontSize(9).fontColor(Pal.DIM)
                Text(this.heartRate.toFixed(0) + ' BPM').fontSize(15)
                  .fontColor(this.heartRate > 120 ? Pal.BAD : Pal.TEXT)
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Start)
              .padding({ left: 8, top: 4, bottom: 4 })
              .backgroundColor('#0A1015')
              .border({ width: 1, color: '#16202A' })
            }
            .width('100%')
          }
          .layoutWeight(28)
          .height('100%')
          .padding({ top: 2 })

          // 中：体征泡 + 负面状态
          Column({ space: 4 }) {
            Stack({ alignContent: Alignment.Center }) {
              Canvas(this.pctx)
                .width('100%')
                .height('100%')
                .onReady(() => {
                  this.draw();
                })

              Column({ space: 0 }) {
                Text((this.hp() * 100).toFixed(0)).fontSize(40)
                  .fontColor(this.hpColor())
                Text('HP').fontSize(8).fontColor(Pal.OFF).letterSpacing(2)
                Text(this.levelWord()).fontSize(12)
                  .fontColor(this.levelColor()).letterSpacing(2)
                  .margin({ top: 4 })
              }
            }
            .width('100%')
            .layoutWeight(1)
            .onAreaChange((oldV: Area, newV: Area) => {
              const w: number = Number(newV.width);
              const h: number = Number(newV.height);
              if (w > 10 && h > 10 && (Math.abs(w - this.cw) > 1 || Math.abs(h - this.ch) > 1)) {
                this.cw = w;
                this.ch = h;
                this.draw();
              }
            })

            // 负面状态
            Row({ space: 6 }) {
              Text('状态').fontSize(8).fontColor(Pal.OFF)
              ForEach(this.issues().length > 0 ? this.issues() : ['体征稳定'],
                (s: string) => {
                  Text(s)
                    .fontSize(9)
                    .fontColor(s === '体征稳定' ? Pal.OK : (this.level() >= 2 ? Pal.BAD : Pal.WARN))
                    .padding({ left: 6, right: 6, top: 3, bottom: 3 })
                    .backgroundColor(s === '体征稳定' ? 'rgba(61,220,151,0.10)' :
                      (this.level() >= 2 ? 'rgba(255,92,92,0.10)' : 'rgba(245,197,66,0.08)'))
                    .borderRadius(3)
                }, (s: string) => s)
            }
            .width('100%')
            .height(26)
            .justifyContent(FlexAlign.Center)
          }
          .layoutWeight(44)
          .height('100%')
          // 右：环境 / 合同 / 资产
          Column({ space: 5 }) {
            Text('环境生存').fontSize(9).fontColor(Pal.DIM).letterSpacing(1)
              .width('100%').padding({ left: 2 })
            Column() {
              this.envRow('外部温度', this.extTemp.toFixed(1), '°C',
                this.extTemp < -20 || this.extTemp > 50 ? Pal.WARN : Pal.TEXT)
              Divider().color('#141E26').strokeWidth(1)
              this.envRow('舱压/气压', this.pressure.toFixed(2), 'atm',
                this.pressure < 0.6 ? Pal.BAD : Pal.TEXT)
              Divider().color('#141E26').strokeWidth(1)
              this.envRow('辐射率', this.rad.toFixed(2), 'rad',
                this.rad >= 0.5 ? Pal.BAD : (this.rad > 0.01 ? Pal.WARN : Pal.OK))
              Divider().color('#141E26').strokeWidth(1)
              this.envRow('重力', this.gravity.toFixed(2), 'g', Pal.TEXT)
              Divider().color('#141E26').strokeWidth(1)
              this.envRow('中毒等级', this.intox.toString(),
                this.intox === 0 ? '清醒' : (this.intox === 1 ? '微醺' : (this.intox === 2 ? '醉酒' : '中毒')),
                this.intox >= 1 ? Pal.WARN : Pal.TEXT)
            }
            .width('100%')
            .padding({ left: 10, right: 10, top: 4, bottom: 4 })
            .backgroundColor('#0A1015')
            .border({ width: 1, color: '#16202A' })

            Text('当前合同').fontSize(9).fontColor(Pal.DIM).letterSpacing(1)
              .width('100%').padding({ left: 2, top: 2 })
            Column({ space: 3 }) {
              Text(this.cTitle.length > 0 ? this.cTitle : '无追踪合同')
                .fontSize(10)
                .fontColor(this.cTitle.length > 0 ? Pal.TEXT : Pal.OFF)
                .maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              if (this.cObj.length > 0) {
                Text(this.cObj).fontSize(9).fontColor(Pal.DIM).maxLines(2)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
              }
              if (this.cAll > 0) {
                Row() {
                  Text('进度 ' + this.cDone + '/' + this.cAll).fontSize(9).fontColor(Pal.SHIP)
                  Blank()
                  Text(this.countdown()).fontSize(9).fontColor(Pal.WARN)
                }
                .width('100%')
              }
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
            .padding({ left: 10, right: 10, top: 6, bottom: 6 })
            .backgroundColor('#0A1015')
            .border({ width: 1, color: '#16202A' })

            Text('体征异常').fontSize(9).fontColor(Pal.DIM).letterSpacing(1)
              .width('100%').padding({ left: 2, top: 2 })
            Column({ space: 4 }) {
              if (this.issues().length === 0) {
                Row({ space: 6 }) {
                  Text('OK').fontSize(9).fontColor(Pal.OK)
                  Text('无异常项').fontSize(10).fontColor(Pal.DIM)
                }
                .width('100%')
              } else {
                ForEach(this.issues(), (s: string, i: number) => {
                  Row({ space: 6 }) {
                    Text('▲').fontSize(8).fontColor(this.level() >= 2 ? Pal.BAD : Pal.WARN)
                    Text(s).fontSize(10)
                      .fontColor(this.level() >= 2 ? Pal.BAD : Pal.WARN)
                  }
                  .width('100%')
                }, (s: string, i: number) => 'is' + i.toString())
              }
            }
            .width('100%')
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)
            .padding({ left: 10, right: 10, top: 6, bottom: 6 })
            .backgroundColor('#0A1015')
            .border({ width: 1, color: '#16202A' })

            Row() {
              Text('资产').fontSize(9).fontColor(Pal.DIM)
              Blank()
              Text(this.fmtUec()).fontSize(11).fontColor(Pal.OK)
            }
            .width('100%')
            .padding({ left: 10, right: 10, top: 4, bottom: 4 })
            .backgroundColor('#0A1015')
            .border({ width: 1, color: '#16202A' })
          }
          .layoutWeight(28)
          .height('100%')
        }
        .width('100%')
        .layoutWeight(1)
        .alignItems(VerticalAlign.Top)

        // ---- 底条：提示 + 唯一操作（表情） ----
        Row() {
          Text('//').fontSize(8).fontColor(Pal.SHIP_DIM).margin({ right: 6 })
          Text(this.flash.length > 0 ? this.flash :
            (this.level() >= 2 ? this.headline() : '左：体征 · 中：生命体征环 · 右：环境与合同'))
            .fontSize(9)
            .fontColor(this.flash.length > 0 ? Pal.SHIP :
              (this.level() >= 2 ? Pal.BAD : Pal.DIM))
            .layoutWeight(1)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          this.emoteButton()
        }
        .width('100%')
        .height(42)
        .alignItems(VerticalAlign.Center)
      }
      .width('100%')
      .height('100%')
      .padding({ left: 8, right: 8, top: 4, bottom: 4 })

      // 红光告警：注意就开始弱脉冲，危险/危急更强；不挡操作
      if (this.level() >= 1) {
        Column()
          .width('100%')
          .height('100%')
          .border({
            width: this.level() >= 2 ? 4 : 2,
            color: this.level() >= 2 ? Pal.BAD : Pal.WARN
          })
          .opacity(this.level() >= 2 ? (this.pulse ? 0.85 : 0.3) : (this.pulse ? 0.4 : 0.12))
          .hitTestBehavior(HitTestMode.None)
      }

      if (this.showEmote) {
        this.emoteWheel()
      }
    }
    .width('100%')
    .height('100%')
  }
}
