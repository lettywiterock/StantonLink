using System;
using System.Drawing;
using System.Windows.Forms;

/**
 * 扫码弹窗：把面板地址画成二维码，手机扫一下就进，不用手抄 IP。
 *
 * 二维码必须白底黑块 —— 不少扫码器不认反色码，所以深色界面里专门放一张白卡片。
 * 地址同时给成可选中复制的输入框，扫码不成就手动复制发微信。
 */
sealed class QrForm : Form
{
    private readonly string url;
    private readonly bool relayRunning;
    private readonly Action<string> openLocal;

    public QrForm(string url, bool relayRunning, Action<string> openLocal)
    {
        this.url = url == null ? "" : url.Trim();
        this.relayRunning = relayRunning;
        this.openLocal = openLocal;

        Text = "扫码打开面板";
        ClientSize = new Size(468, 506);
        StartPosition = FormStartPosition.CenterParent;
        FormBorderStyle = FormBorderStyle.FixedDialog;
        MaximizeBox = false;
        MinimizeBox = false;
        ShowInTaskbar = false;
        BackColor = Color.FromArgb(5, 7, 10);
        ForeColor = Color.FromArgb(215, 227, 238);
        KeyPreview = true;
        KeyDown += (s, e) =>
        {
            if (e.KeyCode == Keys.Escape) Close();
        };
        try
        {
            Icon = System.Drawing.Icon.ExtractAssociatedIcon(Application.ExecutablePath);
        }
        catch
        {
        }

        Label title = new Label();
        title.Text = "手机扫码打开面板";
        title.Font = new Font("Microsoft YaHei UI", 15f, FontStyle.Bold);
        title.ForeColor = Color.FromArgb(57, 211, 255);
        title.AutoSize = true;
        title.Location = new Point(24, 18);
        Controls.Add(title);

        Label sub = new Label();
        sub.Text = "手机和电脑连同一个 WiFi，用相机 / 微信扫下面这个码";
        sub.ForeColor = Color.FromArgb(107, 124, 143);
        sub.AutoSize = true;
        sub.Location = new Point(24, 52);
        Controls.Add(sub);

        // 白卡片里放二维码：白底黑块，四周留 4 模块安静区（编码时已含）
        int card = 292;
        Panel cardPanel = new Panel();
        cardPanel.Size = new Size(card, card);
        cardPanel.Location = new Point((ClientSize.Width - card) / 2, 84);
        cardPanel.BackColor = Color.White;
        Controls.Add(cardPanel);

        int px;
        Bitmap qr = BuildQr(out px);
        PictureBox pic = new PictureBox();
        pic.Image = qr;
        pic.Size = new Size(px, px);
        pic.SizeMode = PictureBoxSizeMode.Normal;
        pic.Location = new Point((card - px) / 2, (card - px) / 2);
        pic.BackColor = Color.White;
        cardPanel.Controls.Add(pic);

        TextBox addr = new TextBox();
        addr.Text = url;
        addr.ReadOnly = true;
        addr.TextAlign = HorizontalAlignment.Center;
        addr.Font = new Font("Consolas", 11f);
        addr.BackColor = Color.FromArgb(8, 11, 15);
        addr.ForeColor = Color.FromArgb(57, 211, 255);
        addr.BorderStyle = BorderStyle.FixedSingle;
        addr.Location = new Point(24, 392);
        addr.Width = ClientSize.Width - 48;
        // 不接受 Tab 焦点：否则一打开就是一整片高亮，像被人按住了鼠标
        addr.TabStop = false;
        addr.Click += (s, e) => addr.SelectAll();
        Controls.Add(addr);

        Label tip = new Label();
        tip.AutoSize = false;
        tip.Size = new Size(ClientSize.Width - 48, 20);
        tip.Location = new Point(24, 422);
        tip.TextAlign = ContentAlignment.MiddleCenter;
        if (relayRunning)
        {
            tip.Text = "扫不动就把地址复制到手机浏览器，或先检查防火墙是否放行 28765";
            tip.ForeColor = Color.FromArgb(107, 124, 143);
        }
        else
        {
            tip.Text = "中继没在运行：先点「启动中继」，扫码才打得开";
            tip.ForeColor = Color.FromArgb(255, 92, 92);
        }
        Controls.Add(tip);

        Button btnCopy = SmallButton("复制地址", 24, 450, 128, Color.FromArgb(20, 27, 35), Color.FromArgb(215, 227, 238));
        btnCopy.Click += (s, e) =>
        {
            try
            {
                Clipboard.SetText(url);
                addr.SelectAll();
                tip.Text = "已复制：" + url;
                tip.ForeColor = Color.FromArgb(61, 220, 151);
            }
            catch
            {
                tip.Text = "复制失败，手动选中上面那行文本吧";
                tip.ForeColor = Color.FromArgb(245, 197, 66);
            }
        };
        Controls.Add(btnCopy);

        Button btnLocal = SmallButton("在本机打开", 164, 450, 140, Color.FromArgb(20, 27, 35), Color.FromArgb(57, 211, 255));
        btnLocal.Click += (s, e) =>
        {
            if (!relayRunning)
            {
                MessageBox.Show(this, "中继还没启动。\n\n先点「启动中继」，等状态变成运行中再打开。",
                    "StantonLink", MessageBoxButtons.OK, MessageBoxIcon.Information);
                return;
            }
            if (openLocal != null) openLocal(url);
        };
        Controls.Add(btnLocal);

        Button btnClose = SmallButton("关闭", 316, 450, 128, Color.FromArgb(57, 211, 255), Color.FromArgb(4, 18, 26));
        btnClose.Click += (s, e) => Close();
        Controls.Add(btnClose);

        // 焦点给「关闭」：一打开就回车不会误触发复制
        ActiveControl = btnClose;
    }

    /** 按模块数挑整数缩放，让不同版本的码在卡片里看起来差不多大 */
    private Bitmap BuildQr(out int pixelSize)
    {
        bool[,] mod;
        try
        {
            mod = QrCode.Encode(url);
        }
        catch (Exception)
        {
            // 地址长到放不下（正常不会）：给个占位，别让弹窗崩掉
            pixelSize = 264;
            Bitmap ph = new Bitmap(pixelSize, pixelSize);
            using (Graphics g = Graphics.FromImage(ph))
            {
                g.Clear(Color.White);
                using (Font f = new Font("Microsoft YaHei UI", 10f))
                using (SolidBrush b = new SolidBrush(Color.Black))
                {
                    g.DrawString("地址太长，二维码放不下，\n请直接复制下面的地址", f, b, 12, 100);
                }
            }
            return ph;
        }

        int n = mod.GetLength(0);
        int quiet = 4;
        int scale = Math.Max(3, 264 / (n + quiet * 2));
        pixelSize = (n + quiet * 2) * scale;

        Bitmap bmp = new Bitmap(pixelSize, pixelSize);
        using (Graphics g = Graphics.FromImage(bmp))
        {
            g.Clear(Color.White);
            using (SolidBrush br = new SolidBrush(Color.Black))
            {
                for (int y = 0; y < n; y++)
                {
                    for (int x = 0; x < n; x++)
                    {
                        if (!mod[y, x]) continue;
                        g.FillRectangle(br, (x + quiet) * scale, (y + quiet) * scale, scale, scale);
                    }
                }
            }
        }
        return bmp;
    }

    private Button SmallButton(string text, int x, int y, int w, Color back, Color fore)
    {
        Button b = new Button();
        b.Text = text;
        b.Location = new Point(x, y);
        b.Size = new Size(w, 32);
        b.FlatStyle = FlatStyle.Flat;
        b.FlatAppearance.BorderColor = Color.FromArgb(30, 42, 54);
        b.BackColor = back;
        b.ForeColor = fore;
        return b;
    }
}
