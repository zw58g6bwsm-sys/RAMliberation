param([switch]$Consola)
# ============================================================
#  RAMliberation - visor y liberador de memoria al estilo RAMMap
#  Uso con interfaz:  Iniciar.vbs  (o .\RAMliberation.ps1)
#  Uso en consola:    .\RAMliberation.ps1 -Consola
# ============================================================

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

# ---------- Funciones nativas (P/Invoke) ----------
$nativeCode = @'
using System;
using System.Runtime.InteropServices;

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
            if (!OpenProcessToken(System.Diagnostics.Process.GetCurrentProcess().Handle, 0x0020 | 0x0008, ref hToken)) return false;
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
'@
if (-not ('MemTools' -as [type])) { Add-Type -TypeDefinition $nativeCode }

$script:isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

# ---------- Lectura de datos ----------
function Get-Num {
    param($Obj, [string]$Name)
    $p = $Obj.PSObject.Properties[$Name]
    if ($p -and $null -ne $p.Value) { [uint64]$p.Value } else { [uint64]0 }
}

function Get-MemSummary {
    $os = Get-CimInstance Win32_OperatingSystem
    $mem = $null
    try { $mem = Get-CimInstance Win32_PerfRawData_PerfOS_Memory -ErrorAction Stop } catch { }

    $totalKB = [uint64]$os.TotalVisibleMemorySize
    if ($mem) {
        $availableKB = [uint64]((Get-Num $mem 'AvailableBytes') / 1KB)
        $cacheKB     = [uint64]((Get-Num $mem 'CacheBytes') / 1KB)
        $standbyKB   = [uint64](((Get-Num $mem 'StandbyCacheCoreBytes') + (Get-Num $mem 'StandbyCacheNormalPriorityBytes') + (Get-Num $mem 'StandbyCacheReserveBytes')) / 1KB)
        $modifiedKB  = [uint64]((Get-Num $mem 'ModifiedPageListBytes') / 1KB)
        $freeKB      = [uint64]((Get-Num $mem 'FreeAndZeroPageListBytes') / 1KB)
        $pagedKB     = [uint64]((Get-Num $mem 'PoolPagedBytes') / 1KB)
        $nonpagedKB  = [uint64]((Get-Num $mem 'PoolNonpagedBytes') / 1KB)
        $committedKB = [uint64]((Get-Num $mem 'CommittedBytes') / 1KB)
        $commitLimKB = [uint64]((Get-Num $mem 'CommitLimit') / 1KB)
    } else {
        $availableKB = [uint64]$os.FreePhysicalMemory
        $cacheKB = 0; $standbyKB = 0; $modifiedKB = 0; $freeKB = 0
        $pagedKB = 0; $nonpagedKB = 0
        $committedKB = [uint64]$os.TotalVirtualMemorySize - [uint64]$os.FreeVirtualMemory
        $commitLimKB = [uint64]$os.TotalVirtualMemorySize
    }

    $inUseKB = 0
    if ($totalKB -gt $availableKB) { $inUseKB = $totalKB - $availableKB }
    $pct = 0
    if ($totalKB -gt 0) { $pct = [math]::Round(($inUseKB / $totalKB) * 100, 1) }

    [pscustomobject]@{
        totalKB      = $totalKB
        inUseKB      = $inUseKB
        availableKB  = $availableKB
        standbyKB    = $standbyKB
        modifiedKB   = $modifiedKB
        freeKB       = $freeKB
        cacheKB      = $cacheKB
        committedKB  = $committedKB
        commitLimitKB = $commitLimKB
        pagedKB      = $pagedKB
        nonpagedKB   = $nonpagedKB
        pct          = $pct
    }
}

function Get-ProcRows {
    Get-Process -ErrorAction SilentlyContinue | ForEach-Object {
        $ws    = [math]::Round($_.WorkingSet64 / 1MB, 1)
        $priv  = [math]::Round($_.PrivateMemorySize64 / 1MB, 1)
        $cpu = 0
        if ($_.CPU) { $cpu = [math]::Round($_.CPU, 1) }
        [pscustomobject]@{
            Nombre        = $_.ProcessName
            PID           = $_.Id
            'WS (MB)'     = $ws
            'Privado (MB)' = $priv
            'CPU (s)'     = $cpu
        }
    } | Sort-Object 'WS (MB)' -Descending
}

# ---------- Modo consola (sin interfaz) ----------
if ($Consola) {
    $s = Get-MemSummary
    "=== Memoria fisica ==="
    [pscustomobject]@{
        'Total (GB)'      = [math]::Round($s.totalKB / 1MB, 1)
        'En uso (GB)'     = [math]::Round($s.inUseKB / 1MB, 1)
        'Disponible (GB)' = [math]::Round($s.availableKB / 1MB, 1)
        'Standby (GB)'    = [math]::Round($s.standbyKB / 1MB, 1)
        'Modificada (MB)' = [math]::Round($s.modifiedKB / 1KB, 0)
        'Libre/Zero (GB)' = [math]::Round($s.freeKB / 1MB, 1)
        'Cache (GB)'      = [math]::Round($s.cacheKB / 1MB, 1)
        'Commit (GB)'     = ('{0:N1} / {1:N1}' -f ($s.committedKB / 1MB), ($s.commitLimitKB / 1MB))
        'Pool pag (MB)'   = [math]::Round($s.pagedKB / 1KB, 0)
        'Pool no pag (MB)'= [math]::Round($s.nonpagedKB / 1KB, 0)
        'Uso %'           = $s.pct
    } | Format-List
    ""
    "=== Top 15 procesos por working set ==="
    Get-ProcRows | Select-Object -First 15 | Format-Table -AutoSize
    if ($script:isAdmin) { "Ejecutando como administrador." } else { "Sin privilegios de administrador (las acciones de liberado no estaran disponibles)." }
    return
}

# ---------- Interfaz grafica (minimalista) ----------
[System.Windows.Forms.Application]::EnableVisualStyles()

$colBg      = [System.Drawing.Color]::FromArgb(24, 24, 24)
$colSurface = [System.Drawing.Color]::FromArgb(31, 31, 31)
$colHover   = [System.Drawing.Color]::FromArgb(38, 38, 38)
$colText    = [System.Drawing.Color]::FromArgb(224, 224, 224)
$colMuted   = [System.Drawing.Color]::FromArgb(130, 130, 130)
$colAccent  = [System.Drawing.Color]::FromArgb(111, 168, 255)
$colInUse   = [System.Drawing.Color]::FromArgb(95, 140, 200)
$colMod     = [System.Drawing.Color]::FromArgb(196, 150, 90)
$colStandby = [System.Drawing.Color]::FromArgb(150, 160, 95)
$colFree    = [System.Drawing.Color]::FromArgb(66, 66, 66)

$form = New-Object System.Windows.Forms.Form
$form.Text = 'RAMliberation'
$form.Size = New-Object System.Drawing.Size(980, 660)
$form.MinimumSize = New-Object System.Drawing.Size(760, 520)
$form.StartPosition = 'CenterScreen'
$form.Font = New-Object System.Drawing.Font('Segoe UI', 9)
$form.BackColor = $colBg
$form.ForeColor = $colText

$root = New-Object System.Windows.Forms.TableLayoutPanel
$root.Dock = 'Fill'
$root.ColumnCount = 2
$root.RowCount = 1
$root.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle ([System.Windows.Forms.SizeType]::Absolute, 150))) | Out-Null
$root.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle ([System.Windows.Forms.SizeType]::Percent, 100))) | Out-Null
$form.Controls.Add($root)

# ----- Riel lateral -----
$rail = New-Object System.Windows.Forms.FlowLayoutPanel
$rail.Dock = 'Fill'
$rail.FlowDirection = 'TopDown'
$rail.WrapContents = $false
$rail.BackColor = $colBg
$rail.Padding = New-Object System.Windows.Forms.Padding(10, 16, 10, 10)
$root.Controls.Add($rail, 0, 0)

$lblTitle = New-Object System.Windows.Forms.Label
$lblTitle.Text = 'RAMliberation'
$lblTitle.AutoSize = $true
$lblTitle.Font = New-Object System.Drawing.Font('Segoe UI Light', 12)
$lblTitle.ForeColor = $colText
$lblTitle.Margin = New-Object System.Windows.Forms.Padding(4, 0, 0, 22)
$rail.Controls.Add($lblTitle)

$script:navButtons = @{}
$script:pages = @{}
function New-NavButton {
    param([string]$Text, [string]$Key)
    $b = New-Object System.Windows.Forms.Button
    $b.Text = $Text
    $b.Size = New-Object System.Drawing.Size(130, 32)
    $b.FlatStyle = 'Flat'
    $b.FlatAppearance.BorderSize = 0
    $b.FlatAppearance.MouseOverBackColor = $colHover
    $b.FlatAppearance.MouseDownBackColor = $colHover
    $b.TextAlign = 'MiddleLeft'
    $b.Padding = New-Object System.Windows.Forms.Padding(10, 0, 0, 0)
    $b.BackColor = $colBg
    $b.ForeColor = $colMuted
    $b.Margin = New-Object System.Windows.Forms.Padding(0, 1, 0, 1)
    $b.Cursor = 'Hand'
    $script:navButtons[$Key] = $b
    $rail.Controls.Add($b)
    return $b
}
$navResumen  = New-NavButton 'Resumen' 'Resumen'
$navProcesos = New-NavButton 'Procesos' 'Procesos'
$navAcciones = New-NavButton 'Acciones' 'Acciones'

# ----- Contenido -----
$content = New-Object System.Windows.Forms.Panel
$content.Dock = 'Fill'
$content.BackColor = $colBg
$root.Controls.Add($content, 1, 0)

function Show-Page {
    param([string]$Name)
    foreach ($k in $script:pages.Keys) { $script:pages[$k].Visible = ($k -eq $Name) }
    foreach ($k in $script:navButtons.Keys) {
        if ($k -eq $Name) {
            $script:navButtons[$k].ForeColor = $colText
            $script:navButtons[$k].BackColor = $colSurface
        } else {
            $script:navButtons[$k].ForeColor = $colMuted
            $script:navButtons[$k].BackColor = $colBg
        }
    }
    if ($Name -eq 'Procesos') { Update-Processes }
}

# ===== Pagina Resumen =====
$pnlResumen = New-Object System.Windows.Forms.Panel
$pnlResumen.Dock = 'Fill'
$pnlResumen.BackColor = $colBg
$pnlResumen.Padding = New-Object System.Windows.Forms.Padding(34, 26, 34, 26)
$script:pages['Resumen'] = $pnlResumen
$content.Controls.Add($pnlResumen)

$stack = New-Object System.Windows.Forms.TableLayoutPanel
$stack.Dock = 'Fill'
$stack.ColumnCount = 1
$stack.RowCount = 4
$stack.RowStyles.Add((New-Object System.Windows.Forms.RowStyle ([System.Windows.Forms.SizeType]::Absolute, 56))) | Out-Null
$stack.RowStyles.Add((New-Object System.Windows.Forms.RowStyle ([System.Windows.Forms.SizeType]::Absolute, 24))) | Out-Null
$stack.RowStyles.Add((New-Object System.Windows.Forms.RowStyle ([System.Windows.Forms.SizeType]::Absolute, 40))) | Out-Null
$stack.RowStyles.Add((New-Object System.Windows.Forms.RowStyle ([System.Windows.Forms.SizeType]::Percent, 100))) | Out-Null
$pnlResumen.Controls.Add($stack)

$lblPct = New-Object System.Windows.Forms.Label
$lblPct.Text = '-'
$lblPct.AutoSize = $true
$lblPct.Font = New-Object System.Drawing.Font('Segoe UI Light', 30)
$lblPct.ForeColor = $colText
$lblPct.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 0)
$stack.Controls.Add($lblPct, 0, 0)

$lblSub = New-Object System.Windows.Forms.Label
$lblSub.Text = ''
$lblSub.AutoSize = $true
$lblSub.ForeColor = $colMuted
$lblSub.Margin = New-Object System.Windows.Forms.Padding(2, 0, 0, 0)
$stack.Controls.Add($lblSub, 0, 1)

$barPanel = New-Object System.Windows.Forms.Panel
$barPanel.Dock = 'Fill'
$barPanel.Margin = New-Object System.Windows.Forms.Padding(0, 6, 0, 18)
$barPanel.add_Paint({
    param($sender, $e)
    $e.Graphics.Clear($colBg)
    if (-not $script:summary -or $script:summary.totalKB -le 0) { return }
    $total = [double]$script:summary.totalKB
    $segments = @(
        @{ val = [double]$script:summary.inUseKB;    color = $colInUse },
        @{ val = [double]$script:summary.modifiedKB; color = $colMod },
        @{ val = [double]$script:summary.standbyKB;  color = $colStandby },
        @{ val = [double]$script:summary.freeKB;     color = $colFree }
    )
    $x = 0.0
    foreach ($seg in $segments) {
        $w = [math]::Floor(($seg.val / $total) * $sender.Width)
        $brush = New-Object System.Drawing.SolidBrush($seg.color)
        $e.Graphics.FillRectangle($brush, [int]$x, 0, [int]$w, $sender.Height)
        $brush.Dispose()
        $x += $w
    }
})
$stack.Controls.Add($barPanel, 0, 2)

$metrics = New-Object System.Windows.Forms.TableLayoutPanel
$metrics.Dock = 'Fill'
$metrics.ColumnCount = 2
$metrics.AutoScroll = $true
$metrics.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle ([System.Windows.Forms.SizeType]::Percent, 50))) | Out-Null
$metrics.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle ([System.Windows.Forms.SizeType]::Percent, 50))) | Out-Null
$stack.Controls.Add($metrics, 0, 3)

$metricDefs = @(
    @{ Key = 'Available'; Label = 'Disponible' },
    @{ Key = 'Standby';   Label = 'En espera' },
    @{ Key = 'Modified';  Label = 'Modificada' },
    @{ Key = 'Cache';     Label = 'Cache del sistema' },
    @{ Key = 'Committed'; Label = 'Commit usado' },
    @{ Key = 'Paged';     Label = 'Pool paginado' },
    @{ Key = 'NonPaged';  Label = 'Pool no paginado' }
)
$script:statLabels = @{}
foreach ($m in $metricDefs) {
    $lblName = New-Object System.Windows.Forms.Label
    $lblName.Text = $m.Label
    $lblName.AutoSize = $true
    $lblName.ForeColor = $colMuted
    $lblName.Margin = New-Object System.Windows.Forms.Padding(0, 7, 0, 7)
    $metrics.Controls.Add($lblName)

    $lblVal = New-Object System.Windows.Forms.Label
    $lblVal.Text = '-'
    $lblVal.AutoSize = $true
    $lblVal.ForeColor = $colText
    $lblVal.Margin = New-Object System.Windows.Forms.Padding(0, 7, 0, 7)
    $metrics.Controls.Add($lblVal)

    $script:statLabels[$m.Key] = $lblVal
}

# ===== Pagina Procesos =====
$pnlProcesos = New-Object System.Windows.Forms.Panel
$pnlProcesos.Dock = 'Fill'
$pnlProcesos.BackColor = $colBg
$pnlProcesos.Padding = New-Object System.Windows.Forms.Padding(28, 22, 28, 18)
$script:pages['Procesos'] = $pnlProcesos
$content.Controls.Add($pnlProcesos)

$grid = New-Object System.Windows.Forms.DataGridView
$grid.Dock = 'Fill'
$grid.ReadOnly = $true
$grid.AllowUserToAddRows = $false
$grid.AllowUserToDeleteRows = $false
$grid.AllowUserToResizeRows = $false
$grid.RowHeadersVisible = $false
$grid.SelectionMode = 'FullRowSelect'
$grid.AutoSizeColumnsMode = 'Fill'
$grid.BackgroundColor = $colBg
$grid.BorderStyle = 'None'
$grid.CellBorderStyle = 'None'
$grid.ColumnHeadersBorderStyle = 'None'
$grid.EnableHeadersVisualStyles = $false
$grid.ShowCellToolTips = $false
$grid.DefaultCellStyle.BackColor = $colBg
$grid.DefaultCellStyle.ForeColor = $colText
$grid.DefaultCellStyle.SelectionBackColor = $colHover
$grid.DefaultCellStyle.SelectionForeColor = $colText
$grid.DefaultCellStyle.Padding = New-Object System.Windows.Forms.Padding(6, 0, 6, 0)
$grid.ColumnHeadersDefaultCellStyle.BackColor = $colBg
$grid.ColumnHeadersDefaultCellStyle.ForeColor = $colMuted
$grid.ColumnHeadersDefaultCellStyle.SelectionBackColor = $colBg
$grid.ColumnHeadersHeight = 30
$grid.RowTemplate.Height = 26
try {
    $dbProp = $grid.GetType().GetProperty('DoubleBuffered', [System.Reflection.BindingFlags]::Instance -bor [System.Reflection.BindingFlags]::NonPublic)
    $dbProp.SetValue($grid, $true, $null)
} catch { }
foreach ($c in 'Nombre', 'PID', 'WS (MB)', 'Privado (MB)', 'CPU (s)') {
    $grid.Columns.Add($c, $c) | Out-Null
}
for ($i = 1; $i -le 4; $i++) {
    $grid.Columns[$i].DefaultCellStyle.Alignment = 'MiddleRight'
}
$pnlProcesos.Controls.Add($grid)

$panelTop = New-Object System.Windows.Forms.FlowLayoutPanel
$panelTop.Dock = 'Top'
$panelTop.Height = 32
$panelTop.BackColor = $colBg
$panelTop.WrapContents = $false
$pnlProcesos.Controls.Add($panelTop)

$lblFiltro = New-Object System.Windows.Forms.Label
$lblFiltro.Text = 'Filtrar'
$lblFiltro.AutoSize = $true
$lblFiltro.ForeColor = $colMuted
$lblFiltro.Margin = New-Object System.Windows.Forms.Padding(2, 9, 8, 0)
$panelTop.Controls.Add($lblFiltro)

$txtFiltro = New-Object System.Windows.Forms.TextBox
$txtFiltro.Width = 200
$txtFiltro.BorderStyle = 'None'
$txtFiltro.BackColor = $colSurface
$txtFiltro.ForeColor = $colText
$txtFiltro.Margin = New-Object System.Windows.Forms.Padding(0, 6, 16, 0)
$panelTop.Controls.Add($txtFiltro)

$chkAuto = New-Object System.Windows.Forms.CheckBox
$chkAuto.Text = 'auto'
$chkAuto.Checked = $true
$chkAuto.AutoSize = $true
$chkAuto.ForeColor = $colMuted
$chkAuto.Margin = New-Object System.Windows.Forms.Padding(0, 8, 0, 0)
$panelTop.Controls.Add($chkAuto)

$lblProcs = New-Object System.Windows.Forms.Label
$lblProcs.Dock = 'Bottom'
$lblProcs.Height = 20
$lblProcs.Text = ''
$lblProcs.ForeColor = $colMuted
$pnlProcesos.Controls.Add($lblProcs)

# ===== Pagina Acciones =====
$pnlAcciones = New-Object System.Windows.Forms.Panel
$pnlAcciones.Dock = 'Fill'
$pnlAcciones.BackColor = $colBg
$pnlAcciones.Padding = New-Object System.Windows.Forms.Padding(28, 22, 28, 18)
$script:pages['Acciones'] = $pnlAcciones
$content.Controls.Add($pnlAcciones)

$tlpAcc = New-Object System.Windows.Forms.TableLayoutPanel
$tlpAcc.Dock = 'Fill'
$tlpAcc.ColumnCount = 1
for ($i = 0; $i -lt 5; $i++) { $tlpAcc.RowStyles.Add((New-Object System.Windows.Forms.RowStyle ([System.Windows.Forms.SizeType]::Absolute, 40))) | Out-Null }
$tlpAcc.RowStyles.Add((New-Object System.Windows.Forms.RowStyle ([System.Windows.Forms.SizeType]::Percent, 100))) | Out-Null
$tlpAcc.RowCount = 6
$tlpAcc.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle ([System.Windows.Forms.SizeType]::Percent, 100))) | Out-Null
$pnlAcciones.Controls.Add($tlpAcc)

function New-FlatButton {
    param([string]$Text)
    $b = New-Object System.Windows.Forms.Button
    $b.Text = $Text
    $b.Dock = 'Fill'
    $b.FlatStyle = 'Flat'
    $b.FlatAppearance.BorderSize = 0
    $b.FlatAppearance.MouseOverBackColor = $colHover
    $b.FlatAppearance.MouseDownBackColor = $colHover
    $b.TextAlign = 'MiddleLeft'
    $b.Padding = New-Object System.Windows.Forms.Padding(8, 0, 0, 0)
    $b.BackColor = $colBg
    $b.ForeColor = $colText
    $b.Margin = New-Object System.Windows.Forms.Padding(0, 0, 0, 2)
    $b.Cursor = 'Hand'
    return $b
}

$lblIntro = New-Object System.Windows.Forms.Label
$lblIntro.Text = 'Liberar memoria'
$lblIntro.AutoSize = $true
$lblIntro.ForeColor = $colMuted
$lblIntro.Margin = New-Object System.Windows.Forms.Padding(2, 2, 0, 8)
$tlpAcc.Controls.Add($lblIntro, 0, 0)

$btnStandby = New-FlatButton 'Vaciar lista standby'
$tlpAcc.Controls.Add($btnStandby, 0, 1)

$btnModified = New-FlatButton 'Vaciar listas modificadas'
$tlpAcc.Controls.Add($btnModified, 0, 2)

$btnEmptyWs = New-FlatButton 'Vaciar working sets'
$tlpAcc.Controls.Add($btnEmptyWs, 0, 3)

$lblAdmin = New-Object System.Windows.Forms.Label
$lblAdmin.AutoSize = $true
$lblAdmin.Margin = New-Object System.Windows.Forms.Padding(2, 8, 0, 4)
if ($script:isAdmin) {
    $lblAdmin.Text = 'Ejecutando como administrador'
    $lblAdmin.ForeColor = $colMuted
} else {
    $lblAdmin.Text = 'Sin privilegios de administrador'
    $lblAdmin.ForeColor = $colMuted
}
$tlpAcc.Controls.Add($lblAdmin, 0, 4)

$logBox = New-Object System.Windows.Forms.TextBox
$logBox.Multiline = $true
$logBox.ReadOnly = $true
$logBox.Dock = 'Fill'
$logBox.ScrollBars = 'Vertical'
$logBox.BorderStyle = 'None'
$logBox.BackColor = $colSurface
$logBox.ForeColor = $colMuted
$logBox.Font = New-Object System.Drawing.Font('Consolas', 8.5)
$logBox.Margin = New-Object System.Windows.Forms.Padding(0, 6, 0, 0)
$tlpAcc.Controls.Add($logBox, 0, 5)

# ---------- Logica de la interfaz ----------
$script:summary = $null
$script:autoRefresh = $true
$script:grid = $grid
$script:txtFiltro = $txtFiltro
$script:lblProcs = $lblProcs
$script:barPanel = $barPanel
$script:logBox = $logBox
$script:pnlProcesos = $pnlProcesos
$script:lblPct = $lblPct
$script:lblSub = $lblSub

function Add-Log {
    param([string]$Msg)
    $line = ('{0:HH:mm:ss}  {1}{2}' -f (Get-Date), $Msg, [Environment]::NewLine)
    $script:logBox.AppendText($line)
}

function Update-Summary {
    try { $s = Get-MemSummary } catch { return }
    $script:summary = $s
    $script:lblPct.Text = ('{0:N1} %' -f $s.pct)
    $script:lblSub.Text = ('{0:N1} GB en uso de {1:N1} GB' -f ($s.inUseKB / 1MB), ($s.totalKB / 1MB))
    $script:statLabels['Available'].Text = ('{0:N1} GB' -f ($s.availableKB / 1MB))
    $script:statLabels['Standby'].Text   = ('{0:N1} GB' -f ($s.standbyKB / 1MB))
    $script:statLabels['Modified'].Text  = ('{0:N0} MB' -f ($s.modifiedKB / 1KB))
    $script:statLabels['Cache'].Text     = ('{0:N1} GB' -f ($s.cacheKB / 1MB))
    $script:statLabels['Committed'].Text = ('{0:N1} / {1:N1} GB' -f ($s.committedKB / 1MB), ($s.commitLimitKB / 1MB))
    $script:statLabels['Paged'].Text     = ('{0:N0} MB' -f ($s.pagedKB / 1KB))
    $script:statLabels['NonPaged'].Text  = ('{0:N0} MB' -f ($s.nonpagedKB / 1KB))
    $script:barPanel.Invalidate()
}

function Update-Processes {
    if (-not $script:pnlProcesos.Visible) { return }
    try { $rows = Get-ProcRows } catch { return }
    $filtro = $script:txtFiltro.Text
    if ($filtro) {
        $rows = $rows | Where-Object { $_.Nombre -like "*$filtro*" -or "$($_.PID)" -like "*$filtro*" }
    }
    $script:grid.SuspendLayout()
    $script:grid.Rows.Clear()
    foreach ($r in $rows) {
        $script:grid.Rows.Add($r.Nombre, $r.PID, $r.'WS (MB)', $r.'Privado (MB)', $r.'CPU (s)') | Out-Null
    }
    $script:grid.ResumeLayout()
    $script:lblProcs.Text = ('{0} procesos' -f @($rows).Count)
}

$navResumen.add_Click({ Show-Page 'Resumen' })
$navProcesos.add_Click({ Show-Page 'Procesos' })
$navAcciones.add_Click({ Show-Page 'Acciones' })
$txtFiltro.add_TextChanged({ Update-Processes })
$chkAuto.add_CheckedChanged({ $script:autoRefresh = $chkAuto.Checked })

$form.add_Load({
    Show-Page 'Resumen'
    Update-Summary
    if ($script:isAdmin) { Add-Log 'Iniciado como administrador.' }
    else { Add-Log 'Sin privilegios de administrador.' }
})

$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = 2500
$timer.add_Tick({
    if (-not $script:autoRefresh) { return }
    Update-Summary
    Update-Processes
})
$timer.Start()

$btnStandby.add_Click({
    if (-not $script:isAdmin) { Add-Log 'Falta ejecutar como administrador.'; return }
    $r = [MemTools]::MemoryListCommand(4)
    if ($r -eq 0) { Add-Log 'Lista standby vaciada.' } else {
        Add-Log ('Error NTSTATUS 0x{0:X8}' -f $r)
        if ($r -eq -1073741727) { Add-Log 'Privilegio SeProfileSingleProcess no disponible: ejecuta RAMliberation como administrador (Iniciar.vbs).' }
    }
    Update-Summary
})

$btnModified.add_Click({
    if (-not $script:isAdmin) { Add-Log 'Falta ejecutar como administrador.'; return }
    $resp = [System.Windows.Forms.MessageBox]::Show('Esto escribe las paginas modificadas a disco y puede tardar unos segundos. Continuar?', 'RAMliberation', [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question)
    if ($resp -ne [System.Windows.Forms.DialogResult]::Yes) { return }
    $r = [MemTools]::MemoryListCommand(3)
    if ($r -eq 0) { Add-Log 'Listas modificadas vaciadas.' } else {
        Add-Log ('Error NTSTATUS 0x{0:X8}' -f $r)
        if ($r -eq -1073741727) { Add-Log 'Privilegio SeProfileSingleProcess no disponible: ejecuta RAMliberation como administrador (Iniciar.vbs).' }
    }
    Update-Summary
})

$btnEmptyWs.add_Click({
    if (-not $script:isAdmin) { Add-Log 'Falta ejecutar como administrador.'; return }
    $ok = 0
    $fail = 0
    foreach ($p in Get-Process -ErrorAction SilentlyContinue) {
        try {
            if ([MemTools]::EmptyWorkingSetProcess($p.Handle)) { $ok++ } else { $fail++ }
        } catch { $fail++ }
    }
    Add-Log ('Working sets: {0} OK, {1} no accesibles.' -f $ok, $fail)
    Update-Summary
})

$form.add_FormClosed({ $timer.Stop() })

$form.ShowDialog() | Out-Null
