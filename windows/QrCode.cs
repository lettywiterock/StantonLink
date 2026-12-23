using System;
using System.Collections.Generic;
using System.Text;

/**
 * 最小 QR 码编码器：Byte 模式，版本 1-6，纠错 M/L。
 *
 * 为什么自己写：外壳是 csc 单次编译的零依赖程序，引不进 NuGet 里的 QR 库；
 * 而面板地址只有 30 来个字符，用不到汉字/字母数字模式，版本 1-6 完全够
 * （V6-L 能塞 133 字节），连 V7 起才有的版本信息块都省了。
 *
 * 用法：bool[,] m = QrCode.Encode("http://192.168.1.100:28765/");
 * true = 黑块。渲染交给调用方放大 + 留 4 模块安静区（必须白底，别反色，
 * 不少扫码器不认反色码）。
 */
static class QrCode
{
    // 每个版本的分块参数（索引 0..5 对应版本 1..6）：
    // { 每块纠错码字, 第一组块数, 第一组数据码字, 第二组块数, 第二组数据码字 }
    static readonly int[,] EccM = {
        { 10, 1, 16, 0, 0 },
        { 16, 1, 28, 0, 0 },
        { 26, 1, 44, 0, 0 },
        { 18, 2, 32, 0, 0 },
        { 24, 2, 43, 0, 0 },
        { 16, 4, 27, 0, 0 },
    };
    static readonly int[,] EccL = {
        { 7, 1, 19, 0, 0 },
        { 10, 1, 34, 0, 0 },
        { 15, 1, 55, 0, 0 },
        { 20, 1, 80, 0, 0 },
        { 26, 1, 108, 0, 0 },
        { 18, 2, 68, 0, 0 },
    };
    // 对齐图案的中心坐标（版本 1 没有对齐图案）
    static readonly int[][] Align = {
        new int[0],
        new[] { 6, 18 },
        new[] { 6, 22 },
        new[] { 6, 26 },
        new[] { 6, 30 },
        new[] { 6, 34 },
    };

    /** 编成模块矩阵。优先纠错 M，放不下才退到 L */
    public static bool[,] Encode(string text)
    {
        byte[] data = Encoding.UTF8.GetBytes(text == null ? string.Empty : text);
        bool[,] m;
        if (TryEncode(data, false, out m)) return m;
        if (TryEncode(data, true, out m)) return m;
        throw new ArgumentException("内容太长，二维码放不下（" + data.Length + " 字节）");
    }

    static bool TryEncode(byte[] data, bool useL, out bool[,] matrix)
    {
        matrix = null;
        int ver = 0;
        int[] cfg = null;
        for (int v = 1; v <= 6; v++)
        {
            int[] c = new int[5];
            for (int k = 0; k < 5; k++)
            {
                c[k] = (useL ? EccL : EccM)[v - 1, k];
            }
            int cap = c[1] * c[2] + c[3] * c[4];
            // Byte 模式头：4 位模式 + 8 位长度（版本 1-9 都是 8 位）+ 数据
            if (4 + 8 + data.Length * 8 <= cap * 8)
            {
                ver = v;
                cfg = c;
                break;
            }
        }
        if (cfg == null) return false;

        byte[] words = BuildCodewords(data, cfg, useL);
        matrix = BuildMatrix(words, ver, useL);
        return true;
    }

    // ------------------------------------------------------------ 位流与分块

    static byte[] BuildCodewords(byte[] data, int[] cfg, bool useL)
    {
        int ecLen = cfg[0], g1b = cfg[1], g1d = cfg[2], g2b = cfg[3], g2d = cfg[4];
        int capacityBits = (g1b * g1d + g2b * g2d) * 8;

        List<bool> bits = new List<bool>(capacityBits + 8);
        AppendBits(bits, 0x4, 4);                 // 0100 = Byte 模式
        AppendBits(bits, data.Length, 8);         // 长度（版本 1-9 为 8 位）
        foreach (byte b in data)
        {
            AppendBits(bits, b, 8);
        }
        // 结束符 + 补齐到字节
        AppendBits(bits, 0, Math.Min(4, capacityBits - bits.Count));
        while (bits.Count % 8 != 0) bits.Add(false);
        // 填充码字 0xEC / 0x11 交替
        byte pad = 0xEC;
        while (bits.Count < capacityBits)
        {
            AppendBits(bits, pad, 8);
            pad = (byte)(pad == 0xEC ? 0x11 : 0xEC);
        }

        byte[] words = new byte[bits.Count / 8];
        for (int i = 0; i < bits.Count; i++)
        {
            if (bits[i]) words[i >> 3] |= (byte)(0x80 >> (i & 7));
        }

        // 切块 + 每块算纠错
        List<byte[]> dataBlocks = new List<byte[]>();
        int pos = 0;
        for (int i = 0; i < g1b; i++)
        {
            byte[] blk = new byte[g1d];
            Array.Copy(words, pos, blk, 0, g1d);
            pos += g1d;
            dataBlocks.Add(blk);
        }
        for (int i = 0; i < g2b; i++)
        {
            byte[] blk = new byte[g2d];
            Array.Copy(words, pos, blk, 0, g2d);
            pos += g2d;
            dataBlocks.Add(blk);
        }
        byte[] gen = GenPoly(ecLen);
        List<byte[]> eccBlocks = new List<byte[]>();
        foreach (byte[] blk in dataBlocks)
        {
            eccBlocks.Add(Remainder(blk, gen));
        }

        // 交错：先按列取各块数据码字，再按列取各块纠错码字
        List<byte> all = new List<byte>(words.Length + ecLen * dataBlocks.Count);
        int maxData = Math.Max(g1d, g2d);
        for (int i = 0; i < maxData; i++)
        {
            foreach (byte[] blk in dataBlocks)
            {
                if (i < blk.Length) all.Add(blk[i]);
            }
        }
        for (int i = 0; i < ecLen; i++)
        {
            foreach (byte[] ecc in eccBlocks)
            {
                all.Add(ecc[i]);
            }
        }
        return all.ToArray();
    }

    static void AppendBits(List<bool> bits, int value, int len)
    {
        for (int i = len - 1; i >= 0; i--)
        {
            bits.Add(((value >> i) & 1) != 0);
        }
    }

    // ------------------------------------------------------------ Reed-Solomon

    static byte GfMul(byte x, byte y)
    {
        // 俄罗斯农民乘法，模 0x11D（QR 用的 GF(256)，本原多项式 x^8+x^4+x^3+x^2+1）
        int z = 0;
        for (int i = 7; i >= 0; i--)
        {
            z = (z << 1) ^ (((z >> 7) & 1) * 0x11D);
            z ^= ((y >> i) & 1) * x;
        }
        return (byte)z;
    }

    /** 生成多项式系数（最高次隐式为 1） */
    static byte[] GenPoly(int degree)
    {
        byte[] g = new byte[degree];
        g[degree - 1] = 1;
        byte root = 1;
        for (int i = 0; i < degree; i++)
        {
            for (int j = 0; j < degree; j++)
            {
                g[j] = GfMul(g[j], root);
                if (j + 1 < degree)
                {
                    g[j] ^= g[j + 1];
                }
            }
            root = GfMul(root, 0x02);
        }
        return g;
    }

    static byte[] Remainder(byte[] data, byte[] gen)
    {
        int deg = gen.Length;
        byte[] rem = new byte[deg];
        foreach (byte b in data)
        {
            byte factor = (byte)(b ^ rem[0]);
            Array.Copy(rem, 1, rem, 0, deg - 1);
            rem[deg - 1] = 0;
            for (int i = 0; i < deg; i++)
            {
                rem[i] ^= GfMul(gen[i], factor);
            }
        }
        return rem;
    }

    // ------------------------------------------------------------ 矩阵

    static bool[,] BuildMatrix(byte[] codewords, int ver, bool useL)
    {
        int size = ver * 4 + 17;
        bool[,] mod = new bool[size, size];
        bool[,] fn = new bool[size, size];

        Action<int, int, bool> setFn = (x, y, dark) =>
        {
            if (x < 0 || y < 0 || x >= size || y >= size) return;
            mod[y, x] = dark;
            fn[y, x] = true;
        };

        // 定位图案 + 时机图案
        for (int i = 0; i < size; i++)
        {
            setFn(6, i, i % 2 == 0);
            setFn(i, 6, i % 2 == 0);
        }
        for (int i = 0; i < 3; i++)
        {
            int x = i == 0 ? 3 : (i == 1 ? size - 4 : 3);
            int y = i == 0 ? 3 : (i == 1 ? 3 : size - 4);
            for (int dy = -4; dy <= 4; dy++)
            {
                for (int dx = -4; dx <= 4; dx++)
                {
                    int dist = Math.Max(Math.Abs(dx), Math.Abs(dy));
                    setFn(x + dx, y + dy, dist != 2 && dist != 4);
                }
            }
        }
        // 对齐图案（跳过与三个定位图案重叠的位置）
        int[] centers = Align[ver - 1];
        for (int i = 0; i < centers.Length; i++)
        {
            for (int j = 0; j < centers.Length; j++)
            {
                int cx = centers[i], cy = centers[j];
                if ((cx == 6 && cy == 6) || (cx == 6 && cy == size - 7) || (cx == size - 7 && cy == 6))
                {
                    continue;
                }
                for (int dy = -2; dy <= 2; dy++)
                {
                    for (int dx = -2; dx <= 2; dx++)
                    {
                        setFn(cx + dx, cy + dy, Math.Max(Math.Abs(dx), Math.Abs(dy)) != 1);
                    }
                }
            }
        }
        // 先用掩码 0 占住格式信息区，把 fn 标记打上（后面每种掩码重画一次）
        DrawFormat(setFn, size, useL, 0);

        // 数据按两列一组、蛇形填进去（跳过第 6 列时机图案）
        int bitIndex = 0;
        int totalBits = codewords.Length * 8;
        for (int right = size - 1; right >= 1; right -= 2)
        {
            if (right == 6) right = 5;
            for (int vert = 0; vert < size; vert++)
            {
                for (int j = 0; j < 2; j++)
                {
                    int x = right - j;
                    bool upward = ((right + 1) & 2) == 0;
                    int y = upward ? size - 1 - vert : vert;
                    if (!fn[y, x] && bitIndex < totalBits)
                    {
                        mod[y, x] = ((codewords[bitIndex >> 3] >> (7 - (bitIndex & 7))) & 1) != 0;
                        bitIndex++;
                    }
                }
            }
        }

        // 8 种掩码里挑罚分最低的
        bool[,] best = null;
        int bestScore = int.MaxValue;
        for (int mask = 0; mask < 8; mask++)
        {
            bool[,] cand = (bool[,])mod.Clone();
            ApplyMask(cand, fn, mask);
            DrawFormat((x, y, dark) => { if (x >= 0 && y >= 0 && x < size && y < size) cand[y, x] = dark; }, size, useL, mask);
            int score = Penalty(cand);
            if (score < bestScore)
            {
                bestScore = score;
                best = cand;
            }
        }
        return best;
    }

    static void ApplyMask(bool[,] m, bool[,] fn, int mask)
    {
        int size = m.GetLength(0);
        for (int y = 0; y < size; y++)
        {
            for (int x = 0; x < size; x++)
            {
                if (fn[y, x]) continue;
                bool invert;
                switch (mask)
                {
                    case 0: invert = (x + y) % 2 == 0; break;
                    case 1: invert = y % 2 == 0; break;
                    case 2: invert = x % 3 == 0; break;
                    case 3: invert = (x + y) % 3 == 0; break;
                    case 4: invert = (x / 3 + y / 2) % 2 == 0; break;
                    case 5: invert = x * y % 2 + x * y % 3 == 0; break;
                    case 6: invert = (x * y % 2 + x * y % 3) % 2 == 0; break;
                    default: invert = ((x + y) % 2 + x * y % 3) % 2 == 0; break;
                }
                if (invert) m[y, x] = !m[y, x];
            }
        }
    }

    /** 格式信息：2 位纠错等级 + 3 位掩码，BCH(15,5) 后异或固定掩码 0x5412 */
    static void DrawFormat(Action<int, int, bool> setFn, int size, bool useL, int mask)
    {
        int eccBits = useL ? 1 : 0;         // L=01, M=00
        int data = (eccBits << 3) | mask;
        int rem = data;
        for (int i = 0; i < 10; i++)
        {
            rem = (rem << 1) ^ (((rem >> 9) & 1) * 0x537);
        }
        int bits = ((data << 10) | rem) ^ 0x5412;
        Func<int, bool> bit = i => ((bits >> i) & 1) != 0;

        // 第一份（左上，围着定位图案）
        for (int i = 0; i <= 5; i++) setFn(8, i, bit(i));
        setFn(8, 7, bit(6));
        setFn(8, 8, bit(7));
        setFn(7, 8, bit(8));
        for (int i = 9; i < 15; i++) setFn(14 - i, 8, bit(i));
        // 第二份（右上 + 左下）
        for (int i = 0; i < 8; i++) setFn(size - 1 - i, 8, bit(i));
        for (int i = 8; i < 15; i++) setFn(8, size - 15 + i, bit(i));

        // 固定黑模块
        setFn(8, size - 8, true);
    }

    /** 标准罚分：连续同色 / 2x2 同色 / 类定位图案 / 黑白比例 */
    static int Penalty(bool[,] m)
    {
        int size = m.GetLength(0);
        int result = 0;

        for (int y = 0; y < size; y++)
        {
            bool color = m[y, 0];
            int run = 1;
            for (int x = 1; x < size; x++)
            {
                if (m[y, x] == color)
                {
                    run++;
                    if (run == 5) result += 3;
                    else if (run > 5) result++;
                }
                else
                {
                    color = m[y, x];
                    run = 1;
                }
            }
        }
        for (int x = 0; x < size; x++)
        {
            bool color = m[0, x];
            int run = 1;
            for (int y = 1; y < size; y++)
            {
                if (m[y, x] == color)
                {
                    run++;
                    if (run == 5) result += 3;
                    else if (run > 5) result++;
                }
                else
                {
                    color = m[y, x];
                    run = 1;
                }
            }
        }
        for (int y = 0; y < size - 1; y++)
        {
            for (int x = 0; x < size - 1; x++)
            {
                bool c = m[y, x];
                if (c == m[y, x + 1] && c == m[y + 1, x] && c == m[y + 1, x + 1]) result += 3;
            }
        }
        // 10111010000 / 00001011101 这两种"像定位图案"的连续串
        int[] p1 = { 1, 0, 1, 1, 1, 0, 1, 0, 0, 0, 0 };
        int[] p2 = { 0, 0, 0, 0, 1, 0, 1, 1, 1, 0, 1 };
        for (int y = 0; y < size; y++)
        {
            for (int x = 0; x + 11 <= size; x++)
            {
                result += MatchAt(m, x, y, true, p1) + MatchAt(m, x, y, true, p2);
            }
        }
        for (int x = 0; x < size; x++)
        {
            for (int y = 0; y + 11 <= size; y++)
            {
                result += MatchAt(m, x, y, false, p1) + MatchAt(m, x, y, false, p2);
            }
        }

        int dark = 0;
        for (int y = 0; y < size; y++)
        {
            for (int x = 0; x < size; x++)
            {
                if (m[y, x]) dark++;
            }
        }
        int total = size * size;
        int k = (int)Math.Abs(dark * 20 - total * 10) / total;
        result += k * 10;
        return result;
    }

    static int MatchAt(bool[,] m, int x, int y, bool horizontal, int[] pattern)
    {
        for (int i = 0; i < pattern.Length; i++)
        {
            bool v = horizontal ? m[y, x + i] : m[y + i, x];
            if (v != (pattern[i] == 1)) return 0;
        }
        return 40;
    }
}
