# Prueba local y opcional en una consola real (conhost): abre maestro tui en una ventana minimizada,
# inyecta teclas y lee la pantalla. No forma parte de run.ps1 ni de CI: necesita una sesion de escritorio.
# Usa un repo y un runtime temporales; solo ejecuta una vista previa (dry-run), nunca un agente.
# El sondeo corre en un proceso hijo oculto: adjuntarse a otra consola desconectaria esta terminal.
param([string]$Maestro = (Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts\maestro.ps1'), [int]$Probe = 0, [string]$Report = '')
$ErrorActionPreference = 'Stop'
if ($Probe) { Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Text;
public static class MaestroConsoleProbe {
    [StructLayout(LayoutKind.Sequential)] public struct COORD { public short X; public short Y; }
    [StructLayout(LayoutKind.Sequential)] public struct SMALL_RECT { public short Left, Top, Right, Bottom; }
    [StructLayout(LayoutKind.Sequential)] public struct CSBI { public COORD Size; public COORD Cursor; public ushort Attr; public SMALL_RECT Window; public COORD Max; }
    [StructLayout(LayoutKind.Explicit, CharSet = CharSet.Unicode)] public struct KEY_EVENT {
        [FieldOffset(0)] public int KeyDown; [FieldOffset(4)] public short Repeat; [FieldOffset(6)] public short Vk; [FieldOffset(8)] public short Scan;
        [FieldOffset(10)] public char Char; [FieldOffset(12)] public int Control; }
    [StructLayout(LayoutKind.Explicit)] public struct INPUT_RECORD { [FieldOffset(0)] public short EventType; [FieldOffset(4)] public KEY_EVENT Key; }
    [StructLayout(LayoutKind.Sequential)] public struct CURSOR_INFO { public int Size; public bool Visible; }
    [DllImport("kernel32.dll")] static extern bool FreeConsole();
    [DllImport("kernel32.dll")] static extern bool AttachConsole(int pid);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern IntPtr CreateFile(string name, uint access, uint share, IntPtr sec, uint disp, uint flags, IntPtr tmpl);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
    [DllImport("kernel32.dll")] static extern bool GetConsoleScreenBufferInfo(IntPtr h, out CSBI info);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern bool ReadConsoleOutputCharacter(IntPtr h, StringBuilder buf, int len, COORD at, out int read);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern bool WriteConsoleInput(IntPtr h, INPUT_RECORD[] recs, int len, out int written);
    [DllImport("kernel32.dll")] static extern bool GetConsoleCursorInfo(IntPtr h, out CURSOR_INFO info);
    [DllImport("kernel32.dll")] static extern bool GetConsoleMode(IntPtr h, out uint mode);
    [DllImport("kernel32.dll")] static extern uint GetConsoleOutputCP();
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern short VkKeyScan(char c);
    static IntPtr Open(string name) { return CreateFile(name, 0xC0000000, 3, IntPtr.Zero, 3, 0, IntPtr.Zero); }
    public static bool Attach(int pid) { FreeConsole(); return AttachConsole(pid); }
    public static string Screen() {
        IntPtr h = Open("CONOUT$"); CSBI info; GetConsoleScreenBufferInfo(h, out info);
        var sb = new StringBuilder();
        for (short y = info.Window.Top; y <= info.Window.Bottom; y++) {
            var row = new StringBuilder(info.Size.X + 1); int read;
            ReadConsoleOutputCharacter(h, row, info.Size.X, new COORD { X = 0, Y = y }, out read);
            sb.Append(row.ToString(0, Math.Min(read, row.Length)).TrimEnd()).Append('\n');
        }
        CloseHandle(h); return sb.ToString();
    }
    public static string State() {
        IntPtr h = Open("CONOUT$"); CURSOR_INFO c; GetConsoleCursorInfo(h, out c); uint mode; GetConsoleMode(h, out mode);
        CloseHandle(h); return "cursor=" + c.Visible + " mode=0x" + mode.ToString("X") + " codepage=" + GetConsoleOutputCP();
    }
    public static void Key(char c, short vk, int control) {
        IntPtr h = Open("CONIN$");
        if (vk == 0) { short scan = VkKeyScan(c); vk = (short)(scan & 0xFF); if ((scan & 0x100) != 0) control |= 0x10; }
        var recs = new INPUT_RECORD[2];
        for (int i = 0; i < 2; i++) { recs[i].EventType = 1; recs[i].Key.KeyDown = i == 0 ? 1 : 0; recs[i].Key.Repeat = 1; recs[i].Key.Vk = vk; recs[i].Key.Char = c; recs[i].Key.Control = control; }
        int written; WriteConsoleInput(h, recs, 2, out written); CloseHandle(h);
    }
}
'@ }
if (-not $Probe) {
    $failed = 0
    $work = Join-Path ([IO.Path]::GetTempPath()) ('maestro-test-' + [guid]::NewGuid().ToString('N'))
    $repo = Join-Path $work 'repo consola'
    New-Item -ItemType Directory -Path $repo -Force | Out-Null
    & git init -q $repo 2>$null
    & git -C $repo -c user.name=tui -c user.email=tui@example.invalid commit -q --allow-empty -m init 2>$null
    $env:MAESTRO_RUNTIME_PATH = Join-Path $work 'runtime'
    $reportFile = Join-Path $work 'report.txt'
    $command = "Write-Host 'MARCADOR-ANTES'; & '$($Maestro.Replace("'", "''"))' tui --repo '$($repo.Replace("'", "''"))'; Write-Host ('SALIDA=' + `$LASTEXITCODE)"
    $target = Start-Process powershell.exe -ArgumentList @('-NoProfile', '-NoExit', '-Command', $command) -WindowStyle Minimized -PassThru
    try {
        $info = New-Object Diagnostics.ProcessStartInfo 'powershell.exe', ('-NoProfile -STA -File "{0}" -Probe {1} -Report "{2}"' -f $PSCommandPath, $target.Id, $reportFile)
        $info.UseShellExecute = $false; $info.CreateNoWindow = $true
        $prober = [Diagnostics.Process]::Start($info)
        if (-not $prober.WaitForExit(240000)) { $prober.Kill() }
        $lines = if (Test-Path -LiteralPath $reportFile) { @(Get-Content -LiteralPath $reportFile -Encoding UTF8) } else { @("FAIL el sondeo termino con codigo $($prober.ExitCode) sin informe") }
        $lines | ForEach-Object { Write-Output $_ }
        $failed = @($lines | Where-Object { $_ -like 'FAIL*' }).Count
    }
    finally {
        if (-not $target.HasExited) { Stop-Process -Id $target.Id -Force }
        Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
    }
    if ($failed) { Write-Output "FAILED $failed"; exit 1 }
    Write-Output 'ALL OK'; exit 0
}
$log = New-Object Collections.Generic.List[string]
function Wait-Screen([string]$Name, [string]$Pattern, [int]$Seconds = 30) {
    $watch = [Diagnostics.Stopwatch]::StartNew()
    while ($watch.Elapsed.TotalSeconds -lt $Seconds) {
        $screen = [MaestroConsoleProbe]::Screen()
        if ($screen -match $Pattern) { $log.Add("OK  $Name"); return $screen }
        Start-Sleep -Milliseconds 200
    }
    throw "$Name. No aparecio '$Pattern' en:`n$([MaestroConsoleProbe]::Screen())"
}
function Send-Text([string]$Text) { foreach ($char in $Text.ToCharArray()) { [MaestroConsoleProbe]::Key($char, 0, 0) } }
try {
    Start-Sleep -Milliseconds 800
    if (-not [MaestroConsoleProbe]::Attach($Probe)) { throw 'No pude adjuntarme a la consola de prueba.' }
    $before = [MaestroConsoleProbe]::State()
    $null = Wait-Screen 'la TUI abre el panel en la pantalla alternativa' 'Ejecuciones'
    Send-Text '?'; $null = Wait-Screen 'la ayuda se abre con ?' 'Atajos de teclado'
    [MaestroConsoleProbe]::Key([char]27, 0x1B, 0); $null = Wait-Screen 'Esc cierra la ayuda' '(?s)^(?!.*Atajos de teclado).*Ejecuciones'
    Send-Text '2'; $null = Wait-Screen 'el formulario de tarea se abre con 2' 'Nueva tarea'
    Send-Text 'Inspecciona el repo de prueba'; $null = Wait-Screen 'el texto se escribe en el formulario' 'Inspecciona el repo de prueba'
    [MaestroConsoleProbe]::Key([char]0x10, 0x50, 0x0008)
    $null = Wait-Screen 'Ctrl+P lanza una vista previa real y termina' 'Dry-run listo' 90
    [MaestroConsoleProbe]::Key([char]13, 0x0D, 0); $null = Wait-Screen 'Enter abre el resultado en el lector' 'dry-run: el agente no se ejecuto'
    [MaestroConsoleProbe]::Key([char]27, 0x1B, 0); [MaestroConsoleProbe]::Key([char]27, 0x1B, 0)
    $null = Wait-Screen 'el panel lista el run nuevo' '(?s)Ejecuciones.*vista previa'
    Send-Text 'q'
    $after = Wait-Screen 'q sale con codigo 0' 'SALIDA=0'
    if ($after -notmatch 'MARCADOR-ANTES' -or $after -match 'Ejecuciones') { throw "La pantalla previa no se restauro:`n$after" }
    $log.Add('OK  la pantalla previa vuelve sin restos de la TUI')
    $end = [MaestroConsoleProbe]::State()
    if ($before -ne $end) { throw "La consola no quedo como estaba. Antes: $before. Despues: $end" }
    $log.Add("OK  cursor, modo y code page restaurados ($end)")
}
catch { $log.Add("FAIL $($_.Exception.Message)") }
finally { [IO.File]::WriteAllLines($Report, $log, (New-Object Text.UTF8Encoding $false)) }