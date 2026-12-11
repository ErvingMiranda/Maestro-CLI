# Smoke tests de la CLI. run/review reales usan MAESTRO_STUB_* y no llaman al CLI.
$ErrorActionPreference = 'Continue'
$Root = Split-Path -Parent $PSScriptRoot
$Maestro = Join-Path $Root 'scripts\maestro.ps1'
$script:failed = 0
$previousRuntime = $env:MAESTRO_RUNTIME_PATH
$testRuntime = Join-Path $env:TEMP ('maestro-test-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $testRuntime | Out-Null
$env:MAESTRO_RUNTIME_PATH = $testRuntime

$script:temps = New-Object System.Collections.Generic.List[string]
$script:runs = New-Object System.Collections.Generic.List[string]
$profileBefore = ''
if (Test-Path -LiteralPath $PROFILE) { $profileBefore = [System.IO.File]::ReadAllText($PROFILE) }

function Check([string]$Name, [bool]$Ok, [string]$Detail) {
    if ($Ok) { Write-Output "OK  $Name"; return }
    Write-Output "FAIL $Name"
    if ($Detail) {
        $shown = $Detail.Trim()
        if ($shown.Length -gt 900) { $shown = $shown.Substring(0, 900) }
        Write-Output $shown
    }
    $script:failed++
}

function Invoke-Maestro([string]$WorkDir, [string[]]$ArgList) {
    Push-Location $WorkDir
    try {
        $text = & powershell.exe -NoProfile -File $Maestro @ArgList 2>&1 | Out-String
        return @{ Code = $LASTEXITCODE; Out = $text }
    }
    finally { Pop-Location }
}

function New-TempDir([string]$Name) {
    $path = Join-Path $env:TEMP ("maestro-cli-$Name-" + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $path | Out-Null
    $script:temps.Add($path)
    return $path
}

function Section([string]$Text, [string]$Heading) {
    $parts = $Text -split [regex]::Escape($Heading), 2
    if ($parts.Count -lt 2) { return '' }
    return $parts[1]
}

function Has-Field([string]$Text, [string]$Name, [string]$Value) {
    return $Text -match ("(?m)^" + [regex]::Escape($Name) + "\s+" + [regex]::Escape($Value) + "\s*$")
}

function Take-Run([string]$Text) {
    if ($Text -notmatch 'Run:\s*([0-9a-f]{8})') { return $null }
    $id = $Matches[1]
    $hits = @(Get-ChildItem -LiteralPath $env:MAESTRO_RUNTIME_PATH -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -like "*-$id" })
    if ($hits.Count -ne 1) { return $null }
    $script:runs.Add($hits[0].FullName)
    return $hits[0].FullName
}

function Reset-UiLog {
    $utf8 = New-Object System.Text.UTF8Encoding $false
    [System.IO.File]::WriteAllText($env:MAESTRO_UI_LOG, '', $utf8)
}

function Read-UiLog {
    $utf8 = New-Object System.Text.UTF8Encoding $false
    return [System.IO.File]::ReadAllText($env:MAESTRO_UI_LOG, $utf8)
}

function Test-UiLogTarget([string]$Action, [string]$Expected) {
    $prefix = $Action + [char]9
    $entries = @((Read-UiLog) -split '\r?\n' | Where-Object { $_.StartsWith($prefix) })
    if ($entries.Count -ne 1) { return $false }
    $actual = $entries[0].Substring($prefix.Length)
    if (-not (Test-Path -LiteralPath $Expected) -or -not (Test-Path -LiteralPath $actual)) { return $false }
    $expectedItem = Get-Item -LiteralPath $Expected
    $actualItem = Get-Item -LiteralPath $actual
    if ($expectedItem.PSIsContainer -ne $actualItem.PSIsContainer -or $expectedItem.Name -ne $actualItem.Name) { return $false }
    if (-not $expectedItem.PSIsContainer) {
        $expectedParent = Split-Path -Leaf (Split-Path -Parent $Expected)
        $actualParent = Split-Path -Leaf (Split-Path -Parent $actual)
        return ($expectedParent -eq $actualParent -and (Get-FileHash -LiteralPath $Expected).Hash -eq (Get-FileHash -LiteralPath $actual).Hash)
    }
    return ((Get-FileHash -LiteralPath (Join-Path $Expected 'run.yaml')).Hash -eq (Get-FileHash -LiteralPath (Join-Path $actual 'run.yaml')).Hash)
}

function Set-AgentStub([int]$Code, [string]$Stdout, [string]$Stderr) {
    $utf8 = New-Object System.Text.UTF8Encoding $false
    $dir = New-TempDir 'stub'
    $out = Join-Path $dir 'out.txt'
    $err = Join-Path $dir 'err.txt'
    [System.IO.File]::WriteAllText($out, $Stdout, $utf8)
    [System.IO.File]::WriteAllText($err, $Stderr, $utf8)
    $env:MAESTRO_STUB_CODE = "$Code"
    $env:MAESTRO_STUB_STDOUT = $out
    $env:MAESTRO_STUB_STDERR = $err
    $env:MAESTRO_STUB_PROBE = 'ready'
}

function Clear-AgentStub {
    Remove-Item Env:\MAESTRO_STUB_CODE -ErrorAction SilentlyContinue
    Remove-Item Env:\MAESTRO_STUB_STDOUT -ErrorAction SilentlyContinue
    Remove-Item Env:\MAESTRO_STUB_STDERR -ErrorAction SilentlyContinue
    Remove-Item Env:\MAESTRO_STUB_PROBE -ErrorAction SilentlyContinue
}

function Quote-Win([string]$Text) {
    if ($null -eq $Text -or $Text.Length -eq 0) { return '""' }
    if ($Text -notmatch '[\s"]') { return $Text }
    return '"' + ($Text -replace '"', '\"') + '"'
}

function Invoke-MaestroUtf8([string]$WorkDir, [string[]]$ArgList) {
    $utf8 = New-Object System.Text.UTF8Encoding $false
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $psi.WorkingDirectory = $WorkDir
    $pieces = New-Object System.Collections.Generic.List[string]
    $pieces.Add('-NoProfile')
    $pieces.Add('-File')
    $pieces.Add((Quote-Win $Maestro))
    foreach ($arg in $ArgList) { $pieces.Add((Quote-Win $arg)) }
    $psi.Arguments = ($pieces.ToArray() -join ' ')
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.StandardOutputEncoding = $utf8
    $psi.StandardErrorEncoding = $utf8
    $psi.CreateNoWindow = $true
    $proc = New-Object System.Diagnostics.Process
    $proc.StartInfo = $psi
    [void]$proc.Start()
    $out = $proc.StandardOutput.ReadToEnd()
    $err = $proc.StandardError.ReadToEnd()
    [void]$proc.WaitForExit()
    return @{ Code = $proc.ExitCode; Out = ($out + $err) }
}

try {
    $env:MAESTRO_UI_LOG = Join-Path (New-TempDir 'uilog') 'ui.log'
    Reset-UiLog
    $bare = New-TempDir 'bare'
    $repo = New-TempDir 'repo'
    & git -C $repo init -q -b main
    if ($LASTEXITCODE -ne 0) { & git -C $repo init -q }
    & git -C $bare rev-parse --show-toplevel 1>$null 2>$null
    Check 'setup fuera de repo' ($LASTEXITCODE -ne 0) 'el directorio temporal esta dentro de un repo'

    $help = Invoke-Maestro $bare @('--help')
    $helpOk = $help.Code -eq 0 -and $help.Out -match 'USO' -and $help.Out -match 'COMANDOS' -and $help.Out -match '(?m)^\s+run\s' -and $help.Out -match '(?m)^\s+review\s' -and $help.Out -match '(?m)^\s+view\s+Muestra el resultado' -and $help.Out -match '(?m)^\s+open\s+Abre los archivos' -and $help.Out -match '(?m)^\s+check\s' -and $help.Out -match '(?m)^\s+prepare\s' -and $help.Out -match '(?m)^\s+dry-run\s' -and $help.Out -match '(?m)^\s+config\s' -and $help.Out -match '(?m)^\s+doctor\s' -and $help.Out -match '(?m)^\s+update\s' -and $help.Out -match '--repo' -and $help.Out -match '--driver' -and $help.Out -match '--help' -and $help.Out -match '--version'
    Check 'help global' $helpOk $help.Out
    Check 'help exit 3' ($help.Code -eq 0 -and $help.Out -match '3 limite de uso del agente' -and $help.Out -notmatch 'cuota de Claude') $help.Out

    $helpCmd = Invoke-Maestro $bare @('help')
    Check 'comando help' ($helpCmd.Code -eq 0 -and $helpCmd.Out -match 'OPCIONES GLOBALES') $helpCmd.Out

    foreach ($cmd in @('run', 'review', 'diff', 'view', 'open', 'config', 'doctor', 'menu')) {
        $page = Invoke-Maestro $bare @($cmd, '--help')
        $pageOk = $page.Code -eq 0 -and $page.Out -match 'USO' -and $page.Out -match 'ARGUMENTOS' -and $page.Out -match 'OPCIONES' -and $page.Out -match 'DEFAULTS' -and $page.Out -match 'EJEMPLOS'
        Check "$cmd --help" $pageOk $page.Out
    }
    $runHelp = Invoke-Maestro $bare @('run', '--help')
    Check 'run --help verbose' ($runHelp.Code -eq 0 -and $runHelp.Out -match '--verbose' -and $runHelp.Out -notmatch 'cuota de Claude') $runHelp.Out
    $reviewHelp = Invoke-Maestro $bare @('review', '--help')
    Check 'review --help verbose' ($reviewHelp.Code -eq 0 -and $reviewHelp.Out -match '--verbose' -and $reviewHelp.Out -match 'maestro review abc12345 --verbose' -and $reviewHelp.Out -notmatch 'cuota de Claude') $reviewHelp.Out
    $viewHelp = Invoke-Maestro $bare @('view', '--help')
    Check 'view --help ejemplos' ($viewHelp.Code -eq 0 -and $viewHelp.Out -match 'maestro view abc12345 --review') $viewHelp.Out
    $openHelp = Invoke-Maestro $bare @('open', '--help')
    Check 'open --help ejemplos' ($openHelp.Code -eq 0 -and $openHelp.Out -match 'maestro open abc12345 --select review') $openHelp.Out

    $version = Invoke-Maestro $bare @('--version')
    $versionLines = @($version.Out -split "`r?`n" | Where-Object { $_.Trim() -ne '' })
    $yamlText = [System.IO.File]::ReadAllText((Join-Path $Root 'config\maestro.yaml'))
    $source = [System.IO.File]::ReadAllText($Maestro)
    $declaredVersion = [regex]::Match($source, '(?m)^\$script:MaestroVersion\s*=\s*''(\d+\.\d+\.\d+)''')
    $versionOk = $declaredVersion.Success -and $version.Code -eq 0 -and $versionLines.Count -eq 1 -and
        $versionLines[0].Trim() -eq ('maestro ' + $declaredVersion.Groups[1].Value) -and $yamlText -match '(?m)^version:\s*0\.1\s*$'
    Check 'version' $versionOk $version.Out

    $show = Invoke-Maestro $repo @('config', 'show')
    $effective = Section $show.Out 'Configuracion efectiva'
    $origin = Section $effective 'Origen'
    $repoFull = [System.IO.Path]::GetFullPath($repo)
    $showOk = $show.Code -eq 0 -and (Has-Field $effective 'repository' $repoFull) -and (Has-Field $origin 'repository' 'autodetected') -and (Has-Field $effective 'driver' 'codex') -and (Has-Field $origin 'driver' 'config/maestro.yaml') -and (Has-Field $effective 'reasoning' 'medium') -and (Has-Field $effective 'subagents' 'enabled') -and (Has-Field $effective 'reviewer' 'codex')
    Check 'config show y autodeteccion' $showOk $show.Out

    $over = Invoke-Maestro $repo @('config', 'show', '--driver', 'claude')
    $overEffective = Section $over.Out 'Configuracion efectiva'
    $overOrigin = Section $overEffective 'Origen'
    $overOk = $over.Code -eq 0 -and (Has-Field $overEffective 'driver' 'claude') -and (Has-Field $overOrigin 'driver' 'cli') -and (Has-Field $overEffective 'reviewer' 'codex')
    Check 'override de driver' $overOk $over.Out

    $outside = Invoke-Maestro $bare @('run', 'tarea de prueba')
    $outsideOk = $outside.Code -eq 2 -and $outside.Out -match '--repo' -and $outside.Out -notmatch '(?m)^RUN '
    Check 'error fuera de un repo' $outsideOk $outside.Out

    $run = Invoke-Maestro $repo @('run', '-DryRun', 'Disenar una funcionalidad')
    $runDir = Take-Run $run.Out
    $runYaml = if ($runDir) { [System.IO.File]::ReadAllText((Join-Path $runDir 'run.yaml')) } else { '' }
    $runResponse = if ($runDir) { [System.IO.File]::ReadAllText((Join-Path $runDir 'response.md')) } else { '' }
    $runQuiet = $run.Out -notmatch '(?m)^COMMAND ' -and $run.Out -notmatch '(?m)^EXIT ' -and $run.Out -notmatch '(?m)^STATUS ' -and $run.Out -notmatch 'prompt_via' -and $run.Out -notmatch 'Exit code' -and $run.Out -notmatch 'Runtime path'
    $runOk = $run.Code -eq 0 -and $run.Out -match 'Dry-run listo' -and $run.Out -match 'Ejecutando con Codex' -and $run.Out -match 'maestro view ' -and $run.Out -match 'maestro open ' -and $run.Out -match 'Revisar con Codex' -and $runQuiet -and $runYaml -match "driver: 'codex'" -and $runYaml -match "role: 'lead'" -and $runYaml -match "status: 'dry_run'" -and $runResponse -match 'dry-run'
    Check 'run con defaults' $runOk $run.Out

    try {
        $targetBefore = (& git -C $repo status --porcelain | Out-String)
        $filesBefore = @(Get-ChildItem -LiteralPath $repo -Recurse -Force -File | ForEach-Object { $_.FullName + ':' + (Get-FileHash -LiteralPath $_.FullName).Hash }) -join "`n"
        foreach ($implementDriver in @('codex', 'claude')) {
            $stubVersion = if ($implementDriver -eq 'codex') { 'codex-cli 0.160.1' } else { '2.1.296 (Claude Code)' }
            Set-AgentStub 0 $stubVersion ''
            $preview = Invoke-Maestro $repo @('run', '-Role', 'implement', '--driver', $implementDriver, '-DryRun', '--verbose', 'Preparar cambio')
            $previewDir = Take-Run $preview.Out
            $previewYaml = if ($previewDir) { [IO.File]::ReadAllText((Join-Path $previewDir 'run.yaml')) } else { '' }
            $safeFlags = if ($implementDriver -eq 'codex') { $preview.Out -match 'workspace-write' -and $preview.Out -match 'approval_policy' -and $preview.Out -match 'network_access=false' } else { $preview.Out -match 'acceptEdits' -and $preview.Out -match '--restricted' }
            Check "implement $implementDriver DryRun" ($preview.Code -eq 0 -and $previewDir -and $safeFlags -and $previewYaml -match "role: 'implement'" -and $previewYaml -match "status: 'dry_run'" -and $previewYaml -match "preflight_status: 'ready'" -and $previewYaml -match 'driver_version:' -and $preview.Out -match 'No se crea el worktree') ($preview.Out + $previewYaml)
        }
        $previewCommand = Invoke-Maestro $repo @('dry-run', '-Role', 'implement', '--driver', 'claude')
        Check 'comando dry-run implement' ($previewCommand.Code -eq 0 -and $previewCommand.Out -match 'No se crea el worktree' -and $previewCommand.Out -match '--restricted') $previewCommand.Out
        Set-AgentStub 0 'codex-cli 0.162.1' ''
        Remove-Item Env:\MAESTRO_STUB_PROBE -ErrorAction SilentlyContinue
        $badVersion = Invoke-Maestro $repo @('run', '-Role', 'implement', '--driver', 'codex', '-DryRun', 'Preparar cambio')
        $badVersionDir = Take-Run $badVersion.Out
        $badVersionYaml = if ($badVersionDir) { [IO.File]::ReadAllText((Join-Path $badVersionDir 'run.yaml')) } else { '' }
        Check 'Codex version sin probe registrada' ($badVersion.Code -eq 0 -and $badVersion.Out -match 'capability probe' -and $badVersionYaml -match "driver_version: '0.162.1'" -and $badVersionYaml -match "preflight_status: 'probe_required'") ($badVersion.Out + $badVersionYaml)
        $runsBefore = @(Get-ChildItem $env:MAESTRO_RUNTIME_PATH -Directory).Count
        $blocked = Invoke-Maestro $repo @('run', '-Role', 'implement', '--driver', 'codex', 'Cambiar codigo')
        $runsAfter = @(Get-ChildItem $env:MAESTRO_RUNTIME_PATH -Directory).Count
        Check 'implement sin probe no ejecuta' ($blocked.Code -eq 2 -and $blocked.Out -match 'capability probe' -and $blocked.Out -notmatch 'Implementando en un worktree' -and $runsBefore -eq $runsAfter) $blocked.Out
        Set-AgentStub 0 'codex-cli 0.160.1' 'helper_unknown_error: setup refresh had errors'
        $badInfra = Invoke-Maestro $repo @('run', '-Role', 'implement', '--driver', 'codex', '-DryRun', 'Preparar cambio')
        $badInfraDir = Take-Run $badInfra.Out
        $badInfraYaml = if ($badInfraDir) { [IO.File]::ReadAllText((Join-Path $badInfraDir 'run.yaml')) } else { '' }
        Check 'preflight infra exit 0 sin ejecucion' ($badInfra.Code -eq 0 -and $badInfra.Out -match 'fallo conocido de infraestructura' -and $badInfraYaml -match "preflight_status: 'failed_infrastructure'" -and $badInfraYaml -match "status: 'dry_run'") ($badInfra.Out + $badInfraYaml)
        $filesAfter = @(Get-ChildItem -LiteralPath $repo -Recurse -Force -File | ForEach-Object { $_.FullName + ':' + (Get-FileHash -LiteralPath $_.FullName).Hash }) -join "`n"
        $targetAfter = (& git -C $repo status --porcelain | Out-String)
        Check 'implement repo y metadata intactos' ($targetBefore -eq $targetAfter -and $filesBefore -eq $filesAfter) $targetAfter
    }
    finally { Clear-AgentStub }

    $verboseRun = Invoke-Maestro $repo @('run', '--verbose', '-DryRun', 'Con detalle')
    $verboseDir = Take-Run $verboseRun.Out
    $verboseOk = $verboseRun.Code -eq 0 -and $verboseDir -and $verboseRun.Out -match 'Exit code:' -and $verboseRun.Out -match 'Runtime path:' -and $verboseRun.Out -match 'Command:' -and $verboseRun.Out -match 'Prompt transport:' -and $verboseRun.Out -match '0\.0s' -and $verboseRun.Out -match 'codex exec'
    Check 'run --verbose' $verboseOk $verboseRun.Out

    $overrideRun = Invoke-Maestro $repo @('run', '--driver', 'claude', '-DryRun', 'Solo esta vez')
    $overrideDir = Take-Run $overrideRun.Out
    $overrideYaml = if ($overrideDir) { [System.IO.File]::ReadAllText((Join-Path $overrideDir 'run.yaml')) } else { '' }
    $overrideResponse = if ($overrideDir) { [System.IO.File]::ReadAllText((Join-Path $overrideDir 'response.md')) } else { '' }
    $overrideOk = $overrideRun.Code -eq 0 -and $overrideYaml -match "driver: 'claude'" -and $overrideResponse -match 'dry-run' -and $overrideRun.Out -match 'Ejecutando con Claude' -and $overrideRun.Out -match 'Modelo: Claude Opus' -and $overrideRun.Out -notmatch 'MODEL null' -and $overrideRun.Out -notmatch 'Modelo: null'
    Check 'run pisa el YAML' $overrideOk $overrideRun.Out

    $old = Invoke-Maestro $repo @('run', '-Repo', $repo, '-Driver', 'codex', '-Role', 'explore', '-Task', 'Sintaxis anterior', '-DryRun')
    $oldDir = Take-Run $old.Out
    $oldYaml = if ($oldDir) { [System.IO.File]::ReadAllText((Join-Path $oldDir 'run.yaml')) } else { '' }
    $oldOk = $old.Code -eq 0 -and $oldYaml -match "driver: 'codex'" -and $oldYaml -match "role: 'explore'" -and $oldYaml -match "status: 'dry_run'"
    Check 'sintaxis anterior' $oldOk $old.Out

    $utf8 = New-Object System.Text.UTF8Encoding $false
    $marks = -join @([char]0x00E1, [char]0x00E9, [char]0x00ED, [char]0x00F3, [char]0x00FA, ' ', [char]0x00F1, ' ', [char]0x00BF, [char]0x00A1)
    $fixId = 'a1b2c3d4'
    $fixDir = Join-Path $env:MAESTRO_RUNTIME_PATH "20260101-000000-fixture-$fixId"
    New-Item -ItemType Directory -Path $fixDir -Force | Out-Null
    $script:runs.Add($fixDir)
    [System.IO.File]::WriteAllText((Join-Path $fixDir 'response.md'), "Hola $marks`n", $utf8)
    $yaml = "run_id: '$fixId'`ndriver: 'codex'`nstatus: 'completed'`nrepo: '$($repo.Replace("'", "''"))'`n"
    [System.IO.File]::WriteAllText((Join-Path $fixDir 'run.yaml'), $yaml, $utf8)
    [System.IO.File]::WriteAllText((Join-Path $fixDir 'handoff.md'), "# pack`n", $utf8)

    Reset-UiLog
    $viewed = Invoke-MaestroUtf8 $bare @('view', $fixId)
    $viewOk = $viewed.Code -eq 0 -and $viewed.Out.Contains($marks) -and (Test-UiLogTarget 'view' (Join-Path $fixDir 'response.md'))
    Check 'view response' $viewOk $viewed.Out

    $collision = Join-Path $bare $fixId
    [System.IO.File]::WriteAllText($collision, 'archivo que coincide con un run-id', $utf8)
    $fileFirst = Invoke-Maestro $bare @('view', $fixId)
    Check 'archivo tiene prioridad sobre run-id existente' ($fileFirst.Code -ne 0 -and $fileFirst.Out -match 'no tiene un visor' -and $fileFirst.Out -notmatch 'Hola') $fileFirst.Out
    Remove-Item -LiteralPath $collision -Force

    $missingReview = Invoke-Maestro $bare @('view', $fixId, '--review')
    Check 'review inexistente' ($missingReview.Code -ne 0 -and $missingReview.Out -match 'todavia no tiene una revision' -and $missingReview.Out -match "maestro review $fixId") $missingReview.Out

    $missingRun = Invoke-Maestro $bare @('view', 'no-such1')
    Check 'run inexistente' ($missingRun.Code -ne 0 -and $missingRun.Out -match 'No encontre el run no-such1') $missingRun.Out

    [System.IO.File]::WriteAllText((Join-Path $fixDir 'review-response.md'), "Resumen`n", $utf8)
    [System.IO.File]::WriteAllText((Join-Path $fixDir 'review-full.md'), "Revision completa $marks`n", $utf8)
    Reset-UiLog
    $viewReview = Invoke-MaestroUtf8 $bare @('view', $fixId, '--review')
    $fullPath = Join-Path $fixDir 'review-full.md'
    $viewReviewOk = $viewReview.Code -eq 0 -and $viewReview.Out.Contains("Revision completa $marks") -and (Test-UiLogTarget 'view' $fullPath)
    Check 'view review completa' $viewReviewOk $viewReview.Out

    Reset-UiLog
    $openResponse = Invoke-Maestro $bare @('open', $fixId, '--select', 'response')
    $responsePath = (Resolve-Path -LiteralPath (Join-Path $fixDir 'response.md')).Path
    $tab = [char]9
    $openResponseOk = $openResponse.Code -eq 0 -and (Test-UiLogTarget 'select' $responsePath) -and $openResponse.Out -notmatch 'explorer'
    Check 'seleccionar response' $openResponseOk ((Read-UiLog) + "`n" + $openResponse.Out)

    Reset-UiLog
    $openReview = Invoke-Maestro $bare @('open', $fixId, '--select', 'review')
    $fullResolved = (Resolve-Path -LiteralPath $fullPath).Path
    $openReviewOk = $openReview.Code -eq 0 -and (Test-UiLogTarget 'select' $fullResolved)
    Check 'seleccionar review' $openReviewOk ((Read-UiLog) + "`n" + $openReview.Out)

    Reset-UiLog
    $opened = Invoke-Maestro $bare @('open', $fixId)
    $openDir = (Resolve-Path -LiteralPath $fixDir).Path
    Check 'abrir carpeta' ($opened.Code -eq 0 -and (Test-UiLogTarget 'open' $openDir)) ((Read-UiLog) + "`n" + $opened.Out)

    $emptyId = 'b2c3d4e5'
    $emptyDir = Join-Path $env:MAESTRO_RUNTIME_PATH "20260101-000001-fixture-$emptyId"
    New-Item -ItemType Directory -Path $emptyDir -Force | Out-Null
    $script:runs.Add($emptyDir)
    [System.IO.File]::WriteAllText((Join-Path $emptyDir 'response.md'), "   `n", $utf8)
    $emptyView = Invoke-Maestro $bare @('view', $emptyId)
    Check 'markdown vacio' ($emptyView.Code -ne 0 -and $emptyView.Out -match 'esta vacio') $emptyView.Out
    $noReview = Invoke-Maestro $bare @('open', $emptyId, '--select', 'review')
    Check 'open sin revision' ($noReview.Code -ne 0 -and $noReview.Out -match 'no tiene review-response.md' -and $noReview.Out -match "maestro review $emptyId" -and (Read-UiLog) -notmatch 'select') $noReview.Out

    $porcelainBefore = (& git -C $repo status --porcelain | Out-String)
    $sameReview = Invoke-Maestro $bare @('review', $fixId, '-DryRun')
    $sameQuiet = $sameReview.Out -notmatch 'Revision cruzada' -and $sameReview.Out -notmatch 'cross-family' -and $sameReview.Out -notmatch '(?m)^COMMAND ' -and $sameReview.Out -notmatch 'prompt_via' -and $sameReview.Out -notmatch 'Exit code'
    $sameOk = $sameReview.Code -eq 0 -and $sameReview.Out -match 'Misma familia' -and $sameReview.Out -match 'Codex -> Codex' -and $sameReview.Out -match "maestro view $fixId --review" -and $sameReview.Out -match "maestro open $fixId --select review" -and $sameQuiet
    Check 'review simplificada' $sameOk $sameReview.Out

    $crossReview = Invoke-Maestro $bare @('review', $fixId, '--driver', 'claude', '--verbose', '-DryRun')
    $porcelainAfter = (& git -C $repo status --porcelain | Out-String)
    $crossOk = $crossReview.Code -eq 0 -and $crossReview.Out -match 'Revision cruzada' -and $crossReview.Out -match 'Codex -> Claude \(Claude Opus\)' -and $crossReview.Out -match 'Exit code:' -and $crossReview.Out -match 'Prompt transport:' -and $crossReview.Out -match '--permission-mode plan' -and $crossReview.Out -match '--output-format json' -and $crossReview.Out -notmatch 'bypassPermissions' -and $crossReview.Out -notmatch 'acceptEdits' -and $porcelainBefore -eq $porcelainAfter
    Check 'review verbose y solo lectura' $crossOk $crossReview.Out

    function Test-StubRun([string]$Name, [string]$Driver, [int]$StubCode, [string]$Stdout, [string]$Stderr, [string]$Status, [int]$ExitCode, [string]$Notice) {
        Set-AgentStub $StubCode $Stdout $Stderr
        $result = Invoke-Maestro $repo @('run', '--driver', $Driver, 'tarea de cuota')
        $dir = Take-Run $result.Out
        $yaml = if ($dir) { [System.IO.File]::ReadAllText((Join-Path $dir 'run.yaml')) } else { '' }
        $logged = ''
        if ($dir) {
            $logged = [System.IO.File]::ReadAllText((Join-Path $dir 'stdout.log')) + [System.IO.File]::ReadAllText((Join-Path $dir 'stderr.log'))
        }
        $quiet = $result.Out -notmatch 'Exit code:' -and $result.Out -notmatch 'MAESTRO-STUB'
        $noticeOk = if ($Notice) { $result.Out -match [regex]::Escape($Notice) -and $result.Out -match 'No se reintenta automaticamente' } else { $result.Out -notmatch 'limitado por cuota' }
        $failedOk = if ($ExitCode -eq 1) { $result.Out -match '\[XX\]' } else { $true }
        $statusOk = $yaml -match "status: '$Status'"
        $driverOk = $yaml -match "driver: '$Driver'"
        $loggedOk = $logged -match 'MAESTRO-STUB'
        $ok = $result.Code -eq $ExitCode -and $dir -and $statusOk -and $driverOk -and $loggedOk -and $quiet -and $noticeOk -and $failedOk
        $script:stubResult = @{ Dir = $dir; Out = $result.Out; Code = $result.Code }
        Check $Name $ok ("code=$($result.Code) status=$statusOk driver=$driverOk logged=$loggedOk quiet=$quiet notice=$noticeOk xx=$failedOk`n" + $result.Out + "`n" + $yaml)
    }

    try {
        $marker = 'MAESTRO-STUB'
        $limit = "You have hit your usage limit`n$marker`n"
        Test-StubRun 'claude cuota' 'claude' 1 '' $limit 'blocked_by_usage_limit' 3 'Claude esta limitado por cuota'
        Test-StubRun 'codex cuota' 'codex' 1 '' $limit 'blocked_by_usage_limit' 3 'Codex esta limitado por cuota'
        Set-AgentStub 1 '' $limit
        $verboseLimit = Invoke-Maestro $repo @('run', '--driver', 'codex', '--verbose', 'tarea de cuota')
        $verboseDir = Take-Run $verboseLimit.Out
        Check 'codex cuota verbose' ($verboseLimit.Code -eq 3 -and $verboseDir -and $verboseLimit.Out -match 'Codex esta limitado por cuota' -and $verboseLimit.Out -match 'blocked_by_usage_limit' -and $verboseLimit.Out -match 'Exit code:' -and $verboseLimit.Out -notmatch 'MAESTRO-STUB') $verboseLimit.Out
        Test-StubRun 'codex 429' 'codex' 1 '' "HTTP 429 Too Many Requests`n$marker`n" 'blocked_by_usage_limit' 3 'Codex esta limitado por cuota'
        Test-StubRun 'claude error real' 'claude' 1 '' "authentication failed`n$marker`n" 'failed' 1 ''
        Test-StubRun 'codex error real' 'codex' 1 '' "authentication failed`n$marker`n" 'failed' 1 ''

        foreach ($infra in @('helper_unknown_error: setup refresh had errors', 'Failed to create unified exec process', 'windows sandbox failed')) {
            Test-StubRun "infra exit 0: $infra" 'codex' 0 '' "$infra`n$marker`n" 'failed_infrastructure' 1 ''
        }
        Test-StubRun 'infra desde JSON Claude' 'claude' 0 ('{"type":"result","result":"' + $marker + '","error":"windows sandbox failed"}') '' 'failed_infrastructure' 1 ''
        Test-StubRun 'cuota precede infraestructura' 'codex' 1 '' "You have hit your usage limit`nwindows sandbox failed`n$marker" 'blocked_by_usage_limit' 3 'Codex esta limitado por cuota'
        Test-StubRun 'codex normal exit 0' 'codex' 0 "Respuesta normal.`n$marker" '' 'completed' 0 ''

        Test-StubRun 'exit 0 con quota' 'codex' 0 "La nota habla de la quota del servicio.`n$marker`n" '' 'completed' 0 ''
        $quotaRun = $script:stubResult
        $quotaId = if ($quotaRun.Out -match 'Run:\s*([0-9a-f]{8})') { $Matches[1] } else { '' }
        Set-AgentStub 1 '' $limit
        $claudeReview = Invoke-Maestro $repo @('review', $quotaId, '--driver', 'claude')
        $quotaYaml = if ($quotaRun.Dir) { [System.IO.File]::ReadAllText((Join-Path $quotaRun.Dir 'run.yaml')) } else { '' }
        $claudeReviewYaml = if ($quotaRun.Dir) { [System.IO.File]::ReadAllText((Join-Path $quotaRun.Dir 'review.yaml')) } else { '' }
        $claudeReviewLog = if ($quotaRun.Dir) { [System.IO.File]::ReadAllText((Join-Path $quotaRun.Dir 'review-stderr.log')) } else { '' }
        $claudeReviewOk = $claudeReview.Code -eq 3 -and $quotaYaml -match "status: 'completed'" -and $claudeReviewYaml -match "status: 'blocked_by_usage_limit'" -and $claudeReviewYaml -match "driver: 'claude'" -and $claudeReview.Out -match 'Claude esta limitado por cuota' -and $claudeReview.Out -notmatch 'Exit code:' -and $claudeReview.Out -notmatch 'MAESTRO-STUB' -and $claudeReviewLog -match 'MAESTRO-STUB'
        Check 'review claude cuota no toca el run' $claudeReviewOk ($claudeReview.Out + "`n" + $quotaYaml + "`n" + $claudeReviewYaml)

        Test-StubRun 'claude run completo' 'claude' 0 "Respuesta lista.`n$marker`n" '' 'completed' 0 ''
        $claudeOk = $script:stubResult
        $claudeId = if ($claudeOk.Out -match 'Run:\s*([0-9a-f]{8})') { $Matches[1] } else { '' }
        Set-AgentStub 1 '' "HTTP 429 Too Many Requests`n$marker`n"
        $codexReview = Invoke-Maestro $repo @('review', $claudeId, '--driver', 'codex')
        $claudeYaml = if ($claudeOk.Dir) { [System.IO.File]::ReadAllText((Join-Path $claudeOk.Dir 'run.yaml')) } else { '' }
        $codexReviewYaml = if ($claudeOk.Dir) { [System.IO.File]::ReadAllText((Join-Path $claudeOk.Dir 'review.yaml')) } else { '' }
        $codexReviewLog = if ($claudeOk.Dir) { [System.IO.File]::ReadAllText((Join-Path $claudeOk.Dir 'review-stderr.log')) } else { '' }
        $codexReviewOk = $codexReview.Code -eq 3 -and $claudeYaml -match "status: 'completed'" -and $codexReviewYaml -match "status: 'blocked_by_usage_limit'" -and $codexReviewYaml -match "driver: 'codex'" -and $codexReview.Out -match 'Codex esta limitado por cuota' -and $codexReview.Out -notmatch 'Exit code:' -and $codexReviewLog -match 'MAESTRO-STUB'
        Check 'review codex 429 no toca el run' $codexReviewOk ($codexReview.Out + "`n" + $claudeYaml + "`n" + $codexReviewYaml)
    }
    finally { Clear-AgentStub }

    Set-AgentStub 0 'codex-cli 0.162.1' ''
    $doctor = Invoke-Maestro $Root @('doctor')
    $doctorTail = (@($doctor.Out -split "`r?`n" | Where-Object { $_.Trim() -ne '' }) | Select-Object -Last 1)
    $doctorCodeOk = ($doctorTail -eq 'Maestro no esta listo.' -and $doctor.Code -eq 1) -or ($doctorTail -eq 'Maestro puede usarse, con advertencias.' -and $doctor.Code -eq 0) -or ($doctorTail -eq 'Maestro esta listo.' -and $doctor.Code -eq 0)
    $doctorOk = $doctorCodeOk -and $doctor.Out -match '\[OK\] Git' -and $doctor.Out -match '\[OK\] Repositorio detectado' -and $doctor.Out -match 'config/maestro.yaml' -and $doctor.Out -match '\[OK\] prompts|\[XX\] Faltan prompts'
    Check 'doctor' $doctorOk $doctor.Out

    $doctorBare = Invoke-Maestro $bare @('doctor')
    Check 'doctor sin repo' ($doctorBare.Out -match '\[!!\] No se detecto un repositorio Git') $doctorBare.Out
    Clear-AgentStub
    # Primer arranque: sin Codex ni Claude en PATH, doctor orienta y no sugiere un probe imposible.
    $savedPath = $env:PATH
    try {
        $env:PATH = "$env:SystemRoot\System32;$PSHOME;$(Split-Path -Parent (Get-Command git.exe).Source)"
        $doctorNoAgents = Invoke-Maestro $Root @('doctor')
    }
    finally { $env:PATH = $savedPath }
    $noAgentsOk = $doctorNoAgents.Code -eq 1 -and $doctorNoAgents.Out -match 'cambia el driver con maestro config' -and $doctorNoAgents.Out -match 'Sin agentes tambien funcionan' -and $doctorNoAgents.Out -notmatch 'doctor --probe'
    Check 'doctor sin agentes orienta' $noAgentsOk $doctorNoAgents.Out

    function Fail { param([string]$Message, [int]$Code = 2); throw $Message }
    . (Join-Path $Root 'scripts\Maestro.Cli.ps1')
    . (Join-Path $Root 'scripts\Maestro.Runtime.ps1')
    $samplePath = Join-Path $repo 'sample.yaml'
    $sample = @"
driver:
  default: claude
reasoning:
  default: high
subagents:
  enabled: false
review:
  driver: codex
claude:
  lead: haiku
"@
    [System.IO.File]::WriteAllText($samplePath, $sample)
    $fromYaml = Get-MaestroSettings -Cli @{ Driver = $null; Repo = $null; Role = $null } -ConfigPath $samplePath
    $yamlOk = $fromYaml.Driver -eq 'claude' -and $fromYaml.DriverSource -eq 'config/maestro.yaml' -and $fromYaml.Reasoning -eq 'high' -and $fromYaml.Subagents -eq 'disabled' -and $fromYaml.ClaudeModels.lead -eq 'haiku'
    Check 'lectura del YAML' $yamlOk ("driver=$($fromYaml.Driver) source=$($fromYaml.DriverSource) reasoning=$($fromYaml.Reasoning)")
    $fromCli = Get-MaestroSettings -Cli @{ Driver = 'codex'; Repo = $null; Role = $null } -ConfigPath $samplePath
    Check 'CLI gana al YAML' ($fromCli.Driver -eq 'codex' -and $fromCli.DriverSource -eq 'cli') "driver=$($fromCli.Driver) source=$($fromCli.DriverSource)"
    Check 'duracion 42 s' ((Format-HumanDuration 42) -eq '42 s') (Format-HumanDuration 42)
    Check 'duracion 1 min 57 s' ((Format-HumanDuration 117) -eq '1 min 57 s') (Format-HumanDuration 117)
    Check 'duracion 9 min 36 s' ((Format-HumanDuration 575.7) -eq '9 min 36 s') (Format-HumanDuration 575.7)
    Check 'modelo pedido' ((Format-MaestroModelName $null 'opus') -eq 'Claude Opus') ''
    Check 'modelo resuelto' ((Format-MaestroModelName 'claude-sonnet-5-5' 'opus') -eq 'claude-sonnet-5-5') ''
    $spaced = Format-ExplorerArgument 'C:\My Repo\response.md' $true
    Check 'ruta con espacios' ($spaced -eq '/select,"C:\My Repo\response.md"') $spaced

    $planRoot = Join-Path (New-TempDir 'plans') 'home'
    $planDir = Join-Path $planRoot '.claude\plans'
    New-Item -ItemType Directory -Path $planDir -Force | Out-Null
    $oldPlan = Join-Path $planDir 'old.md'
    [System.IO.File]::WriteAllText($oldPlan, "viejo`n", $utf8)
    $started = Get-Date
    Start-Sleep -Milliseconds 20
    $newPlan = Join-Path $planDir 'full.md'
    $otherPlan = Join-Path $planDir 'other.md'
    [System.IO.File]::WriteAllText($newPlan, "plan completo`n", $utf8)
    [System.IO.File]::WriteAllText($otherPlan, "otro`n", $utf8)
    $cited = Resolve-MaestroClaudePlan -Text "ver ``$newPlan``" -Existing @($oldPlan) -Started $started
    Check 'plan citado' ($cited.Status -eq 'cited' -and $cited.Path -eq [IO.Path]::GetFullPath($newPlan) -and [IO.File]::ReadAllText($cited.Path, $utf8) -eq "plan completo`n") $cited.Path
    Add-Type -TypeDefinition @'
using System; using System.Text; using System.Runtime.InteropServices;
public static class MaestroShortPath { [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)] public static extern uint GetShortPathName(string path, StringBuilder buffer, uint length); }
'@
    $runnerTemp = New-TempDir 'runner plans with spaces'
    $runnerDir = Join-Path $runnerTemp 'home\.claude\plans'
    New-Item -ItemType Directory -Path $runnerDir -Force | Out-Null
    $runnerOld = Join-Path $runnerDir 'old.md'
    $runnerFull = Join-Path $runnerDir 'full.md'
    [IO.File]::WriteAllText($runnerOld, 'old', $utf8)
    [IO.File]::WriteAllText($runnerFull, 'runner exact content', $utf8)
    # En CI, el prefijo temporal puede tener alias 8.3 y el segmento .claude\plans se conserva literal.
    $shortBuffer = New-Object Text.StringBuilder 4096
    $shortLength = [MaestroShortPath]::GetShortPathName($runnerTemp, $shortBuffer, 4096)
    $runnerAlias = Join-Path $shortBuffer.ToString() 'home\.claude\plans\full.md'
    $homeBefore = $env:HOME; $userBefore = $env:USERPROFILE
    try {
        $env:HOME = Join-Path $runnerDir '..\..'
        $env:USERPROFILE = Join-Path $runnerDir 'different profile'
        $runnerCited = Resolve-MaestroClaudePlan -Text ('ver "' + $runnerAlias + '"') -Existing @($runnerOld) -Started $started
        Check 'plan citado runner TEMP 8.3 HOME distinto espacios y contenido' ($shortLength -gt 0 -and $runnerCited.Status -eq 'cited' -and $runnerCited.Path -eq [IO.Path]::GetFullPath($runnerFull) -and [IO.File]::ReadAllText($runnerCited.Path, $utf8) -ceq 'runner exact content') ($runnerAlias + ' -> ' + $runnerCited.Path)
        $runnerStale = Resolve-MaestroClaudePlan -Text $runnerAlias -Existing @($runnerFull) -Started $started
        Check 'alias corto no evade plan existente' ($runnerStale.Status -eq 'unattributed' -and -not $runnerStale.Path) $runnerStale.Status
    }
    finally { $env:HOME = $homeBefore; $env:USERPROFILE = $userBefore }
    $stale = Resolve-MaestroClaudePlan -Text "ver ``$oldPlan``" -Existing @($oldPlan) -Started $started
    Check 'plan viejo no se copia' ($stale.Status -eq 'unattributed' -and -not $stale.Path) $stale.Status
    $newest = Resolve-MaestroClaudePlan -Text 'sin ruta' -Existing @() -Started $started
    Check 'no usa el plan mas reciente' ($newest.Status -eq 'none' -and -not $newest.Path) $newest.Status
    $both = Resolve-MaestroClaudePlan -Text "``$newPlan`` y ``$otherPlan``" -Existing @() -Started $started
    Check 'dos planes no se adivinan' ($both.Status -eq 'unattributed' -and -not $both.Path) $both.Status
    $doubled = $newPlan.Replace('\', '\\')
    $flat = Expand-MaestroClaudeCiteText $doubled '' ''
    $escapedHit = @(Get-MaestroCitedPlanPaths $flat)
    Check 'ruta de plan citada' ($escapedHit -contains $newPlan) ($flat + ' => ' + ($escapedHit -join ' | '))

    $disabledPath = Join-Path $repo 'disabled.yaml'
    [System.IO.File]::WriteAllText($disabledPath, "repository:`r`n  autodetect: false`r`n")
    $disabled = Get-MaestroSettings -Cli @{ Driver = $null; Repo = $null; Role = $null } -ConfigPath $disabledPath
    $disabledMsg = ''
    try { Resolve-MaestroRequiredRepo $disabled } catch { $disabledMsg = [string]$_.Exception.Message }
    Check 'autodetect apagado' ($disabled.RepoSource -eq 'disabled' -and $disabledMsg -match '--repo') $disabledMsg

    $fakeProfile = Join-Path $repo 'profile.ps1'
    [System.IO.File]::WriteAllText($fakeProfile, "# other`r`n")
    $installed = & powershell.exe -NoProfile -File (Join-Path $Root 'scripts\install-maestro.ps1') -ProfilePath $fakeProfile 2>&1 | Out-String
    $profileText = [System.IO.File]::ReadAllText($fakeProfile)
    $installOk = $LASTEXITCODE -eq 0 -and $profileText -match 'function maestro' -and $profileText -match [regex]::Escape($Maestro) -and $profileText -match '# other'
    Check 'instalacion en perfil de prueba' $installOk ($installed + "`n" + $profileText)
    $removed = & powershell.exe -NoProfile -File (Join-Path $Root 'scripts\uninstall-maestro.ps1') -ProfilePath $fakeProfile 2>&1 | Out-String
    $profileAfterInstall = [System.IO.File]::ReadAllText($fakeProfile)
    Check 'desinstalacion en perfil de prueba' ($LASTEXITCODE -eq 0 -and $profileAfterInstall -notmatch 'function maestro' -and $profileAfterInstall -match '# other') ($removed + "`n" + $profileAfterInstall)

    # Windows PowerShell 5.1 lee un .ps1 sin BOM como ANSI: ruta con tildes y enie, perfil ANSI o UTF-16 con contenido previo.
    $n = [char]0x00F1; $o = [char]0x00F3
    $accented = Join-Path $repo "Instalaci${o}n Peque${n}a"
    New-Item -ItemType Directory -Path $accented | Out-Null
    foreach ($name in @('install-maestro.ps1', 'uninstall-maestro.ps1', 'Maestro.Profile.ps1')) { Copy-Item -LiteralPath (Join-Path $Root "scripts\$name") -Destination $accented }
    [IO.File]::WriteAllText((Join-Path $accented 'maestro.ps1'), "Write-Output ('MAESTRO-STUB ' + (`$args -join ','))`r`n")
    foreach ($case in @(@{ Name = 'ansi'; Encoding = [Text.Encoding]::Default; Bom = $false }, @{ Name = 'utf16'; Encoding = [Text.Encoding]::Unicode; Bom = $true })) {
        $accentedProfile = Join-Path $repo "perfil-$($case.Name)-a${n}o.ps1"
        $bytes = $case.Encoding.GetBytes("# configuraci${o}n de Mu${n}oz`r`nSet-Alias ll Get-ChildItem`r`n")
        if ($case.Bom) { $bytes = $case.Encoding.GetPreamble() + $bytes }
        [IO.File]::WriteAllBytes($accentedProfile, [byte[]]$bytes)
        $null = & powershell.exe -NoProfile -File (Join-Path $accented 'install-maestro.ps1') -ProfilePath $accentedProfile
        $installCode = $LASTEXITCODE
        $call = (& powershell.exe -NoProfile -Command ". '$accentedProfile'; maestro uno dos; (Get-Alias ll).Definition" 2>&1 | Out-String)
        $null = & powershell.exe -NoProfile -File (Join-Path $accented 'uninstall-maestro.ps1') -ProfilePath $accentedProfile
        $identical = [Convert]::ToBase64String($bytes) -eq [Convert]::ToBase64String([IO.File]::ReadAllBytes($accentedProfile))
        Check "perfil $($case.Name) con tildes: maestro corre y desinstalar deja los bytes originales" ($installCode -eq 0 -and $LASTEXITCODE -eq 0 -and $call -match 'MAESTRO-STUB uno,dos' -and $call -match 'Get-ChildItem' -and $identical) $call
    }
}
finally {
    foreach ($dir in $script:runs) {
        if ($dir -and (Test-Path -LiteralPath $dir)) { Remove-Item -LiteralPath $dir -Recurse -Force }
    }
    foreach ($dir in $script:temps) {
        if ($dir -and (Test-Path -LiteralPath $dir)) { Remove-Item -LiteralPath $dir -Recurse -Force }
    }
}

$profileAfter = ''
if (Test-Path -LiteralPath $PROFILE) { $profileAfter = [System.IO.File]::ReadAllText($PROFILE) }
Check 'perfil real intacto' ($profileBefore -eq $profileAfter) 'el perfil de PowerShell del usuario cambio'

if ($script:failed -gt 0) {
    Write-Output "FAILED $($script:failed)"
    exit 1
}
Write-Output 'ALL OK'
exit 0
