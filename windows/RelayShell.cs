using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Text;
using System.Text.RegularExpressions;
using System.Windows.Forms;
using Microsoft.Win32;

// StantonLink Relay —— Windows 外壳
// 职责：拉起/守护 node 中继，显示状态与手机端应填地址，处理防火墙与开机自启。
// 不承载任何遥测逻辑，逻辑全在 relaypayload\relay.js 里，便于单独升级。

static class Program
{
    [STAThread]
    static void Main(string[] args)
    {
        Application.EnableVisualStyles();
        Application.SetCompatibleTextRenderingDefault(false);
        bool tray = false;
        bool qr = false;
        foreach (string a in args)
        {
            if (a == "--tray") tray = true;
            if (a == "--qr") qr = true;
        }
        MainForm f = new MainForm(tray, qr);
        Application.Run(f);
    }
}

class MainForm : Form
{
    /**
     * 中继监听端口，固定 5 位数。
     * 4 位端口太容易被别的服务先占掉（我们踩过一次 8765 被残留进程占住的坑），
     * 这个值对用户不可见也不需要改：手机端靠 UDP 自动发现拿到实际端口。
     * 注意要和 relay.js / App 的默认端口保持一致。
     */
    private const int FixedPort = 28765;

    private readonly string baseDir;
    private readonly string payloadDir;
    private readonly string iniPath;

    // 载荷没找到时：payloadMissing=true，payloadProbe 记录逐个尝试过的路径，供日志与弹窗展示
    private readonly bool payloadMissing;
    private readonly string payloadProbe;

    private Label lblStatus;
    private Panel dot;
    private ComboBox cbMode;
    private NumericUpDown numPort;
    private TextBox txtLog;
    private TextBox txtUrl;
    private ComboBox cbIp;
    private Label lIp;
    // 网卡下拉的项与这份列表一一对应，SelectedIndex 直接索引取 IP
    private List<IpChoice> ipChoices = new List<IpChoice>();
    // 重建下拉期间 SelectedIndexChanged 会被触发，别当成用户在选
    private bool fillingIps;
    // 上一次探测到的地址集合签名，变了（换 WiFi / 插拔网线 / VPN 起来）就重建下拉
    private string lastIpSig = "";
    private TextBox txtPass;
    private Button btnSavePass;
    private Button btnStart;
    private Button btnStop;
    private Button btnCopy;
    private Button btnFirewall;
    private Button btnOpenWeb;
    private Button btnFolder;
    private CheckBox chkAutoStart;
    private CheckBox chkBootRelay;
    private NotifyIcon trayIcon;
    private Timer healthTimer;

    private Process proc;
    private bool running;
    // exiting=true 才会真正关闭窗口；否则点 X 只收进托盘
    private bool exiting;
    private bool trayHintShown;
    // 启动即弹二维码（--qr）
    private readonly bool showQrOnStart;

    public MainForm(bool startHidden, bool showQr = false)
    {
        baseDir = AppDomain.CurrentDomain.BaseDirectory;
        showQrOnStart = showQr;
        string probe;
        string found = ResolvePayloadDir(out probe);
        payloadMissing = (found == null);
        payloadProbe = probe;
        payloadDir = payloadMissing ? Path.Combine(baseDir, "relaypayload") : found;
        iniPath = Path.Combine(baseDir, "shell.ini");

        Text = "StantonLink Relay";
        // 窗口/任务栏/托盘统一用 exe 内嵌图标（build-shell.ps1 通过 /win32icon 打进 exe）
        try
        {
            this.Icon = System.Drawing.Icon.ExtractAssociatedIcon(Application.ExecutablePath);
        }
        catch
        {
        }
        ClientSize = new Size(660, 452);
        MinimumSize = new Size(660, 452);
        // 固定贴在屏幕左上，避免居中后被别的窗口整块遮住（用户找不到程序是这个原因）
        StartPosition = FormStartPosition.Manual;
        try
        {
            Rectangle wa = Screen.PrimaryScreen.WorkingArea;
            Location = new Point(wa.Left + 48, wa.Top + 48);
        }
        catch
        {
            Location = new Point(48, 48);
        }
        BackColor = Color.FromArgb(5, 7, 10);
        ForeColor = Color.FromArgb(215, 227, 238);
        Font = new Font("Microsoft YaHei UI", 9f);
        FormBorderStyle = FormBorderStyle.FixedSingle;
        MaximizeBox = false;

        BuildUi();
        LoadIni();
        BuildTray();
        RemoveLegacyAutoStart();

        healthTimer = new Timer();
        healthTimer.Interval = 2000;
        healthTimer.Tick += (s, e) => RefreshHealth();
        healthTimer.Start();

        if (startHidden)
        {
            WindowState = FormWindowState.Minimized;
            ShowInTaskbar = false;
        }
        if (chkBootRelay.Checked)
        {
            // 开机自动启动走静默路径：找不到载荷时只写日志，不弹模态框（此时窗口还没画出来，弹框会让人以为程序坏了）
            StartRelay(false);
        }
    }

    // ---------------------------------------------------------------- UI

    private void BuildUi()
    {
        Label title = new Label();
        title.Text = "STANTON LINK  RELAY";
        title.Font = new Font("Microsoft YaHei UI", 13f, FontStyle.Bold);
        title.ForeColor = Color.FromArgb(57, 211, 255);
        title.AutoSize = true;
        title.Location = new Point(16, 14);
        Controls.Add(title);

        Label sub = new Label();
        sub.Text = "星际公民遥测中继 · 把本机 gRPC 遥测发布到局域网，供手机座舱面板连接";
        sub.ForeColor = Color.FromArgb(107, 124, 143);
        sub.AutoSize = true;
        sub.Location = new Point(18, 44);
        Controls.Add(sub);

        dot = new Panel();
        dot.Size = new Size(10, 10);
        dot.Location = new Point(18, 74);
        dot.BackColor = Color.FromArgb(38, 49, 60);
        Controls.Add(dot);

        lblStatus = new Label();
        lblStatus.Text = "已停止";
        lblStatus.ForeColor = Color.FromArgb(107, 124, 143);
        lblStatus.AutoSize = true;
        lblStatus.Location = new Point(36, 70);
        Controls.Add(lblStatus);

        Label lm = new Label();
        lm.Text = "数据源";
        lm.ForeColor = Color.FromArgb(107, 124, 143);
        lm.AutoSize = true;
        lm.Location = new Point(18, 104);
        Controls.Add(lm);

        cbMode = new ComboBox();
        cbMode.DropDownStyle = ComboBoxStyle.DropDownList;
        cbMode.Items.Add("MOCK 模拟数据（无游戏也能测）");
        cbMode.Items.Add("LIVE 连接游戏（需填遥测口令）");
        cbMode.Location = new Point(90, 100);
        cbMode.Width = 300;
        cbMode.BackColor = Color.FromArgb(20, 27, 35);
        cbMode.ForeColor = Color.FromArgb(215, 227, 238);
        cbMode.FlatStyle = FlatStyle.Flat;
        Controls.Add(cbMode);

        // 端口固定为 5 位数（28765）：4 位端口容易被别的服务占，用户也不需要看见或改它
        numPort = new NumericUpDown();
        numPort.Minimum = 1024;
        numPort.Maximum = 65535;
        numPort.Value = FixedPort;
        numPort.Visible = false;
        numPort.Width = 1;
        numPort.Height = 1;

        // 注意：这里不要再传 --proto。以前外壳硬写了一个 "proto\telemetry.proto"，
        // 启动时把它当参数塞给 relay.js，直接盖掉了 config.json 里正确的
        // proto/sc/game/telemetry/v1/api.proto，LIVE 每次都报"找不到 proto"。
        // proto 路径只认 config.json 一处，别的地方不许再复述。

        // 遥测口令：LIVE 模式必须和游戏里 server.game.telemetry 显示的那串一致，
        // 每次开游戏都可能变。让用户开记事本改 config.json 太容易改坏（BOM/引号），
        // 所以这里直接给一个输入框，保存时写回 relaypayload\config.json 并重启中继。
        Label lpass = new Label();
        lpass.Text = "遥测口令";
        lpass.ForeColor = Color.FromArgb(107, 124, 143);
        lpass.AutoSize = true;
        lpass.Location = new Point(18, 142);
        Controls.Add(lpass);

        txtPass = new TextBox();
        txtPass.Location = new Point(90, 138);
        txtPass.Width = 380;
        txtPass.BackColor = Color.FromArgb(20, 27, 35);
        txtPass.ForeColor = Color.FromArgb(61, 220, 151);
        txtPass.BorderStyle = BorderStyle.FixedSingle;
        txtPass.Font = new Font("Consolas", 9f);
        Controls.Add(txtPass);

        btnSavePass = MkButton("保存并重启", 480, 136, 140, Color.FromArgb(20, 27, 35), Color.FromArgb(57, 211, 255), (s, e) => SavePassAndRestart());
        Controls.Add(btnSavePass);

        btnStart = MkButton("启动中继", 18, 178, 110, Color.FromArgb(57, 211, 255), Color.FromArgb(4, 18, 26), (s, e) => StartRelay(true));
        Controls.Add(btnStart);

        btnStop = MkButton("停止", 136, 178, 90, Color.FromArgb(20, 27, 35), Color.FromArgb(215, 227, 238), (s, e) => StopRelay());
        Controls.Add(btnStop);

        btnFirewall = MkButton("放行防火墙", 234, 178, 124, Color.FromArgb(20, 27, 35), Color.FromArgb(215, 227, 238), (s, e) => AllowFirewall());
        Controls.Add(btnFirewall);

        // 扫码弹窗：手机扫一下就进面板，不用手抄 IP。
        // 顺带也是一步预检——这台机器上局域网地址打得开，说明中继 / 端口 / 防火墙都对。
        btnOpenWeb = MkButton("扫码打开", 366, 178, 110, Color.FromArgb(20, 27, 35), Color.FromArgb(57, 211, 255), (s, e) => ShowQr());
        Controls.Add(btnOpenWeb);

        chkBootRelay = new CheckBox();
        chkBootRelay.Text = "打开程序就自动开中继";
        chkBootRelay.ForeColor = Color.FromArgb(107, 124, 143);
        chkBootRelay.AutoSize = true;
        chkBootRelay.Checked = true;
        chkBootRelay.Location = new Point(410, 106);
        Controls.Add(chkBootRelay);

        // 局域网地址条。手机要在浏览器里手输这一行，藏起来等于让人猜 IP，
        // 所以直接亮出来、可选中、可一键复制。换网卡/换 WiFi 后地址会变，
        // 下面那个下拉列出本机所有能连的网卡，默认选私有网段分最高的。
        Label laddr = new Label();
        laddr.Text = "局域网地址";
        laddr.ForeColor = Color.FromArgb(107, 124, 143);
        laddr.AutoSize = true;
        laddr.Location = new Point(18, 220);
        Controls.Add(laddr);

        txtUrl = new TextBox();
        txtUrl.Location = new Point(90, 216);
        txtUrl.Width = 420;
        txtUrl.ReadOnly = true;
        txtUrl.BackColor = Color.FromArgb(8, 11, 15);
        txtUrl.ForeColor = Color.FromArgb(57, 211, 255);
        txtUrl.BorderStyle = BorderStyle.FixedSingle;
        txtUrl.Font = new Font("Consolas", 10f);
        txtUrl.Text = "http://" + PrimaryIp() + ":" + FixedPort + "/";
        Controls.Add(txtUrl);

        btnCopy = MkButton("复制", 518, 215, 58, Color.FromArgb(20, 27, 35), Color.FromArgb(215, 227, 238), (s, e) => CopyUrl());
        Controls.Add(btnCopy);

        lIp = new Label();
        lIp.Text = "网卡";
        lIp.ForeColor = Color.FromArgb(107, 124, 143);
        lIp.AutoSize = true;
        lIp.Location = new Point(18, 254);
        Controls.Add(lIp);

        cbIp = new ComboBox();
        cbIp.DropDownStyle = ComboBoxStyle.DropDownList;
        cbIp.Location = new Point(90, 250);
        cbIp.Width = 490;
        cbIp.BackColor = Color.FromArgb(20, 27, 35);
        cbIp.ForeColor = Color.FromArgb(215, 227, 238);
        cbIp.FlatStyle = FlatStyle.Flat;
        cbIp.SelectedIndexChanged += (s, e) =>
        {
            if (fillingIps) return;
            UpdateUrlText();
        };
        Controls.Add(cbIp);

        // 不要开机自启、不要桌面快捷方式：便携程序保持"双击即用"，别做多余动作
        chkAutoStart = new CheckBox();
        chkAutoStart.Visible = false;

        Label llog = new Label();
        llog.Text = "日志";
        llog.ForeColor = Color.FromArgb(107, 124, 143);
        llog.AutoSize = true;
        llog.Location = new Point(18, 288);
        Controls.Add(llog);

        txtLog = new TextBox();
        txtLog.Multiline = true;
        txtLog.ReadOnly = true;
        txtLog.ScrollBars = ScrollBars.Vertical;
        txtLog.Location = new Point(18, 312);
        txtLog.Size = new Size(614, 116);
        txtLog.BackColor = Color.FromArgb(8, 11, 15);
        txtLog.ForeColor = Color.FromArgb(154, 173, 191);
        txtLog.BorderStyle = BorderStyle.FixedSingle;
        txtLog.Font = new Font("Consolas", 9f);
        txtLog.WordWrap = true;
        Controls.Add(txtLog);

        numPort.ValueChanged += (s, e) => UpdateUrlText();
        FormClosing += OnClosing;

        // 开局就把地址探测一遍：用户开壳第一件事就是找这行地址
        RefreshIps();

        // --qr：启动直接弹二维码（方便截图、打印贴在机箱上、或做快捷方式）
        if (showQrOnStart)
        {
            Load += (s, e) => ShowQr();
        }
    }

    private Button MkButton(string text, int x, int y, int w, Color back, Color fore, EventHandler onClick)
    {
        Button b = new Button();
        b.Text = text;
        b.Location = new Point(x, y);
        b.Size = new Size(w, 30);
        b.FlatStyle = FlatStyle.Flat;
        b.FlatAppearance.BorderColor = Color.FromArgb(30, 42, 54);
        b.BackColor = back;
        b.ForeColor = fore;
        b.Click += onClick;
        return b;
    }

    private void BuildTray()
    {
        trayIcon = new NotifyIcon();
        try
        {
            trayIcon.Icon = System.Drawing.Icon.ExtractAssociatedIcon(Application.ExecutablePath);
        }
        catch
        {
            trayIcon.Icon = SystemIcons.Application;
        }
        trayIcon.Text = "StantonLink Relay";
        trayIcon.Visible = true;

        ContextMenuStrip menu = new ContextMenuStrip();
        menu.Items.Add("打开面板", null, (s, e) => Restore());
        menu.Items.Add("显示二维码", null, (s, e) =>
        {
            Restore();
            ShowQr();
        });
        menu.Items.Add("启动中继", null, (s, e) => StartRelay(true));
        menu.Items.Add("停止中继", null, (s, e) => StopRelay());
        menu.Items.Add(new ToolStripSeparator());
        menu.Items.Add("退出", null, (s, e) =>
        {
            exiting = true;
            trayIcon.Visible = false;
            Application.Exit();
        });
        trayIcon.ContextMenuStrip = menu;
        trayIcon.DoubleClick += (s, e) => Restore();
        UpdateTrayText("已停止");
    }

    private void Restore()
    {
        ShowInTaskbar = true;
        WindowState = FormWindowState.Normal;
        Show();
        Activate();
    }

    /** 点 X 之后的状态：窗口收起来，但托盘图标留着，随时能右键退出 */
    private void HideToTray()
    {
        Hide();
        ShowInTaskbar = false;
        if (trayHintShown)
        {
            return;
        }
        trayHintShown = true;
        try
        {
            trayIcon.ShowBalloonTip(5000, "StantonLink Relay",
                "程序已收进托盘，中继仍在运行。" + Environment.NewLine +
                "右键托盘图标可以「打开面板 / 停止中继 / 退出」。",
                ToolTipIcon.Info);
        }
        catch
        {
        }
    }

    /** 托盘悬停文字跟随状态，避免用户在一堆图标里找不到它 */
    private void UpdateTrayText(string status)
    {
        if (trayIcon == null)
        {
            return;
        }
        string t = "StantonLink Relay · " + status;
        if (t.Length > 60)
        {
            t = t.Substring(0, 60);
        }
        trayIcon.Text = t;
    }

    // ---------------------------------------------------------------- 中继进程

    private void AppendLog(string line)
    {
        if (txtLog.IsDisposed) return;
        if (txtLog.InvokeRequired)
        {
            txtLog.BeginInvoke(new Action<string>(AppendLog), line);
            return;
        }
        txtLog.AppendText(line + Environment.NewLine);
        // 用户最常卡在这里：口令填了但不生效。游戏只会回一句英文 UNAUTHENTICATED，
        // 直接翻成人话，省得以为是中继坏了。
        if (line.IndexOf("UNAUTHENTICATED", StringComparison.OrdinalIgnoreCase) >= 0)
        {
            txtLog.AppendText("[shell] 游戏拒绝了口令：这串口令不对或已经过期（每次开游戏都可能换新的）。"
                + Environment.NewLine
                + "[shell] 重新到游戏内 Options > Comms, FOIP, VR & Head Tracking 复制 Game Telemetry Passphrase，"
                + "粘到上面输入框后点「保存并重启」。" + Environment.NewLine);
        }
    }

    private void SetStatus(string text, Color c)
    {
        if (lblStatus.InvokeRequired)
        {
            lblStatus.BeginInvoke(new Action<string, Color>(SetStatus), text, c);
            return;
        }
        lblStatus.Text = text;
        lblStatus.ForeColor = c;
        dot.BackColor = c;
        // 标题栏与托盘提示同步，窗口收进托盘后也能一眼看出中继状态
        Text = "StantonLink Relay · " + text;
        UpdateTrayText(text);
    }

    private void StartRelay(bool interactive)
    {
        if (running && proc != null && !proc.HasExited)
        {
            AppendLog("[shell] 中继已在运行");
            return;
        }
        if (payloadMissing)
        {
            SetStatus("缺少中继组件", Color.FromArgb(255, 92, 92));
            if (interactive)
            {
                MessageBox.Show("没有找到中继程序（node.exe + relay.js）。" + Environment.NewLine + Environment.NewLine +
                    "外壳已经在这几个位置找过：" + Environment.NewLine + payloadProbe + Environment.NewLine +
                    "三种常见原因：" + Environment.NewLine +
                    "1. 便携版：只把 exe 拖出来了 —— 要解压整个压缩包再运行；" + Environment.NewLine +
                    "2. 安装版：直接双击了安装包里的 exe —— 请从开始菜单启动；" + Environment.NewLine +
                    "3. 自己挪过目录 —— 把 relaypayload 目录放回外壳同级即可。",
                    "StantonLink Relay · 缺少中继组件", MessageBoxButtons.OK, MessageBoxIcon.Warning);
            }
            else
            {
                AppendLog("[shell] 未找到 relaypayload，已跳过自动启动。查找位置：");
                AppendLog(payloadProbe);
            }
            return;
        }

        int portNo = (int)numPort.Value;
        if (PortIsListening(portNo))
        {
            // 端口已被占着，多半是之前命令行跑的裸 node（没有窗口、用户关不掉）
            int ownerPid = FindPortOwnerPid(portNo);
            string ownerName = ownerPid > 0 ? SafeProcessName(ownerPid) : "未知";
            string ownerDesc = ownerPid > 0 ? ("PID " + ownerPid + " · " + ownerName) : "无法识别";
            SetStatus("端口被占用", Color.FromArgb(245, 197, 66));
            AppendLog("[shell] 端口 " + portNo + " 已被占用（" + ownerDesc + "）");
            if (interactive)
            {
                bool isNode = ownerName.ToLowerInvariant() == "node";
                string msg = "端口 " + portNo + " 已被占用：" + ownerDesc + Environment.NewLine + Environment.NewLine +
                    (isNode
                        ? "这通常是一个还在后台运行的中继进程（没有窗口，任务管理器里才看得到）。" + Environment.NewLine +
                          "要让本程序接管，需要先结束它。"
                        : "占用者不是中继进程，请手动处理或换一个端口。");
                if (!isNode)
                {
                    MessageBox.Show(msg, "StantonLink Relay", MessageBoxButtons.OK, MessageBoxIcon.Warning);
                    return;
                }
                DialogResult ask = MessageBox.Show(msg + Environment.NewLine + Environment.NewLine +
                    "现在结束 PID " + ownerPid + " 并启动本程序？", "StantonLink Relay",
                    MessageBoxButtons.YesNo, MessageBoxIcon.Question);
                if (ask != DialogResult.Yes)
                {
                    return;
                }
                if (!KillProcess(ownerPid))
                {
                    AppendLog("[shell] 结束进程失败，可能权限不足或进程已退出");
                    SetStatus("结束失败", Color.FromArgb(255, 92, 92));
                    return;
                }
                AppendLog("[shell] 已结束旧中继 PID " + ownerPid);
                System.Threading.Thread.Sleep(500);
            }
            else
            {
                return;
            }
        }

        string node = Path.Combine(payloadDir, "node.exe");
        string script = Path.Combine(payloadDir, "relay.js");
        if (!File.Exists(node) || !File.Exists(script))
        {
            // 兜底：目录存在但被清空/杀软隔离
            SetStatus("缺少中继组件", Color.FromArgb(255, 92, 92));
            AppendLog("[shell] 载荷不完整：" + payloadDir + "（缺 node.exe 或 relay.js）");
            return;
        }

        bool mock = cbMode.SelectedIndex == 0;
        if (!mock && ReadPassphrase().Length == 0)
        {
            AppendLog("[shell] 提醒：LIVE 模式还没填遥测口令，游戏那边会拒绝遥测；填好后点「保存并重启」");
        }
        string args = "\"" + script + "\" " + (mock ? "--mock" : "--live") + " --port=" + ((int)numPort.Value);

        ProcessStartInfo psi = new ProcessStartInfo();
        psi.FileName = node;
        psi.Arguments = args;
        psi.WorkingDirectory = payloadDir;
        psi.UseShellExecute = false;
        psi.CreateNoWindow = true;
        psi.RedirectStandardOutput = true;
        psi.RedirectStandardError = true;
        psi.StandardOutputEncoding = Encoding.UTF8;
        psi.StandardErrorEncoding = Encoding.UTF8;

        try
        {
            proc = new Process();
            proc.StartInfo = psi;
            proc.EnableRaisingEvents = true;
            proc.OutputDataReceived += (s, e) => { if (e.Data != null) AppendLog(e.Data); };
            proc.ErrorDataReceived += (s, e) => { if (e.Data != null) AppendLog("[err] " + e.Data); };
            proc.Exited += (s, e) =>
            {
                running = false;
                AppendLog("[shell] 中继进程已退出（code=" + proc.ExitCode + "）");
                SetStatus("已停止", Color.FromArgb(107, 124, 143));
            };
            proc.Start();
            proc.BeginOutputReadLine();
            proc.BeginErrorReadLine();
            running = true;
            SetStatus("启动中…", Color.FromArgb(245, 197, 66));
            AppendLog("[shell] 已启动：" + (mock ? "MOCK" : "LIVE") + " 端口 " + ((int)numPort.Value));
            RefreshIps();
            AppendLog("[shell] 手机浏览器打开：" + txtUrl.Text + "（同一 WiFi / 同一网段）");
            SaveIni();
        }
        catch (Exception ex)
        {
            AppendLog("[shell] 启动失败：" + ex.Message);
            SetStatus("启动失败", Color.FromArgb(255, 92, 92));
        }
    }

    private void StopRelay()
    {
        if (proc == null || proc.HasExited)
        {
            running = false;
            SetStatus("已停止", Color.FromArgb(107, 124, 143));
            return;
        }
        try
        {
            proc.Kill();
            AppendLog("[shell] 已发送停止");
        }
        catch (Exception ex)
        {
            AppendLog("[shell] 停止失败：" + ex.Message);
        }
        running = false;
        SetStatus("已停止", Color.FromArgb(107, 124, 143));
    }

    /** 每 2 秒用 TCP 探测端口，比只读进程日志更可信 */
    private void RefreshHealth()
    {
        // 地址要一直是最新的（用户开壳就是为了看这行），所以放在 running 判断之前：
        // 换 WiFi / 拔网线 / 开 VPN 都会让签名变化，变了才重建下拉
        string sig = IpSignature();
        if (sig != lastIpSig)
        {
            lastIpSig = sig;
            if (!cbIp.DroppedDown)
            {
                RefreshIps();
            }
        }
        if (!running)
        {
            return;
        }
        int port = (int)numPort.Value;
        bool listening = PortIsListening(port);
        if (listening)
        {
            SetStatus("运行中 · 监听 " + port, Color.FromArgb(61, 220, 151));
        }
        else
        {
            SetStatus("启动中 · 端口未就绪", Color.FromArgb(245, 197, 66));
        }
    }

    // ---------------------------------------------------------------- 辅助操作

    /** 载荷可能出现的几个位置：便携版同级、安装版 payload 内、开发目录（dist\staging） */
    private string ResolvePayloadDir(out string probe)
    {
        string parent = Path.GetDirectoryName(baseDir.TrimEnd(Path.DirectorySeparatorChar));
        if (parent == null) parent = baseDir;
        string[] candidates = new string[]
        {
            Path.Combine(baseDir, "relaypayload"),
            Path.Combine(baseDir, "payload", "relaypayload"),
            Path.Combine(baseDir, "payload"),
            Path.Combine(parent, "relaypayload"),
            Path.Combine(baseDir, "..", "dist", "staging", "StantonLinkRelay", "relaypayload"),
            Path.Combine(baseDir, "..", "..", "dist", "staging", "StantonLinkRelay", "relaypayload")
        };
        StringBuilder tried = new StringBuilder();
        foreach (string c in candidates)
        {
            string full;
            try { full = Path.GetFullPath(c); }
            catch { continue; }
            tried.Append("  ").Append(full).Append(Environment.NewLine);
            if (File.Exists(Path.Combine(full, "node.exe")) && File.Exists(Path.Combine(full, "relay.js")))
            {
                probe = full;
                return full;
            }
        }
        probe = tried.ToString().TrimEnd();
        return null;
    }

    /** 用 TCP 连一下判断端口是否有人在听；比查进程可信（进程在但端口没起来也能分辨） */
    private static bool PortIsListening(int port)
    {
        try
        {
            TcpClient c = new TcpClient();
            IAsyncResult ar = c.BeginConnect(IPAddress.Loopback, port, null, null);
            bool ok = ar.AsyncWaitHandle.WaitOne(300) && c.Connected;
            c.Close();
            return ok;
        }
        catch
        {
            return false;
        }
    }

    /** 用 netstat 找占用端口的 PID；找不到返回 -1 */
    private static int FindPortOwnerPid(int port)
    {
        try
        {
            ProcessStartInfo psi = new ProcessStartInfo("netstat", "-ano");
            psi.RedirectStandardOutput = true;
            psi.UseShellExecute = false;
            psi.CreateNoWindow = true;
            using (Process p = Process.Start(psi))
            {
                string outp = p.StandardOutput.ReadToEnd();
                p.WaitForExit(2500);
                string needle = ":" + port + " ";
                foreach (string line in outp.Split('\n'))
                {
                    if (line.IndexOf("LISTENING", StringComparison.OrdinalIgnoreCase) < 0)
                    {
                        continue;
                    }
                    if (line.IndexOf(needle, StringComparison.Ordinal) < 0)
                    {
                        continue;
                    }
                    string[] parts = line.Trim().Split(new char[] { ' ' }, StringSplitOptions.RemoveEmptyEntries);
                    if (parts.Length >= 5)
                    {
                        int pid;
                        if (int.TryParse(parts[parts.Length - 1], out pid))
                        {
                            return pid;
                        }
                    }
                }
            }
        }
        catch
        {
        }
        return -1;
    }

    private static string SafeProcessName(int pid)
    {
        try
        {
            return Process.GetProcessById(pid).ProcessName;
        }
        catch
        {
            return "?";
        }
    }

    private static bool KillProcess(int pid)
    {
        try
        {
            Process p = Process.GetProcessById(pid);
            p.Kill();
            p.WaitForExit(3000);
            return true;
        }
        catch
        {
            return false;
        }
    }

    private void CopyUrl()
    {
        try
        {
            Clipboard.SetText(txtUrl.Text);
            AppendLog("[shell] 已复制：" + txtUrl.Text + "（粘到手机浏览器打开）");
        }
        catch
        {
        }
    }

    // 点一下把网页面板丢进默认浏览器
    /** 弹二维码窗口。中继没跑也照弹（地址本身是对的），窗口里红字提醒先启动 */
    private void ShowQr()
    {
        // 用地址条上这一行，不自己重算：用户可能在下拉里换过网卡；
        // 先刷一次，防止刚换了 WiFi 还拿旧地址去生成码
        RefreshIps();
        bool alive = (proc != null && !proc.HasExited);
        AppendLog("[shell] 生成二维码：" + txtUrl.Text + (alive ? "" : "（中继未运行）"));
        using (QrForm f = new QrForm(txtUrl.Text, alive, OpenInBrowser))
        {
            f.ShowDialog(this);
        }
    }

    // 扫码不成就走这条：把这行地址丢进默认浏览器
    private void OpenInBrowser(string url)
    {
        try
        {
            ProcessStartInfo psi = new ProcessStartInfo(url);
            psi.UseShellExecute = true;
            Process.Start(psi);
            AppendLog("[shell] 已在浏览器打开：" + url);
        }
        catch (Exception ex)
        {
            AppendLog("[shell] 打开浏览器失败：" + ex.Message);
            MessageBox.Show("打不开默认浏览器，请把这行手动输进浏览器：\n\n" + url,
                "StantonLink", MessageBoxButtons.OK, MessageBoxIcon.Information);
        }
    }

    private void AllowFirewall()
    {
        int port = (int)numPort.Value;
        string cmd = "/c netsh advfirewall firewall delete rule name=\"StantonLink Relay\" >nul 2>&1 & " +
                     "netsh advfirewall firewall add rule name=\"StantonLink Relay\" dir=in action=allow protocol=TCP localport=" + port;
        try
        {
            ProcessStartInfo psi = new ProcessStartInfo("cmd.exe", cmd);
            psi.Verb = "runas";
            psi.WindowStyle = ProcessWindowStyle.Hidden;
            psi.UseShellExecute = true;
            Process p = Process.Start(psi);
            AppendLog("[shell] 已请求管理员放行 TCP " + port + "（弹窗点“是”即可）");
            if (p != null)
            {
                p.EnableRaisingEvents = true;
                p.Exited += (s, e) =>
                {
                    AppendLog(p.ExitCode == 0 ? "[shell] 防火墙规则已添加" : "[shell] 防火墙操作未成功（可能被取消）");
                };
            }
        }
        catch (Exception ex)
        {
            AppendLog("[shell] 放行失败：" + ex.Message);
        }
    }

    private void OpenFolder()
    {
        try
        {
            Process.Start("explorer.exe", payloadMissing ? baseDir : payloadDir);
        }
        catch
        {
        }
    }

    /** 在桌面创建带图标的快捷方式（便携版没有安装程序，靠这个让用户下次好找） */
    private void MakeShortcut()
    {
        try
        {
            string desk = Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory);
            string lnk = Path.Combine(desk, "StantonLink Relay.lnk");
            Type shellType = Type.GetTypeFromProgID("WScript.Shell");
            if (shellType == null)
            {
                AppendLog("[shell] 创建快捷方式失败：系统缺少 WScript.Shell");
                return;
            }
            object shell = Activator.CreateInstance(shellType);
            object sc = shellType.InvokeMember("CreateShortcut", System.Reflection.BindingFlags.InvokeMethod,
                null, shell, new object[] { lnk });
            Type scType = sc.GetType();
            scType.InvokeMember("TargetPath", System.Reflection.BindingFlags.SetProperty, null, sc,
                new object[] { Application.ExecutablePath });
            scType.InvokeMember("WorkingDirectory", System.Reflection.BindingFlags.SetProperty, null, sc,
                new object[] { baseDir });
            scType.InvokeMember("IconLocation", System.Reflection.BindingFlags.SetProperty, null, sc,
                new object[] { Application.ExecutablePath + ",0" });
            scType.InvokeMember("Description", System.Reflection.BindingFlags.SetProperty, null, sc,
                new object[] { "StantonLink 中继 · 星际公民遥测到局域网" });
            scType.InvokeMember("Save", System.Reflection.BindingFlags.InvokeMethod, null, sc, new object[0]);
            AppendLog("[shell] 已在桌面创建快捷方式");
        }
        catch (Exception ex)
        {
            AppendLog("[shell] 创建快捷方式失败：" + ex.Message);
        }
    }

    // ------------------------------------------------------------ 遥测口令

    private static readonly Regex RePass =
        new Regex("\"passphrase\"\\s*:\\s*\"([^\"]*)\"", RegexOptions.Compiled);

    private string ConfigFilePath()
    {
        return payloadMissing ? null : Path.Combine(payloadDir, "config.json");
    }

    /** 读包里 config.json 的 passphrase（LIVE 模式连游戏 gRPC 需要它） */
    private string ReadPassphrase()
    {
        try
        {
            string p = ConfigFilePath();
            if (p == null || !File.Exists(p))
            {
                return "";
            }
            string text = File.ReadAllText(p, Encoding.UTF8);
            Match m = RePass.Match(text);
            return m.Success ? m.Groups[1].Value : "";
        }
        catch
        {
            return "";
        }
    }

    /**
     * 只替换 passphrase 一个字段，其余配置原样保留。
     * 必须写无 BOM 的 UTF-8：带 BOM 会让 node 的 JSON.parse 首字符读到 U+FEFF 直接崩。
     */
    private bool SavePassphrase(string pass, out string err)
    {
        err = null;
        try
        {
            string p = ConfigFilePath();
            if (p == null || !File.Exists(p))
            {
                err = "找不到 relaypayload\\config.json";
                return false;
            }
            string text = File.ReadAllText(p, Encoding.UTF8);
            if (!RePass.IsMatch(text))
            {
                err = "config.json 里没有 passphrase 字段";
                return false;
            }
            string esc = pass.Replace("\\", "\\\\").Replace("\"", "\\\"");
            text = RePass.Replace(text, "\"passphrase\": \"" + esc + "\"", 1);
            File.WriteAllText(p, text, new UTF8Encoding(false));
            return true;
        }
        catch (Exception ex)
        {
            err = ex.Message;
            return false;
        }
    }

    /** 保存口令后重启中继，让新口令立即生效（LIVE 模式下不重启不会重新认证） */
    private void SavePassAndRestart()
    {
        string pass = txtPass.Text.Trim();
        string err;
        if (!SavePassphrase(pass, out err))
        {
            AppendLog("[shell] 保存口令失败：" + err);
            return;
        }
        AppendLog(pass.Length == 0
            ? "[shell] 口令已清空（LIVE 模式会连不上游戏）"
            : "[shell] 遥测口令已保存，重启中继生效");

        bool wasRunning = (proc != null && !proc.HasExited);
        if (wasRunning)
        {
            StopRelay();
            System.Threading.Thread.Sleep(350);
        }
        if (wasRunning || chkBootRelay.Checked)
        {
            StartRelay(true);
        }
    }

    private void UpdateUrlText()
    {
        int port = (int)numPort.Value;
        string ip = SelectedIp();
        txtUrl.Text = "http://" + ip + ":" + port + "/";
        // 这里不碰剪贴板：用户切网卡不该悄悄覆盖掉他刚复制的东西，要复制自己点按钮
    }

    /** 下拉里选中的那个地址；还没建下拉或列表为空时退回自动探测 */
    private string SelectedIp()
    {
        int i = cbIp == null ? -1 : cbIp.SelectedIndex;
        if (i >= 0 && i < ipChoices.Count)
        {
            return ipChoices[i].Ip;
        }
        return PrimaryIp();
    }

    /**
     * 本机所有手机可能连到的地址：跳过回环、隧道、Hyper-V/WSL/VMware 这类虚拟网卡，
     * 私有网段分高的排前面（192.168 > 10 > 172.16-31 > 其它）。
     */
    private static List<IpChoice> CandidateIps()
    {
        List<IpChoice> list = new List<IpChoice>();
        try
        {
            foreach (NetworkInterface ni in NetworkInterface.GetAllNetworkInterfaces())
            {
                if (ni.OperationalStatus != OperationalStatus.Up) continue;
                if (ni.NetworkInterfaceType == NetworkInterfaceType.Loopback) continue;
                if (ni.NetworkInterfaceType == NetworkInterfaceType.Tunnel) continue;
                if (IsVirtualNic(ni.Name + " " + ni.Description)) continue;
                foreach (UnicastIPAddressInformation ua in ni.GetIPProperties().UnicastAddresses)
                {
                    if (ua.Address.AddressFamily != AddressFamily.InterNetwork) continue;
                    string ip = ua.Address.ToString();
                    if (ip.StartsWith("169.254.")) continue;
                    IpChoice c = new IpChoice();
                    c.Ip = ip;
                    c.Nic = ni.Name;
                    c.Score = IpScore(ip);
                    // Windows 热点 / Wi-Fi Direct / 各种虚拟适配器也会带一个 192.168 地址，
                    // 但它们通常不是手机该连的那条网线，排到物理网卡之后。
                    // 不删：用户真拿本机热点给手机连时，这条就是唯一能用的地址。
                    if (LooksVirtualAdapter(ni.Description))
                    {
                        c.Score -= 25;
                    }
                    list.Add(c);
                }
            }
        }
        catch
        {
        }
        list.Sort(delegate (IpChoice a, IpChoice b) { return b.Score.CompareTo(a.Score); });
        return list;
    }

    /** 地址集合签名：变了才重建下拉，避免每 2 秒把用户正在展开的列表收掉 */
    private static string IpSignature()
    {
        StringBuilder sb = new StringBuilder();
        foreach (IpChoice c in CandidateIps())
        {
            sb.Append(c.Ip).Append(',');
        }
        return sb.ToString();
    }

    /** 重建网卡下拉，尽量保住用户原先选中的那个 IP */
    private void RefreshIps()
    {
        string keep = SelectedIp();
        List<IpChoice> list = CandidateIps();
        fillingIps = true;
        try
        {
            cbIp.Items.Clear();
            ipChoices = list;
            int sel = -1;
            for (int i = 0; i < list.Count; i++)
            {
                cbIp.Items.Add(list[i].Nic + " · " + list[i].Ip);
                if (list[i].Ip == keep) sel = i;
            }
            if (list.Count == 0)
            {
                cbIp.Items.Add("没有可用的局域网网卡");
                sel = 0;
            }
            else if (sel < 0)
            {
                sel = 0;
            }
            cbIp.SelectedIndex = sel;
        }
        finally
        {
            fillingIps = false;
        }
        UpdateUrlText();
        // 只剩回环时手机绝对连不上，把标签标红并在日志说明，别让用户对着 127.0.0.1 猜
        if (list.Count == 0)
        {
            lIp.ForeColor = Color.FromArgb(255, 92, 92);
            AppendLog("[shell] 没找到局域网地址：先连上 WiFi 或插好网线，手机才连得到");
        }
        else
        {
            lIp.ForeColor = Color.FromArgb(107, 124, 143);
        }
    }

    /** 一个候选局域网地址：IP + 网卡名 + 私有网段得分 */
    private class IpChoice
    {
        public string Ip;
        public string Nic;
        public int Score;
    }

    /**
     * 看网卡描述判断是不是"看着像网卡、其实不是手机该连的那条"：
     * Wi-Fi Direct（Windows 热点）、Hosted Network、Miniport、Virtual Adapter 之类。
     * 只降权不剔除 —— 用户可能真的在用本机热点。
     */
    private static bool LooksVirtualAdapter(string desc)
    {
        if (string.IsNullOrEmpty(desc))
        {
            return false;
        }
        string d = desc.ToLowerInvariant();
        string[] hints = new string[] { "wi-fi direct", "hosted network", "miniport", "virtual adapter", "virtual wifi" };
        foreach (string h in hints)
        {
            if (d.IndexOf(h, StringComparison.Ordinal) >= 0)
            {
                return true;
            }
        }
        return false;
    }

    /** 虚拟网卡（Hyper-V/WSL/Docker/VMware 等）不是手机能连到的地址，必须跳过 */
    private static bool IsVirtualNic(string text)
    {
        string t = text.ToLowerInvariant();
        string[] bad = new string[]
        {
            "vethernet", "hyper-v", "wsl", "docker", "virtualbox", "vmware",
            "vmnet", "tailscale", "zerotier", "tap-", "tun", "npcap", "loopback"
        };
        foreach (string b in bad)
        {
            if (t.IndexOf(b, StringComparison.Ordinal) >= 0)
            {
                return true;
            }
        }
        return false;
    }

    /** 私有网段打分：192.168 > 10 > 172.16-31 > 其它 */
    private static int IpScore(string ip)
    {
        if (ip.StartsWith("192.168."))
        {
            return 30;
        }
        if (ip.StartsWith("10."))
        {
            return 20;
        }
        if (ip.StartsWith("172."))
        {
            string[] p = ip.Split('.');
            int second;
            if (p.Length > 1 && int.TryParse(p[1], out second) && second >= 16 && second <= 31)
            {
                return 10;
            }
            return 5;
        }
        return 1;
    }

    private static string PrimaryIp()
    {
        string best = null;
        int bestScore = -1;
        try
        {
            foreach (NetworkInterface ni in NetworkInterface.GetAllNetworkInterfaces())
            {
                if (ni.OperationalStatus != OperationalStatus.Up) continue;
                if (ni.NetworkInterfaceType == NetworkInterfaceType.Loopback) continue;
                if (ni.NetworkInterfaceType == NetworkInterfaceType.Tunnel) continue;
                if (IsVirtualNic(ni.Name + " " + ni.Description)) continue;
                foreach (UnicastIPAddressInformation ua in ni.GetIPProperties().UnicastAddresses)
                {
                    if (ua.Address.AddressFamily != AddressFamily.InterNetwork) continue;
                    string ip = ua.Address.ToString();
                    if (ip.StartsWith("169.254.")) continue;
                    int score = IpScore(ip);
                    if (score > bestScore)
                    {
                        bestScore = score;
                        best = ip;
                    }
                }
            }
        }
        catch
        {
        }
        return best == null ? "127.0.0.1" : best;
    }

    // ---------------------------------------------------------------- 持久化

    private void LoadIni()
    {
        bool mock = true;
        bool boot = true;
        try
        {
            if (File.Exists(iniPath))
            {
                foreach (string line in File.ReadAllLines(iniPath))
                {
                    string[] kv = line.Split(new char[] { '=' }, 2);
                    if (kv.Length != 2) continue;
                    string k = kv[0].Trim();
                    string v = kv[1].Trim();
                    if (k == "mode") mock = (v == "mock");
                    else if (k == "boot") boot = (v == "1");
                    // port / autostart / proto 都是旧版本留下的键：读走但不理，
                    // 端口固定、不做开机自启、proto 只以 config.json 为准
                }
            }
        }
        catch
        {
        }
        cbMode.SelectedIndex = mock ? 0 : 1;
        numPort.Value = FixedPort;
        chkBootRelay.Checked = boot;
        txtPass.Text = ReadPassphrase();
        UpdateUrlText();
    }

    private void SaveIni()
    {
        try
        {
            StringBuilder sb = new StringBuilder();
            sb.AppendLine("mode=" + (cbMode.SelectedIndex == 0 ? "mock" : "live"));
            sb.AppendLine("port=" + ((int)numPort.Value));
            sb.AppendLine("boot=" + (chkBootRelay.Checked ? "1" : "0"));
            sb.AppendLine("autostart=" + (chkAutoStart.Checked ? "1" : "0"));
            // 无 BOM 的 UTF-8：带 BOM 会让其它工具（含 node 的 JSON.parse）把首字符读成怪字符
            File.WriteAllText(iniPath, sb.ToString(), new UTF8Encoding(false));
        }
        catch
        {
        }
    }

    /** 老版本可能往 HKCU\...\Run 写过自启项；用户明确不要自启，这里主动清掉 */
    private void RemoveLegacyAutoStart()
    {
        try
        {
            using (RegistryKey rk = Registry.CurrentUser.OpenSubKey(
                "Software\\Microsoft\\Windows\\CurrentVersion\\Run", true))
            {
                if (rk != null)
                {
                    rk.DeleteValue("StantonLinkRelay", false);
                }
            }
        }
        catch
        {
        }
    }

    private void ApplyAutoStart()
    {
        try
        {
            RegistryKey rk = Registry.CurrentUser.OpenSubKey(
                "Software\\Microsoft\\Windows\\CurrentVersion\\Run", true);
            if (rk == null) return;
            if (chkAutoStart.Checked)
            {
                rk.SetValue("StantonLinkRelay", "\"" + Application.ExecutablePath + "\" --tray");
            }
            else
            {
                rk.DeleteValue("StantonLinkRelay", false);
            }
            rk.Close();
            SaveIni();
        }
        catch (Exception ex)
        {
            AppendLog("[shell] 自启设置失败：" + ex.Message);
        }
    }

    private void OnClosing(object sender, FormClosingEventArgs e)
    {
        SaveIni();
        if (!exiting)
        {
            // 点 X 只收进托盘：这样中继永远有一个看得见的入口，不会留下"找不到的 node"
            e.Cancel = true;
            HideToTray();
            return;
        }
        if (running)
        {
            StopRelay();
        }
        if (trayIcon != null)
        {
            trayIcon.Visible = false;
            trayIcon.Dispose();
        }
    }
}
