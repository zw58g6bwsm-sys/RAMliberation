# Genera icono.png e icono.ico para RAMliberation (dibujo vectorial con GDI+).
Add-Type -AssemblyName System.Drawing

function New-RoundedPath([float]$x, [float]$y, [float]$w, [float]$h, [float]$r) {
    $p = New-Object System.Drawing.Drawing2D.GraphicsPath
    $d = $r * 2
    $p.AddArc($x, $y, $d, $d, 180, 90)
    $p.AddArc($x + $w - $d, $y, $d, $d, 270, 90)
    $p.AddArc($x + $w - $d, $y + $h - $d, $d, $d, 0, 90)
    $p.AddArc($x, $y + $h - $d, $d, $d, 90, 90)
    $p.CloseFigure()
    return $p
}

function Get-IconMaster {
    $bmp = New-Object System.Drawing.Bitmap(256, 256)
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g.Clear([System.Drawing.Color]::Transparent)

    $accent = [System.Drawing.Color]::FromArgb(255, 111, 168, 255)

    # Fondo redondeado oscuro
    $bg = New-RoundedPath 4 4 248 248 54
    $g.FillPath((New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(255, 31, 31, 31))), $bg)

    # Pines laterales del chip
    $penPin = New-Object System.Drawing.Pen($accent, 10)
    $penPin.StartCap = [System.Drawing.Drawing2D.LineCap]::Round
    $penPin.EndCap = [System.Drawing.Drawing2D.LineCap]::Round
    for ($i = 0; $i -lt 4; $i++) {
        $yy = 108 + $i * 14
        $g.DrawLine($penPin, 54, $yy, 74, $yy)
        $g.DrawLine($penPin, 182, $yy, 202, $yy)
    }

    # Cuerpo del chip
    $chip = New-RoundedPath 68 68 120 120 18
    $g.FillPath((New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(255, 38, 38, 38))), $chip)
    $penChip = New-Object System.Drawing.Pen($accent, 8)
    $g.DrawPath($penChip, $chip)

    # Nucleo
    $core = New-RoundedPath 96 96 64 64 10
    $g.FillPath((New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(60, 111, 168, 255))), $core)

    # Barras internas
    $penBar = New-Object System.Drawing.Pen($accent, 6)
    $g.DrawLine($penBar, 106, 114, 150, 114)
    $g.DrawLine($penBar, 106, 128, 150, 128)
    $g.DrawLine($penBar, 106, 142, 150, 142)

    # Particulas (memoria liberada)
    $g.FillEllipse((New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(220, 111, 168, 255))), 176, 48, 10, 10)
    $g.FillEllipse((New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(150, 111, 168, 255))), 196, 30, 6, 6)
    $g.FillEllipse((New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(110, 111, 168, 255))), 160, 30, 5, 5)

    $g.Dispose()
    return $bmp
}

$master = Get-IconMaster
$master.Save("$PSScriptRoot\icono.png", [System.Drawing.Imaging.ImageFormat]::Png)

$sizes = @(256, 64, 48, 32, 16)
$pngs = New-Object System.Collections.Generic.List[byte[]]
foreach ($sz in $sizes) {
    $b = New-Object System.Drawing.Bitmap($sz, $sz)
    $gg = [System.Drawing.Graphics]::FromImage($b)
    $gg.InterpolationMode = [System.Drawing.Drawing2D.InterpolationMode]::HighQualityBicubic
    $gg.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
    $gg.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $gg.DrawImage($master, 0, 0, $sz, $sz)
    $ms = New-Object System.IO.MemoryStream
    $b.Save($ms, [System.Drawing.Imaging.ImageFormat]::Png)
    $pngs.Add($ms.ToArray())
    $b.Dispose()
}

$fs = [System.IO.File]::Create("$PSScriptRoot\icono.ico")
$bw = New-Object System.IO.BinaryWriter($fs)
$bw.Write([uint16]0)
$bw.Write([uint16]1)
$bw.Write([uint16]$sizes.Count)
$offset = 6 + 16 * $sizes.Count
for ($i = 0; $i -lt $sizes.Count; $i++) {
    $sz = $sizes[$i]
    $dim = if ($sz -eq 256) { 0 } else { $sz }
    $bw.Write([byte]$dim)
    $bw.Write([byte]$dim)
    $bw.Write([byte]0)
    $bw.Write([byte]0)
    $bw.Write([uint16]1)
    $bw.Write([uint16]32)
    $bw.Write([uint32]$pngs[$i].Length)
    $bw.Write([uint32]$offset)
    $offset += $pngs[$i].Length
}
foreach ($d in $pngs) { $bw.Write($d) }
$bw.Close()

"Generado: $PSScriptRoot\icono.png y $PSScriptRoot\icono.ico"
