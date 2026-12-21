import { Pal } from '../theme/Theme';

/** 可点击的动作方块（起落架、VTOL、灯光、主模式切换等） */
@Component
export struct ActionTile {
  @Prop label: string = '';
  @Prop sub: string = '';
  @Prop active: boolean = false;
  @Prop accent: string = Pal.SHIP;
  action: string = '';
  arg: number = 0;
  onTap: (action: string, arg: number) => void = () => {
  };

  build() {
    Column() {
      Text(this.label)
        .fontSize(13)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.active ? '#04121A' : Pal.TEXT)
      if (this.sub.length > 0) {
        Text(this.sub)
          .fontSize(10)
          .fontColor(this.active ? '#04121A' : Pal.DIM)
          .margin({ top: 2 })
      }
    }
    .justifyContent(FlexAlign.Center)
    .height(52)
    .layoutWeight(1)
    .backgroundColor(this.active ? this.accent : Pal.CARD2)
    .borderRadius(10)
    .border({ width: 1, color: this.active ? this.accent : Pal.LINE })
    .onClick(() => {
      // 空动作表示这块只做展示（例如目标名），别把空字符串发给游戏
      if (this.action.length === 0) {
        return;
      }
      this.onTap(this.action, this.arg);
    })
  }
}

/** 通报灯格：两字符代号 + 状态色 */
@Component
export struct AnnCell {
  @Prop code: string = '';
  @Prop level: number = 0;
  @Prop color: string = Pal.OFF;

  build() {
    Column() {
      Text(this.code).fontSize(11).fontColor(this.level === 0 ? Pal.DIM : this.color)
    }
    .justifyContent(FlexAlign.Center)
    .height(30)
    .layoutWeight(1)
    .backgroundColor(this.level === 0 ? Pal.CARD : '#101B22')
    .borderRadius(6)
    .border({ width: 1, color: this.level === 0 ? Pal.LINE : this.color })
  }
}

/** 通用卡片容器 */
@Component
export struct Card {
  @Prop title: string = '';
  @Prop accent: string = Pal.SHIP;
  @BuilderParam content: () => void;

  build() {
    Column() {
      Row() {
        Row().width(3).height(12).backgroundColor(this.accent).borderRadius(2)
        Text(this.title).fontSize(11).fontColor(Pal.DIM).margin({ left: 6 })
        Blank()
      }
      .width('100%')
      .margin({ bottom: 8 })

      this.content()
    }
    .width('100%')
    .padding(12)
    .backgroundColor(Pal.CARD)
    .borderRadius(12)
    .border({ width: 1, color: Pal.LINE })
  }
}
