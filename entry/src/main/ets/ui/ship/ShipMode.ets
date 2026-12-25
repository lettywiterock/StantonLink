import { Actions } from '../../core/model/Actions';
import { AnnCell, ActionTile } from '../components/Widgets';
import { Bar, KV, Readout } from '../components/Display';
import { Pal, annColor, fmt, levelColor } from '../theme/Theme';

/**
 * 飞船模式（驾驶行为）。
 *
 * 布局逻辑遵循真实 MFD 的读法：从上到下是「我在哪 → 我多快 → 我还有多少余量 → 有没有告警 → 我能点啥」。
 * 数字全部来自遥测，开关全部双向：点一下发命令，状态由下一帧遥测回填（不做本地乐观更新，
 * 因为起落架这种有 3 秒动画的机构，本地乐观会看到界面先跳后回，比不跳更糟）。
 */
@Component
export struct ShipMode {
  @StorageProp('ui.s.name') shipName: string = '—';
  @StorageProp('ui.s.speed') speed: number = 0;
  @StorageProp('ui.s.alt') alt: number = 0;
  @StorageProp('ui.s.radarAlt') radarAlt: number = 0;
  @StorageProp('ui.s.vspeed') vspeed: number = 0;
  @StorageProp('ui.s.heading') heading: number = 0;
  @StorageProp('ui.s.g') gMeter: number = 0;
  @StorageProp('ui.s.hFuel') hFuel: number = 0;
  @StorageProp('ui.s.qFuel') qFuel: number = 0;
  @StorageProp('ui.s.boost') boost: number = 0;
  @StorageProp('ui.s.boostCrit') boostCrit: boolean = false;
  @StorageProp('ui.s.shield') shield: number = 0;
  @StorageProp('ui.s.master') master: number = 0;
  @StorageProp('ui.s.gear') gear: number = 0;
  @StorageProp('ui.s.vtol') vtol: number = 0;
  @StorageProp('ui.s.landed') landed: number = 0;
  @StorageProp('ui.s.lights') lights: boolean = false;
  @StorageProp('ui.s.qt') qt: number = 0;
  @StorageProp('ui.s.qtSpool') qtSpool: number = 0;
  @StorageProp('ui.s.qtCalib') qtCalib: number = 0;
  @StorageProp('ui.s.qtDest') qtDest: string = '—';
  @StorageProp('ui.s.hp') hullHp: number = 0;

  @StorageProp('ui.a.pwr') aPwr: number = 0;
  @StorageProp('ui.a.wpn') aWpn: number = 0;
  @StorageProp('ui.a.thr') aThr: number = 0;
  @StorageProp('ui.a.shld') aShld: number = 0;
  @StorageProp('ui.a.cool') aCool: number = 0;
  @StorageProp('ui.a.qdrv') aQdrv: number = 0;
  @StorageProp('ui.a.radr') aRadr: number = 0;
  @StorageProp('ui.a.prox') aProx: number = 0;
  @StorageProp('ui.a.hit') aHit: number = 0;
  @StorageProp('ui.a.misl') aMisl: number = 0;

  onCmd: (action: string, arg: number) => void = () => {
  };

  /** PING 走这里：1.5 秒一次，连点直接丢掉，别把链路打爆 */
  private pingAt: number = 0;
  private onPing: (action: string, arg: number) => void = (action: string, arg: number) => {
    const now: number = Date.now();
    if (now - this.pingAt < 1500) {
      return;
    }
    this.pingAt = now;
    this.onCmd(action, arg);
  };

  private deployed(v: number): boolean {
    return v === 2 || v === 3;
  }

  private gearText(v: number): string {
    if (v === 1) {
      return '收起';
    } else if (v === 2) {
      return '动作中';
    } else if (v === 3) {
      return '放下';
    } else if (v === 4) {
      return '收起中';
    }
    return '未知';
  }

  private masterText(v: number): string {
    if (v === 1) {
      return 'NAV';
    } else if (v === 2) {
      return 'COMBAT';
    } else if (v === 3) {
      return 'STEALTH';
    }
    return '--';
  }

  /** 量子只做开关：对准/航行/冷却这些中间过程不在面板上展开 */
  private qtText(v: number): string {
    if (v === 3 || v === 4) {
      return '开启';
    }
    if (v === 1 || v === 2 || v === 5) {
      return '关闭';
    }
    return '--';
  }

  build() {
    Scroll() {
      Column({ space: 10 }) {
        // ---- 身份 + 主模式 ----
        Row() {
          Column() {
            Text(this.shipName).fontSize(15).fontColor(Pal.TEXT).fontWeight(FontWeight.Medium)
            Text(this.landed === 1 ? '已着陆' : '飞行中')
              .fontSize(10)
              .fontColor(this.landed === 1 ? Pal.DIM : Pal.OK)
              .margin({ top: 2 })
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          Column() {
            Text(this.masterText(this.master)).fontSize(14).fontColor(Pal.SHIP)
            Text('主模式').fontSize(9).fontColor(Pal.DIM)
          }
          .alignItems(HorizontalAlign.End)
        }
        .width('100%')
        .padding(12)
        .backgroundColor(Pal.CARD)
        .borderRadius(12)
        .border({ width: 1, color: Pal.LINE })

        // ---- 速度区 ----
        Row() {
          Column() {
            Text('速度').fontSize(10).fontColor(Pal.DIM)
            Row() {
              Text(fmt(this.speed, 1)).fontSize(38).fontColor(Pal.SHIP).fontWeight(FontWeight.Medium)
              Text('m/s').fontSize(10).fontColor(Pal.DIM).margin({ left: 4, bottom: 8 })
            }
            .alignItems(VerticalAlign.Bottom)
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          Column({ space: 6 }) {
            KV({ k: '高度', v: fmt(this.alt, 0) + ' m' })
            KV({ k: '雷达高', v: fmt(this.radarAlt, 0) + ' m' })
          }
          .layoutWeight(1)
        }
        .width('100%')
        .padding(12)
        .backgroundColor(Pal.CARD)
        .borderRadius(12)
        .border({ width: 1, color: Pal.LINE })

        Row({ space: 4 }) {
          Readout({ label: '垂速 m/s', value: fmt(this.vspeed, 1), color: this.vspeed < -30 ? Pal.BAD : Pal.TEXT })
          Readout({ label: '航向 °', value: fmt(this.heading, 0), color: Pal.TEXT })
          Readout({ label: 'G', value: fmt(this.gMeter, 2), color: this.gMeter > 6 ? Pal.WARN : Pal.TEXT })
        }
        .width('100%')
        .padding(12)
        .backgroundColor(Pal.CARD)
        .borderRadius(12)
        .border({ width: 1, color: Pal.LINE })

        // ---- 余量 ----
        Column({ space: 8 }) {
          Bar({
            label: '氢气燃料', value: this.hFuel, max: 100, digits: 1, unit: '%',
            color: levelColor(this.hFuel / 100)
          })
          Bar({
            label: '量子燃料', value: this.qFuel, max: 100, digits: 1, unit: '%',
            color: levelColor(this.qFuel / 100)
          })
          Bar({
            label: '护盾', value: this.shield, max: 1, digits: 2,
            color: this.shield < 0.3 ? Pal.BAD : Pal.SHIP
          })
          Bar({
            label: this.boostCrit ? '推进器余量（不足）' : '推进器余量',
            value: this.boost, max: 100, digits: 1, unit: '%',
            color: this.boostCrit ? Pal.BAD : Pal.OK
          })
          Bar({
            label: '船体完整度', value: this.hullHp, max: 1, digits: 2,
            color: this.hullHp < 0.4 ? Pal.BAD : Pal.OK
          })
        }
        .width('100%')
        .padding(12)
        .backgroundColor(Pal.CARD)
        .borderRadius(12)
        .border({ width: 1, color: Pal.LINE })

        // ---- 通报灯 ----
        Column({ space: 4 }) {
          Row({ space: 4 }) {
            AnnCell({ code: 'PWR', level: this.aPwr, color: annColor(this.aPwr) })
            AnnCell({ code: 'WPN', level: this.aWpn, color: annColor(this.aWpn) })
            AnnCell({ code: 'THR', level: this.aThr, color: annColor(this.aThr) })
            AnnCell({ code: 'SLD', level: this.aShld, color: annColor(this.aShld) })
            AnnCell({ code: 'COOL', level: this.aCool, color: annColor(this.aCool) })
          }
          .width('100%')
          Row({ space: 4 }) {
            AnnCell({ code: 'QDRV', level: this.aQdrv, color: annColor(this.aQdrv) })
            AnnCell({ code: 'RADR', level: this.aRadr, color: annColor(this.aRadr) })
            AnnCell({ code: 'PROX', level: this.aProx, color: annColor(this.aProx) })
            AnnCell({ code: 'HIT', level: this.aHit, color: annColor(this.aHit) })
            AnnCell({ code: 'MISL', level: this.aMisl, color: annColor(this.aMisl) })
          }
          .width('100%')
        }
        .width('100%')
        .padding(10)
        .backgroundColor(Pal.CARD)
        .borderRadius(12)
        .border({ width: 1, color: Pal.LINE })

        // ---- 双向控制 ----
        Column({ space: 8 }) {
          Row({ space: 8 }) {
            ActionTile({
              label: '起落架', sub: this.gearText(this.gear), active: this.deployed(this.gear),
              accent: Pal.SHIP, action: Actions.GEAR_TOGGLE, onTap: this.onCmd
            })
            ActionTile({
              label: 'VTOL', sub: this.deployed(this.vtol) ? '已展开' : '收起', active: this.deployed(this.vtol),
              accent: Pal.SHIP, action: Actions.VTOL_TOGGLE, onTap: this.onCmd
            })
            ActionTile({
              label: '灯光', sub: this.lights ? '开' : '关', active: this.lights,
              accent: Pal.WARN, action: Actions.LIGHTS_TOGGLE, onTap: this.onCmd
            })
          }
          .width('100%')

          Row({ space: 8 }) {
            ActionTile({
              label: 'NAV', sub: '巡航', active: this.master === 1,
              accent: Pal.SHIP, action: Actions.MASTER_NAV, onTap: this.onCmd
            })
            ActionTile({
              label: 'COMBAT', sub: '机动', active: this.master === 2,
              accent: Pal.SHIP, action: Actions.MASTER_SCM, onTap: this.onCmd
            })
            ActionTile({
              label: '循环', sub: 'NAV ⇄ COMBAT', active: false,
              accent: Pal.SHIP, action: Actions.MASTER_CYCLE, onTap: this.onCmd
            })
          }
          .width('100%')

          Row({ space: 8 }) {
            ActionTile({
              label: 'PING', sub: '声呐',
              active: false, accent: Pal.SHIP,
              action: Actions.PING, onTap: this.onPing
            })
            ActionTile({
              label: '目标', sub: this.qtDest, active: false,
              accent: Pal.SHIP, action: Actions.QT_CALIBRATE, onTap: this.onCmd
            })
          }
          .width('100%')
        }
        .width('100%')
        .padding(10)
        .backgroundColor(Pal.CARD)
        .borderRadius(12)
        .border({ width: 1, color: Pal.LINE })
      }
      .width('100%')
      .padding({ left: 10, right: 10, bottom: 16 })
    }
    .scrollBar(BarState.Off)
    .layoutWeight(1)
  }
}
