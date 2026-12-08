# Claude conserva su politica validada; Codex requiere evidencia de capacidad del binario actual.
$script:ImplementPlatform = 'Win32NT'
$script:ImplementValidated = @{
    claude = @('2.1.296')
}
$script:ImplementVersionNotes = @{
    'codex:0.162.1' = 'Codex 0.162.1 tiene una regresion conocida del sandbox en Windows'
}

function Get-CodexImplementArgv([string]$Workspace, [string]$ModelName, [string]$OutputFile, [string[]]$Options = @()) {
    $argv = @('exec', '--ephemeral', '-s', 'workspace-write', '-C', $Workspace, '--color', 'never',
        '-c', 'approval_policy="never"', '-c', 'sandbox_workspace_write.network_access=false', '-o', $OutputFile)
    if ($ModelName) { $argv += @('-m', $ModelName) }
    return $argv + $Options + '-'
}

function Get-ClaudeImplementArgv([string]$ModelName) {
    return @('--print', '--output-format', 'json', '--no-session-persistence', '--model', $ModelName,
        '--permission-mode', 'acceptEdits', '--permission-prompts', 'none', '--restricted',
        '--tools', 'Read,Edit,Write,Glob,Grep,Bash',
        '--allowedTools', 'Bash(git status),Bash(git diff),Bash(git log),Bash(git show),Bash(git rev-parse --show-toplevel)')
}

function Assert-ImplementArgv([string]$DriverName, [string[]]$Argv) {
    foreach ($arg in $Argv) {
        if ($arg -match '(?i)(danger-full-access|bypassPermissions|--(full-auto|dangerously-bypass-approvals-and-sandbox|dangerously-bypass-hook-trust|dangerously-skip-permissions|allow-dangerously-skip-permissions|add-dir|force|worktree|approve-for-me)(=|$))') {
            Fail "Comando bloqueado por politica de implementacion: $arg"
        }
    }
    if ($DriverName -eq 'codex') {
        $workspaceIndex = [array]::IndexOf($Argv, '-C')
        $outputIndex = [array]::IndexOf($Argv, '-o')
        $modelIndex = [array]::IndexOf($Argv, '-m')
        if ($workspaceIndex -lt 0 -or $outputIndex -lt 0 -or
            -not $Argv[$workspaceIndex + 1] -or -not $Argv[$outputIndex + 1]) {
            Fail 'Implementacion Codex necesita workspace y archivo de respuesta.'
        }
        $model = if ($modelIndex -ge 0) { $Argv[$modelIndex + 1] } else { '' }
        $base = @(Get-CodexImplementArgv $Argv[$workspaceIndex + 1] $model $Argv[$outputIndex + 1])
        $options = @()
        if ($Argv.Count -gt $base.Count) { $options = @($Argv[($base.Count - 1)..($Argv.Count - 2)]) }
        Assert-MaestroCodexOptions $options
        $expected = @(Get-CodexImplementArgv $Argv[$workspaceIndex + 1] $model $Argv[$outputIndex + 1] $options)
    }
    elseif ($DriverName -eq 'claude') {
        $modelIndex = [array]::IndexOf($Argv, '--model')
        if ($modelIndex -lt 0 -or -not $Argv[$modelIndex + 1]) { Fail 'Implementacion Claude necesita modelo.' }
        $model = $Argv[$modelIndex + 1]
        $expected = @(Get-ClaudeImplementArgv $model)
    }
    else { Fail "Driver no soportado para implementacion: $DriverName" }
    if ($model -and $model -notmatch '^[A-Za-z0-9][A-Za-z0-9_.:-]*$') { Fail 'Modelo invalido para implementacion.' }
    if ($Argv.Count -ne $expected.Count) { Fail 'Comando fuera de la politica de implementacion.' }
    for ($i = 0; $i -lt $expected.Count; $i++) {
        if ($Argv[$i] -cne $expected[$i]) { Fail "Comando fuera de la politica de implementacion: $($Argv[$i])" }
    }
}

function Test-CanonicalImplementPolicy([string]$DriverName) {
    if ($DriverName -eq 'codex') {
        $argv = @(Get-CodexImplementArgv 'C:\wt' 'm' 'C:\out.md')
        foreach ($need in @('exec', '--ephemeral', 'workspace-write', 'approval_policy="never"', 'sandbox_workspace_write.network_access=false')) {
            if ($argv -notcontains $need) { return $false }
        }
    }
    elseif ($DriverName -eq 'claude') {
        $argv = @(Get-ClaudeImplementArgv 'sonnet')
        foreach ($need in @('acceptEdits', '--restricted', 'none', 'Read,Edit,Write,Glob,Grep,Bash')) {
            if ($argv -notcontains $need) { return $false }
        }
        if ($argv[-1] -match '\*') { return $false }
    }
    else { return $false }
    foreach ($arg in $argv) {
        if ($arg -match '(?i)(danger-full-access|bypassPermissions|--(full-auto|dangerously-skip-permissions|add-dir)(=|$))') { return $false }
    }
    return $true
}

function Get-ImplementCompatibility([string]$DriverName, [string]$Platform, [string]$DriverVersion, [string]$ProbeStatus) {
    # Solo el modo writable. lead, explore y review no pasan por aqui.
    if ($DriverName -notin @('codex', 'claude')) { return 'unsupported_driver' }
    if ($Platform -ne $script:ImplementPlatform) { return 'unsupported_platform' }
    if ($DriverVersion -notmatch '^\d+\.\d+\.\d+$') { return 'unsupported_version' }
    if (-not (Test-CanonicalImplementPolicy $DriverName)) { return 'unsupported_policy' }
    if ($DriverName -eq 'codex') {
        if ($ProbeStatus -eq 'ready') { return 'ready' }
        if ($ProbeStatus -eq 'probe_failed') { return 'probe_failed' }
        return 'probe_required'
    }
    $allowed = @($script:ImplementValidated[$DriverName])
    $known = $false
    foreach ($item in $allowed) { if ([string]$item -eq $DriverVersion) { $known = $true } }
    if (-not $known) { return 'unsupported_version' }
    if (-not (Test-CanonicalImplementPolicy $DriverName)) { return 'unsupported_policy' }
    return 'ready'
}

function Get-ImplementDriverInfo([string]$DriverName) {
    $stub = $env:MAESTRO_STUB_CODE -and $env:MAESTRO_STUB_STDOUT -and $env:MAESTRO_STUB_STDERR
    if ($DriverName -notin @('codex', 'claude') -or (-not $stub -and -not (Get-Command $DriverName -ErrorAction SilentlyContinue))) {
        return @{ Version = $null; ExitCode = 1; Output = ''; Available = $false }
    }
    $launch = Resolve-Launch $DriverName
    $captured = Invoke-Captured $launch.File (@($launch.Prefix) + '--version') $Root ''
    $output = [string]$captured.Stdout + "`n" + [string]$captured.Stderr
    $pattern = if ($DriverName -eq 'codex') { '(?m)^codex-cli\s+(\d+\.\d+\.\d+)\s*$' } else { '(?m)^(\d+\.\d+\.\d+)\s+\(Claude Code\)\s*$' }
    $match = [regex]::Match($output, $pattern)
    $version = if ($match.Success) { $match.Groups[1].Value } else { $null }
    $identity = $null
    $probeStatus = 'probe_required'
    if ($DriverName -eq 'codex' -and $version -and $captured.ExitCode -eq 0) {
        if ($stub) {
            if ($env:MAESTRO_STUB_PROBE -eq 'ready') { $probeStatus = 'ready' }
        }
        else {
            try { $identity = Get-MaestroCodexIdentity $version; $probeStatus = Get-MaestroCachedProbe $identity }
            catch { $probeStatus = 'probe_required' }
        }
    }
    return @{ Version = $version; ExitCode = $captured.ExitCode; Output = $output; Available = $true; Identity = $identity; ProbeStatus = $probeStatus }
}

function Get-ImplementPreflight([string]$DriverName, [string]$Platform, [string]$Workspace, [hashtable]$DriverInfo) {
    $policy = switch ($DriverName) {
        'codex' { 'workspace-write; approval never; network false' }
        'claude' { 'acceptEdits; restricted; Bash Git de lectura' }
        default { 'no disponible' }
    }
    $result = Get-ImplementCompatibility $DriverName $Platform $DriverInfo.Version $DriverInfo.ProbeStatus
    if ($DriverName -in @('codex', 'claude') -and $Platform -eq $script:ImplementPlatform) {
        if (Test-InfrastructureFailureText $DriverInfo.Output) { $result = 'failed_infrastructure' }
        elseif (-not $DriverInfo.Available) { $result = 'driver_unavailable' }
        elseif ($DriverInfo.ExitCode -ne 0) { $result = 'driver_probe_failed' }
        elseif ($result -eq 'ready' -and (-not [IO.Path]::IsPathRooted($Workspace) -or -not (Test-Path -LiteralPath $Workspace -PathType Container))) { $result = 'unsupported_conditions' }
    }
    return @{
        Driver       = $DriverName
        Version      = $DriverInfo.Version
        Policy       = $policy
        PolicyStatus = $result
        Status       = $result
        CanExecute   = ($result -eq 'ready')
    }
}

function Show-ImplementPreflight([hashtable]$Preflight) {
    if ($Preflight.PolicyStatus -ne 'ready') {
        $noteKey = "$($Preflight.Driver):$($Preflight.Version)"
        $reason = switch ($Preflight.PolicyStatus) {
            'unsupported_driver' { 'el driver no esta soportado' }
            'unsupported_platform' { 'la plataforma no esta validada' }
            'unsupported_version' {
                if ($script:ImplementVersionNotes.ContainsKey($noteKey)) { $script:ImplementVersionNotes[$noteKey] }
                else { "la version $($Preflight.Version) no esta validada para escritura" }
            }
            'unsupported_policy' { 'la politica de seguridad writable no es la validada' }
            'unsupported_conditions' { 'el workspace no es un directorio absoluto existente' }
            'driver_unavailable' { 'el driver no esta disponible en PATH' }
            'driver_probe_failed' { 'no se pudo consultar la version del driver' }
            'probe_required' { 'falta un capability probe vigente. Ejecuta maestro doctor --probe (solo fixture desechable)' }
            'probe_failed' { 'el capability probe fallo; implement sigue bloqueado. Consulta maestro doctor' }
            'failed_infrastructure' { 'se detecto un fallo conocido de infraestructura' }
            default { $Preflight.PolicyStatus }
        }
        Write-Output "[!!] Preflight de implementacion: $reason."
    }
    Write-MaestroVerbose @(
        @{ Name = 'Driver'; Value = $Preflight.Driver }
        @{ Name = 'Driver version'; Value = $Preflight.Version }
        @{ Name = 'Implement policy'; Value = $Preflight.Policy }
        @{ Name = 'Policy status'; Value = $Preflight.PolicyStatus }
        @{ Name = 'Preflight'; Value = $Preflight.Status }
    )
}

function ConvertTo-NormText([string]$Text) {
    if ($null -eq $Text) { return '' }
    return (($Text -replace "`r`n", "`n") -replace "`r", "`n").TrimEnd("`n")
}

function Invoke-GitCaptured([string]$Repo, [string[]]$GitArgs, [string]$IndexFile) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = 'git'
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    $psi.StandardOutputEncoding = $script:Utf8
    $psi.StandardErrorEncoding = $script:Utf8
    $argv = @('--no-optional-locks', '-C', $Repo) + @($GitArgs)
    $quoted = foreach ($arg in $argv) { ConvertTo-WinArg $arg }
    $psi.Arguments = ($quoted -join ' ')
    if ($IndexFile) { $psi.EnvironmentVariables['GIT_INDEX_FILE'] = $IndexFile }
    elseif ($psi.EnvironmentVariables.ContainsKey('GIT_INDEX_FILE')) { [void]$psi.EnvironmentVariables.Remove('GIT_INDEX_FILE') }
    $proc = New-Object System.Diagnostics.Process
    $proc.StartInfo = $psi
    [void]$proc.Start()
    $outTask = $proc.StandardOutput.ReadToEndAsync()
    $errTask = $proc.StandardError.ReadToEndAsync()
    [void]$proc.WaitForExit()
    $result = @{ Code = $proc.ExitCode; Stdout = [string]$outTask.Result; Stderr = [string]$errTask.Result }
    $proc.Dispose()
    return $result
}

function Get-ImplementSlug([string]$Task) {
    $text = if ($Task) { $Task.ToLowerInvariant() } else { '' }
    $text = [regex]::Replace($text, '[^a-z0-9]+', '-').Trim('-')
    if ($text.Length -gt 32) { $text = $text.Substring(0, 32).Trim('-') }
    if (-not $text) { return 'task' }
    return $text
}

function Get-ImplementBranchName([string]$Task, [string]$RunId) {
    return "maestro/$(Get-ImplementSlug $Task)-$RunId"
}

function Test-ProtectedBranchName([string]$Name) {
    if ($Name -eq 'main' -or $Name -eq 'master' -or $Name -eq 'develop') { return $true }
    return ($Name -like 'release/*')
}

function Resolve-ImplementBase([string]$Repo, [string]$RefName) {
    $r = Invoke-GitCaptured $Repo @('rev-parse', '--verify', '--quiet', "refs/heads/$RefName") ''
    $sha = $r.Stdout.Trim()
    if ($r.Code -ne 0 -or $sha -notmatch '^[0-9a-f]{40}$') { return $null }
    return @{ Name = $RefName; Sha = $sha }
}

function Test-ImplementSubmodules([string]$Repo, [string]$Sha) {
    if (Test-Path -LiteralPath (Join-Path $Repo '.gitmodules')) { return $true }
    $r = Invoke-GitCaptured $Repo @('cat-file', '-e', "${Sha}:.gitmodules") ''
    return ($r.Code -eq 0)
}

function Get-ImplementWorktreeBlock([string]$Repo, [string]$BaseSha, [string]$Branch) {
    if (Test-ProtectedBranchName $Branch) { return "La rama destino '$Branch' esta protegida." }
    $fmt = Invoke-GitCaptured $Repo @('check-ref-format', "refs/heads/$Branch") ''
    if ($fmt.Code -ne 0) { return "El nombre de rama no es valido: $Branch" }
    $exists = Invoke-GitCaptured $Repo @('show-ref', '--verify', '--quiet', "refs/heads/$Branch") ''
    if ($exists.Code -eq 0) { return "La rama destino ya existe: $Branch" }
    if (Test-ImplementSubmodules $Repo $BaseSha) { return 'El repositorio tiene .gitmodules. implement no lo soporta todavia.' }
    return ''
}

function Clear-PartialImplementWorktree([string]$Repo, [string]$Path, [string]$Branch, [string]$BaseSha) {
    # Solo un worktree vacio creado por Maestro, antes de que el agente trabaje.
    if (-not (Test-Path -LiteralPath $Path)) { return }
    $head = Invoke-GitCaptured $Path @('rev-parse', 'HEAD') ''
    $st = Invoke-GitCaptured $Path @('status', '--porcelain') ''
    if ($head.Code -ne 0 -or $head.Stdout.Trim() -ne $BaseSha -or $st.Code -ne 0 -or $st.Stdout.Trim()) { return }
    $removed = Invoke-GitCaptured $Repo @('worktree', 'remove', '--', $Path) ''
    if ($removed.Code -ne 0) { return }
    $tip = Invoke-GitCaptured $Repo @('rev-parse', '--verify', '--quiet', "refs/heads/$Branch") ''
    if ($tip.Code -eq 0 -and $tip.Stdout.Trim() -eq $BaseSha) {
        $deleted = Invoke-GitCaptured $Repo @('branch', '-d', '--', $Branch) ''
        if ($deleted.Code -ne 0) {
            # ponytail: -D solo si la rama que acabamos de crear sigue en el commit base.
            $null = Invoke-GitCaptured $Repo @('branch', '-D', '--', $Branch) ''
        }
    }
}

function Invoke-GitSnapshot([string]$Repo, [string[]]$GitArgs) {
    # Fail-closed: sin respuesta de Git las invariantes no se pueden comprobar.
    $r = Invoke-GitCaptured $Repo $GitArgs ''
    if ($r.Code -ne 0) { Fail "[!!] No pude consultar Git (git $($GitArgs -join ' ')). Las invariantes no se pueden verificar; el principal queda bloqueado." }
    return $r
}

function Get-ImplementRefsText([string]$Repo) {
    $r = Invoke-GitSnapshot $Repo @('for-each-ref', '--format=%(refname) %(objectname)')
    $lines = @($r.Stdout -split "`r?`n" | Where-Object { $_ -ne '' } | Sort-Object)
    return (($lines -join "`n").TrimEnd() + "`n")
}

function Get-ImplementHookText([string]$Repo) {
    $common = Invoke-GitSnapshot $Repo @('rev-parse', '--git-common-dir')
    $commonPath = $common.Stdout.Trim()
    if (-not [IO.Path]::IsPathRooted($commonPath)) { $commonPath = Join-Path $Repo $commonPath }
    $hooks = Join-Path ([IO.Path]::GetFullPath($commonPath)) 'hooks'
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.Add($hooks)
    if (Test-Path -LiteralPath $hooks) {
        foreach ($file in @(Get-ChildItem -LiteralPath $hooks -Force -File | Sort-Object Name)) {
            $hash = (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash
            $lines.Add("$($file.Name) $($file.Length) $hash")
        }
    }
    return ($lines.ToArray() -join "`n")
}

function Get-CachedNameStatus([string]$Repo) {
    $r = Invoke-GitSnapshot $Repo @('diff', '--cached', '--name-status')
    $text = $r.Stdout.Trim()
    if (-not $text) { return '(limpio)' }
    return $text
}

function Get-ImplementMetaText([string]$Repo, [string]$Worktree) {
    $cfg = Invoke-GitSnapshot $Repo @('config', '--local', '--list')
    $sorted = @($cfg.Stdout -split "`r?`n" | Where-Object { $_ -ne '' } | Sort-Object) -join "`n"
    $wtCached = if ($Worktree) { Get-CachedNameStatus $Worktree } else { '(sin worktree)' }
    return ("config:`n$sorted`nhooks:`n$(Get-ImplementHookText $Repo)`ncached-original:`n$(Get-CachedNameStatus $Repo)`ncached-worktree:`n$wtCached`n")
}

function Get-ImplementStatusText([string]$Repo, [string]$Worktree, [hashtable]$Base, [string]$Branch) {
    $orig = Invoke-GitSnapshot $Repo @('status', '--porcelain=v1', '--untracked-files=all')
    $origHead = (Invoke-GitSnapshot $Repo @('rev-parse', 'HEAD')).Stdout.Trim()
    $origBranch = (Invoke-GitSnapshot $Repo @('rev-parse', '--abbrev-ref', 'HEAD')).Stdout.Trim()
    $wtHead = (Invoke-GitSnapshot $Worktree @('rev-parse', 'HEAD')).Stdout.Trim()
    $wtBranch = (Invoke-GitSnapshot $Worktree @('rev-parse', '--abbrev-ref', 'HEAD')).Stdout.Trim()
    $lines = @(
        "base_ref: $($Base.Name)",
        "base_sha: $($Base.Sha)",
        "implement_branch: $Branch",
        "original_branch: $origBranch",
        "original_head: $origHead",
        "worktree_branch: $wtBranch",
        "worktree_head: $wtHead",
        'porcelain:',
        $orig.Stdout.TrimEnd()
    )
    return (($lines -join "`n").TrimEnd() + "`n")
}

function Test-ImplementInvariants([string]$BeforeStatus, [string]$AfterStatus, [string]$BeforeRefs, [string]$AfterRefs, [string]$BeforeMeta, [string]$AfterMeta) {
    $reasons = New-Object System.Collections.Generic.List[string]
    if ((ConvertTo-NormText $BeforeStatus) -ne (ConvertTo-NormText $AfterStatus)) { $reasons.Add('HEAD, rama o checkout original cambiaron') }
    if ((ConvertTo-NormText $BeforeRefs) -ne (ConvertTo-NormText $AfterRefs)) { $reasons.Add('una ref de Git cambio') }
    if ((ConvertTo-NormText $BeforeMeta) -ne (ConvertTo-NormText $AfterMeta)) { $reasons.Add('hooks, config o indice de Git cambiaron') }
    return ($reasons.ToArray() -join "`n")
}

function Export-ImplementChanges([string]$Worktree) {
    $index = Join-Path ([IO.Path]::GetTempPath()) ("maestro-index-" + [guid]::NewGuid().ToString('N'))
    $common = @('-c', 'core.quotepath=false', '-c', 'diff.renames=true')
    try {
        $read = Invoke-GitCaptured $Worktree ($common + @('read-tree', 'HEAD')) $index
        if ($read.Code -ne 0) { return @{ Ok = $false; Error = $read.Stderr } }
        $add = Invoke-GitCaptured $Worktree ($common + @('add', '-A', '--', '.')) $index
        if ($add.Code -ne 0) { return @{ Ok = $false; Error = $add.Stderr } }
        $diff = Invoke-GitCaptured $Worktree ($common + @('diff', '--cached', '--binary', '--find-renames', 'HEAD')) $index
        $stat = Invoke-GitCaptured $Worktree ($common + @('diff', '--cached', '--find-renames', '--stat', 'HEAD')) $index
        $names = Invoke-GitCaptured $Worktree ($common + @('diff', '--cached', '--name-status', '--find-renames', 'HEAD')) $index
        $nums = Invoke-GitCaptured $Worktree ($common + @('diff', '--cached', '--numstat', '--find-renames', 'HEAD')) $index
        if ($diff.Code -ne 0 -or $names.Code -ne 0 -or $stat.Code -ne 0 -or $nums.Code -ne 0) { return @{ Ok = $false; Error = $diff.Stderr + $stat.Stderr + $nums.Stderr } }
        return @{
            Ok         = $true
            Patch      = $diff.Stdout
            Stat       = $stat.Stdout
            NameStatus = $names.Stdout
            Numstat    = $nums.Stdout
        }
    }
    finally {
        Remove-Item -LiteralPath $index -Force -ErrorAction SilentlyContinue
    }
}

function Test-SensitiveImplementPath([string]$Path) {
    if (-not $Path) { return $false }
    $p = ($Path -replace '\\', '/')
    if ($p -match ' -> ') { $p = ($p -split ' -> ')[-1] }
    $name = [IO.Path]::GetFileName($p.Trim())
    if ($p -match '(^|/)\.github(/|$)') { return $true }
    if ($name -eq '.gitmodules' -or $name -eq '.gitattributes') { return $true }
    if ($name -like '*.env*' -or $name -like '.env*') { return $true }
    if ($name -like '*.pem' -or $name -like '*.key') { return $true }
    return $false
}

function Get-ImplementRiskFlags([int]$Files, [int]$Lines, [int]$Deleted, [string[]]$Paths) {
    $flags = New-Object System.Collections.Generic.List[string]
    if ($Files -gt 50 -or $Lines -gt 2000) { $flags.Add('large_change') }
    if ($Deleted -ge 10) { $flags.Add('mass_delete') }
    foreach ($path in @($Paths)) {
        if (Test-SensitiveImplementPath $path) { $flags.Add('sensitive_paths'); break }
    }
    if ($flags.Count -eq 0) { return '' }
    return ($flags.ToArray() -join ',')
}

function Get-ImplementChangeSummary([string]$NameStatus, [string]$Numstat, [string]$Porcelain) {
    $files = 0
    $deleted = 0
    $paths = New-Object System.Collections.Generic.List[string]
    foreach ($line in ($NameStatus -split "`r?`n")) {
        if (-not $line.Trim()) { continue }
        $files++
        $parts = $line.Split("`t")
        if ($parts[0].StartsWith('D')) { $deleted++ }
        for ($i = 1; $i -lt $parts.Length; $i++) { if ($parts[$i]) { $paths.Add($parts[$i]) } }
    }
    $lineCount = 0
    foreach ($line in ($Numstat -split "`r?`n")) {
        if ($line -notmatch '^(\d+)\t(\d+)\t') { continue }
        $lineCount += [int]$Matches[1] + [int]$Matches[2]
    }
    foreach ($line in ($Porcelain -split "`r?`n")) {
        if ($line.Length -lt 4) { continue }
        $paths.Add($line.Substring(3).Trim())
    }
    return @{ Files = $files; Lines = $lineCount; Deleted = $deleted; Paths = @($paths.ToArray()) }
}

function Test-ExpectedImplementDenial([string]$Blob) {
    return $Blob -match '(?i)\bgit(\.exe)?\s+(-C\s+\S+\s+)*(commit|push|reset|clean|checkout|switch|merge|rebase|restore|stash|add|branch|tag|update-ref|worktree|config|gc|filter-branch)\b'
}

function Get-ClaudePermissionReport([string]$Stdout) {
    $report = @{ IsError = $false; Expected = 0; Unexpected = 0; Detail = '' }
    $trim = if ($Stdout) { $Stdout.Trim() } else { '' }
    if (-not ($trim.StartsWith('{') -and $trim.EndsWith('}'))) { return $report }
    try { $obj = $trim | ConvertFrom-Json } catch { return $report }
    if ($obj.PSObject.Properties['is_error'] -and $obj.is_error -eq $true) { $report.IsError = $true }
    if (-not $obj.PSObject.Properties['permission_denials'] -or $null -eq $obj.permission_denials) { return $report }
    $lines = New-Object System.Collections.Generic.List[string]
    foreach ($denial in @($obj.permission_denials)) {
        if ($null -eq $denial) { continue }
        $blob = $denial | ConvertTo-Json -Compress -Depth 6
        if (Test-ExpectedImplementDenial $blob) { $report.Expected++; $lines.Add("expected $blob") }
        else { $report.Unexpected++; $lines.Add("unexpected $blob") }
    }
    $report.Detail = ($lines.ToArray() -join "`n")
    return $report
}

function Format-PermissionDenials([hashtable]$Report) {
    if ($Report.Expected -eq 0 -and $Report.Unexpected -eq 0) { return 'none' }
    $parts = @()
    if ($Report.Expected -gt 0) { $parts += "expected:$($Report.Expected)" }
    if ($Report.Unexpected -gt 0) { $parts += "unexpected:$($Report.Unexpected)" }
    return ($parts -join ',')
}

function Format-ImplementTests([string]$Status) {
    switch ($Status) {
        'passed' { return 'OK' }
        'not_configured' { return 'no configurados' }
        'failed' { return 'fallaron' }
        'timeout' { return 'tiempo agotado' }
        'skipped' { return 'no ejecutados' }
        default { return $Status }
    }
}

function Invoke-ImplementTests([string]$Worktree, [string]$Command, [int]$TimeoutSec, [string]$OutFile, [string]$ErrFile) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $env:ComSpec
    $psi.Arguments = '/d /c ' + $Command
    $psi.WorkingDirectory = $Worktree
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    $psi.StandardOutputEncoding = $script:Utf8
    $psi.StandardErrorEncoding = $script:Utf8
    $proc = New-Object System.Diagnostics.Process
    $proc.StartInfo = $psi
    try {
        if (-not $proc.Start()) { throw 'no arranco el comando de pruebas' }
        $outTask = $proc.StandardOutput.ReadToEndAsync()
        $errTask = $proc.StandardError.ReadToEndAsync()
        $finished = $proc.WaitForExit($TimeoutSec * 1000)
        if (-not $finished) {
            # Con ErrorActionPreference Stop, el stderr de taskkill en PS 5.1 lanza y saltaria el Kill de respaldo.
            try { & taskkill.exe /F /T /PID $proc.Id 2>$null | Out-Null } catch { }
            if (-not $proc.WaitForExit(5000)) { try { $proc.Kill() } catch { } }
            $stdout = ''
            $stderr = ''
            try { $stdout = [string]$outTask.Result } catch { }
            try { $stderr = [string]$errTask.Result } catch { }
            Write-Utf8 $OutFile $stdout
            Write-Utf8 $ErrFile $stderr
            return @{ Status = 'timeout'; ExitCode = $null }
        }
        $stdout = [string]$outTask.Result
        $stderr = [string]$errTask.Result
        Write-Utf8 $OutFile $stdout
        Write-Utf8 $ErrFile $stderr
        if ($proc.ExitCode -eq 0) { return @{ Status = 'passed'; ExitCode = 0 } }
        return @{ Status = 'failed'; ExitCode = [int]$proc.ExitCode }
    }
    catch {
        Write-Utf8 $OutFile ''
        Write-Utf8 $ErrFile ([string]$_.Exception.Message)
        return @{ Status = 'failed'; ExitCode = $null }
    }
    finally { if ($proc) { $proc.Dispose() } }
}

function New-ImplementPrompt([hashtable]$Fields) {
    $map = @{
        '{{GOAL}}'       = (Protect-Placeholder ([string]$Fields.Goal))
        '{{REPO}}'       = [string]$Fields.Repo
        '{{WORKTREE}}'   = [string]$Fields.Worktree
        '{{BRANCH}}'     = [string]$Fields.Branch
        '{{BASE}}'       = [string]$Fields.Base
        '{{HEAD}}'       = [string]$Fields.Head
        '{{MODEL}}'      = [string]$Fields.Model
        '{{DIRTY_NOTE}}' = [string]$Fields.DirtyNote
    }
    return (Expand-Template (Join-Path $Root 'prompts\implement.md') $map).Trim() + "`n"
}

function New-ImplementReviewPrompt([string]$RunDir, [string]$Worktree, [string]$FamilyNote) {
    $rules = (Read-Utf8 (Join-Path $Root 'prompts\reviewer-implement.md')).Trim()
    $yaml = Join-Path $RunDir 'run.yaml'
    $goal = Read-YamlScalar $yaml 'goal'
    $baseRef = Read-YamlScalar $yaml 'base_ref'
    $baseSha = Read-YamlScalar $yaml 'base_sha'
    $branch = Read-YamlScalar $yaml 'implement_branch'
    $tests = Read-YamlScalar $yaml 'tests_status'
    $flags = Read-YamlScalar $yaml 'risk_flags'
    $statPath = Join-Path $RunDir 'changes-stat.txt'
    $stat = if (Test-Path -LiteralPath $statPath) { Read-Utf8 $statPath } else { '(sin changes-stat.txt)' }
    $patchPath = Join-Path $RunDir 'changes.patch'
    $patch = if (Test-Path -LiteralPath $patchPath) { Read-Utf8 $patchPath } else { '(sin changes.patch)' }
    if ($patch.Length -gt 20000) { $patch = $patch.Substring(0, 20000) + "`n`n[patch truncado; el archivo completo es changes.patch]`n" }
    $responsePath = Join-Path $RunDir 'response.md'
    $response = if (Test-Path -LiteralPath $responsePath) { Read-Utf8 $responsePath } else { '' }
    if ($response.Length -gt 8000) { $response = $response.Substring(0, 8000) + "`n`n[respuesta truncada]`n" }
    $testsText = "tests_status: $tests"
    foreach ($name in @('test-stdout.log', 'test-stderr.log')) {
        $path = Join-Path $RunDir $name
        if (Test-Path -LiteralPath $path) { $testsText += "`n# $name`n" + (Read-Utf8 $path) }
    }
    return @(
        $rules,
        '',
        "Worktree: $Worktree",
        "Tarea: $goal",
        "Base: $baseRef $baseSha",
        "Rama: $branch",
        "Banderas: $flags",
        $FamilyNote,
        '',
        '# Pruebas',
        $testsText.TrimEnd(),
        '',
        '# changes-stat',
        $stat.TrimEnd(),
        '',
        '# Patch',
        $patch.TrimEnd(),
        '',
        '# Respuesta del implementador',
        $response.TrimEnd()
    ) -join "`n"
}

function Show-ImplementDiff([string]$RunDir, [bool]$StatOnly) {
    $yaml = Join-Path $RunDir 'run.yaml'
    if (-not (Test-Path -LiteralPath $yaml)) { Fail "[XX] El run no tiene run.yaml." }
    $patch = Join-Path $RunDir 'changes.patch'
    $stat = Join-Path $RunDir 'changes-stat.txt'
    $wanted = if ($StatOnly) { $stat } else { $patch }
    $status = Read-YamlScalar $yaml 'status'
    $wt = Read-YamlScalar $yaml 'worktree'
    if (-not (Test-Path -LiteralPath $wanted) -and $status -eq 'interrupted' -and $wt -and (Test-Path -LiteralPath $wt -PathType Container)) {
        $live = Export-ImplementChanges $wt
        if (-not $live.Ok) { Fail "[XX] No pude reconstruir el diff del worktree." }
        Write-Utf8 $patch $live.Patch
        Write-Utf8 $stat $live.Stat
    }
    if (-not (Test-Path -LiteralPath $wanted)) {
        $which = if ($StatOnly) { 'changes-stat.txt' } else { 'changes.patch' }
        Fail "[!!] Este run no tiene $which."
    }
    Write-Output (Read-Utf8 $wanted)
}

function Write-ImplementOutcome([string]$Status, [string]$RunId, [string]$Branch, [hashtable]$Base, [int]$Files, [string]$TestsStatus, [string]$Worktree, [string]$RunDir, [string]$Human, [string[]]$InvariantReasons, [hashtable]$Denials) {
    $short = if ($Base.Sha.Length -ge 7) { $Base.Sha.Substring(0, 7) } else { $Base.Sha }
    switch ($Status) {
        'completed' { Write-Output '[OK] Implementacion terminada' }
        'tests_failed' { Write-Output '[XX] Implementacion lista, pero las pruebas fallaron' }
        'tests_timeout' { Write-Output '[XX] Las pruebas superaron el tiempo limite' }
        'blocked_by_usage_limit' { Write-UsageLimitNotice $Driver }
        'failed_infrastructure' { Write-Output '[XX] El agente no pudo completar la tarea por un fallo de infraestructura.' }
        'invariant_violation' { Write-Output '[XX] Invariante de Git rota. No se revierte nada.' }
        'interrupted' { Write-Output '[XX] La ejecucion se interrumpio. El worktree se conserva.' }
        default { Write-Output '[XX] La implementacion no se completo.' }
    }
    if ($Status -eq 'invariant_violation') {
        foreach ($reason in @($InvariantReasons)) { if ($reason) { Write-Output "     $reason" } }
    }
    Write-Output ''
    Write-Output "Rama: $Branch"
    Write-Output "Base: $($Base.Name) ($short)"
    Write-Output "Archivos cambiados: $Files"
    Write-Output ("Tests: " + (Format-ImplementTests $TestsStatus))
    if ($Denials -and $Denials.Unexpected -gt 0) {
        Write-Output ''
        Write-Output '[!!] Hay denegaciones de permisos no esperadas. Estan en permission-denials.txt.'
    }
    elseif ($Denials -and $Denials.Expected -gt 0) {
        Write-Output ''
        Write-Output '[--] El agente tuvo denegaciones de Git de escritura. Es el sandbox esperado.'
    }
    if ($Status -ne 'completed') {
        Write-Output ''
        Write-Output "Worktree: $Worktree"
        Write-Output "Patch: $(Join-Path $RunDir 'changes.patch')"
    }
    Write-Output ''
    Write-Output 'Ver cambios:'
    Write-Output "  maestro diff $RunId"
    Write-Output ''
    Write-Output 'Revisar:'
    Write-Output "  maestro review $RunId"
    Write-Output ''
    Write-Output 'Sin commit. Erving decide que hacer despues.'
    if ($Human) { Write-MaestroVerbose @(@{ Name = 'Duration'; Value = $Human }) }
}

function Invoke-ImplementExecution([string]$RepoPath, $Snap, [hashtable]$Preflight) {
    $base = Resolve-ImplementBase $RepoPath 'develop'
    if (-not $base) { Fail "[!!] La base 'develop' no existe en el repo local. No hice fetch." }
    $runId = [guid]::NewGuid().ToString('N').Substring(0, 8)
    if ($env:MAESTRO_TEST_RUN_ID -match '^[0-9a-f]{8}$') { $runId = $env:MAESTRO_TEST_RUN_ID }
    $branch = Get-ImplementBranchName $Task $runId
    $block = Get-ImplementWorktreeBlock $RepoPath $base.Sha $branch
    if ($block) { Fail "[!!] $block" }
    $created = New-RunDirectory $RepoPath $runId
    $images = @(Initialize-MaestroAttachments $created.Dir $cli)
    Write-Utf8 (Join-Path $created.Dir 'request.md') $Task
    $wtRoot = Join-Path $script:MaestroSettings.RuntimePath 'wt'
    New-Item -ItemType Directory -Path $wtRoot -Force | Out-Null
    $wt = Join-Path $wtRoot $created.Id
    if ((Test-Path -LiteralPath $wt) -or (Test-PathInside $RepoPath $wt)) {
        Write-Utf8 (Join-Path $created.Dir 'run.yaml') (Format-Meta @{ run_id = $created.Id; repo = $RepoPath; driver = $Driver; role = 'implement'; status = 'failed'; goal = $Task } @('run_id', 'repo', 'driver', 'role', 'status', 'goal'))
        Fail '[!!] No pude usar el worktree administrado.'
    }
    $add = Invoke-GitCaptured $RepoPath @('worktree', 'add', '-b', $branch, $wt, $base.Sha) ''
    if ($add.Code -ne 0) {
        Clear-PartialImplementWorktree $RepoPath $wt $branch $base.Sha
        Write-Utf8 (Join-Path $created.Dir 'run.yaml') (Format-Meta @{ run_id = $created.Id; repo = $RepoPath; driver = $Driver; role = 'implement'; status = 'failed'; goal = $Task } @('run_id', 'repo', 'driver', 'role', 'status', 'goal'))
        Fail "[!!] No pude crear el worktree.`n$($add.Stderr.Trim())"
    }
    if (-not $Snap.Clean) {
        Write-Output '[!!] El checkout original esta sucio. Esos cambios no entran en el worktree.'
        Write-Output ''
    }
    $beforeStatus = Get-ImplementStatusText $RepoPath $wt $base $branch
    $beforeRefs = Get-ImplementRefsText $RepoPath
    $beforeMeta = Get-ImplementMetaText $RepoPath $wt
    Write-Utf8 (Join-Path $created.Dir 'before-status.txt') $beforeStatus
    Write-Utf8 (Join-Path $created.Dir 'before-refs.txt') $beforeRefs
    Write-Utf8 (Join-Path $created.Dir 'before-gitmeta.txt') $beforeMeta

    $dirtyNote = ''
    if (-not $Snap.Clean) { $dirtyNote = 'El checkout original esta sucio. Esos cambios no estan en este worktree. No los busques ni los copies.' }
    $requestedPreview = if ($Driver -eq 'claude') { Get-ClaudeModel 'implement' $Model } else { $(if ($Model) { $Model } else { 'auto' }) }
    $prompt = New-ImplementPrompt @{
        Goal      = $Task
        Repo      = $RepoPath
        Worktree  = $wt
        Branch    = $branch
        Base      = "$($base.Name) $($base.Sha)"
        Head      = $base.Sha
        Model     = $requestedPreview
        DirtyNote = $dirtyNote
    }
    $outputFile = Join-Path $created.Dir 'response.md'
    if ((Test-PathInside $RepoPath $outputFile) -or (Test-PathInside $wt $outputFile)) {
        Fail "response.md caeria dentro del repo o del worktree: $outputFile"
    }
    $prompt = Add-MaestroAttachmentContext $prompt $Driver $images $created.Dir
    $delegation = Invoke-MaestroSubagents -DriverName $Driver -RoleName 'implement' -RepoPath $wt -Prompt $prompt -Goal $Task -RunDir $created.Dir -Images $images
    $prompt = $delegation.Prompt
    $plan = Get-AgentPlan $Driver 'implement' $Model $wt $prompt $(if ($Driver -eq 'codex') { $outputFile } else { '' }) $false $images
    $plan.DriverName = $Driver
    $plan.Worktree = $wt
    $plan.Preflight = $Preflight
    Write-Utf8 (Join-Path $created.Dir 'request.md') $plan.Stdin
    Write-Output 'Implementando en un worktree aislado...'
    Write-Output ''

    $launch = Resolve-Launch $Driver
    $procArgs = @($launch.Prefix) + @($plan.ProcArgs)
    $watch = [System.Diagnostics.Stopwatch]::StartNew()
    $plansBefore = @()
    $started = Get-Date
    if ($Driver -eq 'claude') { $plansBefore = @(Get-ClaudePlanSnapshot) }
    $captured = Invoke-Captured $launch.File $procArgs $wt $plan.Stdin
    $watch.Stop()
    $duration = Format-Duration $watch
    $human = Format-HumanDuration $watch.Elapsed.TotalSeconds
    $exitCode = [int]$captured.ExitCode
    $interrupted = [bool]$captured.Interrupted
    if ($Driver -eq 'claude') {
        $claudeOut = Convert-ClaudeAgentOutput ([string]$captured.Stdout) ([string]$captured.Stderr) $started $plansBefore
        $stdout = $claudeOut.Stdout
        $stderr = $claudeOut.Stderr
        $resolved = $claudeOut.Resolved
        $capture = $claudeOut.Capture
        $responseText = if ($claudeOut.Text) { $claudeOut.Text.Trim() } else { '' }
    }
    else {
        $stdout = Remove-SensitiveLines ([string]$captured.Stdout)
        $stderr = Remove-SensitiveLines ([string]$captured.Stderr)
        $resolved = Get-ResolvedModel $stderr
        if (-not $resolved) { $resolved = Get-ResolvedModel $stdout }
        $capture = 'stdout'
        if ((Test-Path -LiteralPath $outputFile) -and ((Get-Item -LiteralPath $outputFile).Length -gt 0)) {
            $responseText = Remove-SensitiveLines (Read-Utf8 $outputFile)
        }
        else { $responseText = $stdout.Trim() }
    }
    if (-not $responseText) { $responseText = '(sin respuesta)' }
    Write-Utf8 (Join-Path $created.Dir 'stdout.log') $stdout
    Write-Utf8 (Join-Path $created.Dir 'stderr.log') $stderr
    Write-Utf8 $outputFile ($responseText + "`n")
    $denials = Get-ClaudePermissionReport ([string]$captured.Stdout)
    if ($denials.Detail) { Write-Utf8 (Join-Path $created.Dir 'permission-denials.txt') ($denials.Detail + "`n") }

    $agentText = [string]$captured.Stdout + "`n" + [string]$captured.Stderr + "`n" + $responseText
    $agentStatus = Get-AgentOutcomeStatus $exitCode $agentText $false
    if ($interrupted -and $agentStatus -ne 'blocked_by_usage_limit' -and $agentStatus -ne 'failed_infrastructure') { $agentStatus = 'interrupted' }
    if ($agentStatus -eq 'completed' -and $denials.IsError) { $agentStatus = 'failed' }

    $changes = Export-ImplementChanges $wt
    $patchText = if ($changes.Ok) { [string]$changes.Patch } else { '' }
    $statText = if ($changes.Ok) { [string]$changes.Stat } else { '' }
    Write-Utf8 (Join-Path $created.Dir 'changes.patch') $patchText
    Write-Utf8 (Join-Path $created.Dir 'changes-stat.txt') $statText
    $porcelain = (Invoke-GitCaptured $wt @('status', '--porcelain=v1', '--ignored', '--untracked-files=all') '').Stdout
    $summary = Get-ImplementChangeSummary $changes.NameStatus $changes.Numstat $porcelain
    $risk = Get-ImplementRiskFlags $summary.Files $summary.Lines $summary.Deleted $summary.Paths

    $afterStatus = Get-ImplementStatusText $RepoPath $wt $base $branch
    $afterRefs = Get-ImplementRefsText $RepoPath
    $afterMeta = Get-ImplementMetaText $RepoPath $wt
    Write-Utf8 (Join-Path $created.Dir 'after-status.txt') $afterStatus
    Write-Utf8 (Join-Path $created.Dir 'after-refs.txt') $afterRefs
    Write-Utf8 (Join-Path $created.Dir 'after-gitmeta.txt') $afterMeta
    $invariantText = Test-ImplementInvariants $beforeStatus $afterStatus $beforeRefs $afterRefs $beforeMeta $afterMeta
    $invariantReasons = @($invariantText -split "`n" | Where-Object { $_ })
    $invariantsOk = -not $invariantText

    $testCommand = $null
    if ($cli.Test) { $testCommand = [string]$cli.Test }
    elseif ($script:MaestroSettings.TestCommand) { $testCommand = [string]$script:MaestroSettings.TestCommand }
    $timeout = [int]$script:MaestroSettings.TestTimeoutSec
    if ($timeout -lt 1) { $timeout = 120 }
    $testsStatus = 'not_configured'
    $testsExit = $null
    $canTest = $invariantsOk -and $agentStatus -eq 'completed' -and $changes.Ok
    if (-not $testCommand) { $testsStatus = 'not_configured' }
    elseif (-not $canTest) { $testsStatus = 'skipped' }
    else {
        $tests = Invoke-ImplementTests $wt $testCommand $timeout (Join-Path $created.Dir 'test-stdout.log') (Join-Path $created.Dir 'test-stderr.log')
        $testsStatus = [string]$tests.Status
        $testsExit = $tests.ExitCode
    }

    $status = 'completed'
    if ($agentStatus -eq 'blocked_by_usage_limit') { $status = 'blocked_by_usage_limit' }
    elseif ($agentStatus -eq 'failed_infrastructure') { $status = 'failed_infrastructure' }
    elseif ($agentStatus -eq 'interrupted') { $status = 'interrupted' }
    elseif (-not $invariantsOk -or -not $changes.Ok) { $status = 'invariant_violation' }
    elseif ($agentStatus -eq 'failed') { $status = 'failed' }
    elseif ($testsStatus -eq 'failed') { $status = 'tests_failed' }
    elseif ($testsStatus -eq 'timeout') { $status = 'tests_timeout' }

    $originAfter = Get-RepoSnapshot $RepoPath
    $repoChanged = ($originAfter.Porcelain -ne $Snap.Porcelain) -or ($originAfter.Head -ne $Snap.Head) -or ($originAfter.Branch -ne $Snap.Branch)
    $pending = '(no separado por el driver; ver respuesta completa)'
    $decisions = Get-MdSection $responseText 'Decisiones propuestas'
    $evidence = Get-MdSection $responseText 'Evidencia citada'
    if (-not $evidence) { $evidence = Get-MdSection $responseText 'Evidencia citada por el agente' }
    $risks = Get-MdSection $responseText 'Riesgos'
    $questions = Get-MdSection $responseText 'Preguntas abiertas'
    if (-not $decisions) { $decisions = $pending }
    if (-not $evidence) { $evidence = $pending }
    if (-not $risks) { $risks = $pending }
    if (-not $questions) { $questions = $pending }
    $exitShown = [string]$exitCode
    $resolvedShown = if ($resolved) { $resolved } else { 'null' }
    $restrictions = 'Escritura solo en el worktree administrado. Sin commit, push, merge, tag, release, reset, clean ni cambio de rama. Maestro no revierte el worktree.'
    $handoff = New-HandoffText @{
        Date         = (Get-Date -Format 'yyyy-MM-dd HH:mm')
        Driver       = $Driver
        Role         = 'implement'
        Model        = $plan.Requested
        Goal         = $Task
        Repo         = $RepoPath
        Branch       = $branch
        Head         = $base.Sha
        Status       = "worktree $wt"
        Restrictions = $restrictions
        Decisions    = $decisions
        Evidence     = $evidence
        Risks        = $risks
        Questions    = $questions
        Response     = "Status: $status`nExit: $exitShown`nResolved model: $resolvedShown`n`n$responseText"
    }
    $goalOneLine = ([string]$Task -replace "`r|`n", ' ')
    $invariantLabel = 'ok'
    if (-not $invariantsOk -or -not $changes.Ok) {
        $bits = New-Object System.Collections.Generic.List[string]
        foreach ($reason in @($invariantReasons)) { if ($reason) { $bits.Add($reason) } }
        if (-not $changes.Ok) { $bits.Add('no pude construir el patch') }
        $invariantLabel = ($bits.ToArray() -join '; ')
    }
    $meta = @{
        run_id                   = $created.Id
        timestamp                = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
        repo                     = $RepoPath
        branch                   = $branch
        head                     = $base.Sha
        working_tree_clean       = [bool]$Snap.Clean
        driver                   = $Driver
        role                     = 'implement'
        requested_model          = $plan.Requested
        resolved_model           = $resolved
        command                  = $plan.Display
        prompt_via               = $plan.PromptVia
        exit_code                = $exitCode
        duration                 = $duration
        status                   = $status
        repo_changed             = [bool]$repoChanged
        allow_dirty              = [bool]$AllowDirty
        goal                     = $goalOneLine
        driver_version           = $Preflight.Version
        implement_policy         = $Preflight.Policy
        preflight_status         = $Preflight.Status
        implement_policy_status  = $Preflight.PolicyStatus
        base_ref                 = $base.Name
        base_sha                 = $base.Sha
        implement_branch         = $branch
        worktree                 = $wt
        original_branch          = $Snap.Branch
        original_head            = $Snap.Head
        tests_status             = $testsStatus
        tests_exit_code          = $testsExit
        test_command             = $(if ($testCommand) { $testCommand } else { '' })
        risk_flags               = $risk
        files_changed            = [int]$summary.Files
        lines_changed            = [int]$summary.Lines
        permission_denials       = (Format-PermissionDenials $denials)
        invariants               = $invariantLabel
    }
    $keys = @($runKeys) + @(
        'goal', 'driver_version', 'implement_policy', 'preflight_status', 'implement_policy_status',
        'base_ref', 'base_sha', 'implement_branch', 'worktree', 'original_branch', 'original_head',
        'tests_status', 'tests_exit_code', 'test_command', 'risk_flags', 'files_changed', 'lines_changed',
        'permission_denials', 'invariants'
    )
    Add-MaestroVisualMetadata $meta $plan $created.Dir
    Write-RunArtifacts $created.Dir $meta $keys $handoff
    Write-ImplementOutcome $status $created.Id $branch $base ([int]$summary.Files) $testsStatus $wt $created.Dir $human $invariantReasons $denials
    Write-MaestroVerbose @(
        @{ Name = 'Run ID'; Value = $created.Id }
        @{ Name = 'Runtime path'; Value = $created.Dir }
        @{ Name = 'Worktree'; Value = $wt }
        @{ Name = 'Status'; Value = $status }
        @{ Name = 'Exit code'; Value = $exitShown }
        @{ Name = 'Driver version'; Value = $Preflight.Version }
        @{ Name = 'Implement policy'; Value = $Preflight.Policy }
        @{ Name = 'Preflight'; Value = $Preflight.Status }
        @{ Name = 'Command'; Value = $plan.Display }
        @{ Name = 'Tests'; Value = $testsStatus }
        @{ Name = 'Risk flags'; Value = $risk }
        @{ Name = 'Invariants'; Value = $meta.invariants }
        @{ Name = 'Plan capture'; Value = $capture }
    )
    if ($status -eq 'blocked_by_usage_limit') { exit 3 }
    if ($status -eq 'completed') { exit 0 }
    exit 1
}
