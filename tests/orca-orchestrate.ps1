# Contrato de orchestrate. Ejecutar por separado en el candidato con el despacho 0.8.0.
# Los procesos de Orca y de agentes se sustituyen por ejecutables locales.
$ErrorActionPreference = 'Stop'
$entry = Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts\maestro.ps1'
$shell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$tempParent = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')
$temp = Join-Path $tempParent ('maestro orca test ' + [guid]::NewGuid().ToString('N'))
$repo = Join-Path $temp 'repo con espacios'
$runtime = Join-Path $temp 'runtime con espacios'
$orcaBin = Join-Path $temp 'orca bin'
$agentBin = Join-Path $temp 'agent bin'
$orca = Join-Path $orcaBin 'orca.exe'
$orcaLog = Join-Path $temp 'orca.log'
$agentLog = Join-Path $temp 'agents.log'
$uiLog = Join-Path $temp 'ui.log'
$utf8 = New-Object Text.UTF8Encoding $false
$script:failed = 0

function Check([string]$Name, [bool]$Ok, $Result) {
    if ($Ok) { Write-Output "OK  $Name"; return }
    $script:failed++
    Write-Output "FAIL $Name"
    if ($Result) { Write-Output ($Result | ConvertTo-Json -Compress) }
}

function Read-Log([string]$Path) {
    if (Test-Path -LiteralPath $Path) { Get-Content -LiteralPath $Path -Encoding UTF8 }
}

function Invoke-Maestro([string[]]$Arguments, [string]$OrcaMode = 'available', [string]$WorkingDirectory = $repo) {
    foreach ($log in @($orcaLog, $agentLog, $uiLog)) { [IO.File]::WriteAllText($log, '', $utf8) }
    [IO.File]::WriteAllText((Join-Path $temp 'orca mode.txt'), $OrcaMode, $utf8)
    $info = New-Object Diagnostics.ProcessStartInfo
    $info.FileName = $shell
    $info.WorkingDirectory = $WorkingDirectory
    # Los argumentos del fixture no contienen comillas dobles ni barras finales.
    $info.Arguments = '-STA -NoProfile -File ' + ((@($entry) + $Arguments | ForEach-Object { '"' + $_ + '"' }) -join ' ')
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.RedirectStandardInput = $true
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $info.StandardOutputEncoding = $utf8
    $info.StandardErrorEncoding = $utf8
    $vars = $info.EnvironmentVariables
    foreach ($key in @($vars.Keys)) {
        if ($key -like 'ORCA_*' -or $key -like 'MAESTRO_ORCA_*' -or $key -like 'MAESTRO_STUB_*') { $vars.Remove($key) }
    }
    $vars['MAESTRO_RUNTIME_PATH'] = $runtime
    $vars['MAESTRO_UI_LOG'] = $uiLog
    $vars['ORCA_PAIRING_CODE'] = 'dummy-pairing-code'
    $vars['MAESTRO_TEST_ORCA_SENTINEL'] = 'dummy-credential'
    $vars['USERPROFILE'] = $temp
    $vars['APPDATA'] = Join-Path $temp 'roaming app data'
    $vars['LOCALAPPDATA'] = Join-Path $temp 'local app data'
    $testPath = @($agentBin, (Split-Path -Parent $git), (Split-Path -Parent $shell), (Join-Path $env:SystemRoot 'System32'))
    if ($OrcaMode -eq 'missing') {
        $vars['ORCA_CLI_COMMAND'] = Join-Path $temp 'orca ausente.exe'
    }
    else {
        $vars['ORCA_CLI_COMMAND'] = $orca
        $testPath = @($orcaBin) + $testPath
    }
    $vars['PATH'] = $testPath -join ';'

    $proc = [Diagnostics.Process]::Start($info)
    try {
        $proc.StandardInput.Close()
        $out = $proc.StandardOutput.ReadToEndAsync()
        $err = $proc.StandardError.ReadToEndAsync()
        if (-not $proc.WaitForExit(30000)) { $proc.Kill(); throw "Maestro no termino: $($Arguments -join ' ')" }
        return @{ Code = $proc.ExitCode; Out = $out.Result + $err.Result; Orca = @(Read-Log $orcaLog); Agents = @(Read-Log $agentLog); Ui = @(Read-Log $uiLog) }
    }
    finally { $proc.Dispose() }
}

function Test-Idle($Result) {
    return -not ($Result.Agents.Count -or @(Get-ChildItem -LiteralPath $runtime -Directory).Count)
}

function Test-OrcaCalls($Result, [string[]]$Calls) {
    $expected = @($Calls | ForEach-Object { "orca`t$repo`t$_`t--environment`tlocal`t--json" })
    return ($Result.Orca.Count -eq $expected.Count -and ($Result.Orca -join "`n") -ceq ($expected -join "`n"))
}

try {
    New-Item -ItemType Directory -Path $repo, $runtime, $orcaBin, $agentBin | Out-Null
    $git = (Get-Command git.exe -CommandType Application -ErrorAction Stop).Source
    & $git -C $repo init -q -b orca-fixture
    if ($LASTEXITCODE -ne 0) { throw 'No se pudo crear el repo temporal.' }
    Add-Type -Path (Join-Path $PSScriptRoot 'fixtures\FakeOrca.cs') -OutputAssembly $orca -OutputType ConsoleApplication
    Copy-Item -LiteralPath $orca -Destination (Join-Path $agentBin 'codex.exe')
    Copy-Item -LiteralPath $orca -Destination (Join-Path $agentBin 'claude.exe')

    $showTree = "worktree`tshow`t--worktree`tpath:$repo"
    $activate = "worktree`tactivate`t--worktree`tid:fixture"
    $selectCalls = @('open', $showTree, $activate)
    $opened = Invoke-Maestro @('orchestrate')
    Check 'orchestrate abre y selecciona el checkout local sin agente' (
        $opened.Code -eq 0 -and (Test-OrcaCalls $opened $selectCalls) -and
        $opened.Out -notmatch 'TUI requiere' -and (Test-Idle $opened)
    ) $opened

    $child = Join-Path $repo 'carpeta del proyecto'
    New-Item -ItemType Directory -Path $child | Out-Null
    $registered = Invoke-Maestro @('orchestrate', '--repo', $child) 'unregistered' $temp
    $registerCalls = @('open', $showTree, "repo`tshow`t--repo`tpath:$repo", "repo`tadd`t--path`t$repo", $showTree, $activate)
    Check '--repo con espacios registra el checkout una vez y lo selecciona sin agente' (
        $registered.Code -eq 0 -and (Test-OrcaCalls $registered $registerCalls) -and (Test-Idle $registered)
    ) $registered

    $failedOpen = Invoke-Maestro @('orchestrate') 'failure'
    Check 'fallo de apertura explica respaldo explicito sin abrir TUI ni agente' (
        $failedOpen.Code -eq 1 -and (Test-OrcaCalls $failedOpen @('open')) -and
        $failedOpen.Out -match 'Orca' -and $failedOpen.Out -match '--native' -and
        $failedOpen.Out -notmatch 'TUI requiere' -and (Test-Idle $failedOpen)
    ) $failedOpen

    $failedActivate = Invoke-Maestro @('orchestrate') 'activate-failure'
    Check 'fallo de seleccion no reintenta ni inicia TUI o agente' (
        $failedActivate.Code -eq 1 -and (Test-OrcaCalls $failedActivate $selectCalls) -and
        $failedActivate.Out -match '--native' -and $failedActivate.Out -notmatch 'TUI requiere' -and
        (Test-Idle $failedActivate)
    ) $failedActivate

    $missing = Invoke-Maestro @('orchestrate') 'missing'
    Check 'Orca ausente explica respaldo explicito sin abrir TUI ni agente' (
        $missing.Code -eq 1 -and -not $missing.Orca.Count -and $missing.Out -match 'Orca' -and
        $missing.Out -match '--native' -and $missing.Out -notmatch 'TUI requiere' -and (Test-Idle $missing)
    ) $missing

    $native = Invoke-Maestro @('orchestrate', '--native')
    Check 'orchestrate --native llega a la TUI sin invocar Orca ni agente' ($native.Code -eq 0 -and $native.Out -match 'terminal interactiva' -and -not $native.Orca.Count -and (Test-Idle $native)) $native

    $help = Invoke-Maestro @('orchestrate', '--help')
    Check 'ayuda explica Orca y --native sin abrir procesos' ($help.Code -eq 0 -and $help.Out -match 'Orca' -and $help.Out -match '--native' -and -not $help.Orca.Count -and (Test-Idle $help)) $help

    $invalid = Invoke-Maestro @('orchestrate', '--driver', 'codex')
    Check 'opcion de agente en orchestrate devuelve error de uso sin procesos' ($invalid.Code -eq 2 -and $invalid.Out -match 'Uso: maestro orchestrate' -and -not $invalid.Orca.Count -and (Test-Idle $invalid)) $invalid

    $menu = Invoke-Maestro @('menu')
    Check 'menu sigue abriendo la TUI nativa' ($menu.Code -eq 0 -and $menu.Out -match 'terminal interactiva' -and -not $menu.Orca.Count -and (Test-Idle $menu)) $menu

    $id = 'b0800abc'
    $run = Join-Path $runtime "20261207-100000-fixture-$id"
    New-Item -ItemType Directory -Path $run | Out-Null
    [IO.File]::WriteAllText((Join-Path $run 'run.yaml'), "run_id: '$id'`nrepo: '$($repo.Replace("'", "''"))'`nstatus: 'completed'`n", $utf8)
    $response = Join-Path $run 'response.md'
    $review = Join-Path $run 'review-full.md'
    [IO.File]::WriteAllText($response, '# Respuesta fixture orca', $utf8)
    [IO.File]::WriteAllText($review, '# Revision fixture orca', $utf8)
    [IO.File]::WriteAllText((Join-Path $run 'changes.patch'), "+cambio fixture orca`n", $utf8)

    $view = Invoke-Maestro @('view', $id)
    Check 'view run preserva la respuesta' ($view.Code -eq 0 -and $view.Out.Contains('Respuesta fixture orca') -and ($view.Ui -join '') -eq "view`t$response") $view
    $viewReview = Invoke-Maestro @('view', $id, '--review')
    Check 'view run --review preserva la revision' ($viewReview.Code -eq 0 -and $viewReview.Out.Contains('Revision fixture orca') -and ($viewReview.Ui -join '') -eq "view`t$review") $viewReview
    $openRun = Invoke-Maestro @('open', $id, '--select', 'response')
    Check 'open preserva la seleccion en ruta con espacios' ($openRun.Code -eq 0 -and ($openRun.Ui -join '') -eq "select`t$response") $openRun
    $diff = Invoke-Maestro @('diff', $id)
    Check 'diff preserva el parche del run' ($diff.Code -eq 0 -and $diff.Out.Contains('+cambio fixture orca')) $diff

    $document = Join-Path $repo 'documento con espacios.md'
    [IO.File]::WriteAllText($document, '# Documento fixture orca', $utf8)
    $viewDocument = Invoke-Maestro @('view', $document)
    $preview = if ($viewDocument.Ui.Count -eq 1 -and $viewDocument.Ui[0] -match '^document\t(.+\.html)$') { $Matches[1] }
    Check 'view de archivo Markdown conserva la vista previa documental' ($viewDocument.Code -eq 0 -and $preview -and (Test-Path -LiteralPath $preview -PathType Leaf) -and [IO.File]::ReadAllText($preview).Contains('Documento fixture orca')) $viewDocument
    $legacy = Invoke-Maestro @('config', 'show')
    Check 'config show sigue detectando el repositorio con espacios' ($legacy.Code -eq 0 -and $legacy.Out.Contains($repo)) $legacy
    $unexpected = @($view, $viewReview, $openRun, $diff, $viewDocument, $legacy) | Where-Object { $_.Orca.Count -or $_.Agents.Count }
    Check 'los comandos existentes no invocan Orca ni agentes' (-not $unexpected) $unexpected
}
finally {
    $fullTemp = [IO.Path]::GetFullPath($temp)
    if ((Split-Path -Parent $fullTemp) -ne $tempParent -or (Split-Path -Leaf $fullTemp) -notmatch '^maestro orca test [0-9a-f]{32}$') {
        throw 'Cleanup fuera del fixture de Orca.'
    }
    if (Test-Path -LiteralPath $fullTemp) { Remove-Item -LiteralPath $fullTemp -Recurse -Force }
}

if ($script:failed) { Write-Output "FAILED $script:failed"; exit 1 }
Write-Output 'ALL OK'; exit 0
