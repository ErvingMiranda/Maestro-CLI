# TUI con teclas simuladas y procesos falsos: no lanza agentes ni toca el clipboard humano ni la consola real.
. (Join-Path $PSScriptRoot 'TestSupport.ps1')
$temp = New-TestDirectory
$beforeRuntime = $env:MAESTRO_RUNTIME_PATH
$beforeLocal = $env:LOCALAPPDATA
# Las preferencias del usuario real no entran ni se escriben en la prueba.
$env:LOCALAPPDATA = Join-Path $temp 'app data'
try {
    Initialize-MaestroTuiNative
    Initialize-MaestroTuiTheme $false $false
    $runtime = Join-Path $temp 'runtime'
    $env:MAESTRO_RUNTIME_PATH = $runtime
    $repo = Join-Path $temp 'repo con espacios'
    New-Item -ItemType Directory -Path $repo | Out-Null
    & git init -q $repo 2>$null
    & git -C $repo -c user.name=t -c user.email=t@example.invalid commit -q --allow-empty -m init 2>$null
    $originalSummaries = (Get-Command Get-MaestroRunSummaries).ScriptBlock
    # Solo runs del fixture: el runtime historico del checkout no entra en las aserciones.
    function Get-MaestroRunSummaries([string]$RuntimePath) { return @(& $originalSummaries $RuntimePath | Where-Object { $_.Directory.StartsWith($temp) }) }
    function Send([hashtable]$App, [string[]]$Keys) {
        foreach ($key in $Keys) {
            if ($key.StartsWith('text:')) { foreach ($char in $key.Substring(5).ToCharArray()) { Invoke-MaestroTuiKey $App @{ Name = 'Char'; Char = $char } } }
            else { Invoke-MaestroTuiKey $App (New-MaestroTuiKey $key) }
        }
    }
    function Frame([hashtable]$App, [int]$W = 120, [int]$H = 34) { $canvas = New-Object Maestro.TuiCanvas $W, $H; $null = Format-MaestroTuiFrame $App $canvas; return $canvas.ToText() }
    function Wait-Job([hashtable]$App, [int]$Seconds = 40) {
        $watch = [Diagnostics.Stopwatch]::StartNew()
        while (-not $App.Job.Done) {
            if ($watch.Elapsed.TotalSeconds -gt $Seconds) { Stop-MaestroProcessTree $App.Job.Id; throw 'El comando simulado no termina.' }
            [void](Update-MaestroTuiTick $App); Start-Sleep -Milliseconds 50
        }
    }
    function New-Run([string]$Name, [string]$Status, [string]$RepoPath) {
        $dir = Join-Path $runtime $Name
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        Write-Utf8 (Join-Path $dir 'run.yaml') "run_id: '$($Name.Substring($Name.Length - 8))'`ntimestamp: '2026-11-01 10:00:00'`nrepo: '$RepoPath'`ndriver: 'codex'`nrole: 'lead'`ngoal: 'Objetivo $Name'`nstatus: '$Status'`n"
        Write-Utf8 (Join-Path $dir 'response.md') "# Decisiones propuestas`n- uno`n- dos`n"
        return $dir
    }

    # ---- lienzo
    $canvas = New-Object Maestro.TuiCanvas 12, 3
    [void]$canvas.Put(0, 0, 'abcdefghijklmnop', 0, -1); [void]$canvas.Put(0, 1, ('ab' + [char]0x65E5 + 'cd'), 0, 4); [void]$canvas.Put(10, 2, ([string][char]0x65E5), 0, -1)
    Check 'lienzo recorta al borde y no parte caracteres anchos' (($canvas.ToText() -split "`n")[0] -eq 'abcdefghijkl' -and ($canvas.ToText() -split "`n")[1] -eq ('ab' + [char]0x65E5) -and ($canvas.ToText() -split "`n")[2] -eq ((' ' * 10) + [char]0x65E5))
    Check 'Fit marca el corte con elipsis por columnas' ([Maestro.TuiCanvas]::Fit('una frase larga', 8) -eq ('una fra' + [char]0x2026) -and [Maestro.TuiCanvas]::Fit('corta', 8) -eq 'corta')
    Check 'Wrap ajusta por palabras sin espacios iniciales' (([Maestro.TuiCanvas]::Wrap('uno dos tres cuatro', 8) -join '|') -eq 'uno dos|tres|cuatro')
    $first = $canvas.Render($script:MaestroTuiSgr)
    Check 'segundo cuadro identico no escribe nada' ($first.Length -gt 0 -and $canvas.Render($script:MaestroTuiSgr) -eq '')
    [void]$canvas.Put(0, 2, 'X', 0, -1)
    $diff = $canvas.Render($script:MaestroTuiSgr)
    Check 'volcado por diferencias reescribe solo la fila cambiada' ($diff -match '\[3;1H' -and $diff -notmatch '\[1;1H' -and $diff -notmatch '\[2;1H') $diff

    # ---- teclado
    $altGr = ConvertTo-MaestroTuiKey (New-Object ConsoleKeyInfo '@', ([ConsoleKey]::D2), $false, $true, $true)
    $ctrlE = ConvertTo-MaestroTuiKey (New-Object ConsoleKeyInfo ([char]5), ([ConsoleKey]::E), $false, $false, $true)
    $shiftTab = ConvertTo-MaestroTuiKey (New-Object ConsoleKeyInfo ([char]9), ([ConsoleKey]::Tab), $true, $false, $false)
    $altV = ConvertTo-MaestroTuiKey (New-Object ConsoleKeyInfo 'v', ([ConsoleKey]::V), $false, $true, $false)
    Check 'AltGr escribe texto y los atajos llevan nombre' ($altGr.Name -eq 'Char' -and $altGr.Char -eq '@' -and $ctrlE.Name -eq 'Ctrl+E' -and $shiftTab.Name -eq 'Shift+Tab' -and $altV.Name -eq 'Alt+V')

    # ---- editor
    $editor = New-MaestroTuiEditor 'hola mundo'
    [void](Update-MaestroTuiEditor $editor (New-MaestroTuiKey 'Ctrl+LeftArrow'))
    [void](Update-MaestroTuiEditor $editor (New-MaestroTuiKey 'X'))
    Check 'editor inserta en el cursor tras saltar palabra' ($editor.Text -eq 'hola Xmundo' -and $editor.Pos -eq 6)
    [void](Update-MaestroTuiEditor $editor (New-MaestroTuiKey 'Ctrl+Backspace'))
    Check 'Ctrl+Retroceso borra la palabra anterior' ($editor.Text -eq 'hola mundo') $editor.Text
    $editor.Pos = 0
    Check 'Retroceso al inicio no borra y Enter de una linea confirma' ((Update-MaestroTuiEditor $editor (New-MaestroTuiKey 'Backspace')) -eq '' -and $editor.Text -eq 'hola mundo' -and (Update-MaestroTuiEditor $editor (New-MaestroTuiKey 'Enter')) -eq 'submit')
    $multi = New-MaestroTuiEditor "primera linea larga`ncorta`nultima" $true
    $multi.Pos = 15
    [void](Update-MaestroTuiEditor $multi (New-MaestroTuiKey 'DownArrow') 40)
    $afterShort = $multi.Pos
    [void](Update-MaestroTuiEditor $multi (New-MaestroTuiKey 'DownArrow') 40)
    Check 'flechas verticales conservan la columna deseada entre lineas cortas' ($afterShort -eq 25 -and $multi.Pos -eq 32) "$afterShort $($multi.Pos)"
    Check 'salir del editor por los bordes devuelve el foco' ((Update-MaestroTuiEditor $multi (New-MaestroTuiKey 'DownArrow') 40) -eq 'down' -and (Update-MaestroTuiEditor (New-MaestroTuiEditor 'x' $true) (New-MaestroTuiKey 'UpArrow') 40) -eq 'up')
    [void](Update-MaestroTuiEditor $multi (New-MaestroTuiKey 'Home')); [void](Update-MaestroTuiEditor $multi (New-MaestroTuiKey 'Enter'))
    Check 'Enter en multilinea inserta salto y Home va al inicio de la linea' ($multi.Text -eq "primera linea larga`ncorta`n`nultima")
    Check 'Tab de un pegado se conserva como texto' ((Update-MaestroTuiEditor $multi @{ Name = 'Tab'; Char = [char]9; Burst = $true }) -eq '' -and $multi.Text.Contains('    ') -and (Update-MaestroTuiEditor $multi @{ Name = 'Tab'; Char = [char]9 }) -eq 'ignored')
    function Get-MaestroTuiClipboardText { return "C:\una`r`nruta" }
    $single = New-MaestroTuiEditor ''
    [void](Update-MaestroTuiEditor $single (New-MaestroTuiKey 'Ctrl+V'))
    Check 'Ctrl+V pega texto y una linea no admite saltos' ($single.Text -eq 'C:\una ruta')

    # ---- listas
    $list = @{ Index = 0; Top = 0 }
    [void](Update-MaestroTuiList $list 20 (New-MaestroTuiKey 'UpArrow'))
    $atTop = $list.Index
    [void](Update-MaestroTuiList $list 20 (New-MaestroTuiKey 'PageDown') 5)
    $paged = $list.Index
    [void](Update-MaestroTuiList $list 20 (New-MaestroTuiKey 'End'))
    Check 'lista respeta limites, pagina y extremos' ($atTop -eq 0 -and $paged -eq 5 -and $list.Index -eq 19 -and (Get-MaestroTuiListTop $list 20 6) -eq 14)
    $empty = @{ Index = 3; Top = 2 }
    Check 'lista vacia no indexa fuera de rango' ((Update-MaestroTuiList $empty 0 (New-MaestroTuiKey 'DownArrow')) -and $empty.Index -eq 0 -and (Get-MaestroTuiListTop $empty 0 5) -eq 0)

    # ---- estado inicial, repositorio y ejecuciones
    $app = New-MaestroTuiApp (Join-Path $temp 'entry.ps1') '0.7.0' $repo
    Check 'repositorio Git valido con rama y estado' ($app.Repo.Valid -and $app.Repo.Branch -and $app.Repo.Clean -and $app.Task.Focus -eq 'task') ($app.Repo | Out-String)
    Check 'sin ejecuciones muestra estado vacio util' ((Frame $app) -match 'Todavía no hay ejecuciones')
    $dirA = New-Run '20261101-100000-repo-aaaa0001' 'completed' $repo
    $dirB = New-Run '20261101-090000-otro-bbbb0002' 'failed' (Join-Path $temp 'otro')
    Write-Utf8 (Join-Path $dirA 'subagents.json') '{"status":"partial","agents":[{"name":"api","status":"completed","driver":"codex","model":"m","scope":["src"]},{"name":"docs","status":"failed","driver":"codex","model":"m","scope":["docs"]}]}'
    Send $app @('F5')
    Check 'filtro por repositorio y f alterna a todos' ($app.Visible.Count -eq 1 -and $app.Visible[0].Directory -eq $dirA -and $(Send $app @('f'); $app.Visible.Count -eq 2))
    Send $app @('f')
    $homeFrame = Frame $app
    Check 'panel muestra ejecuciones, detalle y subagentes del run' ($homeFrame -match 'Ejecuciones' -and $homeFrame -match 'aaaa0001' -and $homeFrame -match 'Subagentes\s+. api\s+. docs' -and $homeFrame -match 'completado') $homeFrame
    $bad = Join-Path $temp 'no es repo'
    New-Item -ItemType Directory -Path $bad | Out-Null
    Set-MaestroTuiRepo $app $bad
    Check 'carpeta sin Git queda como error visible' (-not $app.Repo.Valid -and $app.Repo.Error -eq 'No es un repositorio Git.' -and $app.Notice.Kind -eq 'err' -and (Frame $app) -match 'No es un repositorio Git')
    Set-MaestroTuiRepo $app $repo

    # ---- navegacion y superposiciones
    Send $app @('2'); $onTask = $app.Screen
    Send $app @('text:1q?')
    Check 'en el formulario las teclas son texto, no atajos' ($onTask -eq 'task' -and $app.Screen -eq 'task' -and $app.Task.Text.Text -eq '1q?' -and -not $app.Quit -and -not $app.Overlay)
    Send $app @('Escape', '4'); $onTools = $app.Screen
    Send $app @('3'); $onActivity = $app.Screen
    Send $app @('?'); $help = $app.Overlay.Kind
    Send $app @('Escape')
    Check 'digitos cambian de pantalla, ? abre y Esc cierra la ayuda' ($onTools -eq 'tools' -and $onActivity -eq 'activity' -and $help -eq 'help' -and -not $app.Overlay)
    Check 'actividad vacia explica que hacer' ((Frame $app) -match 'Sin actividad en esta sesión')
    Send $app @('Alt+D1', 'Enter')
    Check 'Enter en el panel abre las acciones del run' ($app.Overlay.Kind -eq 'picker' -and @($app.Overlay.Items | Where-Object { $_.Action.Do -eq 'response' }).Count -eq 1)
    Send $app @('v')
    Check 'atajo del menu abre la respuesta en el lector' ($app.Reader -and $app.Reader.Text -match 'Decisiones' -and -not $app.Overlay -and (Frame $app 80 20) -match 'Respuesta')
    Send $app @('End', 'PageUp', 'Escape')
    Check 'lector se desplaza sin salir de rango y Esc vuelve' ($null -eq $app.Reader)
    Send $app @('Enter')
    Check 'run anterior sin handoff no ofrece contexto' (-not @($app.Overlay.Items | Where-Object { $_.Key -eq 'h' }).Count)
    Send $app @('Escape')
    $handoff = Join-Path $dirA 'handoff.md'
    Write-Utf8 $handoff "# Contexto del run`nObjetivo y restricciones guardados.`n"
    Send $app @('Enter', 'h')
    Check 'contexto del run abre el handoff guardado sin ejecutar' ($app.Reader.Path -eq $handoff -and $app.Reader.Text -eq (Read-Utf8 $handoff) -and -not $app.Job -and -not $app.Overlay -and (Frame $app) -match 'Contexto del run')
    Send $app @('Escape')
    Send $app @('w')
    Check 'revision inexistente avisa en lugar de abrir vacio' ($app.Notice.Kind -eq 'err' -and $app.Notice.Text -match 'todavía no tiene revisión')
    function Invoke-MaestroCommandCapture { param($EntryPoint, $Arguments) $script:captured = $Arguments; return @{ Code = 0; Text = "diff --git a/x b/x`n+nuevo`n-viejo" } }
    Send $app @('d')
    Check 'diff usa el comando de la CLI y se muestra coloreado' (($script:captured -join '|') -eq "diff|--|$dirA" -and $app.Reader.Kind -eq 'diff' -and (Frame $app) -match '\+nuevo')
    Send $app @('Escape')
    function Invoke-MaestroCommandCapture { return @{ Code = 2; Text = '[!!] Este run no tiene changes.patch.' } }
    Send $app @('d')
    Check 'diff fallido muestra el error del core' ($app.Notice.Kind -eq 'err' -and $app.Notice.Text -match 'changes.patch' -and -not $app.Reader)

    # ---- formulario: campos dinamicos y validacion
    $app.Task.Text = New-MaestroTuiEditor '' $true
    Send $app @('n')
    $fields = (Get-MaestroTuiTaskFields $app.Task) -join ','
    $app.Task.Focus = 'driver'; Send $app @('RightArrow')
    $claudeFields = (Get-MaestroTuiTaskFields $app.Task) -join ','
    Send $app @('LeftArrow', 'Tab', 'RightArrow')
    Check 'esfuerzo solo con Codex y pruebas solo con implement' ($fields -eq 'repo,driver,role,effort,task,files,dirty,actions' -and $claudeFields -eq 'repo,driver,role,task,files,dirty,actions' -and $app.Task.Role -eq 'implement' -and ((Get-MaestroTuiTaskFields $app.Task) -join ',') -match 'files,tests,actions')
    Send $app @('LeftArrow', 'Ctrl+E')
    Check 'ejecutar sin tarea avisa y enfoca la tarea' ($app.Notice.Kind -eq 'err' -and $app.Task.Focus -eq 'task' -and -not $app.Job)
    $script:started = New-Object 'Collections.Generic.List[string]'
    $realStart = (Get-Command Start-MaestroCommandProcess).ScriptBlock
    function Start-MaestroCommandProcess { param($EntryPoint, $Arguments) $script:started.Add($Arguments -join '|'); throw 'simulado' }
    Send $app @("text:Revisar `"login`" y documentar")
    $app.Task.Effort = 'high'
    Send $app @('Ctrl+E', 'Ctrl+P')
    $app.Task.Role = 'implement'; $app.Task.Tests = New-MaestroTuiEditor 'npm test'
    Send $app @('Ctrl+E')
    $app.Task.Role = 'explore'; $app.Task.AllowDirty = $true; $app.Task.Driver = 'claude'
    Send $app @('Ctrl+E')
    Check 'formulario construye el mismo argv que GUI y CLI' ($script:started[0] -eq "run|--repo|$repo|--driver|codex|--role|lead|--task|Revisar `"login`" y documentar|--reasoning|high" -and $script:started[1].EndsWith('|--dry-run') -and $script:started[2] -match '\|--role\|implement\|.*\|--test\|npm test$' -and $script:started[3] -match '--driver\|claude\|--role\|explore' -and $script:started[3] -notmatch 'reasoning' -and $script:started[3].EndsWith('--allow-dirty')) ($script:started -join "`n")
    Check 'fallo al lanzar conserva la tarea y lo explica' ($app.Notice.Kind -eq 'err' -and $app.Task.Text.Text -match 'login' -and -not $app.Job)
    $app.Task.Repo = New-MaestroTuiEditor $bad; $app.Task.Focus = 'repo'
    Send $app @('Ctrl+E')
    Check 'repositorio invalido bloquea antes de lanzar' ($app.Task.Focus -eq 'repo' -and $app.Notice.Text -match 'repositorio Git' -and $script:started.Count -eq 4)
    Set-MaestroTuiRepo $app $repo
    $app.Task.Driver = 'codex'; $app.Task.Role = 'lead'; $app.Task.AllowDirty = $false

    # ---- adjuntos y capturas en el borrador
    $source = Join-Path $temp 'evidencia con espacios.txt'
    Write-Utf8 $source 'evidencia original'
    $app.Task.Focus = 'files'
    Send $app @('Enter')
    $prompted = $app.Overlay.Kind
    Send $app @("text:`"$source`"", 'Enter')
    Write-Utf8 $source 'cambio posterior'
    $draft = Get-MaestroTuiDraft $app
    Check 'adjunto se copia al borrador y conserva la tarea' ($prompted -eq 'prompt' -and $app.Task.Files.Count -eq 1 -and (Read-Utf8 (Join-Path $draft 'attachments\attachment-01.txt')) -eq 'evidencia original' -and (Read-Utf8 (Join-Path $draft 'task.txt')) -match 'login')
    function Get-MaestroClipboardImage { Add-Type -AssemblyName System.Drawing; return (New-Object Drawing.Bitmap 2, 2) }
    Send $app @('Alt+V', 'Alt+V')
    Check 'Alt+V adjunta capturas repetidas' (@($app.Task.Files | Where-Object { $_ -like '*clipboard-0*.png' }).Count -eq 2 -and $app.Notice.Kind -eq 'ok')
    function Get-MaestroClipboardImage { throw 'Clipboard ocupado' }
    Send $app @('Alt+V')
    Check 'clipboard ocupado degrada sin perder tarea ni adjuntos' ($app.Notice.Kind -eq 'err' -and $app.Task.Files.Count -eq 3 -and $app.Task.Text.Text -match 'login')
    $app.Task.FileIndex = 0
    Send $app @('Delete')
    Check 'Supr quita solo la copia del borrador' ($app.Task.Files.Count -eq 2 -and (Test-Path -LiteralPath $source) -and -not (Test-Path -LiteralPath (Join-Path $draft 'attachments\attachment-01.txt')))
    Send $app @('Ctrl+E')
    Check 'con adjuntos el run recibe el borrador' ($script:started[-1] -match "\|--capture-draft\|$($app.Task.DraftId)$")
    Set-Item Function:\Start-MaestroCommandProcess $realStart

    # ---- trabajo real en segundo plano con un entrypoint falso
    $entry = Join-Path $temp 'entry.ps1'
    Write-Utf8 $entry @'
if ($args[0] -eq 'sleep') { Start-Sleep -Seconds 60; exit 0 }
if ($args[0] -eq 'fail') { [Console]::Error.WriteLine('[XX] fallo controlado'); exit 7 }
$foreign = Join-Path $env:MAESTRO_RUNTIME_PATH '20261109-115959-otro-dddd0004'
New-Item -ItemType Directory -Path $foreign -Force | Out-Null
[IO.File]::WriteAllText((Join-Path $foreign 'run.yaml'), "run_id: 'dddd0004'`nrepo: 'C:\otra terminal'`nstatus: 'running'`n")
$dir = Join-Path $env:MAESTRO_RUNTIME_PATH '20261109-120000-repo-cccc0003'
New-Item -ItemType Directory -Path (Join-Path $dir 'subagents\01-api') -Force | Out-Null
[IO.File]::WriteAllText((Join-Path $dir 'run.yaml'), "run_id: 'cccc0003'`ntimestamp: '2026-11-09 12:00:00'`nrepo: '$($args[2])'`ndriver: 'codex'`nrole: 'lead'`ngoal: 'Objetivo vivo'`nstatus: 'running'`n")
Write-Output '[--] Evaluando investigaciones independientes...'
Write-Output '[--] Subagentes: 1, maximo paralelo: 3.'
$observed = Join-Path $env:MAESTRO_RUNTIME_PATH 'activity-observed'
$deadline = [Diagnostics.Stopwatch]::StartNew()
while (-not (Test-Path -LiteralPath $observed)) {
    if ($deadline.Elapsed.TotalSeconds -ge 60) { throw 'El test no confirmo la actividad en vivo.' }
    Start-Sleep -Milliseconds 50
}
[IO.File]::WriteAllText((Join-Path $dir 'subagents.json'), '{"status":"completed","agents":[{"name":"api","status":"completed","driver":"codex","model":"m","scope":["src"]}]}')
[IO.File]::WriteAllText((Join-Path $dir 'run.yaml'), "run_id: 'cccc0003'`ntimestamp: '2026-11-09 12:00:00'`nrepo: '$($args[2])'`ndriver: 'codex'`nrole: 'lead'`ngoal: 'Objetivo vivo'`nstatus: 'completed'`n")
[IO.File]::WriteAllText((Join-Path $dir 'response.md'), "# Hallazgos`n- listo`n")
Write-Output 'Ejecutando con Codex...'
Write-Output '[OK] Tarea completada en 2 s'
Write-Output 'Run: cccc0003'
exit 0
'@
    $app.EntryPoint = $entry
    $app.Task = New-MaestroTuiTask $app.Settings $repo
    Send $app @('Escape', 'n', 'text:Objetivo vivo', 'Ctrl+E')
    $screen = $app.Screen
    Send $app @('2', 'Ctrl+E', 'Alt+D3')
    $refused = $app.Notice.Text
    $watch = [Diagnostics.Stopwatch]::StartNew(); $live = ''
    try {
        while (-not $app.Job.Done -and $watch.Elapsed.TotalSeconds -lt 40) {
            [void](Update-MaestroTuiTick $app)
            if ($app.Job.Subagents.Status -eq 'running') {
                $live = Frame $app
                if ($live -match 'subagentes en paralelo' -and $live -match 'api\s+en curso') { break }
            }
            Start-Sleep -Milliseconds 50
        }
    }
    finally { Write-Utf8 (Join-Path $runtime 'activity-observed') 'observed' }
    Wait-Job $app
    Check 'ejecutar abre la actividad y rechaza un segundo comando' ($screen -eq 'activity' -and $refused -match 'Ya hay un comando en curso')
    Check 'actividad en vivo muestra etapa y subagentes del disco' ($live -match 'en curso' -and $live -match 'subagentes en paralelo' -and $live -match 'api\s+en curso') $live
    $done = Frame $app
    Check 'al terminar detecta run, resultado y subagentes completados' ($app.Job.Result -eq 'ok' -and $app.Job.RunId -eq 'cccc0003' -and $app.Job.RunDir -like '*cccc0003' -and $app.Job.Subagents.Status -eq 'completed' -and $done -match 'completado' -and $done -match 'Tarea completada') $done
    Check 'la lista se refresca y selecciona el run nuevo' ((Get-MaestroTuiSelectedRun $app).Id -eq 'cccc0003')
    Send $app @('Enter')
    Check 'Enter en actividad abre el resultado del run' ($app.Reader -and $app.Reader.Path -like '*cccc0003*response.md' -and $app.Reader.Text -match 'Hallazgos')
    $app.Reader = $null
    [void](Start-MaestroTuiJob $app @('fail') @{ Kind = 'tool'; Label = 'Diagnóstico' })
    Wait-Job $app
    Check 'codigo de salida y stderr del core se muestran' ($app.Job.Result -eq 'failed' -and $app.Job.ExitCode -eq 7 -and $app.Notice.Kind -eq 'err' -and (Frame $app) -match 'fallo controlado' -and (Frame $app) -match 'código 7')
    [void](Start-MaestroTuiJob $app @('sleep') @{ Kind = 'tool'; Label = 'Espera' })
    Send $app @('Ctrl+X'); $confirm = $app.Overlay.Kind
    Send $app @('Escape')
    $stillRunning = -not $app.Job.Done -and -not $app.Job.Cancelled
    Send $app @('Ctrl+X', 's')
    Wait-Job $app 20
    Check 'detener pide confirmacion y termina el arbol de procesos' ($confirm -eq 'confirm' -and $stillRunning -and $app.Job.Result -eq 'cancelled')
    [void](Start-MaestroTuiJob $app @('sleep') @{ Kind = 'tool'; Label = 'Espera' })
    Send $app @('q'); $askQuit = $app.Overlay.Kind
    Send $app @('n')
    $kept = -not $app.Quit
    Send $app @('Ctrl+Q', 's')
    $jobPid = $app.Job.Id
    Check 'salir con un comando en curso confirma y lo detiene' ($askQuit -eq 'confirm' -and $kept -and $app.Quit -and $app.Job.Cancelled)
    $deadline = [Diagnostics.Stopwatch]::StartNew()
    while ((Get-Process -Id $jobPid -ErrorAction SilentlyContinue) -and $deadline.Elapsed.TotalSeconds -lt 10) { Start-Sleep -Milliseconds 100 }
    Check 'no queda proceso huerfano' (-not (Get-Process -Id $jobPid -ErrorAction SilentlyContinue))

    # ---- configuracion
    $app = New-MaestroTuiApp $entry '0.7.0' $repo
    $config = Join-Path $temp 'config.yaml'
    $original = "# keep comment`ndriver:`n  default: codex`nreview:`n  driver: codex`nreasoning:`n  default: medium`nsubagents:`n  enabled: true`n  max_parallel: 3`n  preferred: luna`nversion: 0.1`nunknown:`n  value: keep`n"
    Write-Utf8 $config $original
    # Guardar escribe en las preferencias de usuario, nunca en el YAML versionado.
    $app.ConfigPath = Join-Path $Root 'config\maestro.yaml'; $app.UserConfigPath = $config
    $versionedBefore = Read-Utf8 $app.ConfigPath
    Check 'la TUI apunta sus preferencias a LOCALAPPDATA' ((New-MaestroTuiApp $entry '0.7.0' $repo).UserConfigPath -eq (Join-Path $env:LOCALAPPDATA 'Maestro\config.yaml'))
    Send $app @('4', 'Tab', 'RightArrow', 'DownArrow', 'RightArrow', 'DownArrow', 'RightArrow', 'RightArrow', 'DownArrow', 'LeftArrow', 'DownArrow', 'End', 'Backspace', 'text:4', 'DownArrow', 'Ctrl+Home', 'Ctrl+Delete', 'text:haiku', 'Ctrl+S')
    $saved = Read-MaestroYaml (Read-Utf8 $config)
    Check 'configuracion guarda opciones reales con el editor del core' ($saved.driver.default -eq 'claude' -and $saved.review.driver -eq 'claude' -and $saved.reasoning.default -eq 'xhigh' -and $saved.subagents.enabled -eq $false -and $saved.subagents.max_parallel -eq 4 -and $saved.subagents.preferred -eq 'haiku') (Read-Utf8 $config)
    Check 'configuracion preserva comentarios version y campos ajenos y refresca el formulario' ((Read-Utf8 $config) -match '# keep comment' -and $saved.version -eq '0.1' -and $saved.unknown.value -eq 'keep' -and $app.Settings.Driver -eq 'claude' -and $app.Task.Driver -eq 'claude' -and (Read-Utf8 $app.ConfigPath) -ceq $versionedBefore)
    $before = Read-Utf8 $config
    $app.Tools.Config.Parallel = New-MaestroTuiEditor '0'
    Send $app @('Ctrl+S')
    Check 'valor invalido no reemplaza el archivo y lo explica' ((Read-Utf8 $config) -ceq $before -and $app.Notice.Kind -eq 'err' -and $app.Notice.Text -match 'max_parallel')
    $app.Tools.Config.Driver = 'codex'
    Send $app @('Escape')
    Check 'salir de herramientas sin guardar no toca el archivo' ((Read-Utf8 $config) -ceq $before -and $app.Screen -eq 'home')
    $app.Tools.Focus = 'list'; $app.Screen = 'tools'
    $app.Tools.List.Index = 4
    Send $app @('Enter')
    Check 'instalar actualizacion exige buscar primero' ($app.Notice.Text -match 'Busca actualizaciones primero' -and -not $app.Overlay)

    # ---- render responsivo en todas las pantallas y superposiciones
    $script:renderFailures = @()
    foreach ($size in @(@(40, 10), @(50, 12), @(60, 20), @(80, 24), @(100, 30), @(140, 45), @(220, 60))) {
        foreach ($screenName in @('home', 'task', 'activity', 'tools')) {
            foreach ($overlay in @($null, @{ Kind = 'help' }, @{ Kind = 'confirm'; Title = 'T'; Message = 'Mensaje largo de confirmación que debe ajustarse sin desbordar.'; Action = @{ Do = 'stop' }; Yes = 'Sí'; Choice = 1 })) {
                $app.Screen = $screenName; $app.Overlay = $overlay
                try {
                    $text = Frame $app $size[0] $size[1]
                    $lines = @($text -split "`n")
                    if ($lines.Count -ne $size[1] -or @($lines | Where-Object { [Maestro.TuiCanvas]::TextWidth($_) -gt $size[0] }).Count) { $script:renderFailures += "$screenName $($size -join 'x') dimensiones" }
                    if ($size[0] -lt 50 -and $text -notmatch 'demasiado pequeña') { $script:renderFailures += "$screenName pequeño sin aviso" }
                }
                catch { $script:renderFailures += "$screenName $($size -join 'x'): $($_.Exception.Message)" }
            }
        }
    }
    $app.Overlay = $null
    Check 'todas las pantallas caben de 40x10 a 220x60 sin errores' (-not $script:renderFailures.Count) ($script:renderFailures -join '; ')
    $app.Screen = 'task'
    $narrow = Frame $app 60 20
    Check 'formulario estrecho conserva campos y cursor' ($narrow -match 'Repositorio' -and $narrow -match 'Tarea' -and $narrow -match 'Ejecutar' -and $app.Cursor)
    Initialize-MaestroTuiTheme $true $true
    Check 'NO_COLOR quita colores y ASCII evita glifos de caja' (-not @($script:MaestroTuiSgr | Where-Object { $_ -match '38;2' }).Count -and (Frame $app 80 24) -match '\+-' -and (Frame $app 80 24) -notmatch [char]0x2500)
    Initialize-MaestroTuiTheme $false $false

    # ---- bucle principal: redimension, salida y restauracion de consola
    $script:keys = New-Object 'Collections.Generic.Queue[object]'
    $script:sizes = New-Object 'Collections.Generic.Queue[object]'
    $script:output = New-Object Text.StringBuilder
    $script:events = New-Object 'Collections.Generic.List[string]'
    $script:interactive = $true
    function Test-MaestroInteractive { return $script:interactive }
    function Enter-MaestroTuiConsole { $script:events.Add('enter'); return @{ Mode = 0 } }
    function Exit-MaestroTuiConsole { param($State) $script:events.Add('exit') }
    function Get-MaestroTuiSize { if ($script:sizes.Count -gt 1) { return $script:sizes.Dequeue() }; return $script:sizes.Peek() }
    function Write-MaestroTuiOutput { param([string]$Text) [void]$script:output.Append($Text) }
    function Read-MaestroTuiInput { if (-not $script:keys.Count) { throw 'Lectura no prevista' }; return $script:keys.Dequeue() }
    foreach ($size in @(@{ W = 100; H = 30 }, @{ W = 100; H = 30 }, @{ W = 70; H = 22 })) { $script:sizes.Enqueue($size) }
    foreach ($key in @('2', $null, 'Escape', $null, 'q')) { $script:keys.Enqueue($(if ($key) { New-MaestroTuiKey $key } else { $null })) }
    Invoke-MaestroTui $entry '0.7.0' 'home' $repo
    $out = $script:output.ToString()
    Check 'bucle redibuja, limpia una vez por redimension y sale con q' (($script:events -join ',') -eq 'enter,exit' -and ([regex]::Matches($out, [regex]::Escape("$([char]27)[2J"))).Count -eq 2 -and $out -match 'Ejecuciones' -and $out -match '2026h')
    $script:events.Clear()
    $script:keys.Enqueue((New-MaestroTuiKey 'n'))
    $threw = Rejects { Invoke-MaestroTui $entry '0.7.0' 'home' $repo }
    Check 'un error dentro de la TUI restaura la consola igualmente' ($threw -and ($script:events -join ',') -eq 'enter,exit')
    $script:interactive = $false
    $script:events.Clear()
    $fallback = Invoke-MaestroMenu $entry '0.7.0' | Out-String
    $configFallback = Invoke-MaestroConfigTui @{ Version = '0.7.0'; Repo = $repo; Driver = 'codex'; Reasoning = 'medium'; Subagents = 'enabled'; Reviewer = 'codex'; Role = 'lead'; RuntimePath = $runtime } $config | Out-String
    Check 'sin terminal interactiva no abre la TUI ni lee teclas' (-not $script:events.Count -and $fallback -match 'terminal interactiva' -and $fallback -match 'maestro run' -and $configFallback -match 'Configuracion efectiva')

    # ---- adaptador de procesos compartido con la GUI
    $argvFile = Join-Path $temp 'argv.json'
    $adapter = Join-Path $temp 'entry adapter.ps1'
    Write-Utf8 $adapter ('[IO.File]::WriteAllText(''' + $argvFile.Replace("'", "''") + ''', (ConvertTo-Json -InputObject @($args)), (New-Object Text.UTF8Encoding $false)); [Console]::Error.WriteLine("diagnóstico"); exit 5')
    $session = Start-MaestroCommandProcess $adapter @('run', '--task', "Texto `"literal`" con espacios`ny linea", '--repo', $repo)
    $limit = [Diagnostics.Stopwatch]::StartNew()
    while (-not $session.Done -and $limit.Elapsed.TotalSeconds -lt 20) { [void](Receive-MaestroCommandOutput $session); Start-Sleep -Milliseconds 50 }
    $received = (Read-Utf8 $argvFile) | ConvertFrom-Json
    Check 'adaptador PS5.1 conserva comillas, saltos, rutas, stderr y codigo' ($received[2] -ceq "Texto `"literal`" con espacios`ny linea" -and $received[4] -eq $repo -and $session.ExitCode -eq 5 -and ($session.Lines -join '') -match 'diagn')
}
catch { $script:failed++; Write-Output "FAIL exception $_ $($_.ScriptStackTrace)" }
finally {
    $env:MAESTRO_RUNTIME_PATH = $beforeRuntime
    $env:LOCALAPPDATA = $beforeLocal
    Remove-TestDirectory $temp
}
Complete-Tests
