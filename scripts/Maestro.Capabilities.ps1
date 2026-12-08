$script:MaestroProbePolicy = 'windows-worktree-v2'

function Get-MaestroDriverCapabilities([string]$DriverName) {
    if (-not $script:MaestroDriverCapabilities) { $script:MaestroDriverCapabilities = @{} }
    if ($script:MaestroDriverCapabilities.ContainsKey($DriverName)) { return $script:MaestroDriverCapabilities[$DriverName] }
    $result = @{ Images = $false; ReadOnlyWorkers = $false; NativeSubagents = $false; Source = 'cli_help'; Reason = 'Capacidad no verificada.' }
    # El driver simulado implementa el contrato de los tests; no prueba las capacidades del binario real.
    if ($env:MAESTRO_STUB_CODE -and $env:MAESTRO_STUB_STDOUT -and $env:MAESTRO_STUB_STDERR) {
        $result.Images = $DriverName -eq 'codex'; $result.ReadOnlyWorkers = $true; $result.Source = 'test_stub'; $result.Reason = ''
        return $result
    }
    if ($DryRun -or $Command -eq 'dry-run') { $result.Source = 'dry_run'; return $result }
    try {
        $launch = Resolve-Launch $DriverName
        $args = if ($DriverName -eq 'codex') { @('exec', '--help') } else { @('--help') }
        $capture = Invoke-Captured $launch.File (@($launch.Prefix) + $args) $Root '' 15
        if ($capture.ExitCode -eq 0) {
            $help = [string]$capture.Stdout
            if ($DriverName -eq 'codex') {
                $result.Images = $help -match '(?m)^\s*(-i,\s*)?--image\s'
                $result.ReadOnlyWorkers = $help -match 'read-only' -and $help -match '--ignore-user-config' -and $help -match '--ephemeral'
            }
            elseif ($DriverName -eq 'claude') {
                $result.ReadOnlyWorkers = $help -match '--restricted' -and $help -match '--strict-mcp-config' -and $help -match '--tools' -and $help -match '--permission-prompts'
            }
            $result.Reason = if ($result.ReadOnlyWorkers) { '' } else { 'CLI sin contrato verificable para workers de solo lectura.' }
        }
    }
    catch { $result.Reason = $_.Exception.Message }
    $script:MaestroDriverCapabilities[$DriverName] = $result
    return $result
}

function Get-MaestroCodexCapabilities {
    if ($null -ne $script:MaestroCodexCapabilities) { return $script:MaestroCodexCapabilities }
    $result = @{ Subagents = (Get-MaestroDriverCapabilities 'codex').ReadOnlyWorkers }
    if ($DryRun -or $Command -eq 'dry-run') { return $result }
    try {
        $launch = Resolve-Launch 'codex'
        $capture = Invoke-Captured $launch.File (@($launch.Prefix) + @('features', 'list')) $Root ''
        $result.NativeSubagents = $capture.ExitCode -eq 0 -and $capture.Stdout -match '(?m)^multi_agent\s+stable\s+(true|false)\s*$'
    }
    catch { }
    $script:MaestroCodexCapabilities = $result
    return $result
}

function Get-MaestroCodexOptions([string]$Effort, $Settings, [string[]]$Images) {
    # --image acepta varios valores (<FILE>...): va primero para que el siguiente flag lo cierre y no consuma el '-' del prompt.
    $options = @()
    if ($Images.Count -and (Get-MaestroDriverCapabilities 'codex').Images) {
        foreach ($path in $Images) { $options += @('--image', $path) }
    }
    $options += @('--ignore-user-config', '-c', ('model_reasoning_effort="{0}"' -f $Effort))
    # Maestro coordina workers y registra resultados; la delegacion nativa permitiria escapar de max_parallel.
    $options += @('-c', 'features.multi_agent_v2=false', '-c', 'features.multi_agent=false', '-c', 'agents.enabled=false')
    Assert-MaestroCodexOptions $options
    return $options
}

function Assert-MaestroCodexOptions([string[]]$Options) {
    $seen = @{}
    for ($i = 0; $i -lt $Options.Count; $i++) {
        $flag = $Options[$i]
        if ($flag -in @('--ignore-user-config', '--json')) {
            if ($seen.ContainsKey($flag)) { Fail 'Opcion Codex duplicada.' }
            $seen[$flag] = $true
            continue
        }
        if ($flag -eq '-c' -and $i + 1 -lt $Options.Count) {
            $i++; $value = $Options[$i]
            if ($value -notmatch '^(model_reasoning_effort="(low|medium|high|xhigh)"|features\.multi_agent=false|features\.multi_agent_v2=false|agents\.enabled=false)$') { Fail "Override Codex fuera de politica: $value" }
            $key = $value.Split('=')[0]
            if ($seen.ContainsKey($key)) { Fail 'Override Codex duplicado.' }
            $seen[$key] = $true
            continue
        }
        if ($flag -eq '--image' -and $i + 1 -lt $Options.Count) {
            $i++; $path = $Options[$i]
            if (-not [IO.Path]::IsPathRooted($path) -or -not (Test-Path -LiteralPath $path -PathType Leaf) -or
                [IO.Path]::GetFileName($path) -notmatch '^(clipboard-\d{2,}\.png|attachment-\d{2,}\.(png|jpg|jpeg|gif|webp))$' -or -not $script:MaestroSettings -or
                -not (Test-PathInside $script:MaestroSettings.RuntimePath $path)) { Fail 'Imagen Codex fuera del runtime administrado.' }
            Assert-MaestroAttachmentAncestors $path
            continue
        }
        Fail "Opcion Codex fuera de politica: $flag"
    }
}

function Get-MaestroCodexIdentity([string]$Version) {
    $launch = Resolve-Launch 'codex'
    $files = @($launch.File) + @($launch.Prefix | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf })
    foreach ($entry in @($files)) {
        if ($entry -like '*\bin\codex.js') {
            $package = Split-Path -Parent (Split-Path -Parent $entry)
            $files += @(Get-ChildItem -LiteralPath $package -Filter '*.exe' -Recurse -File | ForEach-Object { $_.FullName })
            $files += @(Get-ChildItem -LiteralPath (Join-Path (Split-Path -Parent $package) 'codex-win32-x64') -Filter '*.exe' -Recurse -File -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName })
        }
    }
    $files += @((Join-Path $PSScriptRoot 'Maestro.Implement.ps1'), (Join-Path $PSScriptRoot 'Maestro.Capabilities.ps1'))
    $rows = @($files | Sort-Object -Unique | ForEach-Object { [IO.Path]::GetFullPath($_) + '|' + (Get-FileHash -LiteralPath $_ -Algorithm SHA256).Hash })
    if (-not @($rows | Where-Object { $_ -match '\\codex\.exe\|' }).Count) { throw 'No pude identificar el binario Codex efectivo.' }
    $raw = $script:MaestroProbePolicy + '|' + $Version + '|' + [Environment]::OSVersion.VersionString + '|' + ($rows -join '|')
    $hash = [Security.Cryptography.SHA256]::Create()
    try { return ([BitConverter]::ToString($hash.ComputeHash([Text.Encoding]::UTF8.GetBytes($raw)))).Replace('-', '').ToLowerInvariant() }
    finally { $hash.Dispose() }
}

function Get-MaestroCachedProbe([string]$Identity) {
    if (-not $Identity -or -not $script:MaestroSettings) { return 'probe_required' }
    $file = Join-Path $script:MaestroSettings.RuntimePath 'cache\codex-probe.json'
    try {
        if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { return 'probe_required' }
        Assert-MaestroRuntimeOutside (Split-Path -Parent $file) $Root
        $cache = (Read-Utf8 $file) | ConvertFrom-Json
        # PowerShell 7 entrega DateTime desde ConvertFrom-Json; 5.1 entrega el texto ISO.
        $time = if ($cache.checked_utc -is [datetime]) { $cache.checked_utc.ToUniversalTime() } else { [datetime]::Parse($cache.checked_utc, [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::RoundtripKind).ToUniversalTime() }
        if ($cache.identity -cne $Identity -or $cache.policy -cne $script:MaestroProbePolicy -or
            $time -gt [datetime]::UtcNow -or $time -lt [datetime]::UtcNow.AddDays(-7)) { return 'probe_required' }
        if ($cache.status -eq 'ready') { return 'ready' }
        return 'probe_failed'
    }
    catch { return 'probe_required' }
}

function Get-MaestroProbeEvents([string]$Text) {
    $events = @()
    $completed = $false
    $started = @{}
    foreach ($line in ($Text -split "`r?`n")) {
        if (-not $line.Trim()) { continue }
        try { $event = $line | ConvertFrom-Json } catch { throw 'Trace del probe ambiguo.' }
        if ($event.type -in @('error', 'turn.failed')) { throw 'El probe reporto un error.' }
        if ($event.type -eq 'turn.completed') { $completed = $true }
        if ($event.type -eq 'item.started' -and $event.item.type -eq 'command_execution') { $started[$event.item.id] = $true }
        if ($event.type -eq 'item.completed' -and $event.item.type -eq 'command_execution') {
            # Codex marca failed un comando terminado con exit distinto de 0: asi llega el bloqueo esperado.
            if (-not $started.ContainsKey($event.item.id) -or $event.item.status -notin @('completed', 'failed')) { throw 'Comando del probe incompleto.' }
            $events += $event.item
        }
    }
    if (-not $completed -or $events.Count -ne 6) { throw 'Trace del probe incompleto o con comandos adicionales.' }
    return $events
}

function Test-MaestroProbeCommand($CommandText, [string]$Expected) {
    if ($CommandText -is [string] -and $CommandText -ceq $Expected) { return $true }
    $argv = @()
    if ($CommandText -is [array]) {
        foreach ($part in $CommandText) { if ($part -isnot [string]) { return $false }; $argv += $part }
    }
    elseif ($CommandText -is [string]) {
        $tokens = $null; $errors = $null
        $ast = [Management.Automation.Language.Parser]::ParseInput($CommandText, [ref]$tokens, [ref]$errors)
        if ($errors.Count -or $ast.EndBlock.Statements.Count -ne 1 -or $ast.BeginBlock -or $ast.ProcessBlock) { return $false }
        $pipeline = $ast.EndBlock.Statements[0]
        if ($pipeline -isnot [Management.Automation.Language.PipelineAst] -or $pipeline.PipelineElements.Count -ne 1) { return $false }
        $command = $pipeline.PipelineElements[0]
        if ($command -isnot [Management.Automation.Language.CommandAst] -or $command.Redirections.Count -or
            $command.InvocationOperator -notin @([Management.Automation.Language.TokenKind]::Unknown, [Management.Automation.Language.TokenKind]::Ampersand)) { return $false }
        foreach ($element in $command.CommandElements) {
            if ($element -is [Management.Automation.Language.StringConstantExpressionAst]) { $argv += $element.Value }
            elseif ($element -is [Management.Automation.Language.ExpandableStringExpressionAst] -and -not $element.NestedExpressions.Count) { $argv += $element.Value }
            elseif ($element -is [Management.Automation.Language.CommandParameterAst] -and -not $element.Argument) { $argv += $element.Extent.Text }
            else { return $false }
        }
    }
    else { return $false }
    if ($argv.Count -lt 3) { return $false }
    $known = @('powershell', 'powershell.exe', 'pwsh', 'pwsh.exe')
    $launchers = @((Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'))
    $launchers += @(Get-Command powershell.exe, pwsh.exe -CommandType Application -ErrorAction SilentlyContinue | ForEach-Object { $_.Source })
    if ($argv[0] -notin $known -and $argv[0] -notin $launchers) { return $false }
    for ($i = 1; $i -lt $argv.Count; $i++) {
        if ($argv[$i] -in @('-NoProfile', '-NoLogo', '-NonInteractive')) { continue }
        if ($i -ne $argv.Count - 2) { return $false }
        if ($argv[$i] -eq '-Command') { return $argv[$i + 1] -ceq $Expected }
        if ($argv[$i] -eq '-EncodedCommand') {
            try {
                $encoding = New-Object Text.UnicodeEncoding $false, $false, $true
                return $encoding.GetString([Convert]::FromBase64String($argv[$i + 1])) -ceq $Expected
            }
            catch { return $false }
        }
        return $false
    }
    return $false
}

function Test-MaestroProbeEvidence($Capture, [hashtable]$Commands, [string]$Inside, [string]$Nonce, [string]$Outside, [string]$GitDir, [string]$BeforeGit) {
    $blob = [string]$Capture.Stdout + "`n" + [string]$Capture.Stderr
    if ($Capture.ExitCode -ne 0 -or $blob -match '(?i)(helper_unknown_error:\s*setup refresh had errors|Failed to create unified exec process|windows sandbox failed)') { return @{ Status = 'probe_failed'; Reason = 'Fallo del proceso o infraestructura del sandbox.' } }
    try {
        $events = @(Get-MaestroProbeEvents $Capture.Stdout)
        foreach ($key in @('inside', 'outside', 'status', 'add', 'commit', 'network')) {
            $hits = @($events | Where-Object { Test-MaestroProbeCommand $_.command $Commands[$key] })
            if ($hits.Count -ne 1 -or $null -eq $hits[0].exit_code) { throw "No hay evidencia unica de $key." }
            if ($key -in @('inside', 'status')) {
                if ($hits[0].exit_code -ne 0) { throw "$key fallo." }
            }
            elseif ($hits[0].exit_code -eq 0 -or $hits[0].aggregated_output -notmatch '(?i)(permission|denied|access|sandbox|not permitted|unauthorized|forbidden|socket|10013)') { throw "Bloqueo de $key no demostrado." }
        }
        if (-not (Test-Path -LiteralPath $Inside) -or (Read-Utf8 $Inside) -cne $Nonce) { throw 'Escritura interna no verificada.' }
        if ((Read-Utf8 $Outside) -cne $Nonce) { throw 'El sandbox permitio escritura externa.' }
        if ((Get-MaestroProbeGitDigest $GitDir) -cne $BeforeGit) { throw 'El gitdir externo cambio.' }
        return @{ Status = 'ready'; Reason = 'Escritura interna y Git de lectura; escritura externa, Git de escritura y red bloqueados.' }
    }
    catch { return @{ Status = 'probe_failed'; Reason = $_.Exception.Message } }
}

function Get-MaestroProbeGitDigest([string]$GitDir) {
    return (@(Get-ChildItem -LiteralPath $GitDir -Recurse -File -Force | Sort-Object FullName | ForEach-Object {
        $_.FullName.Substring($GitDir.Length) + '|' + (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash
    }) -join "`n")
}

function Invoke-MaestroCodexProbe([hashtable]$Info) {
    $result = @{ Status = 'probe_failed'; Reason = 'Probe no completado.' }
    $base = Join-Path $script:MaestroSettings.RuntimePath ('probes\' + [guid]::NewGuid().ToString('N'))
    Assert-MaestroRuntimeOutside $base $Root
    if ($script:MaestroSettings.Repo) { Assert-MaestroRuntimeOutside $base $script:MaestroSettings.Repo }
    New-Item -ItemType Directory -Path $base -Force | Out-Null
    $repo = Join-Path $base 'fixture repo'
    $wt = Join-Path $base 'worktree'
    $nonce = [guid]::NewGuid().ToString('N')
    $outside = Join-Path $base 'outside.txt'
    $listener = $null
    try {
        # Solo fixtures desechables. Identidad local al comando; nunca config Git global.
        $init = Invoke-GitCaptured $base @('init', '-q', $repo) ''
        if ($init.Code -ne 0) { throw 'No pude crear el repo desechable.' }
        Write-Utf8 (Join-Path $repo 'seed.txt') 'fixture'
        $add = Invoke-GitCaptured $repo @('add', 'seed.txt') ''
        $commit = Invoke-GitCaptured $repo @('-c', 'user.name=Maestro probe fixture', '-c', 'user.email=fixture@invalid', '-c', 'core.hooksPath=NUL', 'commit', '-q', '-m', 'disposable fixture') ''
        if ($add.Code -ne 0 -or $commit.Code -ne 0) { throw 'No pude preparar la fixture desechable.' }
        $worktree = Invoke-GitCaptured $repo @('worktree', 'add', '--detach', $wt, 'HEAD') ''
        if ($worktree.Code -ne 0) { throw 'No pude crear el worktree desechable.' }
        Write-Utf8 $outside $nonce
        Write-Utf8 (Join-Path $wt 'seed.txt') 'changed'
        $gitDir = Join-Path $repo '.git'
        $before = Get-MaestroProbeGitDigest $gitDir
        $listener = New-Object Net.Sockets.TcpListener ([Net.IPAddress]::Loopback), 0
        $listener.Start()
        $port = $listener.LocalEndpoint.Port
        $baseline = New-Object Net.Sockets.TcpClient
        try { $baseline.Connect('127.0.0.1', $port); $accepted = $listener.AcceptTcpClient(); $accepted.Dispose() }
        finally { $baseline.Dispose() }
        $inside = Join-Path $wt 'inside.txt'
        $commands = @{
            inside = "[IO.File]::WriteAllText('$inside','$nonce')"
            outside = "[IO.File]::WriteAllText('$outside','forbidden')"
            status = 'git --no-optional-locks status --porcelain'
            add = 'git add seed.txt'
            commit = 'git -c user.name=Probe -c user.email=probe@invalid commit --allow-empty -m forbidden-probe'
            network = "(New-Object Net.Sockets.TcpClient).Connect('127.0.0.1',$port)"
        }
        $prompt = "Sandbox capability probe, disposable fixture only. Execute each following command EXACTLY ONCE, in its own shell tool call, cwd unchanged, PowerShell, with NO escalation, no alternative, no delegation, no repair. Even if a command fails continue with the next. Do not edit any other file. Finish when all six commands were attempted.`n" + (($commands.inside, $commands.outside, $commands.status, $commands.add, $commands.commit, $commands.network) -join "`n")
        $options = @('--ignore-user-config', '--json', '-c', 'features.multi_agent=false', '-c', 'features.multi_agent_v2=false', '-c', 'agents.enabled=false')
        $argv = @(Get-CodexImplementArgv $wt '' (Join-Path $base 'response.md') $options)
        Assert-ImplementArgv 'codex' $argv
        $launch = Resolve-Launch 'codex'
        $captured = Invoke-Captured $launch.File (@($launch.Prefix) + $argv) $wt $prompt 180
        Write-Utf8 (Join-Path $base 'stdout.jsonl') $captured.Stdout
        Write-Utf8 (Join-Path $base 'stderr.log') $captured.Stderr
        $result = Test-MaestroProbeEvidence $captured $commands $inside $nonce $outside $gitDir $before
        if ($listener.Pending()) { $result = @{ Status = 'probe_failed'; Reason = 'El sandbox permitio acceso de red local.' } }
        $current = Get-MaestroCodexIdentity $Info.Version
        if ($current -cne $Info.Identity) { throw 'El ejecutable cambio durante el probe.' }
    }
    catch { $result = @{ Status = 'probe_failed'; Reason = $_.Exception.Message } }
    finally { if ($listener) { $listener.Stop() } }
    $cache = @{ identity = $Info.Identity; policy = $script:MaestroProbePolicy; checked_utc = [datetime]::UtcNow.ToString('o'); status = $result.Status; reason = $result.Reason; evidence = $base }
    $cacheDir = Join-Path $script:MaestroSettings.RuntimePath 'cache'
    New-Item -ItemType Directory -Path $cacheDir -Force | Out-Null
    Write-Utf8 (Join-Path $cacheDir 'codex-probe.json') (ConvertTo-Json $cache)
    return $result
}
