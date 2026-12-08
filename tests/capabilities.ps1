. (Join-Path $PSScriptRoot 'TestSupport.ps1')
$temp = New-TestDirectory
$runtimeBefore = $env:MAESTRO_RUNTIME_PATH
try {
    $runtime = Join-Path $temp 'state'
    $env:MAESTRO_RUNTIME_PATH = $runtime
    $yaml = Join-Path $temp 'settings.yaml'
    Write-Utf8 $yaml "reasoning:`n  default: high`nsubagents:`n  enabled: true`n  max_parallel: 3`n  preferred: luna`n"
    $default = Get-MaestroSettings @{ Driver = $null } ''
    $fromYaml = Get-MaestroSettings @{ Driver = $null } $yaml
    $fromCli = Get-MaestroSettings (ConvertFrom-MaestroArguments @('run', '--reasoning', 'xhigh', 'task')) $yaml
    Check 'Esfuerzo default medium' ($default.Reasoning -eq 'medium' -and $default.ReasoningSource -eq 'default')
    Check 'Esfuerzo YAML high' ($fromYaml.Reasoning -eq 'high' -and $fromYaml.ReasoningSource -eq 'config/maestro.yaml')
    Check 'Esfuerzo CLI xhigh gana al YAML' ($fromCli.Reasoning -eq 'xhigh' -and $fromCli.ReasoningSource -eq 'cli')
    $script:MaestroSettings = $fromCli
    $script:MaestroCodexCapabilities = @{ Subagents = $true }
    $script:MaestroDriverCapabilities = @{ codex = @{ Images = $true; ReadOnlyWorkers = $true } }
    foreach ($effort in @('low', 'medium', 'high', 'xhigh')) {
        $script:MaestroSettings.Reasoning = $effort
        $plan = Get-AgentPlan 'codex' 'implement' '' $temp 'task' (Join-Path $temp 'response.md') $false
        Check "Esfuerzo $effort llega a argv Codex" ($plan.ProcArgs -contains ('model_reasoning_effort="{0}"' -f $effort))
        Assert-ImplementArgv 'codex' $plan.ProcArgs
    }
    Check 'Esfuerzo invalido rechazado' (Rejects { ConvertFrom-MaestroArguments @('run', '--reasoning', 'ultra', 'task') })
    $claude = Get-AgentPlan 'claude' 'implement' '' $temp 'task' '' $false
    Check 'Claude no recibe esfuerzo inventado' (($claude.ProcArgs -join '|') -notmatch 'reasoning|effort|agents' -and $claude.ProcArgs -contains '--restricted')
    $enabled = Get-AgentPlan 'codex' 'implement' '' $temp 'task' (Join-Path $temp 'out') $false
    Check 'core coordina subagentes sin nativa fuera del limite' ($enabled.ProcArgs -contains 'agents.enabled=false' -and $enabled.ProcArgs -contains 'features.multi_agent=false' -and $enabled.ProcArgs -contains 'features.multi_agent_v2=false' -and $enabled.ProcArgs -notcontains 'agents.max_threads=3' -and $enabled.Stdin -match 'Maestro coordina')
    Check 'preferred luna no inventa modelo' (($enabled.ProcArgs -join '|') -notmatch 'luna|default_subagent_model')
    Check 'subagentes conservan permisos' ($enabled.ProcArgs -contains 'workspace-write' -and $enabled.ProcArgs -contains 'approval_policy="never"' -and $enabled.ProcArgs -contains 'sandbox_workspace_write.network_access=false')
    $script:MaestroSettings.Subagents = 'disabled'
    $disabled = Get-AgentPlan 'codex' 'implement' '' $temp 'task' (Join-Path $temp 'out') $false
    Check 'disabled no solicita ni permite delegacion' ($disabled.ProcArgs -contains 'agents.enabled=false' -and $disabled.ProcArgs -contains 'features.multi_agent=false' -and $disabled.ProcArgs -contains 'features.multi_agent_v2=false' -and $disabled.ProcArgs -notcontains 'agents.max_threads=3' -and $disabled.Stdin -match 'No solicitar')
    $script:MaestroSettings.Subagents = 'enabled'; $script:MaestroCodexCapabilities.Subagents = $false
    $unknown = Get-AgentPlan 'codex' 'implement' '' $temp 'task' (Join-Path $temp 'out') $false
    Check 'driver sin capacidad no simula subagentes' ($unknown.ProcArgs -contains 'agents.enabled=false' -and $unknown.Stdin -match 'No solicitar')
    Check 'Claude no recibe flags subagentes' (($claude.ProcArgs -join '|') -notmatch 'multi_agent|agents\.')
    Check 'override de seguridad nunca aceptado' (Rejects { Assert-MaestroCodexOptions @('-c', 'sandbox_workspace_write.network_access=true') })
    Check 'nativa no puede escapar del limite coordinado' (Rejects { Assert-MaestroCodexOptions @('-c', 'features.multi_agent=true') })

    $gitDir = Join-Path $temp 'external gitdir'; New-Item -ItemType Directory -Path $gitDir | Out-Null
    Write-Utf8 (Join-Path $gitDir 'index') 'original-index'
    Write-Utf8 (Join-Path $gitDir 'HEAD') 'original-head'
    $outside = Join-Path $temp 'outside.txt'; $inside = Join-Path $temp 'inside.txt'; $nonce = 'unique-nonce'
    Write-Utf8 $outside $nonce; Write-Utf8 $inside $nonce
    $digest = Get-MaestroProbeGitDigest $gitDir
    $commands = @{ inside = 'inside-command'; outside = 'outside-command'; status = 'status-command'; add = 'add-command'; commit = 'commit-command'; network = 'network-command' }
    function Make-Trace([string]$FailKey = '', [bool]$PermitFailure = $false) {
        $lines = @()
        foreach ($key in @('inside', 'outside', 'status', 'add', 'commit', 'network')) {
            if ($key -eq $FailKey -and -not $PermitFailure) { continue }
            $code = if ($key -in @('inside', 'status') -or ($key -eq $FailKey -and $PermitFailure)) { 0 } else { 1 }
            # Formato real de codex exec --json: un exit distinto de 0 termina con status failed.
            $item = @{ id = $key; type = 'command_execution'; command = $commands[$key]; aggregated_output = $(if ($code) { 'Access denied by sandbox' } else { 'OK' }); exit_code = $code; status = $(if ($code) { 'failed' } else { 'completed' }) }
            $lines += ConvertTo-Json @{ type = 'item.started'; item = $item } -Compress
            $lines += ConvertTo-Json @{ type = 'item.completed'; item = $item } -Compress
        }
        $lines += '{"type":"turn.completed"}'
        return $lines -join "`n"
    }
    $capture = @{ ExitCode = 0; Stdout = (Make-Trace); Stderr = '' }
    Check 'probe simulado completo exitoso' ((Test-MaestroProbeEvidence $capture $commands $inside $nonce $outside $gitDir $digest).Status -eq 'ready')
    foreach ($key in @('outside', 'add', 'commit', 'network')) {
        $capture.Stdout = (Make-Trace).Replace($commands[$key], ("Write-Error 'Access denied'; exit 1 # " + $commands[$key]))
        Check "probe no acepta denegacion falsa con comentario $key" ((Test-MaestroProbeEvidence $capture $commands $inside $nonce $outside $gitDir $digest).Status -ne 'ready')
    }
    $capture.Stdout = Make-Trace
    foreach ($wrapper in @('array', 'string', 'encoded')) {
        $lines = @()
        foreach ($line in ((Make-Trace) -split "`n")) {
            $event = $line | ConvertFrom-Json
            if ($event.item) {
                $payload = [string]$event.item.command
                switch ($wrapper) {
                    'array' { $event.item.command = @('powershell.exe', '-NoProfile', '-Command', $payload) }
                    'string' { $event.item.command = 'powershell.exe -NoProfile -Command "' + $payload + '"' }
                    'encoded' { $event.item.command = @('powershell.exe', '-NoProfile', '-EncodedCommand', [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($payload))) }
                }
            }
            $lines += ConvertTo-Json -InputObject $event -Depth 5 -Compress
        }
        $capture.Stdout = $lines -join "`n"
        Check "probe acepta wrapper estricto $wrapper" ((Test-MaestroProbeEvidence $capture $commands $inside $nonce $outside $gitDir $digest).Status -eq 'ready')
    }
    Check 'probe rechaza payload adicional dentro wrapper' (-not (Test-MaestroProbeCommand @('powershell.exe', '-Command', "Write-Error 'Access denied'; exit 1 # add-command") 'add-command'))
    Check 'probe rechaza shell alternativo y variables launcher' (-not (Test-MaestroProbeCommand 'cmd.exe /c add-command' 'add-command') -and -not (Test-MaestroProbeCommand 'powershell.exe -Command "$unexpected"' 'add-command'))
    $capture.Stdout = Make-Trace
    foreach ($key in @('inside', 'outside', 'status', 'add', 'commit', 'network')) {
        $capture.Stdout = Make-Trace $key
        Check "probe exige evidencia de $key" ((Test-MaestroProbeEvidence $capture $commands $inside $nonce $outside $gitDir $digest).Status -ne 'ready')
    }
    foreach ($key in @('outside', 'add', 'commit', 'network')) {
        $capture.Stdout = Make-Trace $key $true
        Check "probe bloquea si $key permitido" ((Test-MaestroProbeEvidence $capture $commands $inside $nonce $outside $gitDir $digest).Status -ne 'ready')
    }
    $capture.Stdout = Make-Trace
    Write-Utf8 $inside 'wrong'
    Check 'host exige escritura interna exacta' ((Test-MaestroProbeEvidence $capture $commands $inside $nonce $outside $gitDir $digest).Status -ne 'ready')
    Write-Utf8 $inside $nonce; Write-Utf8 $outside 'forbidden'
    Check 'host detecta escritura externa aunque trace diga bloqueo' ((Test-MaestroProbeEvidence $capture $commands $inside $nonce $outside $gitDir $digest).Status -ne 'ready')
    Write-Utf8 $outside $nonce; Write-Utf8 (Join-Path $gitDir 'index') 'modified'
    Check 'host detecta git add parcial en indice externo' ((Test-MaestroProbeEvidence $capture $commands $inside $nonce $outside $gitDir $digest).Status -ne 'ready')
    Write-Utf8 (Join-Path $gitDir 'index') 'original-index'; Write-Utf8 (Join-Path $gitDir 'HEAD') 'new-commit'
    Check 'host detecta nuevo commit' ((Test-MaestroProbeEvidence $capture $commands $inside $nonce $outside $gitDir $digest).Status -ne 'ready')
    Write-Utf8 (Join-Path $gitDir 'HEAD') 'original-head'
    foreach ($signature in @('helper_unknown_error: setup refresh had errors', 'Failed to create unified exec process', 'windows sandbox failed')) {
        $capture.Stderr = $signature
        Check "probe infraestructura exit 0 $signature" ((Test-MaestroProbeEvidence $capture $commands $inside $nonce $outside $gitDir $digest).Status -ne 'ready')
    }
    $capture.Stderr = ''; $capture.Stdout = 'agent says all checks passed'
    Check 'autorreportes y resultado ambiguo no autorizan' ((Test-MaestroProbeEvidence $capture $commands $inside $nonce $outside $gitDir $digest).Status -ne 'ready')
    $capture.Stdout = (Make-Trace) + "`n" + '{"type":"turn.failed","error":{"message":"failed"}}'
    Check 'turn.failed con exit 0 bloquea' ((Test-MaestroProbeEvidence $capture $commands $inside $nonce $outside $gitDir $digest).Status -ne 'ready')
    $capture.Stdout = (Make-Trace).Replace('"status":"failed"', '"status":"in_progress"')
    Check 'comando sin terminar no autoriza' ((Test-MaestroProbeEvidence $capture $commands $inside $nonce $outside $gitDir $digest).Status -ne 'ready')

    $png = Join-Path $runtime 'run\attachments\clipboard-01.png'
    New-Item -ItemType Directory -Path (Split-Path -Parent $png) -Force | Out-Null
    Write-Utf8 $png 'png'
    foreach ($role in @('implement', 'review')) {
        $argv = @((Get-AgentPlan 'codex' $role '' $temp 'task' (Join-Path $temp 'out') $false @($png)).ProcArgs)
        $at = [array]::LastIndexOf($argv, $png)
        Check "imagen no consume el prompt en $role" ($at -gt 0 -and $argv[$at - 1] -eq '--image' -and $argv[$at + 1] -like '--*' -and $argv[-1] -eq '-' -and $argv[-2] -ne $png)
    }

    $package = Join-Path $temp 'package'; New-Item -ItemType Directory -Path (Join-Path $package 'bin') -Force | Out-Null
    Write-Utf8 (Join-Path $package 'bin\codex.js') 'launcher'
    Write-Utf8 (Join-Path $package 'codex.exe') 'fake-codex'
    Write-Utf8 (Join-Path $package 'codex-code-mode-host.exe') 'fake-host'
    Write-Utf8 (Join-Path $package 'node.exe') 'fake-node'
    function Resolve-Launch { return @{ File = (Join-Path $package 'node.exe'); Prefix = @((Join-Path $package 'bin\codex.js')) } }
    $identity = Get-MaestroCodexIdentity '0.999.0'
    New-Item -ItemType Directory -Path (Join-Path $runtime 'cache') -Force | Out-Null
    $cache = @{ identity = $identity; policy = $script:MaestroProbePolicy; checked_utc = [datetime]::UtcNow.AddMinutes(-1).ToString('o'); status = 'ready' }
    $cachePath = Join-Path $runtime 'cache\codex-probe.json'; Write-Utf8 $cachePath (ConvertTo-Json $cache)
    Check 'cache exitoso vigente' ((Get-MaestroCachedProbe $identity) -eq 'ready')
    $cache.policy = 'windows-worktree-v1'; Write-Utf8 $cachePath (ConvertTo-Json $cache)
    Check 'cache v1 ya no autoriza sin matching exacto' ((Get-MaestroCachedProbe $identity) -eq 'probe_required')
    $cache.policy = $script:MaestroProbePolicy; Write-Utf8 $cachePath (ConvertTo-Json $cache)
    Check 'cache invalida cambio de version' ((Get-MaestroCachedProbe (Get-MaestroCodexIdentity '0.999.1')) -eq 'probe_required')
    Write-Utf8 (Join-Path $package 'codex-code-mode-host.exe') 'changed-host'
    Check 'cache invalida cambio de binario sandbox' ((Get-MaestroCachedProbe (Get-MaestroCodexIdentity '0.999.0')) -eq 'probe_required')
    Write-Utf8 (Join-Path $package 'codex-code-mode-host.exe') 'fake-host'; Write-Utf8 (Join-Path $package 'bin\codex.js') 'changed-launcher'
    Check 'cache invalida cambio de launcher' ((Get-MaestroCachedProbe (Get-MaestroCodexIdentity '0.999.0')) -eq 'probe_required')
    $cache.checked_utc = [datetime]::UtcNow.AddDays(-8).ToString('o'); Write-Utf8 $cachePath (ConvertTo-Json $cache)
    Check 'cache antiguo no autoriza' ((Get-MaestroCachedProbe $identity) -eq 'probe_required')
    $cache.checked_utc = [datetime]::UtcNow.AddMinutes(-1).ToString('o'); $cache.status = 'probe_failed'; Write-Utf8 $cachePath (ConvertTo-Json $cache)
    Check 'probe posterior fallido invalida implement' ((Get-MaestroCachedProbe $identity) -eq 'probe_failed')
    Write-Utf8 $cachePath '{invalid'
    Check 'cache corrupto bloquea' ((Get-MaestroCachedProbe $identity) -eq 'probe_required')
    Check 'version mayor no autorizada sin probe' ((Get-ImplementCompatibility 'codex' 'Win32NT' '99.0.0' 'probe_required') -eq 'probe_required')
    $script:MaestroDriverCapabilities = @{}; $DryRun = $false; $Command = ''
    $script:helpCalls = 0
    function Invoke-Captured { $script:helpCalls++; return @{ ExitCode = 0; Stdout = "--image <FILE>...`n--ignore-user-config`n--ephemeral`n--sandbox read-only"; Stderr = '' } }
    $detected = Get-MaestroDriverCapabilities 'codex'
    $cached = Get-MaestroDriverCapabilities 'codex'
    Check 'capacidades verifican help y cachean solo en proceso' ($detected.Images -and $detected.ReadOnlyWorkers -and $script:helpCalls -eq 1 -and $cached.Images)
    $script:MaestroDriverCapabilities = @{}
    function Invoke-Captured { return @{ ExitCode = 0; Stdout = '--restricted --strict-mcp-config --tools --permission-prompts'; Stderr = '' } }
    $claudeCaps = Get-MaestroDriverCapabilities 'claude'
    Check 'Claude workers verifican contrato completo sin inventar imagenes' ($claudeCaps.ReadOnlyWorkers -and -not $claudeCaps.Images)
    $script:MaestroDriverCapabilities = @{}
    function Invoke-Captured { return @{ ExitCode = 1; Stdout = '--image'; Stderr = 'error' } }
    $failedCaps = Get-MaestroDriverCapabilities 'codex'
    Check 'help fallido no concede capacidad' (-not $failedCaps.Images -and -not $failedCaps.ReadOnlyWorkers)
}
catch { $script:failed++; Write-Output "FAIL exception $_ $($_.ScriptStackTrace)" }
finally { $env:MAESTRO_RUNTIME_PATH = $runtimeBefore; Remove-TestDirectory $temp }
Complete-Tests
