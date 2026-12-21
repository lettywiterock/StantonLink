/** 配置键（AppStorage / PersistentStorage 共用） */
export class CfgKey {
  static readonly KIND: string = 'cfg.kind';        // wifi / usb / ble
  static readonly HOST: string = 'cfg.host';        // PC 局域网 IP
  static readonly PORT: string = 'cfg.port';        // 中继端口
  static readonly HZ: string = 'cfg.hz';            // 请求下发的目标频率
  static readonly BLE: string = 'cfg.ble';          // MAC|service|rx|tx
  static readonly RPORT: string = 'cfg.rport';      // USB 是否走 hdc rport
  static readonly PANEL: string = 'cfg.panel';      // 面板状态：auto / 0 巡航 / 1 战斗 / 2 采矿 / 3 打捞
  static readonly VIBRATE: string = 'cfg.vibrate';  // 扫描回执震动，默认开
  static readonly MODE: string = 'cfg.mode';        // 面板形态：auto 跟随中继 / 1 步行 / 2 飞行
  static readonly PRIVACY: string = 'cfg.privacyOk'; // 隐私政策是否已同意（首次启动弹窗）
}

/**
 * 连接配置。
 *
 * 存在 PersistentStorage 里，App 重启后仍在，避免每次手输 IP。
 * 注意 persistProp 要在 UI 起来前调用一次（EntryAbility.onCreate 里调 Settings.init()）。
 */
export class Settings {
  /**
   * 默认地址故意留空，不写任何具体 IP。
   * 以前这里填过一个示例地址（192.168.1.100），结果每个新用户首启都会拿着这个
   * 「看起来像真的」的地址死命重连，界面只显示「连接中」，根本没法自查。
   * 现在空串 = 未配置：先把状态如实告诉用户，再靠自动发现或手填解决。
   */
  static readonly DEF_HOST: string = '';
  static readonly DEF_PORT: number = 28765;
  static readonly DEF_HZ: number = 15;

  /**
   * 请求频率上限。跟中继 config.json 的 maxHz 对齐：
   * 中继自己也会 Math.min(want, MAX_HZ)，客户端再高也只是白发请求，
   * 一个手滑把 15 写成 150 的输入框能直接把家里 WiFi 打满。
   */
  static readonly MAX_HZ: number = 20;

  /** 老版本用过的端口，只用于识别并迁移，不再参与连接 */
  static readonly LEGACY_PORT: number = 8765;

  static init(): void {
    PersistentStorage.persistProp(CfgKey.KIND, 'wifi');
    PersistentStorage.persistProp(CfgKey.HOST, Settings.DEF_HOST);
    PersistentStorage.persistProp(CfgKey.PORT, Settings.DEF_PORT);
    PersistentStorage.persistProp(CfgKey.HZ, Settings.DEF_HZ);
    PersistentStorage.persistProp(CfgKey.BLE, '');
    PersistentStorage.persistProp(CfgKey.RPORT, false);
    PersistentStorage.persistProp(CfgKey.PANEL, 'auto');
    PersistentStorage.persistProp(CfgKey.VIBRATE, true);
    PersistentStorage.persistProp(CfgKey.MODE, 'auto');
    PersistentStorage.persistProp(CfgKey.PRIVACY, false);
  }

  /** 面板作业状态：auto 由遥测判定，其余是用户钉死的状态 */
  static panelPick(): string {
    const v: string | undefined = AppStorage.get<string>(CfgKey.PANEL);
    return v === undefined || v.length === 0 ? 'auto' : v;
  }

  static setPanelPick(v: string): void {
    AppStorage.setOrCreate<string>(CfgKey.PANEL, v);
  }

  /**
   * 面板形态：auto 跟随中继 / '1' 步行 / '2' 飞行。
   * 只留这两种，别处不再多一套"巡航/战斗/作业"，那是按钮池不是形态。
   */
  static modePick(): string {
    const v: string | undefined = AppStorage.get<string>(CfgKey.MODE);
    return v === undefined || v.length === 0 ? 'auto' : v;
  }

  static setModePick(v: string): void {
    AppStorage.setOrCreate<string>(CfgKey.MODE, v);
  }

  /** 扫描回执要不要震一下（默认开，关掉后写进 PersistentStorage） */
  static vibrate(): boolean {
    const v: boolean | undefined = AppStorage.get<boolean>(CfgKey.VIBRATE);
    return v === undefined ? true : v;
  }

  static setVibrate(v: boolean): void {
    AppStorage.setOrCreate<boolean>(CfgKey.VIBRATE, v);
  }

  /**
   * 通道：第一版只有 WiFi。
   * USB 直连和蓝牙的传输代码还在仓库里，但界面上不暴露 —— 存过 usb / ble 的
   * 老配置一律当 wifi 处理，否则用户会卡在一个根本没实装的通道上。
   */
  static kind(): string {
    return 'wifi';
  }

  static setKind(v: string): void {
    AppStorage.setOrCreate<string>(CfgKey.KIND, v);
  }

  static host(): string {
    const v: string | undefined = AppStorage.get<string>(CfgKey.HOST);
    return v === undefined ? Settings.DEF_HOST : v.trim();
  }

  /**
   * 是否已经知道中继在哪。
   * 空串，或者历史版本遗留的示例地址（192.168.1.100）都算未配置 ——
   * 老用户升级上来时存的就是那个示例值，不能当有效地址用。
   */
  static hostReady(): boolean {
    const h: string = Settings.host();
    if (h.length === 0) {
      return false;
    }
    return h !== Settings.LEGACY_PLACEHOLDER_HOST;
  }

  /** 老版本写进持久化的示例地址，仅用于识别并丢弃，不再参与连接 */
  static readonly LEGACY_PLACEHOLDER_HOST: string = '192.168.1.100';

  static setHost(v: string): void {
    AppStorage.setOrCreate<string>(CfgKey.HOST, v);
  }

  static port(): number {
    const v: number | undefined = AppStorage.get<number>(CfgKey.PORT);
    if (v === undefined || v <= 0) {
      return Settings.DEF_PORT;
    }
    // 老版本把 8765 写进了持久化，扫这个端口永远发现不到中继，一律迁到固定端口
    if (v === Settings.LEGACY_PORT) {
      AppStorage.setOrCreate<number>(CfgKey.PORT, Settings.DEF_PORT);
      return Settings.DEF_PORT;
    }
    return v;
  }

  static setPort(v: number): void {
    AppStorage.setOrCreate<number>(CfgKey.PORT, v);
  }

  /** 读出来的值一律过一遍上限，老版本存进去的超额值也不会真的发出去 */
  static hz(): number {
    const v: number | undefined = AppStorage.get<number>(CfgKey.HZ);
    if (v === undefined || v <= 0) {
      return Settings.DEF_HZ;
    }
    return v > Settings.MAX_HZ ? Settings.MAX_HZ : v;
  }

  /** 写入前夹紧到 [1, MAX_HZ] */
  static setHz(v: number): void {
    if (isNaN(v) || v <= 0) {
      AppStorage.setOrCreate<number>(CfgKey.HZ, Settings.DEF_HZ);
      return;
    }
    AppStorage.setOrCreate<number>(CfgKey.HZ, v > Settings.MAX_HZ ? Settings.MAX_HZ : v);
  }

  static bleTarget(): string {
    const v: string | undefined = AppStorage.get<string>(CfgKey.BLE);
    return v === undefined ? '' : v;
  }

  static setBleTarget(v: string): void {
    AppStorage.setOrCreate<string>(CfgKey.BLE, v);
  }

  static useRport(): boolean {
    const v: boolean | undefined = AppStorage.get<boolean>(CfgKey.RPORT);
    return v === undefined ? false : v;
  }

  static setUseRport(v: boolean): void {
    AppStorage.setOrCreate<boolean>(CfgKey.RPORT, v);
  }

  /** WiFi 下的目标地址 */
  static wifiUrl(): string {
    return 'ws://' + Settings.host() + ':' + Settings.port() + '/link';
  }

  /** USB 下的目标地址 */
  static usbUrl(): string {
    if (Settings.useRport()) {
      return 'ws://127.0.0.1:' + Settings.port() + '/link';
    }
    return 'ws://192.168.42.129:' + Settings.port() + '/link';
  }

  /** 隐私政策是否已同意（首次启动弹窗，同意后不再打扰） */
  static privacyOk(): boolean {
    const v: boolean | undefined = AppStorage.get<boolean>(CfgKey.PRIVACY);
    return v === undefined ? false : v;
  }

  static setPrivacyOk(v: boolean): void {
    AppStorage.setOrCreate<boolean>(CfgKey.PRIVACY, v);
  }

  /** 当前通道对应的连接目标 */
  static target(): string {
    const k: string = Settings.kind();
    if (k === 'ble') {
      return Settings.bleTarget();
    } else if (k === 'usb') {
      return Settings.usbUrl();
    }
    return Settings.wifiUrl();
  }
}
