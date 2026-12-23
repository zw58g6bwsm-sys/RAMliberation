# Compila RAMliberation.cs a RAMliberation.exe con el compilador incluido en Windows.
param([switch]$SinAdmin)

$csc = "$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
if (-not (Test-Path $csc)) { $csc = "$env:WINDIR\Microsoft.NET\Framework\v4.0.30319\csc.exe" }

$args = @(
    '/nologo', '/target:winexe', '/optimize+', '/codepage:65001',
    '/reference:System.dll', '/reference:System.Core.dll',
    '/reference:System.Windows.Forms.dll', '/reference:System.Drawing.dll',
    '/reference:System.Management.dll'
)
if (-not $SinAdmin) { $args += "/win32manifest:$PSScriptRoot\app.manifest" }
if (Test-Path "$PSScriptRoot\icono.ico") { $args += "/win32icon:$PSScriptRoot\icono.ico" }
$args += @("/out:$PSScriptRoot\RAMliberation.exe", "$PSScriptRoot\RAMliberation.cs")

& $csc @args
if ($LASTEXITCODE -eq 0) { "Compilado: $PSScriptRoot\RAMliberation.exe" }
