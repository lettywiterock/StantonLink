using System;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;
using System.Text;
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
        foreach (string a in args)
        {
            if (a == "--tray") tray = true;
        }
        MainForm f = new MainForm(tray);
        Application.Run(f);
    }
}

class MainForm : Form
{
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
    private TextBox txtProto;
    private TextBox txtLog;
    private TextBox txtUrl;
    private Button btnStart;
    private Button btnStop;
    private Button btnCopy;
    private Button btnFirewall;
    private Button btnFolder;
    private CheckBox chkAutoStart;
    private CheckBox chkBootRelay;
    private NotifyIcon trayIcon;
    private Timer healthTimer;

    private Process proc;
    private bool running;

    public MainForm(bool startHidden)
    {
        baseDir = AppDomain.CurrentDomain.BaseDirectory;
        string probe;
        string found = ResolvePayloadDir(out probe);
        payloadMissing = (found == null);
        payloadProbe = probe;
        payloadDir = payloadMissing ? Path.Combine(baseDir, "relaypayload") : found;
        iniPath = Path.Combine(baseDir, "shell.ini");

        Text = "StantonLink Relay";
        ClientSize = new Size(660, 640);
        MinimumSize = new Size(660, 640);
        StartPosition = FormStartPosition.CenterScreen;
        BackColor = Color.FromArgb(5, 7, 10);
        ForeColor = Color.FromArgb(215, 227, 238);
        Font = new Font("Microsoft YaHei UI", 9f);
        FormBorderStyle = FormBorderStyle.FixedSingle;
        MaximizeBox = false;

        BuildUi();
        LoadIni();
        BuildTray();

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
        cbMode.Items.Add("LIVE 连接游戏（需 proto）");
        cbMode.Location = new Point(90, 100);
        cbMode.Width = 300;
        cbMode.BackColor = Color.FromArgb(20, 27, 35);
        cbMode.ForeColor = Color.FromArgb(215, 227, 238);
        cbMode.FlatStyle = FlatStyle.Flat;
        Controls.Add(cbMode);

        Label lp = new Label();
        lp.Text = "端口";
        lp.ForeColor = Color.FromArgb(107, 124, 143);
        lp.AutoSize = true;
        lp.Location = new Point(416, 104);
        Controls.Add(lp);

        numPort = new NumericUpDown();
        numPort.Minimum = 1024;
        numPort.Maximum = 65535;
        numPort.Value = 8765;
        numPort.Location = new Point(456, 100);
        numPort.Width = 90;
        numPort.BackColor = Color.FromArgb(20, 27, 35);
        numPort.ForeColor = Color.FromArgb(215, 227, 238);
        numPort.BorderStyle = BorderStyle.FixedSingle;
        Controls.Add(numPort);

        Label lproto = new Label();
        lproto.Text = "proto 路径（LIVE 用）";
        lproto.ForeColor = Color.FromArgb(107, 124, 143);
        lproto.AutoSize = true;
        lproto.Location = new Point(18, 138);
        Controls.Add(lproto);

        txtProto = new TextBox();
        txtProto.Text = "proto\\telemetry.proto";
        txtProto.Location = new Point(160, 134);
        txtProto.Width = 386;
        txtProto.BackColor = Color.FromArgb(20, 27, 35);
        txtProto.ForeColor = Color.FromArgb(215, 227, 238);
        txtProto.BorderStyle = BorderStyle.FixedSingle;
        Controls.Add(txtProto);

        btnStart = MkButton("启动中继", 18, 172, 100, Color.FromArgb(57, 211, 255), Color.FromArgb(4, 18, 26), (s, e) => StartRelay(true));
        Controls.Add(btnStart);

        btnStop = MkButton("停止", 126, 172, 80, Color.FromArgb(20, 27, 35), Color.FromArgb(215, 227, 238), (s, e) => StopRelay());
        Controls.Add(btnStop);

        btnFirewall = MkButton("放行防火墙", 214, 172, 100, Color.FromArgb(20, 27, 35), Color.FromArgb(215, 227, 238), (s, e) => AllowFirewall());
        Controls.Add(btnFirewall);

        btnFolder = MkButton("打开目录", 322, 172, 90, Color.FromArgb(20, 27, 35), Color.FromArgb(215, 227, 238), (s, e) => OpenFolder());
        Controls.Add(btnFolder);

        chkBootRelay = new CheckBox();
        chkBootRelay.Text = "启动时自动开中继";
        chkBootRelay.ForeColor = Color.FromArgb(107, 124, 143);
        chkBootRelay.AutoSize = true;
        chkBootRelay.Checked = true;
        chkBootRelay.Location = new Point(432, 176);
        Controls.Add(chkBootRelay);

        Label lurl = new Label();
        lurl.Text = "手机端填这个地址";
        lurl.ForeColor = Color.FromArgb(107, 124, 143);
        lurl.AutoSize = true;
        lurl.Location = new Point(18, 214);
        Controls.Add(lurl);

        txtUrl = new TextBox();
        txtUrl.ReadOnly = true;
        txtUrl.Location = new Point(160, 210);
        txtUrl.Width = 386;
        txtUrl.BackColor = Color.FromArgb(13, 18, 24);
        txtUrl.ForeColor = Color.FromArgb(61, 220, 151);
        txtUrl.BorderStyle = BorderStyle.FixedSingle;
        txtUrl.Text = "ws://" + PrimaryIp() + ":8765/link";
        Controls.Add(txtUrl);

        btnCopy = MkButton("复制", 556, 208, 76, Color.FromArgb(20, 27, 35), Color.FromArgb(215, 227, 238), (s, e) => CopyUrl());
        Controls.Add(btnCopy);

        chkAutoStart = new CheckBox();
        chkAutoStart.Text = "随 Windows 启动（最小化到托盘）";
        chkAutoStart.ForeColor = Color.FromArgb(107, 124, 143);
        chkAutoStart.AutoSize = true;
        chkAutoStart.Location = new Point(18, 246);
        chkAutoStart.CheckedChanged += (s, e) => ApplyAutoStart();
        Controls.Add(chkAutoStart);

        Label llog = new Label();
        llog.Text = "中继日志";
        llog.ForeColor = Color.FromArgb(107, 124, 143);
        llog.AutoSize = true;
        llog.Location = new Point(18, 280);
        Controls.Add(llog);

        txtLog = new TextBox();
        txtLog.Multiline = true;
        txtLog.ReadOnly = true;
        txtLog.ScrollBars = ScrollBars.Vertical;
        txtLog.Location = new Point(18, 304);
        txtLog.Size = new Size(614, 300);
        txtLog.BackColor = Color.FromArgb(8, 11, 15);
        txtLog.ForeColor = Color.FromArgb(154, 173, 191);
        txtLog.BorderStyle = BorderStyle.FixedSingle;
        txtLog.Font = new Font("Consolas", 9f);
        txtLog.WordWrap = true;
        Controls.Add(txtLog);

        numPort.ValueChanged += (s, e) => UpdateUrlText();
        cbMode.SelectedIndexChanged += (s, e) => { txtProto.Enabled = (cbMode.SelectedIndex == 1); };
        FormClosing += OnClosing;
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
        trayIcon.Icon = SystemIcons.Application;
        trayIcon.Text = "StantonLink Relay";
        trayIcon.Visible = true;

        ContextMenuStrip menu = new ContextMenuStrip();
        menu.Items.Add("打开面板", null, (s, e) => Restore());
        menu.Items.Add("启动中继", null, (s, e) => StartRelay(true));
        menu.Items.Add("停止中继", null, (s, e) => StopRelay());
        menu.Items.Add(new ToolStripSeparator());
        menu.Items.Add("退出", null, (s, e) => { trayIcon.Visible = false; Application.Exit(); });
        trayIcon.ContextMenuStrip = menu;
        trayIcon.DoubleClick += (s, e) => Restore();
    }

    private void Restore()
    {
        ShowInTaskbar = true;
        WindowState = FormWindowState.Normal;
        Show();
        Activate();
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
            // 端口已被别的实例占着，再拉一个 node 只会 EADDRINUSE 秒退，先说清楚
            SetStatus("端口被占用", Color.FromArgb(245, 197, 66));
            AppendLog("[shell] 端口 " + portNo + " 已有程序在监听，可能已经有一个中继在运行");
            if (interactive)
            {
                MessageBox.Show("端口 " + portNo + " 已被占用，可能已经有一个中继在运行。" + Environment.NewLine + Environment.NewLine +
                    "先关掉旧的中继（或托盘里右键退出），或者换一个端口再启动。",
                    "StantonLink Relay", MessageBoxButtons.OK, MessageBoxIcon.Warning);
            }
            return;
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
        string args = "\"" + script + "\" " + (mock ? "--mock" : "--live") + " --port=" + ((int)numPort.Value);
        if (!mock && txtProto.Text.Trim().Length > 0)
        {
            args += " \"--proto=" + txtProto.Text.Trim() + "\"";
        }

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

    private void CopyUrl()
    {
        try
        {
            Clipboard.SetText(txtUrl.Text);
            AppendLog("[shell] 已复制：" + txtUrl.Text);
        }
        catch
        {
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

    private void UpdateUrlText()
    {
        int port = (int)numPort.Value;
        txtUrl.Text = "ws://" + PrimaryIp() + ":" + port + "/link";
    }

    private static string PrimaryIp()
    {
        string best = null;
        try
        {
            foreach (NetworkInterface ni in NetworkInterface.GetAllNetworkInterfaces())
            {
                if (ni.OperationalStatus != OperationalStatus.Up) continue;
                if (ni.NetworkInterfaceType == NetworkInterfaceType.Loopback) continue;
                if (ni.NetworkInterfaceType == NetworkInterfaceType.Tunnel) continue;
                foreach (UnicastIPAddressInformation ua in ni.GetIPProperties().UnicastAddresses)
                {
                    if (ua.Address.AddressFamily != AddressFamily.InterNetwork) continue;
                    string ip = ua.Address.ToString();
                    if (ip.StartsWith("169.254.")) continue;
                    if (best == null) best = ip;
                    if (ip.StartsWith("192.168.") || ip.StartsWith("10.") || ip.StartsWith("172."))
                    {
                        return ip;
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
        int port = 8765;
        bool boot = true;
        bool autoStart = false;
        string proto = "proto\\telemetry.proto";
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
                    else if (k == "port") port = int.Parse(v);
                    else if (k == "boot") boot = (v == "1");
                    else if (k == "autostart") autoStart = (v == "1");
                    else if (k == "proto") proto = v;
                }
            }
        }
        catch
        {
        }
        cbMode.SelectedIndex = mock ? 0 : 1;
        numPort.Value = port;
        chkBootRelay.Checked = boot;
        chkAutoStart.Checked = autoStart;
        txtProto.Text = proto;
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
            sb.AppendLine("proto=" + txtProto.Text.Trim());
            File.WriteAllText(iniPath, sb.ToString(), Encoding.UTF8);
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
        if (running)
        {
            DialogResult r = MessageBox.Show("中继还在运行，退出会一并停止。确定退出？",
                "StantonLink Relay", MessageBoxButtons.YesNo, MessageBoxIcon.Question);
            if (r != DialogResult.Yes)
            {
                e.Cancel = true;
                return;
            }
            StopRelay();
        }
        if (trayIcon != null)
        {
            trayIcon.Visible = false;
            trayIcon.Dispose();
        }
    }
}
