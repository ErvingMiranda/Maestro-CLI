# Consulta de uso. No lanza una tarea de implementacion ni lee tokens del disco.
$script:MaestroLimitsCodexTimeoutSec = 30
$script:MaestroLimitsClaudeTimeoutSec = 45

function Get-MaestroLimitsQuoted([string]$Text) {
    if (Get-Command ConvertTo-WinArg -ErrorAction SilentlyContinue) { return (ConvertTo-WinArg $Text) }
    if ($null -eq $Text -or $Text.Length -eq 0) { return '""' }
    if ($Text -notmatch '[\s"]') { return $Text }
    return '"' + ($Text -replace '"', '\"') + '"'
}

function Hide-MaestroLimitsSecret([string]$Text) {
    if (-not $Text) { return '' }
    $clean = [regex]::Replace($Text, '(?i)(sk-[A-Za-z0-9_\-]+|bearer\s+\S+|api[_-]?key\s*[=:]\s*\S+|token\s*[=:]\s*\S+|session(key|id)?\s*[=:]\s*\S+)', '[redactado]')
    $clean = ($clean -replace '\s+', ' ').Trim()
    if ($clean.Length -gt 140) { $clean = $clean.Substring(0, 140) }
    return $clean
}

function Test-MaestroLimitsAuthText([string]$Text) {
    if (-not $Text) { return $false }
    return $Text -match '(?i)(not logged in|not authenticated|unauthori[sz]ed|authentication required|login required|please (log|sign) in|auth required)'
}

function Find-MaestroLimitsTool([string]$Name) {
    $cmd = Get-Command $Name -ErrorAction SilentlyContinue
    if (-not $cmd) { return $null }
    $source = [string]$cmd.Source
    if ($source -like '*.exe') { return @{ File = $source; Prefix = @() } }
    $dir = Split-Path -Parent $source
    if ($Name -eq 'codex') {
        $js = Join-Path $dir 'node_modules\@openai\codex\bin\codex.js'
        $node = Get-Command node.exe -ErrorAction SilentlyContinue
        if (-not $node) { $node = Get-Command node -ErrorAction SilentlyContinue }
        if ((Test-Path -LiteralPath $js) -and $node -and ([string]$node.Source -like '*.exe')) {
            return @{ File = [string]$node.Source; Prefix = @($js) }
        }
    }
    $bat = Join-Path $dir ($Name + '.cmd')
    if (Test-Path -LiteralPath $bat) { return @{ File = $env:ComSpec; Prefix = @('/d', '/c', $bat) } }
    return $null
}

function Get-MaestroRemainingPercent($Used) {
    if ($null -eq $Used -or [string]$Used -eq '') { return $null }
    $number = 0.0
    $styles = [Globalization.NumberStyles]::Float
    $culture = [Globalization.CultureInfo]::InvariantCulture
    if (-not [double]::TryParse([string]$Used, $styles, $culture, [ref]$number)) { return $null }
    if ([double]::IsNaN($number) -or [double]::IsInfinity($number)) { return $null }
    $remaining = 100.0 - $number
    if ($remaining -lt 0) { $remaining = 0 }
    if ($remaining -gt 100) { $remaining = 100 }
    return [int][Math]::Round($remaining, 0, [MidpointRounding]::AwayFromZero)
}

function Get-MaestroWindowLabel($Minutes) {
    if ($null -eq $Minutes -or [string]$Minutes -eq '') { return 'Ventana' }
    $mins = 0
    if (-not [int]::TryParse([string]$Minutes, [ref]$mins)) { return 'Ventana' }
    if ($mins -eq 300) { return '5 horas' }
    if ($mins -eq 10080) { return 'Semanal' }
    if ($mins -lt 60) { return "$mins min" }
    if (($mins % 1440) -eq 0) { return "$([int]($mins / 1440)) d" }
    if (($mins % 60) -eq 0 -and $mins -lt 1440) { return "$([int]($mins / 60)) h" }
    return "$mins min"
}

function ConvertTo-MaestroResetInstant($Value) {
    if ($null -eq $Value -or [string]$Value -eq '') { return $null }
    # PowerShell 7 ya convierte fechas ISO de ConvertFrom-Json; [string] perderia la zona.
    if ($Value -is [datetime]) { return $Value.ToUniversalTime() }
    $text = [string]$Value
    if ($text -match '^\d+$') {
        try {
            $n = [int64]$text
            if ($n -gt 100000000000) { $n = [int64]($n / 1000) }
            $epoch = New-Object DateTime 1970, 1, 1, 0, 0, 0, ([DateTimeKind]::Utc)
            return $epoch.AddSeconds($n)
        }
        catch { return $null }
    }
    $parsed = [datetime]::MinValue
    if ([datetime]::TryParse($text, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::AssumeUniversal, [ref]$parsed)) {
        return $parsed.ToUniversalTime()
    }
    return $null
}

function Format-MaestroCountdown($ResetsAt, [datetime]$NowUtc) {
    $instant = ConvertTo-MaestroResetInstant $ResetsAt
    if (-not $instant) { return $null }
    $seconds = ($instant - $NowUtc.ToUniversalTime()).TotalSeconds
    if ($seconds -le 0) { return 'ahora' }
    $mins = [int][Math]::Ceiling($seconds / 60.0)
    if ($mins -lt 60) { return "$mins min" }
    if ($mins -lt 1440) {
        $hours = [int][Math]::Floor($mins / 60)
        $rest = $mins % 60
        if ($rest -eq 0) { return "$hours h" }
        return "$hours h $rest min"
    }
    $days = [int][Math]::Floor($mins / 1440)
    $hoursLeft = [int][Math]::Floor(($mins % 1440) / 60)
    if ($hoursLeft -eq 0) { return "$days d" }
    return "$days d $hoursLeft h"
}

function New-MaestroLimitWindow($Used, $Minutes, $ResetsAt, [datetime]$NowUtc) {
    $remaining = Get-MaestroRemainingPercent $Used
    if ($null -eq $remaining) { return $null }
    $label = Get-MaestroWindowLabel $Minutes
    $rank = 2
    if ($label -eq '5 horas') { $rank = 0 }
    elseif ($label -eq 'Semanal') { $rank = 1 }
    $mins = 0
    [void][int]::TryParse([string]$Minutes, [ref]$mins)
    return @{
        Label     = $label
        Remaining = $remaining
        Countdown = (Format-MaestroCountdown $ResetsAt $NowUtc)
        Rank      = $rank
        Minutes   = $mins
    }
}

function Get-MaestroJsonProp($Obj, [string]$Name) {
    if ($null -eq $Obj) { return $null }
    $prop = $Obj.PSObject.Properties[$Name]
    if (-not $prop) { return $null }
    return $prop.Value
}

function Add-MaestroWindowFromObject($Obj, [System.Collections.Generic.List[object]]$Sink, [datetime]$NowUtc, $ForcedMinutes) {
    if ($null -eq $Obj -or $Obj -is [string] -or $Obj -is [ValueType]) { return }
    $used = Get-MaestroJsonProp $Obj 'usedPercent'
    if ($null -eq $used) { $used = Get-MaestroJsonProp $Obj 'used_percent' }
    if ($null -eq $used) { $used = Get-MaestroJsonProp $Obj 'used_percentage' }
    $mins = $ForcedMinutes
    $ownMins = Get-MaestroJsonProp $Obj 'windowDurationMins'
    if ($null -eq $ownMins) { $ownMins = Get-MaestroJsonProp $Obj 'window_duration_mins' }
    if ($null -ne $ownMins) { $mins = $ownMins }
    $reset = Get-MaestroJsonProp $Obj 'resetsAt'
    if ($null -eq $reset) { $reset = Get-MaestroJsonProp $Obj 'resets_at' }
    $window = New-MaestroLimitWindow $used $mins $reset $NowUtc
    if ($window) { $Sink.Add($window) }
}

function Add-MaestroNamedWindow($Obj, [string]$Name, $Minutes, [System.Collections.Generic.List[object]]$Sink, [datetime]$NowUtc) {
    $child = Get-MaestroJsonProp $Obj $Name
    if ($child) { Add-MaestroWindowFromObject $child $Sink $NowUtc $Minutes }
}

function Get-MaestroWindowsFromUsage($Obj, [datetime]$NowUtc) {
    $found = New-Object System.Collections.Generic.List[object]
    if ($null -eq $Obj) { return @() }
    $byId = Get-MaestroJsonProp $Obj 'rateLimitsByLimitId'
    if ($byId) {
        foreach ($prop in @($byId.PSObject.Properties)) {
            Add-MaestroWindowFromObject (Get-MaestroJsonProp $prop.Value 'primary') $found $NowUtc $null
            Add-MaestroWindowFromObject (Get-MaestroJsonProp $prop.Value 'secondary') $found $NowUtc $null
        }
    }
    $limits = Get-MaestroJsonProp $Obj 'rateLimits'
    if (-not $limits) { $limits = Get-MaestroJsonProp $Obj 'rate_limits' }
    if ($limits -and $found.Count -eq 0) {
        Add-MaestroWindowFromObject (Get-MaestroJsonProp $limits 'primary') $found $NowUtc $null
        Add-MaestroWindowFromObject (Get-MaestroJsonProp $limits 'secondary') $found $NowUtc $null
        Add-MaestroNamedWindow $limits 'five_hour' 300 $found $NowUtc
        Add-MaestroNamedWindow $limits 'fiveHour' 300 $found $NowUtc
        Add-MaestroNamedWindow $limits 'session' 300 $found $NowUtc
        Add-MaestroNamedWindow $limits 'seven_day' 10080 $found $NowUtc
        Add-MaestroNamedWindow $limits 'sevenDay' 10080 $found $NowUtc
        Add-MaestroNamedWindow $limits 'weekly' 10080 $found $NowUtc
    }
    Add-MaestroNamedWindow $Obj 'five_hour' 300 $found $NowUtc
    Add-MaestroNamedWindow $Obj 'current_session' 300 $found $NowUtc
    Add-MaestroNamedWindow $Obj 'seven_day' 10080 $found $NowUtc
    Add-MaestroNamedWindow $Obj 'current_week' 10080 $found $NowUtc
    Add-MaestroNamedWindow $Obj 'current_week_all_models' 10080 $found $NowUtc
    $unique = New-Object System.Collections.Generic.List[object]
    $seen = @{}
    foreach ($item in $found) {
        $key = $item.Label + '|' + $item.Remaining + '|' + [string]$item.Countdown
        if ($seen.ContainsKey($key)) { continue }
        $seen[$key] = $true
        $unique.Add($item)
    }
    return @($unique.ToArray() | Sort-Object { $_.Rank }, { $_.Minutes })
}

function Get-MaestroClaudeTextReset([string]$Text, [int]$Minutes, [datetime]$NowUtc) {
    $match = [regex]::Match($Text, '(?i)\bresets ([A-Za-z]{3}) ([0-9]{1,2}), ([0-9]{1,2})(?::([0-9]{2}))?(am|pm) \(([^()\r\n]+)\)\s*$')
    if (-not $match.Success) { return $null }
    try {
        $zoneName = $match.Groups[6].Value
        if ($zoneName -eq 'America/Managua') { $zoneName = 'Central America Standard Time' }
        $zone = [TimeZoneInfo]::FindSystemTimeZoneById($zoneName)
        $localNow = [TimeZoneInfo]::ConvertTimeFromUtc($NowUtc.ToUniversalTime(), $zone)
        $culture = [Globalization.CultureInfo]::GetCultureInfo('en-US')
        $minute = if ($match.Groups[4].Success) { $match.Groups[4].Value } else { '00' }
        foreach ($year in @($localNow.Year, ($localNow.Year + 1))) {
            $dateText = '{0} {1} {2} {3}:{4}{5}' -f $match.Groups[1].Value, $match.Groups[2].Value, $year, $match.Groups[3].Value, $minute, $match.Groups[5].Value
            $local = [datetime]::MinValue
            if (-not [datetime]::TryParseExact($dateText, 'MMM d yyyy h:mmtt', $culture, [Globalization.DateTimeStyles]::None, [ref]$local)) { continue }
            $local = [datetime]::SpecifyKind($local, [DateTimeKind]::Unspecified)
            if ($zone.IsInvalidTime($local) -or $zone.IsAmbiguousTime($local)) { return $null }
            $utc = [TimeZoneInfo]::ConvertTimeToUtc($local, $zone)
            $distance = ($utc - $NowUtc.ToUniversalTime()).TotalMinutes
            if ($distance -lt 0 -or $distance -gt $Minutes) { continue }
            $label = $local.ToString('h:mm tt', $culture)
            if ($Minutes -eq 10080) {
                $months = @('ene', 'feb', 'mar', 'abr', 'may', 'jun', 'jul', 'ago', 'sep', 'oct', 'nov', 'dic')
                $label = "$($local.Day) $($months[$local.Month - 1]), $label"
            }
            return @{ Utc = $utc.ToString('o'); Label = $label }
        }
    }
    catch { }
    return $null
}

function Get-MaestroWindowsFromText([string]$Text, [datetime]$NowUtc) {
    if (-not $Text) { return @() }
    $found = New-Object System.Collections.Generic.List[object]
    $patterns = @(
        @{ Minutes = 300; Pattern = '(?im)(current session|5[\s-]*hour|five[\s-]*hour|sesion de 5)' },
        @{ Minutes = 10080; Pattern = '(?im)(current week|seven[\s-]*day|7[\s-]*day|weekly|semanal)' }
    )
    foreach ($spec in $patterns) {
        $match = [regex]::Match($Text, $spec.Pattern)
        if (-not $match.Success) { continue }
        $start = $match.Index
        $slice = ($Text.Substring($start) -split "`r?`n", 2)[0]
        $pct = [regex]::Match($slice, '(?i)(\d+(?:\.\d+)?)\s*%')
        if (-not $pct.Success) { continue }
        $number = $pct.Groups[1].Value
        $after = $slice.Substring($pct.Index, [Math]::Min(24, $slice.Length - $pct.Index))
        $used = $number
        if ($after -match '(?i)(remaining|disponible|restante)') {
            $used = 100 - [double]$number
        }
        elseif ($after -notmatch '(?i)(used|usado|usage)' -and $slice -notmatch '(?i)(used|usado)') { continue }
        $window = New-MaestroLimitWindow $used $spec.Minutes $null $NowUtc
        $reset = Get-MaestroClaudeTextReset $slice $spec.Minutes $NowUtc
        if ($window -and $reset) { $window.Countdown = Format-MaestroCountdown $reset.Utc $NowUtc; $window.ResetLabel = $reset.Label }
        if ($window) { $found.Add($window) }
    }
    return @($found.ToArray() | Sort-Object { $_.Rank }, { $_.Minutes })
}

function ConvertFrom-MaestroClaudeUsage([string]$Stdout, [datetime]$NowUtc) {
    $trim = if ($Stdout) { $Stdout.Trim() } else { '' }
    if (-not $trim) { return @{ Kind = 'empty'; Windows = @() } }
    $obj = $null
    if ($trim.StartsWith('{') -or $trim.StartsWith('[')) {
        try { $obj = $trim | ConvertFrom-Json } catch { $obj = $null }
    }
    $windows = @()
    if ($obj) {
        $windows = @(Get-MaestroWindowsFromUsage $obj $NowUtc)
        if ($windows.Count -eq 0) {
            $result = Get-MaestroJsonProp $obj 'result'
            if ($result -is [string] -and $result.Trim().StartsWith('{')) {
                try {
                    $inner = $result | ConvertFrom-Json
                    $windows = @(Get-MaestroWindowsFromUsage $inner $NowUtc)
                }
                catch { }
            }
            if ($windows.Count -eq 0 -and $result -is [string]) {
                $windows = @(Get-MaestroWindowsFromText $result $NowUtc)
            }
        }
    }
    if ($windows.Count -eq 0) { $windows = @(Get-MaestroWindowsFromText $trim $NowUtc) }
    if ($windows.Count -gt 0) { return @{ Kind = 'windows'; Windows = $windows } }
    return @{ Kind = 'unparsed'; Windows = @() }
}

function ConvertFrom-MaestroCodexLimits($Payload, [datetime]$NowUtc) {
    $windows = @(Get-MaestroWindowsFromUsage $Payload $NowUtc)
    if ($windows.Count -gt 0) { return @{ Kind = 'windows'; Windows = $windows } }
    return @{ Kind = 'unrecognized'; Windows = @() }
}

function Format-MaestroLimitsLine($Window) {
    $line = '  {0,-10}{1}% disponible' -f $Window.Label, $Window.Remaining
    if ($Window.Countdown -eq 'ahora') { $line += ' - reinicia ahora' }
    elseif ($Window.Countdown) { $line += " - reinicia en $($Window.Countdown)" }
    if ($Window.ResetLabel) { $line += " ($($Window.ResetLabel))" }
    return $line
}

function Format-MaestroLimitsBlock([string]$Title, $Report) {
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add($Title)
    if ($Report.Kind -eq 'windows') {
        foreach ($window in @($Report.Windows)) { $lines.Add((Format-MaestroLimitsLine $window)) }
        if ($Report.Measured) {
            $lines.Add("  Medido $($Report.Measured) por la linea de estado de Claude Code.")
            if ($Report.Stale) { $lines.Add('  Dato desactualizado: se renueva cuando Claude Code recibe una respuesta.') }
        }
    }
    elseif ($Report.Kind -eq 'expired') {
        $lines.Add("  Sin lectura vigente: la ultima ($($Report.Measured)) es de ventanas que ya reiniciaron.")
        $lines.Add('  Se renueva cuando Claude Code recibe una respuesta. Mientras tanto: Orca (Uso) o /usage en Claude.')
    }
    elseif ($Report.Kind -eq 'unparsed') {
        $lines.Add('  Uso disponible, pero el formato no pudo interpretarse.')
        $lines.Add('  Ejecuta Claude y /usage para verlo manualmente.')
    }
    elseif ($Report.Kind -eq 'unsupported') {
        $lines.Add('  Sin lectura de cuota: Claude Code solo la entrega dentro de su interfaz.')
        $lines.Add('  Consultala en el medidor Uso de Orca o con /usage dentro de Claude.')
        $lines.Add('  Opcional, para verla aqui: usa como linea de estado (statusLine) de Claude Code')
        $lines.Add("    powershell -NoProfile -File `"$script:MaestroClaudeStatusLineScript`"")
        $lines.Add('  Sustituye tu linea de estado actual (y la de Orca). Maestro no cambia tu configuracion.')
    }
    else {
        $reason = if ($Report.Reason) { [string]$Report.Reason } else { 'sin respuesta' }
        $lines.Add("  No disponible: $reason")
    }
    return ($lines.ToArray() -join "`n")
}

# Cuota de Claude: solo la que Claude Code entrega a su linea de estado (rate_limits), guardada por
# Maestro.Limits.ClaudeStatusLine.ps1 con su hora de medicion. Sin red, tokens ni prompts; ese archivo es la cache.
$script:MaestroClaudeStatusLineScript = Join-Path $PSScriptRoot 'Maestro.Limits.ClaudeStatusLine.ps1'
$script:MaestroClaudeFreshMinutes = 15
function Get-MaestroClaudeSnapshotPath {
    if ($env:LOCALAPPDATA) { return (Join-Path $env:LOCALAPPDATA 'Maestro\state\claude-rate-limits.json') }
}

function Read-MaestroClaudeSnapshot([string]$Path, [datetime]$NowUtc) {
    if (-not $Path -or -not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $null }
    try { $data = (Read-MaestroLimitsFile $Path) | ConvertFrom-Json } catch { return $null }
    if ($data.version -ne 1 -or $data.source -ne 'claude-code-statusline' -or -not $data.windows) { return $null }
    $measured = ConvertTo-MaestroResetInstant $data.measured_utc
    if (-not $measured) { return $null }
    $windows = New-Object System.Collections.Generic.List[object]
    foreach ($entry in @(@{ Name = 'five_hour'; Minutes = 300 }, @{ Name = 'seven_day'; Minutes = 10080 })) {
        $value = $data.windows.($entry.Name)
        if (-not $value) { continue }
        # Ventana ya reiniciada: su porcentaje no vale (Claude Code tambien la descarta).
        $reset = ConvertTo-MaestroResetInstant $value.resets_at
        if (-not $reset -or $reset -le $NowUtc) { continue }
        $window = New-MaestroLimitWindow $value.used_percentage $entry.Minutes $value.resets_at $NowUtc
        if ($window) { $windows.Add($window) }
    }
    $ageMinutes = [Math]::Max(0, ($NowUtc - $measured).TotalMinutes)
    $age = if ($ageMinutes -lt 1) { 'hace menos de 1 min' } else { 'hace ' + (Format-MaestroCountdown $NowUtc $measured) }
    return @{
        Kind = $(if ($windows.Count) { 'windows' } else { 'expired' }); Windows = $windows.ToArray(); Retry = $false
        Measured = "$age ($($measured.ToLocalTime().ToString('yyyy-MM-dd HH:mm')))"; Stale = $ageMinutes -gt $script:MaestroClaudeFreshMinutes
        Mechanism = 'linea de estado de Claude Code (rate_limits)'
    }
}

function Read-MaestroLimitsFile([string]$Path) {
    if (-not $Path -or -not (Test-Path -LiteralPath $Path)) { return '' }
    $utf8 = New-Object System.Text.UTF8Encoding $false
    return [IO.File]::ReadAllText($Path, $utf8)
}

function Get-MaestroCodexStub {
    $mode = [string]$env:MAESTRO_LIMITS_CODEX
    if ($mode -eq 'missing') { return @{ Kind = 'down'; Reason = 'CLI no esta en PATH' } }
    if ($mode -eq 'timeout') { return @{ Kind = 'down'; Reason = 'tiempo agotado' } }
    if ($mode -eq 'auth') { return @{ Kind = 'down'; Reason = 'no autenticado' } }
    if ($mode -eq 'rpc') {
        $detail = Hide-MaestroLimitsSecret (Read-MaestroLimitsFile $env:MAESTRO_LIMITS_CODEX_FILE)
        return @{ Kind = 'down'; Reason = 'error del servidor'; Detail = $detail }
    }
    $raw = Read-MaestroLimitsFile $env:MAESTRO_LIMITS_CODEX_FILE
    try { $payload = $raw | ConvertFrom-Json } catch { return @{ Kind = 'down'; Reason = 'formato no reconocido' } }
    $clock = if ($script:MaestroLimitsNow) { $script:MaestroLimitsNow } else { [datetime]::UtcNow }
    $parsed = ConvertFrom-MaestroCodexLimits $payload $clock
    if ($parsed.Kind -eq 'windows') { return $parsed }
    return @{ Kind = 'down'; Reason = 'formato no reconocido' }
}

function Get-MaestroClaudeStub {
    $mode = [string]$env:MAESTRO_LIMITS_CLAUDE
    if (-not $script:MaestroClaudeUsageTry) { $script:MaestroClaudeUsageTry = 0 }
    $script:MaestroClaudeUsageTry++
    if ($mode -eq 'missing') { return @{ Kind = 'down'; Reason = 'CLI no esta en PATH'; Retry = $false } }
    if ($mode -eq 'timeout') { return @{ Kind = 'down'; Reason = 'tiempo agotado'; Retry = $false } }
    if ($mode -eq 'retry' -and $script:MaestroClaudeUsageTry -eq 1) {
        return @{ Kind = 'down'; Reason = 'sin respuesta'; Retry = $true }
    }
    $path = if ($mode -eq 'retry') { $env:MAESTRO_LIMITS_CLAUDE_FILE2 } else { $env:MAESTRO_LIMITS_CLAUDE_FILE }
    $raw = Read-MaestroLimitsFile $path
    if (-not $raw.Trim()) { return @{ Kind = 'down'; Reason = 'sin respuesta'; Retry = $true } }
    $clock = if ($script:MaestroLimitsNow) { $script:MaestroLimitsNow } else { [datetime]::UtcNow }
    $parsed = ConvertFrom-MaestroClaudeUsage $raw $clock
    if ($parsed.Kind -eq 'windows') { return $parsed }
    return @{ Kind = 'unparsed'; Windows = @(); Retry = $false }
}

function Start-MaestroLimitsProcess([hashtable]$Launch, [string[]]$Arguments) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $Launch.File
    $psi.UseShellExecute = $false
    $psi.RedirectStandardInput = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    $utf8 = New-Object System.Text.UTF8Encoding $false
    $psi.StandardOutputEncoding = $utf8
    $psi.StandardErrorEncoding = $utf8
    $argv = @($Launch.Prefix) + @($Arguments)
    $quoted = foreach ($arg in $argv) { Get-MaestroLimitsQuoted $arg }
    $psi.Arguments = ($quoted -join ' ')
    $proc = New-Object System.Diagnostics.Process
    $proc.StartInfo = $psi
    return $proc
}

function Stop-MaestroLimitsProcess($Proc) {
    if (-not $Proc) { return }
    try {
        if (-not $Proc.HasExited) { & taskkill.exe /F /T /PID $Proc.Id 2>$null | Out-Null }
    }
    catch { }
    try { $Proc.Dispose() } catch { }
}

function Resolve-MaestroLimitsMessage([string]$Line, $Id) {
    if (-not $Line -or -not $Line.Trim().StartsWith('{')) { return @{ Done = $false } }
    try { $msg = $Line.Trim() | ConvertFrom-Json } catch { return @{ Done = $false } }
    if ([string](Get-MaestroJsonProp $msg 'id') -ne [string]$Id) { return @{ Done = $false } }
    $err = Get-MaestroJsonProp $msg 'error'
    if ($err) { return @{ Done = $true; TimedOut = $false; Error = $err } }
    return @{ Done = $true; TimedOut = $false; Result = (Get-MaestroJsonProp $msg 'result') }
}

function Invoke-MaestroCodexLimitsLive {
    $launch = Find-MaestroLimitsTool 'codex'
    if (-not $launch) { return @{ Kind = 'down'; Reason = 'CLI no esta en PATH' } }
    $proc = $null
    $stderrTask = $null
    try {
        $proc = Start-MaestroLimitsProcess $launch @('app-server', '--stdio')
        [void]$proc.Start()
        $stderrTask = $proc.StandardError.ReadToEndAsync()
        $utf8 = New-Object System.Text.UTF8Encoding $false
        $writer = New-Object System.IO.StreamWriter($proc.StandardInput.BaseStream, $utf8)
        $writer.NewLine = "`n"
        $writer.AutoFlush = $true
        $version = if ($script:MaestroVersion) { [string]$script:MaestroVersion } else { '0.6.0' }
        $deadline = (Get-Date).AddSeconds($script:MaestroLimitsCodexTimeoutSec)
        $writer.WriteLine('{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"clientInfo":{"name":"maestro","version":"' + $version + '"},"capabilities":{"experimentalApi":true}}}')
        $init = Wait-MaestroLimitsId $proc $deadline 1
        if ($init.TimedOut) { return @{ Kind = 'down'; Reason = 'tiempo agotado' } }
        if ($init.Error) { return (ConvertTo-MaestroLimitsRpcFailure $init.Error) }
        $writer.WriteLine('{"jsonrpc":"2.0","method":"initialized"}')
        $writer.WriteLine('{"jsonrpc":"2.0","id":2,"method":"account/rateLimits/read","params":{}}')
        $read = Wait-MaestroLimitsId $proc $deadline 2
        if ($read.TimedOut) { return @{ Kind = 'down'; Reason = 'tiempo agotado' } }
        if ($read.Error) { return (ConvertTo-MaestroLimitsRpcFailure $read.Error) }
        if (-not $read.Result) { return @{ Kind = 'down'; Reason = 'formato no reconocido' } }
        $parsed = ConvertFrom-MaestroCodexLimits $read.Result ([datetime]::UtcNow)
        if ($parsed.Kind -eq 'windows') { return $parsed }
        return @{ Kind = 'down'; Reason = 'formato no reconocido' }
    }
    catch {
        return @{ Kind = 'down'; Reason = 'error del servidor'; Detail = (Hide-MaestroLimitsSecret $_.Exception.Message) }
    }
    finally {
        if ($proc -and -not $proc.HasExited) { try { $proc.StandardInput.Close() } catch { } }
        Stop-MaestroLimitsProcess $proc
        if ($stderrTask) { try { [void]$stderrTask.Wait(1000) } catch { } }
    }
}

function ConvertTo-MaestroLimitsRpcFailure($ErrorObj) {
    $message = ''
    if ($ErrorObj) { $message = [string](Get-MaestroJsonProp $ErrorObj 'message') }
    if (Test-MaestroLimitsAuthText $message) { return @{ Kind = 'down'; Reason = 'no autenticado' } }
    return @{ Kind = 'down'; Reason = 'error del servidor'; Detail = (Hide-MaestroLimitsSecret $message) }
}

function Wait-MaestroLimitsId($Proc, [datetime]$Deadline, $Id) {
    $pending = $Proc.StandardOutput.ReadLineAsync()
    while ($true) {
        $left = [int]($Deadline - (Get-Date)).TotalMilliseconds
        if ($left -le 0) { return @{ TimedOut = $true } }
        if (-not $pending.Wait([Math]::Min(500, $left))) { continue }
        $line = $pending.Result
        if ($null -eq $line) { return @{ TimedOut = $false; Result = $null } }
        $parsed = Resolve-MaestroLimitsMessage $line $Id
        if ($parsed.Done) { return $parsed }
        $pending = $Proc.StandardOutput.ReadLineAsync()
    }
}

function Invoke-MaestroClaudeOnceLive {
    $launch = Find-MaestroLimitsTool 'claude'
    if (-not $launch) { return @{ Kind = 'down'; Reason = 'CLI no esta en PATH'; Retry = $false } }
    # /usage pertenece a la UI de Claude; -p podria convertirlo en una consulta al modelo.
    return @{ Kind = 'unsupported'; Windows = @(); Retry = $false; Mechanism = 'Claude interactivo: /usage' }
}

function Get-MaestroCodexReport {
    if ($env:MAESTRO_LIMITS_CODEX) { return Get-MaestroCodexStub }
    return Invoke-MaestroCodexLimitsLive
}

function Get-MaestroClaudeReport {
    $script:MaestroClaudeUsageTry = 0
    if ($env:MAESTRO_LIMITS_CLAUDE) {
        $first = Get-MaestroClaudeStub
        if ($first.Retry) { return Get-MaestroClaudeStub }
        return $first
    }
    $clock = if ($script:MaestroLimitsNow) { $script:MaestroLimitsNow } else { [datetime]::UtcNow }
    $snapshot = Read-MaestroClaudeSnapshot (Get-MaestroClaudeSnapshotPath) $clock
    if ($snapshot) { return $snapshot }
    return Invoke-MaestroClaudeOnceLive
}

function Write-MaestroLimitsVerbose([string]$Name, $Report) {
    if (-not $script:MaestroVerbose) { return }
    Write-Output ''
    Write-Output ("{0} mecanismo: {1}" -f $Name, $Report.Mechanism)
    if ($Report.Detail) { Write-Output ("{0} detalle: {1}" -f $Name, (Hide-MaestroLimitsSecret $Report.Detail)) }
}

function Invoke-MaestroLimits {
    $now = [datetime]::UtcNow
    if ($env:MAESTRO_LIMITS_NOW) {
        $fixed = [datetime]::MinValue
        if ([datetime]::TryParse($env:MAESTRO_LIMITS_NOW, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::AssumeUniversal, [ref]$fixed)) {
            $now = $fixed.ToUniversalTime()
        }
    }
    $script:MaestroLimitsNow = $now
    $codex = Get-MaestroCodexReport
    $claude = Get-MaestroClaudeReport
    if (-not $codex.Mechanism) { $codex.Mechanism = 'codex app-server --stdio' }
    if (-not $claude.Mechanism) { $claude.Mechanism = 'fixture de uso Claude' }
    Write-Output 'Maestro - limites de uso'
    Write-Output ''
    Write-Output (Format-MaestroLimitsBlock 'Codex' $codex)
    Write-Output ''
    Write-Output (Format-MaestroLimitsBlock 'Claude' $claude)
    Write-MaestroLimitsVerbose 'Codex' $codex
    Write-MaestroLimitsVerbose 'Claude' $claude
}
