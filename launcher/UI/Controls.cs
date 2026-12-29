using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Linq;
using System.Runtime.InteropServices;
using System.Windows.Forms;

namespace OpenComms.UI
{
    enum Mood { None, Ok, Warn, Bad, Busy }

    static class Look
    {
        public static readonly Color Back = Color.FromArgb(9, 15, 22), Side = Color.FromArgb(13, 21, 30), Card = Color.FromArgb(18, 29, 40), Edge = Color.FromArgb(38, 58, 75),
            Accent = Color.FromArgb(94, 196, 226), Text = Color.FromArgb(232, 240, 246), Soft = Color.FromArgb(158, 178, 194),
            Good = Color.FromArgb(104, 211, 145), Warn = Color.FromArgb(244, 188, 88), Bad = Color.FromArgb(247, 120, 110);
        public static float Scale = 1;
        public static int S(double n) => (int)Math.Round(n * Scale);
        static readonly Dictionary<string, Font> fonts = new Dictionary<string, Font>();
        public static Font F(float size, bool bold = false)
        {
            var k = size + (bold ? "b" : "");
            if (!fonts.TryGetValue(k, out var f)) fonts[k] = f = new Font(bold ? "Segoe UI Semibold" : "Segoe UI", size, GraphicsUnit.Point);
            return f;
        }
        public static Color Of(Mood m) => m == Mood.Ok ? Good : m == Mood.Warn ? Warn : m == Mood.Bad ? Bad : m == Mood.Busy ? Accent : Edge;
        public const TextFormatFlags Wrap = TextFormatFlags.WordBreak | TextFormatFlags.NoPadding | TextFormatFlags.NoPrefix;
        public static int High(string t, Font f, int w) => string.IsNullOrEmpty(t) ? 0 : TextRenderer.MeasureText(t, f, new Size(w, 9999), Wrap).Height;
        [DllImport("dwmapi.dll")] static extern int DwmSetWindowAttribute(IntPtr h, int a, ref int v, int s);
        [DllImport("uxtheme.dll", CharSet = CharSet.Unicode)] static extern int SetWindowTheme(IntPtr h, string app, string ids);
        public static void Dark(Form f) { int on = 1; try { DwmSetWindowAttribute(f.Handle, 20, ref on, 4); } catch (Exception) { } }
        public static void DarkBars(Control c) { try { SetWindowTheme(c.Handle, "DarkMode_Explorer", null); } catch (Exception) { } }
    }

    class Btn : Button
    {
        public Btn(string text, Action click, bool main = false)
        {
            Text = text; Font = Look.F(9.5f, true); FlatStyle = FlatStyle.Flat; UseMnemonic = false; Cursor = Cursors.Hand;
            BackColor = main ? Look.Accent : Look.Card; ForeColor = main ? Look.Back : Look.Text;
            FlatAppearance.BorderColor = main ? Look.Accent : Look.Edge; FlatAppearance.MouseOverBackColor = main ? Color.FromArgb(140, 218, 240) : Look.Edge;
            Size = new Size(TextRenderer.MeasureText(text, Font).Width + Look.S(26), Look.S(34));
            Click += (s, e) => click();
        }
        // Windows draws disabled text in a dark colour that cannot be read here
        protected override void OnPaint(PaintEventArgs e)
        {
            if (Enabled) { base.OnPaint(e); return; }
            e.Graphics.Clear(Look.Side);
            using (var p = new Pen(Look.Edge)) e.Graphics.DrawRectangle(p, 0, 0, Width - 1, Height - 1);
            TextRenderer.DrawText(e.Graphics, Text, Font, ClientRectangle, Color.FromArgb(110, 130, 146), TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter | TextFormatFlags.NoPrefix);
        }
    }

    // One line of a page: what it is, how it is, and the buttons that act on it.
    class Row : Panel
    {
        readonly string title, detail; readonly Mood mood; double part = -2;
        readonly List<Control> below = new List<Control>();
        public Row(string title, string detail, Mood mood, params Control[] buttons)
        {
            this.title = title; this.detail = detail; this.mood = mood;
            DoubleBuffered = true; ResizeRedraw = true; BackColor = Look.Card; Margin = new Padding(0, 0, 0, Look.S(8));
            Text = AccessibleName = title + ". " + detail; AccessibleRole = AccessibleRole.Grouping;
            foreach (var b in buttons.Where(b => b != null)) { below.Add(b); Controls.Add(b); }
        }
        public Row Bar(double p) { part = p; return this; }
        public void Fit(int width)
        {
            int x = Look.S(46), w = width - x - Look.S(18);
            int y = Look.S(12) + Look.High(title, Look.F(11.5f, true), w) + Look.S(3) + Look.High(detail, Look.F(10), w);
            if (part > -2) y += Look.S(14);
            if (below.Count > 0)
            {
                y += Look.S(10); int left = x, tallest = 0;
                foreach (var b in below)
                {
                    if (left > x && left + b.Width > width - Look.S(18)) { left = x; y += tallest + Look.S(6); tallest = 0; }
                    b.Location = new Point(left, y); left += b.Width + Look.S(8); tallest = Math.Max(tallest, b.Height);
                }
                y += tallest;
            }
            Size = new Size(width, y + Look.S(14));
        }
        protected override void OnPaint(PaintEventArgs e)
        {
            var g = e.Graphics; int x = Look.S(46), w = Width - x - Look.S(18), y = Look.S(12);
            using (var b = new SolidBrush(Look.Of(mood))) g.FillRectangle(b, 0, 0, Look.S(3), Height);
            // the state is a sign and not only a colour
            var sign = mood == Mood.Ok ? "✓" : mood == Mood.Warn ? "!" : mood == Mood.Bad ? "✕" : mood == Mood.Busy ? "…" : "•";
            TextRenderer.DrawText(g, sign, Look.F(13, true), new Rectangle(Look.S(12), y - Look.S(2), Look.S(26), Look.S(26)), mood == Mood.None ? Look.Soft : Look.Of(mood), TextFormatFlags.HorizontalCenter | TextFormatFlags.NoPadding);
            int h = Look.High(title, Look.F(11.5f, true), w);
            TextRenderer.DrawText(g, title, Look.F(11.5f, true), new Rectangle(x, y, w, h), Look.Text, Look.Wrap);
            y += h + Look.S(3); h = Look.High(detail, Look.F(10), w);
            TextRenderer.DrawText(g, detail, Look.F(10), new Rectangle(x, y, w, h), Look.Soft, Look.Wrap);
            if (part > -2)
            {
                y += h + Look.S(8);
                using (var b = new SolidBrush(Look.Edge)) g.FillRectangle(b, x, y, w, Look.S(4));
                using (var b = new SolidBrush(Look.Accent))
                    if (part >= 0) g.FillRectangle(b, x, y, (int)(w * Math.Min(1, part)), Look.S(4));
                    else g.FillRectangle(b, x + (int)(w * 0.8 * (Environment.TickCount / 12 % 200 / 200.0)), y, w / 5, Look.S(4));
            }
        }
    }

    class Heading : Control
    {
        readonly string note; readonly float size;
        public Heading(string text, string note = "", float size = 17) { this.size = size; Text = text; this.note = note; Margin = new Padding(0, Look.S(size < 17 ? 16 : 4), 0, Look.S(size < 17 ? 6 : 10)); BackColor = Look.Back; }
        public void Fit(int w) => Size = new Size(w, Look.High(Text, Look.F(size, true), w) + Look.S(4) + Look.High(note, Look.F(10), w));
        protected override void OnPaint(PaintEventArgs e)
        {
            int h = Look.High(Text, Look.F(size, true), Width);
            TextRenderer.DrawText(e.Graphics, Text, Look.F(size, true), new Rectangle(0, 0, Width, h), Look.Text, Look.Wrap);
            TextRenderer.DrawText(e.Graphics, note, Look.F(10), new Rectangle(0, h + Look.S(4), Width, Height), Look.Soft, Look.Wrap);
        }
    }

    // keeps its place when a button takes the focus or the page is drawn again
    class Page : FlowLayoutPanel
    {
        public Page() { DoubleBuffered = true; FlowDirection = FlowDirection.TopDown; WrapContents = false; AutoScroll = true; BackColor = Look.Back; Dock = DockStyle.Fill; Padding = new Padding(Look.S(28), Look.S(22), Look.S(10), Look.S(22)); }
        public void Wheel(MouseEventArgs e) => OnMouseWheel(e);
        protected override Point ScrollToControl(Control c) => DisplayRectangle.Location;
        public void Fit()
        {
            int w = ClientSize.Width - Padding.Horizontal - Look.S(10); if (w < 100) return;
            SuspendLayout();
            foreach (Control c in Controls) { if (c is Row r) r.Fit(w); else if (c is Line l) l.Fit(w); else if (c is Heading h) h.Fit(w); else c.Width = w; }
            ResumeLayout();
        }
    }
}

namespace OpenComms.UI
{
    // a dark list that the mouse wheel does not change while the page scrolls under it
    class Drop : ComboBox
    {
        readonly string[][] options;
        public Drop(string[][] options, string value, int width, Action<string> changed)
        {
            if (!options.Any(o => o[0] == value)) options = options.Concat(new[] { new[] { value, value } }).ToArray();
            this.options = options;
            DropDownStyle = ComboBoxStyle.DropDownList; FlatStyle = FlatStyle.Flat; DrawMode = DrawMode.OwnerDrawFixed; ItemHeight = Look.S(24); Width = width;
            BackColor = Look.Side; ForeColor = Look.Text; Font = Look.F(10); MaxDropDownItems = 14;
            Items.AddRange(options.Select(o => (object)o[1]).ToArray());
            SelectedIndex = Array.FindIndex(options, o => o[0] == value);
            SelectionChangeCommitted += (s, e) => changed(this.options[SelectedIndex][0]);
        }
        protected override void OnDrawItem(DrawItemEventArgs e)
        {
            using (var b = new SolidBrush((e.State & DrawItemState.Selected) != 0 && (e.State & DrawItemState.ComboBoxEdit) == 0 ? Look.Edge : Look.Side)) e.Graphics.FillRectangle(b, e.Bounds);
            if (e.Index >= 0) TextRenderer.DrawText(e.Graphics, options[e.Index][1], Font, e.Bounds, Look.Text, TextFormatFlags.VerticalCenter | TextFormatFlags.EndEllipsis | TextFormatFlags.NoPrefix);
        }
        protected override void OnMouseWheel(MouseEventArgs e)
        {
            if (DroppedDown) { base.OnMouseWheel(e); return; }
            ((HandledMouseEventArgs)e).Handled = true;
            for (Control c = Parent; c != null; c = c.Parent) if (c is Page p) { p.Wheel(e); break; }
        }
    }

    // a box that saves by itself a moment after the last key, or when it goes away
    class Entry : TextBox
    {
        readonly Timer wait = new Timer { Interval = 700 }; readonly Action<string> save; bool dirty;
        public Entry(string value, int width, int max, Action<string> save)
        {
            Text = value; Width = width; MaxLength = max; this.save = save;
            Font = Look.F(11); BackColor = Look.Side; ForeColor = Look.Text; BorderStyle = BorderStyle.FixedSingle;
            TextChanged += (s, e) => { dirty = true; wait.Stop(); wait.Start(); };
            wait.Tick += (s, e) => Flush(); Leave += (s, e) => Flush();
        }
        void Flush() { wait.Stop(); if (!dirty) return; dirty = false; save(Text); }
        protected override void Dispose(bool all) { if (all) { Flush(); wait.Dispose(); } base.Dispose(all); }
    }

    // an on / off switch that also says which one it is
    class Switch : CheckBox
    {
        public Switch(bool on, string yes, string no, Action<bool> changed)
        {
            Checked = on; Appearance = Appearance.Button; FlatStyle = FlatStyle.Flat; Font = Look.F(9.5f, true); TextAlign = ContentAlignment.MiddleCenter; Cursor = Cursors.Hand;
            Size = new Size(Look.S(84), Look.S(32));
            void Paint_() { Text = Checked ? "✓ " + yes : no; BackColor = Checked ? Look.Accent : Look.Side; ForeColor = Checked ? Look.Back : Look.Soft; FlatAppearance.CheckedBackColor = Look.Accent; FlatAppearance.BorderColor = Checked ? Look.Accent : Look.Edge; }
            Paint_(); CheckedChanged += (s, e) => { Paint_(); changed(Checked); };
        }
    }

    // a settings line: its name on the left, its control on the right, a note under them
    class Line : Panel
    {
        readonly string label, note; readonly Control[] right;
        public Line(string label, string note, params Control[] right)
        {
            this.label = label; this.note = note ?? ""; this.right = right.Where(c => c != null).ToArray();
            DoubleBuffered = true; ResizeRedraw = true; BackColor = Look.Card; Margin = new Padding(0, 0, 0, Look.S(2)); AccessibleName = label;
            foreach (var c in this.right) { if (string.IsNullOrEmpty(c.AccessibleName)) c.AccessibleName = label; Controls.Add(c); }
        }
        int Left_ => Look.S(18);
        int TextWidth => Width - right.Sum(c => c.Width + Look.S(8)) - Look.S(40);
        public void Fit(int w)
        {
            Width = w; int high = Math.Max(Look.High(label, Look.F(10.5f), TextWidth), right.Select(c => c.Height).DefaultIfEmpty(0).Max());
            int x = w - Look.S(14);
            foreach (var c in right.Reverse()) { x -= c.Width; c.Location = new Point(x, Look.S(9) + (high - c.Height) / 2); x -= Look.S(8); }
            Height = Look.S(18) + high + (note == "" ? 0 : Look.High(note, Look.F(9), w - Look.S(36)) + Look.S(4));
        }
        protected override void OnPaint(PaintEventArgs e)
        {
            int high = Math.Max(Look.High(label, Look.F(10.5f), TextWidth), right.Select(c => c.Height).DefaultIfEmpty(0).Max()), h = Look.High(label, Look.F(10.5f), TextWidth);
            TextRenderer.DrawText(e.Graphics, label, Look.F(10.5f), new Rectangle(Left_, Look.S(9) + (high - h) / 2, TextWidth, h), Look.Text, Look.Wrap);
            if (note != "") TextRenderer.DrawText(e.Graphics, note, Look.F(9), new Rectangle(Left_, Look.S(13) + high, Width - Look.S(36), Height), Look.Soft, Look.Wrap);
        }
    }
}
