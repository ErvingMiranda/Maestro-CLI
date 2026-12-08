# Despacho unico para GUI y TUI: el entrypoint de la CLI en un PowerShell STA oculto, con argumentos literales.
function New-MaestroCommandProcessInfo([string]$EntryPoint, [string[]]$Arguments, [string]$WorkingDirectory) {
    $info = New-Object Diagnostics.ProcessStartInfo
    $info.FileName = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $info.Arguments = (@('-STA', '-NoProfile', '-File', $EntryPoint) + $Arguments | ForEach-Object { ConvertTo-WinArg $_ }) -join ' '
    $info.WorkingDirectory = $WorkingDirectory
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $info.StandardOutputEncoding = New-Object Text.UTF8Encoding $false
    $info.StandardErrorEncoding = New-Object Text.UTF8Encoding $false
    return $info
}

function Start-MaestroCommandProcess([string]$EntryPoint, [string[]]$Arguments, [string]$WorkingDirectory = (Get-Location).Path) {
    $process = New-Object Diagnostics.Process
    $process.StartInfo = New-MaestroCommandProcessInfo $EntryPoint $Arguments $WorkingDirectory
    try { [void]$process.Start() }
    catch { $process.Dispose(); throw }
    # Lecturas por linea sondeadas: la salida aparece en vivo y ningun stream llena su buffer.
    return @{
        Process = $process; Id = $process.Id; Arguments = @($Arguments); Started = Get-Date; Watch = [Diagnostics.Stopwatch]::StartNew()
        Lines = New-Object 'Collections.Generic.List[string]'; ExitCode = $null; Done = $false; Cancelled = $false
        Streams = @(
            @{ Reader = $process.StandardOutput; Task = $process.StandardOutput.ReadLineAsync(); Done = $false },
            @{ Reader = $process.StandardError; Task = $process.StandardError.ReadLineAsync(); Done = $false }
        )
    }
}

# Drena lo disponible sin bloquear. Devuelve $true si hubo lineas nuevas o el proceso termino.
function Receive-MaestroCommandOutput([hashtable]$Session) {
    if ($Session.Done) { return $false }
    $changed = $false
    foreach ($stream in $Session.Streams) {
        while (-not $stream.Done -and $stream.Task.IsCompleted) {
            $line = $stream.Task.GetAwaiter().GetResult()
            if ($null -eq $line) { $stream.Done = $true; break }
            # ponytail: 5000 lineas en memoria; el detalle completo queda en los logs del run.
            if ($Session.Lines.Count -lt 5000) { $Session.Lines.Add($line) }
            elseif ($Session.Lines.Count -eq 5000) { $Session.Lines.Add('[Maestro: salida recortada; consulta los archivos del run]') }
            $changed = $true
            $stream.Task = $stream.Reader.ReadLineAsync()
        }
    }
    if ($Session.Process.HasExited -and -not @($Session.Streams | Where-Object { -not $_.Done }).Count) {
        $Session.ExitCode = $Session.Process.ExitCode
        $Session.Done = $true
        $Session.Watch.Stop()
        $Session.Process.Dispose()
        $changed = $true
    }
    return $changed
}

# El arbol completo: el core lanza el driver como proceso hijo.
function Stop-MaestroProcessTree([int]$ProcessId) {
    $killer = New-Object Diagnostics.ProcessStartInfo
    $killer.FileName = Join-Path $env:SystemRoot 'System32\taskkill.exe'
    $killer.Arguments = "/PID $ProcessId /T /F"
    $killer.UseShellExecute = $false
    $killer.CreateNoWindow = $true
    $kill = [Diagnostics.Process]::Start($killer)
    [void]$kill.WaitForExit(5000)
    $kill.Dispose()
}

# Comandos breves de lectura (diff) mientras otro comando sigue en curso.
function Invoke-MaestroCommandCapture([string]$EntryPoint, [string[]]$Arguments, [int]$TimeoutSec = 60) {
    $powershell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $captured = Invoke-Captured $powershell (@('-STA', '-NoProfile', '-File', $EntryPoint) + $Arguments) (Get-Location).Path '' $TimeoutSec
    return @{ Code = [int]$captured.ExitCode; Text = ([string]$captured.Stdout + [string]$captured.Stderr).TrimEnd() }
}

function Invoke-MaestroMenu([string]$EntryPoint, [string]$Version, [string]$Repo = '') {
    Invoke-MaestroTui $EntryPoint $Version 'home' $Repo
}
