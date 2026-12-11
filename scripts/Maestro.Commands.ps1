# Despacho unico para CLI, TUI y GUI. Solo lo ejecuta el entrypoint.
$cli = ConvertFrom-MaestroArguments -ArgumentList @($args)

if ($cli.Help -or $cli.Command -eq 'help') {
    $topic = ''
    if ($cli.Command -eq 'help') { $topic = [string]$cli.Subcommand }
    elseif ($cli.Command) { $topic = [string]$cli.Command }
    if ($topic -eq 'academia' -and $cli.Subcommand -in @('pendientes', 'asistencia')) {
        $topic = "academia $($cli.Subcommand)"
    }
    Show-MaestroHelp $topic
    exit 0
}

if ($cli.Version) {
    Write-Output "maestro $script:MaestroVersion"
    exit 0
}

if ($cli.Command -eq 'academia') {
    . (Join-Path $PSScriptRoot 'Maestro.Academia.ps1')
    if ($cli.Subcommand -in @('pendientes', 'asistencia')) {
        . (Join-Path $PSScriptRoot 'Maestro.Academia.Direct.ps1')
        Invoke-MaestroAcademiaDirect $cli
    }
    elseif ($cli.Demo) { Show-MaestroAcademiaDemo }
    elseif ($cli.Subcommand -in @('recordar', 'agenda')) {
        . (Join-Path $PSScriptRoot 'Maestro.Academia.Moodle.ps1')
        if ($cli.Subcommand -eq 'recordar') {
            $endpoint = ConvertTo-MaestroMoodleEndpoint $cli.MoodleUrl
            $binding = Get-MaestroMoodleEndpointBinding $endpoint
            Invoke-MaestroAcademiaMoodleCredential -Action recordar -EndpointBinding $binding
        }
        else { Invoke-MaestroMoodleAgenda $cli.MoodleUrl }
    }
    elseif ($cli.Subcommand) { Invoke-MaestroAcademiaMoodleCredential -Action $cli.Subcommand }
    else { Fail 'Usa maestro academia --help para ver la demo y la gestion del token de Moodle.' }
    exit 0
}

Assert-Parser

Assert-MaestroCli

if ($cli.Command -in @('menu', 'tui') -or ($cli.Command -eq 'orchestrate' -and $cli.Native)) {
    Invoke-MaestroMenu (Join-Path $PSScriptRoot 'maestro.ps1') $script:MaestroVersion ([string]$cli.Repo)
    exit 0
}

if ($cli.Command -eq 'orchestrate') {
    . (Join-Path $PSScriptRoot 'Maestro.Orca.ps1')
    Invoke-MaestroOrcaOrchestrate ([string]$cli.Repo)
    exit 0
}

if ($cli.Command -eq 'view') {
    if (-not $cli.Run) { Fail '[!!] Falta el target. Usa maestro view <run-id|archivo.md|archivo.tex|archivo.pdf>.' }
    if (Test-Path -LiteralPath $cli.Run -PathType Leaf) {
        if ($cli.Review) { Fail '[!!] --review solo acepta un run-id o carpeta de run, no un archivo.' }
        $item = Get-Item -LiteralPath $cli.Run
        if ($item.PSProvider.Name -ne 'FileSystem') { Fail '[!!] view necesita un archivo del sistema de archivos.' }
        $document = $item.FullName
        try { Show-MaestroDocument $document $cli.Engine $cli.OpenDefault }
        catch { Fail $_.Exception.Message 1 }
        exit 0
    }
    if ($cli.Engine -or $cli.OpenDefault) { Fail '[!!] --engine y --open-default requieren un archivo existente.' }
}

$Command = if ($cli.Command) { [string]$cli.Command } elseif (Test-MaestroInteractive) { 'gui' } else { 'check' }

$Repo = $cli.Repo

$Driver = $cli.Driver

$Role = if ($cli.Role) { [string]$cli.Role } else { 'lead' }

$Task = $cli.Task

$Model = $cli.Model

$Pack = $cli.Pack

$Run = $cli.Run

$DryRun = [bool]$cli.DryRun

$AllowDirty = [bool]$cli.AllowDirty

$script:MaestroVerbose = [bool]$cli.Verbose

if ($Command -eq 'limits' -or $Command -eq 'usage') {
    Invoke-MaestroLimits
    exit 0
}

if ($Command -eq 'update') {
    # $Root sale de este script, no del directorio actual.
    Invoke-MaestroUpdateCommand -Root $Root -CurrentVersion $script:MaestroVersion -Check:([bool]$cli.UpdateCheck) -Yes:([bool]$cli.UpdateYes) -Force:([bool]$cli.UpdateForce) -TimeoutSec $script:MaestroUpdateTimeoutSec
    exit $script:MaestroUpdateExit
}

$script:MaestroSettings = Get-MaestroSettings -Cli $cli -ConfigPath (Join-Path $Root 'config\maestro.yaml') -UserConfigPath (Get-MaestroUserConfigPath)

if ($Command -eq 'gui') {
    . (Join-Path $PSScriptRoot 'Maestro.Gui.ps1')
    Invoke-MaestroGui (Join-Path $PSScriptRoot 'maestro.ps1') $script:MaestroSettings
    exit 0
}

if ($Command -eq 'config') {
    if ($cli.Subcommand -eq 'show') { Show-MaestroConfig $script:MaestroSettings }
    else { Invoke-MaestroConfigTui $script:MaestroSettings (Join-Path $Root 'config\maestro.yaml') }
    exit 0
}

if ($Command -eq 'doctor') {
    Invoke-MaestroDoctor $script:MaestroSettings $Root
}

if ($Command -eq 'review' -and -not $Driver) { $Driver = [string]$script:MaestroSettings.Reviewer }

if ($Command -in @('run', 'prepare', 'dry-run') -and -not $Driver) { $Driver = [string]$script:MaestroSettings.Driver }

if ($Command -in @('run', 'prepare') -and -not $Repo) { $Repo = Resolve-MaestroRequiredRepo $script:MaestroSettings }

if ($Command -eq 'check') {
    . (Join-Path $PSScriptRoot 'check-environment.ps1')
    if ($MaestroMissing.Count -gt 0) { exit 1 }
    exit 0
}

if ($Command -eq 'prepare') {
    if (-not $Repo) { Fail 'prepare necesita un repositorio. Entra en un repo o usa --repo "C:\ruta\al\repo".' }
    if (-not (Test-Path -LiteralPath $Repo)) { Fail "No existe: $Repo" }
    $repoPath = (Resolve-Path -LiteralPath $Repo).Path
    if (-not (Test-Path -LiteralPath $repoPath -PathType Container)) {
        Fail "No es un directorio: $repoPath"
    }
    $branch = '(no es un repositorio git)'
    $head = '(no es un repositorio git)'
    $status = '(no es un repositorio git)'
    if (Test-GitRepo $repoPath) {
        $snap = Get-RepoSnapshot $repoPath
        $branch = $snap.Branch
        $head = $snap.Head
        $status = $snap.Status
    }
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    Assert-MaestroRuntimeOutside $script:MaestroSettings.RuntimePath $repoPath
    $packDir = Join-Path $script:MaestroSettings.RuntimePath "$stamp-$(Get-SafeRepoName $repoPath)"
    New-Item -ItemType Directory -Path $packDir -Force | Out-Null
    $text = New-HandoffText @{
        Date         = (Get-Date -Format 'yyyy-MM-dd HH:mm')
        Driver       = $(if ($Driver) { $Driver } else { '(completar)' })
        Role         = $Role
        Model        = $(if ($Model) { $Model } else { '(completar)' })
        Goal         = $(if ($Task) { $Task } else { '(completar)' })
        Repo         = $repoPath
        Branch       = $branch
        Head         = $head
        Status       = $status
        Restrictions = '(completar)'
        Decisions    = '(completar)'
        Evidence     = '(completar)'
        Risks        = '(completar)'
        Questions    = '(completar)'
        Response     = '(completar)'
    }
    $dest = Join-Path $packDir 'handoff.md'
    Write-Utf8 $dest $text
    Write-Output "PACK $dest"
    exit 0
}

$runKeys = @(
    'run_id', 'timestamp', 'repo', 'branch', 'head', 'working_tree_clean', 'goal',
    'driver', 'role', 'requested_model', 'resolved_model', 'command', 'prompt_via',
    'exit_code', 'duration', 'status', 'repo_changed', 'allow_dirty',
    'reasoning', 'subagents', 'subagents_manifest', 'subagents_count', 'attachments_count', 'attachments_manifest', 'visual_transport'
)

$reviewKeys = @(
    'run_id', 'parent_run_id', 'timestamp', 'repo', 'branch', 'head', 'working_tree_clean',
    'driver', 'reviewer', 'role', 'review_role', 'requested_model', 'resolved_model',
    'recommended_reviewer', 'same_family', 'command', 'prompt_via',
    'exit_code', 'duration', 'status', 'repo_changed', 'worktree',
    'reasoning', 'subagents', 'subagents_manifest', 'subagents_count', 'attachments_count', 'attachments_manifest', 'visual_transport'
)

$readOnlyRules = 'Solo lectura. No modificar archivos del repositorio. No commit, merge, tag ni release. Inspeccionar antes de concluir. Distinguir hechos verificados de supuestos. Senalar lo que no se pudo comprobar. Citar rutas del repo.'

if ($Command -eq 'dry-run') {
    if (-not $Driver) { Fail 'dry-run necesita un driver. Define driver.default o usa --driver codex.' }
    $packDir = $null
    if ($Pack) {
        if (-not (Test-Path -LiteralPath $Pack)) { Fail "No existe el pack: $Pack" }
        $packDir = (Resolve-Path -LiteralPath $Pack).Path
        if (-not (Test-Path -LiteralPath $packDir -PathType Container)) { $packDir = Split-Path -Parent $packDir }
    }
    else {
        $runtime = $script:MaestroSettings.RuntimePath
        $dirs = @(Get-ChildItem -LiteralPath $runtime -Directory -ErrorAction SilentlyContinue)
        if ($dirs.Count -gt 0) {
            $packDir = ($dirs | Sort-Object Name -Descending | Select-Object -First 1).FullName
        }
    }
    $repoPath = $Repo
    $handoff = $null
    if ($packDir) {
        $handoff = Join-Path $packDir 'handoff.md'
        if (-not $repoPath -and (Test-Path -LiteralPath $handoff)) {
            $rawPack = Read-Utf8 $handoff
            $repoMatch = [regex]::Match($rawPack, '(?m)^Repo:\s*(.+)$')
            if ($repoMatch.Success) { $repoPath = $repoMatch.Groups[1].Value.Trim() }
        }
    }
    if (-not $repoPath -and $script:MaestroSettings.Autodetect -and $script:MaestroSettings.Repo) {
        $repoPath = [string]$script:MaestroSettings.Repo
    }
    if (-not $repoPath) { Fail 'dry-run necesita --repo, un context pack de prepare, o estar dentro de un repositorio Git.' }
    if (-not (Test-Path -LiteralPath $repoPath)) { Fail "No existe el repo: $repoPath" }
    $repoPath = (Resolve-Path -LiteralPath $repoPath).Path
    $skipGit = -not (Test-GitRepo $repoPath)
    $prompt = "Lee solo el context pack. No edites archivos. No hagas merge, tag ni release. Rol: $Role."
    if ($handoff -and (Test-Path -LiteralPath $handoff)) {
        $prompt = "Lee el context pack en ${handoff}. No edites archivos. No hagas merge, tag ni release. Rol: $Role."
    }
    $previewOutput = ''
    if ($Role -eq 'implement') {
        $preflight = Get-ImplementPreflight $Driver ([Environment]::OSVersion.Platform.ToString()) $repoPath (Get-ImplementDriverInfo $Driver)
        Show-ImplementPreflight $preflight
        $previewOutput = Join-Path $script:MaestroSettings.RuntimePath 'response.preview.md'
    }
    $plan = Get-AgentPlan $Driver $Role $Model $repoPath $prompt $previewOutput $skipGit
    Write-Output 'DRY-RUN: ningun agente se ejecuta.'
    Write-Output "Driver: $Driver"
    Write-Output "Rol: $Role"
    if ($handoff -and (Test-Path -LiteralPath $handoff)) { Write-Output "Pack: $handoff" }
    else { Write-Output 'Pack: (ninguno)' }
    Write-Output "Repo: $repoPath"
    Write-Output "Modelo: $($plan.Requested)"
    if ($Role -eq 'implement') { Write-Output 'Dry-run de implementacion. No se crea el worktree ni se lanza el agente.' }
    else { Write-Output 'Solo lectura. El comando de abajo no se ejecuta.' }
    if ($Role -eq 'review' -and $script:MaestroSettings.CrossFamily) { Write-Output 'Review: la politica prefiere un revisor de la otra familia.' }
    Write-Output "prompt_via: $($plan.PromptVia)"
    if ($Driver -eq 'codex') { Write-Output 'Codex no usa --add-dir: en este CLI ese flag abre escritura.' }
    if ($skipGit -and $Driver -eq 'codex' -and $Role -ne 'implement') { Write-Output 'El path no es un repo git: dry-run anade --skip-git-repo-check. run lo rechazaria.' }
    Write-Output ''
    Write-Output $plan.Display
    exit 0
}

if ($Command -eq 'run') {
    $inputRun = Resolve-RunInput
    $repoPath = $inputRun.Repo
    $snap = $inputRun.Snap
    $preflight = $null
    if ($Role -eq 'implement') {
        $preflight = Get-ImplementPreflight $Driver ([Environment]::OSVersion.Platform.ToString()) $repoPath (Get-ImplementDriverInfo $Driver)
        Show-ImplementPreflight $preflight
        if (-not $DryRun -and $preflight.PolicyStatus -ne 'ready') {
            Fail "[!!] Implementacion bloqueada por el preflight ($($preflight.PolicyStatus))."
        }
        if (-not $DryRun) { Invoke-ImplementExecution $repoPath $snap $preflight }
    }
    if (-not $DryRun) { $null = Resolve-Launch $Driver }
    $created = New-RunDirectory $repoPath
    $images = @(Initialize-MaestroAttachments $created.Dir $cli)
    $dirtyNote = ''
    if (-not $snap.Clean) {
        $dirtyNote = 'El working tree esta sucio. Solo puedes inspeccionarlo. No modifiques esos cambios ni ningun archivo.'
    }
    $requestedPreview = if ($Driver -eq 'claude') { Get-ClaudeModel $Role $Model } else { $(if ($Model) { $Model } else { 'auto' }) }
    $prompt = New-RunPrompt @{
        Goal      = $Task
        Repo      = $repoPath
        Branch    = $snap.Branch
        Head      = $snap.Head
        Status    = $snap.Status
        Role      = $Role
        Model     = $requestedPreview
        DirtyNote = $dirtyNote
    }
    $outputFile = Join-Path $created.Dir 'response.md'
    if (Test-PathInside $repoPath $outputFile) { Fail "response.md caeria dentro del repo: $outputFile" }
    $prompt = Add-MaestroAttachmentContext $prompt $Driver $images $created.Dir
    $delegation = Invoke-MaestroSubagents -DriverName $Driver -RoleName $Role -RepoPath $repoPath -Prompt $prompt -Goal $Task -RunDir $created.Dir -Images $images -IsDry ([bool]$DryRun)
    $prompt = $delegation.Prompt
    $plan = Get-AgentPlan $Driver $Role $Model $repoPath $prompt $(if ($Driver -eq 'codex') { $outputFile } else { '' }) $false $images
    $plan.DriverName = $Driver
    if ($preflight) {
        $plan.Preflight = $preflight
        Write-Output '[--] Dry-run de implementacion. No se crea el worktree ni se lanza el agente.'
        Write-Output $plan.Display
    }
    Complete-AgentRun $created.Dir $repoPath $snap $created.Id $plan $prompt $Task $Role ([bool]$DryRun) $dirtyNote
}

if ($Command -eq 'review') {
    if (-not $Driver) { Fail 'review necesita un driver. Define review.driver o usa --driver codex.' }
    $runDir = Find-RunDir $Run
    $runYaml = Join-Path $runDir 'run.yaml'
    $handoffPath = Join-Path $runDir 'handoff.md'
    if (-not (Test-Path -LiteralPath $runYaml)) { Fail "[XX] El run $Run esta incompleto: falta run.yaml." }
    if (-not (Test-Path -LiteralPath $handoffPath)) { Fail "[XX] El run $Run esta incompleto: falta handoff.md." }
    $existingReview = Join-Path $runDir 'review.yaml'
    if (Test-Path -LiteralPath $existingReview) {
        $existingStatus = Read-YamlScalar $existingReview 'status'
        if ($existingStatus -ne 'dry_run') {
            Fail "Ya hay una review ($existingStatus) en $runDir. No la sobrescribo."
        }
    }
    $parentId = Read-YamlScalar $runYaml 'run_id'
    $parentDriver = Read-YamlScalar $runYaml 'driver'
    $parentStatus = Read-YamlScalar $runYaml 'status'
    $parentRole = Read-YamlScalar $runYaml 'role'
    $repoPath = Read-YamlScalar $runYaml 'repo'
    if (-not $parentDriver) { Fail "run.yaml sin driver: $runYaml" }
    if (-not $repoPath -or -not (Test-Path -LiteralPath $repoPath)) { Fail "No existe el repo del run: $repoPath" }
    $repoPath = (Resolve-Path -LiteralPath $repoPath).Path
    if (-not (Test-GitRepo $repoPath)) { Fail "El repo del run ya no es un repositorio git: $repoPath" }
    $reviewCwd = $repoPath
    if ($parentRole -eq 'implement' -and -not $cli.Driver) { $Driver = Get-OtherFamily $parentDriver }
    if ($parentRole -eq 'implement' -and $parentStatus -ne 'dry_run') {
        $wt = Read-YamlScalar $runYaml 'worktree'
        if (-not $wt -or -not (Test-Path -LiteralPath $wt -PathType Container)) {
            Fail "[!!] No encuentro el worktree de la implementacion.`n     $wt"
        }
        $reviewCwd = (Resolve-Path -LiteralPath $wt).Path
    }
    $snap = Get-RepoSnapshot $reviewCwd
    $originBefore = $null
    if ($reviewCwd -ne $repoPath) { $originBefore = Get-RepoSnapshot $repoPath }
    $recommended = Get-OtherFamily $parentDriver
    $same = ($Driver -eq $parentDriver)
    if ($Driver -eq 'claude') { $requestedPreview = Get-ClaudeModel 'review' $Model }
    elseif ($Model) { $requestedPreview = $Model }
    elseif ($script:MaestroSettings.OpenAiModel) { $requestedPreview = [string]$script:MaestroSettings.OpenAiModel }
    else { $requestedPreview = 'auto' }
    Write-Output "Revisando run $parentId..."
    Write-Output ''
    $bannerModel = Format-MaestroModelName $null $requestedPreview
    $bannerSuffix = if ($bannerModel) { " ($bannerModel)" } else { '' }
    if ($same) {
        Write-Output 'Misma familia'
        Write-Output ("  " + (Format-MaestroDriver $parentDriver) + " -> " + (Format-MaestroDriver $Driver) + $bannerSuffix)
    }
    else {
        Write-Output 'Revision cruzada'
        Write-Output ("  " + (Format-MaestroDriver $parentDriver) + " -> " + (Format-MaestroDriver $Driver) + $bannerSuffix)
    }
    Write-Output ''
    if ($parentStatus -eq 'dry_run') {
        Write-Output '[!!] El run padre no ejecuto un agente.'
        Write-Output ''
    }
    $pack = Read-Utf8 $handoffPath
    $rules = (Read-Utf8 (Join-Path $Root 'prompts\reviewer.md')).Trim()
    if ($parentRole -eq 'implement' -and $reviewCwd -ne $repoPath) {
        $rules = ''
    }
    if ($script:MaestroSettings.CrossFamily) {
        $familyNote = "Nota de Maestro: el driver fue $parentDriver. La politica recomienda $recommended como reviewer."
        if ($same) {
            $familyNote += ' Esta review es de la misma familia, solo para probar la mecanica. Revisa igual de forma independiente.'
        }
        else {
            $familyNote += ' Esta review es cross-family.'
        }
    }
    else {
        $familyNote = "Nota de Maestro: el driver fue $parentDriver. Esta ejecucion usa $Driver como reviewer."
    }
    if ($parentRole -eq 'implement' -and $reviewCwd -ne $repoPath) {
        $prompt = New-ImplementReviewPrompt $runDir $reviewCwd $familyNote
    }
    else {
        $prompt = $rules + "`n`nRepo: $repoPath`nRama: $($snap.Branch)`nHEAD: $($snap.Head)`nWorking tree:`n$($snap.Status)`n`n$familyNote`n`n# Context pack`n$pack"
    }
    $reviewId = [guid]::NewGuid().ToString('N').Substring(0, 8)
    $responsePath = Join-Path $runDir 'review-response.md'
    if ((Test-PathInside $repoPath $responsePath) -or (Test-PathInside $reviewCwd $responsePath)) { Fail "review-response.md caeria dentro del repo: $responsePath" }
    $insideRuntime = Test-PathInside $script:MaestroSettings.RuntimePath $runDir
    $reviewAnalysis = if ($insideRuntime) { Join-Path $runDir ("reviews\" + $reviewId) } else { Join-Path $script:MaestroSettings.RuntimePath ("reviews\" + $reviewId) }
    $images = @(Get-MaestroAttachments $runDir)
    if ($images.Count -and -not $insideRuntime) {
        # Run historico: Codex solo recibe imagenes del runtime administrado, asi que se copian al analisis de esta review.
        $staged = Join-Path $reviewAnalysis 'attachments'
        Assert-MaestroAttachmentDirectory $staged
        New-Item -ItemType Directory -Path $staged -Force | Out-Null
        $images = @(foreach ($image in $images) { $copy = Join-Path $staged ([IO.Path]::GetFileName($image)); [IO.File]::Copy($image, $copy, $true); $copy })
    }
    $prompt = Add-MaestroAttachmentContext $prompt $Driver $images $runDir
    Write-Utf8 $existingReview (Format-Meta @{ run_id = $reviewId; parent_run_id = $parentId; driver = $Driver; repo = $repoPath; role = 'review'; status = 'running' } @('run_id', 'parent_run_id', 'driver', 'repo', 'role', 'status'))
    $script:MaestroActiveRecord = $existingReview
    $delegation = Invoke-MaestroSubagents -DriverName $Driver -RoleName 'review' -RepoPath $reviewCwd -Prompt $prompt -Goal (Read-YamlScalar $runYaml 'goal') -RunDir $reviewAnalysis -Images $images -IsDry ([bool]$DryRun)
    $prompt = $delegation.Prompt
    $plan = Get-AgentPlan $Driver 'review' $Model $reviewCwd $prompt $(if ($Driver -eq 'codex') { $responsePath } else { '' }) $false $images
    $plan.DriverName = $Driver
    Write-Utf8 (Join-Path $runDir 'review-request.md') $plan.Stdin
    $stdoutPath = Join-Path $runDir 'review-stdout.log'
    $stderrPath = Join-Path $runDir 'review-stderr.log'
    $exitCode = $null
    $resolved = $null
    $duration = '0.0s'
    $human = $null
    $capture = 'stdout'
    $repoChanged = $false
    if ($DryRun) {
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
        if ($Driver -eq 'claude') { $plansBefore = @(Get-ClaudePlanSnapshot) }
        $launch = Resolve-Launch $Driver
        $procArgs = @($launch.Prefix) + @($plan.ProcArgs)
        $watch = [System.Diagnostics.Stopwatch]::StartNew()
        $captured = Invoke-Captured $launch.File $procArgs $reviewCwd $plan.Stdin
        $watch.Stop()
        $duration = Format-Duration $watch
        $human = Format-HumanDuration $watch.Elapsed.TotalSeconds
        $exitCode = [int]$captured.ExitCode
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
            if ((Test-Path -LiteralPath $responsePath) -and ((Get-Item -LiteralPath $responsePath).Length -gt 0)) {
                $responseText = Remove-SensitiveLines (Read-Utf8 $responsePath)
            }
            else { $responseText = $stdout.Trim() }
        }
        if (-not $responseText) { $responseText = '(sin respuesta)' }
        Write-Utf8 $stdoutPath $stdout
        Write-Utf8 $stderrPath $stderr
        Write-Utf8 $responsePath ($responseText + "`n")
        $after = Get-RepoSnapshot $reviewCwd
        $repoChanged = ($after.Porcelain -ne $snap.Porcelain -or $after.Head -ne $snap.Head -or $after.Branch -ne $snap.Branch)
        if ($parentRole -eq 'implement') {
            if ($after.Head -ne $snap.Head -or $after.Branch -ne $snap.Branch) { $repoChanged = $true }
            if ($originBefore) {
                $originAfter = Get-RepoSnapshot $repoPath
                if ($originAfter.Porcelain -ne $originBefore.Porcelain -or $originAfter.Head -ne $originBefore.Head -or $originAfter.Branch -ne $originBefore.Branch) { $repoChanged = $true }
            }
        }
        $status = Get-AgentOutcomeStatus $exitCode ([string]$captured.Stdout + "`n" + [string]$captured.Stderr + "`n" + $responseText) ([bool]$repoChanged)
    }
    $meta = @{
        run_id                = $reviewId
        parent_run_id         = $parentId
        timestamp             = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
        repo                  = $repoPath
        branch                = $snap.Branch
        head                  = $snap.Head
        working_tree_clean    = [bool]$snap.Clean
        driver                = $Driver
        reviewer              = $Driver
        role                  = 'review'
        review_role           = 'review'
        requested_model       = $plan.Requested
        resolved_model        = $resolved
        recommended_reviewer  = $recommended
        same_family           = [bool]$same
        command               = $plan.Display
        prompt_via            = $plan.PromptVia
        exit_code             = $exitCode
        duration              = $duration
        status                = $status
        repo_changed          = [bool]$repoChanged
        worktree              = $(if ($reviewCwd -ne $repoPath) { $reviewCwd } else { '' })
    }
    Add-MaestroVisualMetadata $meta $plan $runDir
    $meta.subagents = $delegation.Status
    $meta.subagents_manifest = Join-Path $reviewAnalysis 'subagents.json'
    $meta.subagents_count = $delegation.Count
    Write-Utf8 $existingReview (Format-Meta $meta $reviewKeys)
    $exitShown = if ($null -eq $exitCode) { 'null' } else { [string]$exitCode }
    $resolvedShown = if ($resolved) { $resolved } else { 'null' }
    $resolvedModel = Format-MaestroModelName $resolved $null
    if ($status -eq 'dry_run') { Write-Output '[OK] Dry-run listo. El agente no se ejecuto.' }
    elseif ($status -eq 'completed') { Write-Output "[OK] Revision completada en $human" }
    elseif ($status -eq 'blocked_by_usage_limit') { Write-UsageLimitNotice $Driver }
    elseif ($status -eq 'failed_infrastructure') { Write-Output '[XX] El agente no pudo completar la revision por un fallo de infraestructura.' }
    else { Write-Output "[XX] La revision no se completo (codigo $exitShown)." }
    Write-Output ''
    Write-Output "Run original: $parentId"
    Write-Output "Review: $reviewId"
    if ($resolvedModel -and $resolvedModel -ne $bannerModel) { Write-Output "Modelo: $resolvedModel" }
    Write-Output ''
    if ($capture -eq 'unattributed') {
        Write-Output '[!!] Claude cito un plan fuera del runtime, pero no pude atribuirlo a esta ejecucion.'
        Write-Output 'Se guardo solo el texto que devolvio el comando.'
        Write-Output ''
    }
    if ($repoChanged) {
        Write-Output '[XX] El repositorio cambio durante la review. No se revierte nada.'
        Write-Output ''
    }
    Write-MaestroNextStep 'Ver revision' "maestro view $parentId --review"
    Write-MaestroNextStep 'Abrir archivos' "maestro open $parentId"
    Write-MaestroNextStep 'Seleccionar revision' "maestro open $parentId --select review"
    $verboseRows = @(
        @{ Name = 'Review ID'; Value = $reviewId }
        @{ Name = 'Parent'; Value = $parentId }
        @{ Name = 'Runtime path'; Value = $runDir }
        @{ Name = 'Status'; Value = $status }
        @{ Name = 'Exit code'; Value = $exitShown }
        @{ Name = 'Duration'; Value = $duration }
        @{ Name = 'Driver'; Value = $Driver }
        @{ Name = 'Requested model'; Value = $plan.Requested }
        @{ Name = 'Resolved model'; Value = $resolvedShown }
        @{ Name = 'Command'; Value = $plan.Display }
        @{ Name = 'Prompt transport'; Value = $plan.PromptVia }
        @{ Name = 'Plan capture'; Value = $capture }
    )
    Write-MaestroVerbose $verboseRows
    if ($script:MaestroVerbose -and $script:MaestroSettings.CrossFamily -and $same) {
        Write-Output ''
        Write-Output "La politica recomienda $(Format-MaestroDriver $recommended). Misma familia no esta bloqueada."
    }
    if ($status -eq 'blocked_by_usage_limit') { exit 3 }
    if ($status -in @('failed', 'failed_infrastructure')) { exit 1 }
    exit 0
}

if ($Command -eq 'diff') {
    if (-not $Run) { Fail "[XX] Falta el run.`nIndica el identificador, por ejemplo: maestro diff <run-id>" }
    Show-ImplementDiff (Find-RunDir $Run) ([bool]$cli.Stat)
    exit 0
}

if ($Command -eq 'view' -or $Command -eq 'open') {
    if (-not $Run) { Fail "[XX] Falta el run.`nIndica el identificador, por ejemplo: maestro $Command <run-id>" }
    $runDir = Find-RunDir $Run
    $runId = $Run
    $yamlPath = Join-Path $runDir 'run.yaml'
    if (Test-Path -LiteralPath $yamlPath) {
        $fromYaml = Read-YamlScalar $yamlPath 'run_id'
        if ($fromYaml) { $runId = $fromYaml }
    }
    if ($Command -eq 'view') {
        if ($cli.Review) {
            $file = Resolve-MaestroReviewFile $runDir
            if (-not $file) {
                Fail "[!!] El run $runId todavia no tiene una revision.`nPuedes crearla con:`n  maestro review $runId" 1
            }
            $title = [System.IO.Path]::GetFileName($file)
        }
        else {
            $file = Join-Path $runDir 'response.md'
            if (-not (Test-Path -LiteralPath $file)) {
                Fail "[XX] El run $runId no tiene response.md.`nEl runtime esta incompleto." 1
            }
            $title = 'response.md'
        }
        Show-MaestroMarkdownFile $file $title
        exit 0
    }
    if ($cli.Select -eq 'response') {
        $file = Join-Path $runDir 'response.md'
        if (-not (Test-Path -LiteralPath $file)) {
            Fail "[XX] El run $runId no tiene response.md.`nEl runtime esta incompleto." 1
        }
        $target = (Resolve-Path -LiteralPath $file).Path
        Invoke-MaestroExplorer $target $true
        Write-Output "Seleccionando $([System.IO.Path]::GetFileName($target))"
        exit 0
    }
    if ($cli.Select -eq 'review') {
        $file = Resolve-MaestroReviewFile $runDir
        if (-not $file) {
            Fail "[!!] Este run todavia no tiene review-response.md.`nPuedes crear la revision con:`n  maestro review $runId" 1
        }
        $target = (Resolve-Path -LiteralPath $file).Path
        Invoke-MaestroExplorer $target $true
        Write-Output "Seleccionando $([System.IO.Path]::GetFileName($target))"
        exit 0
    }
    Invoke-MaestroExplorer $runDir $false
    Write-Output "Abriendo la carpeta del run $runId"
    exit 0
}

Fail "Comando no manejado: $Command"
