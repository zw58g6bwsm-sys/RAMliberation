# RAMliberation

Inspector de memoria para Windows inspirado en [RAMMap](https://learn.microsoft.com/sysinternals/downloads/rammap) de Sysinternals, hecho en C# + WinForms (sin dependencias) y también disponible en PowerShell.

## Descarga

- **Código fuente (ZIP):** [RAMliberation-main.zip](https://github.com/zw58g6bwsm-sys/RAMliberation/archive/refs/heads/main.zip), o clona el repositorio:
  `git clone https://github.com/zw58g6bwsm-sys/RAMliberation.git`
- **Ejecutable compilado:** `RAMliberation.exe` está disponible en [Releases](https://github.com/zw58g6bwsm-sys/RAMliberation/releases). También puedes compilarlo tú mismo con `.\compilar.ps1`.

## Uso

- Doble clic en `RAMliberation.exe` (versión C# compilada; pide UAC), o
- Doble clic en `Iniciar.vbs` (versión PowerShell; pide UAC y arranca como administrador, sin ventana de consola), o
- `powershell -ExecutionPolicy Bypass -File RAMliberation.ps1`
- Modo consola (sin interfaz): `RAMliberation.exe -Consola` o `powershell -ExecutionPolicy Bypass -File RAMliberation.ps1 -Consola`

## Compilar

`.\compilar.ps1` genera `RAMliberation.exe` desde `RAMliberation.cs` con el compilador `csc.exe` incluido en Windows (parámetro `-SinAdmin` para compilar sin pedir UAC al abrir).

## Variante HUD (`Iniciar-HUD.vbs`)

Versión flotante, semitransparente y minimalista de solo lectura:

- Ventana sin bordes, esquinas redondeadas, siempre visible (topmost).
- Opacidad 88 % por defecto, ajustable con `+` / `-` (del 25 % al 100 %).
- `esc` cierra; se puede arrastrar desde cualquier punto.
- Muestra uso de memoria, barra de composición, 6 métricas y número de procesos.

## Qué muestra

**Pestaña Resumen** (se actualiza cada 2,5 s)
- Barra de composición de memoria física: en uso, modificada, en espera (standby) y libre/zero.
- Memoria física total, en uso, disponible, standby, modificada, libre, caché del sistema.
- Commit usado y límite de commit.
- Pool paginado y no paginado.
- Porcentaje de uso.

**Pestaña Procesos**
- Todos los procesos ordenados por working set: WS, memoria privada, paginado, CPU y prioridad.
- Filtro por nombre o PID. Se puede pausar la auto-actualización para ordenar/explorar.

**Pestaña Acciones** (requieren administrador)
- Vaciar lista standby (equivale a *Empty Standby List* de RAMMap).
- Vaciar lista de páginas modificadas (las escribe a disco).
- Vaciar working sets de todos los procesos.

## Diferencias con RAMMap

RAMMap muestra además el detalle a nivel de páginas físicas (file summary, priority summary, físicas por archivo...), lo que requiere APIs nativas profundas. RAMliberation cubre el uso práctico: composición de memoria, procesos y liberación de listas, usando contadores de rendimiento de Windows y `NtSetSystemInformation`.

## Requisitos

Windows 10/11 con PowerShell 5.1 (incluido de serie). No requiere instalación.
