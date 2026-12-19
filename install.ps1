# Установщик русификатора Elements Divided.
# Что делает: находит игру, показывает окно установщика и по кнопке «Установить»
# вписывает русский текст из папки translation в файлы перевода игры.
# Чего не делает: не выходит в интернет, ничего не скачивает, не запускает сторонних программ,
# не требует прав администратора, ничего не пишет в реестр, не добавляет автозапуск.
# Единственное, что запускается, — компилятор C#, встроенный в Windows (.NET Framework):
# через него PowerShell собирает код из раздела 2.
# Подробный разбор каждого шага — в файле SAFETY.md на странице проекта на GitHub.
param([string]$GameDir = "")
$ErrorActionPreference = "Stop"
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch {}
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$sub = "Elements_Data\StreamingAssets\aa\StandaloneWindows64"

# Есть ли в папке файлы перевода игры
function Test-Game([string]$dir) {
    if (-not $dir) { return $false }
    return Test-Path -LiteralPath (Join-Path $dir $sub)
}

# Поиск игры в Steam: путь к Steam берётся из реестра (только чтение),
# список библиотек из libraryfolders.vdf, имя папки игры из appmanifest_2805770.acf
function Find-SteamGame {
    $roots = @()
    foreach ($key in @(@("HKCU:\Software\Valve\Steam", "SteamPath"), @("HKLM:\SOFTWARE\WOW6432Node\Valve\Steam", "InstallPath"), @("HKLM:\SOFTWARE\Valve\Steam", "InstallPath"))) {
        try { $v = (Get-ItemProperty -LiteralPath $key[0] -Name $key[1] -ErrorAction Stop).($key[1]); if ($v) { $roots += ($v -replace "/", "\") } } catch {}
    }
    if (${env:ProgramFiles(x86)}) { $roots += (Join-Path ${env:ProgramFiles(x86)} "Steam") }
    $libs = @()
    foreach ($r in $roots) {
        $libs += $r
        $vdf = Join-Path $r "steamapps\libraryfolders.vdf"
        if (Test-Path -LiteralPath $vdf) {
            foreach ($m in [regex]::Matches((Get-Content -Raw -Encoding UTF8 -LiteralPath $vdf), '"path"\s+"([^"]+)"')) { $libs += ($m.Groups[1].Value -replace "\\\\", "\") }
        }
    }
    foreach ($lib in ($libs | Select-Object -Unique)) {
        $acf = Join-Path $lib "steamapps\appmanifest_2805770.acf"
        $name = "Elements Divided"
        if (Test-Path -LiteralPath $acf) {
            $m = [regex]::Match((Get-Content -Raw -Encoding UTF8 -LiteralPath $acf), '"installdir"\s+"([^"]+)"')
            if ($m.Success) { $name = $m.Groups[1].Value }
        }
        $dir = Join-Path $lib (Join-Path "steamapps\common" $name)
        if (Test-Game $dir) { return $dir }
    }
    return ""
}

# 1. Папка игры: выше по папкам от установщика, потом в Steam.
#    Если не нашлась, путь можно выбрать в окне кнопкой «Обзор…».
if (-not (Test-Game $GameDir)) {
    $GameDir = ""
    $d = Get-Item -LiteralPath $here
    while ($d) {
        if (Test-Game $d.FullName) { $GameDir = $d.FullName; break }
        $d = $d.Parent
    }
}
if (-not (Test-Game $GameDir)) { $GameDir = Find-SteamGame }

# 2. Код, который правит файлы перевода. Это C#: PowerShell собирает его встроенным в Windows
#    компилятором .NET (команда Add-Type в разделе 3). Временные файлы сборки появляются
#    в папке TEMP и сразу удаляются, готовый код живёт только в памяти до конца установки.
$source = @'
// Ядро установщика. Работает только с файлами перевода в папке игры, больше ничего не трогает.
// Читает таблицы строк игры, вписывает русский текст в испанскую таблицу, в остальных
// переименовывает пункт «Español» в «Русский», сохраняет контрольную сумму файла
// (игра её проверяет) и записывает файлы обратно.
using System;
using System.Collections.Generic;
using System.Drawing;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Windows.Forms;

namespace EDRu
{
    // Чтение и запись чисел и строк в двоичном формате файлов Unity.
    internal static class Bin
    {
        public static uint BeU32(byte[] b, int p) { return (uint)(b[p] << 24 | b[p + 1] << 16 | b[p + 2] << 8 | b[p + 3]); }
        public static ushort BeU16(byte[] b, int p) { return (ushort)(b[p] << 8 | b[p + 1]); }
        public static long BeI64(byte[] b, int p) { return (long)((ulong)BeU32(b, p) << 32 | BeU32(b, p + 4)); }
        public static int LeI32(byte[] b, int p) { return b[p] | b[p + 1] << 8 | b[p + 2] << 16 | b[p + 3] << 24; }
        public static long LeI64(byte[] b, int p) { return (long)((ulong)(uint)LeI32(b, p) | (ulong)(uint)LeI32(b, p + 4) << 32); }

        public static void BePutU32(Stream s, uint v) { s.WriteByte((byte)(v >> 24)); s.WriteByte((byte)(v >> 16)); s.WriteByte((byte)(v >> 8)); s.WriteByte((byte)v); }
        public static void BePutU16(Stream s, ushort v) { s.WriteByte((byte)(v >> 8)); s.WriteByte((byte)v); }
        public static void BePutI64(Stream s, long v) { BePutU32(s, (uint)((ulong)v >> 32)); BePutU32(s, (uint)v); }
        public static void BeSetI64(byte[] b, int p, long v) { for (int i = 7; i >= 0; i--) { b[p + i] = (byte)v; v >>= 8; } }
        public static void LePutI32(Stream s, int v) { s.WriteByte((byte)v); s.WriteByte((byte)(v >> 8)); s.WriteByte((byte)(v >> 16)); s.WriteByte((byte)(v >> 24)); }
        public static void LePutI64(Stream s, long v) { LePutI32(s, (int)v); LePutI32(s, (int)(v >> 32)); }
        public static void LeSetI64(byte[] b, int p, long v) { for (int i = 0; i < 8; i++) { b[p + i] = (byte)v; v >>= 8; } }
        public static void LeSetU32(byte[] b, int p, uint v) { for (int i = 0; i < 4; i++) { b[p + i] = (byte)v; v >>= 8; } }

        public static byte[] Sub(byte[] b, int p, int n)
        {
            if (p < 0 || n < 0 || p + n > b.Length) throw new InvalidDataException("выход за границы данных");
            byte[] r = new byte[n]; Buffer.BlockCopy(b, p, r, 0, n); return r;
        }
        public static string CStr(byte[] b, ref int p)
        {
            int s = p; while (b[p] != 0) p++;
            string r = Encoding.UTF8.GetString(b, s, p - s); p++; return r;
        }
        public static int Align(int p, int a) { return (p + a - 1) / a * a; }
        public static void Pad(Stream s, int a) { while (s.Length % a != 0) s.WriteByte(0); }
        public static bool Equal(byte[] a, byte[] b)
        {
            if (a.Length != b.Length) return false;
            for (int i = 0; i < a.Length; i++) if (a[i] != b[i]) return false;
            return true;
        }
    }

    // Контрольная сумма CRC32. Игра сверяет её с каталогом, поэтому после правки
    // она должна остаться прежней: Forge подбирает 12 служебных символов в отдельной строке таблицы.
    internal static class Crc
    {
        static readonly uint[] T = MakeTable();
        static uint[] MakeTable()
        {
            uint[] t = new uint[256];
            for (uint i = 0; i < 256; i++) { uint c = i; for (int k = 0; k < 8; k++) c = (c & 1) != 0 ? 0xEDB88320u ^ (c >> 1) : c >> 1; t[i] = c; }
            return t;
        }
        public static uint Of(byte[] d)
        {
            uint c = 0xFFFFFFFFu;
            for (int i = 0; i < d.Length; i++) c = T[(c ^ d[i]) & 0xFF] ^ (c >> 8);
            return c ^ 0xFFFFFFFFu;
        }
        static int HighBit(uint v) { int h = 31; while ((v >> h) == 0) h--; return h; }

        // Flips the low 4 bits of the 12 bytes at pos (they stay printable '@'..'O') until the CRC equals target.
        public static void Forge(byte[] d, int pos, int len, uint target)
        {
            int bits = len * 4;
            uint baseCrc = Of(d);
            uint[] cols = new uint[bits];
            for (int i = 0; i < bits; i++)
            {
                d[pos + i / 4] ^= (byte)(1 << (i % 4)); cols[i] = Of(d) ^ baseCrc; d[pos + i / 4] ^= (byte)(1 << (i % 4));
            }
            uint[] bv = new uint[32]; ulong[] bm = new ulong[32]; bool[] has = new bool[32];
            for (int i = 0; i < bits; i++)
            {
                uint v = cols[i]; ulong m = 1UL << i;
                while (v != 0)
                {
                    int h = HighBit(v);
                    if (has[h]) { v ^= bv[h]; m ^= bm[h]; }
                    else { has[h] = true; bv[h] = v; bm[h] = m; break; }
                }
            }
            uint w = target ^ baseCrc; ulong mm = 0;
            while (w != 0)
            {
                int h = HighBit(w);
                if (!has[h]) throw new InvalidDataException("не удалось подогнать контрольную сумму");
                w ^= bv[h]; mm ^= bm[h];
            }
            for (int i = 0; i < bits; i++) if (((mm >> i) & 1) != 0) d[pos + i / 4] ^= (byte)(1 << (i % 4));
            if (Of(d) != target) throw new InvalidDataException("контрольная сумма не сошлась");
        }
    }

    // Сжатие LZ4, которым упакованы файлы игры: распаковка и упаковка обратно.
    internal static class Lz4
    {
        public static byte[] Decompress(byte[] src, int off, int len, int outLen)
        {
            byte[] dst = new byte[outLen];
            int ip = off, end = off + len, op = 0;
            while (ip < end)
            {
                int token = src[ip++];
                int lit = token >> 4;
                if (lit == 15) { int b; do { b = src[ip++]; lit += b; } while (b == 255); }
                Buffer.BlockCopy(src, ip, dst, op, lit); ip += lit; op += lit;
                if (ip >= end) break;
                int dist = src[ip] | src[ip + 1] << 8; ip += 2;
                int ml = token & 15;
                if (ml == 15) { int b; do { b = src[ip++]; ml += b; } while (b == 255); }
                ml += 4;
                int m = op - dist;
                if (dist == 0 || m < 0) throw new InvalidDataException("повреждённый блок LZ4");
                for (int i = 0; i < ml; i++) dst[op++] = dst[m++];
            }
            if (op != outLen) throw new InvalidDataException("неверный размер блока LZ4");
            return dst;
        }

        static void PutLen(Stream s, int n) { n -= 15; while (n >= 255) { s.WriteByte(255); n -= 255; } s.WriteByte((byte)n); }
        static uint U32(byte[] b, int p) { return (uint)(b[p] | b[p + 1] << 8 | b[p + 2] << 16 | b[p + 3] << 24); }

        public static byte[] Compress(byte[] src)
        {
            int n = src.Length;
            MemoryStream o = new MemoryStream(n + n / 255 + 32);
            int[] table = new int[1 << 16];
            for (int i = 0; i < table.Length; i++) table[i] = -1;
            int anchor = 0, ip = 0, mfLimit = n - 12, matchLimit = n - 5;
            while (ip < mfLimit)
            {
                uint seq = U32(src, ip);
                int h = (int)((seq * 2654435761u) >> 16);
                int r = table[h]; table[h] = ip;
                if (r >= 0 && ip - r <= 65535 && U32(src, r) == seq)
                {
                    int ml = 4;
                    while (ip + ml < matchLimit && src[r + ml] == src[ip + ml]) ml++;
                    int lit = ip - anchor;
                    o.WriteByte((byte)((Math.Min(lit, 15) << 4) | Math.Min(ml - 4, 15)));
                    if (lit >= 15) PutLen(o, lit);
                    o.Write(src, anchor, lit);
                    int dist = ip - r; o.WriteByte((byte)dist); o.WriteByte((byte)(dist >> 8));
                    if (ml - 4 >= 15) PutLen(o, ml - 4);
                    ip += ml; anchor = ip;
                    continue;
                }
                ip++;
            }
            int last = n - anchor;
            o.WriteByte((byte)(Math.Min(last, 15) << 4));
            if (last >= 15) PutLen(o, last);
            o.Write(src, anchor, last);
            return o.ToArray();
        }
    }

    // Контейнер UnityFS (файл .bundle): заголовок, таблица блоков, сжатые данные.
    internal class Bundle
    {
        public uint Version, Flags, NodeFlags;
        public string UnityVer, UnityRev, NodeName;
        public byte[] Hash, Data;

        static byte[] Unpack(byte[] f, int p, int c, int u, int kind)
        {
            if (kind == 0) { if (c != u) throw new InvalidDataException("неверный размер блока"); return Bin.Sub(f, p, c); }
            if (kind == 2 || kind == 3) return Lz4.Decompress(f, p, c, u);
            throw new InvalidDataException("неподдерживаемое сжатие: " + kind);
        }

        public static Bundle Read(byte[] f)
        {
            int p = 0;
            if (Bin.CStr(f, ref p) != "UnityFS") throw new InvalidDataException("это не UnityFS");
            Bundle b = new Bundle();
            b.Version = Bin.BeU32(f, p); p += 4;
            b.UnityVer = Bin.CStr(f, ref p); b.UnityRev = Bin.CStr(f, ref p);
            p += 8;
            int cbi = (int)Bin.BeU32(f, p); p += 4;
            int ubi = (int)Bin.BeU32(f, p); p += 4;
            b.Flags = Bin.BeU32(f, p); p += 4;
            if (b.Version >= 7) p = Bin.Align(p, 16);
            if ((b.Flags & 0x80) != 0) throw new InvalidDataException("неподдерживаемая раскладка бандла");
            byte[] bi = Unpack(f, p, cbi, ubi, (int)(b.Flags & 0x3F)); p += cbi;
            b.Hash = Bin.Sub(bi, 0, 16);
            int q = 16;
            int nBlocks = (int)Bin.BeU32(bi, q); q += 4;
            int[] bu = new int[nBlocks], bc = new int[nBlocks], bf = new int[nBlocks];
            for (int i = 0; i < nBlocks; i++) { bu[i] = (int)Bin.BeU32(bi, q); bc[i] = (int)Bin.BeU32(bi, q + 4); bf[i] = Bin.BeU16(bi, q + 8); q += 10; }
            if (Bin.BeU32(bi, q) != 1) throw new InvalidDataException("ожидался один файл в бандле"); q += 4;
            long nOff = Bin.BeI64(bi, q), nSize = Bin.BeI64(bi, q + 8); q += 16;
            b.NodeFlags = Bin.BeU32(bi, q); q += 4;
            b.NodeName = Bin.CStr(bi, ref q);
            if ((b.Flags & 0x200) != 0) p = Bin.Align(p, 16);
            MemoryStream ms = new MemoryStream();
            for (int i = 0; i < nBlocks; i++) { byte[] c = Unpack(f, p, bc[i], bu[i], bf[i] & 0x3F); ms.Write(c, 0, c.Length); p += bc[i]; }
            b.Data = ms.ToArray();
            if (nOff != 0 || nSize != b.Data.Length) throw new InvalidDataException("неожиданная структура бандла");
            return b;
        }

        public byte[] Write(byte[] data)
        {
            MemoryStream body = new MemoryStream();
            List<int[]> blocks = new List<int[]>();
            for (int i = 0; i < data.Length; i += 131072)
            {
                byte[] chunk = Bin.Sub(data, i, Math.Min(131072, data.Length - i));
                byte[] c = Lz4.Compress(chunk);
                blocks.Add(new int[] { chunk.Length, c.Length });
                body.Write(c, 0, c.Length);
            }
            MemoryStream bi = new MemoryStream();
            bi.Write(Hash, 0, 16);
            Bin.BePutU32(bi, (uint)blocks.Count);
            foreach (int[] bl in blocks) { Bin.BePutU32(bi, (uint)bl[0]); Bin.BePutU32(bi, (uint)bl[1]); Bin.BePutU16(bi, 3); }
            Bin.BePutU32(bi, 1); Bin.BePutI64(bi, 0); Bin.BePutI64(bi, data.Length); Bin.BePutU32(bi, NodeFlags);
            byte[] nm = Encoding.UTF8.GetBytes(NodeName); bi.Write(nm, 0, nm.Length); bi.WriteByte(0);
            byte[] ubi = bi.ToArray(), cbi = Lz4.Compress(ubi);

            MemoryStream h = new MemoryStream();
            byte[] s = Encoding.UTF8.GetBytes("UnityFS"); h.Write(s, 0, s.Length); h.WriteByte(0);
            Bin.BePutU32(h, Version);
            s = Encoding.UTF8.GetBytes(UnityVer); h.Write(s, 0, s.Length); h.WriteByte(0);
            s = Encoding.UTF8.GetBytes(UnityRev); h.Write(s, 0, s.Length); h.WriteByte(0);
            int hLen = (int)h.Length + 20;
            int pad1 = Version >= 7 ? (16 - hLen % 16) % 16 : 0;
            int pad2 = (Flags & 0x200) != 0 ? (16 - (hLen + pad1 + cbi.Length) % 16) % 16 : 0;
            Bin.BePutI64(h, hLen + pad1 + cbi.Length + pad2 + body.Length);
            Bin.BePutU32(h, (uint)cbi.Length); Bin.BePutU32(h, (uint)ubi.Length); Bin.BePutU32(h, Flags);
            h.Write(new byte[pad1], 0, pad1); h.Write(cbi, 0, cbi.Length); h.Write(new byte[pad2], 0, pad2);
            body.WriteTo(h);
            return h.ToArray();
        }
    }

    internal class SerializedObject { public long PathId, Start; public int Size, ClassId, FieldPos; }

    // Внутренний файл Unity со списком объектов. Здесь заменяется объект с таблицей строк.
    internal static class Serialized
    {
        public static List<SerializedObject> Objects(byte[] d, out int dataOffset)
        {
            uint ver = Bin.BeU32(d, 8);
            if (ver != 22 && ver != 23) throw new InvalidDataException("неожиданная версия формата: " + ver);
            if (d[16] != 0) throw new InvalidDataException("неожиданный порядок байт");
            if (Bin.BeI64(d, 24) != d.Length) throw new InvalidDataException("неверный размер файла");
            dataOffset = (int)Bin.BeI64(d, 32);
            int p = 48;
            Bin.CStr(d, ref p);
            p += 4;
            bool tree = d[p++] != 0;
            int nTypes = Bin.LeI32(d, p); p += 4;
            int[] cls = new int[nTypes];
            for (int t = 0; t < nTypes; t++)
            {
                cls[t] = Bin.LeI32(d, p); p += 4;
                p += 1 + 2;
                if (cls[t] == 114) p += 16;
                p += 16;
                if (tree)
                {
                    // С версии 23 (Unity 6) описание типа лежит одним блоком: хэш, размер блока, сам блок.
                    if (ver >= 23) { p += 16; int size = Bin.LeI32(d, p); p += 4 + size; }
                    else { int nNodes = Bin.LeI32(d, p), strLen = Bin.LeI32(d, p + 4); p += 8 + nNodes * 32 + strLen; }
                    int nDeps = Bin.LeI32(d, p); p += 4 + nDeps * 4;
                }
            }
            int nObj = Bin.LeI32(d, p); p += 4;
            List<SerializedObject> list = new List<SerializedObject>();
            for (int i = 0; i < nObj; i++)
            {
                p = Bin.Align(p, 4);
                SerializedObject o = new SerializedObject();
                o.PathId = Bin.LeI64(d, p); p += 8;
                o.FieldPos = p;
                o.Start = Bin.LeI64(d, p); p += 8;
                o.Size = Bin.LeI32(d, p); p += 4;
                int typeId = Bin.LeI32(d, p); p += 4;
                o.ClassId = cls[typeId];
                if (o.Start < 0 || o.Size < 0 || dataOffset + o.Start + o.Size > d.Length) throw new InvalidDataException("неверная таблица объектов");
                list.Add(o);
            }
            return list;
        }

        // Puts newRaw in place of the object `target` and lays the objects out again on 16-byte boundaries.
        public static byte[] Replace(byte[] d, int dataOffset, List<SerializedObject> objs, SerializedObject target, byte[] newRaw, out long newStart)
        {
            List<SerializedObject> sorted = new List<SerializedObject>(objs);
            sorted.Sort(delegate (SerializedObject a, SerializedObject b) { return a.Start.CompareTo(b.Start); });
            byte[] meta = Bin.Sub(d, 0, dataOffset);
            MemoryStream body = new MemoryStream();
            long check = 0;
            newStart = -1;
            foreach (SerializedObject o in sorted)
            {
                check = (check + 15) / 16 * 16;
                if (check != o.Start) throw new InvalidDataException("неожиданная раскладка объектов");
                check += o.Size;
                byte[] raw = o == target ? newRaw : Bin.Sub(d, dataOffset + (int)o.Start, o.Size);
                Bin.Pad(body, 16);
                if (o == target) newStart = body.Length;
                Bin.LeSetI64(meta, o.FieldPos, body.Length);
                Bin.LeSetU32(meta, o.FieldPos + 8, (uint)raw.Length);
                body.Write(raw, 0, raw.Length);
            }
            int tail = d.Length - dataOffset - (int)check;
            if (tail < 0 || tail >= 16) throw new InvalidDataException("неожиданный хвост файла");
            for (int i = d.Length - tail; i < d.Length; i++) if (d[i] != 0) throw new InvalidDataException("неожиданный хвост файла");
            byte[] r = new byte[meta.Length + body.Length + tail];
            Buffer.BlockCopy(meta, 0, r, 0, meta.Length);
            body.ToArray().CopyTo(r, meta.Length);
            Bin.BeSetI64(r, 24, r.Length);
            return r;
        }
    }

    internal class Row { public long Id; public string Text; public byte[] Meta; }

    // Таблица строк: id строки и её текст.
    internal class StringTable
    {
        public byte[] Prefix, Suffix;
        public List<Row> Rows = new List<Row>();

        static int SkipString(byte[] d, int p) { int n = Bin.LeI32(d, p); if (n < 0 || p + 4 + n > d.Length) throw new InvalidDataException("неверная строка"); return Bin.Align(p + 4 + n, 4); }

        public static StringTable Parse(byte[] d)
        {
            int p = 12;
            p = Bin.Align(p + 1, 4);
            p += 12;
            p = SkipString(d, p);
            p = SkipString(d, p);
            p += 12;
            int nMeta = Bin.LeI32(d, p); p += 4 + nMeta * 8;
            StringTable t = new StringTable();
            t.Prefix = Bin.Sub(d, 0, p);
            int n = Bin.LeI32(d, p); p += 4;
            if (n < 0 || n > 200000) throw new InvalidDataException("неверное число строк");
            for (int i = 0; i < n; i++)
            {
                Row r = new Row();
                r.Id = Bin.LeI64(d, p); p += 8;
                int len = Bin.LeI32(d, p); p += 4;
                if (len < 0 || p + len > d.Length) throw new InvalidDataException("неверная строка");
                r.Text = Encoding.UTF8.GetString(d, p, len); p = Bin.Align(p + len, 4);
                int m = Bin.LeI32(d, p);
                if (m < 0 || m > 10000) throw new InvalidDataException("неверные метаданные");
                r.Meta = Bin.Sub(d, p, 4 + m * 8); p += 4 + m * 8;
                t.Rows.Add(r);
            }
            t.Suffix = Bin.Sub(d, p, d.Length - p);
            return t;
        }

        public byte[] Build(out int nonceOffset)
        {
            MemoryStream s = new MemoryStream();
            s.Write(Prefix, 0, Prefix.Length);
            Bin.LePutI32(s, Rows.Count);
            nonceOffset = -1;
            foreach (Row r in Rows)
            {
                Bin.LePutI64(s, r.Id);
                byte[] b = Encoding.UTF8.GetBytes(r.Text);
                Bin.LePutI32(s, b.Length);
                if (r.Id == Patcher.NonceId) nonceOffset = (int)s.Length;
                s.Write(b, 0, b.Length);
                Bin.Pad(s, 4);
                s.Write(r.Meta, 0, r.Meta.Length);
            }
            s.Write(Suffix, 0, Suffix.Length);
            return s.ToArray();
        }

        public Row Find(long id) { foreach (Row r in Rows) if (r.Id == id) return r; return null; }
    }

    // Перевод: папка translation, в ней .txt-файлы по темам (меню, настройки, приёмы и так далее).
    // В каждом файле строки вида номер<TAB>текст, строки с # — комментарии и английский оригинал.
    internal class Translation
    {
        public Dictionary<long, string> Texts = new Dictionary<long, string>();
        public long LangNameId; public string LangName = "Русский", Version = "?", Build = "?";

        static string Unescape(string s)
        {
            StringBuilder b = new StringBuilder(s.Length);
            for (int i = 0; i < s.Length; i++)
            {
                if (s[i] != '\\' || i + 1 >= s.Length) { b.Append(s[i]); continue; }
                char c = s[++i];
                b.Append(c == 'n' ? '\n' : c == 'r' ? '\r' : c == 't' ? '\t' : c);
            }
            return b.ToString();
        }

        public static Translation Load(string dir)
        {
            if (!Directory.Exists(dir))
                throw new InvalidDataException("рядом с установщиком нет папки translation. Распакуй архив целиком");
            Translation t = new Translation();
            Dictionary<long, string> where = new Dictionary<long, string>();
            List<string> files = new List<string>(Directory.GetFiles(dir, "*.txt", SearchOption.AllDirectories));
            files.Sort(StringComparer.Ordinal);
            foreach (string path in files)
            {
                string name = path.Substring(dir.Length).TrimStart('\\', '/');
                string[] lines = File.ReadAllLines(path, Encoding.UTF8);
                for (int n = 0; n < lines.Length; n++)
                {
                    string line = lines[n];
                    if (line.Length == 0 || line[0] == '#') continue;
                    string at = name + ", строка " + (n + 1);
                    string[] f = line.Split(new char[] { '\t' }, 3);
                    if (f[0] == "@version" && f.Length > 1) t.Version = f[1];
                    else if (f[0] == "@build" && f.Length > 1) t.Build = f[1];
                    else if (f[0] == "@langname" && f.Length > 2) { t.LangNameId = long.Parse(f[1]); t.LangName = f[2]; }
                    else
                    {
                        long id;
                        if (f.Length < 2 || !long.TryParse(f[0], out id))
                            throw new InvalidDataException(at + ": ожидается номер, табуляция и текст");
                        if (where.ContainsKey(id))
                            throw new InvalidDataException(at + ": номер " + id + " уже есть в " + where[id]);
                        where[id] = at;
                        t.Texts[id] = Unescape(line.Substring(f[0].Length + 1));
                    }
                }
            }
            if (t.Texts.Count == 0 || t.LangNameId == 0) throw new InvalidDataException("перевод пустой или повреждён");
            return t;
        }
    }

    public static class Patcher
    {
        public const long NonceId = 1;
        const int NonceLen = 12;

        class Job { public string Path, Name; public byte[] Output; public bool Already; public string Error; }

        // Куда писать сообщения и прогресс. Окно подставляет сюда свои обработчики.
        public static Action<string> Log;
        public static Action<int, int> Progress;
        static void Say(string s) { if (Log != null) Log(s); else Console.WriteLine(s); }
        static void Step(int value, int max) { if (Progress != null) Progress(value, max); }

        static StringTable ReadTable(byte[] file, out Bundle bundle, out List<SerializedObject> objs, out SerializedObject table, out int dataOffset)
        {
            bundle = Bundle.Read(file);
            objs = Serialized.Objects(bundle.Data, out dataOffset);
            table = null;
            foreach (SerializedObject o in objs)
                if (o.ClassId == 114) { if (table != null) throw new InvalidDataException("в файле несколько таблиц"); table = o; }
            if (table == null) throw new InvalidDataException("таблица строк не найдена");
            byte[] raw = Bin.Sub(bundle.Data, dataOffset + (int)table.Start, table.Size);
            StringTable t = StringTable.Parse(raw);
            int dummy;
            if (!Bin.Equal(t.Build(out dummy), raw)) throw new InvalidDataException("формат таблицы изменился, патчер нужно обновить");
            return t;
        }

        static bool Contains(byte[] hay, uint crc)
        {
            byte b0 = (byte)crc, b1 = (byte)(crc >> 8), b2 = (byte)(crc >> 16), b3 = (byte)(crc >> 24);
            for (int i = 0; i + 3 < hay.Length; i++)
                if (hay[i] == b0 && hay[i + 1] == b1 && hay[i + 2] == b2 && hay[i + 3] == b3) return true;
            return false;
        }

        // Правка одной таблицы: проверить, что файл оригинальный, заменить строки,
        // вернуть прежнюю контрольную сумму, упаковать и проверить результат.
        static void Patch(Job job, byte[] catalog, Translation tr, Dictionary<long, string> english, List<long> englishOrder, bool spanish)
        {
            byte[] file = File.ReadAllBytes(job.Path);
            Bundle bundle; List<SerializedObject> objs; SerializedObject obj; int dataOffset;
            StringTable t = ReadTable(file, out bundle, out objs, out obj, out dataOffset);
            if (t.Find(NonceId) != null) { job.Already = true; return; }
            uint crc = Crc.Of(bundle.Data);
            if (!Contains(catalog, crc)) throw new InvalidDataException("файл не совпадает с тем, что ждёт игра. Проверь целостность файлов в Steam и запусти снова");

            if (spanish)
            {
                Dictionary<long, bool> seen = new Dictionary<long, bool>();
                foreach (Row r in t.Rows)
                {
                    seen[r.Id] = true;
                    string s;
                    if (tr.Texts.TryGetValue(r.Id, out s)) r.Text = s;
                    else if (english.TryGetValue(r.Id, out s)) r.Text = s;
                }
                foreach (long id in englishOrder)
                {
                    if (seen.ContainsKey(id)) continue;
                    string s;
                    if (!tr.Texts.TryGetValue(id, out s)) s = english[id];
                    Row r = new Row(); r.Id = id; r.Text = s; r.Meta = new byte[4]; t.Rows.Add(r);
                }
            }
            else
            {
                Row r = t.Find(tr.LangNameId);
                if (r == null) throw new InvalidDataException("в таблице нет пункта с названием языка");
                r.Text = tr.LangName;
            }
            Row nonce = new Row(); nonce.Id = NonceId; nonce.Text = new string('@', NonceLen); nonce.Meta = new byte[4];
            t.Rows.Add(nonce);

            int nonceOffset;
            byte[] newRaw = t.Build(out nonceOffset);
            long newStart;
            byte[] cab = Serialized.Replace(bundle.Data, dataOffset, objs, obj, newRaw, out newStart);
            Crc.Forge(cab, dataOffset + (int)newStart + nonceOffset, NonceLen, crc);
            byte[] output = bundle.Write(cab);

            Bundle check = Bundle.Read(output);
            if (!Bin.Equal(check.Data, cab) || Crc.Of(check.Data) != crc) throw new InvalidDataException("самопроверка не прошла");
            job.Output = output;
        }

        // Точка входа: находит файлы перевода в папке игры и правит их.
        // Записывает только файлы localization-string-tables-*.bundle; временный файл .rutmp удаляется сразу.
        public static int Run(string gameDir, string dataPath)
        {
            Translation tr = Translation.Load(dataPath);
            Say("Русификатор Elements Divided, версия " + tr.Version + " (под сборку игры от " + tr.Build + ")");
            string aa = Path.Combine(Path.Combine(Path.Combine(gameDir, "Elements_Data"), "StreamingAssets"), "aa");
            string dir = Path.Combine(aa, "StandaloneWindows64");
            string catalogPath = Path.Combine(aa, "catalog.bin");
            if (!Directory.Exists(dir) || !File.Exists(catalogPath)) { Say("Ошибка: в папке нет файлов игры: " + gameDir); return 1; }
            byte[] catalog = File.ReadAllBytes(catalogPath);

            List<Job> jobs = new List<Job>();
            Job es = null, en = null;
            foreach (string f in Directory.GetFiles(dir, "localization-string-tables-*.bundle"))
            {
                Job j = new Job(); j.Path = f; j.Name = Path.GetFileName(f);
                if (j.Name.StartsWith("localization-string-tables-spanish(es)")) es = j;
                else if (j.Name.StartsWith("localization-string-tables-english(en)")) en = j;
                jobs.Add(j);
            }
            if (es == null || en == null) { Say("Ошибка: не нашёл таблицы испанского и английского языков"); return 1; }

            Dictionary<long, string> english = new Dictionary<long, string>();
            List<long> englishOrder = new List<long>();
            try
            {
                Bundle b; List<SerializedObject> o; SerializedObject x; int off;
                foreach (Row r in ReadTable(File.ReadAllBytes(en.Path), out b, out o, out x, out off).Rows)
                    if (r.Id != NonceId) { english[r.Id] = r.Text; englishOrder.Add(r.Id); }
            }
            catch (Exception ex) { Say("Ошибка: не смог прочитать английскую таблицу: " + ex.Message); return 1; }

            int step = 0, total = jobs.Count * 2;
            foreach (Job j in jobs)
            {
                try { Patch(j, catalog, tr, english, englishOrder, j == es); }
                catch (Exception ex) { j.Error = ex.Message; }
                Step(++step, total);
            }
            if (es.Error != null)
            {
                Say("Ошибка в основной таблице перевода: " + es.Error);
                Say("Ничего не изменено.");
                return 1;
            }

            int written = 0, failed = 0;
            foreach (Job j in jobs)
            {
                Step(++step, total);
                if (j.Already) { Say("  уже установлено: " + j.Name); continue; }
                if (j.Error != null) { Say("  пропущено: " + j.Name + " — " + j.Error); failed++; continue; }
                try
                {
                    string tmp = j.Path + ".rutmp";
                    File.WriteAllBytes(tmp, j.Output);
                    File.Copy(tmp, j.Path, true);
                    File.Delete(tmp);
                    Say("  готово: " + j.Name);
                    written++;
                }
                catch (UnauthorizedAccessException) { Say("  нет доступа к " + j.Name + ". Запусти установку от имени администратора"); failed++; }
                catch (IOException ex) { Say("  не смог записать " + j.Name + ": " + ex.Message + ". Закрой игру и запусти снова"); failed++; }
            }
            Say("");
            if (written == 0 && failed == 0) Say("Русификатор уже установлен. Чтобы поставить новую версию, проверь целостность файлов в Steam и запусти снова.");
            else if (failed == 0) Say("Готово. В игре: меню паузы → Settings → Game → Language → Русский.");
            else Say("Установлено с ошибками, см. выше.");
            return failed == 0 ? 0 : 1;
        }
    }
    // ===== Окно установщика =====
    // Обычное окно Windows Forms: путь к игре, кнопки «Обзор…» и «Установить», прогресс и журнал.
    // Установка идёт в отдельном потоке, чтобы окно не зависало. Всё, что пишется в журнал,
    // дублируется в консоль.
    public class Window : Form
    {
        // Единственный вызов системной функции: сказать Windows, что окно само учитывает
        // масштаб экрана. Без этого на мониторах с масштабом 125–200% текст в окне мыльный.
        [DllImport("user32.dll")] static extern bool SetProcessDPIAware();

        const string Sub = "Elements_Data\\StreamingAssets\\aa\\StandaloneWindows64";
        readonly string dataPath;
        readonly TextBox pathBox = new TextBox();
        readonly Button browse = new Button();
        readonly Button install = new Button();
        readonly Label status = new Label();
        readonly ProgressBar bar = new ProgressBar();
        readonly TextBox log = new TextBox();
        bool running, finished;
        string lastLine = "";

        public static void Open(string gameDir, string dataPath)
        {
            try { SetProcessDPIAware(); } catch { }
            Application.EnableVisualStyles();
            Application.Run(new Window(gameDir, dataPath));
        }

        Window(string gameDir, string dataPath)
        {
            this.dataPath = dataPath;
            Translation tr = Translation.Load(dataPath);
            Text = "Русификатор Elements Divided " + tr.Version;
            Font = new Font("Segoe UI", 9F);
            AutoScaleDimensions = new SizeF(96F, 96F);
            AutoScaleMode = AutoScaleMode.Dpi;
            ClientSize = new Size(560, 336);
            FormBorderStyle = FormBorderStyle.FixedDialog;
            MaximizeBox = false;
            StartPosition = FormStartPosition.CenterScreen;

            Label caption = new Label();
            caption.Text = "Папка игры:";
            caption.SetBounds(16, 14, 528, 20);
            pathBox.SetBounds(16, 38, 432, 25);
            pathBox.Text = gameDir;
            browse.Text = "Обзор…";
            browse.SetBounds(456, 37, 88, 27);
            status.SetBounds(16, 74, 528, 50);
            bar.SetBounds(16, 128, 528, 18);
            log.Multiline = true;
            log.ReadOnly = true;
            log.ScrollBars = ScrollBars.Vertical;
            log.SetBounds(16, 156, 528, 124);
            install.Text = "Установить";
            install.SetBounds(404, 292, 140, 30);
            Controls.AddRange(new Control[] { caption, pathBox, browse, status, bar, log, install });
            AcceptButton = install;

            pathBox.TextChanged += (s, e) => Check();
            browse.Click += (s, e) => Browse();
            install.Click += (s, e) => { if (finished) Close(); else Install(); };
            FormClosing += (s, e) => { if (running) e.Cancel = true; };
            Shown += (s, e) => { if (install.Enabled) install.Focus(); };
            Check();
        }

        // Найти папку игры: указанная папка или одна из папок выше неё
        static string FindRoot(string dir)
        {
            try
            {
                DirectoryInfo d = new DirectoryInfo(dir.Trim().Trim('"'));
                while (d != null)
                {
                    if (Directory.Exists(Path.Combine(d.FullName, Sub))) return d.FullName;
                    d = d.Parent;
                }
            }
            catch { }
            return null;
        }

        void SetStatus(string text, Color color) { status.Text = text; status.ForeColor = color; }

        // Проверить путь в поле и включить или выключить кнопку «Установить»
        void Check()
        {
            if (running || finished) return;
            string root = FindRoot(pathBox.Text);
            install.Enabled = root != null;
            if (root != null)
                SetStatus("Игра найдена. Закрой её, если она запущена, и нажми «Установить».", SystemColors.ControlText);
            else if (pathBox.Text.Trim().Length == 0)
                SetStatus("Не нашёл игру в Steam. Нажми «Обзор…» и выбери папку Elements Divided.\nГде она: Steam → Библиотека → Elements Divided → ПКМ → Управление → Просмотреть локальные файлы.", SystemColors.ControlText);
            else
                SetStatus("В этой папке нет игры. Выбери папку Elements Divided.", Color.Firebrick);
        }

        void Browse()
        {
            using (FolderBrowserDialog dlg = new FolderBrowserDialog())
            {
                dlg.Description = "Выбери папку игры Elements Divided";
                dlg.ShowNewFolderButton = false;
                string root = FindRoot(pathBox.Text);
                if (root != null) dlg.SelectedPath = root;
                if (dlg.ShowDialog(this) != DialogResult.OK) return;
                root = FindRoot(dlg.SelectedPath);
                pathBox.Text = root != null ? root : dlg.SelectedPath;
            }
        }

        void AddLine(string s)
        {
            Console.WriteLine(s);
            if (s.Trim().Length > 0) lastLine = s.Trim();
            log.AppendText(s + Environment.NewLine);
        }

        void Install()
        {
            string root = FindRoot(pathBox.Text);
            if (root == null) return;
            pathBox.Text = root;
            running = true;
            install.Enabled = false;
            browse.Enabled = false;
            pathBox.ReadOnly = true;
            log.Clear();
            bar.Value = 0;
            SetStatus("Устанавливаю…", SystemColors.ControlText);
            Patcher.Log = s => BeginInvoke((Action)(() => AddLine(s)));
            Patcher.Progress = (value, max) => BeginInvoke((Action)(() => { bar.Maximum = max; bar.Value = Math.Min(value, max); }));
            Thread worker = new Thread(() =>
            {
                int code;
                try { code = Patcher.Run(root, dataPath); }
                catch (Exception ex) { Patcher.Log("Ошибка: " + ex.Message); code = 1; }
                BeginInvoke((Action)(() => Finish(code)));
            });
            worker.IsBackground = true;
            worker.Start();
        }

        void Finish(int code)
        {
            running = false;
            if (code == 0)
            {
                finished = true;
                bar.Value = bar.Maximum;
                SetStatus(lastLine, Color.ForestGreen);
                install.Text = "Закрыть";
                install.Enabled = true;
                install.Focus();
            }
            else
            {
                SetStatus(lastLine, Color.Firebrick);
                browse.Enabled = true;
                pathBox.ReadOnly = false;
                install.Enabled = FindRoot(pathBox.Text) != null;
            }
        }
    }
    // ===== Конец окна установщика =====
}
'@

# 3. Запуск: собрать код из раздела 2 и открыть окно установщика
Write-Host "Открываю окно установщика. Это окно закроется само, когда закроешь установщик."
try {
    Add-Type -AssemblyName System.Windows.Forms, System.Drawing
    Add-Type -TypeDefinition $source -Language CSharp -ReferencedAssemblies System.Windows.Forms, System.Drawing -IgnoreWarnings
    [EDRu.Window]::Open($GameDir, (Join-Path $here "translation"))
} catch {
    $e = $_.Exception; while ($e.InnerException) { $e = $e.InnerException }
    $msg = "Ошибка: " + $e.Message
    Write-Host $msg
    try { [System.Windows.Forms.MessageBox]::Show($msg, "Русификатор Elements Divided") | Out-Null } catch {}
    exit 1
}
