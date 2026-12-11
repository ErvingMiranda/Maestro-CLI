# Pantallas de la TUI: panel, nueva tarea, actividad y herramientas. Solo presentación y despacho:
# cada acción llama al entrypoint compartido o a una función del core, igual que la GUI y la CLI.

$script:MaestroTuiRoles = [ordered]@{
    lead = 'Analiza el repositorio y propone decisiones con evidencia. Solo lectura.'
    implement = 'Escribe en un worktree aislado. No hace commit, push ni merge y exige un sandbox comprobado.'
    explore = 'Investiga el código y reporta hallazgos acotados. Solo lectura.'
    review = 'Revisa críticamente el estado del repositorio. Solo lectura.'
}

$script:MaestroTuiSubagentText = @{
    not_needed = 'La tarea no necesitaba dividirse: trabajó un solo agente.'
    disabled = 'Subagentes desactivados en la configuración.'
    dry_run = 'Vista previa: los subagentes no se ejecutan.'
    not_supported = 'El driver no admite aquí workers de solo lectura.'
    planner_failed = 'El planificador falló; el agente principal trabajó solo.'
    running = 'Investigaciones de solo lectura en curso.'
    partial = 'Algunos subagentes fallaron; el principal usó el resto.'
    completed = 'Subagentes completados; el principal integró sus hallazgos.'
    failed = 'Los subagentes fallaron; el principal trabajó solo.'
    invariant_violation = 'Un subagente cambió el repositorio: el principal quedó bloqueado.'
}

$script:MaestroTuiTools = @(
    @{ Label = 'Límites de uso'; Hint = 'Cuota restante de Codex y Claude.'; Args = @('limits') },
    @{ Label = 'Diagnóstico'; Hint = 'Comprueba git, drivers, configuración y runtime. No modifica nada.'; Args = @('doctor') },
    @{ Label = 'Probar sandbox de implementación'; Hint = 'Lanza el probe de Codex en un worktree temporal. Puede consumir cuota.'; Args = @('doctor', '--probe'); Confirm = $true },
    @{ Label = 'Buscar actualizaciones'; Hint = 'Consulta si hay una versión más reciente de Maestro.'; Args = @('update', '--check') },
    @{ Label = 'Instalar actualización'; Hint = 'Disponible después de buscar actualizaciones. Pide confirmación.'; Args = @('update', '--yes'); Confirm = $true; NeedsCheck = $true },
    @{ Label = 'Configuración efectiva'; Hint = 'Cada valor con su origen (maestro config show).'; Args = @('config', 'show') },
    @{ Label = 'Ver documento…'; Hint = 'Abre un .md, .tex o .pdf con el visor de Maestro.'; Prompt = $true }
)

$script:MaestroTuiChoices = @{
    driver = @('codex', 'claude'); role = @('lead', 'implement', 'explore', 'review'); effort = @('low', 'medium', 'high', 'xhigh')
    dirty = @('detener', 'continuar en solo lectura'); onoff = @('desactivados', 'activados')
}

# ---------------------------------------------------------------- estado y datos

function New-MaestroTuiApp([string]$EntryPoint, [string]$Version, [string]$Repo = '') {
    $configPath = Join-Path $Root 'config\maestro.yaml'
    $userConfigPath = Get-MaestroUserConfigPath
    $settings = Get-MaestroSettings (ConvertFrom-MaestroArguments @('run')) $configPath $userConfigPath
    # Adjuntos y capturas validan sus carpetas contra el runtime de estos settings.
    $script:MaestroSettings = $settings
    $repoPath = if ($Repo) { $Repo } else { [string]$settings.Repo }
    $app = @{
        EntryPoint = $EntryPoint; Version = $Version; ConfigPath = $configPath; UserConfigPath = $userConfigPath; Settings = $settings
        Screen = 'home'; Overlay = $null; Reader = $null; Quit = $false; Dirty = $true
        Tick = [Diagnostics.Stopwatch]::StartNew(); LastSpin = 0; LastPoll = 0; Spin = 0
        Repo = $null; Agents = @(); Runs = @(); Visible = @(); RunList = @{ Index = 0; Top = 0 }; Filter = 'repo'; Details = @{}
        Task = $null; Tools = @{ Focus = 'list'; List = @{ Index = 0; Top = 0 }; Config = $null; UpdateChecked = $false }
        Job = $null; Log = @{ Top = 0; Follow = $true }; Notice = $null; Cursor = $null; Layout = @{ TaskWidth = 60; ListPage = 10 }
        ExitNotes = New-Object 'Collections.Generic.List[string]'
    }
    $app.Task = New-MaestroTuiTask $settings $repoPath
    $app.Tools.Config = New-MaestroTuiConfigForm $settings
    Update-MaestroTuiRepo $app $repoPath
    Update-MaestroTuiAgents $app
    Update-MaestroTuiRuns $app
    return $app
}

function New-MaestroTuiTask($Settings, [string]$Repo) {
    return @{
        Repo = New-MaestroTuiEditor $Repo; RepoCommitted = $Repo; Driver = [string]$Settings.Driver; Role = 'lead'; Effort = [string]$Settings.Reasoning
        Text = New-MaestroTuiEditor '' $true; Tests = New-MaestroTuiEditor ([string]$Settings.TestCommand); AllowDirty = $false
        DraftId = ''; Files = @(); FileIndex = 0; Focus = $(if ($Repo) { 'task' } else { 'repo' }); Button = 0; SentText = ''
    }
}

function New-MaestroTuiConfigForm($Settings) {
    return @{
        Driver = [string]$Settings.Driver; Reviewer = [string]$Settings.Reviewer; Reasoning = [string]$Settings.Reasoning
        Subagents = $(if ($Settings.Subagents -eq 'enabled') { 'activados' } else { 'desactivados' })
        Parallel = New-MaestroTuiEditor ([string]$Settings.SubagentsMaxParallel); Preferred = New-MaestroTuiEditor ([string]$Settings.SubagentsPreferred)
        Focus = 0
    }
}

function Set-MaestroTuiNotice([hashtable]$App, [string]$Text, [string]$Kind = 'info') {
    $life = if ($Kind -eq 'err') { 12000 } else { 5000 }
    $App.Notice = @{ Text = ($Text -replace "\s*`r?`n\s*", ' ').Trim(); Kind = $Kind; Until = $App.Tick.ElapsedMilliseconds + $life }
}

function Update-MaestroTuiRepo([hashtable]$App, [string]$Path) {
    $Path = ([string]$Path).Trim().Trim('"')
    $info = @{ Path = ''; Name = ''; Branch = ''; Head = ''; Clean = $true; Changes = 0; Valid = $false; Error = '' }
    if ($Path) {
        try {
            $full = Resolve-MaestroLocalPath $Path
            $info.Path = $full; $info.Name = Split-Path -Leaf $full.TrimEnd('\', '/')
            if (-not (Test-Path -LiteralPath $full -PathType Container)) { $info.Error = 'La carpeta no existe.' }
            elseif (-not (Test-GitRepo $full)) { $info.Error = 'No es un repositorio Git.' }
            else {
                $snap = Get-RepoSnapshot $full
                $info.Branch = [string]$snap.Branch
                $info.Head = if ([string]$snap.Head -match '^[0-9a-f]{7,}$') { ([string]$snap.Head).Substring(0, 7) } else { [string]$snap.Head }
                $info.Clean = [bool]$snap.Clean
                $info.Changes = @(([string]$snap.Porcelain -split "`n") | Where-Object { $_ }).Count
                $info.Valid = $true
            }
        }
        catch { $info.Error = $_.Exception.Message }
    }
    $App.Repo = $info
}

# Cambiar de repositorio actualiza panel, formulario y filtro de ejecuciones a la vez.
function Set-MaestroTuiRepo([hashtable]$App, [string]$Path) {
    Update-MaestroTuiRepo $App $Path
    $shown = if ($App.Repo.Valid) { $App.Repo.Path } else { ([string]$Path).Trim().Trim('"') }
    $App.Task.Repo = New-MaestroTuiEditor $shown
    $App.Task.RepoCommitted = $shown
    $App.RunList.Index = 0; $App.RunList.Top = 0
    Update-MaestroTuiVisibleRuns $App
    if ($App.Repo.Valid) { Set-MaestroTuiNotice $App "Repositorio activo: $($App.Repo.Name) ($($App.Repo.Branch))." 'ok' }
    elseif ($App.Repo.Error) { Set-MaestroTuiNotice $App "$($App.Repo.Error) $shown" 'err' }
}

function Update-MaestroTuiAgents([hashtable]$App) {
    $App.Agents = @(foreach ($name in @('codex', 'claude')) { @{ Name = $name; Label = (Format-MaestroDriver $name); Installed = [bool](Test-MaestroCommand $name) } })
}

function Test-MaestroTuiSamePath([string]$Left, [string]$Right) {
    if (-not $Left -or -not $Right) { return $false }
    try { return [IO.Path]::GetFullPath($Left).TrimEnd('\', '/') -ieq [IO.Path]::GetFullPath($Right).TrimEnd('\', '/') } catch { return $false }
}

function Update-MaestroTuiRuns([hashtable]$App) {
    $selected = Get-MaestroTuiSelectedRun $App
    $App.Runs = @(Get-MaestroRunSummaries $App.Settings.RuntimePath)
    $App.Details = @{}
    Update-MaestroTuiVisibleRuns $App $(if ($selected) { $selected.Directory } else { '' })
}

function Update-MaestroTuiVisibleRuns([hashtable]$App, [string]$Keep = '') {
    $repo = $App.Repo.Path
    $App.Visible = @(if ($App.Filter -eq 'repo' -and $repo) { $App.Runs | Where-Object { Test-MaestroTuiSamePath $_.Repo $repo } } else { $App.Runs })
    if ($Keep) { for ($i = 0; $i -lt $App.Visible.Count; $i++) { if ($App.Visible[$i].Directory -eq $Keep) { $App.RunList.Index = $i } } }
    $App.RunList.Index = [Math]::Max(0, [Math]::Min([int]$App.RunList.Index, $App.Visible.Count - 1))
}

function Get-MaestroTuiSelectedRun([hashtable]$App) {
    if (-not $App.Visible -or -not $App.Visible.Count) { return $null }
    return $App.Visible[[Math]::Max(0, [Math]::Min([int]$App.RunList.Index, $App.Visible.Count - 1))]
}

function Get-MaestroTuiRecentRepos([hashtable]$App) {
    $seen = @{}
    $repos = New-Object 'Collections.Generic.List[string]'
    foreach ($path in @($App.Repo.Path, $App.Settings.Repo) + @($App.Runs | ForEach-Object { $_.Repo })) {
        if (-not $path) { continue }
        $key = ([string]$path).TrimEnd('\', '/').ToLowerInvariant()
        if ($seen.ContainsKey($key)) { continue }
        $seen[$key] = $true
        $repos.Add([string]$path)
        if ($repos.Count -ge 12) { break }
    }
    return @($repos.ToArray())
}

function Get-MaestroTuiStatus([string]$Status) {
    switch ($Status) {
        'completed' { return @{ Label = 'completado'; Style = 'ok' } }
        'answered' { return @{ Label = 'respondió'; Style = 'ok' } }
        'running' { return @{ Label = 'en curso'; Style = 'warn' } }
        'pending' { return @{ Label = 'pendiente'; Style = 'muted' } }
        'dry_run' { return @{ Label = 'vista previa'; Style = 'muted' } }
        'blocked_by_usage_limit' { return @{ Label = 'sin cuota'; Style = 'warn' } }
        'interrupted' { return @{ Label = 'interrumpido'; Style = 'warn' } }
        'tests_failed' { return @{ Label = 'pruebas fallidas'; Style = 'err' } }
        'tests_timeout' { return @{ Label = 'pruebas sin tiempo'; Style = 'err' } }
        'failed_infrastructure' { return @{ Label = 'fallo de entorno'; Style = 'err' } }
        'invariant_violation' { return @{ Label = 'bloqueado'; Style = 'err' } }
        'failed' { return @{ Label = 'falló'; Style = 'err' } }
        default { return @{ Label = $(if ($Status) { $Status } else { 'sin estado' }); Style = 'muted' } }
    }
}

function Format-MaestroTuiAge([string]$Stamp) {
    $when = [datetime]::MinValue
    if (-not [datetime]::TryParseExact($Stamp, 'yyyy-MM-dd HH:mm:ss', [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$when)) { return '' }
    $span = (Get-Date) - $when
    if ($span.TotalMinutes -lt 1) { return 'ahora' }
    if ($span.TotalHours -lt 1) { return "hace $([Math]::Floor($span.TotalMinutes)) min" }
    if ($span.TotalDays -lt 1) { return "hace $([Math]::Floor($span.TotalHours)) h" }
    if ($span.TotalDays -lt 7) { return "hace $([Math]::Floor($span.TotalDays)) d" }
    return $when.ToString('yyyy-MM-dd')
}

function Format-MaestroTuiElapsed([TimeSpan]$Span) {
    if ($Span.TotalHours -ge 1) { return $Span.ToString('h\:mm\:ss') }
    return $Span.ToString('m\:ss')
}

# Las rutas largas conservan el final, que es lo que distingue un repositorio de otro.
function Format-MaestroTuiPath([string]$Path, [int]$Width) {
    if ($Width -le 1 -or -not $Path) { return '' }
    if ([Maestro.TuiCanvas]::TextWidth($Path) -le $Width) { return $Path }
    return $script:TG.ell + $Path.Substring($Path.Length - ($Width - 1))
}

function Get-MaestroTuiRunDetail([hashtable]$App, $Run) {
    if (-not $Run) { return $null }
    if ($App.Details.ContainsKey($Run.Directory)) { return $App.Details[$Run.Directory] }
    $dir = $Run.Directory
    $yaml = Join-Path $dir 'run.yaml'
    $detail = @{ Dir = $dir; Id = $Run.Id; F = @{}; Response = $false; ReviewFile = ''; ReviewStatus = ''; ReviewDriver = ''; Patch = $false; Failure = ''; Subagents = $null }
    foreach ($key in @('status', 'driver', 'role', 'requested_model', 'resolved_model', 'duration', 'exit_code', 'branch', 'timestamp', 'goal', 'reasoning', 'attachments_count', 'implement_branch', 'tests_status', 'repo_changed')) {
        $detail.F[$key] = try { Read-YamlScalar $yaml $key } catch { '' }
    }
    $detail.Response = Test-Path -LiteralPath (Join-Path $dir 'response.md') -PathType Leaf
    $detail.ReviewFile = [string](Resolve-MaestroReviewFile $dir)
    $reviewYaml = Join-Path $dir 'review.yaml'
    if (Test-Path -LiteralPath $reviewYaml -PathType Leaf) {
        $detail.ReviewStatus = Read-YamlScalar $reviewYaml 'status'
        $detail.ReviewDriver = Read-YamlScalar $reviewYaml 'driver'
    }
    $detail.Patch = Test-Path -LiteralPath (Join-Path $dir 'changes.patch') -PathType Leaf
    $failure = Join-Path $dir 'failure.txt'
    if (Test-Path -LiteralPath $failure -PathType Leaf) { $detail.Failure = ((Read-Utf8 $failure) -split "`r?`n" | Where-Object { $_.Trim() } | Select-Object -First 1) }
    $detail.Subagents = Get-MaestroTuiSubagentView $dir
    $App.Details[$dir] = $detail
    return $detail
}

# Solo observa: lee subagents.json al terminar o, mientras corre, lo que ya existe en disco.
function Get-MaestroTuiSubagentView([string]$Directory) {
    if (-not $Directory) { return $null }
    $manifest = Join-Path $Directory 'subagents.json'
    $workers = Join-Path $Directory 'subagents'
    $view = @{ Status = ''; Planner = ''; Error = ''; Agents = @() }
    if (Test-Path -LiteralPath $manifest -PathType Leaf) {
        try {
            $data = (Read-Utf8 $manifest) | ConvertFrom-Json
            $view.Status = [string]$data.status; $view.Error = [string]$data.error
            $view.Agents = @(foreach ($agent in @($data.agents)) {
                    if ($agent) { @{ Name = [string]$agent.name; Status = [string]$agent.status; Driver = [string]$agent.driver; Model = [string]$agent.model; Goal = [string]$agent.goal; Scope = (@($agent.scope) -join ', ') } }
                })
        }
        catch { $view.Status = 'unreadable'; $view.Error = 'subagents.json no se pudo leer.' }
        return $view
    }
    if (-not (Test-Path -LiteralPath $workers -PathType Container)) { return $null }
    $view.Status = 'running'
    if ((Test-Path -LiteralPath (Join-Path $workers 'planner-request.md')) -and -not (Test-Path -LiteralPath (Join-Path $workers 'planner-stdout.log'))) { $view.Planner = 'planning' }
    $view.Agents = @(Get-ChildItem -LiteralPath $workers -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '^\d{2}-' } | Sort-Object Name | ForEach-Object {
            $response = Join-Path $_.FullName 'response.md'
            $answered = (Test-Path -LiteralPath $response -PathType Leaf) -and (Get-Item -LiteralPath $response).Length -gt 0
            @{ Name = ($_.Name -replace '^\d{2}-', ''); Status = $(if ($answered) { 'answered' } else { 'running' }); Driver = ''; Model = ''; Goal = ''; Scope = '' }
        })
    return $view
}

# ---------------------------------------------------------------- comandos en segundo plano

function Start-MaestroTuiJob([hashtable]$App, [string[]]$Arguments, [hashtable]$Meta) {
    if ($App.Job -and -not $App.Job.Done) {
        Set-MaestroTuiNotice $App 'Ya hay un comando en curso. Espera a que termine o detenlo con Ctrl+X.' 'err'
        return $false
    }
    # Instantánea previa al lanzamiento: el run de este comando será la carpeta nueva, nunca una anterior.
    $runtime = $App.Settings.RuntimePath
    $folder = if ($Meta.Kind -eq 'run') { $runtime }
    elseif ($Meta.Kind -eq 'review' -and $Meta.RunDir) { if (Test-PathInside $runtime $Meta.RunDir) { Join-Path $Meta.RunDir 'reviews' } else { Join-Path $runtime 'reviews' } }
    else { '' }
    $known = @{}
    if ($folder) { foreach ($dir in @(Get-ChildItem -LiteralPath $folder -Directory -ErrorAction SilentlyContinue)) { $known[$dir.Name] = $true } }
    try { $session = Start-MaestroCommandProcess $App.EntryPoint $Arguments }
    catch { Set-MaestroTuiNotice $App "No pude iniciar el comando: $($_.Exception.Message)" 'err'; return $false }
    foreach ($key in $Meta.Keys) { $session[$key] = $Meta[$key] }
    foreach ($key in @('Label', 'Task', 'RunDir', 'Repo')) { if (-not $session.ContainsKey($key)) { $session[$key] = '' } }
    $session.Folder = $folder; $session.Known = $known
    $session.Stage = 'Iniciando'; $session.Outcome = ''; $session.RunId = ''; $session.SubRoot = ''; $session.Subagents = $null
    $session.Parsed = 0; $session.View = @{ Width = 0; Count = 0; Rows = (New-Object 'Collections.Generic.List[object]') }
    $App.Job = $session
    $App.Log = @{ Top = 0; Follow = $true }
    $App.Screen = 'activity'
    $App.Reader = $null
    return $true
}

# Las etapas salen de lo que el core ya imprime; la TUI no interpreta nada que el core no diga.
function Update-MaestroTuiJobStage([hashtable]$Job) {
    for ($i = $Job.Parsed; $i -lt $Job.Lines.Count; $i++) {
        $line = [string]$Job.Lines[$i]
        if ($line -match '^Ejecutando con (.+?)\.*$') { $Job.Stage = "Agente principal en curso ($($Matches[1]))" }
        elseif ($line -match 'Evaluando investigaciones') { $Job.Stage = 'Planificando subagentes' }
        elseif ($line -match '^\[--\] Subagentes: (\d+), maximo paralelo: (\d+)') { $Job.Stage = "$($Matches[1]) subagentes en paralelo (máx. $($Matches[2]))" }
        elseif ($line -match '^Revisando run') { $Job.Stage = 'Revisión en curso' }
        elseif ($line -match '^(Run|Review): ([0-9a-f]{8})\s*$') { $Job.RunId = $Matches[2] }
        elseif ($line -match '^\[(OK|XX|!!)\]\s*(.+)$') { $Job.Outcome = $Matches[2] }
    }
    $Job.Parsed = $Job.Lines.Count
}

function Update-MaestroTuiJobRun([hashtable]$App) {
    $job = $App.Job
    if (-not $job -or -not $job.Folder) { return $false }
    if (-not $job.SubRoot) {
        foreach ($dir in @(Get-ChildItem -LiteralPath $job.Folder -Directory -ErrorAction SilentlyContinue | Where-Object { -not $job.Known.ContainsKey($_.Name) } | Sort-Object CreationTime)) {
            if ($job.Kind -eq 'run') {
                # Un run de otra terminal que empezó a la vez no se confunde con el nuestro.
                $repo = try { Read-YamlScalar (Join-Path $dir.FullName 'run.yaml') 'repo' } catch { '' }
                if (-not $repo -or ($job.Repo -and -not (Test-MaestroTuiSamePath $repo $job.Repo))) { continue }
                $job.RunDir = $dir.FullName
                # El panel muestra el run en curso desde que existe, no solo al terminar.
                Update-MaestroTuiRuns $App
            }
            $job.SubRoot = $dir.FullName
            break
        }
    }
    if (-not $job.SubRoot) { return $false }
    $job.Subagents = Get-MaestroTuiSubagentView $job.SubRoot
    return $true
}

function Update-MaestroTuiTick([hashtable]$App) {
    $changed = $false
    $now = $App.Tick.ElapsedMilliseconds
    $job = $App.Job
    if ($job -and -not $job.Done) {
        if (Receive-MaestroCommandOutput $job) { Update-MaestroTuiJobStage $job; $changed = $true }
        if ($job.Done) { Complete-MaestroTuiJob $App; $changed = $true }
        else {
            if ($now - $App.LastSpin -ge 250) { $App.LastSpin = $now; $App.Spin++; $changed = $true }
            if ($now - $App.LastPoll -ge 1000) { $App.LastPoll = $now; if (Update-MaestroTuiJobRun $App) { $changed = $true } }
        }
    }
    if ($App.Notice -and $now -gt $App.Notice.Until) { $App.Notice = $null; $changed = $true }
    return $changed
}

function Complete-MaestroTuiJob([hashtable]$App) {
    $job = $App.Job
    [void](Update-MaestroTuiJobRun $App)
    $elapsed = Format-MaestroTuiElapsed $job.Watch.Elapsed
    $job.Result = if ($job.Cancelled) { 'cancelled' } elseif ($job.ExitCode -eq 0) { 'ok' } elseif ($job.ExitCode -eq 3) { 'quota' } else { 'failed' }
    switch ($job.Result) {
        'ok' { Set-MaestroTuiNotice $App "$($job.Label) terminó en $elapsed." 'ok' }
        'quota' { Set-MaestroTuiNotice $App "$($job.Label): el driver está limitado por cuota. No se reintenta." 'err' }
        'cancelled' { Set-MaestroTuiNotice $App 'Comando detenido. El repositorio original no se toca; el run puede quedar como en curso.' 'err' }
        default { Set-MaestroTuiNotice $App "$($job.Label) terminó con código $($job.ExitCode). Revisa la salida en Actividad." 'err' }
    }
    if ($job.Arguments[0] -eq 'update' -and $job.Arguments -contains '--check') { $App.Tools.UpdateChecked = $job.ExitCode -eq 0 }
    if ($job.Arguments[0] -in @('run', 'review')) {
        Update-MaestroTuiRuns $App
        if ($job.RunDir) { Update-MaestroTuiVisibleRuns $App $job.RunDir }
        if ($App.Repo.Path) { Update-MaestroTuiRepo $App $App.Repo.Path }
    }
}

function Stop-MaestroTuiJob([hashtable]$App) {
    if (-not $App.Job -or $App.Job.Done) { return }
    $App.Job.Cancelled = $true
    try { Stop-MaestroProcessTree $App.Job.Id; Set-MaestroTuiNotice $App 'Deteniendo el comando…' }
    catch { Set-MaestroTuiNotice $App "No pude detener el comando: $($_.Exception.Message)" 'err' }
}

# ---------------------------------------------------------------- acciones

function Get-MaestroTuiDraft([hashtable]$App) {
    if (-not $App.Task.DraftId) { $App.Task.DraftId = [guid]::NewGuid().ToString('N') }
    return Join-Path (Join-Path $App.Settings.RuntimePath 'drafts') $App.Task.DraftId
}

function Update-MaestroTuiFiles([hashtable]$App) {
    $App.Task.Files = if ($App.Task.DraftId) { @(Get-MaestroAttachmentFiles (Get-MaestroTuiDraft $App)) } else { @() }
    $App.Task.FileIndex = [Math]::Max(0, [Math]::Min([int]$App.Task.FileIndex, $App.Task.Files.Count - 1))
}

function Save-MaestroTuiDraftText([hashtable]$App) {
    if (-not $App.Task.DraftId) { return }
    $draft = Get-MaestroTuiDraft $App
    if (Test-Path -LiteralPath $draft -PathType Container) { Write-Utf8 (Join-Path $draft 'task.txt') $App.Task.Text.Text }
}

# Los adjuntos se copian al borrador al añadirlos: el original puede cambiar después sin afectar la tarea.
function Add-MaestroTuiAttachment([hashtable]$App, [string]$Path, [bool]$Clipboard = $false) {
    if ($App.Repo.Path) { Assert-MaestroRuntimeOutside $App.Settings.RuntimePath $App.Repo.Path }
    $directory = Join-Path (Get-MaestroTuiDraft $App) 'attachments'
    $saved = if ($Clipboard) { Save-MaestroClipboard $directory } else { Save-MaestroAttachment $directory ([string]$Path).Trim().Trim('"') }
    Update-MaestroTuiFiles $App
    if ($saved.Attached) { Save-MaestroTuiDraftText $App; $App.Task.FileIndex = $App.Task.Files.Count - 1 }
    Set-MaestroTuiNotice $App $saved.Message $(if ($saved.Attached) { 'ok' } else { 'err' })
}

function Remove-MaestroTuiAttachment([hashtable]$App) {
    if (-not $App.Task.Files.Count) { return }
    $file = [string]$App.Task.Files[$App.Task.FileIndex]
    $directory = Join-Path (Get-MaestroTuiDraft $App) 'attachments'
    if (-not (Test-PathInside $directory $file)) { throw 'El adjunto no pertenece a este borrador.' }
    Remove-Item -LiteralPath $file -Force
    Update-MaestroTuiFiles $App
    Set-MaestroTuiNotice $App "Adjunto quitado: $([IO.Path]::GetFileName($file))."
}

function Get-MaestroTuiTaskValues([hashtable]$App) {
    $task = $App.Task
    return @{ repo = $task.Repo.Text; driver = $task.Driver; role = $task.Role; reasoning = $task.Effort; task = $task.Text.Text; tests = $task.Tests.Text; allowDirty = ($task.AllowDirty -and $task.Role -ne 'implement') }
}

function Invoke-MaestroTuiRunTask([hashtable]$App, [bool]$Preview) {
    Confirm-MaestroTuiTaskRepo $App
    $task = $App.Task
    $values = Get-MaestroTuiTaskValues $App
    try {
        $arguments = @(New-MaestroTaskArguments $values @() $(if ($task.Files.Count) { $task.DraftId } else { '' }) $Preview)
        if (-not $App.Repo.Valid) { throw "$($App.Repo.Error) Elige un repositorio Git válido." }
        Assert-MaestroRuntimeOutside $App.Settings.RuntimePath $App.Repo.Path
    }
    catch {
        $message = $_.Exception.Message
        $task.Focus = if ($message -match 'tarea') { 'task' } else { 'repo' }
        Set-MaestroTuiNotice $App $message 'err'
        return
    }
    Save-MaestroTuiDraftText $App
    $meta = @{ Kind = 'run'; Label = $(if ($Preview) { 'Vista previa' } else { 'Tarea' }); Task = $values.task; Repo = $App.Repo.Path; Role = $values.role; Driver = $values.driver }
    if (Start-MaestroTuiJob $App $arguments $meta) { $task.SentText = $values.task }
}

function Confirm-MaestroTuiTaskRepo([hashtable]$App) {
    $text = $App.Task.Repo.Text.Trim().Trim('"')
    if ($text -eq $App.Task.RepoCommitted) { return }
    Set-MaestroTuiRepo $App $text
}

function Open-MaestroTuiReader([hashtable]$App, [string]$Title, [string]$Text, [string]$Path = '', [string]$Kind = 'markdown') {
    $App.Reader = @{ Title = $Title; Text = $Text; Path = $Path; Kind = $Kind; Top = 0; Rows = $null; Width = 0; Height = 10 }
}

function Open-MaestroTuiRunFile([hashtable]$App, [string]$Dir, [string]$Which) {
    if (-not $Dir) { Set-MaestroTuiNotice $App 'No hay un run seleccionado.' 'err'; return }
    switch ($Which) {
        'review' {
            $path = Resolve-MaestroReviewFile $Dir
            $name = 'Revisión'
            $missing = 'Este run todavía no tiene revisión. Pulsa r para crearla.'
        }
        'handoff' {
            $path = Join-Path $Dir 'handoff.md'
            $name = 'Contexto del run'
            $missing = 'Este run no tiene handoff.md.'
        }
        default {
            $path = Join-Path $Dir 'response.md'
            $name = 'Respuesta'
            $missing = 'Este run no tiene response.md (el runtime está incompleto o sigue en curso).'
        }
    }
    if (-not $path -or -not (Test-Path -LiteralPath $path -PathType Leaf)) {
        Set-MaestroTuiNotice $App $missing 'err'
        return
    }
    $text = Read-Utf8 $path
    if (-not $text.Trim()) { Set-MaestroTuiNotice $App "$([IO.Path]::GetFileName($path)) está vacío." 'err'; return }
    Open-MaestroTuiReader $App "$name $($script:TG.sep) $(Split-Path -Leaf $Dir)" $text $path 'markdown'
}

function Open-MaestroTuiDiff([hashtable]$App, [string]$Dir) {
    if (-not $Dir) { Set-MaestroTuiNotice $App 'No hay un run seleccionado.' 'err'; return }
    $result = Invoke-MaestroCommandCapture $App.EntryPoint @('diff', '--', $Dir)
    if ($result.Code -ne 0) { Set-MaestroTuiNotice $App $(if ($result.Text) { $result.Text } else { "diff terminó con código $($result.Code)." }) 'err'; return }
    if (-not $result.Text.Trim()) { Set-MaestroTuiNotice $App 'El run no tiene cambios que mostrar.'; return }
    Open-MaestroTuiReader $App "Cambios $($script:TG.sep) $(Split-Path -Leaf $Dir)" $result.Text '' 'diff'
}

function Get-MaestroTuiRunActions([hashtable]$App, [hashtable]$Detail) {
    $dir = $Detail.Dir
    $reviewer = Format-MaestroDriver ([string]$App.Settings.Reviewer)
    $items = @(@{ Label = 'Ver respuesta'; Key = 'v'; Action = @{ Do = 'response'; Dir = $dir } })
    if (Test-Path -LiteralPath (Join-Path $dir 'handoff.md') -PathType Leaf) {
        $items += @{ Label = 'Ver contexto guardado'; Key = 'h'; Action = @{ Do = 'handoff'; Dir = $dir } }
    }
    if ($Detail.ReviewFile) { $items += @{ Label = 'Ver revisión'; Key = 'w'; Action = @{ Do = 'reviewText'; Dir = $dir } } }
    elseif ($Detail.F.status -ne 'running') { $items += @{ Label = "Revisar (revisor configurado: $reviewer)"; Key = 'r'; Action = @{ Do = 'confirmReview'; Dir = $dir } } }
    if ($Detail.F.role -eq 'implement' -or $Detail.Patch) { $items += @{ Label = 'Ver cambios (diff)'; Key = 'd'; Action = @{ Do = 'diff'; Dir = $dir } } }
    $items += @(
        @{ Label = 'Abrir carpeta del run'; Key = 'o'; Action = @{ Do = 'open'; Dir = $dir } },
        @{ Label = 'Abrir respuesta en el visor del sistema'; Key = 'e'; Action = @{ Do = 'external'; Path = (Join-Path $dir 'response.md') } },
        @{ Label = 'Copiar ruta del run'; Key = 'c'; Action = @{ Do = 'copy'; Text = $dir; Done = 'Ruta del run copiada.' } }
    )
    return $items
}

function Show-MaestroTuiConfirm([hashtable]$App, [string]$Title, [string]$Message, [hashtable]$Action, [string]$Yes = 'Continuar') {
    $App.Overlay = @{ Kind = 'confirm'; Title = $Title; Message = $Message; Action = $Action; Yes = $Yes; Choice = 1 }
}

function Show-MaestroTuiPrompt([hashtable]$App, [string]$Title, [string]$Hint, [string]$Value, [hashtable]$Action) {
    $App.Overlay = @{ Kind = 'prompt'; Title = $Title; Hint = $Hint; Editor = (New-MaestroTuiEditor $Value); Action = $Action }
}

function Show-MaestroTuiRepoPicker([hashtable]$App) {
    $items = @(foreach ($repo in (Get-MaestroTuiRecentRepos $App)) { @{ Label = (Split-Path -Leaf $repo.TrimEnd('\', '/')); Hint = $repo; Action = @{ Do = 'repo'; Value = $repo } } })
    $items += @{ Label = 'Escribir otra ruta…'; Hint = 'También puedes arrastrar una carpeta a la terminal.'; Key = 'e'; Action = @{ Do = 'repoPrompt' } }
    $App.Overlay = @{ Kind = 'picker'; Title = 'Repositorio'; Items = $items; List = @{ Index = 0; Top = 0 } }
}

function Request-MaestroTuiQuit([hashtable]$App) {
    if ($App.Job -and -not $App.Job.Done) {
        Show-MaestroTuiConfirm $App 'Hay un comando en curso' "Salir detendrá $($App.Job.Label.ToLowerInvariant()). El repositorio original no se toca; el run puede quedar como en curso." @{ Do = 'quit' } 'Detener y salir'
        return
    }
    $text = $App.Task.Text.Text.Trim()
    if ($text -and $text -ne $App.Task.SentText.Trim()) {
        Show-MaestroTuiConfirm $App 'Tarea sin ejecutar' 'Si sales ahora se pierde el texto de la tarea (los adjuntos quedan en su borrador).' @{ Do = 'quit' } 'Salir'
        return
    }
    Invoke-MaestroTuiAction $App @{ Do = 'quit' }
}

function Invoke-MaestroTuiAction([hashtable]$App, [hashtable]$Action) {
    try {
        switch ($Action.Do) {
            'quit' {
                Stop-MaestroTuiJob $App
                if ($App.Task.Files.Count) { Save-MaestroTuiDraftText $App; $App.ExitNotes.Add("Borrador con adjuntos conservado: $(Get-MaestroTuiDraft $App)") }
                $App.Quit = $true
            }
            'response' { Open-MaestroTuiRunFile $App $Action.Dir 'response' }
            'handoff' { Open-MaestroTuiRunFile $App $Action.Dir 'handoff' }
            'reviewText' { Open-MaestroTuiRunFile $App $Action.Dir 'review' }
            'confirmReview' {
                $reviewer = Format-MaestroDriver ([string]$App.Settings.Reviewer)
                Show-MaestroTuiConfirm $App 'Crear revisión' "Maestro lanzará una revisión de solo lectura (revisor configurado: $reviewer; los runs implement se revisan con la otra familia). Puede consumir cuota." @{ Do = 'review'; Dir = $Action.Dir } 'Revisar'
            }
            'review' {
                $goal = try { Read-YamlScalar (Join-Path $Action.Dir 'run.yaml') 'goal' } catch { '' }
                [void](Start-MaestroTuiJob $App @('review', '--', $Action.Dir) @{ Kind = 'review'; Label = 'Revisión'; Task = $goal; RunDir = $Action.Dir })
            }
            'diff' { Open-MaestroTuiDiff $App $Action.Dir }
            'open' { Invoke-MaestroExplorer $Action.Dir $false; Set-MaestroTuiNotice $App 'Carpeta abierta en el Explorador.' }
            'external' {
                if (-not (Test-Path -LiteralPath $Action.Path -PathType Leaf)) { throw 'No hay un archivo que abrir.' }
                Show-MaestroDocument $Action.Path '' $false
                Set-MaestroTuiNotice $App 'Documento abierto en el visor del sistema.'
            }
            'copy' { Set-MaestroTuiClipboardText $Action.Text; Set-MaestroTuiNotice $App $Action.Done 'ok' }
            'repo' { Set-MaestroTuiRepo $App $Action.Value }
            'repoPrompt' { Show-MaestroTuiPrompt $App 'Ruta del repositorio' 'Escribe o pega la ruta, o arrastra la carpeta a la terminal. Enter confirma, Esc cancela.' $App.Repo.Path @{ Do = 'repo' } }
            'attach' { if ($Action.Value.Trim()) { Add-MaestroTuiAttachment $App $Action.Value } }
            'capture' { Add-MaestroTuiAttachment $App '' $true }
            'tool' { [void](Start-MaestroTuiJob $App $Action.Args @{ Kind = 'tool'; Label = $Action.Label }) }
            'view' { if ($Action.Value.Trim()) { [void](Start-MaestroTuiJob $App @('view', '--', $Action.Value.Trim().Trim('"')) @{ Kind = 'tool'; Label = 'Ver documento' }) } }
            'stop' { Stop-MaestroTuiJob $App }
            'clearTask' { $App.Task = New-MaestroTuiTask $App.Settings $App.Repo.Path; Set-MaestroTuiNotice $App 'Formulario listo para una tarea nueva.' }
        }
    }
    catch { Set-MaestroTuiNotice $App $_.Exception.Message 'err' }
}

function Save-MaestroTuiConfig([hashtable]$App) {
    $form = $App.Tools.Config
    $values = @{
        'driver.default' = $form.Driver; 'review.driver' = $form.Reviewer; 'reasoning.default' = $form.Reasoning
        'subagents.enabled' = $(if ($form.Subagents -eq 'activados') { 'true' } else { 'false' })
        'subagents.max_parallel' = $form.Parallel.Text; 'subagents.preferred' = $form.Preferred.Text
    }
    try { Set-MaestroConfigValues $App.UserConfigPath $values }
    catch { Set-MaestroTuiNotice $App $_.Exception.Message 'err'; return }
    $App.Settings = Get-MaestroSettings (ConvertFrom-MaestroArguments @('run')) $App.ConfigPath $App.UserConfigPath
    $script:MaestroSettings = $App.Settings
    # Las próximas tareas parten de los nuevos valores, como en la GUI.
    $App.Task.Driver = $App.Settings.Driver; $App.Task.Effort = $App.Settings.Reasoning
    $App.Tools.UpdateChecked = $false
    Set-MaestroTuiNotice $App 'Configuración guardada en tus preferencias, fuera del repositorio.' 'ok'
}

# ---------------------------------------------------------------- teclado

function Invoke-MaestroTuiKey([hashtable]$App, [hashtable]$Key) {
    # Atajos con modificador: funcionan también mientras se escribe.
    if ($Key.Name -match '^Alt\+D([1-4])$') { $App.Overlay = $null; $App.Reader = $null; Set-MaestroTuiScreen $App ([int]$Matches[1]); return }
    switch ($Key.Name) {
        { $_ -in @('Ctrl+Q', 'Ctrl+C') } { if ($App.Overlay -and $App.Overlay.Action.Do -eq 'quit') { return }; Request-MaestroTuiQuit $App; return }
        'Ctrl+X' { if ($App.Job -and -not $App.Job.Done) { Show-MaestroTuiConfirm $App 'Detener el comando' 'Una tarea interrumpida no se reintenta. El repositorio original no se toca.' @{ Do = 'stop' } 'Detener' }; return }
        'F1' { $App.Overlay = @{ Kind = 'help' }; return }
        'Ctrl+N' {
            $App.Overlay = $null; $App.Reader = $null
            if ($App.Screen -eq 'task' -and $App.Task.Text.Text.Trim()) { Show-MaestroTuiConfirm $App 'Nueva tarea' 'El formulario actual se vacía.' @{ Do = 'clearTask' } 'Vaciar' }
            $App.Screen = 'task'
            return
        }
        { $_ -in @('F5', 'Ctrl+R') } {
            Update-MaestroTuiRepo $App $App.Repo.Path; Update-MaestroTuiAgents $App; Update-MaestroTuiRuns $App
            Set-MaestroTuiNotice $App 'Repositorio y ejecuciones actualizados.'
            return
        }
    }
    if ($App.Overlay) { Invoke-MaestroTuiOverlayKey $App $Key; return }
    if ($App.Reader) { Invoke-MaestroTuiReaderKey $App $Key; return }
    if ($Key.Name -eq 'Char' -and -not (Test-MaestroTuiTyping $App)) {
        $handled = $true
        switch -CaseSensitive ([string]$Key.Char) {
            { $_ -in @('1', '2', '3', '4') } { Set-MaestroTuiScreen $App ([int][string]$_) }
            '?' { $App.Overlay = @{ Kind = 'help' } }
            'q' { Request-MaestroTuiQuit $App }
            'n' { $App.Screen = 'task' }
            default { $handled = $false }
        }
        if ($handled) { return }
    }
    switch ($App.Screen) {
        'home' { Invoke-MaestroTuiHomeKey $App $Key }
        'task' { Invoke-MaestroTuiTaskKey $App $Key }
        'activity' { Invoke-MaestroTuiActivityKey $App $Key }
        'tools' { Invoke-MaestroTuiToolsKey $App $Key }
    }
}

function Set-MaestroTuiScreen([hashtable]$App, [int]$Number) {
    $App.Screen = @('home', 'task', 'activity', 'tools')[[Math]::Max(1, [Math]::Min(4, $Number)) - 1]
}

# En la pantalla de tarea y en los campos de texto de configuración las letras son texto, no atajos.
function Test-MaestroTuiTyping([hashtable]$App) {
    if ($App.Screen -eq 'task') { return $true }
    return $App.Screen -eq 'tools' -and $App.Tools.Focus -eq 'config' -and $App.Tools.Config.Focus -in @(4, 5)
}

function Invoke-MaestroTuiOverlayKey([hashtable]$App, [hashtable]$Key) {
    $overlay = $App.Overlay
    switch ($overlay.Kind) {
        'help' { if ($Key.Name -in @('Escape', 'Enter') -or ($Key.Name -eq 'Char' -and [string]$Key.Char -in @('?', 'q', ' '))) { $App.Overlay = $null } }
        'confirm' {
            $choice = $null
            if ($Key.Name -in @('LeftArrow', 'RightArrow', 'Tab', 'Shift+Tab')) { $overlay.Choice = 1 - $overlay.Choice }
            elseif ($Key.Name -eq 'Escape') { $choice = 1 }
            elseif ($Key.Name -eq 'Enter') { $choice = $overlay.Choice }
            elseif ($Key.Name -eq 'Char' -and [string]$Key.Char -in @('s', 'S', 'y', 'Y')) { $choice = 0 }
            elseif ($Key.Name -eq 'Char' -and [string]$Key.Char -in @('n', 'N')) { $choice = 1 }
            if ($null -ne $choice) {
                $App.Overlay = $null
                if ($choice -eq 0) { Invoke-MaestroTuiAction $App $overlay.Action }
            }
        }
        'picker' {
            if ($Key.Name -eq 'Escape') { $App.Overlay = $null; return }
            if (Update-MaestroTuiList $overlay.List $overlay.Items.Count $Key 8) { return }
            $item = $null
            if ($Key.Name -eq 'Enter' -and $overlay.Items.Count) { $item = $overlay.Items[$overlay.List.Index] }
            elseif ($Key.Name -eq 'Char') { $item = @($overlay.Items | Where-Object { $_.Key -and $_.Key -ceq [string]$Key.Char } | Select-Object -First 1)[0] }
            if ($item) { $App.Overlay = $null; Invoke-MaestroTuiAction $App $item.Action }
        }
        'prompt' {
            if ($Key.Name -eq 'Escape') { $App.Overlay = $null; return }
            if ((Update-MaestroTuiEditor $overlay.Editor $Key 200) -eq 'submit') {
                $action = $overlay.Action.Clone(); $action.Value = $overlay.Editor.Text
                $App.Overlay = $null
                Invoke-MaestroTuiAction $App $action
            }
        }
    }
}

function Invoke-MaestroTuiReaderKey([hashtable]$App, [hashtable]$Key) {
    $reader = $App.Reader
    $page = [Math]::Max(1, $reader.Height - 1)
    $name = if ($Key.Name -eq 'Char') { 'Char:' + [string]$Key.Char } else { $Key.Name }
    switch -CaseSensitive ($name) {
        { $_ -in @('UpArrow', 'Char:k') } { $reader.Top-- }
        { $_ -in @('DownArrow', 'Char:j') } { $reader.Top++ }
        { $_ -in @('PageUp', 'Char:b') } { $reader.Top -= $page }
        { $_ -in @('PageDown', 'Char: ') } { $reader.Top += $page }
        { $_ -in @('Home', 'Char:g') } { $reader.Top = 0 }
        { $_ -in @('End', 'Char:G') } { $reader.Top = [int]::MaxValue }
        { $_ -in @('Escape', 'Char:q', 'Backspace') } { $App.Reader = $null }
        'Char:c' { Invoke-MaestroTuiAction $App @{ Do = 'copy'; Text = $reader.Text; Done = 'Texto copiado al portapapeles.' } }
        'Char:o' { if ($reader.Path) { Invoke-MaestroTuiAction $App @{ Do = 'external'; Path = $reader.Path } } }
    }
}

function Invoke-MaestroTuiHomeKey([hashtable]$App, [hashtable]$Key) {
    if (Update-MaestroTuiList $App.RunList $App.Visible.Count $Key $App.Layout.ListPage) { return }
    $run = Get-MaestroTuiSelectedRun $App
    $detail = Get-MaestroTuiRunDetail $App $run
    if ($Key.Name -eq 'Enter') {
        if ($detail) { $App.Overlay = @{ Kind = 'picker'; Title = "Run $($run.Id)"; Items = (Get-MaestroTuiRunActions $App $detail); List = @{ Index = 0; Top = 0 } } }
        else { $App.Screen = 'task' }
        return
    }
    if ($Key.Name -ne 'Char') { return }
    $char = [string]$Key.Char
    if ($char -ceq 'f') {
        $App.Filter = if ($App.Filter -eq 'repo') { 'all' } else { 'repo' }
        Update-MaestroTuiVisibleRuns $App $(if ($run) { $run.Directory } else { '' })
        return
    }
    if ($char -ceq 'p') { Show-MaestroTuiRepoPicker $App; return }
    $actions = @{ v = 'response'; w = 'reviewText'; r = 'confirmReview'; d = 'diff'; o = 'open' }
    if ($actions.ContainsKey($char)) {
        if (-not $detail) { Set-MaestroTuiNotice $App 'No hay una ejecución seleccionada.' 'err'; return }
        Invoke-MaestroTuiAction $App @{ Do = $actions[$char]; Dir = $detail.Dir }
    }
}

function Get-MaestroTuiTaskFields([hashtable]$Task) {
    $fields = @('repo', 'driver', 'role')
    if ($Task.Driver -eq 'codex') { $fields += 'effort' }
    $fields += @('task', 'files')
    $fields += $(if ($Task.Role -eq 'implement') { 'tests' } else { 'dirty' })
    return $fields + 'actions'
}

function Move-MaestroTuiTaskFocus([hashtable]$App, [int]$Step, [bool]$Wrap = $false) {
    $task = $App.Task
    $fields = @(Get-MaestroTuiTaskFields $task)
    $index = [array]::IndexOf($fields, $task.Focus)
    $next = $index + $Step
    if ($Wrap) { $next = ($next + $fields.Count) % $fields.Count }
    $next = [Math]::Max(0, [Math]::Min($fields.Count - 1, $next))
    if ($task.Focus -eq 'repo' -and $fields[$next] -ne 'repo') { Confirm-MaestroTuiTaskRepo $App }
    $task.Focus = $fields[$next]
}

function Step-MaestroTuiChoice([string[]]$Options, [string]$Current, [int]$Step) {
    $index = [array]::IndexOf($Options, $Current)
    if ($index -lt 0) { $index = 0 }
    return $Options[[Math]::Max(0, [Math]::Min($Options.Count - 1, $index + $Step))]
}

function Invoke-MaestroTuiTaskKey([hashtable]$App, [hashtable]$Key) {
    $task = $App.Task
    switch ($Key.Name) {
        { $_ -in @('Ctrl+E', 'Ctrl+Enter') } { Invoke-MaestroTuiRunTask $App $false; return }
        'Ctrl+P' { Invoke-MaestroTuiRunTask $App $true; return }
        'Alt+V' { Invoke-MaestroTuiAction $App @{ Do = 'capture' }; return }
        'Shift+Tab' { Move-MaestroTuiTaskFocus $App -1 $true; return }
        'Tab' { if (-not ($Key.Burst -and $task.Focus -eq 'task')) { Move-MaestroTuiTaskFocus $App 1 $true; return } }
        'Escape' { Confirm-MaestroTuiTaskRepo $App; $App.Screen = 'home'; return }
        'F4' { Confirm-MaestroTuiTaskRepo $App; Show-MaestroTuiRepoPicker $App; return }
    }
    $isSpace = $Key.Name -eq 'Char' -and $Key.Char -eq ' '
    switch ($task.Focus) {
        { $_ -in @('repo', 'task', 'tests') } {
            $editor = @{ repo = $task.Repo; task = $task.Text; tests = $task.Tests }[$_]
            $result = Update-MaestroTuiEditor $editor $Key $App.Layout.TaskWidth
            if ($result -eq 'up') { Move-MaestroTuiTaskFocus $App -1 }
            elseif ($result -in @('down', 'submit')) { Move-MaestroTuiTaskFocus $App 1 }
        }
        { $_ -in @('driver', 'role', 'effort', 'dirty') } {
            $field = $_
            $step = if ($Key.Name -eq 'LeftArrow') { -1 } elseif ($Key.Name -eq 'RightArrow' -or $isSpace) { 1 } else { 0 }
            if ($step) {
                $options = $script:MaestroTuiChoices[$field]
                switch ($field) {
                    'driver' { $task.Driver = Step-MaestroTuiChoice $options $task.Driver $step }
                    'role' { $task.Role = Step-MaestroTuiChoice $options $task.Role $step }
                    'effort' { $task.Effort = Step-MaestroTuiChoice $options $task.Effort $step }
                    'dirty' { $task.AllowDirty = (Step-MaestroTuiChoice $options $options[[int]$task.AllowDirty] $step) -eq $options[1] }
                }
            }
            elseif ($Key.Name -eq 'UpArrow') { Move-MaestroTuiTaskFocus $App -1 }
            elseif ($Key.Name -in @('DownArrow', 'Enter')) { Move-MaestroTuiTaskFocus $App 1 }
        }
        'files' {
            switch ($Key.Name) {
                'Enter' { Show-MaestroTuiPrompt $App 'Adjuntar archivo' 'Ruta de un archivo o imagen de hasta 20 MiB. Puedes arrastrarlo a la terminal.' '' @{ Do = 'attach' } }
                'LeftArrow' { $task.FileIndex = [Math]::Max(0, $task.FileIndex - 1) }
                'RightArrow' { $task.FileIndex = [Math]::Min([Math]::Max(0, $task.Files.Count - 1), $task.FileIndex + 1) }
                { $_ -in @('Delete', 'Backspace') } { try { Remove-MaestroTuiAttachment $App } catch { Set-MaestroTuiNotice $App $_.Exception.Message 'err' } }
                'UpArrow' { Move-MaestroTuiTaskFocus $App -1 }
                'DownArrow' { Move-MaestroTuiTaskFocus $App 1 }
            }
        }
        'actions' {
            switch ($Key.Name) {
                'LeftArrow' { $task.Button = 0 }
                'RightArrow' { $task.Button = 1 }
                'UpArrow' { Move-MaestroTuiTaskFocus $App -1 }
                'Enter' { Invoke-MaestroTuiRunTask $App ($task.Button -eq 1) }
                'Char' { if ($isSpace) { Invoke-MaestroTuiRunTask $App ($task.Button -eq 1) } }
            }
        }
    }
}

function Invoke-MaestroTuiActivityKey([hashtable]$App, [hashtable]$Key) {
    $job = $App.Job
    $log = $App.Log
    $page = [Math]::Max(1, [int]$log.Height - 1)
    switch ($Key.Name) {
        'UpArrow' { $log.Top--; $log.Follow = $false; return }
        'DownArrow' { $log.Top++; return }
        'PageUp' { $log.Top -= $page; $log.Follow = $false; return }
        'PageDown' { $log.Top += $page; return }
        'Home' { $log.Top = 0; $log.Follow = $false; return }
        'End' { $log.Follow = $true; return }
        'Escape' { $App.Screen = 'home'; return }
    }
    if (-not $job) { if ($Key.Name -eq 'Enter') { $App.Screen = 'task' }; return }
    $char = if ($Key.Name -eq 'Char') { [string]$Key.Char } elseif ($Key.Name -eq 'Enter') { 'v' } else { '' }
    switch -CaseSensitive ($char) {
        'x' { if (-not $job.Done) { Invoke-MaestroTuiKey $App @{ Name = 'Ctrl+X'; Char = [char]0 } } }
        'c' { Invoke-MaestroTuiAction $App @{ Do = 'copy'; Text = ($job.Lines -join "`r`n"); Done = 'Salida copiada al portapapeles.' } }
        { $_ -in @('v', 'r', 'd', 'o', 'w') } {
            if (-not $job.RunDir) { Set-MaestroTuiNotice $App 'Este comando no tiene un run asociado.' 'err'; return }
            if (-not $job.Done -and $_ -ne 'o') { Set-MaestroTuiNotice $App 'Espera a que termine el comando para consultar sus resultados.'; return }
            $do = @{ v = $(if ($job.Kind -eq 'review') { 'reviewText' } else { 'response' }); w = 'reviewText'; r = 'confirmReview'; d = 'diff'; o = 'open' }[$_]
            Invoke-MaestroTuiAction $App @{ Do = $do; Dir = $job.RunDir }
        }
    }
}

function Get-MaestroTuiConfigFields { return @('driver', 'reviewer', 'reasoning', 'subagents', 'parallel', 'preferred', 'save') }

function Invoke-MaestroTuiToolsKey([hashtable]$App, [hashtable]$Key) {
    $tools = $App.Tools
    if ($Key.Name -eq 'Ctrl+S') { Save-MaestroTuiConfig $App; return }
    if ($Key.Name -in @('Tab', 'Shift+Tab')) { $tools.Focus = if ($tools.Focus -eq 'list') { 'config' } else { 'list' }; return }
    if ($Key.Name -eq 'Escape') { $App.Screen = 'home'; return }
    if ($tools.Focus -eq 'list') {
        if (Update-MaestroTuiList $tools.List $script:MaestroTuiTools.Count $Key 5) { return }
        if ($Key.Name -ne 'Enter') { return }
        $tool = $script:MaestroTuiTools[$tools.List.Index]
        if ($tool.Prompt) { Show-MaestroTuiPrompt $App 'Ver documento' 'Ruta de un .md, .tex o .pdf. Se abre con el visor de Maestro.' '' @{ Do = 'view' }; return }
        if ($tool.NeedsCheck -and -not $tools.UpdateChecked) { Set-MaestroTuiNotice $App 'Busca actualizaciones primero.' 'err'; return }
        $action = @{ Do = 'tool'; Args = $tool.Args; Label = $tool.Label }
        if ($tool.Confirm) { Show-MaestroTuiConfirm $App $tool.Label $tool.Hint $action 'Ejecutar' }
        else { Invoke-MaestroTuiAction $App $action }
        return
    }
    $form = $tools.Config
    $fields = Get-MaestroTuiConfigFields
    $field = $fields[$form.Focus]
    if ($field -in @('parallel', 'preferred')) {
        $editor = if ($field -eq 'parallel') { $form.Parallel } else { $form.Preferred }
        $result = Update-MaestroTuiEditor $editor $Key 40
        if ($result -eq 'up') { $form.Focus-- } elseif ($result -in @('down', 'submit')) { $form.Focus++ }
        return
    }
    switch ($Key.Name) {
        'UpArrow' { $form.Focus = [Math]::Max(0, $form.Focus - 1); return }
        'DownArrow' { $form.Focus = [Math]::Min($fields.Count - 1, $form.Focus + 1); return }
        'Enter' { if ($field -eq 'save') { Save-MaestroTuiConfig $App } else { $form.Focus++ }; return }
    }
    $step = if ($Key.Name -eq 'LeftArrow') { -1 } elseif ($Key.Name -eq 'RightArrow' -or ($Key.Name -eq 'Char' -and $Key.Char -eq ' ')) { 1 } else { 0 }
    if (-not $step) { return }
    switch ($field) {
        'driver' { $form.Driver = Step-MaestroTuiChoice $script:MaestroTuiChoices.driver $form.Driver $step }
        'reviewer' { $form.Reviewer = Step-MaestroTuiChoice $script:MaestroTuiChoices.driver $form.Reviewer $step }
        'reasoning' { $form.Reasoning = Step-MaestroTuiChoice $script:MaestroTuiChoices.effort $form.Reasoning $step }
        'subagents' { $form.Subagents = Step-MaestroTuiChoice $script:MaestroTuiChoices.onoff $form.Subagents $step }
        'save' { if ($Key.Name -eq 'Char') { Save-MaestroTuiConfig $App } }
    }
}
