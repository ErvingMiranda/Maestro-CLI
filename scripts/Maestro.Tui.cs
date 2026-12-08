using System;
using System.Collections.Generic;
using System.Globalization;
using System.Runtime.InteropServices;
using System.Text;

namespace Maestro
{
    // Celdas con estilo y volcado por diferencias: cada cuadro es una sola escritura y solo reescribe filas cambiadas.
    public sealed class TuiCanvas
    {
        public static string Ellipsis = "…";
        public readonly int Width;
        public readonly int Height;
        readonly string[] cells;
        readonly byte[] styles;
        string[] lastCells;
        byte[] lastStyles;

        public TuiCanvas(int width, int height)
        {
            Width = Math.Max(1, width);
            Height = Math.Max(1, height);
            cells = new string[Width * Height];
            styles = new byte[Width * Height];
            Clear(0);
        }

        public void Clear(byte style) { Fill(0, 0, Width, Height, style); }

        public void Invalidate() { lastCells = null; lastStyles = null; }

        public void Fill(int x, int y, int w, int h, byte style)
        {
            for (int row = Math.Max(0, y); row < Math.Min(Height, y + h); row++)
                for (int col = Math.Max(0, x); col < Math.Min(Width, x + w); col++)
                {
                    cells[row * Width + col] = " ";
                    styles[row * Width + col] = style;
                }
        }

        // Cambia el estilo sin tocar el texto: barras de seleccion sobre contenido ya escrito.
        public void Paint(int x, int y, int w, byte style)
        {
            if (y < 0 || y >= Height) return;
            for (int col = Math.Max(0, x); col < Math.Min(Width, x + w); col++) styles[y * Width + col] = style;
        }

        // Escribe recortando a maxWidth columnas (negativo: hasta el borde). Devuelve las columnas usadas.
        public int Put(int x, int y, string text, byte style, int maxWidth)
        {
            if (y < 0 || y >= Height || x < 0 || x >= Width || string.IsNullOrEmpty(text)) return 0;
            int limit = maxWidth < 0 ? Width : Math.Min(Width, x + maxWidth);
            int col = x;
            for (int i = 0; i < text.Length && col < limit; i++)
            {
                char c = text[i];
                string glyph;
                int w;
                if (char.IsHighSurrogate(c) && i + 1 < text.Length && char.IsLowSurrogate(text[i + 1])) { glyph = text.Substring(i, 2); i++; w = 2; }
                else if (char.IsSurrogate(c)) { glyph = "?"; w = 1; }
                else if (c < ' ' || c == '\x7f') { glyph = " "; w = 1; }
                else if (IsZeroWidth(c))
                {
                    int lead = col - 1;
                    while (lead > x && cells[y * Width + lead].Length == 0) lead--;
                    if (lead >= x) cells[y * Width + lead] += c;
                    continue;
                }
                else { glyph = c.ToString(); w = IsWide(c) ? 2 : 1; }
                if (col + w > limit) break;
                SetCell(y * Width + col, col, glyph, style);
                if (w == 2) SetCell(y * Width + col + 1, col + 1, "", style);
                col += w;
            }
            return col - x;
        }

        void SetCell(int index, int col, string glyph, byte style)
        {
            // Pisar media celda de un caracter ancho deja la otra mitad como espacio.
            if (cells[index].Length == 0 && col > 0) cells[index - 1] = " ";
            if (glyph.Length != 0 && col + 1 < Width && cells[index + 1].Length == 0) cells[index + 1] = " ";
            cells[index] = glyph;
            styles[index] = style;
        }

        public string Render(string[] sgr)
        {
            bool full = lastCells == null;
            var sb = new StringBuilder();
            for (int y = 0; y < Height; y++)
            {
                int start = y * Width;
                if (!full && RowEquals(start)) continue;
                sb.Append("\x1b[").Append(y + 1).Append(";1H");
                int current = -1;
                for (int x = 0; x < Width; x++)
                {
                    string glyph = cells[start + x];
                    if (glyph.Length == 0) continue;
                    if (styles[start + x] != current)
                    {
                        current = styles[start + x];
                        sb.Append("\x1b[0m").Append(sgr[current]);
                    }
                    sb.Append(glyph);
                }
            }
            lastCells = (string[])cells.Clone();
            lastStyles = (byte[])styles.Clone();
            return sb.ToString();
        }

        bool RowEquals(int start)
        {
            for (int i = start; i < start + Width; i++)
                if (styles[i] != lastStyles[i] || !string.Equals(cells[i], lastCells[i], StringComparison.Ordinal)) return false;
            return true;
        }

        public string ToText()
        {
            var sb = new StringBuilder();
            for (int y = 0; y < Height; y++)
            {
                var row = new StringBuilder();
                for (int x = 0; x < Width; x++) row.Append(cells[y * Width + x]);
                sb.Append(row.ToString().TrimEnd());
                if (y + 1 < Height) sb.Append('\n');
            }
            return sb.ToString();
        }

        public byte StyleAt(int x, int y) { return styles[y * Width + x]; }

        static bool IsZeroWidth(char c)
        {
            var cat = CharUnicodeInfo.GetUnicodeCategory(c);
            return cat == UnicodeCategory.NonSpacingMark || cat == UnicodeCategory.EnclosingMark || cat == UnicodeCategory.Format;
        }

        // ponytail: rangos anchos principales (CJK, Hangul, formas completas); emoji fuera del BMP cuentan como 2.
        static bool IsWide(char c)
        {
            return (c >= 'ᄀ' && c <= 'ᅟ') || (c >= '⺀' && c <= '꓏' && c != '〿') ||
                (c >= '가' && c <= '힣') || (c >= '豈' && c <= '﫿') || (c >= '︰' && c <= '﹏') ||
                (c >= '＀' && c <= '｠') || (c >= '￠' && c <= '￦');
        }

        public static int CharWidth(string text, int index)
        {
            char c = text[index];
            if (char.IsHighSurrogate(c)) return 2;
            if (char.IsLowSurrogate(c)) return 0;
            if (c < ' ' || c == '\x7f') return 1;
            if (IsZeroWidth(c)) return 0;
            return IsWide(c) ? 2 : 1;
        }

        public static int TextWidth(string text)
        {
            if (string.IsNullOrEmpty(text)) return 0;
            int width = 0;
            for (int i = 0; i < text.Length; i++) width += CharWidth(text, i);
            return width;
        }

        // Recorta por columnas visibles y marca el corte con una elipsis.
        public static string Fit(string text, int width)
        {
            if (width <= 0 || text == null) return "";
            text = text.Replace("\r", "").Replace('\n', ' ').Replace('\t', ' ');
            if (TextWidth(text) <= width) return text;
            var sb = new StringBuilder();
            int used = 0;
            for (int i = 0; i < text.Length; i++)
            {
                int w = CharWidth(text, i);
                if (used + w > width - 1) break;
                sb.Append(text[i]);
                if (char.IsHighSurrogate(text[i]) && i + 1 < text.Length) sb.Append(text[++i]);
                used += w;
            }
            return sb.Append(Ellipsis).ToString();
        }

        // Ajuste por palabras para lectura; las palabras mas largas que la linea se parten.
        public static List<string> Wrap(string text, int width)
        {
            var lines = new List<string>();
            width = Math.Max(1, width);
            foreach (string raw in (text ?? "").Replace("\r\n", "\n").Replace('\r', '\n').Split('\n'))
            {
                string line = raw.Replace('\t', ' ').TrimEnd();
                if (line.Length == 0) { lines.Add(""); continue; }
                int indent = 0;
                while (indent < line.Length && line[indent] == ' ') indent++;
                string pad = new string(' ', Math.Min(indent, width / 2));
                var current = new StringBuilder();
                int used = 0;
                foreach (string word in Words(line))
                {
                    int w = TextWidth(word);
                    bool space = word[0] == ' ';
                    if (used > pad.Length && used + w > width)
                    {
                        lines.Add(current.ToString().TrimEnd());
                        current.Clear().Append(pad);
                        used = pad.Length;
                        if (space) continue;
                    }
                    if (space && used + w > width) continue;
                    if (w > width - used)
                    {
                        for (int i = 0; i < word.Length; i++)
                        {
                            int cw = CharWidth(word, i);
                            if (used + cw > width && used > pad.Length) { lines.Add(current.ToString()); current.Clear().Append(pad); used = pad.Length; }
                            current.Append(word[i]);
                            used += cw;
                        }
                        continue;
                    }
                    current.Append(word);
                    used += w;
                }
                lines.Add(current.ToString().TrimEnd());
            }
            return lines;
        }

        static IEnumerable<string> Words(string line)
        {
            int start = 0;
            for (int i = 1; i <= line.Length; i++)
                if (i == line.Length || (line[i] == ' ') != (line[i - 1] == ' '))
                {
                    yield return line.Substring(start, i - start);
                    start = i;
                }
        }

        // Filas visuales del editor: pares (inicio, largo) partidos por salto de linea o por ancho, caracter a caracter.
        public static int[] EditorRows(string text, int width)
        {
            var rows = new List<int>();
            width = Math.Max(1, width);
            text = text ?? "";
            int start = 0, used = 0;
            for (int i = 0; i < text.Length; i++)
            {
                if (text[i] == '\n') { rows.Add(start); rows.Add(i - start); start = i + 1; used = 0; continue; }
                int w = CharWidth(text, i);
                if (used + w > width) { rows.Add(start); rows.Add(i - start); start = i; used = 0; }
                used += w;
            }
            rows.Add(start); rows.Add(text.Length - start);
            return rows.ToArray();
        }

        // Posicion del texto mas cercana a una columna visual dentro de una fila.
        public static int PositionAt(string text, int start, int length, int column)
        {
            int used = 0;
            for (int i = start; i < start + length; i++)
            {
                int w = CharWidth(text, i);
                if (used + w > column) return i;
                used += w;
            }
            return start + length;
        }
    }

    public static class TuiConsole
    {
        [DllImport("kernel32.dll", SetLastError = true)]
        static extern IntPtr GetStdHandle(int handle);
        [DllImport("kernel32.dll", SetLastError = true)]
        static extern bool GetConsoleMode(IntPtr handle, out uint mode);
        [DllImport("kernel32.dll", SetLastError = true)]
        static extern bool SetConsoleMode(IntPtr handle, uint mode);

        // Activa secuencias VT en la salida. Devuelve el modo previo para restaurarlo, o -1 si la consola no las admite.
        public static long EnableVirtualTerminal()
        {
            IntPtr handle = GetStdHandle(-11);
            uint mode;
            if (!GetConsoleMode(handle, out mode)) return -1;
            if (!SetConsoleMode(handle, mode | 0x0001 | 0x0004)) return -1;
            return mode;
        }

        public static void Restore(long mode)
        {
            if (mode >= 0) SetConsoleMode(GetStdHandle(-11), (uint)mode);
        }
    }
}
