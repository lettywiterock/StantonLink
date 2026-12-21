import { Pal, fmt } from '../theme/Theme';

/** 带标签的横向进度条（燃料、护盾、生命体征通用） */
@Component
export struct Bar {
  @Prop label: string = '';
  @Prop value: number = 0;
  @Prop max: number = 1;
  @Prop color: string = Pal.SHIP;
  @Prop unit: string = '';
  @Prop digits: number = 0;

  build() {
    Column() {
      Row() {
        Text(this.label).fontSize(12).fontColor(Pal.DIM)
        Blank()
        Text(fmt(this.value, this.digits) + this.unit)
          .fontSize(12)
          .fontColor(Pal.TEXT)
      }
      .width('100%')

      Progress({ value: this.value, total: this.max < 0.0001 ? 1 : this.max, type: ProgressType.Linear })
        .color(this.color)
        .backgroundColor('#16202B')
        .style({ strokeWidth: 6 })
        .width('100%')
        .margin({ top: 5 })
    }
    .width('100%')
  }
}

/** 大号读数块（速度、高度这类驾驶时要一眼看清的数字） */
@Component
export struct Readout {
  @Prop label: string = '';
  @Prop value: string = '--';
  @Prop unit: string = '';
  @Prop color: string = Pal.SHIP;
  @Prop big: boolean = false;

  build() {
    Column() {
      Text(this.label).fontSize(10).fontColor(Pal.DIM)
      Row() {
        Text(this.value)
          .fontSize(this.big ? 34 : 20)
          .fontColor(this.color)
          .fontWeight(FontWeight.Medium)
        Text(this.unit).fontSize(10).fontColor(Pal.DIM).margin({ left: 3, bottom: this.big ? 6 : 2 })
      }
      .alignItems(VerticalAlign.Bottom)
    }
    .alignItems(HorizontalAlign.Start)
    .layoutWeight(1)
  }
}

/** 键值小条（用于密集信息区） */
@Component
export struct KV {
  @Prop k: string = '';
  @Prop v: string = '—';
  @Prop accent: string = Pal.TEXT;

  build() {
    Row() {
      Text(this.k).fontSize(11).fontColor(Pal.DIM)
      Blank()
      Text(this.v).fontSize(11).fontColor(this.accent)
    }
    .width('100%')
    .padding({ top: 5, bottom: 5 })
  }
}
