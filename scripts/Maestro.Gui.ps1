# WPF es un adaptador: todos los comandos y validaciones siguen en el core.

# Vistas con dueño propio, opcionales. Contratos: New-MaestroAcademiaView (sin argumentos obligatorios) y
# New-MaestroDocumentView -Path <ruta absoluta>; ambas devuelven un UIElement. Se cargan aquí, en el ámbito del script,
# para que sus funciones sigan vivas en los eventos. Si faltan o fallan, cada ruta lo dice en su marcador.
$script:MaestroGuiModuleErrors = @{}
foreach ($module in @('Maestro.Academia.Gui.ps1', 'Maestro.View.Gui.ps1')) {
    $modulePath = Join-Path $PSScriptRoot $module
    if (Test-Path -LiteralPath $modulePath) {
        try { . $modulePath } catch { $script:MaestroGuiModuleErrors[$module] = $_.Exception.Message }
    }
}
$script:MaestroAcademiaGuiError = $script:MaestroGuiModuleErrors['Maestro.Academia.Gui.ps1']

function New-MaestroGuiProcessInfo([string]$EntryPoint, [string[]]$Arguments, [string]$WorkingDirectory) {
    return New-MaestroCommandProcessInfo $EntryPoint $Arguments $WorkingDirectory
}

function New-MaestroGuiWindow([string]$XamlPath = (Join-Path $PSScriptRoot 'Maestro.Gui.xaml')) {
    if ([Threading.Thread]::CurrentThread.ApartmentState -ne 'STA') { throw 'La GUI necesita Windows PowerShell en STA. Usa powershell.exe -STA -File scripts\maestro.ps1 gui.' }
    Add-Type -AssemblyName PresentationFramework
    $reader = [Xml.XmlReader]::Create($XamlPath)
    try { $window = [Windows.Markup.XamlReader]::Load($reader) }
    finally { $reader.Dispose() }
    $null = Set-MaestroGuiTheme $window (Get-MaestroGuiTheme)
    $window.Add_SourceInitialized({ param($sender) Set-MaestroGuiTitleBar $sender ($sender.Resources['Maestro.Effective'] -eq 'dark') })
    return $window
}

# Preferencia por usuario, fuera del repositorio y de config\maestro.yaml.
function Get-MaestroGuiPreferencesPath {
    if (-not $env:LOCALAPPDATA) { return $null }
    return Join-Path $env:LOCALAPPDATA 'Maestro\gui.json'
}

function Get-MaestroGuiTheme {
    $path = Get-MaestroGuiPreferencesPath
    try {
        if ($path -and (Test-Path -LiteralPath $path -PathType Leaf)) {
            $theme = [string](ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($path))).theme
            if ($theme -in @('system', 'light', 'dark')) { return $theme }
        }
    }
    catch { }
    return 'system'
}

function Save-MaestroGuiTheme([string]$Theme) {
    if ($Theme -notin @('system', 'light', 'dark')) { throw "Tema desconocido: $Theme" }
    $path = Get-MaestroGuiPreferencesPath
    if (-not $path) { throw 'LOCALAPPDATA no está definido: el tema se aplica solo a esta sesión.' }
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $path) | Out-Null
    [IO.File]::WriteAllText($path, (ConvertTo-Json -InputObject @{ theme = $Theme } -Compress), (New-Object Text.UTF8Encoding $false))
}

function Test-MaestroGuiSystemDark {
    try { return (Get-ItemPropertyValue 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize' 'AppsUseLightTheme' -ErrorAction Stop) -eq 0 }
    catch { return $false }
}

# Devuelve el tema efectivo: light, dark o contrast. El alto contraste de Windows siempre tiene prioridad.
function Set-MaestroGuiTheme($Window, [string]$Theme) {
    $resources = $Window.Resources
    # Las Mark* son iguales en claro y oscuro (la luciérnaga vive de noche); solo el alto contraste las cambia.
    # Hero*, Arc* y Cta* (panel de mando) tampoco cambian entre claro y oscuro: el grafito es la identidad.
    $keys = @('PageBrush', 'SurfaceBrush', 'HoverBrush', 'SoftBrush', 'TextBrush', 'MutedBrush', 'LineBrush', 'AccentBrush', 'AccentTextBrush', 'LinkBrush', 'MarkTileBrush', 'MarkInkBrush', 'MarkWingBrush', 'MarkLightBrush', 'MarkGlowBrush',
        'HeroBrush', 'HeroTextBrush', 'HeroMutedBrush', 'HeroLineBrush', 'ArcBrush', 'ArcDimBrush', 'ArcGlowBrush', 'CtaBrush', 'CtaTextBrush')
    if (-not $resources.Contains('Maestro.LightPalette')) {
        $light = @{}
        foreach ($key in $keys) { $light[$key] = [Windows.Media.Brush]$resources[$key] }
        $resources['Maestro.LightPalette'] = $light
    }
    $effective = if ([Windows.SystemParameters]::HighContrast) { 'contrast' }
        elseif ($Theme -eq 'dark' -or ($Theme -eq 'system' -and (Test-MaestroGuiSystemDark))) { 'dark' }
        else { 'light' }
    if ($resources['Maestro.Effective'] -eq $effective) { return $effective }
    if ($effective -eq 'contrast') {
        foreach ($key in @('PageBrush', 'SurfaceBrush', 'HoverBrush', 'SoftBrush')) { $resources[$key] = [Windows.SystemColors]::WindowBrush }
        foreach ($key in @('TextBrush', 'MutedBrush', 'LineBrush', 'LinkBrush')) { $resources[$key] = [Windows.SystemColors]::WindowTextBrush }
        $resources['AccentBrush'] = [Windows.SystemColors]::HighlightBrush
        $resources['AccentTextBrush'] = [Windows.SystemColors]::HighlightTextBrush
        $resources['MarkTileBrush'] = [Windows.SystemColors]::WindowBrush
        foreach ($key in @('MarkInkBrush', 'MarkWingBrush')) { $resources[$key] = [Windows.SystemColors]::WindowTextBrush }
        $resources['MarkLightBrush'] = [Windows.SystemColors]::HighlightBrush
        $resources['MarkGlowBrush'] = [Windows.Media.Brushes]::Transparent
        $resources['HeroBrush'] = [Windows.SystemColors]::WindowBrush
        foreach ($key in @('HeroTextBrush', 'HeroMutedBrush', 'HeroLineBrush', 'ArcBrush', 'ArcDimBrush')) { $resources[$key] = [Windows.SystemColors]::WindowTextBrush }
        $resources['ArcGlowBrush'] = [Windows.Media.Brushes]::Transparent
        $resources['CtaBrush'] = [Windows.SystemColors]::HighlightBrush
        $resources['CtaTextBrush'] = [Windows.SystemColors]::HighlightTextBrush
    }
    elseif ($effective -eq 'dark') {
        # Grafito casi negro. Contrastes: texto 15:1, secundario 7.4:1, enlaces 11:1 y botón principal 10:1.
        $dark = @{ PageBrush = '#0B0E0D'; SurfaceBrush = '#131816'; HoverBrush = '#1C2420'; SoftBrush = '#11271C'; TextBrush = '#E6EEE9'; MutedBrush = '#9CAAA2'; LineBrush = '#27312C'; AccentBrush = '#3DD68C'; AccentTextBrush = '#04140B'; LinkBrush = '#6EE7A8'; HeroLineBrush = '#27352D' }
        foreach ($key in $keys) {
            if (-not $dark.Contains($key)) { $resources[$key] = [Windows.Media.Brush]$resources['Maestro.LightPalette'][$key]; continue }
            $brush = New-Object Windows.Media.SolidColorBrush ([Windows.Media.ColorConverter]::ConvertFromString($dark[$key]))
            $brush.Freeze()
            $resources[$key] = [Windows.Media.Brush]$brush
        }
    }
    else { foreach ($key in $keys) { $resources[$key] = [Windows.Media.Brush]$resources['Maestro.LightPalette'][$key] } }
    $resources['Maestro.Effective'] = $effective
    Set-MaestroGuiTitleBar $Window ($effective -eq 'dark')
    return $effective
}

# Barra de título oscura de Windows 10 20H1+/11. Si la API falla, solo queda la barra clara.
function Set-MaestroGuiTitleBar($Window, [bool]$Dark) {
    $handle = (New-Object Windows.Interop.WindowInteropHelper $Window).Handle
    if ($handle -eq [IntPtr]::Zero -or (-not $Dark -and -not ('Maestro.Dwm' -as [type]))) { return }
    try {
        if (-not ('Maestro.Dwm' -as [type])) { Add-Type -Namespace Maestro -Name Dwm -MemberDefinition '[DllImport("dwmapi.dll")] public static extern int DwmSetWindowAttribute(IntPtr hwnd, int attribute, ref int value, int size);' }
        $value = [int]$Dark
        [void][Maestro.Dwm]::DwmSetWindowAttribute($handle, 20, [ref]$value, 4)
    }
    catch { }
}

function Update-MaestroGuiThemeHelp([hashtable]$State, [string]$Effective) {
    $State.Controls.ThemeHelp.Text = if ($Effective -eq 'contrast') { 'Alto contraste de Windows activo: tiene prioridad sobre el tema elegido.' }
        elseif ($State.Theme -eq 'system') { 'Sigue a Windows. Ahora: ' + $(if ($Effective -eq 'dark') { 'oscuro.' } else { 'claro.' }) }
        else { '' }
}

function Set-MaestroGuiBusy([hashtable]$State, [bool]$Busy) {
    $State.Busy = $Busy
    foreach ($control in $State.CommandControls) { $control.IsEnabled = -not $Busy }
    $State.Controls.InstallUpdate.IsEnabled = -not $Busy -and $State.UpdateChecked
    $State.Controls.OpenOrca.IsEnabled = -not $Busy -and $State.OrcaReady
    $State.Controls.RecentList.IsEnabled = -not $Busy
    $State.Controls.BusyProgress.Visibility = if ($Busy) { 'Visible' } else { 'Collapsed' }
    $State.Controls.CancelCommand.Visibility = $State.Controls.BusyProgress.Visibility
}

function Update-MaestroGuiRuns([hashtable]$State) {
    $selected = $State.Controls.RunsGrid.SelectedItem
    $settings = Get-MaestroSettings (ConvertFrom-MaestroArguments @('run')) $State.ConfigPath $State.UserConfigPath
    $rows = @(Get-MaestroRunSummaries $settings.RuntimePath)
    $State.Runs = $rows
    $State.Controls.RunsGrid.ItemsSource = $rows
    Set-MaestroGuiRunsFilter $State
    $State.Controls.RunsHelp.Text = if ($rows.Count) { 'Selecciona un run. Doble clic o Enter abre su resultado. Crear revisión usa el reviewer configurado y puede consumir cuota.' } else { 'Todavía no hay runs. Sus resultados aparecerán aquí.' }
    # Inicio muestra los tres últimos en filas discretas; la lista completa es Resultados.
    $State.Controls.RecentList.ItemsSource = @($rows | Select-Object -First 3 | ForEach-Object {
        $title = @(([string]$_.Task) -split "`r?`n" | Where-Object { $_.Trim() })[0]
        [pscustomobject]@{ Title = $(if ($title) { $title.Trim() } else { "Run $($_.Id)" }); When = [string]$_.Started; Directory = $_.Directory; Detail = "$($_.Id) · $($_.Repo) · $($_.Role) · $($_.Status)" }
    })
    $State.Controls.RecentEmpty.Visibility = if ($rows.Count) { 'Collapsed' } else { 'Visible' }
    if ($selected) { $State.Controls.RunsGrid.SelectedItem = @($rows | Where-Object { $_.Directory -eq $selected.Directory } | Select-Object -First 1)[0] }
}

function Set-MaestroGuiRunsFilter([hashtable]$State) {
    $view = [Windows.Data.CollectionViewSource]::GetDefaultView($State.Controls.RunsGrid.ItemsSource)
    if (-not $view) { return }
    $text = $State.Controls.RunsFilter.Text.Trim()
    $view.Filter = if ($text) { [Predicate[object]]({ param($r) "$($r.Id) $($r.Repo) $($r.Role) $($r.Driver) $($r.Status) $($r.Task)".IndexOf($text, [StringComparison]::OrdinalIgnoreCase) -ge 0 }.GetNewClosure()) } else { $null }
}

function Start-MaestroGuiView([hashtable]$State, [string]$Target) {
    $Target = ([string]$Target).Trim().Trim('"')
    if (-not $Target) { throw 'Indica un archivo, un id de run o la carpeta de un run.' }
    $arguments = @('view')
    if ($State.Controls.OpenDefault.IsChecked) { $arguments += '--open-default' }
    Start-MaestroGuiCommand $State ($arguments + @('--', $Target))
}

# El parser real decide: cuando la CLI registre 'orchestrate' (Codex A), el botón se activa sin tocar la GUI.
function Test-MaestroGuiOrchestrate {
    try { $null = ConvertFrom-MaestroArguments @('orchestrate'); return $true } catch { return $false }
}

function Start-MaestroGuiCommand([hashtable]$State, [string[]]$Arguments) {
    if ($State.Busy) { return }
    $process = New-Object Diagnostics.Process
    $process.StartInfo = New-MaestroGuiProcessInfo $State.EntryPoint $Arguments $State.WorkingDirectory
    try {
        [void]$process.Start()
        $State.Process = $process
        # Lecturas por linea sondeadas desde el timer: la salida aparece en vivo y ningun stream llena su buffer.
        $State.Streams = @(
            @{ Reader = $process.StandardOutput; Task = $process.StandardOutput.ReadLineAsync(); Done = $false },
            @{ Reader = $process.StandardError; Task = $process.StandardError.ReadLineAsync(); Done = $false }
        )
        $State.Output = New-Object Text.StringBuilder
        $State.Arguments = $Arguments
        $State.LastExitCode = $null
        $State.Cancelled = $false
        $State.Watch = [Diagnostics.Stopwatch]::StartNew()
        $State.Controls.OutputText.Text = ''
        $State.Controls.StatusText.Text = 'Ejecutando: maestro ' + $Arguments[0] + '…'
        if ($Arguments[0] -notin $script:MaestroGuiQuietCommands) { Set-MaestroGuiActivity $State $true }
        Set-MaestroGuiBusy $State $true
        $State.Timer.Start()
    }
    catch { $process.Dispose(); throw }
}

function Receive-MaestroGuiOutput([hashtable]$State) {
    $changed = $false
    foreach ($stream in $State.Streams) {
        while (-not $stream.Done -and $stream.Task.IsCompleted) {
            $line = $stream.Task.GetAwaiter().GetResult()
            if ($null -eq $line) { $stream.Done = $true; break }
            [void]$State.Output.AppendLine($line)
            $changed = $true
            $stream.Task = $stream.Reader.ReadLineAsync()
        }
    }
    if ($changed) {
        $State.Controls.OutputText.Text = $State.Output.ToString().Trim()
        $State.Controls.OutputText.ScrollToEnd()
    }
}

function Stop-MaestroGuiCommand([hashtable]$State) {
    if (-not $State.Busy -or $State.Process.HasExited) { return }
    $State.Cancelled = $true
    Stop-MaestroProcessTree $State.Process.Id
    $State.Controls.StatusText.Text = 'Deteniendo el comando…'
}

function Complete-MaestroGuiCommand([hashtable]$State) {
    if (-not $State.Busy) { return }
    Receive-MaestroGuiOutput $State
    if (-not $State.Process.HasExited -or @($State.Streams | Where-Object { -not $_.Done }).Count) {
        if (-not $State.Cancelled) { $State.Controls.StatusText.Text = 'Ejecutando: maestro ' + $State.Arguments[0] + '… ' + $State.Watch.Elapsed.ToString('m\:ss') }
        return
    }
    $State.Timer.Stop()
    try {
        $code = $State.Process.ExitCode
        $State.LastExitCode = $code
        if (-not $State.Output.ToString().Trim()) { $State.Controls.OutputText.Text = 'El comando terminó sin salida.' }
        $State.Controls.StatusText.Text = if ($State.Cancelled) { 'Comando detenido. El repositorio original no se toca; un run interrumpido puede quedar con estado running.' }
            elseif ($code -eq 0) { 'Completado: maestro ' + $State.Arguments[0] + ' en ' + $State.Watch.Elapsed.ToString('m\:ss') }
            else { "El comando terminó con código $code. Consulta Actividad; tu tarea y adjuntos se conservan." }
        if ($code -ne 0 -and -not $State.Cancelled) { Set-MaestroGuiActivity $State $true }
        if ($State.Arguments[0] -eq 'update' -and $State.Arguments -contains '--check') { $State.UpdateChecked = $code -eq 0 }
        if ($State.Arguments[0] -in @('run', 'review')) { Update-MaestroGuiRuns $State }
    }
    finally { $State.Process.Dispose(); $State.Process = $null; Set-MaestroGuiBusy $State $false }
}

function Show-MaestroGuiError([hashtable]$State, [string]$Message) {
    $State.Controls.StatusText.Text = $Message
    $State.Controls.OutputText.Text = $Message
    Set-MaestroGuiActivity $State $true
}

# Abrir documentos, carpetas u Orca ya se ve en su propia ventana: la actividad solo aparece si fallan.
$script:MaestroGuiQuietCommands = @('view', 'open', 'orchestrate')

function Set-MaestroGuiActivity([hashtable]$State, [bool]$Show) {
    $c = $State.Controls
    $c.ActivityPanel.Visibility = if ($Show) { 'Visible' } else { 'Collapsed' }
    $c.ActivitySplitter.Visibility = $c.ActivityPanel.Visibility
    # Hasta 170 px, nunca más del 35 % del alto: en ventanas pequeñas la sección sigue siendo lo principal.
    $height = [Math]::Min(170, [Math]::Max(90, $c.RootScroll.ActualHeight * 0.35))
    $c.ActivityRow.Height = if ($Show) { New-Object Windows.GridLength $height } else { [Windows.GridLength]::Auto }
}

# Visor ampliado: el documento toma todo el alto (sin navegación, encabezado ni Actividad). No recrea el documento ni
# borra la salida de Actividad; restaurar devuelve la navegación y deja Actividad plegada (Ctrl+J la vuelve a mostrar).
function Set-MaestroGuiViewerExpanded([hashtable]$State, [bool]$Expanded) {
    $c = $State.Controls
    $State.ViewerExpanded = $Expanded
    $State.Window.Resources['NavBarVisibility'] = [Windows.Visibility]$(if ($Expanded) { 'Collapsed' } else { 'Visible' })
    Update-MaestroGuiViewerHeading $State
    if ($Expanded) { Set-MaestroGuiActivity $State $false }
    $c.ViewerExpandText.Text = if ($Expanded) { 'Restaurar' } else { 'Ampliar' }
    $c.ViewerExpandIcon.Text = [string][char]$(if ($Expanded) { 0xE73F } else { 0xE740 })
    [Windows.Automation.AutomationProperties]::SetName($c.ViewerExpand, $(if ($Expanded) { 'Restaurar tamaño del documento' } else { 'Ampliar documento' }))
}

# Ventana baja o visor ampliado: el encabezado grande se retira y el nombre del documento pasa a la barra del visor.
function Update-MaestroGuiViewerHeading([hashtable]$State) {
    $inline = $State.ViewerExpanded -or $State.ShortWindow
    $State.Controls.ViewerHeading.Visibility = if ($inline) { 'Collapsed' } else { 'Visible' }
    $State.Controls.ViewerInlineTitle.Visibility = if ($inline) { 'Visible' } else { 'Collapsed' }
}

# Ventana estrecha: navegación de iconos (nombres en la información sobre herramientas) y el arco del Inicio se retira.
function Set-MaestroGuiLayout([hashtable]$State, [double]$Width, [double]$Height = [double]::PositiveInfinity) {
    $compact = $Width -lt 900
    $resources = $State.Window.Resources
    if ($resources['Maestro.Compact'] -ne $compact) {
        $resources['Maestro.Compact'] = $compact
        # ::new y no New-Object: el diccionario guardaría el PSObject envoltorio y el layout fallaría al convertirlo.
        $resources['NavWidth'] = [Windows.GridLength]::new($(if ($compact) { 62 } else { 204 }))
        $resources['NavLabelVisibility'] = [Windows.Visibility]$(if ($compact) { 'Collapsed' } else { 'Visible' })
        $resources['NavLabelMaxWidth'] = [double]$(if ($compact) { 0 } else { [double]::PositiveInfinity })
        $resources['NavToolTips'] = $compact
    }
    # El arco nunca pasa bajo el saludo: con menos de 760 px no hay hueco a la derecha.
    $State.Controls.HeroArc.Visibility = if ($Width -lt 760) { 'Collapsed' } else { 'Visible' }
    # Ventana mínima: el panel se compacta para que Ver mis tareas quede a la vista sin desplazar.
    $small = $Width -lt 680
    $State.Controls.HeroBody.Margin = if ($small) { [Windows.Thickness]::new(20, 16, 20, 8) } else { [Windows.Thickness]::new(34, 30, 34, 24) }
    $State.Controls.HomeGreeting.FontSize = if ($small) { 24 } else { 34 }
    $State.Window.Resources['ViewerLabelVisibility'] = [Windows.Visibility]$(if ($Width -lt 640) { 'Collapsed' } else { 'Visible' })
    $State.ShortWindow = $Height -lt 560
    Update-MaestroGuiViewerHeading $State
    # Actividad abierta en una ventana grande no conserva su alto al encogerla: nunca más del 35 % (mínimo 90 px).
    $row = $State.Controls.ActivityRow
    if ($State.Controls.ActivityPanel.Visibility -eq 'Visible' -and ![double]::IsInfinity($Height) -and !$row.Height.IsAuto) {
        $max = [Math]::Max(90, $Height * 0.35)
        if ($row.Height.Value -gt $max) { $row.Height = [Windows.GridLength]::new($max) }
    }
    $State.Controls.HomeLead.Margin = if ($small) { [Windows.Thickness]::new(0, 4, 0, 12) } else { [Windows.Thickness]::new(0, 8, 0, 24) }
}

function Select-MaestroGuiPage([hashtable]$State, $Tab, $Focus = $null) {
    $State.Controls.Pages.SelectedItem = $Tab
    # Prioridad primero: con (Action, 'Input') PowerShell elige BeginInvoke(Delegate, params object[]) y la acción recibe un argumento de más.
    if ($Focus) { [void]$State.Window.Dispatcher.BeginInvoke([Windows.Threading.DispatcherPriority]::Input, [Action]({ [void]$Focus.Focus() }.GetNewClosure())) }
}

# Cambio de sección: el contenido entra con un fundido corto y 6 px de desplazamiento, una vez. Sin animaciones de Windows, aparece sin más.
function Start-MaestroGuiPageEnter($Element, [bool]$Animate = ([Windows.SystemParameters]::ClientAreaAnimation -and -not [Windows.SystemParameters]::HighContrast)) {
    if (-not $Animate -or $Element -isnot [Windows.UIElement]) { return $false }
    $shift = New-Object Windows.Media.TranslateTransform 0, 6
    $Element.RenderTransform = $shift
    $duration = New-Object Windows.Duration ([TimeSpan]::FromMilliseconds(180))
    $ease = New-Object Windows.Media.Animation.CubicEase
    $ease.EasingMode = 'EaseOut'
    $fade = New-Object Windows.Media.Animation.DoubleAnimation 0, 1, $duration
    $move = New-Object Windows.Media.Animation.DoubleAnimation 6, 0, $duration
    $fade.EasingFunction = $ease; $move.EasingFunction = $ease
    $Element.BeginAnimation([Windows.UIElement]::OpacityProperty, $fade)
    $shift.BeginAnimation([Windows.Media.TranslateTransform]::YProperty, $move)
    return $true
}

# Monta la vista real de Academia la primera vez que se abre su ruta. Sin ella, queda el marcador (nunca una conexión simulada).
function Mount-MaestroGuiAcademia([hashtable]$State) {
    if ($State.AcademiaMounted -or -not (Get-Command New-MaestroAcademiaView -ErrorAction SilentlyContinue)) { return $false }
    $State.AcademiaMounted = $true
    try {
        $view = New-MaestroAcademiaView
        if ($view -isnot [Windows.UIElement]) { throw 'New-MaestroAcademiaView no devolvió un elemento de interfaz.' }
        $State.Controls.AcademiaHost.Child = $view
        return $true
    }
    catch {
        $State.Controls.AcademiaStatus.Text = 'No se pudo cargar la vista de Academia: ' + $_.Exception.Message
        $State.Controls.AcademiaStatus.Visibility = 'Visible'
        return $false
    }
}

# Visor integrado: entrega la ruta absoluta al módulo de documentos y aloja lo que devuelva.
# Nunca abre el navegador ni otra app por su cuenta: "Abrir fuera de Maestro" es un botón explícito.
function Show-MaestroGuiDocument([hashtable]$State, [string]$Path) {
    $c = $State.Controls
    $full = (Resolve-Path -LiteralPath $Path -ErrorAction Stop).ProviderPath
    if (-not (Test-Path -LiteralPath $full -PathType Leaf)) { throw "No es un archivo: $full" }
    if ($c.Pages.SelectedItem -ne $c.ViewerTab) { $State.ViewerReturn = $c.Pages.SelectedItem }
    $State.ViewerFile = $full
    $c.ViewerTitle.Text = [IO.Path]::GetFileName($full)
    $c.ViewerPath.Text = $full
    $previous = $c.DocumentHost.Child
    $shown = $false
    $loadError = $script:MaestroGuiModuleErrors['Maestro.View.Gui.ps1']
    if (Get-Command New-MaestroDocumentView -ErrorAction SilentlyContinue) {
        try {
            $view = New-MaestroDocumentView -Path $full
            if ($view -isnot [Windows.UIElement]) { throw 'New-MaestroDocumentView no devolvió un elemento de interfaz.' }
            $c.DocumentHost.Child = $view
            $shown = $true
        }
        catch { $c.ViewerMessage.Text = 'No se pudo mostrar este archivo dentro de Maestro: ' + $_.Exception.Message }
    }
    elseif ($loadError) { $c.ViewerMessage.Text = 'No se pudo cargar el visor integrado: ' + $loadError }
    else { $c.ViewerMessage.Text = 'El visor integrado todavía no está disponible en esta versión de Maestro.' }
    if (-not $shown) { $c.DocumentHost.Child = $c.ViewerPlaceholder }
    # El documento manda: Actividad se pliega (su salida se conserva; Ctrl+J o el botón Actividad la muestran).
    else { Set-MaestroGuiActivity $State $false }
    if ($previous -ne $c.DocumentHost.Child -and $previous -is [IDisposable]) { $previous.Dispose() }
    $c.StatusText.Text = if ($shown) { 'Viendo ' + $c.ViewerTitle.Text } else { 'Visor integrado no disponible para ' + $c.ViewerTitle.Text + '.' }
    # HTML y TeX traen sus propios controles en el visor (abrir original, compilar): el botón genérico llamaría a la CLI heredada.
    $c.ViewerExternal.Visibility = if ([IO.Path]::GetExtension($full) -in @('.html', '.htm', '.tex')) { 'Collapsed' } else { 'Visible' }
    $fallback = if ($c.ViewerExternal.Visibility -eq 'Visible') { $c.ViewerExternal } else { $c.ViewerChoose }
    Select-MaestroGuiPage $State $c.ViewerTab $(if ($shown) { $c.DocumentHost.Child } else { $fallback })
    return $shown
}

# Un archivo existente se lee dentro; un id o una carpeta de run siguen yendo a maestro view, como siempre.
function Open-MaestroGuiTarget([hashtable]$State, [string]$Target) {
    $Target = ([string]$Target).Trim().Trim('"')
    if ($Target -and (Test-Path -LiteralPath $Target -PathType Leaf)) { $null = Show-MaestroGuiDocument $State $Target; return }
    Start-MaestroGuiView $State $Target
}

function Select-MaestroGuiDocument([hashtable]$State) {
    $dialog = New-Object Microsoft.Win32.OpenFileDialog
    $dialog.Title = 'Ver archivo'; $dialog.Filter = 'Documentos|*.md;*.markdown;*.pdf;*.tex;*.html;*.htm|Todos los archivos|*.*'
    if ($dialog.ShowDialog($State.Window)) { $null = Show-MaestroGuiDocument $State $dialog.FileName }
}

function Get-MaestroGuiGreeting([datetime]$Now = (Get-Date)) {
    if ($Now.Hour -ge 5 -and $Now.Hour -lt 12) { return 'Buenos días' }
    if ($Now.Hour -ge 12 -and $Now.Hour -lt 20) { return 'Buenas tardes' }
    return 'Buenas noches'
}

function Add-MaestroGuiClipboard([hashtable]$State) {
    if ($State.Busy) { return }
    $settings = Get-MaestroSettings (ConvertFrom-MaestroArguments @('run')) $State.ConfigPath $State.UserConfigPath
    $repo = $State.Controls.RepoText.Text
    if ([string]::IsNullOrWhiteSpace($repo)) { throw 'Elige el repositorio antes de pegar una captura.' }
    Assert-MaestroRuntimeOutside $settings.RuntimePath $repo
    if (-not $State.DraftId) { $State.DraftId = [guid]::NewGuid().ToString('N') }
    $draft = Join-Path (Join-Path $settings.RuntimePath 'drafts') $State.DraftId
    $saved = Save-MaestroClipboard (Join-Path $draft 'attachments')
    if ($saved.Attached) { [void]$State.Controls.AttachmentsList.Items.Add($saved.Path) }
    $State.Controls.StatusText.Text = $saved.Message
}

function Get-MaestroGuiTaskValues([hashtable]$State) {
    $c = $State.Controls
    return @{ repo = $c.RepoText.Text; task = $c.TaskText.Text; driver = [string]$c.DriverChoice.SelectedItem; role = [string]$c.RoleChoice.SelectedItem; reasoning = [string]$c.ReasoningChoice.SelectedItem; tests = $c.TestsText.Text; allowDirty = [bool]$c.AllowDirty.IsChecked }
}

function Get-MaestroGuiConfigValues([hashtable]$State) {
    $c = $State.Controls
    # Set-MaestroConfigValues valida y rechaza antes de reemplazar el archivo.
    return @{
        'driver.default' = [string]$c.ConfigDriver.SelectedItem
        'review.driver' = [string]$c.ConfigReviewer.SelectedItem
        'reasoning.default' = [string]$c.ConfigReasoning.SelectedItem
        'subagents.enabled' = $(if ($c.ConfigSubagents.IsChecked) { 'true' } else { 'false' })
        'subagents.preferred' = $c.ConfigPreferred.Text
        'subagents.max_parallel' = $c.ConfigParallel.Text
    }
}

# Manejador WPF sin GetNewClosure: ese cierre vive en un modulo dinamico que solo ve el ambito global, y con
# "maestro gui" desde el perfil (& maestro.ps1) no encontraba las funciones de este archivo. Copia, como
# GetNewClosure, las variables del llamador que el cuerpo usa; el cuerpo corre en el ambito vivo del evento
# (ShowDialog dentro de Invoke-MaestroGui, o la prueba), donde las funciones se resuelven al dispararse.
function New-MaestroGuiHandler([scriptblock]$Body) {
    $captured = New-Object 'Collections.Generic.List[Management.Automation.PSVariable]'
    $used = $Body.Ast.FindAll({ $args[0] -is [Management.Automation.Language.VariableExpressionAst] }, $true) | ForEach-Object { $_.VariablePath.UserPath } | Sort-Object -Unique
    foreach ($name in $used) {
        $variable = Get-Variable -Name $name -Scope 1 -ErrorAction Ignore
        if ($variable -and $variable.Options -eq 'None' -and $name -notmatch '^(_|args|input|this|PSItem|null|true|false)$') { $captured.Add((New-Object Management.Automation.PSVariable $name, $variable.Value)) }
    }
    return { $Body.InvokeWithContext($null, $captured, $args) }.GetNewClosure()
}

function Connect-MaestroGui($Window, [string]$EntryPoint, $InitialSettings = $null) {
    $configPath = Join-Path (Split-Path -Parent (Split-Path -Parent $EntryPoint)) 'config\maestro.yaml'
    $userConfigPath = Get-MaestroUserConfigPath
    $settings = if ($InitialSettings) { $InitialSettings } else { Get-MaestroSettings (ConvertFrom-MaestroArguments @('run')) $configPath $userConfigPath }
    $controls = @{}
    foreach ($name in @('Pages', 'VersionText', 'RepoText', 'BrowseRepo', 'DriverChoice', 'RoleChoice', 'ReasoningChoice', 'RoleHelp', 'TaskText', 'TestPanel', 'TestsText', 'AttachFiles', 'PasteImage', 'RemoveAttachment', 'AttachmentsList', 'AllowDirty', 'ExecuteTask', 'PreviewTask', 'RunsGrid', 'RunsHelp', 'RefreshRuns', 'ViewResponse', 'ViewReview', 'ViewDiff', 'ReviewRun', 'OpenRun', 'OpenDocument', 'ShowLimits', 'RunDoctor', 'ProbeSandbox', 'CheckUpdates', 'InstallUpdate', 'ConfigDriver', 'ConfigReviewer', 'ConfigReasoning', 'ConfigSubagents', 'ConfigPreferred', 'ConfigParallel', 'SaveConfig', 'ShowConfig', 'ConfigPathText', 'OutputText', 'CopyOutput', 'StatusText', 'BusyProgress', 'CancelCommand',
        'HomeTab', 'RunsTab', 'NativeTab', 'DropZone', 'RecentList', 'RecentEmpty', 'HeroArc', 'HeroBody', 'HomeLead', 'ViewPathText', 'ViewPath', 'OpenDefault', 'GoRuns', 'OpenAcademia', 'OpenOrca', 'OrcaHint', 'RunsFilter', 'CloseWindow', 'OrcaRepoText', 'BrowseOrcaRepo', 'ThemeChoice', 'ThemeHelp', 'SettingsTab',
        'RootScroll', 'AcademiaTab', 'ToolsTab', 'AcademiaHost', 'AcademiaStatus', 'HomeDate', 'HomeGreeting', 'HomeTiles', 'ShowPathPanel', 'PathPanel', 'GoAcademia', 'GoTools', 'GoNative', 'BackToTools',
        'ActivityPanel', 'ActivitySplitter', 'ActivityRow', 'HideActivity', 'ToggleActivity',
        'ToolsOpenDocument', 'ViewerTab', 'ViewerBack', 'ViewerChoose', 'ViewerExternal', 'ViewerExpand', 'ViewerExpandIcon', 'ViewerExpandText', 'ViewerHeading', 'ViewerInlineTitle', 'ViewerTitle', 'ViewerPath', 'DocumentHost', 'ViewerPlaceholder', 'ViewerMessage')) {
        $controls[$name] = $Window.FindName($name)
    }
    $state = @{ Window = $Window; EntryPoint = $EntryPoint; ConfigPath = $configPath; UserConfigPath = $userConfigPath; WorkingDirectory = (Get-Location).Path; Controls = $controls; Busy = $false; UpdateChecked = $false; DraftId = $null; Runs = @(); AcademiaMounted = $false }
    # Navegar, mostrar actividad o cerrar nunca se bloquea por un comando en curso.
    $state.CommandControls = @($controls.Values | Where-Object { $_ -is [Windows.Controls.Button] -and $_.Name -notin @('CopyOutput', 'CancelCommand', 'GoRuns', 'CloseWindow', 'GoAcademia', 'GoTools', 'GoNative', 'BackToTools', 'ShowPathPanel', 'HideActivity', 'ToggleActivity', 'OpenDocument', 'ToolsOpenDocument', 'ViewerChoose', 'ViewerBack', 'ViewerExpand') })
    $now = Get-Date
    $date = $now.ToString("dddd, d 'de' MMMM", [Globalization.CultureInfo]::GetCultureInfo('es-ES'))
    $controls.HomeDate.Text = $date.Substring(0, 1).ToUpper() + $date.Substring(1)
    $controls.HomeGreeting.Text = Get-MaestroGuiGreeting $now
    if ($script:MaestroAcademiaGuiError) { $controls.AcademiaStatus.Text = 'No se pudo cargar la vista de Academia: ' + $script:MaestroAcademiaGuiError; $controls.AcademiaStatus.Visibility = 'Visible' }
    $state.OrcaReady = Test-MaestroGuiOrchestrate
    $controls.OpenOrca.IsEnabled = $state.OrcaReady
    $controls.OrcaHint.Text = if ($state.OrcaReady) { 'Ejecuta maestro orchestrate --repo. Si Orca falla, la salida muestra la alternativa nativa.' } else { 'Pendiente de conectar: esta CLI aún no tiene maestro orchestrate. Usa el nativo mientras tanto.' }
    foreach ($name in @('DriverChoice', 'ConfigDriver', 'ConfigReviewer')) { $controls[$name].ItemsSource = @('codex', 'claude') }
    foreach ($name in @('ReasoningChoice', 'ConfigReasoning')) { $controls[$name].ItemsSource = @('low', 'medium', 'high', 'xhigh'); $controls[$name].SelectedItem = $settings.Reasoning }
    $controls.RoleChoice.ItemsSource = @('lead', 'implement', 'explore', 'review')
    $controls.RoleChoice.SelectedItem = 'lead'
    $controls.DriverChoice.SelectedItem = $settings.Driver
    $controls.ConfigDriver.SelectedItem = $settings.Driver
    $controls.ConfigReviewer.SelectedItem = $settings.Reviewer
    $controls.RepoText.Text = [string]$settings.Repo
    $controls.TestsText.Text = [string]$settings.TestCommand
    $controls.ConfigSubagents.IsChecked = $settings.Subagents -eq 'enabled'
    $controls.ConfigPreferred.Text = [string]$settings.SubagentsPreferred
    $controls.ConfigParallel.Text = [string]$settings.SubagentsMaxParallel
    $controls.ConfigPathText.Text = "Se guarda en tus preferencias: $userConfigPath (fuera del repositorio)"
    $themes = [ordered]@{ system = 'Sistema'; light = 'Claro'; dark = 'Oscuro' }
    $controls.ThemeChoice.ItemsSource = @($themes.Values)
    $state.Theme = Get-MaestroGuiTheme
    $controls.ThemeChoice.SelectedItem = $themes[$state.Theme]
    Update-MaestroGuiThemeHelp $state ([string]$Window.Resources['Maestro.Effective'])
    $controls.VersionText.Text = [string]$settings.Version
    $controls.RoleHelp.Text = 'Lead, explore y review trabajan en solo lectura. Implement crea un worktree aislado y exige un sandbox comprobado.'
    $controls.DriverChoice.Add_SelectionChanged((New-MaestroGuiHandler { $state.Controls.ReasoningChoice.IsEnabled = $state.Controls.DriverChoice.SelectedItem -eq 'codex' }))
    $controls.ReasoningChoice.IsEnabled = $settings.Driver -eq 'codex'
    $controls.RoleChoice.Add_SelectionChanged((New-MaestroGuiHandler { $state.Controls.TestPanel.Visibility = if ($state.Controls.RoleChoice.SelectedItem -eq 'implement') { 'Visible' } else { 'Collapsed' } }))
    $state.Timer = New-Object Windows.Threading.DispatcherTimer
    $state.Timer.Interval = [TimeSpan]::FromMilliseconds(150)
    $state.Timer.Add_Tick((New-MaestroGuiHandler { try { Complete-MaestroGuiCommand $state } catch { Show-MaestroGuiError $state $_.Exception.Message } }))
    foreach ($name in @('ExecuteTask', 'PreviewTask')) {
        $preview = $name -eq 'PreviewTask'
        $controls[$name].Add_Click((New-MaestroGuiHandler {
            try {
                $arguments = @(New-MaestroTaskArguments (Get-MaestroGuiTaskValues $state) @($state.Controls.AttachmentsList.Items) '' $preview)
                Start-MaestroGuiCommand $state $arguments
            }
            catch { Show-MaestroGuiError $state $_.Exception.Message }
        }))
    }
    $controls.PasteImage.Add_Click((New-MaestroGuiHandler { try { Add-MaestroGuiClipboard $state } catch { Show-MaestroGuiError $state $_.Exception.Message } }))
    $controls.AttachFiles.Add_Click((New-MaestroGuiHandler {
        try {
            $dialog = New-Object Microsoft.Win32.OpenFileDialog
            $dialog.Title = 'Adjuntar archivos'; $dialog.Multiselect = $true; $dialog.Filter = 'Todos los archivos|*.*|Imágenes|*.png;*.jpg;*.jpeg;*.gif;*.bmp;*.webp'
            if ($dialog.ShowDialog($state.Window)) { foreach ($file in $dialog.FileNames) { if (-not $state.Controls.AttachmentsList.Items.Contains($file)) { [void]$state.Controls.AttachmentsList.Items.Add($file) } } }
        }
        catch { Show-MaestroGuiError $state $_.Exception.Message }
    }))
    $controls.RemoveAttachment.Add_Click((New-MaestroGuiHandler { $selected = $state.Controls.AttachmentsList.SelectedItem; if ($selected) { $state.Controls.AttachmentsList.Items.Remove($selected) } }))
    $browseRepo = (New-MaestroGuiHandler {
        try {
            Add-Type -AssemblyName System.Windows.Forms
            $dialog = New-Object Windows.Forms.FolderBrowserDialog
            $dialog.Description = 'Elige el repositorio Git'; $dialog.ShowNewFolderButton = $false; $dialog.SelectedPath = $state.Controls.RepoText.Text
            try { if ($dialog.ShowDialog() -eq 'OK') { $state.Controls.RepoText.Text = $dialog.SelectedPath } } finally { $dialog.Dispose() }
        }
        catch { Show-MaestroGuiError $state $_.Exception.Message }
    })
    # Un solo repositorio: el de Orca (Inicio) y el del respaldo nativo comparten valor (enlace directo, no depende de la pestaña visible).
    foreach ($name in @('BrowseRepo', 'BrowseOrcaRepo')) { $controls[$name].Add_Click($browseRepo) }
    $repoBinding = New-Object Windows.Data.Binding 'Text'
    $repoBinding.Source = $controls.RepoText; $repoBinding.Mode = 'TwoWay'; $repoBinding.UpdateSourceTrigger = 'PropertyChanged'
    [void]$controls.OrcaRepoText.SetBinding([Windows.Controls.TextBox]::TextProperty, $repoBinding)
    $controls.CloseWindow.Add_Click((New-MaestroGuiHandler { $state.Window.Close() }))
    $controls.ThemeChoice.Add_SelectionChanged((New-MaestroGuiHandler {
        try {
            $theme = @{ 'Sistema' = 'system'; 'Claro' = 'light'; 'Oscuro' = 'dark' }[[string]$state.Controls.ThemeChoice.SelectedItem]
            if (-not $theme -or $theme -eq $state.Theme) { return }
            $state.Theme = $theme
            Update-MaestroGuiThemeHelp $state (Set-MaestroGuiTheme $state.Window $theme)
            Save-MaestroGuiTheme $theme
            $state.Controls.StatusText.Text = 'Tema guardado para tu usuario.'
        }
        catch { Show-MaestroGuiError $state $_.Exception.Message }
    }))
    # Sistema y alto contraste se vuelven a leer al reactivar la ventana: sin hilos ni eventos globales.
    $Window.Add_Activated((New-MaestroGuiHandler { try { Update-MaestroGuiThemeHelp $state (Set-MaestroGuiTheme $state.Window $state.Theme) } catch { } }))
    $controls.RefreshRuns.Add_Click((New-MaestroGuiHandler { try { Update-MaestroGuiRuns $state } catch { Show-MaestroGuiError $state $_.Exception.Message } }))
    $controls.RunsGrid.Add_SelectionChanged((New-MaestroGuiHandler {
        $selected = $state.Controls.RunsGrid.SelectedItem
        if ($selected) {
            $task = ([string]$selected.Task).Replace("`r", ' ').Replace("`n", ' ')
            if ([string]::IsNullOrWhiteSpace($task)) { $task = 'Este run no tiene una descripción guardada.' }
            if ($task.Length -gt 300) { $task = $task.Substring(0, 300) + '…' }
            $state.Controls.RunsHelp.Text = $task + $(if ($selected.Started) { "`n" + $selected.Started } else { '' })
            $state.Controls.RunsHelp.ToolTip = [string]$selected.Task
        }
        else { $state.Controls.RunsHelp.Text = 'Selecciona un run. Crear revisión usa el reviewer configurado y puede consumir cuota.'; $state.Controls.RunsHelp.ToolTip = $null }
    }))
    foreach ($action in @(@{ Name = 'ViewResponse'; Args = @('view') }, @{ Name = 'ViewReview'; Args = @('view', '--review') }, @{ Name = 'ViewDiff'; Args = @('diff') }, @{ Name = 'ReviewRun'; Args = @('review') }, @{ Name = 'OpenRun'; Args = @('open') })) {
        $runArgs = $action.Args
        $controls[$action.Name].Add_Click((New-MaestroGuiHandler {
            try {
                $selected = $state.Controls.RunsGrid.SelectedItem
                if (-not $selected) { throw 'Selecciona un run de la lista.' }
                Start-MaestroGuiCommand $state ($runArgs + @('--', $selected.Directory))
            }
            catch { Show-MaestroGuiError $state $_.Exception.Message }
        }))
    }
    foreach ($action in @(@{ Name = 'ShowLimits'; Args = @('limits') }, @{ Name = 'RunDoctor'; Args = @('doctor') }, @{ Name = 'ProbeSandbox'; Args = @('doctor', '--probe') }, @{ Name = 'CheckUpdates'; Args = @('update', '--check') }, @{ Name = 'ShowConfig'; Args = @('config', 'show') }, @{ Name = 'OpenAcademia'; Args = @('academia', '--demo') })) {
        $commandArgs = $action.Args
        $controls[$action.Name].Add_Click((New-MaestroGuiHandler { try { Start-MaestroGuiCommand $state $commandArgs } catch { Show-MaestroGuiError $state $_.Exception.Message } }))
    }
    # Leer documentos no lanza comandos: sigue disponible aunque haya uno en curso.
    foreach ($name in @('OpenDocument', 'ToolsOpenDocument', 'ViewerChoose')) { $controls[$name].Add_Click((New-MaestroGuiHandler { try { Select-MaestroGuiDocument $state } catch { Show-MaestroGuiError $state $_.Exception.Message } })) }
    $controls.ViewerBack.Add_Click((New-MaestroGuiHandler { Select-MaestroGuiPage $state $(if ($state.ViewerReturn) { $state.ViewerReturn } else { $state.Controls.HomeTab }) }))
    $controls.ViewerExternal.Add_Click((New-MaestroGuiHandler { try { Start-MaestroGuiView $state $state.ViewerFile } catch { Show-MaestroGuiError $state $_.Exception.Message } }))
    $controls.ViewPath.Add_Click((New-MaestroGuiHandler { try { Open-MaestroGuiTarget $state $state.Controls.ViewPathText.Text } catch { Show-MaestroGuiError $state $_.Exception.Message } }))
    $controls.ViewPathText.Add_KeyDown((New-MaestroGuiHandler { param($sender, $event); if ($event.Key -eq 'Return') { $state.Controls.ViewPath.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Button]::ClickEvent))); $event.Handled = $true } }))
    $controls.DropZone.Add_DragOver({
        param($sender, $event)
        $files = $event.Data.GetDataPresent([Windows.DataFormats]::FileDrop)
        $event.Effects = if ($files) { 'Copy' } else { 'None' }
        $sender.BorderBrush = if ($files) { $sender.FindResource('LinkBrush') } else { [Windows.Media.Brushes]::Transparent }
        $event.Handled = $true
    })
    $controls.DropZone.Add_DragLeave({ param($sender) $sender.BorderBrush = [Windows.Media.Brushes]::Transparent })
    $controls.DropZone.Add_Drop((New-MaestroGuiHandler {
        param($sender, $event)
        $sender.BorderBrush = [Windows.Media.Brushes]::Transparent
        try {
            $files = @($event.Data.GetData([Windows.DataFormats]::FileDrop))
            if (-not $files.Count) { return }
            $state.Controls.ViewPathText.Text = $files[0]
            Open-MaestroGuiTarget $state $files[0]
            if ($files.Count -gt 1) { $state.Controls.StatusText.Text = 'Se abre el primer archivo; suelta los demás de uno en uno.' }
        }
        catch { Show-MaestroGuiError $state $_.Exception.Message }
    }))
    # Una fila de Recientes abre su resultado, como antes la fila única.
    $controls.RecentList.AddHandler([Windows.Controls.Primitives.ButtonBase]::ClickEvent, [Windows.RoutedEventHandler](New-MaestroGuiHandler {
        param($sender, $event)
        try { Start-MaestroGuiCommand $state @('view', '--', [string]$event.OriginalSource.Tag) }
        catch { Show-MaestroGuiError $state $_.Exception.Message }
    }))
    # Contrato CLI: orchestrate --repo <ruta>. Sale 0 al elegir el checkout, 1 si Orca falla (con ayuda nativa), 2 por uso inválido.
    $controls.OpenOrca.Add_Click((New-MaestroGuiHandler {
        try {
            $repo = $state.Controls.RepoText.Text.Trim().Trim('"')
            if (-not $repo) { [void]$state.Controls.OrcaRepoText.Focus(); throw 'Falta el repositorio: elige en Herramientas la carpeta que Orca debe abrir.' }
            Start-MaestroGuiCommand $state @('orchestrate', '--repo', $repo)
        }
        catch { Show-MaestroGuiError $state $_.Exception.Message }
    }))
    $controls.GoRuns.Add_Click((New-MaestroGuiHandler { Select-MaestroGuiPage $state $state.Controls.RunsTab $state.Controls.RunsGrid }))
    $controls.GoAcademia.Add_Click((New-MaestroGuiHandler { Select-MaestroGuiPage $state $state.Controls.AcademiaTab }))
    $controls.GoTools.Add_Click((New-MaestroGuiHandler { Select-MaestroGuiPage $state $state.Controls.ToolsTab }))
    $controls.GoNative.Add_Click((New-MaestroGuiHandler { Select-MaestroGuiPage $state $state.Controls.NativeTab $state.Controls.TaskText }))
    $controls.BackToTools.Add_Click((New-MaestroGuiHandler { Select-MaestroGuiPage $state $state.Controls.ToolsTab $state.Controls.GoNative }))
    $controls.Pages.Add_SelectionChanged((New-MaestroGuiHandler {
        param($sender, $event)
        # SelectionChanged también burbujea desde la tabla y los desplegables de cada página.
        if ($event.OriginalSource -ne $sender) { return }
        $item = $sender.SelectedItem
        if ($item -eq $state.Controls.AcademiaTab) { $null = Mount-MaestroGuiAcademia $state }
        if ($state.ViewerExpanded -and $item -ne $state.Controls.ViewerTab) { Set-MaestroGuiViewerExpanded $state $false }
        if ($item) { $null = Start-MaestroGuiPageEnter $item.Content }
    }))
    $controls.ShowPathPanel.Add_Click((New-MaestroGuiHandler {
        $state.Controls.PathPanel.Visibility = 'Visible'; $state.Controls.ShowPathPanel.Visibility = 'Collapsed'
        Select-MaestroGuiPage $state $state.Controls.HomeTab $state.Controls.ViewPathText
    }))
    $controls.ViewerExpand.Add_Click((New-MaestroGuiHandler { Set-MaestroGuiViewerExpanded $state (-not $state.ViewerExpanded) }))
    $controls.HideActivity.Add_Click((New-MaestroGuiHandler { Set-MaestroGuiActivity $state $false }))
    $controls.ToggleActivity.Add_Click((New-MaestroGuiHandler { Set-MaestroGuiActivity $state ($state.Controls.ActivityPanel.Visibility -ne 'Visible') }))
    $controls.RootScroll.Add_SizeChanged((New-MaestroGuiHandler { param($sender) Set-MaestroGuiLayout $state $sender.ActualWidth $sender.ActualHeight }))
    $controls.RunsFilter.Add_TextChanged((New-MaestroGuiHandler { Set-MaestroGuiRunsFilter $state }))
    $controls.RunsGrid.Add_MouseDoubleClick((New-MaestroGuiHandler { if ($state.Controls.RunsGrid.SelectedItem) { $state.Controls.ViewResponse.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Button]::ClickEvent))) } }))
    $controls.RunsGrid.Add_PreviewKeyDown((New-MaestroGuiHandler { param($sender, $event); if ($event.Key -eq 'Return' -and $state.Controls.RunsGrid.SelectedItem) { $state.Controls.ViewResponse.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Button]::ClickEvent))); $event.Handled = $true } }))
    $controls.InstallUpdate.Add_Click((New-MaestroGuiHandler {
        try {
            if (-not $state.UpdateChecked) { throw 'Busca actualizaciones primero.' }
            if ([Windows.MessageBox]::Show($state.Window, '¿Instalar la actualización disponible? Maestro comprobará el estado de su repositorio antes de aplicar cambios.', 'Actualizar Maestro', 'YesNo', 'Question', 'No') -eq 'Yes') { Start-MaestroGuiCommand $state @('update', '--yes') }
        }
        catch { Show-MaestroGuiError $state $_.Exception.Message }
    }))
    $controls.SaveConfig.Add_Click((New-MaestroGuiHandler {
        try {
            Set-MaestroConfigValues $state.UserConfigPath (Get-MaestroGuiConfigValues $state)
            $state.Controls.StatusText.Text = 'Configuración guardada. Las siguientes tareas usarán estos valores.'
            $state.Controls.DriverChoice.SelectedItem = $state.Controls.ConfigDriver.SelectedItem
            $state.Controls.ReasoningChoice.SelectedItem = $state.Controls.ConfigReasoning.SelectedItem
            $state.UpdateChecked = $false; $state.Controls.InstallUpdate.IsEnabled = $false
        }
        catch { Show-MaestroGuiError $state $_.Exception.Message }
    }))
    $controls.CopyOutput.Add_Click((New-MaestroGuiHandler { try { [Windows.Clipboard]::SetText($state.Controls.OutputText.Text); $state.Controls.StatusText.Text = 'Salida copiada.' } catch { Show-MaestroGuiError $state 'No pude acceder al portapapeles. Selecciona y copia el texto de la salida.' } }))
    $Window.Add_PreviewKeyDown((New-MaestroGuiHandler {
        param($sender, $event)
        if (($event.KeyboardDevice.Modifiers -band [Windows.Input.ModifierKeys]::Control) -and $event.Key -eq 'Return' -and $state.Controls.Pages.SelectedItem -eq $state.Controls.NativeTab) {
            if (-not $state.Busy) { $state.Controls.ExecuteTask.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Button]::ClickEvent))) }; $event.Handled = $true
        }
        elseif ($event.KeyboardDevice.Modifiers -eq [Windows.Input.ModifierKeys]::Control -and $event.Key -in @('O', 'J')) {
            if ($event.Key -eq 'J') { Set-MaestroGuiActivity $state ($state.Controls.ActivityPanel.Visibility -ne 'Visible') }
            else { $state.Controls.OpenDocument.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Button]::ClickEvent))) }
            $event.Handled = $true
        }
        elseif ($state.Controls.Pages.SelectedItem -eq $state.Controls.ViewerTab -and ($event.Key -eq 'F11' -or ($event.Key -eq 'Escape' -and $state.ViewerExpanded))) {
            Set-MaestroGuiViewerExpanded $state (-not $state.ViewerExpanded); $event.Handled = $true
        }
        elseif ($event.Key -eq 'Escape' -and $state.Controls.Pages.SelectedItem -in @($state.Controls.NativeTab, $state.Controls.ViewerTab) -and $event.OriginalSource -isnot [Windows.Controls.ComboBoxItem] -and $event.OriginalSource -isnot [Windows.Controls.ComboBox]) {
            $back = if ($state.Controls.Pages.SelectedItem -eq $state.Controls.ViewerTab) { $state.Controls.ViewerBack } else { $state.Controls.BackToTools }
            $back.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Button]::ClickEvent))); $event.Handled = $true
        }
        elseif (($event.KeyboardDevice.Modifiers -band [Windows.Input.ModifierKeys]::Alt) -and $event.SystemKey -eq 'V' -or (($event.KeyboardDevice.Modifiers -band [Windows.Input.ModifierKeys]::Control) -and $event.Key -eq 'V' -and $state.Controls.AttachmentsList.IsKeyboardFocusWithin)) {
            if (-not $state.Busy) { $state.Controls.PasteImage.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Button]::ClickEvent))) }; $event.Handled = $true
        }
    }))
    $controls.CancelCommand.Add_Click((New-MaestroGuiHandler {
        try {
            if ([Windows.MessageBox]::Show($state.Window, '¿Detener el comando en curso? Una tarea interrumpida no se reintenta.', 'Detener', 'YesNo', 'Warning', 'No') -eq 'Yes') { Stop-MaestroGuiCommand $state }
        }
        catch { Show-MaestroGuiError $state $_.Exception.Message }
    }))
    $Window.Add_Closing((New-MaestroGuiHandler { param($sender, $event); if ($state.Busy) { $event.Cancel = $true; $state.Controls.StatusText.Text = 'Hay un comando en curso. Espera su resultado o pulsa Detener antes de cerrar Maestro.' } }))
    $Window.Add_Closed((New-MaestroGuiHandler { $state.Timer.Stop() }))
    Update-MaestroGuiRuns $state
    return $state
}

# El tamaño de diseño (1100x820) no cabe en áreas de trabajo pequeñas o con escala alta (p. ej. 1280x720 DIP al 150 %):
# con CenterScreen la barra de título quedaba fuera de la pantalla. Se recorta al área de trabajo del monitor donde
# abrirá (CenterScreen usa el del cursor); posición, arrastre, Snap y cambio de monitor siguen siendo de Windows.
function Set-MaestroGuiInitialSize($Window, $Area = $null) {
    Add-Type -AssemblyName System.Windows.Forms
    $area = if ($Area) { $Area } else { [Windows.Forms.Screen]::FromPoint([Windows.Forms.Cursor]::Position).WorkingArea }
    # Píxeles del sistema por DIP de WPF; ambas medidas en el mismo contexto de DPI del proceso.
    $scale = [Windows.Forms.Screen]::PrimaryScreen.Bounds.Height / [Windows.SystemParameters]::PrimaryScreenHeight
    $width = [Math]::Floor($area.Width / $scale); $height = [Math]::Floor($area.Height / $scale)
    $Window.Width = [Math]::Max($Window.MinWidth, [Math]::Min($Window.Width, $width - 24))
    $Window.Height = [Math]::Max($Window.MinHeight, [Math]::Min($Window.Height, $height - 24))
    return @{ WorkWidth = $width; WorkHeight = $height }
}

# Apertura de marca, una sola vez. "Efectos de animación" de Windows desactivado o alto contraste: no corre y se ve
# directamente el estado final del XAML (cursor y farol encendidos). Sin sonido ni bucles.
function Start-MaestroGuiIntro($Window, [bool]$Animate = ([Windows.SystemParameters]::ClientAreaAnimation -and -not [Windows.SystemParameters]::HighContrast)) {
    if (-not $Animate) { return $false }
    $Window.FindResource('Maestro.Intro').Begin($Window)
    return $true
}

function Invoke-MaestroGui([string]$EntryPoint, $InitialSettings = $null) {
    $window = New-MaestroGuiWindow
    $null = Set-MaestroGuiInitialSize $window
    $null = Connect-MaestroGui $window $EntryPoint $InitialSettings
    $window.Add_Loaded({ param($sender) $null = Start-MaestroGuiIntro $sender })
    $window.Add_ContentRendered({ param($sender, $event); [void]$sender.FindName('GoAcademia').Focus() })
    [void]$window.ShowDialog()
}
