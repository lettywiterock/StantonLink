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
  static readonly DEF_HOST: string = '192.168.1.100';
  static readonly DEF_PORT: number = 8765;
  static readonly DEF_HZ: number = 15;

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

  static kind(): string {
    const v: string | undefined = AppStorage.get<string>(CfgKey.KIND);
    return v === undefined || v.length === 0 ? 'wifi' : v;
  }

  static setKind(v: string): void {
    AppStorage.setOrCreate<string>(CfgKey.KIND, v);
  }

  static host(): string {
    const v: string | undefined = AppStorage.get<string>(CfgKey.HOST);
    return v === undefined || v.length === 0 ? Settings.DEF_HOST : v;
  }

  static setHost(v: string): void {
    AppStorage.setOrCreate<string>(CfgKey.HOST, v);
  }

  static port(): number {
    const v: number | undefined = AppStorage.get<number>(CfgKey.PORT);
    if (v === undefined || v <= 0) {
      return Settings.DEF_PORT;
    }
    return v;
  }

  static setPort(v: number): void {
    AppStorage.setOrCreate<number>(CfgKey.PORT, v);
  }

  static hz(): number {
    const v: number | undefined = AppStorage.get<number>(CfgKey.HZ);
    if (v === undefined || v <= 0) {
      return Settings.DEF_HZ;
    }
    return v;
  }

  static setHz(v: number): void {
    AppStorage.setOrCreate<number>(CfgKey.HZ, v);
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
