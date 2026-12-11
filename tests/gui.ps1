# GUI WPF real, core simulado: no llama modelos ni toca el clipboard humano.
. (Join-Path $PSScriptRoot 'TestSupport.ps1')
. (Join-Path $Root 'scripts\Maestro.Gui.ps1')
Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName System.Drawing
$temp = New-TestDirectory
$window = $null
$beforeEnv = @{}
foreach ($name in @('MAESTRO_RUNTIME_PATH', 'MAESTRO_STUB_CODE', 'MAESTRO_STUB_STDOUT', 'MAESTRO_STUB_STDERR', 'MAESTRO_STUB_VERSION_STDOUT', 'MAESTRO_STUB_PROBE', 'MAESTRO_STUB_ACTION', 'MAESTRO_UI_LOG', 'LOCALAPPDATA')) { $beforeEnv[$name] = [Environment]::GetEnvironmentVariable($name) }
# Desde el inicio: ni el tema ni las preferencias del usuario real entran en la prueba.
$env:LOCALAPPDATA = Join-Path $temp 'app data'
# Simula los ticks del DispatcherTimer sin bucle de mensajes.
function Wait-GuiIdle([hashtable]$State, [int]$Seconds = 60) {
    $limit = [Diagnostics.Stopwatch]::StartNew()
    while ($State.Busy) {
        if ($limit.Elapsed.TotalSeconds -gt $Seconds) { $State.Process.Kill(); throw 'El comando del core no termina.' }
        Start-Sleep -Milliseconds 50
        Complete-MaestroGuiCommand $State
    }
}
# Arbol logico: las secciones no seleccionadas no estan en el arbol visual.
function Test-GuiInside($Ancestor, $Node) {
    while ($Node) { if ($Node -eq $Ancestor) { return $true }; $Node = [Windows.LogicalTreeHelper]::GetParent($Node) }
    return $false
}
# Primer descendiente visual que cumple la condición (filas generadas por plantilla, sin nombre propio).
function Find-GuiVisual($Node, [scriptblock]$Match) {
    if (& $Match $Node) { return $Node }
    for ($i = 0; $i -lt [Windows.Media.VisualTreeHelper]::GetChildrenCount($Node); $i++) {
        $found = Find-GuiVisual ([Windows.Media.VisualTreeHelper]::GetChild($Node, $i)) $Match
        if ($found) { return $found }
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
    $missing = @($state.Controls.Keys | Where-Object { $null -eq $state.Controls[$_] })
    Check 'cada control conectado existe en la XAML' (-not $missing.Count) ($missing -join ', ')
    Check 'Inicio sin consola permanente: la actividad empieza oculta' ($state.Controls.Pages.SelectedIndex -le 0 -and $state.Controls.Pages.Items[0] -eq $state.Controls.HomeTab -and $state.Controls.ActivityPanel.Visibility -eq 'Collapsed' -and $state.Controls.ActivitySplitter.Visibility -eq 'Collapsed')
    $rail = @($state.Controls.Pages.Items | Where-Object { $_.Visibility -eq 'Visible' } | ForEach-Object { [Windows.Automation.AutomationProperties]::GetName($_) })
    Check 'navegacion superior: Inicio, Academia, Visor, Herramientas, Resultados y Ajustes; la tarea nativa queda tras Herramientas' (($rail -join '|') -eq 'Inicio|Academia|Visor|Herramientas|Resultados|Ajustes' -and $state.Controls.NativeTab.Visibility -eq 'Collapsed' -and [Windows.Controls.DockPanel]::GetDock($state.Controls.SettingsTab) -eq 'Right') ($rail -join '|')
    Check 'la pagina seleccionada se expone a lectores de pantalla' ($state.Controls.Pages.Template.FindName('PART_SelectedContentHost', $state.Controls.Pages) -or ($state.Controls.Pages.ApplyTemplate() -and $state.Controls.Pages.Template.FindName('PART_SelectedContentHost', $state.Controls.Pages)))
    Check 'Orca vive en Herramientas, no en el Inicio' ((Test-GuiInside $state.Controls.ToolsTab $state.Controls.OpenOrca) -and -not (Test-GuiInside $state.Controls.HomeTab $state.Controls.OpenOrca) -and (Test-GuiInside $state.Controls.ToolsTab $state.Controls.ShowLimits))
    $recent = @($state.Controls.RecentList.ItemsSource)
    Check 'Inicio resume Recientes con el ultimo run en filas discretas' ($recent.Count -eq 1 -and $recent[0].Title -eq 'sample task' -and $recent[0].When -eq 'today' -and $recent[0].Detail -match 'abc12345' -and $state.Controls.RecentEmpty.Visibility -eq 'Collapsed' -and $state.Controls.RecentList.IsEnabled)
    $homeTiles = @($state.Controls.HomeTiles.Children | ForEach-Object { $_.Name })
    Check 'Inicio: Ver mis tareas es la accion principal; documento y Herramientas secundarias' (($homeTiles -join '|') -eq 'GoAcademia|OpenDocument|GoTools' -and $state.Controls.GoAcademia.Style -eq $window.FindResource('HeroPrimary') -and $state.Controls.OpenDocument.Style -eq $window.FindResource('HeroGhost')) ($homeTiles -join '|')
    function Get-MaestroRunSummaries { @(1..5 | ForEach-Object { [pscustomobject]@{ Id = "run$_"; Repo = 'r'; Role = 'lead'; Driver = 'codex'; Status = 'done'; Started = "dia $_"; Directory = "C:\runs\$_"; Task = "`n  tarea $_`nsegunda linea" } }) }
    Update-MaestroGuiRuns $state
    $recent = @($state.Controls.RecentList.ItemsSource)
    Check 'Recientes muestra como maximo tres, con la primera linea de cada tarea' ($recent.Count -eq 3 -and ($recent.Title -join '|') -eq 'tarea 1|tarea 2|tarea 3' -and $state.Controls.RunsGrid.Items.Count -eq 5) ($recent.Title -join '|')
    function Get-MaestroRunSummaries { @() }
    Update-MaestroGuiRuns $state
    Check 'Recientes vacio lo dice en una linea' (@($state.Controls.RecentList.ItemsSource).Count -eq 0 -and $state.Controls.RecentEmpty.Visibility -eq 'Visible')
    function Get-MaestroRunSummaries { return @([pscustomobject]@{ Id = 'abc12345'; Repo = 'sample'; Role = 'implement'; Driver = 'codex'; Status = 'done'; Started = 'today'; Directory = (Join-Path $temp 'run'); Task = 'sample task' }) }
    Update-MaestroGuiRuns $state
    Check 'Ver archivo vive tambien en Herramientas' (Test-GuiInside $state.Controls.ToolsTab $state.Controls.ToolsOpenDocument)
    Check 'saludo segun la hora' ((Get-MaestroGuiGreeting ([datetime]'2026-01-01 09:00')) -eq 'Buenos días' -and (Get-MaestroGuiGreeting ([datetime]'2026-01-01 15:00')) -eq 'Buenas tardes' -and (Get-MaestroGuiGreeting ([datetime]'2026-01-01 23:00')) -eq 'Buenas noches' -and (Get-MaestroGuiGreeting ([datetime]'2026-01-01 03:00')) -eq 'Buenas noches')
    $click = { param($control) $control.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Button]::ClickEvent))) }
    & $click $state.Controls.GoTools
    $toTools = $state.Controls.Pages.SelectedItem -eq $state.Controls.ToolsTab
    & $click $state.Controls.GoNative
    $toNative = $state.Controls.Pages.SelectedItem -eq $state.Controls.NativeTab
    & $click $state.Controls.BackToTools
    $back = $state.Controls.Pages.SelectedItem -eq $state.Controls.ToolsTab
    & $click $state.Controls.GoAcademia
    $toAcademia = $state.Controls.Pages.SelectedItem -eq $state.Controls.AcademiaTab
    & $click $state.Controls.GoRuns
    Check 'navegacion: Inicio a Herramientas, tarea nativa y vuelta, Academia y Resultados' ($toTools -and $toNative -and $back -and $toAcademia -and $state.Controls.Pages.SelectedItem -eq $state.Controls.RunsTab)
    Check 'Inicio monta la vista real de Academia sin consultar Moodle' ($state.AcademiaMounted -and $state.Controls.AcademiaHost.Child -is [Windows.UIElement] -and -not (Test-GuiInside $state.Controls.AcademiaHost.Child $state.Controls.OpenAcademia) -and $state.Controls.AcademiaStatus.Visibility -eq 'Collapsed')
    $state.Controls.Pages.SelectedItem = $state.Controls.HomeTab
    $pathButton = $state.Controls.ShowPathPanel
    $pathLabel = $pathButton.Content.Children[1]
    Check 'pegar una ruta conserva Alt+P y el nombre accesible sin puntos suspensivos' (
        $pathLabel.Text -ceq '_Pegar una ruta o un id de run' -and $pathLabel.AccessKey -ceq 'P' -and
        [Windows.Automation.AutomationProperties]::GetName($pathButton) -ceq 'Pegar una ruta o un id de run')
    & $click $pathButton
    Check 'pegar una ruta se despliega a peticion' ($state.Controls.PathPanel.Visibility -eq 'Visible' -and $state.Controls.ShowPathPanel.Visibility -eq 'Collapsed')
    # Sin bucle de mensajes los focos diferidos nunca corren: se procesa la cola para que un BeginInvoke mal formado falle aquí y no en la ventana real.
    $pump = try { $null = $window.Dispatcher.Invoke([Windows.Threading.DispatcherPriority]::Background, [Action]{}); 'ok' } catch { $_.Exception.InnerException.Message }
    Check 'navegar y pegar ruta enfocan sin error del despachador' ($pump -eq 'ok') $pump
    $probe = New-Object Windows.Controls.Border
    Check 'sin animaciones de Windows las secciones aparecen sin transicion' (-not (Start-MaestroGuiPageEnter $probe $false) -and -not $probe.HasAnimatedProperties -and $probe.Opacity -eq 1)
    Check 'transicion de seccion corta y de una sola vez' ((Start-MaestroGuiPageEnter $probe $true) -and $probe.HasAnimatedProperties -and $probe.RenderTransform.Y -le 6)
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
    function Set-MaestroConfigValues([string]$Path, [hashtable]$Values) { $script:savedConfig = $Values; $script:savedPath = $Path; throw 'subagents.max_parallel debe ser 1 o mas.' }
    $state.Controls.ConfigParallel.Text = '0'
    $state.Controls.SaveConfig.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Button]::ClickEvent)))
    Check 'GUI delega validacion de config al editor del core y muestra su error' ($script:savedConfig['subagents.max_parallel'] -eq '0' -and $state.Controls.StatusText.Text -match 'max_parallel')
    Check 'GUI guarda preferencias fuera del repositorio' ($script:savedPath -eq (Join-Path $env:LOCALAPPDATA 'Maestro\config.yaml') -and $state.Controls.ConfigPathText.Text -match 'fuera del repositorio') $script:savedPath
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
    $script:guiDispatched.Clear()
    $state.OrcaReady = $true; $state.Controls.OpenOrca.IsEnabled = $true
    & $click $state.Controls.OpenOrca
    Check 'Abrir en Orca desde Herramientas ejecuta orchestrate con el repositorio' (($script:guiDispatched[0] -join '|') -eq ('orchestrate|--repo|' + $script:guiSettings.Repo)) ($script:guiDispatched[0] -join '|')
    $state.Controls.Pages.SelectedItem = $state.Controls.HomeTab
    $window.Content.Measure((New-Object Windows.Size 1100, 760)); $window.Content.Arrange((New-Object Windows.Rect 0, 0, 1100, 760)); $window.Content.UpdateLayout()
    $recentRow = Find-GuiVisual $state.Controls.RecentList { param($n) $n -is [Windows.Controls.Button] }
    & $click $recentRow
    Check 'una fila de Recientes abre su resultado como antes' (($script:guiDispatched[1] -join '|') -eq ('view|--|' + (Join-Path $temp 'run'))) ($script:guiDispatched[1] -join '|')
    $hero = $window.FindName('Hero')
    Check 'Recientes es secundario: cada fila mucho mas baja que el panel de bienvenida' ($recentRow.ActualHeight -gt 0 -and $recentRow.ActualHeight * 4 -lt $hero.ActualHeight -and [Windows.Automation.AutomationProperties]::GetName($recentRow) -eq 'sample task') "fila=$($recentRow.ActualHeight) panel=$($hero.ActualHeight)"

    # Visor integrado: ruta absoluta a New-MaestroDocumentView; sin módulo o con fallo lo dice y no lanza nada.
    $script:guiDispatched.Clear()
    $viewDoc = Join-Path $temp 'notas del curso.md'; Write-Utf8 $viewDoc '# Notas'
    $nativeShown = Show-MaestroGuiDocument $state $viewDoc
    Check 'la ventana integra el visor nativo para Markdown sin lanzar un navegador' ($nativeShown -and $state.Controls.Pages.SelectedItem -eq $state.Controls.ViewerTab -and $state.Controls.DocumentHost.Child.GetType().Name -eq 'MaestroDocumentSurface' -and $script:guiDispatched.Count -eq 0)
    Remove-Item -LiteralPath Function:\New-MaestroDocumentView
    Push-Location $temp
    try { $shownWithout = Show-MaestroGuiDocument $state '.\notas del curso.md' } finally { Pop-Location }
    Check 'sin modulo de visor: avisa en su ruta y no abre el navegador' (-not $shownWithout -and $state.Controls.Pages.SelectedItem -eq $state.Controls.ViewerTab -and $state.Controls.DocumentHost.Child -eq $state.Controls.ViewerPlaceholder -and $state.Controls.ViewerMessage.Text -match 'no está disponible' -and $state.Controls.ViewerTitle.Text -eq 'notas del curso.md' -and $script:guiDispatched.Count -eq 0) $state.Controls.ViewerMessage.Text
    function New-MaestroDocumentView([string]$Path) { throw 'formato no soportado' }
    Check 'visor que falla deja el aviso con el motivo, sin abrir nada fuera' (-not (Show-MaestroGuiDocument $state $viewDoc) -and $state.Controls.ViewerMessage.Text -match 'formato no soportado' -and $script:guiDispatched.Count -eq 0)
    function New-MaestroDocumentView([string]$Path) { $script:viewerPath = $Path; $view = New-Object Windows.Controls.TextBlock; $view.Text = 'documento montado'; return $view }
    $state.Controls.Pages.SelectedItem = $state.Controls.ToolsTab
    Push-Location $temp
    try { $shownWith = Show-MaestroGuiDocument $state 'notas del curso.md' } finally { Pop-Location }
    Check 'visor integrado recibe la ruta absoluta y se aloja en la ventana' ($shownWith -and $script:viewerPath -eq $viewDoc -and [IO.Path]::IsPathRooted($script:viewerPath) -and $state.Controls.DocumentHost.Child.Text -eq 'documento montado' -and $script:guiDispatched.Count -eq 0) $script:viewerPath
    & $click $state.Controls.ViewerExternal
    Check 'abrir fuera de Maestro solo al pulsarlo, con la misma ruta' (($script:guiDispatched[0] -join '|') -eq ('view|--|' + $viewDoc)) ($script:guiDispatched[0] -join '|')
    & $click $state.Controls.ViewerBack
    Check 'volver regresa a la seccion de origen' ($state.Controls.Pages.SelectedItem -eq $state.Controls.ToolsTab)
    $state.Controls.ViewPathText.Text = $viewDoc
    & $click $state.Controls.ViewPath
    $byPath = $state.Controls.Pages.SelectedItem -eq $state.Controls.ViewerTab
    $state.Controls.ViewPathText.Text = 'abc12345'
    & $click $state.Controls.ViewPath
    Check 'pegar ruta: archivo se lee dentro; id de run sigue con maestro view' ($byPath -and ($script:guiDispatched[1] -join '|') -eq 'view|--|abc12345') ($script:guiDispatched[1] -join '|')
    Remove-Item Function:\New-MaestroDocumentView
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
    Check 'un comando con salida abre Actividad y se oculta con un clic' ($state.Controls.ActivityPanel.Visibility -eq 'Visible' -and $state.Controls.ActivityRow.Height.Value -gt 0)
    & $click $state.Controls.HideActivity
    Check 'ocultar Actividad devuelve el espacio al contenido' ($state.Controls.ActivityPanel.Visibility -eq 'Collapsed' -and $state.Controls.ActivityRow.Height.IsAuto)
    Write-Utf8 $entry 'exit 0'
    Wait-GuiCore $state @('view', '--', 'documento.md')
    Check 'abrir un documento con exito no muestra consola' ($state.LastExitCode -eq 0 -and $state.Controls.ActivityPanel.Visibility -eq 'Collapsed' -and $state.Controls.StatusText.Text -match 'Completado')
    Write-Utf8 $entry '[Console]::Out.WriteLine("no existe"); exit 2'
    Wait-GuiCore $state @('view', '--', 'falta.md')
    Check 'abrir un documento que falla muestra Actividad con el motivo' ($state.LastExitCode -eq 2 -and $state.Controls.ActivityPanel.Visibility -eq 'Visible' -and $state.Controls.OutputText.Text -match 'no existe')
    & $click $state.Controls.ToggleActivity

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
    $state.Controls.OpenAcademia.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Button]::ClickEvent)))
    Wait-GuiIdle $state
    Check 'Academia abre la demo real en Actividad sin crear un run' ($state.LastExitCode -eq 0 -and $state.Controls.ActivityPanel.Visibility -eq 'Visible' -and $state.Controls.OutputText.Text -match 'Academia \| DEMO local' -and $state.Controls.OutputText.Text -match 'No implementado: materiales' -and $state.Controls.OutputText.Text -notmatch 'Materiales ficticios|Asistencia simulada' -and -not (Test-Path -LiteralPath $runtime)) $state.Controls.OutputText.Text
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
    # Dos pasadas: la primera dispara SizeChanged, que pliega o despliega la barra lateral.
    $layout = { param([int]$w, [int]$h) foreach ($pass in 1..2) { $window.Content.Measure((New-Object Windows.Size $w, $h)); $window.Content.Arrange((New-Object Windows.Rect 0, 0, $w, $h)); $window.Content.UpdateLayout() } }
    $state.Controls.Pages.SelectedItem = $state.Controls.HomeTab
    Set-MaestroGuiActivity $state $false
    & $layout 480 360
    $settingsTab = $state.Controls.SettingsTab
    $railBottom = $settingsTab.TranslatePoint((New-Object Windows.Point 0, $settingsTab.ActualHeight), $state.Controls.Pages).Y
    $settingsRight = $settingsTab.TranslatePoint((New-Object Windows.Point $settingsTab.ActualWidth, 0), $state.Controls.RootScroll).X
    Check 'a 480x360 las seis secciones caben en la barra superior' ($settingsRight -le $state.Controls.RootScroll.ViewportWidth) "ajustes=$settingsRight"
    Check 'a 480x360 la barra se pliega a iconos y todo cabe sin desplazar la ventana' ($window.Resources['NavWidth'].Value -lt 80 -and $window.FindName('Wordmark').Visibility -eq 'Collapsed' -and $state.Controls.HeroArc.Visibility -eq 'Collapsed' -and $state.Controls.RootScroll.ScrollableWidth -eq 0 -and $state.Controls.RootScroll.ScrollableHeight -eq 0 -and $railBottom -le $state.Controls.Pages.ActualHeight -and $state.Controls.GoAcademia.ActualWidth -gt 100) "rail=$railBottom pages=$($state.Controls.Pages.ActualHeight)"
    $cta = $state.Controls.GoAcademia
    $ctaBottom = $cta.TranslatePoint((New-Object Windows.Point 0, $cta.ActualHeight), $state.Controls.Pages).Y
    Check 'a 480x360 Ver mis tareas queda a la vista sin desplazar' ($ctaBottom -le $state.Controls.Pages.ActualHeight) "boton=$ctaBottom pagina=$($state.Controls.Pages.ActualHeight)"
    Set-MaestroGuiActivity $state $true; & $layout 480 360
    Check 'a 480x360 Actividad abierta deja la mayor parte a la seccion' ($state.Controls.Pages.ActualHeight -ge $state.Controls.ActivityPanel.ActualHeight) "pages=$($state.Controls.Pages.ActualHeight) actividad=$($state.Controls.ActivityPanel.ActualHeight)"
    Set-MaestroGuiActivity $state $false
    Check 'plegada, cada seccion conserva su nombre como informacion' ($window.Resources['NavToolTips'] -eq $true -and $settingsTab.ToolTip -eq 'Ajustes')
    $toolsLabel = $state.Controls.ToolsTab.Header.Children[1]
    Check 'plegada, Alt+H sigue funcionando: la etiqueta se estrecha, no se oculta' ($toolsLabel -is [Windows.Controls.AccessText] -and $toolsLabel.Visibility -eq 'Visible' -and $toolsLabel.ActualWidth -eq 0)
    & $layout 1100 760
    Check 'a tamano normal vuelven los nombres, la marca y el arco' ($window.Resources['NavWidth'].Value -gt 180 -and $window.FindName('IntroCursor').ActualWidth -gt 0 -and $state.Controls.HeroArc.Visibility -eq 'Visible' -and $window.Resources['NavToolTips'] -eq $false)
    $hero = $window.FindName('Hero'); $arc = $window.FindName('HeroArcLine'); $lead = $window.FindName('HomeLead')
    $arcLeft = $arc.TransformToAncestor($hero).TransformBounds($arc.RenderedGeometry.Bounds).Left
    $textRight = $lead.TranslatePoint((New-Object Windows.Point $lead.ActualWidth, 0), $hero).X
    Check 'el arco enmarca la bienvenida sin pasar bajo el texto' ($arcLeft -gt $textRight) "arco=$arcLeft texto=$textRight"

    # Montaje de Academia: contrato New-MaestroAcademiaView -> UIElement. Un fallo queda a la vista, nunca como datos falsos.
    function New-MaestroAcademiaView { throw 'sin agenda' }
    $fallbackWindow = New-MaestroGuiWindow
    try {
        $fallbackState = Connect-MaestroGui $fallbackWindow $entry
        $fallbackState.Controls.Pages.SelectedItem = $fallbackState.Controls.AcademiaTab
        Check 'vista de Academia que falla deja el marcador y explica el motivo' ((Test-GuiInside $fallbackState.Controls.AcademiaHost.Child $fallbackState.Controls.OpenAcademia) -and $fallbackState.Controls.AcademiaStatus.Visibility -eq 'Visible' -and $fallbackState.Controls.AcademiaStatus.Text -match 'sin agenda')
    } finally { $fallbackWindow.Close() }
    function New-MaestroAcademiaView { $view = New-Object Windows.Controls.TextBlock; $view.Text = 'agenda montada'; return $view }
    $state.AcademiaMounted = $false
    $state.Controls.Pages.SelectedItem = $state.Controls.HomeTab
    $state.Controls.Pages.SelectedItem = $state.Controls.AcademiaTab
    Check 'Academia monta la vista real en su ruta' ($state.AcademiaMounted -and $state.Controls.AcademiaHost.Child.Text -eq 'agenda montada')
    $state.Controls.Pages.SelectedItem = $state.Controls.HomeTab
    & $layout 480 360
    $rowRight = $state.Controls.GoRuns.TranslatePoint((New-Object Windows.Point $state.Controls.GoRuns.ActualWidth, 0), $state.Controls.RootScroll).X
    $recentRow = Find-GuiVisual $state.Controls.RecentList { param($n) $n -is [Windows.Controls.Button] }
    Check 'a 480x360 Recientes sigue compacto, legible y con Ver todo a la vista' ($recentRow.ActualHeight -lt 64 -and $rowRight -le $state.Controls.RootScroll.ViewportWidth -and $recentRow.ActualWidth -gt 200) "fila=$($recentRow.ActualHeight) borde=$rowRight"
    & $layout 1100 760

    # Teclado real de WPF en una ventana fuera de pantalla que nunca se activa: no toca el escritorio ni el foco de la persona.
    # Tab/Enter/Esc pasan por InputManager; Alt+letra por una composición de sistema (TextComposition.MakeSystem, interno de WPF:
    # ponytail: si una versión de .NET lo quita, esta parte falla de forma visible y se sustituye por UI Automation).
    function Select-MaestroGuiDocument([hashtable]$State) { $null = Show-MaestroGuiDocument $State $viewDoc }
    $window.ShowActivated = $false; $window.ShowInTaskbar = $false; $window.WindowStartupLocation = 'Manual'; $window.Left = -32000; $window.Top = -32000
    $window.Width = 1100; $window.Height = 760
    $window.Show()
    $pumpUi = { $null = $window.Dispatcher.Invoke([Windows.Threading.DispatcherPriority]::Background, [Action]{}) }
    $press = { param([Windows.Input.Key]$Key)
        $source = [Windows.PresentationSource]::FromVisual($window)
        # Como una tecla real: InputManager promueve PreviewKeyDown a KeyDown si nadie la marca como manejada.
        $keyArgs = New-Object Windows.Input.KeyEventArgs ([Windows.Input.Keyboard]::PrimaryDevice), $source, 0, $Key
        $keyArgs.RoutedEvent = [Windows.Input.Keyboard]::PreviewKeyDownEvent
        [void][Windows.Input.InputManager]::Current.ProcessInput($keyArgs)
        & $pumpUi
    }
    $altKey = { param([string]$Letter)
        $composition = New-Object Windows.Input.TextComposition ([Windows.Input.InputManager]::Current), ([Windows.Input.Keyboard]::FocusedElement), $Letter
        [void][Windows.Input.TextComposition].GetMethod('MakeSystem', [Reflection.BindingFlags]'Instance,NonPublic').Invoke($composition, $null)
        [void][Windows.Input.TextCompositionManager]::StartComposition($composition)
        & $pumpUi
    }
    $state.Controls.PathPanel.Visibility = 'Collapsed'; $state.Controls.ShowPathPanel.Visibility = 'Visible'
    $state.Controls.Pages.SelectedItem = $state.Controls.HomeTab; & $pumpUi
    [void][Windows.Input.Keyboard]::Focus($state.Controls.GoAcademia)
    $focusName = { $f = [Windows.Input.Keyboard]::FocusedElement; if ($f.Name) { $f.Name } elseif ($f.Tag) { 'Reciente' } else { $f.GetType().Name } }
    $tabOrder = @(& $focusName)
    foreach ($i in 1..5) { & $press ([Windows.Input.Key]::Tab); $tabOrder += & $focusName }
    Check 'teclado: Tab recorre la accion principal, las secundarias, Recientes y pegar ruta en orden visual' (($tabOrder -join '>') -eq 'GoAcademia>OpenDocument>GoTools>GoRuns>Reciente>ShowPathPanel') ($tabOrder -join '>')
    [void][Windows.Input.Keyboard]::Focus($state.Controls.GoTools); & $press ([Windows.Input.Key]::Enter)
    Check 'teclado: Enter en Herramientas abre la seccion' ($state.Controls.Pages.SelectedItem -eq $state.Controls.ToolsTab)
    & $altKey 'e'
    $viewerByKeys = $state.Controls.Pages.SelectedItem -eq $state.Controls.ViewerTab -and $state.Controls.ViewerTitle.Text -eq 'notas del curso.md'
    & $press ([Windows.Input.Key]::Escape)
    Check 'teclado: Alt+E en Herramientas abre Ver archivo y Esc vuelve' ($viewerByKeys -and $state.Controls.Pages.SelectedItem -eq $state.Controls.ToolsTab -and -not $state.Controls.ActivityPanel.IsVisible)
    $window.Width = 480; $window.Height = 360; & $pumpUi; $window.UpdateLayout(); & $pumpUi
    $keys = @()
    foreach ($letter in 'm', 'r', 'h', 's', 'a', 'i') { & $altKey $letter; $keys += [Windows.Automation.AutomationProperties]::GetName($state.Controls.Pages.SelectedItem) }
    Check 'teclado a 480x360 con barra plegada: Alt+M, Alt+R, Alt+H, Alt+S, Alt+A y Alt+I navegan' ($window.Resources['NavWidth'].Value -lt 80 -and ($keys -join '|') -eq 'Academia|Resultados|Herramientas|Visor|Ajustes|Inicio') ($keys -join '|')
    [void][Windows.Input.Keyboard]::Focus($state.Controls.GoRuns); & $press ([Windows.Input.Key]::Tab)
    Check 'teclado a 480x360: Ver todo lleva a la primera fila de Recientes' ((& $focusName) -eq 'Reciente') (& $focusName)
    $window.Hide()
    $state.Controls.Pages.SelectedItem = $state.Controls.HomeTab
    & $layout 1100 760

    # Marca: el XAML ya es el estado final; la apertura solo corre con animaciones de Windows activas.
    $cursor = $window.FindName('IntroCursor'); $trail = $window.FindName('IntroTrail'); $lantern = $window.FindName('IntroLantern')
    Check 'icono de ventana y marca cargan' ($window.Icon -is [Windows.Media.ImageSource] -and $cursor -and $lantern)
    Check 'sin animacion se ve el estado final: cursor y farol encendidos, trazo oculto' (-not (Start-MaestroGuiIntro $window $false) -and $cursor.Opacity -eq 1 -and $lantern.Opacity -eq 1 -and $trail.Opacity -eq 0)
    $intro = $window.FindResource('Maestro.Intro')
    $last = @($intro.Children | ForEach-Object { $_.KeyFrames } | ForEach-Object { $_.KeyTime.TimeSpan.TotalSeconds } | Measure-Object -Maximum).Maximum
    Check 'apertura corta, una vez y vuelve al estado base' ($intro.RepeatBehavior.Count -eq 1 -and $intro.FillBehavior -eq 'Stop' -and $last -le 1.5 -and -not @($intro.Children | Where-Object { $_.RepeatBehavior -ne [Windows.Media.Animation.RepeatBehavior]::new(1) }).Count) "ultimo cuadro: $last s"
    $header = $trail.Parent.Parent.Parent
    $before = $header.RenderSize
    $intro.Begin($window, $true); $intro.Pause($window); $intro.SeekAlignedToLastTick($window, [TimeSpan]::FromMilliseconds(500), 'BeginTime'); $window.Content.UpdateLayout()
    Check 'apertura no mueve el layout' ($header.RenderSize -eq $before -and $trail.Opacity -eq 1 -and $cursor.Opacity -eq 0) "$before -> $($header.RenderSize)"
    $intro.Stop($window)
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
