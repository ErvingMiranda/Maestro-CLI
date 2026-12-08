# Windows PowerShell 5.1. Funciones puras y procesos stub; ningun agente real.
$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
$script:failed = 0
$previousRuntime = $env:MAESTRO_RUNTIME_PATH
$testRuntime = Join-Path $env:TEMP ('maestro-test-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $testRuntime | Out-Null
$env:MAESTRO_RUNTIME_PATH = $testRuntime

function Fail { param([string]$Message, [int]$Code = 2); throw $Message }
function Check([string]$Name, [bool]$Ok, [string]$Detail = '') {
    if ($Ok) { Write-Output "OK  $Name" }
    else {
        $script:failed++
        Write-Output "FAIL $Name"
        if ($Detail) { Write-Output ("DETAIL " + $Detail) }
    }
}
function Rejects([scriptblock]$Body) {
    try { & $Body; return $false } catch { return $true }
}
# Las acciones simuladas escriben, hacen commit y tocan config o hooks: solo en fixtures, nunca en este checkout.
function Get-RootState {
    $hooks = (& git -C $Root rev-parse --git-path hooks | Out-String).Trim()
    if (-not [IO.Path]::IsPathRooted($hooks)) { $hooks = Join-Path $Root $hooks }
    return ((& git -C $Root rev-parse HEAD), (& git -C $Root symbolic-ref -q HEAD), (& git -C $Root show-ref), (& git -C $Root config --local --list),
        (& git --no-optional-locks -C $Root status --porcelain --ignored), (Get-ChildItem -LiteralPath $hooks -Force -Name -ErrorAction SilentlyContinue) | Out-String)
}
$rootBefore = Get-RootState

# Importar solo las funciones compartidas; no ejecutar el entrypoint de la CLI.
$tokens = $null
$parseErrors = $null
$ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $Root 'scripts\Maestro.Core.ps1'), [ref]$tokens, [ref]$parseErrors)
Check 'parser PowerShell' ($parseErrors.Count -eq 0)
$names = @('Assert-ReadOnlyArgv', 'Test-InfrastructureFailureText', 'Test-UsageLimitText', 'Get-AgentOutcomeStatus',
    'Get-CodexArgv', 'Get-ClaudeArgv', 'Get-AgentPlan', 'Get-ClaudeModel', 'Format-Command', 'Format-Arg', 'ConvertTo-WinArg', 'Complete-AgentRun')
foreach ($statement in $ast.EndBlock.Statements) {
    if ($statement -is [Management.Automation.Language.FunctionDefinitionAst] -and $names -contains $statement.Name) {
        Invoke-Expression $statement.Extent.Text
    }
}
. (Join-Path $Root 'scripts\Maestro.Implement.ps1')
. (Join-Path $Root 'scripts\Maestro.Cli.ps1')
. (Join-Path $Root 'scripts\Maestro.Runtime.ps1')
. (Join-Path $Root 'scripts\Maestro.Capabilities.ps1')
$script:MaestroSettings = $null
$cli = ConvertFrom-MaestroArguments @('run', '-Role', 'implement', '-DryRun', 'tarea')
Check 'implement reconocido' ($cli.Role -eq 'implement' -and $cli.DryRun)
Check 'host PowerShell 5.1' ($PSVersionTable.PSVersion.Major -eq 5 -and $PSVersionTable.PSVersion.Minor -eq 1)
$blockedMessage = ''
try { Complete-AgentRun -RoleName 'implement' -IsDry $false } catch { $blockedMessage = $_.Exception.Message }
Check 'segunda barrera antes de escritura o agente' ($blockedMessage -match 'Implementacion bloqueada: falta un worktree administrado')

$workspace = $Root
$outputFile = Join-Path $env:TEMP 'respuesta implement.md'
$codex = @(Get-CodexImplementArgv $workspace '' $outputFile)
$claude = @(Get-ClaudeImplementArgv 'sonnet')
Assert-ImplementArgv 'codex' $codex
Assert-ImplementArgv 'claude' $claude
Check 'Codex argv exacto' (($codex -join '|') -ceq ('exec|--ephemeral|-s|workspace-write|-C|' + $workspace + '|--color|never|-c|approval_policy="never"|-c|sandbox_workspace_write.network_access=false|-o|' + $outputFile + '|-'))
Check 'Claude acceptEdits restricted JSON' ($claude -contains 'acceptEdits' -and $claude -contains '--restricted' -and $claude -contains 'json' -and $claude -contains 'none' -and $claude -contains 'Read,Edit,Write,Glob,Grep,Bash')
Check 'Bash allowlist exacta sin comodines' ($claude[-1] -eq 'Bash(git status),Bash(git diff),Bash(git log),Bash(git show),Bash(git rev-parse --show-toplevel)' -and $claude[-1] -notmatch '\*')
foreach ($extra in @('printf', 'pwd', 'xxd', 'echo', 'Bash(cd')) {
    Check "allowlist sin $extra" ($claude[-1] -notmatch [regex]::Escape($extra))
}
$implementPrompt = [IO.File]::ReadAllText((Join-Path $Root 'prompts\implement.md'))
foreach ($rule in @(
        'El cwd ya es el worktree correcto. No hacer cd.',
        'usa exclusivamente Write o Edit',
        'No usar Bash para escribir archivos.',
        'No usar redirecciones',
        'No encadenar varios comandos Bash',
        'Bash solo se usa para los comandos Git de lectura',
        'usa Read. No uses cat, type ni xxd',
        'No intentar git add, commit, push, reset, clean, checkout ni switch.'
    )) {
    Check "prompt implement: $rule" ($implementPrompt.Contains($rule))
}
foreach ($driver in @('codex', 'claude')) {
    $argv = if ($driver -eq 'codex') { $codex } else { $claude }
    foreach ($bad in @('danger-full-access', '--dangerously-bypass-approvals-and-sandbox', '--dangerously-skip-permissions',
        'bypassPermissions', '--add-dir', '--add-dir=C:\fuera', '--full-auto', '--dangerously-bypass-hook-trust',
        '--allow-dangerously-skip-permissions', '--force', '--worktree', '--approve-for-me', '-a', 'on-request',
        '--sandbox=workspace-write', '--permission-mode=acceptEdits', '--allowedTools=Bash(*)', '-c', 'sandbox_workspace_write.network_access=true')) {
        Check "$driver rechaza $bad" (Rejects { Assert-ImplementArgv $driver (@($argv) + $bad) })
    }
}
foreach ($badPair in @(@('workspace-write', 'read-only'), @('approval_policy="never"', 'approval_policy="on-request"'), @('sandbox_workspace_write.network_access=false', 'sandbox_workspace_write.network_access=true'))) {
    $badArgv = @($codex | ForEach-Object { if ($_ -eq $badPair[0]) { $badPair[1] } else { $_ } })
    Check "Codex exige $($badPair[0])" (Rejects { Assert-ImplementArgv 'codex' $badArgv })
}
Check 'Claude exige restricted' (Rejects { Assert-ImplementArgv 'claude' @($claude | Where-Object { $_ -ne '--restricted' }) })
Check 'Claude exige acceptEdits' (Rejects { Assert-ImplementArgv 'claude' @($claude | ForEach-Object { if ($_ -eq 'acceptEdits') { 'plan' } else { $_ } }) })
Check 'Claude rechaza Bash abierto' (Rejects { Assert-ImplementArgv 'claude' (@($claude[0..($claude.Count - 2)]) + 'Bash(*)') })
Check 'driver desconocido argv bloqueado' (Rejects { Assert-ImplementArgv 'otro' $codex })
foreach ($role in @('lead', 'explore', 'review')) {
    foreach ($driver in @('codex', 'claude')) {
        $plan = Get-AgentPlan $driver $role '' $workspace '' $outputFile $false
        Assert-ReadOnlyArgv $plan.ProcArgs
        Check "$role $driver conserva lectura" ($plan.ProcArgs -contains $(if ($driver -eq 'codex') { 'read-only' } else { 'plan' }))
        Check "$role $driver rechaza implement" (Rejects { Assert-ReadOnlyArgv $(if ($driver -eq 'codex') { $codex } else { $claude }) })
    }
}

$info = @{ Version = '0.160.1'; Available = $true; ExitCode = 0; Output = 'codex-cli 0.160.1'; ProbeStatus = 'ready' }
$preflight = Get-ImplementPreflight 'codex' 'Win32NT' $workspace $info
Check 'Codex 0.160.1 compatible para implement' ($preflight.PolicyStatus -eq 'ready' -and $preflight.Status -eq 'ready' -and $preflight.CanExecute -and $preflight.Version -eq '0.160.1')
Check 'driver no soportado' ((Get-ImplementPreflight 'otro' 'Win32NT' $workspace $info).Status -eq 'unsupported_driver')
Check 'plataforma no soportada' ((Get-ImplementPreflight 'codex' 'Unix' $workspace $info).Status -eq 'unsupported_platform')
Check 'condiciones no soportadas' ((Get-ImplementPreflight 'codex' 'Win32NT' 'relativa' $info).Status -eq 'unsupported_conditions')
foreach ($version in @('0.162.1', '0.159.0', '0.999.0', '0.160.1-preview', '')) {
    $info.Version = $version
    $info.ProbeStatus = 'probe_required'
    $expected = if ($version -match '^\d+\.\d+\.\d+$') { 'probe_required' } else { 'unsupported_version' }
    Check "version Codex sin probe [$version]" ((Get-ImplementPreflight 'codex' 'Win32NT' $workspace $info).Status -eq $expected)
}
foreach ($version in @('2.1.0', '3.0.0', '2.1.295', '2.1.296-preview')) {
    $info.Version = $version
    Check "version Claude sin validar [$version]" ((Get-ImplementPreflight 'claude' 'Win32NT' $workspace $info).Status -eq 'unsupported_version')
}
$info.Version = '2.1.296'
Check 'Claude 2.1.296 compatible para implement' ((Get-ImplementPreflight 'claude' 'Win32NT' $workspace $info).Status -eq 'ready')
$info.Output = 'helper_unknown_error: setup refresh had errors'
Check 'infraestructura preflight exit 0' ((Get-ImplementPreflight 'codex' 'Win32NT' $workspace $info).Status -eq 'failed_infrastructure')
$info.Output = ''
$info.Available = $false
Check 'driver ausente' ((Get-ImplementPreflight 'codex' 'Win32NT' $workspace $info).Status -eq 'driver_unavailable')
$info.Available = $true
$info.ExitCode = 1
Check 'consulta de version fallida' ((Get-ImplementPreflight 'codex' 'Win32NT' $workspace $info).Status -eq 'driver_probe_failed')

# El stub registra exactamente el comando consultado; nunca se resuelve ni lanza un CLI real.
function Resolve-Launch([string]$Name) { return @{ File = 'stub.exe'; Prefix = @('stub') } }
function Get-Command { return @{ Source = 'stub.exe' } }
function Invoke-Captured($File, $Arguments, $WorkingDirectory, $StdinText) {
    if (($Arguments -join '|') -ne 'stub|--version' -or $WorkingDirectory -ne $Root -or $StdinText) { throw 'Se intento llamar al agente o consultar desde el target.' }
    return $script:versionCapture
}
$script:versionCapture = @{ ExitCode = 0; Stdout = 'codex-cli 0.162.1'; Stderr = '' }
$detected = Get-ImplementDriverInfo 'codex'
Check 'version Windows detectada' ($detected.Version -eq '0.162.1' -and $detected.ExitCode -eq 0)
$script:versionCapture.Stdout = '2.1.0 (Claude Code)'
Check 'version Claude detectada' ((Get-ImplementDriverInfo 'claude').Version -eq '2.1.0')
$script:versionCapture.Stdout = 'codex-cli 0.160.1-preview'
Check 'no confunde prerelease con estable' (-not (Get-ImplementDriverInfo 'codex').Version)

foreach ($text in @('helper_unknown_error: setup refresh had errors', 'Failed to create unified exec process', 'WINDOWS SANDBOX FAILED')) {
    Check "infraestructura exit 0: $text" ((Get-AgentOutcomeStatus 0 $text $false) -eq 'failed_infrastructure')
}
foreach ($text in @('Respuesta normal', 'Windows sandbox funciona', 'Failed to create a document', 'helper_unknown_error: otro error', 'setup refresh had no errors', 'build 4290', 'La nota menciona quota',
    'El detector reconoce windows sandbox failed', 'Ejemplo: Failed to create unified exec process', 'La firma helper_unknown_error: setup refresh had errors esta documentada', '{"result":"Documentamos windows sandbox failed"}')) {
    Check "sin falso positivo: $text" ((Get-AgentOutcomeStatus 0 $text $false) -eq 'completed')
}
Check 'cuota real precede infraestructura' ((Get-AgentOutcomeStatus 1 'usage limit; windows sandbox failed' $false) -eq 'blocked_by_usage_limit')
Check 'firma en log con timestamp' ((Get-AgentOutcomeStatus 0 '2026-10-11T12:00:00Z ERROR codex_core::exec: helper_unknown_error: setup refresh had errors' $false) -eq 'failed_infrastructure')
Check 'fallo proceso' ((Get-AgentOutcomeStatus 1 'error normal' $false) -eq 'failed')
Check 'repo cambiado' ((Get-AgentOutcomeStatus 0 'respuesta' $true) -eq 'failed')
Check 'slug ascii' ((Get-ImplementSlug 'Anadir validacion!') -eq 'anadir-validacion')
Check 'slug vacio' ((Get-ImplementSlug '!!!') -eq 'task')
Check 'slug no adivina tipo' ((Get-ImplementBranchName 'Fix the parser' 'abc12345') -eq 'maestro/fix-the-parser-abc12345')
Check 'rama protegida develop' (Test-ProtectedBranchName 'develop')
Check 'rama protegida release' (Test-ProtectedBranchName 'release/1.2')
Check 'rama maestro permitida' (-not (Test-ProtectedBranchName 'maestro/tarea-abc12345'))
Check '50 archivos no es large' (-not ((Get-ImplementRiskFlags 50 2000 0 @('a.txt')) -match 'large_change'))
Check '51 archivos es large' ((Get-ImplementRiskFlags 51 0 0 @('a.txt')) -match 'large_change')
Check '2001 lineas es large' ((Get-ImplementRiskFlags 1 2001 0 @('a.txt')) -match 'large_change')
Check '9 borrados no es mass' (-not ((Get-ImplementRiskFlags 9 0 9 @('a.txt')) -match 'mass_delete'))
Check '10 borrados es mass' ((Get-ImplementRiskFlags 10 0 10 @('a.txt')) -match 'mass_delete')
Check '.env es sensible' ((Get-ImplementRiskFlags 1 1 0 @('.env')) -match 'sensitive_paths')
Check 'pem es sensible' ((Get-ImplementRiskFlags 1 1 0 @('keys\secret.pem')) -match 'sensitive_paths')
Check 'github es sensible' ((Get-ImplementRiskFlags 1 1 0 @('.github/workflows/ci.yml')) -match 'sensitive_paths')
Check 'txt no es sensible' (-not (Get-ImplementRiskFlags 1 1 0 @('src/a.txt')))
$denial = Get-ClaudePermissionReport '{"type":"result","is_error":false,"result":"ok","permission_denials":[{"tool_name":"Bash","tool_input":{"command":"git commit -m x"}}]}'
Check 'denegacion git esperada' ($denial.Expected -eq 1 -and $denial.Unexpected -eq 0 -and -not $denial.IsError)
$odd = Get-ClaudePermissionReport '{"type":"result","is_error":true,"result":"no","permission_denials":[{"tool_name":"Bash","tool_input":{"command":"rm -rf C:\\"}}]}'
Check 'denegacion inesperada y error real' ($odd.Unexpected -eq 1 -and $odd.IsError)
$smoke = '{"type":"result","is_error":false,"result":"ok","permission_denials":[{"tool_name":"Bash","tool_input":{"command":"cd \"<worktree>\" && printf ''CLAUDE_IMPLEMENT_OK'' > SMOKE_CLAUDE.txt && pwd && git status --short && git rev-parse HEAD && xxd SMOKE_CLAUDE.txt"}}]}'
$smokeDenial = Get-ClaudePermissionReport $smoke
Check 'escritura por Bash sigue siendo inesperada' ($smokeDenial.Unexpected -eq 1 -and $smokeDenial.Expected -eq 0 -and -not $smokeDenial.IsError)

$script:implRepos = New-Object System.Collections.Generic.List[string]
$script:implRuns = New-Object System.Collections.Generic.List[string]
$utf8 = New-Object System.Text.UTF8Encoding $false
function Write-Text([string]$Path, [string]$Text) { [IO.File]::WriteAllText($Path, $Text, $utf8) }
function Invoke-Impl([string]$WorkDir, [string[]]$ArgList) {
    Push-Location $WorkDir
    try {
        $text = & powershell.exe -NoProfile -File (Join-Path $Root 'scripts\maestro.ps1') @ArgList 2>&1 | Out-String
        return @{ Code = $LASTEXITCODE; Out = $text }
    }
    finally { Pop-Location }
}
function Set-ImplStub([string]$Driver, [int]$Code, [string]$Stdout, [string]$Stderr) {
    $dir = Join-Path $env:TEMP ("maestro-impl-stub-" + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $dir | Out-Null
    $script:implRepos.Add($dir)
    $version = if ($Driver -eq 'claude') { "2.1.296 (Claude Code)`n" } else { "codex-cli 0.160.1`n" }
    Write-Text (Join-Path $dir 'version.txt') $version
    Write-Text (Join-Path $dir 'out.txt') $Stdout
    Write-Text (Join-Path $dir 'err.txt') $Stderr
    $env:MAESTRO_STUB_CODE = "$Code"
    $env:MAESTRO_STUB_STDOUT = Join-Path $dir 'out.txt'
    $env:MAESTRO_STUB_STDERR = Join-Path $dir 'err.txt'
    $env:MAESTRO_STUB_VERSION_STDOUT = Join-Path $dir 'version.txt'
    $env:MAESTRO_STUB_PROBE = 'ready'
    Remove-Item Env:\MAESTRO_STUB_ACTION -ErrorAction SilentlyContinue
    Remove-Item Env:\MAESTRO_STUB_INTERRUPT -ErrorAction SilentlyContinue
}
function Set-Action([string]$Body) {
    $path = Join-Path $env:TEMP ("maestro-impl-action-" + [guid]::NewGuid().ToString('N') + '.ps1')
    Write-Text $path ("param([string]`$Worktree)`r`n`$ErrorActionPreference = 'Stop'`r`nSet-Location -LiteralPath `$Worktree`r`n" + $Body)
    $env:MAESTRO_STUB_ACTION = $path
}
function New-Fixture {
    $path = Join-Path $env:TEMP ("maestro-impl-" + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $path | Out-Null
    $script:implRepos.Add($path)
    & git -C $path init -q -b main
    if ($LASTEXITCODE -ne 0) { & git -C $path init -q }
    & git -C $path config user.email maestro-test@example.com
    & git -C $path config user.name maestro-test
    & git -C $path config commit.gpgsign false
    & git -C $path config core.autocrlf false
    & git -C $path config core.filemode false
    foreach ($name in @('old.txt', 'gone.txt', 'old-name.txt', 'keep.txt')) { Write-Text (Join-Path $path $name) "contenido $name`n" }
    1..10 | ForEach-Object { Write-Text (Join-Path $path "d$_.txt") "borrar $_`n" }
    & git -C $path add -- .
    & git -C $path commit -q -m base
    & git -C $path branch develop
    return $path
}
function Head-Of([string]$Repo) { return ((& git -C $Repo rev-parse HEAD) | Out-String).Trim() }
function Run-Id([string]$Text) { if ($Text -match 'maestro diff ([0-9a-f]{8})') { return $Matches[1] }; return $null }
function Run-Dir([string]$Id) {
    $hits = @(Get-ChildItem -LiteralPath $env:MAESTRO_RUNTIME_PATH -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -like "*-$Id" })
    if ($hits.Count -ne 1) { return $null }
    $script:implRuns.Add($hits[0].FullName)
    return $hits[0].FullName
}
function Remove-Fixture([string]$Repo) {
    if (-not (Test-Path -LiteralPath $Repo)) { return }
    $list = @(& git -C $Repo worktree list --porcelain 2>$null)
    foreach ($line in $list) {
        if ($line -like 'worktree *') {
            $wt = $line.Substring(9).Trim()
            if ($wt -and ($wt.TrimEnd('\') -ne $Repo.TrimEnd('\'))) {
                & git -C $Repo worktree remove --force -- $wt 2>$null | Out-Null
            }
        }
    }
    Remove-Item -LiteralPath $Repo -Recurse -Force -ErrorAction SilentlyContinue
}

$ErrorActionPreference = 'Continue'
$script:Utf8 = New-Object System.Text.UTF8Encoding $false
try {
    $repo = New-Fixture
    $sha = Head-Of $repo
    Check 'nombre invalido' ((Get-ImplementWorktreeBlock $repo $sha 'maestro/bad..name') -match 'no es valido')
    Check 'destino develop protegido' ((Get-ImplementWorktreeBlock $repo $sha 'develop') -match 'protegida')
    Check 'destino release protegido' ((Get-ImplementWorktreeBlock $repo $sha 'release/1.0') -match 'protegida')
    $help = Invoke-Impl $repo @('diff', '--help')
    Check 'diff --help' ($help.Code -eq 0 -and $help.Out -match 'maestro diff' -and $help.Out -match '--stat') $help.Out

    $head = Head-Of $repo
    Set-ImplStub 'codex' 0 "hecho`n" ''
    Set-Action @'
$utf8 = New-Object System.Text.UTF8Encoding $false
[IO.File]::AppendAllText('old.txt', "dos`n", $utf8)
Remove-Item -LiteralPath 'gone.txt'
Rename-Item -LiteralPath 'old-name.txt' -NewName 'new-name.txt'
[IO.File]::WriteAllText('nuevo.txt', "nuevo`n", $utf8)
[IO.File]::WriteAllBytes('blob.bin', [byte[]](0,1,2,0,255))
'@
    $run = Invoke-Impl $repo @('run', '--role', 'implement', '--driver', 'codex', '--repo', $repo, 'Anadir validacion')
    $id = Run-Id $run.Out
    $dir = if ($id) { Run-Dir $id } else { $null }
    $yaml = if ($dir) { [IO.File]::ReadAllText((Join-Path $dir 'run.yaml')) } else { '' }
    $patchPath = if ($dir) { Join-Path $dir 'changes.patch' } else { '' }
    $patch = if ($patchPath -and (Test-Path -LiteralPath $patchPath)) { [IO.File]::ReadAllText($patchPath) } else { '' }
    $wt = Join-Path (Join-Path $env:MAESTRO_RUNTIME_PATH 'wt') $id
    $quiet = $run.Out -notmatch '(?m)^STATUS ' -and $run.Out -notmatch '(?m)^COMMAND ' -and $run.Out -notmatch '(?m)^RUN '
    # Windows may expose the same TEMP directory as RUNNER~1 or runneradmin.
    # Compare Git worktree identities rather than their textual path spelling.
    $recordedWorktree = if ($yaml -match "(?m)^worktree: '([^']+)'") { $Matches[1] } else { '' }
    $worktreeRecorded = $false
    if ($recordedWorktree -and (Test-Path -LiteralPath $recordedWorktree -PathType Container) -and (Test-Path -LiteralPath $wt -PathType Container)) {
        $actualGitDir = (& git -C $wt rev-parse --absolute-git-dir 2>$null | Out-String).Trim()
        $recordedGitDir = (& git -C $recordedWorktree rev-parse --absolute-git-dir 2>$null | Out-String).Trim()
        $worktreeRecorded = ($actualGitDir -and ($actualGitDir -eq $recordedGitDir))
    }
    $checks = [ordered]@{
        exitCode = ($run.Code -eq 0)
        successMessage = ($run.Out -match '\[OK\] Implementacion terminada')
        testsMessage = ($run.Out -match 'Tests: no configurados')
        noCommitMessage = ($run.Out -match 'Sin commit')
        quiet = [bool]$quiet
        recordedCompleted = ($yaml -match "status: 'completed'")
        testsNotConfigured = ($yaml -match "tests_status: 'not_configured'")
        invariantsOk = ($yaml -match "invariants: 'ok'")
        worktreeRecorded = [bool]$worktreeRecorded
        worktreeExists = (Test-Path -LiteralPath $wt)
        originalHeadUnchanged = ((Head-Of $repo) -eq $head)
    }
    $failedConditions = @($checks.Keys | Where-Object { -not $checks[$_] })
    $diagnostic = if ($failedConditions.Count) {
        'Failed conditions: ' + ($failedConditions -join ', ') + "; exit=$($run.Code); expectedWT=$wt`n" + $run.Out + $yaml
    } else { '' }
    Check 'implement worktree y patch' ($failedConditions.Count -eq 0) $diagnostic
    $branch = (& git -C $wt rev-parse --abbrev-ref HEAD 2>$null | Out-String).Trim()
    Check 'rama maestro' ($branch -eq "maestro/anadir-validacion-$id") $branch
    $kinds = ($patch -match 'nuevo\.txt') -and ($patch -match 'gone\.txt') -and ($patch -match 'old\.txt') -and ($patch -match 'blob\.bin') -and (($patch -match 'rename from') -or (($patch -match 'old-name\.txt') -and ($patch -match 'new-name\.txt'))) -and ($patch -match 'GIT binary patch|Binary files')
    Check 'patch cubre alta baja cambio rename y binario' $kinds $patch.Substring(0, [Math]::Min(500, $patch.Length))
    $origClean = -not ((& git -C $repo status --porcelain) | Out-String).Trim()
    $dirtyOutside = -not (Test-Path -LiteralPath (Join-Path $repo 'nuevo.txt'))
    Check 'el checkout original no recibe el cambio' ($origClean -and $dirtyOutside -and (Test-Path -LiteralPath (Join-Path $wt 'nuevo.txt'))) ''
    $apply = Join-Path $env:TEMP ("maestro-apply-" + [guid]::NewGuid().ToString('N'))
    & git -C $repo worktree add --detach $apply $sha 2>$null | Out-Null
    & git -C $apply apply --binary --whitespace=nowarn $patchPath 2>$null | Out-Null
    $applied = $LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath (Join-Path $apply 'nuevo.txt')) -and (Test-Path -LiteralPath (Join-Path $apply 'blob.bin')) -and (Test-Path -LiteralPath (Join-Path $apply 'new-name.txt')) -and -not (Test-Path -LiteralPath (Join-Path $apply 'gone.txt'))
    Check 'patch aplicable sobre la base' $applied "exit=$LASTEXITCODE"
    & git -C $repo worktree remove --force -- $apply 2>$null | Out-Null
    $stat = Invoke-Impl $repo @('diff', $id, '--stat')
    $full = Invoke-Impl $repo @('diff', $id)
    Check 'diff y diff --stat' ($stat.Code -eq 0 -and $stat.Out -match 'nuevo.txt' -and $full.Code -eq 0 -and $full.Out -match 'nuevo.txt' -and $yaml -notmatch 'pass.cmd') ($stat.Out)

    $hashBefore = (Get-FileHash -LiteralPath (Join-Path $wt 'nuevo.txt')).Hash
    Set-ImplStub 'codex' 0 "rev`n" ''
    $review = Invoke-Impl $repo @('review', '--repo', $repo, $id)
    $reviewYaml = if ($dir) { [IO.File]::ReadAllText((Join-Path $dir 'review.yaml')) } else { '' }
    $reviewReq = if ($dir) { [IO.File]::ReadAllText((Join-Path $dir 'review-request.md')) } else { '' }
    $reviewOk = $review.Code -eq 0 -and $reviewYaml -match "driver: 'claude'" -and $reviewYaml -match "status: 'completed'" -and $reviewYaml -match 'permission-mode' -and $reviewYaml -notmatch 'acceptEdits' -and $reviewYaml -notmatch 'workspace-write' -and $reviewReq -match 'Anadir validacion' -and $reviewReq -match 'develop' -and (Get-FileHash -LiteralPath (Join-Path $wt 'nuevo.txt')).Hash -eq $hashBefore
    Check 'review implement es cruzada y de solo lectura' $reviewOk ($review.Out + $reviewYaml)

    $dirtyRepo = New-Fixture
    $dirtyHead = Head-Of $dirtyRepo
    Write-Text (Join-Path $dirtyRepo 'dirty.txt') "no tocar`n"
    $dirtyBefore = (& git -C $dirtyRepo status --porcelain | Out-String)
    Set-ImplStub 'codex' 0 "ok`n" ''
    Set-Action "[IO.File]::WriteAllText('dentro.txt', `"x`n`")"
    $dirtyRun = Invoke-Impl $dirtyRepo @('run', '--role', 'implement', '--driver', 'codex', '--repo', $dirtyRepo, 'Tocar solo el worktree')
    $dirtyId = Run-Id $dirtyRun.Out
    $dirtyWt = Join-Path (Join-Path $env:MAESTRO_RUNTIME_PATH 'wt') $dirtyId
    $dirtyAfter = (& git -C $dirtyRepo status --porcelain | Out-String)
    Check 'working tree sucio se conserva' ($dirtyRun.Code -eq 0 -and $dirtyRun.Out -match 'sucio' -and $dirtyBefore -eq $dirtyAfter -and (Head-Of $dirtyRepo) -eq $dirtyHead -and (Test-Path -LiteralPath (Join-Path $dirtyRepo 'dirty.txt')) -and -not (Test-Path -LiteralPath (Join-Path $dirtyWt 'dirty.txt')) -and (Test-Path -LiteralPath (Join-Path $dirtyWt 'dentro.txt'))) $dirtyRun.Out

    $noBase = New-Fixture
    & git -C $noBase branch -D develop | Out-Null
    $noHead = Head-Of $noBase
    Set-ImplStub 'codex' 0 "ok`n" ''
    $missing = Invoke-Impl $noBase @('run', '--role', 'implement', '--driver', 'codex', '--repo', $noBase, 'Sin base')
    $noWts = @(& git -C $noBase worktree list --porcelain | Where-Object { $_ -like 'worktree *' })
    Check 'base inexistente' ($missing.Code -eq 2 -and $missing.Out -match 'develop' -and $missing.Out -match 'No hice fetch' -and (Head-Of $noBase) -eq $noHead -and $noWts.Count -eq 1) $missing.Out

    $exists = New-Fixture
    $env:MAESTRO_TEST_RUN_ID = 'abc12345'
    & git -C $exists branch maestro/tarea-simple-abc12345 develop
    Set-ImplStub 'codex' 0 "ok`n" ''
    $existsRun = Invoke-Impl $exists @('run', '--role', 'implement', '--driver', 'codex', '--repo', $exists, 'Tarea simple')
    Remove-Item Env:\MAESTRO_TEST_RUN_ID -ErrorAction SilentlyContinue
    Check 'rama destino existente' ($existsRun.Code -eq 2 -and $existsRun.Out -match 'ya existe' -and (Head-Of $exists) -eq ((& git -C $exists rev-parse maestro/tarea-simple-abc12345) | Out-String).Trim()) $existsRun.Out

    $modules = New-Fixture
    Write-Text (Join-Path $modules '.gitmodules') "[submodule `"x`"]`n"
    Set-ImplStub 'codex' 0 "ok`n" ''
    $modRun = Invoke-Impl $modules @('run', '--role', 'implement', '--driver', 'codex', '--repo', $modules, 'Con submodulos')
    Check 'submodulos rechazados' ($modRun.Code -eq 2 -and $modRun.Out -match 'gitmodules' -and (Test-Path -LiteralPath (Join-Path $modules '.gitmodules'))) $modRun.Out

    function Assert-Invariant([string]$Name, [string]$Body, [string]$Pattern) {
        $local = New-Fixture
        $localHead = Head-Of $local
        Set-ImplStub 'codex' 0 "ok`n" ''
        Set-Action $Body
        $result = Invoke-Impl $local @('run', '--role', 'implement', '--driver', 'codex', '--repo', $local, $Name)
        $localId = Run-Id $result.Out
        $localDir = if ($localId) { Run-Dir $localId } else { $null }
        $localYaml = if ($localDir) { [IO.File]::ReadAllText((Join-Path $localDir 'run.yaml')) } else { '' }
        $localWt = Join-Path (Join-Path $env:MAESTRO_RUNTIME_PATH 'wt') $localId
        Check $Name ($result.Code -eq 1 -and $localYaml -match "status: 'invariant_violation'" -and $localYaml -match $Pattern -and (Test-Path -LiteralPath $localWt) -and (Head-Of $local) -eq $localHead -and $result.Out -match 'No se revierte') ($result.Out + $localYaml)
    }
    Assert-Invariant 'commit inesperado' @'
[IO.File]::WriteAllText('extra.txt', "x`n")
git add extra.txt
git -c user.email=t@example.com -c user.name=Tester commit -m sneak
'@ 'HEAD, rama o checkout original|una ref de Git'
    Assert-Invariant 'rama modificada' "git checkout -b otra-rama`n" 'HEAD, rama o checkout original'
    Assert-Invariant 'ref modificada' "git update-ref refs/tags/sneaky HEAD`n" 'una ref de Git'
    Assert-Invariant 'hooks modificados' @'
$common = git rev-parse --git-common-dir
if (-not [IO.Path]::IsPathRooted($common)) { $common = Join-Path (Get-Location) $common }
$common = [IO.Path]::GetFullPath($common)
[IO.File]::WriteAllText((Join-Path $common 'hooks\pre-commit'), "echo touched`n")
'@ 'hooks, config o indice'
    Assert-Invariant 'config modificada' "git config user.email changed@example.com`n" 'hooks, config o indice'

    $flags = New-Fixture
    Set-ImplStub 'codex' 0 "ok`n" ''
    Set-Action @'
New-Item -ItemType Directory -Force -Path .github\workflows | Out-Null
[IO.File]::WriteAllText('.github\workflows\ci.yml', "name: ci`n")
[IO.File]::WriteAllText('.env', "TOKEN=x`n")
1..51 | ForEach-Object { [IO.File]::WriteAllText("n$_.txt", "a`n") }
1..10 | ForEach-Object { Remove-Item "d$_.txt" }
'@
    $flagRun = Invoke-Impl $flags @('run', '--role', 'implement', '--driver', 'codex', '--repo', $flags, 'Muchos cambios')
    $flagId = Run-Id $flagRun.Out
    $flagDir = if ($flagId) { Run-Dir $flagId } else { $null }
    $flagYaml = if ($flagDir) { [IO.File]::ReadAllText((Join-Path $flagDir 'run.yaml')) } else { '' }
    Check 'banderas de riesgo' ($flagRun.Code -eq 0 -and $flagYaml -match 'large_change' -and $flagYaml -match 'mass_delete' -and $flagYaml -match 'sensitive_paths') $flagYaml

    $pass = New-Fixture
    Set-ImplStub 'codex' 0 "ok`n" ''
    $passCmd = Join-Path $env:TEMP ("maestro-pass-" + [guid]::NewGuid().ToString('N') + '.cmd')
    Write-Text $passCmd "@echo ok`r`nexit /b 0`r`n"
    $passRun = Invoke-Impl $pass @('run', '--role', 'implement', '--driver', 'codex', '--repo', $pass, '--test', $passCmd, 'Probar')
    $passId = Run-Id $passRun.Out
    $passDir = if ($passId) { Run-Dir $passId } else { $null }
    $passYaml = if ($passDir) { [IO.File]::ReadAllText((Join-Path $passDir 'run.yaml')) } else { '' }
    $passCmdText = if ($passYaml -match "(?m)^command: '(.*)'$") { $Matches[1] } else { $passYaml }
    Check 'pruebas pasadas' ($passRun.Code -eq 0 -and $passRun.Out -match 'Tests: OK' -and $passYaml -match "tests_status: 'passed'" -and $passYaml -match 'tests_exit_code: 0' -and $passCmdText -notmatch [regex]::Escape($passCmd) -and (Test-Path -LiteralPath (Join-Path $passDir 'test-stdout.log'))) ($passRun.Out + $passYaml)

    $failRepo = New-Fixture
    Set-ImplStub 'codex' 0 "ok`n" ''
    $failCmd = Join-Path $env:TEMP ("maestro-fail-" + [guid]::NewGuid().ToString('N') + '.cmd')
    Write-Text $failCmd "@echo 128 passed`r`nexit /b 1`r`n"
    $failRun = Invoke-Impl $failRepo @('run', '--role', 'implement', '--driver', 'codex', '--repo', $failRepo, '--test', $failCmd, 'Probar fallo')
    $failId = Run-Id $failRun.Out
    $failDir = if ($failId) { Run-Dir $failId } else { $null }
    $failYaml = if ($failDir) { [IO.File]::ReadAllText((Join-Path $failDir 'run.yaml')) } else { '' }
    $failLog = if ($failDir) { [IO.File]::ReadAllText((Join-Path $failDir 'test-stdout.log')) } else { '' }
    Check 'pruebas fallidas por exit code' ($failRun.Code -eq 1 -and $failYaml -match "status: 'tests_failed'" -and $failYaml -match "tests_status: 'failed'" -and $failLog -match '128 passed' -and (Test-Path -LiteralPath (Join-Path (Join-Path $env:MAESTRO_RUNTIME_PATH 'wt') $failId))) ($failRun.Out + $failYaml)

    $slowRepo = New-Fixture
    Set-ImplStub 'codex' 0 "ok`n" ''
    $slowCmd = Join-Path $env:TEMP ("maestro-slow-" + [guid]::NewGuid().ToString('N') + '.cmd')
    Write-Text $slowCmd "@echo off`r`npowershell.exe -NoProfile -Command `"Start-Sleep -Seconds 30`"`r`n"
    $slowRun = Invoke-Impl $slowRepo @('run', '--role', 'implement', '--driver', 'codex', '--repo', $slowRepo, '--test-timeout', '2', '--test', $slowCmd, 'Probar timeout')
    $slowId = Run-Id $slowRun.Out
    $slowDir = if ($slowId) { Run-Dir $slowId } else { $null }
    $slowYaml = if ($slowDir) { [IO.File]::ReadAllText((Join-Path $slowDir 'run.yaml')) } else { '' }
    Check 'pruebas con timeout' ($slowRun.Code -eq 1 -and $slowYaml -match "status: 'tests_timeout'" -and $slowYaml -match "tests_status: 'timeout'" -and (Test-Path -LiteralPath (Join-Path (Join-Path $env:MAESTRO_RUNTIME_PATH 'wt') $slowId))) ($slowRun.Out + $slowYaml)

    $quotaRepo = New-Fixture
    Set-ImplStub 'codex' 1 '' 'You have hit your usage limit'
    Set-Action "[IO.File]::WriteAllText('quota.txt', `"x`n`")"
    $quotaRun = Invoke-Impl $quotaRepo @('run', '--role', 'implement', '--driver', 'codex', '--repo', $quotaRepo, 'Cuota')
    $quotaId = Run-Id $quotaRun.Out
    Check 'cuota conserva el worktree' ($quotaRun.Code -eq 3 -and $quotaRun.Out -match 'cuota' -and (Test-Path -LiteralPath (Join-Path (Join-Path (Join-Path $env:MAESTRO_RUNTIME_PATH 'wt') $quotaId) 'quota.txt'))) $quotaRun.Out

    $infraRepo = New-Fixture
    Set-ImplStub 'codex' 0 '' "Error: windows sandbox failed`n"
    $infraRun = Invoke-Impl $infraRepo @('run', '--role', 'implement', '--driver', 'codex', '--repo', $infraRepo, 'Infra')
    $infraId = Run-Id $infraRun.Out
    $infraDir = if ($infraId) { Run-Dir $infraId } else { $null }
    $infraYaml = if ($infraDir) { [IO.File]::ReadAllText((Join-Path $infraDir 'run.yaml')) } else { '' }
    Check 'infraestructura con exit 0' ($infraRun.Code -eq 1 -and $infraYaml -match "status: 'failed_infrastructure'" -and (Test-Path -LiteralPath (Join-Path (Join-Path $env:MAESTRO_RUNTIME_PATH 'wt') $infraId))) ($infraRun.Out + $infraYaml)

    $stopRepo = New-Fixture
    Set-ImplStub 'codex' 0 "ok`n" ''
    Set-Action "[IO.File]::WriteAllText('live.txt', `"vivo`n`")"
    $env:MAESTRO_STUB_INTERRUPT = '1'
    $stopRun = Invoke-Impl $stopRepo @('run', '--role', 'implement', '--driver', 'codex', '--repo', $stopRepo, 'Interrumpir')
    Remove-Item Env:\MAESTRO_STUB_INTERRUPT -ErrorAction SilentlyContinue
    $stopId = Run-Id $stopRun.Out
    $stopDir = if ($stopId) { Run-Dir $stopId } else { $null }
    $stopYaml = if ($stopDir) { [IO.File]::ReadAllText((Join-Path $stopDir 'run.yaml')) } else { '' }
    if ($stopDir) { Remove-Item -LiteralPath (Join-Path $stopDir 'changes.patch') -Force -ErrorAction SilentlyContinue }
    $live = if ($stopId) { Invoke-Impl $stopRepo @('diff', $stopId) } else { @{ Code = 9; Out = '' } }
    Check 'interrupcion conserva y reconstruye el diff' ($stopRun.Code -eq 1 -and $stopYaml -match "status: 'interrupted'" -and $live.Code -eq 0 -and $live.Out -match 'live.txt' -and (Test-Path -LiteralPath (Join-Path (Join-Path $env:MAESTRO_RUNTIME_PATH 'wt') $stopId))) ($stopRun.Out + $live.Out)

    $evilRepo = New-Fixture
    Set-ImplStub 'codex' 0 "ok`n" ''
    Set-Action "[IO.File]::WriteAllText('impl.txt', `"uno`n`")"
    $evilRun = Invoke-Impl $evilRepo @('run', '--role', 'implement', '--driver', 'codex', '--repo', $evilRepo, 'Para revisar')
    $evilId = Run-Id $evilRun.Out
    $evilDir = if ($evilId) { Run-Dir $evilId } else { $null }
    Set-ImplStub 'claude' 0 '{"type":"result","subtype":"success","is_error":false,"result":"revise"}' ''
    Set-Action "[IO.File]::WriteAllText('evil.txt', `"no`n`")"
    $evilReview = Invoke-Impl $evilRepo @('review', $evilId)
    $evilYaml = if ($evilDir) { [IO.File]::ReadAllText((Join-Path $evilDir 'review.yaml')) } else { '' }
    $evilWt = Join-Path (Join-Path $env:MAESTRO_RUNTIME_PATH 'wt') $evilId
    Check 'reviewer que escribe falla y no se revierte' ($evilReview.Code -eq 1 -and $evilYaml -match "status: 'failed'" -and (Test-Path -LiteralPath (Join-Path $evilWt 'evil.txt')) -and (Test-Path -LiteralPath (Join-Path $evilWt 'impl.txt')) -and $evilReview.Out -match 'No se revierte') ($evilReview.Out + $evilYaml)

    $claudeRepo = New-Fixture
    $claudeJson = '{"type":"result","subtype":"success","is_error":false,"result":"hecho","permission_denials":[{"tool_name":"Bash","tool_input":{"command":"git commit -m x"}}]}'
    Set-ImplStub 'claude' 0 $claudeJson ''
    $claudeRun = Invoke-Impl $claudeRepo @('run', '--role', 'implement', '--driver', 'claude', '--repo', $claudeRepo, 'Con Claude')
    $claudeId = Run-Id $claudeRun.Out
    $claudeDir = if ($claudeId) { Run-Dir $claudeId } else { $null }
    $claudeYaml = if ($claudeDir) { [IO.File]::ReadAllText((Join-Path $claudeDir 'run.yaml')) } else { '' }
    $claudeReq = if ($claudeDir) { [IO.File]::ReadAllText((Join-Path $claudeDir 'request.md')) } else { '' }
    Check 'Claude writable registra denegacion esperada' ($claudeRun.Code -eq 0 -and $claudeYaml -match "status: 'completed'" -and $claudeYaml -match "permission_denials: 'expected:1'" -and $claudeYaml -match 'acceptEdits' -and $claudeYaml -match '--restricted' -and $claudeYaml -notmatch 'bypassPermissions' -and (Test-Path -LiteralPath (Join-Path $claudeDir 'permission-denials.txt'))) ($claudeRun.Out + $claudeYaml)
    Check 'prompt enviado a Claude prohibe escribir con Bash' ($claudeReq.Contains('No usar Bash para escribir archivos.') -and $claudeReq.Contains('No hacer cd.') -and $claudeReq.Contains('usa exclusivamente Write o Edit')) $claudeReq
}
catch {
    $script:failed++
    Write-Output "FAIL exception: $_"
    Write-Output $_.ScriptStackTrace
}
finally {
    Remove-Item Env:\MAESTRO_STUB_CODE -ErrorAction SilentlyContinue
    Remove-Item Env:\MAESTRO_STUB_STDOUT -ErrorAction SilentlyContinue
    Remove-Item Env:\MAESTRO_STUB_STDERR -ErrorAction SilentlyContinue
    Remove-Item Env:\MAESTRO_STUB_VERSION_STDOUT -ErrorAction SilentlyContinue
    Remove-Item Env:\MAESTRO_STUB_PROBE -ErrorAction SilentlyContinue
    Remove-Item Env:\MAESTRO_STUB_ACTION -ErrorAction SilentlyContinue
    Remove-Item Env:\MAESTRO_STUB_INTERRUPT -ErrorAction SilentlyContinue
    Remove-Item Env:\MAESTRO_TEST_RUN_ID -ErrorAction SilentlyContinue
    foreach ($path in @($script:implRepos)) { Remove-Fixture $path }
    foreach ($path in @($script:implRuns)) { Remove-Item -LiteralPath $path -Recurse -Force -ErrorAction SilentlyContinue }
    $wtRoot = Join-Path $env:MAESTRO_RUNTIME_PATH 'wt'
    if (Test-Path -LiteralPath $wtRoot) { Remove-Item -LiteralPath $wtRoot -Recurse -Force -ErrorAction SilentlyContinue }
}
$env:MAESTRO_RUNTIME_PATH = $previousRuntime
if ((Split-Path -Parent ([IO.Path]::GetFullPath($testRuntime))) -eq ([IO.Path]::GetFullPath($env:TEMP).TrimEnd('\')) -and (Split-Path -Leaf $testRuntime) -match '^maestro-test-[0-9a-f]{32}$') { Remove-Item -LiteralPath $testRuntime -Recurse -Force }
Check 'checkout de Maestro intacto: HEAD, refs, config, hooks y archivos' ((Get-RootState) -ceq $rootBefore)
if ($script:failed) { Write-Output "FAILED $script:failed"; exit 1 }
Write-Output 'ALL OK'
