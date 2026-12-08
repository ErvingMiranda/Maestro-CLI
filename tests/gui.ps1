# GUI WPF real, core simulado: no llama modelos ni toca el clipboard humano.
. (Join-Path $PSScriptRoot 'TestSupport.ps1')
. (Join-Path $Root 'scripts\Maestro.Gui.ps1')
Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName System.Drawing
$temp = New-TestDirectory
$window = $null
$beforeEnv = @{}
foreach ($name in @('MAESTRO_RUNTIME_PATH', 'MAESTRO_STUB_CODE', 'MAESTRO_STUB_STDOUT', 'MAESTRO_STUB_STDERR', 'MAESTRO_STUB_VERSION_STDOUT', 'MAESTRO_STUB_PROBE', 'MAESTRO_STUB_ACTION', 'MAESTRO_UI_LOG', 'LOCALAPPDATA')) { $beforeEnv[$name] = [Environment]::GetEnvironmentVariable($name) }
# Simula los ticks del DispatcherTimer sin bucle de mensajes.
function Wait-GuiIdle([hashtable]$State, [int]$Seconds = 60) {
    $limit = [Diagnostics.Stopwatch]::StartNew()
    while ($State.Busy) {
        if ($limit.Elapsed.TotalSeconds -gt $Seconds) { $State.Process.Kill(); throw 'El comando del core no termina.' }
        Start-Sleep -Milliseconds 50
        Complete-MaestroGuiCommand $State
    }
}
function Wait-GuiCore([hashtable]$State, [string[]]$Arguments) {
    Start-MaestroGuiCommand $State $Arguments
    Wait-GuiIdle $State
}
try {
    $values = @{ repo = 'C:\repo con espacios'; task = "Revisar `"nombre`"`nsegunda línea `$() ; sin ejecutar"; driver = 'codex'; role = 'implement'; reasoning = 'xhigh'; tests = 'powershell -File tests.ps1'; allowDirty = $true }
    $images = @('C:\capturas\una imagen.png', 'C:\capturas\dos.png')
    $arguments = @(New-MaestroTaskArguments $values $images)
    Check 'GUI envia task literal repo rol driver reasoning tests y attachments al core' ($arguments[0] -eq 'run' -and $arguments[2] -eq $values.repo -and $arguments[8] -ceq $values.task -and $arguments -contains 'xhigh' -and $arguments -contains '--test' -and @($arguments | Where-Object { $_ -eq '--attach' }).Count -eq 2 -and $arguments -contains '--allow-dirty') ($arguments -join '|')
    Check 'preview reutiliza run dry-run' ((New-MaestroTaskArguments $values $images "" $true) -contains '--dry-run')
    $values.driver = 'claude'
    Check 'GUI no envia reasoning a Claude' ((New-MaestroTaskArguments $values $images) -notcontains '--reasoning')
    $values.role = 'lead'
    Check 'GUI no envia comando tests fuera de implement' ((New-MaestroTaskArguments $values $images) -notcontains '--test')
    $values.task = ' '
    Check 'GUI tarea vacia conserva formulario y no arranca' (Rejects { New-MaestroTaskArguments $values $images })
    $values.task = 'task'; $values.repo = ''
    Check 'GUI necesita repo explicito o detectado' (Rejects { New-MaestroTaskArguments $values $images })
    $entry = Join-Path $temp 'fake core.ps1'
    Write-Utf8 $entry '[Console]::Out.WriteLine((ConvertTo-Json -InputObject @($args) -Compress)); [Console]::Error.WriteLine("diagnóstico"); exit 7'
    $literal = @('run', '--task', "comillas `"dobles`" y 'simples'`nsegunda linea `$(Get-ChildItem) ; | &", '--repo', 'C:\repo with spaces\', '--image', 'C:\una imagen.png')
    $info = New-MaestroGuiProcessInfo $entry $literal $temp
    Check 'proceso GUI STA oculto sin shell con streams separados' ($info.Arguments -match '^-STA -NoProfile -File ' -and $info.CreateNoWindow -and -not $info.UseShellExecute -and $info.RedirectStandardOutput -and $info.RedirectStandardError -and $info.WorkingDirectory -eq $temp)
    $proc = New-Object Diagnostics.Process
    $proc.StartInfo = $info
    [void]$proc.Start()
    $outTask = $proc.StandardOutput.ReadToEndAsync(); $errTask = $proc.StandardError.ReadToEndAsync()
    if (-not $proc.WaitForExit(10000)) { $proc.Kill(); throw 'Proceso GUI no termina.' }
    $parsed = ConvertFrom-Json -InputObject $outTask.GetAwaiter().GetResult()
    Check 'argv literal atraviesa PowerShell sin interpolar ni perder comillas' (($parsed -join '|') -ceq ($literal -join '|')) ($parsed -join '|')
    Check 'stderr y exit del core se conservan' ($proc.ExitCode -eq 7 -and $errTask.GetAwaiter().GetResult() -match 'diagn')
    $proc.Dispose()

    # Los eventos se conectan a controles WPF reales; el comando facturable es reemplazado.
    $script:guiSettings = @{ Repo = (Join-Path $temp 'repo'); RuntimePath = (Join-Path $temp 'runtime'); Driver = 'codex'; Reviewer = 'claude'; Reasoning = 'high'; TestCommand = 'tests'; Subagents = 'enabled'; SubagentsPreferred = 'luna'; SubagentsMaxParallel = 3; Version = '0.7.0' }
    New-Item -ItemType Directory -Path $script:guiSettings.Repo | Out-Null
    function Get-MaestroSettings { return $script:guiSettings }
    function Get-MaestroRunSummaries { return @([pscustomobject]@{ Id = 'abc12345'; Repo = 'sample'; Role = 'implement'; Driver = 'codex'; Status = 'done'; Started = 'today'; Directory = (Join-Path $temp 'run'); Task = 'sample task' }) }
    $window = New-MaestroGuiWindow
    $state = Connect-MaestroGui $window $entry
    Check 'WPF carga todos los controles y defaults core' ($state.Controls.TaskText -and $state.Controls.DriverChoice.SelectedItem -eq 'codex' -and $state.Controls.ConfigReviewer.SelectedItem -eq 'claude' -and $state.Controls.ReasoningChoice.SelectedItem -eq 'high' -and $state.Controls.RepoText.Text -eq $script:guiSettings.Repo)
    Check 'historial lista runs core y estado vacio util' ($state.Controls.RunsGrid.Items.Count -eq 1 -and $state.Controls.RunsHelp.Text -match 'Selecciona')
    $state.Controls.TaskText.Text = 'Conservar esta tarea'
    $state.Controls.RoleChoice.SelectedItem = 'implement'
    Check 'implement muestra tests y Claude deshabilita reasoning' ($state.Controls.TestPanel.Visibility -eq 'Visible')
    $state.Controls.DriverChoice.SelectedItem = 'claude'
    Check 'reasoning no se ofrece como funcional en Claude' (-not $state.Controls.ReasoningChoice.IsEnabled)
    # La GUI no valida por su cuenta: entrega los valores al editor del core (probado en core.ps1).
    $script:savedConfig = $null
    $realSave = (Get-Command Set-MaestroConfigValues).ScriptBlock
    function Set-MaestroConfigValues([string]$Path, [hashtable]$Values) { $script:savedConfig = $Values; throw 'subagents.max_parallel debe ser 1 o mas.' }
    $state.Controls.ConfigParallel.Text = '0'
    $state.Controls.SaveConfig.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Button]::ClickEvent)))
    Check 'GUI delega validacion de config al editor del core y muestra su error' ($script:savedConfig['subagents.max_parallel'] -eq '0' -and $state.Controls.StatusText.Text -match 'max_parallel')
    Set-Item Function:\Set-MaestroConfigValues $realSave
    $state.Controls.ConfigParallel.Text = '4'
    $state.Controls.ConfigPreferred.Text = 'luna'
    $configValues = Get-MaestroGuiConfigValues $state
    Check 'config GUI entrega un unico cambio al editor compartido' ($configValues['subagents.max_parallel'] -eq '4' -and $configValues['subagents.enabled'] -eq 'true' -and $configValues['reasoning.default'] -eq 'high')

    $commandDefinition = (Get-Command Start-MaestroGuiCommand).Definition
    $script:guiDispatched = New-Object Collections.Generic.List[object]
    function Start-MaestroGuiCommand([hashtable]$State, [string[]]$Arguments) { $script:guiDispatched.Add($Arguments) }
    foreach ($name in @('ExecuteTask', 'PreviewTask', 'ShowLimits', 'RunDoctor', 'ProbeSandbox', 'CheckUpdates', 'ShowConfig')) { $state.Controls[$name].RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Button]::ClickEvent))) }
    $state.Controls.RunsGrid.SelectedIndex = 0
    Check 'seleccion run muestra tarea y fecha del core' ($state.Controls.RunsHelp.Text -match 'sample task' -and $state.Controls.RunsHelp.Text -match 'today')
    $state.Controls.RunsGrid.SelectedItem.Task = ('x' * 500)
    $state.Controls.RunsGrid.SelectedIndex = -1
    $state.Controls.RunsGrid.SelectedIndex = 0
    Check 'tarea larga no desplaza historial y tooltip conserva texto' ($state.Controls.RunsHelp.Text.Length -lt 320 -and $state.Controls.RunsHelp.ToolTip.Length -eq 500)
    Update-MaestroGuiRuns $state
    Check 'actualizar historial conserva seleccion y detalle de tarea' ($state.Controls.RunsGrid.SelectedItem.Id -eq 'abc12345' -and $state.Controls.RunsHelp.Text -match 'sample task')
    foreach ($name in @('ViewResponse', 'ViewReview', 'ViewDiff', 'ReviewRun', 'OpenRun')) { $state.Controls[$name].RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Button]::ClickEvent))) }
    Check 'botones GUI ejecutan comandos reales core sin duplicar acciones' (($script:guiDispatched | ForEach-Object { $_[0] }) -join '|' -eq 'run|run|limits|doctor|doctor|update|config|view|view|diff|review|open')
    Check 'ver revision difiere de crear revision' ($script:guiDispatched[8] -contains '--review' -and $script:guiDispatched[10][0] -eq 'review')
    Check 'runs se direccionan por carpeta inequívoca' ($script:guiDispatched[9][-1] -eq (Join-Path $temp 'run'))
    Set-Item Function:\Start-MaestroGuiCommand ([scriptblock]::Create($commandDefinition))

    # Salida grande por ambos streams prueba el drenado simultaneo y el estado ocupado.
    Write-Utf8 $entry '[Console]::Out.WriteLine(("out " * 20000)); [Console]::Error.WriteLine(("err " * 20000)); exit 3'
    Start-MaestroGuiCommand $state @('doctor')
    $running = $state.Process.Id
    Start-MaestroGuiCommand $state @('limits')
    Check 'ocupado impide comandos simultaneos y deshabilita acciones' ($state.Busy -and $state.Process.Id -eq $running -and -not $state.Controls.ExecuteTask.IsEnabled -and -not $state.Controls.SaveConfig.IsEnabled -and $state.Controls.BusyProgress.Visibility -eq 'Visible')
    Check 'Detener visible solo con comando en curso' ($state.Controls.CancelCommand.Visibility -eq 'Visible' -and $state.Controls.CancelCommand.IsEnabled)
    Wait-GuiIdle $state 20
    Check 'fallo recupera GUI captura ambos streams y mantiene tarea' (-not $state.Busy -and $state.Controls.ExecuteTask.IsEnabled -and $state.Controls.StatusText.Text -match 'código 3' -and $state.Controls.OutputText.Text -match 'out ' -and $state.Controls.OutputText.Text -match 'err ' -and $state.Controls.TaskText.Text -eq 'Conservar esta tarea' -and $state.Controls.CancelCommand.Visibility -eq 'Collapsed')

    # Salida en vivo y Detener: el core sigue corriendo mientras la ventana ya muestra la primera linea.
    Write-Utf8 $entry '[Console]::Out.WriteLine("primera linea"); [Console]::Out.Flush(); Start-Sleep -Seconds 30; exit 0'
    Start-MaestroGuiCommand $state @('run')
    $live = [Diagnostics.Stopwatch]::StartNew()
    while ($state.Controls.OutputText.Text -notmatch 'primera linea' -and $live.Elapsed.TotalSeconds -lt 15) { Start-Sleep -Milliseconds 50; Complete-MaestroGuiCommand $state }
    Check 'GUI muestra salida en vivo sin esperar al final' ($state.Busy -and $state.Controls.OutputText.Text -match 'primera linea' -and $state.Controls.StatusText.Text -match '0:\d\d')
    $childId = $state.Process.Id
    Stop-MaestroGuiCommand $state
    Wait-GuiIdle $state 15
    Check 'Detener mata el arbol y nunca reporta exito' (-not $state.Busy -and $state.LastExitCode -ne 0 -and $state.Controls.StatusText.Text -match 'detenido' -and -not (Get-Process -Id $childId -ErrorAction SilentlyContinue)) $state.Controls.StatusText.Text

    function Save-MaestroClipboard { return @{ Attached = $false; Message = 'Clipboard vacío; tarea conservada.' } }
    Add-MaestroGuiClipboard $state
    Check 'clipboard vacio no borra tarea ni adjuntos' ($state.Controls.TaskText.Text -eq 'Conservar esta tarea' -and $state.Controls.AttachmentsList.Items.Count -eq 0 -and $state.Controls.StatusText.Text -match 'conservada')
    function Save-MaestroClipboard { return @{ Attached = $true; Path = (Join-Path $temp 'clipboard-01.png'); Message = 'Captura adjunta' } }
    Add-MaestroGuiClipboard $state
    Check 'paste captura inmediata se incluye en tarea posterior' ($state.Controls.AttachmentsList.Items.Count -eq 1 -and (New-MaestroTaskArguments (Get-MaestroGuiTaskValues $state) @($state.Controls.AttachmentsList.Items)) -contains (Join-Path $temp 'clipboard-01.png'))

    # End-to-end: proceso real del entrypoint, run artefacts y worktree; driver sustituido.
    $repo = Join-Path $temp 'target repo'
    $runtime = Join-Path $temp 'core runtime'
    New-Item -ItemType Directory -Path $repo | Out-Null
    Write-Utf8 (Join-Path $repo 'README.md') '# Fixture GUI'
    & git -C $repo init -q -b develop
    & git -C $repo add -- README.md
    & git -C $repo -c user.name='Maestro fixture' -c user.email=fixture@invalid -c core.hooksPath=NUL -c commit.gpgsign=false commit -q -m fixture
    if ($LASTEXITCODE) { throw 'No pude preparar el repo fixture GUI.' }
    $head = (& git -C $repo rev-parse HEAD | Out-String).Trim()
    $env:MAESTRO_RUNTIME_PATH = $runtime; $env:MAESTRO_STUB_CODE = '0'
    $env:LOCALAPPDATA = Join-Path $temp 'app data'
    $env:MAESTRO_STUB_STDOUT = Join-Path $temp 'agent-out.txt'; $env:MAESTRO_STUB_STDERR = Join-Path $temp 'agent-err.txt'
    $env:MAESTRO_STUB_VERSION_STDOUT = Join-Path $temp 'agent-version.txt'; $env:MAESTRO_STUB_PROBE = 'ready'
    $env:MAESTRO_UI_LOG = Join-Path $temp 'gui-open.log'
    Remove-Item Env:\MAESTRO_STUB_ACTION -ErrorAction SilentlyContinue
    Write-Utf8 $env:MAESTRO_STUB_STDOUT '# Respuesta de la tarea'
    Write-Utf8 $env:MAESTRO_STUB_STDERR ''
    Write-Utf8 $env:MAESTRO_STUB_VERSION_STDOUT 'codex-cli 0.999.0'
    $file = Join-Path $temp 'evidence.md'; Write-Utf8 $file '# Evidence file'
    $image = Join-Path $temp 'evidence.png'
    $png = New-Object Drawing.Bitmap 2, 2
    try { $png.Save($image, [Drawing.Imaging.ImageFormat]::Png) } finally { $png.Dispose() }
    $state.EntryPoint = Join-Path $Root 'scripts\maestro.ps1'; $state.WorkingDirectory = $repo
    $script:guiSettings.RuntimePath = $runtime
    $task = @{ repo = $repo; task = 'Small inspection with evidence'; driver = 'codex'; role = 'lead'; reasoning = 'xhigh'; tests = ''; allowDirty = $false }
    Wait-GuiCore $state @(New-MaestroTaskArguments $task @($file, $image))
    $runs = @(Get-ChildItem -LiteralPath $runtime -Directory | Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'run.yaml') })
    $runDir = $runs[0].FullName
    $metadata = Read-Utf8 (Join-Path $runDir 'run.yaml')
    Check 'GUI ejecuta run real con reasoning y attachments por core' ($state.LastExitCode -eq 0 -and $runs.Count -eq 1 -and $metadata -match "status: 'completed'" -and $metadata -match 'xhigh' -and $metadata -match 'attachments_count: 2' -and (Read-Utf8 (Join-Path $runDir 'response.md')) -match 'Respuesta de la tarea') $state.Controls.OutputText.Text
    Wait-GuiCore $state @('view', '--', $runDir)
    Check 'GUI view real consulta response del run' ($state.LastExitCode -eq 0 -and (Read-Utf8 $env:MAESTRO_UI_LOG) -match 'response.md') $state.Controls.OutputText.Text
    Wait-GuiCore $state @('view', '--', $file)
    Check 'GUI documentos llama visor real sin abrir app en tests' ($state.LastExitCode -eq 0 -and (Read-Utf8 $env:MAESTRO_UI_LOG) -match "document`t" -and $state.Controls.OutputText.Text -match 'Abriendo evidence.md') $state.Controls.OutputText.Text
    $action = Join-Path $temp 'agent-action.ps1'
    Write-Utf8 $action 'param([string]$Worktree); [IO.File]::WriteAllText((Join-Path $Worktree "implemented.txt"), "isolated change")'
    $env:MAESTRO_STUB_ACTION = $action
    $task.role = 'implement'; $task.task = 'Add one isolated file'
    Wait-GuiCore $state @(New-MaestroTaskArguments $task @($image))
    $implementation = @(Get-ChildItem -LiteralPath $runtime -Directory | Where-Object { $yaml = Join-Path $_.FullName 'run.yaml'; (Test-Path -LiteralPath $yaml) -and (Read-Utf8 $yaml) -match "role: 'implement'" })[0].FullName
    $implementMeta = Read-Utf8 (Join-Path $implementation 'run.yaml')
    Check 'GUI implement real usa worktree y conserva repo original' ($state.LastExitCode -eq 0 -and $implementMeta -match "status: 'completed'" -and $implementMeta -match "invariants: 'ok'" -and (Read-Utf8 (Join-Path $implementation 'changes.patch')) -match 'implemented.txt' -and (& git -C $repo rev-parse HEAD) -eq $head -and -not (Test-Path -LiteralPath (Join-Path $repo 'implemented.txt'))) $state.Controls.OutputText.Text
    Wait-GuiCore $state @('diff', '--', $implementation)
    Check 'GUI diff real muestra patch del core' ($state.LastExitCode -eq 0 -and $state.Controls.OutputText.Text -match 'implemented.txt') $state.Controls.OutputText.Text
    Remove-Item Env:\MAESTRO_STUB_ACTION
    Wait-GuiCore $state @('review', '--driver', 'codex', '--', $implementation)
    $reviewMeta = Read-Utf8 (Join-Path $implementation 'review.yaml')
    Check 'GUI review real reutiliza run y attachments' ($state.LastExitCode -eq 0 -and $reviewMeta -match "status: 'completed'" -and $reviewMeta -match 'attachments_count: 1' -and (Read-Utf8 (Join-Path $implementation 'review-request.md')) -match 'attachment-01.png' -and (& git -C $repo rev-parse HEAD) -eq $head) $state.Controls.OutputText.Text

    # Render fuera de pantalla prueba XAML/layout; no sustituye la prueba con teclado físico.
    $window.Content.Measure((New-Object Windows.Size 1032, 744))
    $window.Content.Arrange((New-Object Windows.Rect 0, 0, 1032, 744))
    $window.Content.UpdateLayout()
    $bitmap = New-Object Windows.Media.Imaging.RenderTargetBitmap 1032, 744, 96, 96, ([Windows.Media.PixelFormats]::Pbgra32)
    $bitmap.Render($window.Content)
    $encoder = New-Object Windows.Media.Imaging.PngBitmapEncoder
    $encoder.Frames.Add([Windows.Media.Imaging.BitmapFrame]::Create($bitmap))
    $stream = [IO.File]::Create((Join-Path $temp 'gui-render.png'))
    try { $encoder.Save($stream) } finally { $stream.Dispose() }
    Check 'layout WPF renderiza sin errores a tamano normal' ((Get-Item -LiteralPath (Join-Path $temp 'gui-render.png')).Length -gt 1000)
}
catch { $script:failed++; Write-Output "FAIL exception $_ $($_.ScriptStackTrace)" }
finally {
    if ($window) { $window.Close() }
    if ($repo -and (Test-Path -LiteralPath (Join-Path $repo '.git'))) {
        foreach ($line in @(& git -C $repo worktree list --porcelain)) {
            if ($line -match '^worktree (.+)$') {
                $worktree = [IO.Path]::GetFullPath($Matches[1])
                if ((Test-PathInside $temp $worktree) -and $worktree -ne [IO.Path]::GetFullPath($repo)) { & git -C $repo worktree remove --force -- $worktree 2>$null | Out-Null }
            }
        }
    }
    foreach ($name in $beforeEnv.Keys) { [Environment]::SetEnvironmentVariable($name, $beforeEnv[$name]) }
    Remove-TestDirectory $temp
}
Complete-Tests
