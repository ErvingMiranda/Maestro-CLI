# Nucleo compartido. Cargar este modulo no ejecuta comandos ni abre interfaces.
$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
$script:Utf8 = New-Object System.Text.UTF8Encoding $false
function Fail {
    param([string]$Message, [int]$Code = 2)
    $failure = New-Object System.InvalidOperationException $Message
    $failure.Data['MaestroExitCode'] = $Code
    throw $failure
}

function Read-Utf8([string]$Path) {
    # Lectura compartida: un observador (TUI o GUI) nunca bloquea al proceso que escribe el mismo archivo.
    $stream = New-Object System.IO.FileStream($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, ([System.IO.FileShare]::ReadWrite -bor [System.IO.FileShare]::Delete))
    try { return (New-Object System.IO.StreamReader($stream, $script:Utf8, $true)).ReadToEnd() }
    finally { $stream.Dispose() }
}

function Write-Utf8([string]$Path, [string]$Text) {
    if ($null -eq $Text) { $Text = '' }
    [System.IO.File]::WriteAllText($Path, $Text, $script:Utf8)
}

function Format-Arg {
    param([string]$Text)
    if ($Text -match '[\s"]') {
        return '"' + ($Text -replace '"', '`"') + '"'
    }
    return $Text
}

function ConvertTo-WinArg {
    param([string]$Text)
    if ($null -eq $Text -or $Text.Length -eq 0) { return '""' }
    if ($Text -notmatch '[\s"]') { return $Text }
    $sb = New-Object System.Text.StringBuilder
    $bsChar = [char]92
    $qChar = [char]34
    [void]$sb.Append($qChar)
    $bs = 0
    foreach ($ch in $Text.ToCharArray()) {
        if ($ch -eq $bsChar) { $bs++; continue }
        if ($ch -eq $qChar) {
            [void]$sb.Append($bsChar, (2 * $bs + 1))
            [void]$sb.Append($qChar)
            $bs = 0
            continue
        }
        if ($bs -gt 0) { [void]$sb.Append($bsChar, $bs); $bs = 0 }
        [void]$sb.Append($ch)
    }
    if ($bs -gt 0) { [void]$sb.Append($bsChar, (2 * $bs)) }
    [void]$sb.Append($qChar)
    return $sb.ToString()
}

function Format-Command {
    param([string]$Exe, [string[]]$Argv)
    $parts = @($Exe) + @($Argv)
    return (($parts | ForEach-Object { Format-Arg $_ }) -join ' ')
}

function Protect-Placeholder([string]$Text) {
    if ($null -eq $Text) { return '' }
    return $Text.Replace('{{', '{ {')
}

function Protect-TemplateValue([string]$Text) {
    return (Protect-Placeholder $Text).Replace('```', "'''")
}

function Expand-Template([string]$Path, [hashtable]$Map) {
    $text = Read-Utf8 $Path
    foreach ($key in @($Map.Keys)) {
        $text = $text.Replace([string]$key, [string]$Map[$key])
    }
    $left = [regex]::Match($text, '\{\{[A-Z0-9_]+\}\}')
    if ($left.Success) { Fail "Plantilla sin rellenar: $($left.Value)" }
    return $text
}

function Get-MdSection([string]$Text, [string]$Heading) {
    if (-not $Text) { return '' }
    $esc = [regex]::Escape($Heading)
    $pattern = "(?ms)^#{1,3}\s+$esc\s*\r?\n(.*?)(?=^#{1,3}\s+|\z)"
    $match = [regex]::Match($Text, $pattern)
    if ($match.Success) { return $match.Groups[1].Value.Trim() }
    return ''
}

function Get-ClaudeModel([string]$RoleName, [string]$Explicit) {
    if ($Explicit) { return $Explicit }
    if ($script:MaestroSettings -and $script:MaestroSettings.ClaudeModels -and $script:MaestroSettings.ClaudeModels.ContainsKey($RoleName)) {
        $alias = [string]$script:MaestroSettings.ClaudeModels[$RoleName]
        if ($alias) { return $alias }
    }
    switch ($RoleName) {
        'implement' { return 'sonnet' }
        'explore' { return 'haiku' }
        default { return 'opus' }
    }
}

function Get-OtherFamily([string]$Name) {
    if ($Name -eq 'claude') { return 'codex' }
    return 'claude'
}

function Assert-Parser {
    $sample = "# Decisiones propuestas`r`nhacer A`r`n`r`n# Evidencia citada`r`nfile.txt`r`n"
    $decisions = Get-MdSection $sample 'Decisiones propuestas'
    $evidence = Get-MdSection $sample 'Evidencia citada'
    if ($decisions -ne 'hacer A') { Fail "parser de secciones roto: [$decisions]" }
    if ($evidence -ne 'file.txt') { Fail "parser de evidencia roto: [$evidence]" }
    $quoted = ConvertTo-WinArg 'C:\My Repo'
    if ($quoted -ne '"C:\My Repo"') { Fail "quote roto: [$quoted]" }
    if ((ConvertTo-WinArg 'plain') -ne 'plain') { Fail 'quote plain roto' }
    $quotedHi = ConvertTo-WinArg 'say "hi"'
    if ($quotedHi -ne '"say \"hi\""') { Fail "quote comillas roto: [$quotedHi]" }
    foreach ($hit in @(
            'You have hit your usage limit',
            "You've hit your usage limit",
            "You've hit your limit",
            'usage limit',
            'rate limit',
            'quota',
            'cuota',
            'Too Many Requests',
            '429',
            'You hit your spend cap'
        )) {
        if (-not (Test-UsageLimitText $hit)) { Fail "detector de cuota roto: $hit" }
    }
    if (Test-UsageLimitText 'el repositorio esta limpio') { Fail 'detector de cuota con falso positivo' }
    if (Test-UsageLimitText 'build 4290') { Fail 'detector de cuota con falso positivo' }
}

function Assert-ReadOnlyArgv([string[]]$Argv) {
    $banned = @(
        '--full-auto',
        '--dangerously-bypass-approvals-and-sandbox',
        '--dangerously-bypass-hook-trust',
        '--dangerously-skip-permissions',
        '--allow-dangerously-skip-permissions',
        '--add-dir',
        '--force',
        '--worktree',
        '--approve-for-me',
        'workspace-write',
        'danger-full-access',
        'bypassPermissions',
        'acceptEdits'
    )
    foreach ($arg in $Argv) {
        if ($banned -contains $arg) { Fail "Comando bloqueado por politica de solo lectura: $arg" }
    }
}

function Test-UsageLimitText([string]$Text) {
    if (-not $Text) { return $false }
    # spend cap: texto real de Codex cuando el tope es de gasto, no "usage limit".
    return $Text -match '(?i)(rate\s*limit|usage\s*limit|hit your (usage |rate )?limit|quota|cuota|too many requests|spend cap|\b429\b)'
}

function Test-InfrastructureFailureText([string]$Text) {
    if (-not $Text) { return $false }
    # Inicio de error/log o valor JSON; una explicacion que cite la firma no es un fallo.
    $signature = '(?:helper_unknown_error:\s*setup refresh had errors\b|Failed to create unified exec process\b|windows sandbox failed\b)'
    return $Text -match ('(?im)^\s*(?:(?:\d{4}-\d{2}-\d{2}T\S+\s+)?(?:ERROR\b|FATAL\b|Error:)\s*[^\r\n]*?)?' + $signature) -or
        $Text -match ('(?i)"(?:error|message|result)"\s*:\s*"(?:Error:\s*)?' + $signature)
}

function Get-AgentOutcomeStatus([int]$ExitCode, [string]$OutputText, [bool]$RepoChanged) {
    if ($ExitCode -ne 0 -and (Test-UsageLimitText $OutputText)) { return 'blocked_by_usage_limit' }
    if (Test-InfrastructureFailureText $OutputText) { return 'failed_infrastructure' }
    if ($ExitCode -ne 0 -or $RepoChanged) { return 'failed' }
    return 'completed'
}

function Write-UsageLimitNotice([string]$DriverName) {
    $who = Format-MaestroDriver $DriverName
    Write-Output "[!!] $who esta limitado por cuota. No es un fallo de Maestro."
    Write-Output '     No se reintenta automaticamente.'
}

function Remove-SensitiveLines([string]$Text) {
    if (-not $Text) { return '' }
    $skip = '(?i)(input[_\s-]?tokens?|output[_\s-]?tokens?|cached[_\s-]?tokens?|tokens?\s+used|token\s+usage|api[_-]?key|authorization\s*:|set-cookie|BEGIN [A-Z ]*PRIVATE|session id\s*:)'
    $kept = New-Object System.Collections.Generic.List[string]
    foreach ($line in ($Text -split "`r?`n")) {
        if ($line -match $skip) { continue }
        $kept.Add($line)
    }
    return ($kept.ToArray() -join "`n")
}

function Get-ResolvedModel([string]$Text) {
    if (-not $Text) { return $null }
    $clean = [regex]::Replace($Text, ([char]27 + '\[[0-9;]*[A-Za-z]'), '')
    $match = [regex]::Match($clean, '(?m)^\s*model\s*:\s*([A-Za-z0-9_.:-]+)\s*$')
    if ($match.Success) {
        $id = $match.Groups[1].Value
        if ($id -ne 'auto' -and $id -ne 'null' -and $id -ne 'default' -and $id -ne 'none') { return $id }
    }
    $json = [regex]::Match($clean, '"model"\s*:\s*"([A-Za-z0-9_.:-]+)"')
    if ($json.Success) {
        $id = $json.Groups[1].Value
        if ($id -ne 'auto' -and $id -ne 'null' -and $id -ne 'default') { return $id }
    }
    return $null
}

function Format-Meta([hashtable]$Bag, [string[]]$Keys) {
    $lines = New-Object System.Collections.Generic.List[string]
    foreach ($key in $Keys) {
        if (-not $Bag.ContainsKey($key)) { continue }
        $value = $Bag[$key]
        if ($null -eq $value) { $lines.Add("${key}: null"); continue }
        if ($value -is [bool]) {
            if ($value) { $lines.Add("${key}: true") } else { $lines.Add("${key}: false") }
            continue
        }
        if ($value -is [int] -or $value -is [long]) { $lines.Add("${key}: $value"); continue }
        $text = [string]$value
        if ($text -match "`n|`r") {
            $lines.Add("${key}: |")
            foreach ($line in ($text -split "`r?`n")) { $lines.Add("  $line") }
            continue
        }
        $lines.Add("${key}: '" + ($text.Replace("'", "''")) + "'")
    }
    return ($lines.ToArray() -join "`n") + "`n"
}

function Read-YamlScalar([string]$Path, [string]$Key) {
    $raw = Read-Utf8 $Path
    $match = [regex]::Match($raw, "(?m)^$([regex]::Escape($Key)):\s*(.*)$")
    if (-not $match.Success) { return '' }
    $value = $match.Groups[1].Value.Trim()
    if ($value -eq 'null' -or $value -eq "''" -or $value -eq '""') { return '' }
    if ($value.Length -ge 2 -and $value.StartsWith("'") -and $value.EndsWith("'")) {
        return $value.Substring(1, $value.Length - 2).Replace("''", "'")
    }
    return $value
}

function Invoke-Git([string]$RepoPath, [string[]]$GitArgs) {
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    $out = @(& git --no-optional-locks -C $RepoPath @GitArgs 2>$null)
    $code = $LASTEXITCODE
    $ErrorActionPreference = $prev
    $lines = @($out | ForEach-Object { "$_" } | Where-Object { $_ -ne '' })
    return @{ Lines = $lines; Code = $code }
}

function Test-GitRepo([string]$Path) {
    $result = Invoke-Git $Path @('rev-parse', '--is-inside-work-tree')
    return ($result.Code -eq 0)
}

function Get-RepoSnapshot([string]$RepoPath) {
    $branchResult = Invoke-Git $RepoPath @('rev-parse', '--abbrev-ref', 'HEAD')
    $headResult = Invoke-Git $RepoPath @('rev-parse', 'HEAD')
    $statusResult = Invoke-Git $RepoPath @('status', '--porcelain')
    $branch = if ($branchResult.Lines.Count -gt 0) { [string]$branchResult.Lines[0] } else { '(desconocida)' }
    if ($headResult.Code -eq 0 -and $headResult.Lines.Count -gt 0) {
        $head = [string]$headResult.Lines[0]
    }
    else {
        $head = '(sin commits)'
    }
    $clean = ($statusResult.Code -eq 0 -and $statusResult.Lines.Count -eq 0)
    $lines = @($statusResult.Lines)
    if ($clean) {
        $shown = '(limpio)'
    }
    else {
        $extra = $lines.Count
        if ($extra -gt 200) {
            $lines = @($lines[0..199]) + "... truncado, 200 de $extra"
        }
        $shown = ($lines -join "`n")
    }
    return @{
        Branch    = $branch
        Head      = $head
        Clean     = [bool]$clean
        Status    = (Protect-TemplateValue $shown)
        Porcelain = (($statusResult.Lines) -join "`n")
    }
}

function Test-PathInside([string]$Parent, [string]$Child) {
    $parentFull = [System.IO.Path]::GetFullPath($Parent).TrimEnd('\', '/')
    $childFull = [System.IO.Path]::GetFullPath($Child).TrimEnd('\', '/')
    if ($childFull.Equals($parentFull, [System.StringComparison]::OrdinalIgnoreCase)) { return $true }
    return $childFull.StartsWith($parentFull + '\', [System.StringComparison]::OrdinalIgnoreCase)
}

function Get-SafeRepoName([string]$RepoPath) {
    $base = [System.IO.Path]::GetFileName($RepoPath.TrimEnd('\', '/'))
    $safe = ($base -replace '[^A-Za-z0-9._-]', '_')
    if (-not $safe) { return 'repo' }
    return $safe
}

function Get-ClaudeArgv([string]$ModelName) {
    # --output-format json esta en claude --help (2.1). El result cita el plan;
    # el texto largo sigue en ~/.claude/plans y se copia solo si esta ejecucion lo nombra.
    return @(
        '--print',
        '--output-format', 'json',
        '--permission-mode', 'plan',
        '--permission-prompts', 'none',
        '--no-session-persistence',
        '--disallowedTools', 'Agent,Task',
        '--model', $ModelName
    )
}

function Get-CodexArgv([string]$RepoPath, [string]$ModelName, [string]$OutputFile, [bool]$SkipGit) {
    $argv = @('exec', '--ephemeral', '-s', 'read-only', '-C', $RepoPath, '--color', 'never')
    if ($OutputFile) { $argv += @('-o', $OutputFile) }
    if ($ModelName) { $argv += @('-m', $ModelName) }
    if ($SkipGit) { $argv += '--skip-git-repo-check' }
    $argv += '-'
    return $argv
}

function Resolve-Launch([string]$Name) {
    if ($env:MAESTRO_STUB_CODE -and $env:MAESTRO_STUB_STDOUT -and $env:MAESTRO_STUB_STDERR) {
        return @{ File = 'maestro-agent-stub'; Prefix = @() }
    }
    $cmd = Get-Command $Name -ErrorAction SilentlyContinue
    if (-not $cmd) { Fail "No esta en PATH: $Name" }
    $source = $cmd.Source
    if ($source -like '*.exe') { return @{ File = $source; Prefix = @() } }
    $dir = Split-Path -Parent $source
    if ($Name -eq 'codex') {
        $js = Join-Path $dir 'node_modules\@openai\codex\bin\codex.js'
        $nodeCmd = Get-Command node.exe -ErrorAction SilentlyContinue
        if (-not $nodeCmd) { $nodeCmd = Get-Command node -ErrorAction SilentlyContinue }
        if ((Test-Path -LiteralPath $js) -and $nodeCmd -and ($nodeCmd.Source -like '*.exe')) {
            return @{ File = $nodeCmd.Source; Prefix = @($js) }
        }
    }
    $bat = Join-Path $dir ($Name + '.cmd')
    if (Test-Path -LiteralPath $bat) {
        return @{ File = $env:ComSpec; Prefix = @('/d', '/c', $bat) }
    }
    Fail "No se puede lanzar $Name ($source)"
}

function Start-MaestroStubAction([string]$Action, [string]$WorkingDirectory) {
    $exe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $exe
    $psi.Arguments = '-NoProfile -File ' + (ConvertTo-WinArg $Action) + ' ' + (ConvertTo-WinArg $WorkingDirectory)
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    if ($WorkingDirectory) { $psi.WorkingDirectory = $WorkingDirectory }
    $proc = New-Object System.Diagnostics.Process
    $proc.StartInfo = $psi
    [void]$proc.Start()
    [void]$proc.WaitForExit()
    $code = $proc.ExitCode
    $proc.Dispose()
    return $code
}

function Get-MaestroStubCapture([string[]]$Arguments, [string]$WorkingDirectory) {
    $isVersion = $false
    foreach ($arg in @($Arguments)) { if ($arg -eq '--version') { $isVersion = $true } }
    if ($isVersion -and $env:MAESTRO_STUB_VERSION_STDOUT) {
        return @{ ExitCode = 0; Stdout = (Read-Utf8 $env:MAESTRO_STUB_VERSION_STDOUT); Stderr = ''; Interrupted = $false }
    }
    # --version y features list solo consultan el CLI y corren en la raiz de Maestro: nunca la accion del agente.
    $isQuery = $isVersion -or (@($Arguments) -contains 'features')
    if (-not $isQuery -and $env:MAESTRO_STUB_ACTION) {
        $actionCode = Start-MaestroStubAction $env:MAESTRO_STUB_ACTION $WorkingDirectory
        if ($actionCode -ne 0) {
            return @{ ExitCode = $actionCode; Stdout = ''; Stderr = "stub action fallo ($actionCode)"; Interrupted = $false }
        }
    }
    $stdout = Read-Utf8 $env:MAESTRO_STUB_STDOUT
    $stderr = Read-Utf8 $env:MAESTRO_STUB_STDERR
    $interrupted = (-not $isQuery -and $env:MAESTRO_STUB_INTERRUPT -eq '1')
    $code = if ($interrupted) { 1 } else { [int]$env:MAESTRO_STUB_CODE }
    return @{ ExitCode = $code; Stdout = $stdout; Stderr = $stderr; Interrupted = $interrupted }
}

function Invoke-Captured {
    param(
        [string]$File,
        [string[]]$Arguments,
        [string]$WorkingDirectory,
        [string]$StdinText,
        [int]$TimeoutSec = 0
    )
    # ponytail: MAESTRO_STUB_* sustituye al CLI en las pruebas. No llama al proceso.
    if ($env:MAESTRO_STUB_CODE -and $env:MAESTRO_STUB_STDOUT -and $env:MAESTRO_STUB_STDERR) {
        return (Get-MaestroStubCapture $Arguments $WorkingDirectory)
    }
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $File
    $psi.WorkingDirectory = $WorkingDirectory
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.RedirectStandardInput = $true
    $psi.CreateNoWindow = $true
    $psi.StandardOutputEncoding = $script:Utf8
    $psi.StandardErrorEncoding = $script:Utf8
    $quoted = foreach ($arg in $Arguments) { ConvertTo-WinArg $arg }
    $psi.Arguments = $quoted -join ' '
    $proc = New-Object System.Diagnostics.Process
    $proc.StartInfo = $psi
    try {
        if (-not $proc.Start()) { Fail "No pude arrancar: $File" }
        $outTask = $proc.StandardOutput.ReadToEndAsync()
        $errTask = $proc.StandardError.ReadToEndAsync()
        $writer = New-Object System.IO.StreamWriter($proc.StandardInput.BaseStream, $script:Utf8)
        if ($null -ne $StdinText) { $writer.Write($StdinText) }
        $writer.Close()
        if ($TimeoutSec -gt 0 -and -not $proc.WaitForExit($TimeoutSec * 1000)) {
            $killer = New-Object Diagnostics.ProcessStartInfo
            $killer.FileName = Join-Path $env:SystemRoot 'System32\taskkill.exe'
            $killer.Arguments = "/PID $($proc.Id) /T /F"
            $killer.UseShellExecute = $false
            $killer.CreateNoWindow = $true
            $kill = [Diagnostics.Process]::Start($killer)
            [void]$kill.WaitForExit(5000)
            $kill.Dispose()
            return @{ ExitCode = 1; Stdout = ''; Stderr = 'El proceso excedio el tiempo permitido.' }
        }
        [void]$proc.WaitForExit()
        $stdout = $outTask.Result
        $stderr = $errTask.Result
        [void]$proc.WaitForExit()
        $code = $proc.ExitCode
    }
    catch {
        return @{ ExitCode = 1; Stdout = ''; Stderr = [string]$_.Exception.Message }
    }
    finally {
        if ($proc) { $proc.Dispose() }
    }
    return @{ ExitCode = $code; Stdout = $stdout; Stderr = $stderr }
}

function New-HandoffText([hashtable]$Fields) {
    $reviewTask = (Read-Utf8 (Join-Path $Root 'prompts\reviewer.md')).Trim()
    $map = @{
        '{{DATE}}'         = [string]$Fields.Date
        '{{DRIVER}}'       = [string]$Fields.Driver
        '{{ROLE}}'         = [string]$Fields.Role
        '{{MODEL}}'        = [string]$Fields.Model
        '{{GOAL}}'         = (Protect-Placeholder ([string]$Fields.Goal))
        '{{REPO}}'         = [string]$Fields.Repo
        '{{BRANCH}}'       = [string]$Fields.Branch
        '{{HEAD}}'         = [string]$Fields.Head
        '{{STATUS}}'       = [string]$Fields.Status
        '{{RESTRICTIONS}}' = (Protect-Placeholder ([string]$Fields.Restrictions))
        '{{DECISIONS}}'    = (Protect-Placeholder ([string]$Fields.Decisions))
        '{{EVIDENCE}}'     = (Protect-Placeholder ([string]$Fields.Evidence))
        '{{RISKS}}'        = (Protect-Placeholder ([string]$Fields.Risks))
        '{{QUESTIONS}}'    = (Protect-Placeholder ([string]$Fields.Questions))
        '{{RESPONSE}}'     = (Protect-Placeholder ([string]$Fields.Response))
        '{{REVIEW_TASK}}'  = $reviewTask
    }
    return Expand-Template (Join-Path $Root 'prompts\handoff.md') $map
}

function New-RunPrompt([hashtable]$Fields) {
    $map = @{
        '{{GOAL}}'       = (Protect-Placeholder ([string]$Fields.Goal))
        '{{REPO}}'       = [string]$Fields.Repo
        '{{BRANCH}}'     = [string]$Fields.Branch
        '{{HEAD}}'       = [string]$Fields.Head
        '{{STATUS}}'     = [string]$Fields.Status
        '{{ROLE}}'       = [string]$Fields.Role
        '{{MODEL}}'      = [string]$Fields.Model
        '{{DIRTY_NOTE}}' = [string]$Fields.DirtyNote
    }
    return (Expand-Template (Join-Path $Root 'prompts\run.md') $map).Trim() + "`n"
}

function Get-AgentPlan {
    param(
        [string]$DriverName,
        [string]$RoleName,
        [string]$ExplicitModel,
        [string]$RepoPath,
        [string]$Prompt,
        [string]$OutputFile,
        [bool]$SkipGit,
        [string[]]$Images = @()
    )
    $Prompt += "`nMaestro coordina los subagentes y entrega sus resultados en el contexto. No solicitar ni usar delegacion nativa adicional. Produce una unica conclusion y conserva las restricciones de este rol.`n"
    if ($DriverName -eq 'claude') {
        $requested = Get-ClaudeModel $RoleName $ExplicitModel
        if ($RoleName -eq 'implement') {
            $argv = Get-ClaudeImplementArgv $requested
            Assert-ImplementArgv $DriverName $argv
        }
        else {
            $argv = Get-ClaudeArgv $requested
            Assert-ReadOnlyArgv $argv
        }
        return @{
            Requested = $requested
            PromptVia = 'stdin'
            Display   = (Format-Command 'claude' $argv)
            File      = $null
            ProcArgs  = $argv
            Stdin     = $Prompt
        }
    }
    $fallback = 'auto'
    if ($script:MaestroSettings -and $script:MaestroSettings.OpenAiModel) {
        $fallback = [string]$script:MaestroSettings.OpenAiModel
        if (-not $fallback) { $fallback = 'auto' }
    }
    $requested = if ($ExplicitModel) { $ExplicitModel } else { $fallback }
    $passModel = if ($ExplicitModel) { $ExplicitModel } elseif ($fallback -ne 'auto') { $fallback } else { '' }
    $effort = if ($script:MaestroSettings) { $script:MaestroSettings.Reasoning } else { 'medium' }
    $options = @(Get-MaestroCodexOptions $effort $script:MaestroSettings $Images)
    if ($RoleName -eq 'implement') {
        $argv = Get-CodexImplementArgv $RepoPath $passModel $OutputFile $options
        Assert-ImplementArgv $DriverName $argv
    }
    else {
        $argv = Get-CodexArgv $RepoPath $passModel $OutputFile $SkipGit
        $argv = @($argv[0..($argv.Count - 2)]) + $options + '-'
        Assert-ReadOnlyArgv $argv
    }
    return @{
        Requested = $requested
        PromptVia = 'stdin'
        Display   = (Format-Command 'codex' $argv)
        File      = $null
        ProcArgs  = $argv
        Stdin     = $Prompt
    }
}

function Format-Duration([System.Diagnostics.Stopwatch]$Watch) {
    return ([string]::Format(
            [System.Globalization.CultureInfo]::InvariantCulture,
            '{0:0.0}s',
            $Watch.Elapsed.TotalSeconds))
}

. (Join-Path $PSScriptRoot 'Maestro.Cli.ps1')

. (Join-Path $PSScriptRoot 'Maestro.Runtime.ps1')

. (Join-Path $PSScriptRoot 'Maestro.Attachments.ps1')

. (Join-Path $PSScriptRoot 'Maestro.Capabilities.ps1')
. (Join-Path $PSScriptRoot 'Maestro.Subagents.ps1')

. (Join-Path $PSScriptRoot 'Maestro.Implement.ps1')

. (Join-Path $PSScriptRoot 'Maestro.Update.ps1')

. (Join-Path $PSScriptRoot 'Maestro.Documents.ps1')

. (Join-Path $PSScriptRoot 'Maestro.Menu.ps1')

. (Join-Path $PSScriptRoot 'Maestro.Tui.ps1')
. (Join-Path $PSScriptRoot 'Maestro.TuiApp.ps1')
. (Join-Path $PSScriptRoot 'Maestro.TuiViews.ps1')

. (Join-Path $PSScriptRoot 'Maestro.Limits.ps1')

function ConvertFrom-ClaudePrint([string]$Stdout) {
    $trim = if ($Stdout) { $Stdout.Trim() } else { '' }
    if (-not ($trim.StartsWith('{') -and $trim.EndsWith('}'))) {
        return @{ Json = $false; Text = [string]$Stdout; Model = $null }
    }
    try { $obj = $trim | ConvertFrom-Json }
    catch { return @{ Json = $false; Text = [string]$Stdout; Model = $null } }
    $names = @($obj.PSObject.Properties.Name)
    if (($names -notcontains 'result') -or [string]$obj.type -ne 'result') {
        return @{ Json = $false; Text = [string]$Stdout; Model = $null }
    }
    $model = $null
    $usageProp = $obj.PSObject.Properties['modelUsage']
    if ($usageProp -and $usageProp.Value) {
        $props = @($usageProp.Value.PSObject.Properties)
        if ($props.Count -eq 1) {
            $canon = $props[0].Value.PSObject.Properties['canonicalModel']
            if ($canon -and $canon.Value) { $model = [string]$canon.Value }
            else { $model = [string]$props[0].Name }
        }
    }
    if ($model -in @('null', 'auto', 'none', 'default')) { $model = $null }
    return @{ Json = $true; Text = [string]$obj.result; Model = $model }
}

function Get-ClaudePlanSnapshot {
    $dir = Join-Path $env:USERPROFILE '.claude\plans'
    if (-not (Test-Path -LiteralPath $dir)) { return @() }
    return @(Get-ChildItem -LiteralPath $dir -File -ErrorAction SilentlyContinue | ForEach-Object { $_.FullName })
}

function Convert-ClaudeAgentOutput {
    param([string]$Stdout, [string]$Stderr, [datetime]$Started, [string[]]$PlansBefore)
    $parsed = ConvertFrom-ClaudePrint $Stdout
    $citedText = Expand-MaestroClaudeCiteText $Stdout $parsed.Text $Stderr
    $decision = Resolve-MaestroClaudePlan -Text $citedText -Existing $PlansBefore -Started $Started
    $text = if ($parsed.Json) { [string]$parsed.Text } else { [string]$Stdout }
    $capture = 'stdout'
    if ($decision.Status -eq 'cited' -and $decision.Path) {
        $planText = Remove-SensitiveLines (Read-Utf8 $decision.Path)
        if ($planText -and $planText.Trim()) {
            $text = $planText.Trim()
            $capture = 'cited-plan'
        }
    }
    elseif ($decision.Status -eq 'unattributed') { $capture = 'unattributed' }
    $stdoutLog = Remove-SensitiveLines $(if ($parsed.Json) { [string]$parsed.Text } else { [string]$Stdout })
    $stderrLog = Remove-SensitiveLines $Stderr
    $resolved = $parsed.Model
    if (-not $resolved) {
        $resolved = Get-ResolvedModel $stderrLog
        if (-not $resolved) { $resolved = Get-ResolvedModel $stdoutLog }
    }
    return @{ Stdout = $stdoutLog; Stderr = $stderrLog; Text = $text; Resolved = $resolved; Capture = $capture }
}

function Add-MaestroUiLog([string]$Line) {
    $utf8 = New-Object System.Text.UTF8Encoding $false
    [System.IO.File]::AppendAllText($env:MAESTRO_UI_LOG, $Line + "`n", $utf8)
}

function Write-MaestroConsoleText([string]$Text) {
    $utf8 = New-Object System.Text.UTF8Encoding $false
    $previous = [Console]::OutputEncoding
    try {
        if (-not [Console]::IsOutputRedirected) { & chcp.com 65001 > $null }
    }
    catch { }
    try {
        [Console]::OutputEncoding = $utf8
        $OutputEncoding = $utf8
        Write-Output $Text
    }
    finally { [Console]::OutputEncoding = $previous }
}

function Show-MaestroMarkdownFile([string]$Path, [string]$Title) {
    $text = Read-Utf8 $Path
    if (-not $text -or -not $text.Trim()) { Fail "[!!] $Title esta vacio." 1 }
    # ponytail: MAESTRO_UI_LOG evita abrir apps en las pruebas.
    if ($env:MAESTRO_UI_LOG) {
        Add-MaestroUiLog "view`t$Path"
        Write-MaestroConsoleText $text
        return
    }
    $interactive = $true
    try { $interactive = -not [Console]::IsOutputRedirected } catch { $interactive = $true }
    if ($interactive) {
        try { Show-MaestroDocument $Path ''; return }
        catch { Fail $_.Exception.Message 1 }
    }
    Write-MaestroConsoleText $text
}

function Invoke-MaestroExplorer([string]$Path, [bool]$Select) {
    if ($env:MAESTRO_UI_LOG) {
        $kind = if ($Select) { 'select' } else { 'open' }
        Add-MaestroUiLog "$kind`t$Path"
        return
    }
    $explorer = Join-Path $env:SystemRoot 'explorer.exe'
    if (-not (Test-Path -LiteralPath $explorer)) { Fail '[XX] No encuentro el Explorador de archivos.' 1 }
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $explorer
    $psi.Arguments = Format-ExplorerArgument $Path $Select
    $psi.UseShellExecute = $true
    try {
        if (-not [System.Diagnostics.Process]::Start($psi)) { Fail '[XX] No pude abrir el Explorador de archivos.' 1 }
    }
    catch { Fail '[XX] No pude abrir el Explorador de archivos.' 1 }
}

function Write-MaestroNextStep([string]$Label, [string]$CommandText) {
    Write-Output "${Label}:"
    Write-Output "  $CommandText"
    Write-Output ''
}

function Write-MaestroVerbose([object[]]$Rows) {
    if (-not $script:MaestroVerbose) { return }
    Write-Output ''
    foreach ($row in @($Rows)) {
        $value = [string]$row.Value
        if ($null -eq $row.Value -or $value -eq '') { $value = 'null' }
        Write-Output ('{0,-18} {1}' -f ($row.Name + ':'), $value)
    }
}

function Write-RunArtifacts([string]$Dir, [hashtable]$Meta, [string[]]$Keys, [string]$Handoff) {
    Write-Utf8 (Join-Path $Dir 'handoff.md') $Handoff
    Write-Utf8 (Join-Path $Dir 'run.yaml') (Format-Meta $Meta $Keys)
}

function Resolve-RunInput {
    if (-not $Driver) { Fail 'run necesita un driver. Define driver.default o usa --driver codex.' }
    if (-not $Task) { Fail 'run necesita una tarea: maestro run "objetivo"' }
    if (-not $Repo) { Fail 'run necesita un repositorio. Entra en un repo o usa --repo "C:\ruta\al\repo".' }
    if (-not (Test-Path -LiteralPath $Repo)) { Fail "No existe: $Repo" }
    $repoPath = (Resolve-Path -LiteralPath $Repo).Path
    if (-not (Test-Path -LiteralPath $repoPath -PathType Container)) { Fail "No es un directorio: $repoPath" }
    if (-not (Test-GitRepo $repoPath)) { Fail "No es un repositorio git: $repoPath" }
    $snap = Get-RepoSnapshot $repoPath
    if (-not $snap.Clean -and -not $AllowDirty -and $Role -ne 'implement') {
        Fail "Working tree sucio en ${repoPath}. run no sigue. Para inspeccion de solo lectura pasa -AllowDirty."
    }
    return @{ Repo = $repoPath; Snap = $snap }
}

function New-RunDirectory([string]$RepoPath, [string]$FixedId) {
    $runId = if ($FixedId -match '^[0-9a-f]{8}$') { $FixedId } else { [guid]::NewGuid().ToString('N').Substring(0, 8) }
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    Assert-MaestroRuntimeOutside $script:MaestroSettings.RuntimePath $RepoPath
    $dir = Join-Path $script:MaestroSettings.RuntimePath "$stamp-$(Get-SafeRepoName $RepoPath)-$runId"
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    $initial = @{ run_id = $runId; repo = $RepoPath; driver = $Driver; role = $Role; goal = ($Task -replace "`r|`n", ' '); timestamp = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'); status = 'running' }
    Write-Utf8 (Join-Path $dir 'run.yaml') (Format-Meta $initial @('run_id', 'timestamp', 'repo', 'driver', 'role', 'goal', 'status'))
    $script:MaestroActiveRecord = Join-Path $dir 'run.yaml'
    return @{ Id = $runId; Dir = $dir }
}

function Save-MaestroCommandFailure([string]$Message) {
    if (-not $script:MaestroActiveRecord -or -not (Test-Path -LiteralPath $script:MaestroActiveRecord)) { return }
    if ((Read-YamlScalar $script:MaestroActiveRecord 'status') -ne 'running') { return }
    $status = if ($Message -match 'principal queda bloqueado|no se ejecuta el agente principal') { 'invariant_violation' } else { 'failed' }
    $text = [regex]::Replace((Read-Utf8 $script:MaestroActiveRecord), "(?m)^status:.*$", "status: '$status'")
    Write-Utf8 $script:MaestroActiveRecord $text
    Write-Utf8 (Join-Path (Split-Path -Parent $script:MaestroActiveRecord) 'failure.txt') ($Message + "`n")
}

function Complete-AgentRun {
    param(
        [string]$Dir,
        [string]$RepoPath,
        $Snap,
        [string]$RunId,
        [hashtable]$Plan,
        [string]$Prompt,
        [string]$Goal,
        [string]$RoleName,
        [bool]$IsDry,
        [string]$DirtyNote
    )
    if ($RoleName -eq 'implement' -and -not $IsDry) {
        $worktree = $null
        if ($null -ne $Plan) { $worktree = [string]$Plan['Worktree'] }
        if (-not $worktree) { Fail '[!!] Implementacion bloqueada: falta un worktree administrado.' }
    }
    Write-Output ("Ejecutando con " + (Format-MaestroDriver $Plan.DriverName) + "...")
    Write-Output "Rol: $RoleName"
    Write-Output ''
    Write-Utf8 (Join-Path $Dir 'request.md') $Plan.Stdin
    $stdoutPath = Join-Path $Dir 'stdout.log'
    $stderrPath = Join-Path $Dir 'stderr.log'
    $responsePath = Join-Path $Dir 'response.md'
    $exitCode = $null
    $resolved = $null
    $duration = '0.0s'
    $human = $null
    $capture = 'stdout'
    $repoChanged = $false
    $stdout = ''
    $stderr = ''
    if ($IsDry) {
        $status = 'dry_run'
        $capture = 'dry-run'
        $responseText = '(dry-run: el agente no se ejecuto)'
        Write-Utf8 $stdoutPath "(dry-run)`n"
        Write-Utf8 $stderrPath "(dry-run)`n"
        Write-Utf8 $responsePath ($responseText + "`n")
    }
    else {
        $plansBefore = @()
        $started = Get-Date
        if ($Plan.DriverName -eq 'claude') { $plansBefore = @(Get-ClaudePlanSnapshot) }
        $launch = Resolve-Launch $Plan.DriverName
        $procArgs = @($launch.Prefix) + @($Plan.ProcArgs)
        $watch = [System.Diagnostics.Stopwatch]::StartNew()
        $captured = Invoke-Captured $launch.File $procArgs $RepoPath $Plan.Stdin
        $watch.Stop()
        $duration = Format-Duration $watch
        $human = Format-HumanDuration $watch.Elapsed.TotalSeconds
        $exitCode = [int]$captured.ExitCode
        if ($Plan.DriverName -eq 'claude') {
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
            if ((Test-Path -LiteralPath $responsePath) -and ((Get-Item -LiteralPath $responsePath).Length -gt 0)) {
                $responseText = Remove-SensitiveLines (Read-Utf8 $responsePath)
            }
            else { $responseText = $stdout.Trim() }
        }
        if (-not $responseText) { $responseText = '(sin respuesta)' }
        Write-Utf8 $stdoutPath $stdout
        Write-Utf8 $stderrPath $stderr
        Write-Utf8 $responsePath ($responseText + "`n")
        $after = Get-RepoSnapshot $RepoPath
        $repoChanged = ($after.Porcelain -ne $Snap.Porcelain -or $after.Head -ne $Snap.Head -or $after.Branch -ne $Snap.Branch)
        $status = Get-AgentOutcomeStatus $exitCode ([string]$captured.Stdout + "`n" + [string]$captured.Stderr + "`n" + $responseText) ([bool]$repoChanged)
    }
    $pending = if ($IsDry) { '(dry-run: el agente no se ejecuto)' } else { '(no separado por el driver; ver respuesta completa)' }
    $decisions = if ($IsDry) { $pending } else { Get-MdSection $responseText 'Decisiones propuestas' }
    $evidence = if ($IsDry) { $pending } else { Get-MdSection $responseText 'Evidencia citada' }
    if (-not $IsDry -and -not $evidence) { $evidence = Get-MdSection $responseText 'Evidencia citada por el agente' }
    $risks = if ($IsDry) { $pending } else { Get-MdSection $responseText 'Riesgos' }
    $questions = if ($IsDry) { $pending } else { Get-MdSection $responseText 'Preguntas abiertas' }
    if (-not $decisions) { $decisions = $pending }
    if (-not $evidence) { $evidence = $pending }
    if (-not $risks) { $risks = $pending }
    if (-not $questions) { $questions = $pending }
    $exitShown = if ($null -eq $exitCode) { 'null' } else { [string]$exitCode }
    $resolvedShown = if ($resolved) { $resolved } else { 'null' }
    $fullResponse = "Status: $status`nExit: $exitShown`nResolved model: $resolvedShown`n`n$responseText"
    $handoff = New-HandoffText @{
        Date         = (Get-Date -Format 'yyyy-MM-dd HH:mm')
        Driver       = $Plan.DriverName
        Role         = $RoleName
        Model        = $Plan.Requested
        Goal         = $Goal
        Repo         = $RepoPath
        Branch       = $Snap.Branch
        Head         = $Snap.Head
        Status       = $Snap.Status
        Restrictions = $readOnlyRules
        Decisions    = $decisions
        Evidence     = $evidence
        Risks        = $risks
        Questions    = $questions
        Response     = $fullResponse
    }
    $meta = @{
        run_id             = $RunId
        timestamp          = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
        repo               = $RepoPath
        branch             = $Snap.Branch
        head               = $Snap.Head
        working_tree_clean = [bool]$Snap.Clean
        driver             = $Plan.DriverName
        role               = $RoleName
        requested_model    = $Plan.Requested
        resolved_model     = $resolved
        command            = $Plan.Display
        prompt_via         = $Plan.PromptVia
        exit_code          = $exitCode
        duration           = $duration
        status             = $status
        repo_changed       = [bool]$repoChanged
        allow_dirty        = [bool]$AllowDirty
        goal               = ($Goal -replace "`r|`n", ' ')
    }
    $keys = $runKeys
    if ($Plan.Preflight) {
        $meta.driver_version = $Plan.Preflight.Version
        $meta.implement_policy = $Plan.Preflight.Policy
        $meta.preflight_status = $Plan.Preflight.Status
        $meta.implement_policy_status = $Plan.Preflight.PolicyStatus
        $keys += @('driver_version', 'implement_policy', 'preflight_status', 'implement_policy_status')
    }
    Add-MaestroVisualMetadata $meta $Plan $Dir
    Write-RunArtifacts $Dir $meta $keys $handoff
    $modelShown = Format-MaestroModelName $resolved $Plan.Requested
    if ($status -eq 'dry_run') { Write-Output '[OK] Dry-run listo. El agente no se ejecuto.' }
    elseif ($status -eq 'completed') { Write-Output "[OK] Tarea completada en $human" }
    elseif ($status -eq 'blocked_by_usage_limit') { Write-UsageLimitNotice $Plan.DriverName }
    elseif ($status -eq 'failed_infrastructure') { Write-Output '[XX] El agente no pudo completar la tarea por un fallo de infraestructura.' }
    else { Write-Output "[XX] La tarea no se completo (codigo $exitShown)." }
    Write-Output ''
    Write-Output "Run: $RunId"
    if ($modelShown) { Write-Output "Modelo: $modelShown" }
    Write-Output ''
    if ($capture -eq 'unattributed') {
        Write-Output '[!!] Claude cito un plan fuera del runtime, pero no pude atribuirlo a esta ejecucion.'
        Write-Output 'Se guardo solo el texto que devolvio el comando.'
        Write-Output ''
    }
    if ($repoChanged) {
        Write-Output '[XX] El repositorio cambio durante el run. No se revierte nada.'
        Write-Output ''
    }
    Write-MaestroNextStep 'Ver resultado' "maestro view $RunId"
    Write-MaestroNextStep 'Abrir archivos' "maestro open $RunId"
    if ($status -eq 'completed' -or $status -eq 'dry_run') {
        $who = Format-MaestroDriver ([string]$script:MaestroSettings.Reviewer)
        Write-MaestroNextStep "Revisar con $who" "maestro review $RunId"
    }
    Write-MaestroVerbose @(
        @{ Name = 'Run ID'; Value = $RunId }
        @{ Name = 'Runtime path'; Value = $Dir }
        @{ Name = 'Status'; Value = $status }
        @{ Name = 'Exit code'; Value = $exitShown }
        @{ Name = 'Duration'; Value = $duration }
        @{ Name = 'Driver'; Value = $Plan.DriverName }
        @{ Name = 'Requested model'; Value = $Plan.Requested }
        @{ Name = 'Resolved model'; Value = $resolvedShown }
        @{ Name = 'Command'; Value = $Plan.Display }
        @{ Name = 'Prompt transport'; Value = $Plan.PromptVia }
        @{ Name = 'Plan capture'; Value = $capture }
    )
    if ($status -eq 'blocked_by_usage_limit') { exit 3 }
    if ($status -in @('failed', 'failed_infrastructure')) { exit 1 }
    exit 0
}

function Find-RunDir([string]$Id) {
    if (-not $Id) { Fail "[XX] Falta el run.`nIndica el identificador, por ejemplo: maestro view <run-id>" }
    if (Test-Path -LiteralPath $Id) {
        $item = Get-Item -LiteralPath $Id
        if ($item.PSIsContainer) { return $item.FullName }
        return $item.Directory.FullName
    }
    if ($Id -notmatch '^[A-Za-z0-9._-]+$') { Fail 'Identificador de run invalido.' }
    $hits = @(foreach ($runtime in @(Get-MaestroRuntimeRoots)) {
        Get-ChildItem -LiteralPath $runtime -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -eq $Id -or $_.Name -like "*-$Id" }
    })
    if ($hits.Count -eq 1) { return $hits[0].FullName }
    if ($hits.Count -gt 1) {
        Fail "[XX] Hay varios runs que coinciden con $Id.`nComprueba el identificador e intenta de nuevo."
    }
    Fail "[XX] No encontre el run $Id.`nTampoco existe un archivo con ese target. Comprueba la ruta o el identificador."
}

function Get-MaestroRunSummaries([string]$RuntimePath) {
    $paths = @($RuntimePath, (Join-Path $Root 'runtime')) | Where-Object { $_ } | Select-Object -Unique
    $rows = foreach ($runtime in $paths) {
        foreach ($directory in @(Get-ChildItem -LiteralPath $runtime -Directory -ErrorAction SilentlyContinue)) {
            if ($directory.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
            $metadata = Join-Path $directory.FullName 'run.yaml'
            if (-not (Test-Path -LiteralPath $metadata -PathType Leaf)) { continue }
            try {
                $id = Read-YamlScalar $metadata 'run_id'
                if (-not $id) { continue }
                [pscustomobject]@{
                    Id = $id; Repo = Read-YamlScalar $metadata 'repo'; Role = Read-YamlScalar $metadata 'role'
                    Driver = Read-YamlScalar $metadata 'driver'; Status = Read-YamlScalar $metadata 'status'
                    Started = Read-YamlScalar $metadata 'timestamp'; Directory = $directory.FullName
                    Task = Read-YamlScalar $metadata 'goal'
                }
            } catch { continue }
        }
    }
    return @($rows | Sort-Object Started, Id -Descending)
}
