# Linea de estado opcional para Claude Code (statusLine type=command). Claude Code entrega por stdin un JSON con
# rate_limits.five_hour / seven_day (used_percentage 0-100, resets_at en epoch) a suscriptores Pro/Max/Ultra.
# Se guarda solo eso y la hora de medicion para que "maestro limits" lo muestre: sin tokens, red, prompts ni
# conversaciones (session_id, transcript_path, cwd y demas campos se descartan). Nunca rompe la interfaz de Claude.
$ErrorActionPreference = 'Stop'
try {
    $data = [Console]::In.ReadToEnd() | ConvertFrom-Json
    $windows = [ordered]@{}
    foreach ($name in @('five_hour', 'seven_day')) {
        $window = if ($data.rate_limits) { $data.rate_limits.$name }
        $used = 0.0
        if ($window -and $null -ne $window.resets_at -and [double]::TryParse([string]$window.used_percentage,
                [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$used)) {
            $windows[$name] = [ordered]@{ used_percentage = $used; resets_at = [int64]$window.resets_at }
        }
    }
    # Sin dato (otra cuenta, primera respuesta pendiente) no se escribe nada: nunca un cero inventado.
    if (!$windows.Count -or !$env:LOCALAPPDATA) { return }
    $dir = Join-Path $env:LOCALAPPDATA 'Maestro\state'
    [void][IO.Directory]::CreateDirectory($dir)
    $path = Join-Path $dir 'claude-rate-limits.json'
    $json = [ordered]@{ version = 1; source = 'claude-code-statusline'; measured_utc = [datetime]::UtcNow.ToString('o'); windows = $windows } |
        ConvertTo-Json -Depth 4 -Compress
    $temp = "$path.$PID.tmp"
    [IO.File]::WriteAllText($temp, $json, (New-Object Text.UTF8Encoding $false))
    if ([IO.File]::Exists($path)) { [IO.File]::Replace($temp, $path, [NullString]::Value) } else { [IO.File]::Move($temp, $path) }
    $labels = @{ five_hour = '5h'; seven_day = '7d' }
    [Console]::Out.Write('Claude ' + (@(foreach ($name in $windows.Keys) {
        '{0} {1}% libre' -f $labels[$name], [int][Math]::Round([Math]::Max(0.0, 100 - $windows[$name].used_percentage), 0, [MidpointRounding]::AwayFromZero)
    }) -join ' | '))
}
catch { }
