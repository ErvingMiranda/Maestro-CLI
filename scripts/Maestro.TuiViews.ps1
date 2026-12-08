# Render de las pantallas de la TUI. Cada función dibuja en el lienzo a partir del estado; no lee teclas ni lanza comandos.

function Get-MaestroTuiSelStyle([string]$Style, [bool]$Selected) {
    if (-not $Selected) { return $Style }
    switch ($Style) {
        'muted' { return 'selMuted' }
        { $_ -in @('accent', 'heading') } { return 'selAccent' }
        { $_ -in @('ok', 'warn', 'err', 'info') } { return $Style + 'Sel' }
        default { return 'sel' }
    }
}

function Get-MaestroTuiPartsWidth([object[]]$Parts) {
    $width = 0
    for ($i = 0; $i -lt $Parts.Count; $i += 2) { $width += [Maestro.TuiCanvas]::TextWidth([string]$Parts[$i]) }
    return $width
}

function Get-MaestroTuiSpinner([hashtable]$App) { return $script:TG.spin[$App.Spin % $script:TG.spin.Count] }

function Format-MaestroTuiFrame([hashtable]$App, $Canvas) {
    $W = $Canvas.Width; $H = $Canvas.Height
    $Canvas.Clear($script:TS.base)
    $App.Cursor = $null
    if ($W -lt 50 -or $H -lt 12) {
        $lines = @('Ventana demasiado pequeña', "Mínimo 50×12, ahora $W×$H", 'q para salir')
        for ($i = 0; $i -lt $lines.Count; $i++) { $null = Write-MaestroTuiText $Canvas 1 ([Math]::Max(0, [int]($H / 2) - 1 + $i)) $lines[$i] $(if ($i) { 'muted' } else { 'strong' }) ($W - 2) }
        return
    }
    Write-MaestroTuiHeader $App $Canvas
    $top = if ($H -ge 26) { 2 } else { 1 }
    $rect = @{ X = 1; Y = $top; W = $W - 2; H = $H - $top - 1 }
    if ($App.Reader) { Write-MaestroTuiReader $App $Canvas $rect }
    else {
        switch ($App.Screen) {
            'home' { Write-MaestroTuiHome $App $Canvas $rect }
            'task' { Write-MaestroTuiTask $App $Canvas $rect }
            'activity' { Write-MaestroTuiActivity $App $Canvas $rect }
            'tools' { Write-MaestroTuiTools $App $Canvas $rect }
        }
    }
    Write-MaestroTuiFooter $App $Canvas
    if ($App.Overlay) { $App.Cursor = $null; Write-MaestroTuiOverlay $App $Canvas }
}

function Write-MaestroTuiHeader([hashtable]$App, $Canvas) {
    $W = $Canvas.Width
    $Canvas.Fill(0, 0, $W, 1, $script:TS.bar)
    $col = Write-MaestroTuiLine $Canvas 1 0 @("$($script:TG.note) maestro", 'barAccent', " $($App.Version)", 'barMuted') ($W - 2)
    $col += 2
    $names = if ($W -ge 100) { @('Panel', 'Nueva tarea', 'Actividad', 'Herramientas') } else { @('Panel', 'Tarea', 'Actividad', 'Herram.') }
    $screens = @('home', 'task', 'activity', 'tools')
    for ($i = 0; $i -lt 4; $i++) {
        $active = $App.Screen -eq $screens[$i] -and -not $App.Reader
        $label = if ($W -lt 70 -and -not $active) { " $($i + 1) " } else { " $($i + 1) $($names[$i]) " }
        $col += Write-MaestroTuiText $Canvas $col 0 $label $(if ($active) { 'tabOn' } else { 'tab' }) ($W - $col)
        if ($screens[$i] -eq 'activity' -and $App.Job -and -not $App.Job.Done) { $col += Write-MaestroTuiText $Canvas $col 0 "$(Get-MaestroTuiSpinner $App) " 'warnBar' ($W - $col) }
    }
    $repo = $App.Repo
    $sep = " $($script:TG.sep) "
    $parts = if ($repo.Valid) { @($repo.Name, 'bar', "$sep$($repo.Branch)$sep", 'barMuted', $script:TG.dot, $(if ($repo.Clean) { 'okBar' } else { 'warnBar' }), $(if ($repo.Clean) { ' limpio' } else { " $($repo.Changes) cambios" }), 'barMuted') }
    elseif ($repo.Path) { @($repo.Name, 'bar', "$sep$($repo.Error)", 'errBar') }
    else { @('sin repositorio', 'barMuted') }
    $width = Get-MaestroTuiPartsWidth $parts
    if ($width -le $W - $col - 3) { $null = Write-MaestroTuiLine $Canvas ($W - 1 - $width) 0 $parts $width }
}

function Get-MaestroTuiHints([hashtable]$App) {
    $g = $script:TG; $move = "$($g.up)$($g.down)"
    if ($App.Overlay) {
        switch ($App.Overlay.Kind) {
            'confirm' { return @(@{ K = $g.lr; T = 'elegir' }, @{ K = 'Enter'; T = 'confirmar' }, @{ K = 'Esc'; T = 'cancelar' }) }
            'prompt' { return @(@{ K = 'Enter'; T = 'aceptar' }, @{ K = 'Esc'; T = 'cancelar' }) }
            'picker' { return @(@{ K = $move; T = 'elegir' }, @{ K = 'Enter'; T = 'abrir' }, @{ K = 'Esc'; T = 'cerrar' }) }
            default { return @(@{ K = 'Esc'; T = 'cerrar' }) }
        }
    }
    if ($App.Reader) { return @(@{ K = $move; T = 'desplazar' }, @{ K = 'PgUp PgDn'; T = 'página' }, @{ K = 'c'; T = 'copiar' }, @{ K = 'o'; T = 'visor externo' }, @{ K = 'Esc'; T = 'cerrar' }) }
    switch ($App.Screen) {
        'home' { return @(@{ K = $move; T = 'mover' }, @{ K = 'Enter'; T = 'acciones' }, @{ K = 'n'; T = 'nueva tarea' }, @{ K = 'v'; T = 'respuesta' }, @{ K = 'r'; T = 'revisar' }, @{ K = 'd'; T = 'cambios' }, @{ K = 'f'; T = 'filtro' }, @{ K = 'p'; T = 'repositorio' }, @{ K = '?'; T = 'ayuda' }, @{ K = 'q'; T = 'salir' }) }
        'task' { return @(@{ K = 'Tab'; T = 'campo' }, @{ K = $g.lr; T = 'opción' }, @{ K = 'Ctrl+E'; T = 'ejecutar' }, @{ K = 'Ctrl+P'; T = 'vista previa' }, @{ K = 'Alt+V'; T = 'captura' }, @{ K = 'F4'; T = 'recientes' }, @{ K = 'Esc'; T = 'panel' }) }
        'activity' {
            if (-not $App.Job) { return @(@{ K = 'n'; T = 'nueva tarea' }, @{ K = '4'; T = 'herramientas' }, @{ K = 'Esc'; T = 'panel' }, @{ K = '?'; T = 'ayuda' }) }
            if (-not $App.Job.Done) { return @(@{ K = $move; T = 'desplazar' }, @{ K = 'x'; T = 'detener' }, @{ K = 'Esc'; T = 'panel' }, @{ K = '?'; T = 'ayuda' }) }
            return @(@{ K = 'Enter'; T = 'resultado' }, @{ K = 'r'; T = 'revisar' }, @{ K = 'd'; T = 'cambios' }, @{ K = 'o'; T = 'carpeta' }, @{ K = 'c'; T = 'copiar salida' }, @{ K = 'n'; T = 'nueva tarea' }, @{ K = 'Esc'; T = 'panel' })
        }
        'tools' {
            if ($App.Tools.Focus -eq 'config') { return @(@{ K = $move; T = 'campo' }, @{ K = $g.lr; T = 'opción' }, @{ K = 'Ctrl+S'; T = 'guardar' }, @{ K = 'Tab'; T = 'herramientas' }, @{ K = 'Esc'; T = 'panel' }) }
            return @(@{ K = $move; T = 'elegir' }, @{ K = 'Enter'; T = 'ejecutar' }, @{ K = 'Tab'; T = 'configuración' }, @{ K = 'Ctrl+S'; T = 'guardar' }, @{ K = 'Esc'; T = 'panel' })
        }
    }
}

function Get-MaestroTuiJobChip([hashtable]$App) {
    $job = $App.Job
    if (-not $job) { return @() }
    if (-not $job.Done) { return @("$(Get-MaestroTuiSpinner $App) ", 'warnBar', "$($job.Label) ", 'bar', (Format-MaestroTuiElapsed $job.Watch.Elapsed), 'barMuted') }
    switch ($job.Result) {
        'ok' { return @("$($script:TG.check) ", 'okBar', "$($job.Label) ", 'bar', 'terminó', 'barMuted') }
        'quota' { return @('! ', 'warnBar', "$($job.Label) ", 'bar', 'sin cuota', 'barMuted') }
        'cancelled' { return @("$($script:TG.cross) ", 'errBar', "$($job.Label) ", 'bar', 'se detuvo', 'barMuted') }
        default { return @("$($script:TG.cross) ", 'errBar', "$($job.Label) ", 'bar', "código $($job.ExitCode)", 'barMuted') }
    }
}

function Write-MaestroTuiFooter([hashtable]$App, $Canvas) {
    $W = $Canvas.Width; $y = $Canvas.Height - 1
    $Canvas.Fill(0, $y, $W, 1, $script:TS.bar)
    $chip = @(Get-MaestroTuiJobChip $App)
    $chipW = Get-MaestroTuiPartsWidth $chip
    $leftW = $W - 2 - $(if ($chipW) { $chipW + 3 } else { 0 })
    if ($App.Notice) {
        $style = @{ ok = 'okBar'; err = 'errBar'; info = 'bar' }[$App.Notice.Kind]
        $glyph = @{ ok = $script:TG.check; err = '!'; info = $script:TG.arrow }[$App.Notice.Kind]
        $null = Write-MaestroTuiLine $Canvas 1 $y @("$glyph ", $style, $App.Notice.Text, $style) $leftW
    }
    else {
        $col = 1
        foreach ($hint in @(Get-MaestroTuiHints $App)) {
            $need = [Maestro.TuiCanvas]::TextWidth($hint.K) + 1 + [Maestro.TuiCanvas]::TextWidth($hint.T)
            if ($col + $need -gt 1 + $leftW) { break }
            $col = (Write-MaestroTuiLine $Canvas $col $y @($hint.K, 'key', " $($hint.T)", 'barMuted') $need) + 3
        }
    }
    if ($chipW -and $chipW -lt $W - 4) { $null = Write-MaestroTuiLine $Canvas ($W - 1 - $chipW) $y $chip $chipW }
}

function Write-MaestroTuiRows($Canvas, [int]$X, [int]$Y, [int]$W, [int]$H, $Rows) {
    $count = 0
    foreach ($row in $Rows) {
        if ($count -ge $H) { break }
        if ($row) { $null = Write-MaestroTuiLine $Canvas $X ($Y + $count) @($row) $W }
        $count++
    }
    return $count
}

function Write-MaestroTuiCentered($Canvas, [int]$X, [int]$Y, [int]$W, [int]$H, [string[]]$Lines) {
    $start = $Y + [Math]::Max(0, [int](($H - $Lines.Count) / 2))
    for ($i = 0; $i -lt $Lines.Count -and $i -lt $H; $i++) {
        $text = [Maestro.TuiCanvas]::Fit($Lines[$i], $W)
        $null = Write-MaestroTuiText $Canvas ($X + [Math]::Max(0, [int](($W - [Maestro.TuiCanvas]::TextWidth($text)) / 2))) ($start + $i) $text $(if ($i) { 'muted' } else { 'strong' }) $W
    }
}

function Add-MaestroTuiWrapped($Rows, [string]$Text, [string]$Style, [int]$Width) {
    foreach ($line in [Maestro.TuiCanvas]::Wrap($Text, $Width)) { $Rows.Add(@($line, $Style)) }
}

# ---- panel

function Write-MaestroTuiHome([hashtable]$App, $Canvas, [hashtable]$R) {
    $x = $R.X; $y = $R.Y; $w = $R.W; $h = $R.H
    if ($w -ge 96) {
        $side = [Math]::Min(42, [Math]::Max(32, [int]($w * 0.3)))
        Write-MaestroTuiSidebar $App $Canvas $x $y $side $h
        $x += $side + 1; $w -= $side + 1
    }
    else {
        Write-MaestroTuiRepoStrip $App $Canvas $x $y $w
        $y += 2; $h -= 2
    }
    $detailH = if ($h -ge 24) { [Math]::Min(14, [int]($h * 0.45)) } elseif ($h -ge 15) { 8 } else { 0 }
    Write-MaestroTuiRuns $App $Canvas $x $y $w ($h - $detailH)
    if ($detailH) { Write-MaestroTuiDetail $App $Canvas $x ($y + $h - $detailH) $w $detailH }
}

function Get-MaestroTuiRepoRows([hashtable]$App, [int]$Width) {
    $repo = $App.Repo
    $rows = New-Object 'Collections.Generic.List[object]'
    if (-not $repo.Path) {
        $rows.Add(@('Ningún repositorio seleccionado.', 'muted'))
        $rows.Add(@('p elige uno reciente o escribe su ruta.', 'muted'))
        return , $rows
    }
    $rows.Add(@($repo.Name, 'strong'))
    $rows.Add(@((Format-MaestroTuiPath $repo.Path $Width), 'muted'))
    if (-not $repo.Valid) { $rows.Add(@($repo.Error, 'err')); return , $rows }
    $rows.Add(@('rama  ', 'muted', $repo.Branch, 'base'))
    $rows.Add(@('HEAD  ', 'muted', $repo.Head, 'base'))
    if ($repo.Clean) { $rows.Add(@("$($script:TG.dot) ", 'ok', 'limpio', 'base')) }
    else { $rows.Add(@("$($script:TG.dot) ", 'warn', "$($repo.Changes) cambios sin confirmar", 'base')) }
    return , $rows
}

function Write-MaestroTuiSidebar([hashtable]$App, $Canvas, [int]$X, [int]$Y, [int]$W, [int]$H) {
    $repoH = 7; $agentH = 8
    Write-MaestroTuiBox $Canvas $X $Y $W $repoH 'Repositorio' $false 'p cambiar'
    $null = Write-MaestroTuiRows $Canvas ($X + 2) ($Y + 1) ($W - 4) ($repoH - 2) (Get-MaestroTuiRepoRows $App ($W - 4))
    $cy = $Y + $repoH
    if ($H - $repoH -ge $agentH + 4) {
        Write-MaestroTuiBox $Canvas $X $cy $W $agentH 'Agentes' $false
        $rows = New-Object 'Collections.Generic.List[object]'
        foreach ($agent in $App.Agents) {
            $roles = @()
            if ($agent.Name -eq $App.Settings.Driver) { $roles += 'driver' }
            if ($agent.Name -eq $App.Settings.Reviewer) { $roles += 'revisor' }
            $tag = if (-not $agent.Installed) { 'no instalado' } else { $roles -join " $($script:TG.sep) " }
            $rows.Add(@($(if ($agent.Installed) { $script:TG.dot } else { $script:TG.ring }), $(if ($agent.Installed) { 'ok' } else { 'err' }), " $($agent.Label.PadRight(9))", 'base', $tag, $(if ($agent.Installed) { 'muted' } else { 'err' })))
        }
        $rows.Add($null)
        $settings = $App.Settings
        $rows.Add(@('Esfuerzo    ', 'muted', [string]$settings.Reasoning, 'base', ' (Codex)', 'muted'))
        $subagents = if ($settings.Subagents -eq 'enabled') { "activos $($script:TG.sep) máx. $($settings.SubagentsMaxParallel)" } else { 'desactivados' }
        $rows.Add(@('Subagentes  ', 'muted', $subagents, 'base'))
        if ($settings.SubagentsPreferred) { $rows.Add(@('Preferido   ', 'muted', [string]$settings.SubagentsPreferred, 'base')) }
        $null = Write-MaestroTuiRows $Canvas ($X + 2) ($cy + 1) ($W - 4) ($agentH - 2) $rows
        $cy += $agentH
    }
    $rest = $Y + $H - $cy
    if ($rest -ge 4) {
        Write-MaestroTuiBox $Canvas $X $cy $W $rest 'En curso' $false
        $null = Write-MaestroTuiRows $Canvas ($X + 2) ($cy + 1) ($W - 4) ($rest - 2) (Get-MaestroTuiActiveRows $App)
    }
}

function Get-MaestroTuiActiveRows([hashtable]$App) {
    $rows = New-Object 'Collections.Generic.List[object]'
    $job = $App.Job
    if ($job -and -not $job.Done) {
        $rows.Add(@("$(Get-MaestroTuiSpinner $App) ", 'warn', $job.Label, 'strong', "  $(Format-MaestroTuiElapsed $job.Watch.Elapsed)", 'muted'))
        if ($job.Task) { $rows.Add(@(([string]$job.Task -replace '\s+', ' '), 'base')) }
        $rows.Add(@([string]$job.Stage, 'muted'))
    }
    # Un run en curso sin proceso de esta sesión puede venir de otra terminal o de una salida brusca.
    foreach ($run in @($App.Runs | Where-Object { $_.Status -eq 'running' -and -not ($job -and $_.Directory -eq $job.RunDir) } | Select-Object -First 5)) {
        $rows.Add(@("$($script:TG.dot) ", 'warn', "$($run.Id) ", 'base', "$($run.Role) $($script:TG.sep) otro proceso $($script:TG.sep) $(Format-MaestroTuiAge $run.Started)", 'muted'))
    }
    if (-not $rows.Count) {
        $rows.Add(@('Nada en curso.', 'muted'))
        if ($job) { $chip = @(Get-MaestroTuiJobChip $App); $rows.Add(@('Último: ', 'muted', $chip[0], ($chip[1] -replace 'Bar$', ''), "$($job.Label) ", 'base', $chip[4], 'muted')) }
    }
    return , $rows
}

function Write-MaestroTuiRepoStrip([hashtable]$App, $Canvas, [int]$X, [int]$Y, [int]$W) {
    $repo = $App.Repo
    $sep = " $($script:TG.sep) "
    $first = if ($repo.Valid) { @($repo.Name, 'strong', "$sep$($repo.Branch)$sep", 'muted', "$($script:TG.dot) ", $(if ($repo.Clean) { 'ok' } else { 'warn' }), $(if ($repo.Clean) { 'limpio' } else { "$($repo.Changes) cambios" }), 'base') }
    elseif ($repo.Path) { @($repo.Name, 'strong', "$sep$($repo.Error)", 'err') }
    else { @('Sin repositorio', 'muted', "$($sep)p para elegir", 'muted') }
    $null = Write-MaestroTuiLine $Canvas $X $Y $first $W
    $second = @()
    foreach ($agent in $App.Agents) { $second += @("$($script:TG.dot) ", $(if ($agent.Installed) { 'ok' } else { 'err' }), "$($agent.Label)  ", 'muted') }
    $second += @("driver $($App.Settings.Driver)$($sep)revisor $($App.Settings.Reviewer)", 'muted')
    $null = Write-MaestroTuiLine $Canvas $X ($Y + 1) $second $W
}

function Write-MaestroTuiRuns([hashtable]$App, $Canvas, [int]$X, [int]$Y, [int]$W, [int]$H) {
    $runs = $App.Visible
    $scope = if ($App.Filter -eq 'repo' -and $App.Repo.Path) { 'este repositorio' } else { 'todos los repositorios' }
    $note = if ($runs.Count) { "$scope $($script:TG.sep) $([int]$App.RunList.Index + 1)/$($runs.Count)" } else { $scope }
    Write-MaestroTuiBox $Canvas $X $Y $W $H 'Ejecuciones' $true $note
    $inner = $W - 4; $rowsH = $H - 2
    $App.Layout.ListPage = [Math]::Max(1, $rowsH - 1)
    if (-not $runs.Count) {
        $lines = if ($App.Filter -eq 'repo' -and $App.Repo.Path -and $App.Runs.Count) { @('Este repositorio todavía no tiene ejecuciones.', "n crea una tarea $($script:TG.sep) f muestra todos los repositorios") }
        else { @('Todavía no hay ejecuciones.', 'n crea la primera tarea; sus resultados aparecerán aquí.') }
        Write-MaestroTuiCentered $Canvas ($X + 2) ($Y + 1) $inner $rowsH $lines
        return
    }
    $top = Get-MaestroTuiListTop $App.RunList $runs.Count $rowsH
    $showMeta = $inner -ge 64; $showId = $inner -ge 84
    # Columnas a la medida de las filas visibles: el texto de la tarea empieza siempre en el mismo sitio.
    $visible = @($runs[$top..([Math]::Min($runs.Count, $top + $rowsH) - 1)])
    $statusW = 2 + (@($visible | ForEach-Object { (Get-MaestroTuiStatus $_.Status).Label.Length } | Measure-Object -Maximum).Maximum)
    $metaW = 2 + (@($visible | ForEach-Object { "$($_.Role) $($_.Driver)".Length + 2 } | Measure-Object -Maximum).Maximum)
    $rightW = if ($showId) { 20 } else { 10 }
    for ($i = 0; $i -lt $rowsH -and $top + $i -lt $runs.Count; $i++) {
        $run = $runs[$top + $i]
        $selected = ($top + $i) -eq $App.RunList.Index
        $ry = $Y + 1 + $i
        if ($selected) { $Canvas.Fill($X + 1, $ry, $W - 2, 1, $script:TS.sel); [void]$Canvas.Put($X + 1, $ry, $script:TG.mark, $script:TS.selAccent, 1) }
        $status = Get-MaestroTuiStatus $run.Status
        $live = $App.Job -and -not $App.Job.Done -and $App.Job.RunDir -eq $run.Directory
        $right = (Format-MaestroTuiAge $run.Started).PadLeft(10)
        if ($showId) { $right += "  $($run.Id)".PadRight(10) }
        $statusStyle = Get-MaestroTuiSelStyle $status.Style $selected
        $parts = @("$(if ($live) { Get-MaestroTuiSpinner $App } else { $script:TG.dot }) ", $statusStyle, $status.Label.PadRight($statusW), $statusStyle)
        if ($showMeta) { $parts += @("$($run.Role) $($script:TG.sep) $($run.Driver)".PadRight($metaW), (Get-MaestroTuiSelStyle 'muted' $selected)) }
        $parts += @(([string]$run.Task -replace '\s+', ' '), (Get-MaestroTuiSelStyle 'base' $selected))
        $null = Write-MaestroTuiLine $Canvas ($X + 2) $ry $parts ($inner - $rightW - 2)
        $null = Write-MaestroTuiText $Canvas ($X + 2 + $inner - $rightW) $ry $right (Get-MaestroTuiSelStyle 'muted' $selected) $rightW
    }
}

function Format-MaestroTuiDuration([string]$Duration) {
    $seconds = 0.0
    if ($Duration -match '^([0-9.]+)s$' -and [double]::TryParse($Matches[1], [Globalization.NumberStyles]::Float, [Globalization.CultureInfo]::InvariantCulture, [ref]$seconds)) { return Format-HumanDuration $seconds }
    return $Duration
}

function Get-MaestroTuiSubagentRows([hashtable]$View, [int]$Width, [string]$Spinner = '') {
    $rows = New-Object 'Collections.Generic.List[object]'
    if (-not $View) { return , $rows }
    $text = if ($View.Planner -eq 'planning') { 'Evaluando si la tarea se divide en investigaciones independientes…' }
    elseif ($script:MaestroTuiSubagentText.ContainsKey($View.Status)) { $script:MaestroTuiSubagentText[$View.Status] }
    else { "Estado: $($View.Status)" }
    Add-MaestroTuiWrapped $rows $text 'muted' $Width
    if ($View.Error) { $rows.Add(@($View.Error, 'err')) }
    foreach ($agent in $View.Agents) {
        $status = Get-MaestroTuiStatus $agent.Status
        $glyph = if ($agent.Status -eq 'running' -and $Spinner) { $Spinner } else { $script:TG.dot }
        $rows.Add(@("$glyph ", $status.Style, "$($agent.Name)  ", 'base', $status.Label, $status.Style))
        $meta = @(@($agent.Driver, $agent.Model, $agent.Scope) | Where-Object { $_ })
        if ($meta.Count) { $rows.Add(@("  $($meta -join " $($script:TG.sep) ")", 'muted')) }
    }
    return , $rows
}

function Write-MaestroTuiDetail([hashtable]$App, $Canvas, [int]$X, [int]$Y, [int]$W, [int]$H) {
    $run = Get-MaestroTuiSelectedRun $App
    $detail = Get-MaestroTuiRunDetail $App $run
    Write-MaestroTuiBox $Canvas $X $Y $W $H 'Detalle' $false $(if ($run) { "run $($run.Id)" } else { '' })
    $cx = $X + 2; $cw = $W - 4; $inner = $H - 2
    if (-not $detail) { Write-MaestroTuiCentered $Canvas $cx ($Y + 1) $cw $inner @('Sin selección.', 'Elige una ejecución para ver su estado, revisión y subagentes.'); return }
    $f = $detail.F
    $sep = " $($script:TG.sep) "
    $rows = New-Object 'Collections.Generic.List[object]'
    $goal = if ($f.goal) { $f.goal } else { [string]$run.Task }
    foreach ($line in @([Maestro.TuiCanvas]::Wrap($goal, $cw) | Select-Object -First $(if ($inner -ge 10) { 2 } else { 1 }))) { $rows.Add(@($line, 'strong')) }
    $status = Get-MaestroTuiStatus $f.status
    $model = Format-MaestroModelName $f.resolved_model $f.requested_model
    $line = @("$($script:TG.dot) ", $status.Style, $status.Label, $status.Style, "$sep$($f.role)$sep$(Format-MaestroDriver $f.driver)", 'base')
    if ($f.duration) { $line += @("$sep$(Format-MaestroTuiDuration $f.duration)", 'muted') }
    if ($model) { $line += @("$sep$model", 'muted') }
    $rows.Add($line)
    $meta = @()
    $branch = if ($f.implement_branch) { $f.implement_branch } else { $f.branch }
    if ($branch) { $meta += "rama $branch" }
    if ($f.reasoning) { $meta += "esfuerzo $($f.reasoning)" }
    if ($f.attachments_count -and $f.attachments_count -ne '0') { $meta += "$($f.attachments_count) adjuntos" }
    if ($f.tests_status) { $meta += "pruebas $($f.tests_status)" }
    if ($f.timestamp) { $meta += $f.timestamp }
    if ($meta) { $rows.Add(@(($meta -join $sep), 'muted')) }
    if ($detail.Failure) { $rows.Add(@($detail.Failure, 'err')) }
    if ($f.repo_changed -eq 'true') { $rows.Add(@('El repositorio cambió durante el run; Maestro no revierte nada.', 'err')) }
    if ($detail.ReviewStatus) {
        $review = Get-MaestroTuiStatus $detail.ReviewStatus
        $rows.Add(@('Revisión    ', 'muted', "$($script:TG.dot) ", $review.Style, $review.Label, $review.Style, "$sep$(Format-MaestroDriver $detail.ReviewDriver)", 'muted'))
    }
    else { $rows.Add(@('Revisión    ', 'muted', 'sin revisión todavía', 'base', "$($sep)r para crearla", 'muted')) }
    $sub = $detail.Subagents
    if ($sub -and $sub.Status -notin @('disabled', 'not_needed', 'dry_run')) {
        $line = @('Subagentes  ', 'muted')
        if ($sub.Agents.Count) { foreach ($agent in $sub.Agents) { $line += @("$($script:TG.dot) ", (Get-MaestroTuiStatus $agent.Status).Style, "$($agent.Name)  ", 'base') } }
        elseif ($script:MaestroTuiSubagentText.ContainsKey($sub.Status)) { $line += @($script:MaestroTuiSubagentText[$sub.Status], 'base') }
        $rows.Add($line)
    }
    $null = Write-MaestroTuiRows $Canvas $cx ($Y + 1) $cw ($inner - 1) $rows
    $actions = @('Enter', 'accent', ' acciones', 'muted', '   v', 'accent', ' respuesta', 'muted', '   r', 'accent', ' revisar', 'muted', '   d', 'accent', ' cambios', 'muted', '   o', 'accent', ' carpeta', 'muted')
    if ($inner -ge 3) { $null = Write-MaestroTuiLine $Canvas $cx ($Y + $H - 2) $actions $cw }
}

# ---- nueva tarea

function Write-MaestroTuiChoices($Canvas, [int]$X, [int]$Y, [int]$W, [string[]]$Options, [string]$Current, [bool]$Focused) {
    $total = 0
    foreach ($option in $Options) { $total += [Maestro.TuiCanvas]::TextWidth($option) + 3 }
    if ($total -gt $W) {
        # Sin espacio para todas: solo la actual, con flechas que indican que se puede cambiar.
        $text = if ($script:TG.ell -eq '~') { "< $Current >" } else { "$([char]0x2039) $Current $([char]0x203A)" }
        return Write-MaestroTuiText $Canvas $X $Y $text $(if ($Focused) { 'choiceOn' } else { 'choiceSel' }) $W
    }
    $col = $X
    foreach ($option in $Options) {
        $on = $option -eq $Current
        $col += Write-MaestroTuiText $Canvas $col $Y " $option " $(if ($on -and $Focused) { 'choiceOn' } elseif ($on) { 'choiceSel' } else { 'choice' }) ($X + $W - $col)
        $col += 1
    }
    return $col - $X
}

function Write-MaestroTuiTask([hashtable]$App, $Canvas, [hashtable]$R) {
    $task = $App.Task
    $wide = $R.W -ge 104
    $formW = if ($wide) { $R.W - 41 } else { $R.W }
    Write-MaestroTuiBox $Canvas $R.X $R.Y $formW $R.H 'Nueva tarea' $true $(if ($task.Files.Count) { "$($task.Files.Count) adjuntos" } else { '' })
    $x = $R.X + 2; $w = $formW - 4
    $labelW = if ($w -ge 70) { 17 } else { 13 }
    $fieldX = $x + $labelW; $fieldW = $w - $labelW
    $fields = @(Get-MaestroTuiTaskFields $task)
    $base = 0
    foreach ($field in $fields) { if ($field -eq 'repo') { $base += 2 } elseif ($field -ne 'task') { $base += 1 } }
    if (-not $wide) { $base += 1 }
    $avail = $R.H - 3
    $gap = 1
    $taskH = $avail - $base - ($fields.Count - 1)
    if ($taskH -lt 5) { $gap = 0; $taskH = $avail - $base + 1 }
    $taskH = [Math]::Max(2, [Math]::Min(16, $taskH))
    $y = $R.Y + 1 + $gap
    $labels = @{ repo = 'Repositorio'; driver = 'Agente'; role = 'Rol'; effort = 'Esfuerzo'; task = 'Tarea'; files = 'Adjuntos'; tests = 'Pruebas'; dirty = 'Con cambios'; actions = '' }
    foreach ($field in $fields) {
        if ($y -ge $R.Y + $R.H - 1) { break }
        $focused = $task.Focus -eq $field
        if ($focused) { [void]$Canvas.Put($x - 1, $y, $script:TG.mark, $script:TS.accent, 1) }
        $null = Write-MaestroTuiText $Canvas $x $y $labels[$field] $(if ($focused) { 'heading' } else { 'muted' }) ($labelW - 1)
        $rows = 1
        $cursor = $null
        switch ($field) {
            'repo' {
                $cursor = Write-MaestroTuiEditor $Canvas $task.Repo $fieldX $y $fieldW 1 $focused 'C:\ruta\al\repositorio'
                $repo = $App.Repo
                $state = if ($task.Repo.Text.Trim().Trim('"') -ne $task.RepoCommitted) { @('Enter o Tab comprueba la ruta', 'muted') }
                elseif ($repo.Valid) { @("$($script:TG.dot) ", $(if ($repo.Clean) { 'ok' } else { 'warn' }), "rama $($repo.Branch) $($script:TG.sep) $(if ($repo.Clean) { 'limpio' } else { "$($repo.Changes) cambios sin confirmar" })", 'muted') }
                elseif ($repo.Error) { @($repo.Error, 'err') }
                else { @('F4 muestra los repositorios recientes', 'muted') }
                $null = Write-MaestroTuiLine $Canvas ($fieldX + 1) ($y + 1) $state ($fieldW - 1)
                $rows = 2
            }
            'driver' {
                $used = Write-MaestroTuiChoices $Canvas $fieldX $y $fieldW $script:MaestroTuiChoices.driver $task.Driver $focused
                $agent = @($App.Agents | Where-Object { $_.Name -eq $task.Driver })[0]
                if ($agent -and -not $agent.Installed) { $null = Write-MaestroTuiText $Canvas ($fieldX + $used + 1) $y "$($agent.Label) no está instalado" 'err' ($fieldW - $used - 1) }
            }
            'role' {
                $null = Write-MaestroTuiChoices $Canvas $fieldX $y $fieldW $script:MaestroTuiChoices.role $task.Role $focused
                if (-not $wide) { $null = Write-MaestroTuiText $Canvas ($fieldX + 1) ($y + 1) $script:MaestroTuiRoles[$task.Role] 'muted' ($fieldW - 1); $rows = 2 }
            }
            'effort' { $null = Write-MaestroTuiChoices $Canvas $fieldX $y $fieldW $script:MaestroTuiChoices.effort $task.Effort $focused }
            'task' {
                $App.Layout.TaskWidth = [Math]::Max(1, $fieldW - 2)
                $cursor = Write-MaestroTuiEditor $Canvas $task.Text $fieldX $y $fieldW $taskH $focused 'Describe el objetivo: qué lograr, dónde mirar y cómo comprobarlo.'
                $rows = $taskH
            }
            'files' {
                if (-not $task.Files.Count) { $null = Write-MaestroTuiText $Canvas ($fieldX + 1) $y "Ninguno $($script:TG.sep) Enter adjunta un archivo $($script:TG.sep) Alt+V pega una captura" $(if ($focused) { 'base' } else { 'muted' }) ($fieldW - 1) }
                else {
                    $col = $fieldX
                    for ($i = 0; $i -lt $task.Files.Count; $i++) {
                        $name = " $([IO.Path]::GetFileName([string]$task.Files[$i])) "
                        if ($col + [Maestro.TuiCanvas]::TextWidth($name) -gt $fieldX + $fieldW - 6) { $null = Write-MaestroTuiText $Canvas $col $y "+$($task.Files.Count - $i)" 'muted' 5; break }
                        $col += (Write-MaestroTuiText $Canvas $col $y $name $(if ($focused -and $i -eq $task.FileIndex) { 'choiceOn' } else { 'choiceSel' }) ($fieldX + $fieldW - $col)) + 1
                    }
                }
            }
            'tests' { $cursor = Write-MaestroTuiEditor $Canvas $task.Tests $fieldX $y $fieldW 1 $focused 'opcional; por ejemplo: npm test' }
            'dirty' { $null = Write-MaestroTuiChoices $Canvas $fieldX $y $fieldW $script:MaestroTuiChoices.dirty $script:MaestroTuiChoices.dirty[[int]$task.AllowDirty] $focused }
            'actions' {
                $col = $fieldX
                $buttons = if ($fieldW -ge 44) { @(' Ejecutar  Ctrl+E ', ' Vista previa  Ctrl+P ') } else { @(' Ejecutar ', ' Vista previa ') }
                for ($i = 0; $i -lt 2; $i++) { $col += (Write-MaestroTuiText $Canvas $col $y $buttons[$i] $(if ($focused -and $task.Button -eq $i) { 'buttonOn' } else { 'button' }) ($fieldX + $fieldW - $col)) + 2 }
            }
        }
        if ($cursor) { $App.Cursor = $cursor }
        $y += $rows + $gap
    }
    if ($wide) { Write-MaestroTuiTaskSummary $App $Canvas ($R.X + $formW + 1) $R.Y ($R.W - $formW - 1) $R.H }
}

function Write-MaestroTuiTaskSummary([hashtable]$App, $Canvas, [int]$X, [int]$Y, [int]$W, [int]$H) {
    $task = $App.Task
    $settings = $App.Settings
    Write-MaestroTuiBox $Canvas $X $Y $W $H 'Resumen' $false
    $cw = $W - 4
    $rows = New-Object 'Collections.Generic.List[object]'
    $rows.Add(@($task.Role, 'heading'))
    Add-MaestroTuiWrapped $rows $script:MaestroTuiRoles[$task.Role] 'base' $cw
    $rows.Add($null)
    $model = if ($task.Driver -eq 'claude') { "modelo $(Format-MaestroModelName $null $settings.ClaudeModels[$task.Role])" }
    else { "$(if ($settings.OpenAiModel -and $settings.OpenAiModel -ne 'auto') { "modelo $($settings.OpenAiModel)" } else { 'modelo por defecto' }) $($script:TG.sep) esfuerzo $($task.Effort)" }
    $rows.Add(@('Agente', 'heading'))
    Add-MaestroTuiWrapped $rows "$(Format-MaestroDriver $task.Driver) $($script:TG.sep) $model" 'base' $cw
    $rows.Add($null)
    $rows.Add(@('Subagentes', 'heading'))
    if ($settings.Subagents -eq 'enabled') { Add-MaestroTuiWrapped $rows "Maestro decide si conviene dividir la tarea en investigaciones de solo lectura (máx. $($settings.SubagentsMaxParallel) en paralelo). Las tareas cortas no se dividen." 'base' $cw }
    else { Add-MaestroTuiWrapped $rows 'Desactivados en la configuración.' 'base' $cw }
    $rows.Add($null)
    $repo = $App.Repo
    if ($task.Role -eq 'implement') { Add-MaestroTuiWrapped $rows 'Se crea un worktree aislado desde HEAD; tu checkout no cambia.' 'muted' $cw; $rows.Add($null) }
    elseif ($repo.Valid -and -not $repo.Clean -and -not $task.AllowDirty) { Add-MaestroTuiWrapped $rows 'Hay cambios sin confirmar: el run se detendrá salvo que elijas continuar en solo lectura.' 'warn' $cw; $rows.Add($null) }
    $rows.Add(@('Comando equivalente', 'heading'))
    try {
        $arguments = @(New-MaestroTaskArguments (Get-MaestroTuiTaskValues $App) @() $(if ($task.Files.Count) { $task.DraftId } else { '' }) $false)
        $lines = @([Maestro.TuiCanvas]::Wrap('maestro ' + (($arguments | ForEach-Object { Format-Arg $_ }) -join ' '), $cw))
        if ($lines.Count -gt 6) { $lines = @($lines[0..4]) + $script:TG.ell }
        foreach ($line in $lines) { $rows.Add(@($line, 'accent')) }
    }
    catch { Add-MaestroTuiWrapped $rows $_.Exception.Message 'muted' $cw }
    $null = Write-MaestroTuiRows $Canvas ($X + 2) ($Y + 1) $cw ($H - 2) $rows
}

# ---- actividad

function Get-MaestroTuiLogStyle([string]$Line) {
    if ($Line -match '^\[OK\]') { return 'ok' }
    if ($Line -match '^\[XX\]') { return 'err' }
    if ($Line -match '^\[!!\]') { return 'warn' }
    if ($Line -match '^\[--\]') { return 'info' }
    if ($Line -match '^\s+maestro ') { return 'accent' }
    return 'base'
}

function Write-MaestroTuiActivity([hashtable]$App, $Canvas, [hashtable]$R) {
    $job = $App.Job
    if (-not $job) {
        Write-MaestroTuiBox $Canvas $R.X $R.Y $R.W $R.H 'Actividad' $true
        Write-MaestroTuiCentered $Canvas ($R.X + 2) ($R.Y + 1) ($R.W - 4) ($R.H - 2) @('Sin actividad en esta sesión.', 'Las tareas, revisiones y herramientas que lances aparecen aquí en vivo.', "n nueva tarea $($script:TG.sep) 4 herramientas")
        return
    }
    $sep = " $($script:TG.sep) "
    $state = if (-not $job.Done) { @("$(Get-MaestroTuiSpinner $App) ", 'warn', 'en curso', 'warn') }
    else {
        switch ($job.Result) {
            'ok' { @("$($script:TG.check) ", 'ok', 'completado', 'ok') }
            'quota' { @('! ', 'warn', 'sin cuota', 'warn') }
            'cancelled' { @("$($script:TG.cross) ", 'err', 'detenido', 'err') }
            default { @("$($script:TG.cross) ", 'err', "terminó con código $($job.ExitCode)", 'err') }
        }
    }
    $headH = 5
    Write-MaestroTuiBox $Canvas $R.X $R.Y $R.W $headH $job.Label $true $(if ($job.RunDir) { Split-Path -Leaf $job.RunDir } else { '' })
    $x = $R.X + 2; $w = $R.W - 4
    $title = if ($job.Task) { [string]$job.Task } else { 'maestro ' + ($job.Arguments -join ' ') }
    $null = Write-MaestroTuiText $Canvas $x ($R.Y + 1) ($title -replace '\s+', ' ') 'strong' $w
    $line = @($state) + @("$sep$(Format-MaestroTuiElapsed $job.Watch.Elapsed)", 'muted')
    if ($job.RunId) { $line += @("$($sep)run $($job.RunId)", 'muted') }
    $null = Write-MaestroTuiLine $Canvas $x ($R.Y + 2) $line $w
    $detail = if ($job.Done -and $job.Outcome) { $job.Outcome } elseif (-not $job.Done) { $job.Stage } elseif ($job.RunDir) { 'Enter abre el resultado; r crea una revisión.' } else { '' }
    $null = Write-MaestroTuiText $Canvas $x ($R.Y + 3) $detail 'muted' $w
    $y = $R.Y + $headH; $h = $R.H - $headH
    $view = $job.Subagents
    if ($view -and $R.W -ge 100) {
        $sideW = 42
        Write-MaestroTuiSubagentBox $App $Canvas ($R.X + $R.W - $sideW) $y $sideW $h $view
        Write-MaestroTuiLog $App $Canvas $R.X $y ($R.W - $sideW - 1) $h
        return
    }
    if ($view -and $h -ge 12) {
        $subH = [Math]::Min(4 + 2 * $view.Agents.Count, [int]($h / 2))
        Write-MaestroTuiSubagentBox $App $Canvas $R.X $y $R.W $subH $view
        $y += $subH; $h -= $subH
    }
    Write-MaestroTuiLog $App $Canvas $R.X $y $R.W $h
}

function Write-MaestroTuiSubagentBox([hashtable]$App, $Canvas, [int]$X, [int]$Y, [int]$W, [int]$H, [hashtable]$View) {
    Write-MaestroTuiBox $Canvas $X $Y $W $H 'Subagentes' $false $(if ($View.Agents.Count) { "$($View.Agents.Count) $($script:TG.sep) solo lectura" } else { 'solo lectura' })
    $spinner = if ($App.Job -and -not $App.Job.Done) { Get-MaestroTuiSpinner $App } else { '' }
    $null = Write-MaestroTuiRows $Canvas ($X + 2) ($Y + 1) ($W - 4) ($H - 2) (Get-MaestroTuiSubagentRows $View ($W - 4) $spinner)
}

function Write-MaestroTuiLog([hashtable]$App, $Canvas, [int]$X, [int]$Y, [int]$W, [int]$H) {
    $job = $App.Job; $log = $App.Log
    $inner = [Math]::Max(1, $W - 4); $rowsH = [Math]::Max(1, $H - 2)
    $view = $job.View
    if ($view.Width -ne $inner) { $view.Width = $inner; $view.Count = 0; $view.Rows.Clear() }
    for ($i = $view.Count; $i -lt $job.Lines.Count; $i++) {
        $line = [string]$job.Lines[$i]
        $style = Get-MaestroTuiLogStyle $line
        foreach ($segment in [Maestro.TuiCanvas]::Wrap($line, $inner)) { $view.Rows.Add(@($segment, $style)) }
    }
    $view.Count = $job.Lines.Count
    $total = $view.Rows.Count
    $max = [Math]::Max(0, $total - $rowsH)
    if ($log.Follow) { $log.Top = $max }
    $log.Top = [Math]::Max(0, [Math]::Min($max, [int]$log.Top))
    if ($log.Top -ge $max) { $log.Follow = $true }
    $log.Height = $rowsH
    $note = if (-not $log.Follow) { "$($log.Top + 1)/$total $($script:TG.sep) End sigue la salida" } else { '' }
    Write-MaestroTuiBox $Canvas $X $Y $W $H 'Salida' $false $note
    if (-not $total) {
        $null = Write-MaestroTuiText $Canvas ($X + 2) ($Y + 1) $(if ($job.Done) { 'El comando terminó sin salida.' } else { 'Esperando la salida del comando…' }) 'muted' $inner
        return
    }
    for ($i = 0; $i -lt $rowsH -and $log.Top + $i -lt $total; $i++) {
        $row = $view.Rows[$log.Top + $i]
        $null = Write-MaestroTuiText $Canvas ($X + 2) ($Y + 1 + $i) $row[0] $row[1] $inner
    }
}

# ---- herramientas

function Write-MaestroTuiTools([hashtable]$App, $Canvas, [hashtable]$R) {
    $tools = $App.Tools
    $wide = $R.W -ge 92
    $listW = if ($wide) { [Math]::Max(38, [int]($R.W * 0.42)) } else { $R.W }
    $listH = if ($wide) { $R.H } else { [Math]::Min($R.H, $script:MaestroTuiTools.Count + 5) }
    $focused = $tools.Focus -eq 'list'
    # Si no caben apiladas, se muestra la sección con foco a toda altura; Tab alterna.
    if (-not $wide -and $R.H - $listH -lt 10) {
        if (-not $focused) { Write-MaestroTuiConfig $App $Canvas $R.X $R.Y $R.W $R.H; return }
        $listH = $R.H
    }
    Write-MaestroTuiBox $Canvas $R.X $R.Y $listW $listH 'Herramientas' $focused
    $w = $listW - 4
    for ($i = 0; $i -lt $script:MaestroTuiTools.Count -and $i -lt $listH - 2; $i++) {
        $tool = $script:MaestroTuiTools[$i]
        $ry = $R.Y + 1 + $i
        $selected = $i -eq $tools.List.Index
        if ($selected) {
            $Canvas.Fill($R.X + 1, $ry, $listW - 2, 1, $script:TS[$(if ($focused) { 'sel' } else { 'field' })])
            if ($focused) { [void]$Canvas.Put($R.X + 1, $ry, $script:TG.mark, $script:TS.selAccent, 1) }
        }
        $disabled = $tool.NeedsCheck -and -not $tools.UpdateChecked
        $style = if ($disabled) { 'muted' } else { 'base' }
        $label = if ($disabled) { "$($tool.Label) (busca primero)" } else { $tool.Label }
        $null = Write-MaestroTuiText $Canvas ($R.X + 2) $ry $label $(if ($selected -and $focused) { Get-MaestroTuiSelStyle $style $true } elseif ($selected) { 'field' } else { $style }) $w
    }
    $hintY = $R.Y + 2 + $script:MaestroTuiTools.Count
    if ($hintY -lt $R.Y + $listH - 1) {
        $rows = New-Object 'Collections.Generic.List[object]'
        Add-MaestroTuiWrapped $rows $script:MaestroTuiTools[$tools.List.Index].Hint 'muted' $w
        $null = Write-MaestroTuiRows $Canvas ($R.X + 2) $hintY $w ($R.Y + $listH - 1 - $hintY) $rows
    }
    if ($wide) { Write-MaestroTuiConfig $App $Canvas ($R.X + $listW + 1) $R.Y ($R.W - $listW - 1) $R.H }
    elseif ($R.H - $listH -ge 10) { Write-MaestroTuiConfig $App $Canvas $R.X ($R.Y + $listH) $R.W ($R.H - $listH) }
}

function Write-MaestroTuiConfig([hashtable]$App, $Canvas, [int]$X, [int]$Y, [int]$W, [int]$H) {
    $form = $App.Tools.Config
    $focused = $App.Tools.Focus -eq 'config'
    Write-MaestroTuiBox $Canvas $X $Y $W $H 'Configuración' $focused 'Ctrl+S guardar'
    $cx = $X + 2; $cw = $W - 4; $labelW = 19
    $fieldW = [Math]::Max(10, $cw - $labelW)
    $labels = @('Agente principal', 'Revisor', 'Esfuerzo (Codex)', 'Subagentes', 'Máx. en paralelo', 'Preferido', '')
    $fields = Get-MaestroTuiConfigFields
    $cy = $Y + 1
    for ($i = 0; $i -lt $fields.Count -and $cy -lt $Y + $H - 1; $i++) {
        $on = $focused -and $form.Focus -eq $i
        if ($on) { [void]$Canvas.Put($cx - 1, $cy, $script:TG.mark, $script:TS.accent, 1) }
        $null = Write-MaestroTuiText $Canvas $cx $cy $labels[$i] $(if ($on) { 'heading' } else { 'muted' }) ($labelW - 1)
        $cursor = $null
        switch ($fields[$i]) {
            'driver' { $null = Write-MaestroTuiChoices $Canvas ($cx + $labelW) $cy $fieldW $script:MaestroTuiChoices.driver $form.Driver $on }
            'reviewer' { $null = Write-MaestroTuiChoices $Canvas ($cx + $labelW) $cy $fieldW $script:MaestroTuiChoices.driver $form.Reviewer $on }
            'reasoning' { $null = Write-MaestroTuiChoices $Canvas ($cx + $labelW) $cy $fieldW $script:MaestroTuiChoices.effort $form.Reasoning $on }
            'subagents' { $null = Write-MaestroTuiChoices $Canvas ($cx + $labelW) $cy $fieldW $script:MaestroTuiChoices.onoff $form.Subagents $on }
            'parallel' { $cursor = Write-MaestroTuiEditor $Canvas $form.Parallel ($cx + $labelW) $cy ([Math]::Min(12, $fieldW)) 1 $on '1' }
            'preferred' { $cursor = Write-MaestroTuiEditor $Canvas $form.Preferred ($cx + $labelW) $cy ([Math]::Min(32, $fieldW)) 1 $on 'auto' }
            'save' { $null = Write-MaestroTuiText $Canvas ($cx + $labelW) $cy ' Guardar  Ctrl+S ' $(if ($on) { 'buttonOn' } else { 'button' }) $fieldW }
        }
        if ($cursor) { $App.Cursor = $cursor }
        $cy += $(if ($H -ge 20) { 2 } else { 1 })
    }
    if ($cy -lt $Y + $H - 2) {
        $rows = New-Object 'Collections.Generic.List[object]'
        Add-MaestroTuiWrapped $rows 'Se valida con el mismo cargador que la CLI antes de reemplazar el archivo. Preferido acepta codex, claude, un alias de Claude o un modelo de Codex.' 'muted' $cw
        $rows.Add(@((Format-MaestroTuiPath $App.ConfigPath $cw), 'muted'))
        $null = Write-MaestroTuiRows $Canvas $cx ($cy + 1) $cw ($Y + $H - 2 - $cy) $rows
    }
}

# ---- lector

function Get-MaestroTuiReaderRows([string]$Text, [string]$Kind, [int]$Width) {
    $rows = New-Object 'Collections.Generic.List[object]'
    $fence = $false
    foreach ($line in (([string]$Text -replace "`r", '') -split "`n")) {
        $style = 'base'
        $hard = $false
        if ($Kind -eq 'diff') {
            $hard = $true
            if ($line -match '^(diff --git|index |--- |\+\+\+ )') { $style = 'muted' }
            elseif ($line -match '^@@') { $style = 'hunk' }
            elseif ($line -match '^\+') { $style = 'add' }
            elseif ($line -match '^-') { $style = 'del' }
        }
        elseif ($line -match '^\s*```') { $fence = -not $fence; $style = 'code'; $hard = $true }
        elseif ($fence) { $style = 'code'; $hard = $true }
        elseif ($line -match '^#{1,6}\s+(.*)$') { $style = 'heading'; $line = $Matches[1] }
        elseif ($line -match '^\s*>') { $style = 'muted' }
        elseif ($line -match '^(\s*)[-*+]\s+(.*)$') { $line = "$($Matches[1])$($script:TG.sep) $($Matches[2])" }
        if ($hard) {
            # Código y diffs conservan columnas: se parten por ancho, no por palabras.
            $cuts = [Maestro.TuiCanvas]::EditorRows($line, $Width)
            for ($i = 0; $i -lt $cuts.Count; $i += 2) { $rows.Add(@($line.Substring($cuts[$i], $cuts[$i + 1]), $style)) }
        }
        else { Add-MaestroTuiWrapped $rows $line $style $Width }
    }
    return , $rows
}

function Write-MaestroTuiReader([hashtable]$App, $Canvas, [hashtable]$R) {
    $reader = $App.Reader
    $inner = [Math]::Max(1, $R.W - 4); $rowsH = [Math]::Max(1, $R.H - 2)
    if ($reader.Width -ne $inner -or $null -eq $reader.Rows) { $reader.Rows = Get-MaestroTuiReaderRows $reader.Text $reader.Kind $inner; $reader.Width = $inner }
    $total = $reader.Rows.Count
    $max = [Math]::Max(0, $total - $rowsH)
    $reader.Top = [Math]::Max(0, [Math]::Min($max, [int]$reader.Top))
    $reader.Height = $rowsH
    $percent = if ($max) { [int](100 * $reader.Top / $max) } else { 100 }
    Write-MaestroTuiBox $Canvas $R.X $R.Y $R.W $R.H $reader.Title $true "$([Math]::Min($total, $reader.Top + 1))-$([Math]::Min($total, $reader.Top + $rowsH)) de $total $($script:TG.sep) $percent%"
    for ($i = 0; $i -lt $rowsH -and $reader.Top + $i -lt $total; $i++) {
        $row = $reader.Rows[$reader.Top + $i]
        if ($row[1] -eq 'code') { $Canvas.Fill($R.X + 2, $R.Y + 1 + $i, $inner, 1, $script:TS.code) }
        [void]$Canvas.Put($R.X + 2, $R.Y + 1 + $i, [string]$row[0], $script:TS[$row[1]], $inner)
    }
}

# ---- superposiciones

function Get-MaestroTuiHelpRows {
    $g = $script:TG
    return @(
        @{ H = 'Global' },
        @{ K = '1 2 3 4  Alt+1..4'; T = 'Panel, nueva tarea, actividad, herramientas' },
        @{ K = 'Ctrl+N'; T = 'Nueva tarea' }, @{ K = 'Ctrl+X'; T = 'Detener el comando en curso' },
        @{ K = 'F5  Ctrl+R'; T = 'Actualizar repositorio y ejecuciones' }, @{ K = '?  F1'; T = 'Esta ayuda' }, @{ K = 'q  Ctrl+Q'; T = 'Salir' },
        @{ H = 'Panel' },
        @{ K = "$($g.up)$($g.down)  PgUp PgDn"; T = 'Moverse por las ejecuciones' }, @{ K = 'Enter'; T = 'Acciones del run seleccionado' },
        @{ K = 'v  r  d  o'; T = 'Respuesta, revisar, cambios, carpeta' }, @{ K = 'f  p'; T = 'Filtrar por repositorio, cambiar repositorio' },
        @{ H = 'Nueva tarea' },
        @{ K = 'Tab  Shift+Tab'; T = 'Siguiente o anterior campo' }, @{ K = $g.lr; T = 'Cambiar una opción' },
        @{ K = 'Ctrl+E  Ctrl+P'; T = 'Ejecutar o vista previa (dry-run)' }, @{ K = 'Alt+V'; T = 'Adjuntar la imagen del portapapeles' },
        @{ K = 'F4'; T = 'Repositorios recientes' },
        @{ H = 'Texto' },
        @{ K = "Ctrl+$($g.lr)"; T = 'Palabra anterior o siguiente' }, @{ K = 'Ctrl+Retroceso'; T = 'Borrar la palabra anterior' },
        @{ K = 'Ctrl+V'; T = 'Pegar (o el pegado propio de la terminal)' }
    )
}

function Write-MaestroTuiOverlay([hashtable]$App, $Canvas) {
    $overlay = $App.Overlay
    $W = $Canvas.Width; $H = $Canvas.Height
    switch ($overlay.Kind) {
        'help' {
            $rows = @(Get-MaestroTuiHelpRows)
            $ow = [Math]::Min(78, $W - 4); $oh = [Math]::Min($rows.Count + 4, $H - 2)
            $ox = [int](($W - $ow) / 2); $oy = [int](($H - $oh) / 2)
            Write-MaestroTuiBox $Canvas $ox $oy $ow $oh 'Atajos de teclado' $true 'Esc cerrar' 'overlay'
            for ($i = 0; $i -lt $rows.Count -and $i -lt $oh - 3; $i++) {
                $row = $rows[$i]
                if ($row.H) { $null = Write-MaestroTuiText $Canvas ($ox + 2) ($oy + 2 + $i) $row.H 'overlayTitle' ($ow - 4) }
                else { $null = Write-MaestroTuiLine $Canvas ($ox + 4) ($oy + 2 + $i) @($row.K.PadRight(22), 'overlayKey', $row.T, 'overlay') ($ow - 6) }
            }
        }
        'confirm' {
            $ow = [Math]::Min(66, $W - 4)
            $lines = @([Maestro.TuiCanvas]::Wrap($overlay.Message, $ow - 6))
            $oh = $lines.Count + 6
            $ox = [int](($W - $ow) / 2); $oy = [int](($H - $oh) / 2)
            Write-MaestroTuiBox $Canvas $ox $oy $ow $oh $overlay.Title $true '' 'overlay'
            for ($i = 0; $i -lt $lines.Count; $i++) { $null = Write-MaestroTuiText $Canvas ($ox + 3) ($oy + 2 + $i) $lines[$i] 'overlay' ($ow - 6) }
            $by = $oy + $oh - 2
            $yes = " $($overlay.Yes) "; $no = ' Cancelar '
            $col = $ox + $ow - 3 - [Maestro.TuiCanvas]::TextWidth($yes) - [Maestro.TuiCanvas]::TextWidth($no) - 2
            $col += (Write-MaestroTuiText $Canvas $col $by $no $(if ($overlay.Choice -eq 1) { 'buttonOn' } else { 'button' }) 20) + 2
            $null = Write-MaestroTuiText $Canvas $col $by $yes $(if ($overlay.Choice -eq 0) { 'buttonOn' } else { 'button' }) 30
        }
        'picker' {
            $items = $overlay.Items
            $ow = [Math]::Min(76, $W - 4); $oh = [Math]::Min($items.Count + 4, $H - 4)
            $ox = [int](($W - $ow) / 2); $oy = [int](($H - $oh) / 2)
            Write-MaestroTuiBox $Canvas $ox $oy $ow $oh $overlay.Title $true 'Esc cerrar' 'overlay'
            $rowsH = $oh - 4
            $top = Get-MaestroTuiListTop $overlay.List $items.Count $rowsH
            for ($i = 0; $i -lt $rowsH -and $top + $i -lt $items.Count; $i++) {
                $item = $items[$top + $i]
                $selected = ($top + $i) -eq $overlay.List.Index
                $ry = $oy + 2 + $i
                if ($selected) { $Canvas.Fill($ox + 1, $ry, $ow - 2, 1, $script:TS.sel); [void]$Canvas.Put($ox + 1, $ry, $script:TG.mark, $script:TS.selAccent, 1) }
                $parts = @($item.Label, $(if ($selected) { 'sel' } else { 'overlay' }))
                if ($item.Hint) { $parts += @("  $($item.Hint)", $(if ($selected) { 'selMuted' } else { 'overlayMuted' })) }
                $null = Write-MaestroTuiLine $Canvas ($ox + 3) $ry $parts ($ow - 8)
                if ($item.Key) { $null = Write-MaestroTuiText $Canvas ($ox + $ow - 4) $ry $item.Key $(if ($selected) { 'selAccent' } else { 'overlayKey' }) 1 }
            }
        }
        'prompt' {
            $ow = [Math]::Min(86, $W - 4)
            $lines = @([Maestro.TuiCanvas]::Wrap($overlay.Hint, $ow - 6))
            $oh = $lines.Count + 6
            $ox = [int](($W - $ow) / 2); $oy = [int](($H - $oh) / 2)
            Write-MaestroTuiBox $Canvas $ox $oy $ow $oh $overlay.Title $true '' 'overlay'
            for ($i = 0; $i -lt $lines.Count; $i++) { $null = Write-MaestroTuiText $Canvas ($ox + 3) ($oy + 2 + $i) $lines[$i] 'overlayMuted' ($ow - 6) }
            $App.Cursor = Write-MaestroTuiEditor $Canvas $overlay.Editor ($ox + 2) ($oy + $oh - 2) ($ow - 4) 1 $true ''
        }
    }
}
