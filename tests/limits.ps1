# Windows PowerShell 5.1. Stubs; no consulta cuentas reales.
$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
$Maestro = Join-Path $Root 'scripts\maestro.ps1'
$script:failed = 0
function Check([string]$Name, [bool]$Ok, [string]$Detail) {
    if ($Ok) { Write-Output "OK  $Name"; return }
    Write-Output "FAIL $Name"
    if ($Detail) {
        $shown = $Detail.Trim()
        if ($shown.Length -gt 700) { $shown = $shown.Substring(0, 700) }
        Write-Output $shown
    }
    $script:failed++
}
. (Join-Path $Root 'scripts\Maestro.Limits.ps1')

function Write-Text([string]$Path, [string]$Text) {
    $utf8 = New-Object System.Text.UTF8Encoding $false
    [IO.File]::WriteAllText($Path, $Text, $utf8)
}
function Invoke-Limits([string]$WorkDir, [string[]]$ArgList) {
    Push-Location $WorkDir
    try {
        $text = & powershell.exe -NoProfile -File $Maestro @ArgList 2>&1 | Out-String
        return @{ Code = $LASTEXITCODE; Out = $text }
    }
    finally { Pop-Location }
}
function Clear-LimitsStub {
    foreach ($name in @('MAESTRO_LIMITS_CODEX', 'MAESTRO_LIMITS_CODEX_FILE', 'MAESTRO_LIMITS_CLAUDE', 'MAESTRO_LIMITS_CLAUDE_FILE', 'MAESTRO_LIMITS_CLAUDE_FILE2', 'MAESTRO_LIMITS_NOW')) {
        Remove-Item "Env:\$name" -ErrorAction SilentlyContinue
    }
}

$epoch = New-Object DateTime 1970, 1, 1, 0, 0, 0, ([DateTimeKind]::Utc)
$now = [datetime]::SpecifyKind([datetime]'2026-10-11 18:00:00', 'Utc')
$unix = [int64]($now - $epoch).TotalSeconds
Check 'host PowerShell 5.1' ($PSVersionTable.PSVersion.Major -eq 5 -and $PSVersionTable.PSVersion.Minor -eq 1)
Check 'restante 72' ((Get-MaestroRemainingPercent 28) -eq 72)
Check 'restante no baja de 0' ((Get-MaestroRemainingPercent 140) -eq 0)
Check 'restante no pasa de 100' ((Get-MaestroRemainingPercent -5) -eq 100)
Check 'porcentaje no finito es desconocido' ($null -eq (Get-MaestroRemainingPercent 'NaN') -and $null -eq (Get-MaestroRemainingPercent 'Infinity'))
Check 'epoch fuera de rango es desconocido' ($null -eq (ConvertTo-MaestroResetInstant '999999999999999999999'))
Check '300 es 5 horas' ((Get-MaestroWindowLabel 300) -eq '5 horas')
Check '10080 es semanal' ((Get-MaestroWindowLabel 10080) -eq 'Semanal')
Check 'duracion desconocida' ((Get-MaestroWindowLabel 45) -eq '45 min')
Check 'countdown 38 min' ((Format-MaestroCountdown ($unix + 2280) $now) -eq '38 min')
Check 'countdown 2 h 14 min' ((Format-MaestroCountdown ($unix + 8040) $now) -eq '2 h 14 min')
Check 'countdown 4 d 6 h' ((Format-MaestroCountdown ($unix + 367200) $now) -eq '4 d 6 h')
Check 'countdown 5 d' ((Format-MaestroCountdown ($unix + (5 * 86400)) $now) -eq '5 d')
Check 'CLI ausente es null' ($null -eq (Find-MaestroLimitsTool 'maestro-limits-ausente'))

$both = '{"rateLimits":{"primary":{"usedPercent":28,"windowDurationMins":300,"resetsAt":' + ($unix + 8040) + '},"secondary":{"usedPercent":59,"windowDurationMins":10080,"resetsAt":' + ($unix + 367200) + '}}}'
$parsed = ConvertFrom-MaestroCodexLimits ($both | ConvertFrom-Json) $now
$block = Format-MaestroLimitsBlock 'Codex' $parsed
Check 'Codex 5 horas y semanal' ($block -match '5 horas\s+72% disponible - reinicia en 2 h 14 min' -and $block -match 'Semanal\s+41% disponible - reinicia en 4 d 6 h') $block
$weeklyOnly = ConvertFrom-MaestroCodexLimits ('{"rateLimits":{"secondary":{"usedPercent":20,"windowDurationMins":10080,"resetsAt":1}}}' | ConvertFrom-Json) $now
$weeklyText = Format-MaestroLimitsBlock 'Codex' $weeklyOnly
Check 'Codex solo semanal' ($weeklyText -match 'Semanal' -and $weeklyText -notmatch '5 horas') $weeklyText
$flipped = '{"rateLimits":{"primary":{"usedPercent":59,"windowDurationMins":10080,"resetsAt":1},"secondary":{"usedPercent":28,"windowDurationMins":300,"resetsAt":1}}}'
$flipText = Format-MaestroLimitsBlock 'Codex' (ConvertFrom-MaestroCodexLimits ($flipped | ConvertFrom-Json) $now)
Check 'Codex orden por duracion' ($flipText.IndexOf('5 horas') -ge 0 -and $flipText.IndexOf('5 horas') -lt $flipText.IndexOf('Semanal')) $flipText
$unknown = ConvertFrom-MaestroCodexLimits ('{"rateLimits":{"primary":{"usedPercent":10,"windowDurationMins":45,"resetsAt":' + ($unix + 2280) + '}}}' | ConvertFrom-Json) $now
$unknownText = Format-MaestroLimitsBlock 'Codex' $unknown
Check 'Codex duracion generica y reset' ($unknownText -match '45 min\s+90% disponible - reinicia en 38 min') $unknownText
Check 'Codex formato vacio' ((ConvertFrom-MaestroCodexLimits ('{"rateLimits":{}}' | ConvertFrom-Json) $now).Kind -eq 'unrecognized')
$byId = '{"rateLimits":{"primary":{"usedPercent":90,"windowDurationMins":300}},"rateLimitsByLimitId":{"codex":{"primary":{"usedPercent":20,"windowDurationMins":300}}}}'
Check 'Codex prefiere buckets por id actuales' ((ConvertFrom-MaestroCodexLimits ($byId | ConvertFrom-Json) $now).Windows[0].Remaining -eq 80)

$claudeJson = '{"rate_limits":{"five_hour":{"used_percentage":42,"resets_at":' + ($unix + 4080) + '},"seven_day":{"used_percentage":17,"resets_at":' + ($unix + (5 * 86400)) + '}}}'
$claudeParsed = ConvertFrom-MaestroClaudeUsage $claudeJson $now
$claudeText = Format-MaestroLimitsBlock 'Claude' $claudeParsed
Check 'Claude JSON 5h y semanal' ($claudeText -match '5 horas\s+58% disponible - reinicia en 1 h 8 min' -and $claudeText -match 'Semanal\s+83% disponible - reinicia en 5 d') $claudeText
$one = ConvertFrom-MaestroClaudeUsage '{"rate_limits":{"five_hour":{"used_percentage":10,"resets_at":1}}}' $now
Check 'Claude una ventana' (@($one.Windows).Count -eq 1 -and $one.Windows[0].Label -eq '5 horas')
Check 'Claude formato desconocido' ((ConvertFrom-MaestroClaudeUsage '{"hello":true}' $now).Kind -eq 'unparsed')
$textNow = [datetime]::SpecifyKind([datetime]'2026-10-11 19:27:00', 'Utc')
$usageText = "Current session: 22% used - resets Oct 11, 2:50pm (America/Managua)`nCurrent week (all models): 2% used - resets Oct 18, 2am (America/Managua)"
$textReport = ConvertFrom-MaestroClaudeUsage $usageText $textNow
$rendered = Format-MaestroLimitsBlock 'Claude' $textReport
Check 'Claude session reset conocido' ($rendered -match '78% disponible - reinicia en 1 h 23 min \(2:50 PM\)') $rendered
Check 'Claude weekly reset conocido' ($rendered -match '98% disponible - reinicia en 6 d 12 h \(18 oct, 2:00 AM\)') $rendered
$newYear = [datetime]::SpecifyKind([datetime]'2026-12-31 23:00:00', 'Utc')
$rollover = Get-MaestroClaudeTextReset 'resets Jan 1, 2am (America/Managua)' 10080 $newYear
Check 'Claude rollover de ano' ($rollover -and $rollover.Utc -eq '2027-01-01T08:00:00.0000000Z') ([string]$rollover.Utc)
foreach ($badReset in @('resets tomorrow', 'resets Oct 11, 2:50pm (Unknown/Zone)', 'resets Oct 99, 2pm (America/Managua)', 'resets Jan 1, 2am (America/Managua)', 'resets Oct 11, 13:99pm (America/Managua)')) {
    $unknownReset = ConvertFrom-MaestroClaudeUsage ('Current session: 22% used - ' + $badReset) $textNow
    Check "reset desconocido mantiene porcentaje [$badReset]" ($unknownReset.Windows[0].Remaining -eq 78 -and -not $unknownReset.Windows[0].Countdown)
}
$isolated = ConvertFrom-MaestroClaudeUsage "Current session: sin porcentaje`nCurrent week: 2% used - resets Oct 18, 2am (America/Managua)" $textNow
Check 'no toma porcentaje de otra linea' (@($isolated.Windows).Count -eq 1 -and $isolated.Windows[0].Label -eq 'Semanal')
Check 'separadores salida ASCII' ($rendered -notmatch '[^\x00-\x7F]') $rendered
$secret = Hide-MaestroLimitsSecret 'fallo token=sk-SECRETVALUE bearer abc'
Check 'no conserva secretos' ($secret -notmatch 'sk-SECRETVALUE' -and $secret -match 'redactado') $secret
$unsupportedDefinition = (Get-Command Find-MaestroLimitsTool).Definition
function Find-MaestroLimitsTool { return @{ File = 'claude.exe'; Prefix = @() } }
function Start-MaestroLimitsProcess { throw 'Consultar limits no debe abrir una tarea de Claude.' }
$unsupported = Invoke-MaestroClaudeOnceLive
Check 'Claude sin consulta headless degrada sin invocar modelo' ($unsupported.Kind -eq 'unsupported' -and -not $unsupported.Retry -and (Format-MaestroLimitsBlock 'Claude' $unsupported) -match '/usage')
Set-Item Function:\Find-MaestroLimitsTool ([scriptblock]::Create($unsupportedDefinition))

$temp = Join-Path $env:TEMP ("maestro-limits-" + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $temp | Out-Null
try {
    $bare = Join-Path $temp 'bare'
    New-Item -ItemType Directory -Path $bare | Out-Null
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    & git -C $bare rev-parse --is-inside-work-tree 1>$null 2>$null
    $outside = $LASTEXITCODE -ne 0
    $ErrorActionPreference = $prev
    Check 'directorio fuera de git' $outside
    $codexFile = Join-Path $temp 'codex.json'
    $claudeFile = Join-Path $temp 'claude.json'
    $claudeFile2 = Join-Path $temp 'claude2.json'
    Write-Text $codexFile $both
    Write-Text $claudeFile $claudeJson
    Write-Text $claudeFile2 $claudeJson
    $env:MAESTRO_LIMITS_NOW = '2026-10-11T18:00:00Z'
    $env:MAESTRO_LIMITS_CODEX = 'ok'
    $env:MAESTRO_LIMITS_CODEX_FILE = $codexFile
    $env:MAESTRO_LIMITS_CLAUDE = 'ok'
    $env:MAESTRO_LIMITS_CLAUDE_FILE = $claudeFile
    $runtime = Join-Path $Root 'runtime'
    $before = @(Get-ChildItem -LiteralPath $runtime -Directory -ErrorAction SilentlyContinue).Count
    $wtBefore = Test-Path -LiteralPath (Join-Path $runtime 'wt')
    $run = Invoke-Limits $bare @('limits')
    $after = @(Get-ChildItem -LiteralPath $runtime -Directory -ErrorAction SilentlyContinue).Count
    Check 'limits fuera de git' ($run.Code -eq 0 -and $run.Out -match 'Maestro - limites de uso' -and $run.Out -match '72% disponible' -and $run.Out -match '58% disponible' -and $after -eq $before -and (Test-Path -LiteralPath (Join-Path $runtime 'wt')) -eq $wtBefore) $run.Out
    $alias = Invoke-Limits $bare @('usage')
    Check 'alias usage' ($alias.Code -eq 0 -and $alias.Out -match '5 horas' -and $alias.Out -match 'Semanal') $alias.Out
    Write-Text $claudeFile $usageText
    $env:MAESTRO_LIMITS_NOW = '2026-10-11T19:27:00Z'
    $encoded = Invoke-Limits $bare @('limits')
    Check 'PS5.1 Claude resets sin mojibake' ($encoded.Code -eq 0 -and $encoded.Out -match '2:50 PM' -and $encoded.Out -notmatch '[^\x00-\x7F]') $encoded.Out
    Write-Text $claudeFile $claudeJson
    $env:MAESTRO_LIMITS_NOW = '2026-10-11T18:00:00Z'
    $help = Invoke-Limits $bare @('limits', '--help')
    Check 'limits --help' ($help.Code -eq 0 -and $help.Out -match 'maestro limits' -and $help.Out -match 'maestro usage' -and $help.Out -match 'account/rateLimits/read') $help.Out

    $env:MAESTRO_LIMITS_CODEX = 'missing'
    $env:MAESTRO_LIMITS_CLAUDE = 'ok'
    $codexDown = Invoke-Limits $bare @('limits')
    Check 'Codex ausente no oculta Claude' ($codexDown.Out -match 'Codex' -and $codexDown.Out -match 'No disponible: CLI no esta en PATH' -and $codexDown.Out -match '58% disponible') $codexDown.Out
    $env:MAESTRO_LIMITS_CODEX = 'timeout'
    $codexTime = Invoke-Limits $bare @('limits')
    Check 'Codex timeout' ($codexTime.Out -match 'No disponible: tiempo agotado' -and $codexTime.Out -match 'Claude') $codexTime.Out
    Write-Text $codexFile '{"error":{"message":"boom token=sk-SECRETVALUE"}}'
    $env:MAESTRO_LIMITS_CODEX = 'rpc'
    $rpc = Invoke-Limits $bare @('limits', '--verbose')
    Check 'Codex RPC sin secreto' ($rpc.Out -match 'No disponible: error del servidor' -and $rpc.Out -notmatch 'sk-SECRETVALUE' -and $rpc.Out -match '58% disponible') $rpc.Out
    $env:MAESTRO_LIMITS_CODEX = 'auth'
    $auth = Invoke-Limits $bare @('limits')
    Check 'Codex no autenticado' ($auth.Out -match 'No disponible: no autenticado' -and $auth.Out -match '58% disponible') $auth.Out

    $env:MAESTRO_LIMITS_CODEX = 'ok'
    Write-Text $codexFile $both
    $env:MAESTRO_LIMITS_CLAUDE = 'missing'
    $claudeDown = Invoke-Limits $bare @('limits')
    Check 'Claude ausente no oculta Codex' ($claudeDown.Out -match 'No disponible: CLI no esta en PATH' -and $claudeDown.Out -match '72% disponible') $claudeDown.Out
    $env:MAESTRO_LIMITS_CLAUDE = 'timeout'
    $claudeTime = Invoke-Limits $bare @('limits')
    Check 'Claude timeout' ($claudeTime.Out -match 'No disponible: tiempo agotado' -and $claudeTime.Out -match '72% disponible') $claudeTime.Out
    Write-Text $claudeFile '{"hello":true}'
    $env:MAESTRO_LIMITS_CLAUDE = 'ok'
    $bad = Invoke-Limits $bare @('limits')
    Check 'Claude formato desconocido en CLI' ($bad.Out -match 'no pudo interpretarse' -and $bad.Out -match '/usage' -and $bad.Out -match '72% disponible') $bad.Out
    $env:MAESTRO_LIMITS_CLAUDE = 'retry'
    $env:MAESTRO_LIMITS_CLAUDE_FILE2 = $claudeFile2
    $retry = Invoke-Limits $bare @('limits', '--verbose')
    Check 'Claude fixture reintenta y luego muestra' ($retry.Code -eq 0 -and $retry.Out -match '58% disponible' -and $retry.Out -match 'fixture de uso Claude') $retry.Out
}
finally {
    Clear-LimitsStub
    if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue }
}

# Cuota de Claude por la linea de estado de Claude Code: fixtures, LOCALAPPDATA aislado, sin red ni cuentas.
$statusLine = Join-Path $Root 'scripts\Maestro.Limits.ClaudeStatusLine.ps1'
$quota = Join-Path $env:TEMP ("maestro-quota-" + [guid]::NewGuid().ToString('N'))
$previousLocal = $env:LOCALAPPDATA
try {
    $env:LOCALAPPDATA = Join-Path $quota 'con-dato'
    $clock = [datetime]::UtcNow
    $unixNow = [int64][Math]::Floor(($clock - $epoch).TotalSeconds)
    $statusJson = '{"session_id":"sess-privada","transcript_path":"C:/privado/charla.jsonl","cwd":"C:/privado","model":{"id":"x"},' +
        '"rate_limits":{"five_hour":{"used_percentage":23.5,"resets_at":' + ($unixNow + 8040) + '},"seven_day":{"used_percentage":41,"resets_at":' + ($unixNow + 367200) + '}}}'
    $line = $statusJson | & powershell.exe -NoProfile -File $statusLine | Out-String
    $snapshotPath = Get-MaestroClaudeSnapshotPath
    $stored = Read-MaestroLimitsFile $snapshotPath
    Check 'linea de estado guarda solo rate_limits con hora de medicion' (
        $line.Trim() -eq 'Claude 5h 77% libre | 7d 59% libre' -and $stored -match '"measured_utc"' -and $stored -match '"five_hour"' -and
        $stored -notmatch 'sess-privada|privado|transcript|model') "$line | $stored"
    $fresh = Read-MaestroClaudeSnapshot $snapshotPath $clock
    $freshText = Format-MaestroLimitsBlock 'Claude' $fresh
    Check 'Claude con lectura reciente: dos ventanas, restante, reinicio y hora de medicion' (
        $fresh.Kind -eq 'windows' -and !$fresh.Stale -and $freshText -match '5 horas\s+77% disponible - reinicia en 2 h 14 min' -and
        $freshText -match 'Semanal\s+59% disponible - reinicia en 4 d 6 h' -and $freshText -match 'Medido hace menos de 1 min') $freshText
    $old = Read-MaestroClaudeSnapshot $snapshotPath $clock.AddMinutes(130)
    $oldText = Format-MaestroLimitsBlock 'Claude' $old
    Check 'lectura de hace 2 h se marca desactualizada sin ocultar su hora' ($old.Stale -and $oldText -match 'Medido hace 2 h 10 min' -and $oldText -match 'desactualizado') $oldText
    $weekOnly = Read-MaestroClaudeSnapshot $snapshotPath $clock.AddHours(3)
    Check 'ventana de 5 horas ya reiniciada se descarta, la semanal sigue' (@($weekOnly.Windows).Count -eq 1 -and $weekOnly.Windows[0].Label -eq 'Semanal')
    $expired = Read-MaestroClaudeSnapshot $snapshotPath $clock.AddDays(5)
    $expiredText = Format-MaestroLimitsBlock 'Claude' $expired
    Check 'sin ventanas vigentes no inventa porcentaje' ($expired.Kind -eq 'expired' -and $expiredText -notmatch '%' -and $expiredText -match 'Sin lectura vigente') $expiredText

    $env:LOCALAPPDATA = Join-Path $quota 'sin-dato'
    $silent = '{"session_id":"s","model":{"id":"x"}}' | & powershell.exe -NoProfile -File $statusLine | Out-String
    Check 'sin rate_limits la linea de estado no escribe ni muestra un cero' (!$silent.Trim() -and !(Test-Path -LiteralPath (Get-MaestroClaudeSnapshotPath))) $silent
    $corrupt = Join-Path $quota 'corrupto.json'; Write-Text $corrupt '{"version":1,"source":"otro","measured_utc":"x"}'
    Check 'lectura ajena o corrupta se ignora' ($null -eq (Read-MaestroClaudeSnapshot $corrupt $clock))

    $env:MAESTRO_LIMITS_CODEX = 'ok'
    $env:MAESTRO_LIMITS_CODEX_FILE = Join-Path $quota 'codex.json'
    Write-Text $env:MAESTRO_LIMITS_CODEX_FILE $both
    $env:MAESTRO_LIMITS_NOW = $clock.AddMinutes(1).ToString('o')
    $none = Invoke-Limits $quota @('limits')
    $claudeNone = ($none.Out -split "(?m)^Claude\s*$")[1]
    Check 'CLI sin lectura: camino verificado (Orca o /usage) y sin porcentaje inventado' (
        $none.Code -eq 0 -and $claudeNone -and $claudeNone -notmatch '%' -and (($claudeNone -match 'Orca' -and $claudeNone -match '/usage' -and
        $claudeNone -match 'Maestro.Limits.ClaudeStatusLine.ps1') -or $claudeNone -match 'CLI no esta en PATH')) $none.Out
    $env:LOCALAPPDATA = Join-Path $quota 'con-dato'
    $withData = Invoke-Limits $quota @('limits', '--verbose')
    Check 'CLI real muestra la cuota de Claude con su medicion' (
        $withData.Code -eq 0 -and $withData.Out -match '77% disponible' -and $withData.Out -match 'Medido hace 1 min' -and
        $withData.Out -match 'linea de estado de Claude Code \(rate_limits\)') $withData.Out
}
finally {
    $env:LOCALAPPDATA = $previousLocal
    Clear-LimitsStub
    if (Test-Path -LiteralPath $quota) { Remove-Item -LiteralPath $quota -Recurse -Force -ErrorAction SilentlyContinue }
}
if ($script:failed) { Write-Output "FAILED $script:failed"; exit 1 }
Write-Output 'ALL OK'
