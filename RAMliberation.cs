// ============================================================
//  RAMliberation - visor y liberador de memoria al estilo RAMMap
//  Version C# (WinForms) de RAMliberation.ps1
//  Compilar:  .\compilar.ps1   (usa csc.exe incluido en Windows)
//  Uso:       RAMliberation.exe            (interfaz, pide UAC)
//             RAMliberation.exe -Consola  (modo consola)
// ============================================================

using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Management;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Security.Principal;
using System.Windows.Forms;

// ---------- Funciones nativas (P/Invoke) ----------
public static class MemTools
{
    public const int SystemMemoryListInformation = 0x50;

    [StructLayout(LayoutKind.Sequential, Pack = 1)]
    private struct TokPriv1Luid
    {
        public int Count;
        public long Luid;
        public int Attr;
    }

    [DllImport("ntdll.dll")]
    private static extern int NtSetSystemInformation(int InfoClass, IntPtr Info, int Length);

    [DllImport("psapi.dll")]
    private static extern bool EmptyWorkingSet(IntPtr hProcess);

    [DllImport("advapi32.dll", SetLastError = true)]
    private static extern bool OpenProcessToken(IntPtr h, int acc, ref IntPtr phtok);

    [DllImport("advapi32.dll", SetLastError = true)]
    private static extern bool LookupPrivilegeValue(string host, string name, ref long pluid);

    [DllImport("advapi32.dll", SetLastError = true)]
    private static extern bool AdjustTokenPrivileges(IntPtr htok, bool disall, ref TokPriv1Luid newst, int len, IntPtr prev, IntPtr relen);

    [DllImport("kernel32.dll")]
    private static extern bool CloseHandle(IntPtr h);

    public static bool EnablePrivilege(string privilege)
    {
        IntPtr hToken = IntPtr.Zero;
        try
        {
            // TOKEN_ADJUST_PRIVILEGES (0x20) | TOKEN_QUERY (0x8)
            if (!OpenProcessToken(Process.GetCurrentProcess().Handle, 0x0020 | 0x0008, ref hToken)) return false;
            TokPriv1Luid tp = new TokPriv1Luid();
            tp.Count = 1;
            tp.Attr = 0x00000002; // SE_PRIVILEGE_ENABLED
            if (!LookupPrivilegeValue(null, privilege, ref tp.Luid)) return false;
            if (!AdjustTokenPrivileges(hToken, false, ref tp, 0, IntPtr.Zero, IntPtr.Zero)) return false;
            return Marshal.GetLastWin32Error() == 0; // 1300 = ERROR_NOT_ALL_ASSIGNED
        }
        finally
        {
            if (hToken != IntPtr.Zero) CloseHandle(hToken);
        }
    }

    // 2 = vaciar working sets, 3 = Flush modified list, 4 = purgar standby, 5 = purgar standby de baja prioridad
    public static int MemoryListCommand(int command)
    {
        EnablePrivilege("SeProfileSingleProcessPrivilege");
        IntPtr buffer = Marshal.AllocHGlobal(sizeof(int) * 2);
        try
        {
            Marshal.WriteInt32(buffer, command);
            return NtSetSystemInformation(SystemMemoryListInformation, buffer, sizeof(int) * 2);
        }
        finally
        {
            Marshal.FreeHGlobal(buffer);
        }
    }

    public static bool EmptyWorkingSetProcess(IntPtr hProcess)
    {
        return EmptyWorkingSet(hProcess);
    }
}

// ---------- Lectura de datos ----------
public sealed class MemSummary
{
    public ulong TotalKB, InUseKB, AvailableKB, StandbyKB, ModifiedKB, FreeKB;
    public ulong CacheKB, CommittedKB, CommitLimitKB, PagedKB, NonpagedKB;
    public double Pct;
}

public sealed class ProcRow
{
    public string Nombre;
    public int PID;
    public double WS;
    public double Privado;
    public double CPU;
}

public static class MemoryReader
{
    const ulong KB = 1024;

    static ulong GetNum(ManagementBaseObject obj, string name)
    {
        try
        {
            object v = obj[name];
            if (v == null) return 0;
            return Convert.ToUInt64(v);
        }
        catch { return 0; }
    }

    public static MemSummary GetMemSummary()
    {
        ulong totalKB = 0, availableKB = 0, cacheKB = 0, standbyKB = 0, modifiedKB = 0, freeKB = 0;
        ulong pagedKB = 0, nonpagedKB = 0, committedKB = 0, commitLimitKB = 0, virtualTotalKB = 0, virtualFreeKB = 0;

        using (var searcher = new ManagementObjectSearcher("SELECT TotalVisibleMemorySize, FreePhysicalMemory, TotalVirtualMemorySize, FreeVirtualMemory FROM Win32_OperatingSystem"))
        using (var col = searcher.Get())
        {
            foreach (ManagementBaseObject o in col)
            {
                totalKB = GetNum(o, "TotalVisibleMemorySize");
                availableKB = GetNum(o, "FreePhysicalMemory");
                virtualTotalKB = GetNum(o, "TotalVirtualMemorySize");
                virtualFreeKB = GetNum(o, "FreeVirtualMemory");
                break;
            }
        }

        bool havePerf = false;
        try
        {
            using (var searcher = new ManagementObjectSearcher("SELECT * FROM Win32_PerfRawData_PerfOS_Memory"))
            using (var col = searcher.Get())
            {
                foreach (ManagementBaseObject o in col)
                {
                    availableKB = GetNum(o, "AvailableBytes") / KB;
                    cacheKB = GetNum(o, "CacheBytes") / KB;
                    standbyKB = (GetNum(o, "StandbyCacheCoreBytes") + GetNum(o, "StandbyCacheNormalPriorityBytes") + GetNum(o, "StandbyCacheReserveBytes")) / KB;
                    modifiedKB = GetNum(o, "ModifiedPageListBytes") / KB;
                    freeKB = GetNum(o, "FreeAndZeroPageListBytes") / KB;
                    pagedKB = GetNum(o, "PoolPagedBytes") / KB;
                    nonpagedKB = GetNum(o, "PoolNonpagedBytes") / KB;
                    committedKB = GetNum(o, "CommittedBytes") / KB;
                    commitLimitKB = GetNum(o, "CommitLimit") / KB;
                    havePerf = true;
                    break;
                }
            }
        }
        catch { }

        if (!havePerf)
        {
            if (virtualTotalKB > virtualFreeKB) committedKB = virtualTotalKB - virtualFreeKB;
            commitLimitKB = virtualTotalKB;
        }

        var s = new MemSummary();
        s.TotalKB = totalKB;
        s.AvailableKB = availableKB;
        s.StandbyKB = standbyKB;
        s.ModifiedKB = modifiedKB;
        s.FreeKB = freeKB;
        s.CacheKB = cacheKB;
        s.CommittedKB = committedKB;
        s.CommitLimitKB = commitLimitKB;
        s.PagedKB = pagedKB;
        s.NonpagedKB = nonpagedKB;
        s.InUseKB = totalKB > availableKB ? totalKB - availableKB : 0;
        if (totalKB > 0) s.Pct = Math.Round((double)s.InUseKB / totalKB * 100, 1);
        return s;
    }

    public static List<ProcRow> GetProcRows()
    {
        var rows = new List<ProcRow>();
        foreach (Process p in Process.GetProcesses())
        {
            try
            {
                double ws = Math.Round(p.WorkingSet64 / 1048576.0, 1);
                double priv = Math.Round(p.PrivateMemorySize64 / 1048576.0, 1);
                double cpu = 0;
                try { cpu = Math.Round(p.TotalProcessorTime.TotalSeconds, 1); } catch { }
                rows.Add(new ProcRow { Nombre = p.ProcessName, PID = p.Id, WS = ws, Privado = priv, CPU = cpu });
            }
            catch { }
            finally { p.Dispose(); }
        }
        rows.Sort((a, b) => b.WS.CompareTo(a.WS));
        return rows;
    }
}

// ---------- Programa ----------
static class Program
{
    public static bool IsAdmin;

    [DllImport("kernel32.dll")]
    static extern bool AttachConsole(int processId);

    [DllImport("kernel32.dll")]
    static extern bool AllocConsole();

    [DllImport("kernel32.dll")]
    static extern IntPtr GetStdHandle(int nStdHandle);

    const int STD_OUTPUT_HANDLE = -11;

    static bool CheckAdmin()
    {
        using (var id = WindowsIdentity.GetCurrent())
            return new WindowsPrincipal(id).IsInRole(WindowsBuiltInRole.Administrator);
    }

    [STAThread]
    static void Main(string[] args)
    {
        IsAdmin = CheckAdmin();

        bool consola = false;
        foreach (var a in args)
        {
            if (string.Equals(a, "-Consola", StringComparison.OrdinalIgnoreCase)) { consola = true; break; }
        }

        if (consola)
        {
            IntPtr stdoutHandle = GetStdHandle(STD_OUTPUT_HANDLE);
            if (stdoutHandle == IntPtr.Zero || stdoutHandle == new IntPtr(-1))
            {
                if (!AttachConsole(-1)) AllocConsole();
            }
            RunConsole();
            return;
        }

        Application.EnableVisualStyles();
        Application.Run(new RamForm());
    }

    static void RunConsole()
    {
        var s = MemoryReader.GetMemSummary();
        Console.WriteLine("=== Memoria fisica ===");
        var fields = new List<KeyValuePair<string, string>>();
        fields.Add(new KeyValuePair<string, string>("Total (GB)", (s.TotalKB / 1048576.0).ToString("N1")));
        fields.Add(new KeyValuePair<string, string>("En uso (GB)", (s.InUseKB / 1048576.0).ToString("N1")));
        fields.Add(new KeyValuePair<string, string>("Disponible (GB)", (s.AvailableKB / 1048576.0).ToString("N1")));
        fields.Add(new KeyValuePair<string, string>("Standby (GB)", (s.StandbyKB / 1048576.0).ToString("N1")));
        fields.Add(new KeyValuePair<string, string>("Modificada (MB)", (s.ModifiedKB / 1024.0).ToString("N0")));
        fields.Add(new KeyValuePair<string, string>("Libre/Zero (GB)", (s.FreeKB / 1048576.0).ToString("N1")));
        fields.Add(new KeyValuePair<string, string>("Cache (GB)", (s.CacheKB / 1048576.0).ToString("N1")));
        fields.Add(new KeyValuePair<string, string>("Commit (GB)", (s.CommittedKB / 1048576.0).ToString("N1") + " / " + (s.CommitLimitKB / 1048576.0).ToString("N1")));
        fields.Add(new KeyValuePair<string, string>("Pool pag (MB)", (s.PagedKB / 1024.0).ToString("N0")));
        fields.Add(new KeyValuePair<string, string>("Pool no pag (MB)", (s.NonpagedKB / 1024.0).ToString("N0")));
        fields.Add(new KeyValuePair<string, string>("Uso %", s.Pct.ToString()));
        int w = 0;
        foreach (var f in fields) if (f.Key.Length > w) w = f.Key.Length;
        foreach (var f in fields) Console.WriteLine(f.Key.PadRight(w) + " : " + f.Value);
        Console.WriteLine();
        Console.WriteLine();
        Console.WriteLine("=== Top 15 procesos por working set ===");
        PrintProcTable(MemoryReader.GetProcRows(), 15);
        Console.WriteLine();
        Console.WriteLine();
        Console.WriteLine(IsAdmin ? "Ejecutando como administrador." : "Sin privilegios de administrador (las acciones de liberado no estaran disponibles).");
    }

    static void PrintProcTable(List<ProcRow> rows, int max)
    {
        var take = rows;
        if (take.Count > max) take = take.GetRange(0, max);
        var header = new[] { "Nombre", "PID", "WS (MB)", "Privado (MB)", "CPU (s)" };
        var cells = new List<string[]>();
        foreach (var r in take)
            cells.Add(new[] { r.Nombre, r.PID.ToString(), r.WS.ToString(), r.Privado.ToString(), r.CPU.ToString() });

        var widths = new int[header.Length];
        for (int i = 0; i < header.Length; i++)
        {
            widths[i] = header[i].Length;
            foreach (var c in cells) if (c[i].Length > widths[i]) widths[i] = c[i].Length;
        }
        var right = new[] { false, true, true, true, true };

        Console.WriteLine(AlignLine(header, widths, right));
        var dashes = new string[header.Length];
        for (int i = 0; i < header.Length; i++) dashes[i] = new string('-', widths[i]);
        Console.WriteLine(string.Join(" ", dashes));
        foreach (var c in cells) Console.WriteLine(AlignLine(c, widths, right));
    }

    static string AlignLine(string[] vals, int[] widths, bool[] right)
    {
        var parts = new string[vals.Length];
        for (int i = 0; i < vals.Length; i++)
            parts[i] = right[i] ? vals[i].PadLeft(widths[i]) : vals[i].PadRight(widths[i]);
        return string.Join(" ", parts);
    }
}

// ---------- Interfaz grafica (minimalista) ----------
sealed class RamForm : Form
{
    readonly Color colBg = Color.FromArgb(24, 24, 24);
    readonly Color colSurface = Color.FromArgb(31, 31, 31);
    readonly Color colHover = Color.FromArgb(38, 38, 38);
    readonly Color colText = Color.FromArgb(224, 224, 224);
    readonly Color colMuted = Color.FromArgb(130, 130, 130);
    readonly Color colInUse = Color.FromArgb(95, 140, 200);
    readonly Color colMod = Color.FromArgb(196, 150, 90);
    readonly Color colStandby = Color.FromArgb(150, 160, 95);
    readonly Color colFree = Color.FromArgb(66, 66, 66);

    readonly Dictionary<string, Button> navButtons = new Dictionary<string, Button>();
    readonly Dictionary<string, Panel> pages = new Dictionary<string, Panel>();
    readonly Dictionary<string, Label> statLabels = new Dictionary<string, Label>();

    MemSummary summary;
    bool autoRefresh = true;

    DataGridView grid;
    TextBox txtFiltro;
    Label lblProcs;
    Panel barPanel;
    TextBox logBox;
    Panel pnlProcesos;
    Label lblPct;
    Label lblSub;

    public RamForm()
    {
        Text = "RAMliberation";
        Size = new Size(980, 660);
        MinimumSize = new Size(760, 520);
        StartPosition = FormStartPosition.CenterScreen;
        Font = new Font("Segoe UI", 9);
        BackColor = colBg;
        ForeColor = colText;
        try { Icon = Icon.ExtractAssociatedIcon(Application.ExecutablePath); } catch { }

        BuildUi();

        var timer = new Timer { Interval = 2500 };
        timer.Tick += (s, e) =>
        {
            if (!autoRefresh) return;
            UpdateSummary();
            UpdateProcesses();
        };
        timer.Start();
        FormClosed += (s, e) => timer.Stop();

        Load += (s, e) =>
        {
            ShowPage("Resumen");
            UpdateSummary();
            AddLog(Program.IsAdmin ? "Iniciado como administrador." : "Sin privilegios de administrador.");
        };
    }

    Button NewNavButton(string text, string key)
    {
        var b = new Button();
        b.Text = text;
        b.Size = new Size(130, 32);
        b.FlatStyle = FlatStyle.Flat;
        b.FlatAppearance.BorderSize = 0;
        b.FlatAppearance.MouseOverBackColor = colHover;
        b.FlatAppearance.MouseDownBackColor = colHover;
        b.TextAlign = ContentAlignment.MiddleLeft;
        b.Padding = new Padding(10, 0, 0, 0);
        b.BackColor = colBg;
        b.ForeColor = colMuted;
        b.Margin = new Padding(0, 1, 0, 1);
        b.Cursor = Cursors.Hand;
        navButtons[key] = b;
        return b;
    }

    Button NewFlatButton(string text)
    {
        var b = new Button();
        b.Text = text;
        b.Dock = DockStyle.Fill;
        b.FlatStyle = FlatStyle.Flat;
        b.FlatAppearance.BorderSize = 0;
        b.FlatAppearance.MouseOverBackColor = colHover;
        b.FlatAppearance.MouseDownBackColor = colHover;
        b.TextAlign = ContentAlignment.MiddleLeft;
        b.Padding = new Padding(8, 0, 0, 0);
        b.BackColor = colBg;
        b.ForeColor = colText;
        b.Margin = new Padding(0, 0, 0, 2);
        b.Cursor = Cursors.Hand;
        return b;
    }

    void BuildUi()
    {
        var root = new TableLayoutPanel();
        root.Dock = DockStyle.Fill;
        root.ColumnCount = 2;
        root.RowCount = 1;
        root.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 150));
        root.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
        Controls.Add(root);

        // ----- Riel lateral -----
        var rail = new FlowLayoutPanel();
        rail.Dock = DockStyle.Fill;
        rail.FlowDirection = FlowDirection.TopDown;
        rail.WrapContents = false;
        rail.BackColor = colBg;
        rail.Padding = new Padding(10, 16, 10, 10);
        root.Controls.Add(rail, 0, 0);

        var lblTitle = new Label();
        lblTitle.Text = "RAMliberation";
        lblTitle.AutoSize = true;
        lblTitle.Font = new Font("Segoe UI Light", 12);
        lblTitle.ForeColor = colText;
        lblTitle.Margin = new Padding(4, 0, 0, 22);
        rail.Controls.Add(lblTitle);

        var navResumen = NewNavButton("Resumen", "Resumen");
        rail.Controls.Add(navResumen);
        var navProcesos = NewNavButton("Procesos", "Procesos");
        rail.Controls.Add(navProcesos);
        var navAcciones = NewNavButton("Acciones", "Acciones");
        rail.Controls.Add(navAcciones);

        // ----- Contenido -----
        var content = new Panel();
        content.Dock = DockStyle.Fill;
        content.BackColor = colBg;
        root.Controls.Add(content, 1, 0);

        // ===== Pagina Resumen =====
        var pnlResumen = new Panel();
        pnlResumen.Dock = DockStyle.Fill;
        pnlResumen.BackColor = colBg;
        pnlResumen.Padding = new Padding(34, 26, 34, 26);
        pages["Resumen"] = pnlResumen;
        content.Controls.Add(pnlResumen);

        var stack = new TableLayoutPanel();
        stack.Dock = DockStyle.Fill;
        stack.ColumnCount = 1;
        stack.RowCount = 4;
        stack.RowStyles.Add(new RowStyle(SizeType.Absolute, 56));
        stack.RowStyles.Add(new RowStyle(SizeType.Absolute, 24));
        stack.RowStyles.Add(new RowStyle(SizeType.Absolute, 40));
        stack.RowStyles.Add(new RowStyle(SizeType.Percent, 100));
        pnlResumen.Controls.Add(stack);

        lblPct = new Label();
        lblPct.Text = "-";
        lblPct.AutoSize = true;
        lblPct.Font = new Font("Segoe UI Light", 30);
        lblPct.ForeColor = colText;
        lblPct.Margin = new Padding(0);
        stack.Controls.Add(lblPct, 0, 0);

        lblSub = new Label();
        lblSub.Text = "";
        lblSub.AutoSize = true;
        lblSub.ForeColor = colMuted;
        lblSub.Margin = new Padding(2, 0, 0, 0);
        stack.Controls.Add(lblSub, 0, 1);

        barPanel = new Panel();
        barPanel.Dock = DockStyle.Fill;
        barPanel.Margin = new Padding(0, 6, 0, 18);
        barPanel.Paint += (sender, e) =>
        {
            e.Graphics.Clear(colBg);
            if (summary == null || summary.TotalKB <= 0) return;
            double total = summary.TotalKB;
            var segments = new[]
            {
                new { Val = (double)summary.InUseKB,    Color = colInUse },
                new { Val = (double)summary.ModifiedKB, Color = colMod },
                new { Val = (double)summary.StandbyKB,  Color = colStandby },
                new { Val = (double)summary.FreeKB,     Color = colFree }
            };
            double x = 0.0;
            foreach (var seg in segments)
            {
                double w = Math.Floor(seg.Val / total * barPanel.Width);
                using (var brush = new SolidBrush(seg.Color))
                    e.Graphics.FillRectangle(brush, (int)x, 0, (int)w, barPanel.Height);
                x += w;
            }
        };
        stack.Controls.Add(barPanel, 0, 2);

        var metrics = new TableLayoutPanel();
        metrics.Dock = DockStyle.Fill;
        metrics.ColumnCount = 2;
        metrics.AutoScroll = true;
        metrics.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 50));
        metrics.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 50));
        stack.Controls.Add(metrics, 0, 3);

        var metricDefs = new[]
        {
            new { Key = "Available", Label = "Disponible" },
            new { Key = "Standby",   Label = "En espera" },
            new { Key = "Modified",  Label = "Modificada" },
            new { Key = "Cache",     Label = "Cache del sistema" },
            new { Key = "Committed", Label = "Commit usado" },
            new { Key = "Paged",     Label = "Pool paginado" },
            new { Key = "NonPaged",  Label = "Pool no paginado" }
        };
        foreach (var m in metricDefs)
        {
            var lblName = new Label();
            lblName.Text = m.Label;
            lblName.AutoSize = true;
            lblName.ForeColor = colMuted;
            lblName.Margin = new Padding(0, 7, 0, 7);
            metrics.Controls.Add(lblName);

            var lblVal = new Label();
            lblVal.Text = "-";
            lblVal.AutoSize = true;
            lblVal.ForeColor = colText;
            lblVal.Margin = new Padding(0, 7, 0, 7);
            metrics.Controls.Add(lblVal);

            statLabels[m.Key] = lblVal;
        }

        // ===== Pagina Procesos =====
        pnlProcesos = new Panel();
        pnlProcesos.Dock = DockStyle.Fill;
        pnlProcesos.BackColor = colBg;
        pnlProcesos.Padding = new Padding(28, 22, 28, 18);
        pages["Procesos"] = pnlProcesos;
        content.Controls.Add(pnlProcesos);

        grid = new DataGridView();
        grid.Dock = DockStyle.Fill;
        grid.ReadOnly = true;
        grid.AllowUserToAddRows = false;
        grid.AllowUserToDeleteRows = false;
        grid.AllowUserToResizeRows = false;
        grid.RowHeadersVisible = false;
        grid.SelectionMode = DataGridViewSelectionMode.FullRowSelect;
        grid.AutoSizeColumnsMode = DataGridViewAutoSizeColumnsMode.Fill;
        grid.BackgroundColor = colBg;
        grid.BorderStyle = BorderStyle.None;
        grid.CellBorderStyle = DataGridViewCellBorderStyle.None;
        grid.ColumnHeadersBorderStyle = DataGridViewHeaderBorderStyle.None;
        grid.EnableHeadersVisualStyles = false;
        grid.ShowCellToolTips = false;
        grid.DefaultCellStyle.BackColor = colBg;
        grid.DefaultCellStyle.ForeColor = colText;
        grid.DefaultCellStyle.SelectionBackColor = colHover;
        grid.DefaultCellStyle.SelectionForeColor = colText;
        grid.DefaultCellStyle.Padding = new Padding(6, 0, 6, 0);
        grid.ColumnHeadersDefaultCellStyle.BackColor = colBg;
        grid.ColumnHeadersDefaultCellStyle.ForeColor = colMuted;
        grid.ColumnHeadersDefaultCellStyle.SelectionBackColor = colBg;
        grid.ColumnHeadersHeight = 30;
        grid.RowTemplate.Height = 26;
        try
        {
            var dbProp = typeof(DataGridView).GetProperty("DoubleBuffered", BindingFlags.Instance | BindingFlags.NonPublic);
            dbProp.SetValue(grid, true, null);
        }
        catch { }
        foreach (var c in new[] { "Nombre", "PID", "WS (MB)", "Privado (MB)", "CPU (s)" })
            grid.Columns.Add(c, c);
        for (int i = 1; i <= 4; i++)
            grid.Columns[i].DefaultCellStyle.Alignment = DataGridViewContentAlignment.MiddleRight;
        pnlProcesos.Controls.Add(grid);

        var panelTop = new FlowLayoutPanel();
        panelTop.Dock = DockStyle.Top;
        panelTop.Height = 32;
        panelTop.BackColor = colBg;
        panelTop.WrapContents = false;
        pnlProcesos.Controls.Add(panelTop);

        var lblFiltro = new Label();
        lblFiltro.Text = "Filtrar";
        lblFiltro.AutoSize = true;
        lblFiltro.ForeColor = colMuted;
        lblFiltro.Margin = new Padding(2, 9, 8, 0);
        panelTop.Controls.Add(lblFiltro);

        txtFiltro = new TextBox();
        txtFiltro.Width = 200;
        txtFiltro.BorderStyle = BorderStyle.None;
        txtFiltro.BackColor = colSurface;
        txtFiltro.ForeColor = colText;
        txtFiltro.Margin = new Padding(0, 6, 16, 0);
        panelTop.Controls.Add(txtFiltro);

        var chkAuto = new CheckBox();
        chkAuto.Text = "auto";
        chkAuto.Checked = true;
        chkAuto.AutoSize = true;
        chkAuto.ForeColor = colMuted;
        chkAuto.Margin = new Padding(0, 8, 0, 0);
        panelTop.Controls.Add(chkAuto);

        lblProcs = new Label();
        lblProcs.Dock = DockStyle.Bottom;
        lblProcs.Height = 20;
        lblProcs.Text = "";
        lblProcs.ForeColor = colMuted;
        pnlProcesos.Controls.Add(lblProcs);

        // ===== Pagina Acciones =====
        var pnlAcciones = new Panel();
        pnlAcciones.Dock = DockStyle.Fill;
        pnlAcciones.BackColor = colBg;
        pnlAcciones.Padding = new Padding(28, 22, 28, 18);
        pages["Acciones"] = pnlAcciones;
        content.Controls.Add(pnlAcciones);

        var tlpAcc = new TableLayoutPanel();
        tlpAcc.Dock = DockStyle.Fill;
        tlpAcc.ColumnCount = 1;
        for (int i = 0; i < 5; i++) tlpAcc.RowStyles.Add(new RowStyle(SizeType.Absolute, 40));
        tlpAcc.RowStyles.Add(new RowStyle(SizeType.Percent, 100));
        tlpAcc.RowCount = 6;
        tlpAcc.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
        pnlAcciones.Controls.Add(tlpAcc);

        var lblIntro = new Label();
        lblIntro.Text = "Liberar memoria";
        lblIntro.AutoSize = true;
        lblIntro.ForeColor = colMuted;
        lblIntro.Margin = new Padding(2, 2, 0, 8);
        tlpAcc.Controls.Add(lblIntro, 0, 0);

        var btnStandby = NewFlatButton("Vaciar lista standby");
        tlpAcc.Controls.Add(btnStandby, 0, 1);

        var btnModified = NewFlatButton("Vaciar listas modificadas");
        tlpAcc.Controls.Add(btnModified, 0, 2);

        var btnEmptyWs = NewFlatButton("Vaciar working sets");
        tlpAcc.Controls.Add(btnEmptyWs, 0, 3);

        var lblAdmin = new Label();
        lblAdmin.AutoSize = true;
        lblAdmin.Margin = new Padding(2, 8, 0, 4);
        lblAdmin.Text = Program.IsAdmin ? "Ejecutando como administrador" : "Sin privilegios de administrador";
        lblAdmin.ForeColor = colMuted;
        tlpAcc.Controls.Add(lblAdmin, 0, 4);

        logBox = new TextBox();
        logBox.Multiline = true;
        logBox.ReadOnly = true;
        logBox.Dock = DockStyle.Fill;
        logBox.ScrollBars = ScrollBars.Vertical;
        logBox.BorderStyle = BorderStyle.None;
        logBox.BackColor = colSurface;
        logBox.ForeColor = colMuted;
        logBox.Font = new Font("Consolas", 8.5f);
        logBox.Margin = new Padding(0, 6, 0, 0);
        tlpAcc.Controls.Add(logBox, 0, 5);

        // ---------- Logica de la interfaz ----------
        navResumen.Click += (s, e) => ShowPage("Resumen");
        navProcesos.Click += (s, e) => ShowPage("Procesos");
        navAcciones.Click += (s, e) => ShowPage("Acciones");
        txtFiltro.TextChanged += (s, e) => UpdateProcesses();
        chkAuto.CheckedChanged += (s, e) => autoRefresh = chkAuto.Checked;

        btnStandby.Click += (s, e) =>
        {
            if (!Program.IsAdmin) { AddLog("Falta ejecutar como administrador."); return; }
            int r = MemTools.MemoryListCommand(4);
            if (r == 0) AddLog("Lista standby vaciada.");
            else
            {
                AddLog(string.Format("Error NTSTATUS 0x{0:X8}", r));
                if (r == -1073741727) AddLog("Privilegio SeProfileSingleProcess no disponible: ejecuta RAMliberation como administrador.");
            }
            UpdateSummary();
        };

        btnModified.Click += (s, e) =>
        {
            if (!Program.IsAdmin) { AddLog("Falta ejecutar como administrador."); return; }
            var resp = MessageBox.Show("Esto escribe las paginas modificadas a disco y puede tardar unos segundos. Continuar?", "RAMliberation", MessageBoxButtons.YesNo, MessageBoxIcon.Question);
            if (resp != DialogResult.Yes) return;
            int r = MemTools.MemoryListCommand(3);
            if (r == 0) AddLog("Listas modificadas vaciadas.");
            else
            {
                AddLog(string.Format("Error NTSTATUS 0x{0:X8}", r));
                if (r == -1073741727) AddLog("Privilegio SeProfileSingleProcess no disponible: ejecuta RAMliberation como administrador.");
            }
            UpdateSummary();
        };

        btnEmptyWs.Click += (s, e) =>
        {
            if (!Program.IsAdmin) { AddLog("Falta ejecutar como administrador."); return; }
            int ok = 0, fail = 0;
            foreach (Process p in Process.GetProcesses())
            {
                try
                {
                    if (MemTools.EmptyWorkingSetProcess(p.Handle)) ok++; else fail++;
                }
                catch { fail++; }
                finally { p.Dispose(); }
            }
            AddLog(string.Format("Working sets: {0} OK, {1} no accesibles.", ok, fail));
            UpdateSummary();
        };
    }

    void ShowPage(string name)
    {
        foreach (var k in pages.Keys) pages[k].Visible = (k == name);
        foreach (var k in navButtons.Keys)
        {
            if (k == name)
            {
                navButtons[k].ForeColor = colText;
                navButtons[k].BackColor = colSurface;
            }
            else
            {
                navButtons[k].ForeColor = colMuted;
                navButtons[k].BackColor = colBg;
            }
        }
        if (name == "Procesos") UpdateProcesses();
    }

    void AddLog(string msg)
    {
        logBox.AppendText(string.Format("{0:HH:mm:ss}  {1}{2}", DateTime.Now, msg, Environment.NewLine));
    }

    void UpdateSummary()
    {
        MemSummary s;
        try { s = MemoryReader.GetMemSummary(); } catch { return; }
        summary = s;
        lblPct.Text = string.Format("{0:N1} %", s.Pct);
        lblSub.Text = string.Format("{0:N1} GB en uso de {1:N1} GB", s.InUseKB / 1048576.0, s.TotalKB / 1048576.0);
        statLabels["Available"].Text = string.Format("{0:N1} GB", s.AvailableKB / 1048576.0);
        statLabels["Standby"].Text = string.Format("{0:N1} GB", s.StandbyKB / 1048576.0);
        statLabels["Modified"].Text = string.Format("{0:N0} MB", s.ModifiedKB / 1024.0);
        statLabels["Cache"].Text = string.Format("{0:N1} GB", s.CacheKB / 1048576.0);
        statLabels["Committed"].Text = string.Format("{0:N1} / {1:N1} GB", s.CommittedKB / 1048576.0, s.CommitLimitKB / 1048576.0);
        statLabels["Paged"].Text = string.Format("{0:N0} MB", s.PagedKB / 1024.0);
        statLabels["NonPaged"].Text = string.Format("{0:N0} MB", s.NonpagedKB / 1024.0);
        barPanel.Invalidate();
    }

    void UpdateProcesses()
    {
        if (!pnlProcesos.Visible) return;
        List<ProcRow> rows;
        try { rows = MemoryReader.GetProcRows(); } catch { return; }
        var filtro = txtFiltro.Text;
        if (!string.IsNullOrEmpty(filtro))
        {
            rows = rows.FindAll(r =>
                r.Nombre.IndexOf(filtro, StringComparison.OrdinalIgnoreCase) >= 0 ||
                r.PID.ToString().IndexOf(filtro, StringComparison.Ordinal) >= 0);
        }
        grid.SuspendLayout();
        grid.Rows.Clear();
        foreach (var r in rows)
            grid.Rows.Add(r.Nombre, r.PID, r.WS, r.Privado, r.CPU);
        grid.ResumeLayout();
        lblProcs.Text = string.Format("{0} procesos", rows.Count);
    }
}
