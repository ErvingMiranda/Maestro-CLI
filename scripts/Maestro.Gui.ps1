# WPF es un adaptador: todos los comandos y validaciones siguen en el core.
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
    $keys = @('PageBrush', 'SurfaceBrush', 'HoverBrush', 'SoftBrush', 'TextBrush', 'MutedBrush', 'LineBrush', 'AccentBrush', 'AccentTextBrush', 'LinkBrush')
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
    }
    elseif ($effective -eq 'dark') {
        # Contrastes: texto 13:1, secundario 7:1, enlaces 8.9:1 y botón principal 5.3:1.
        $dark = @{ PageBrush = '#121715'; SurfaceBrush = '#1B211E'; HoverBrush = '#27302B'; SoftBrush = '#1D3428'; TextBrush = '#E4EBE6'; MutedBrush = '#A2AEA7'; LineBrush = '#3A453F'; AccentBrush = '#237A57'; AccentTextBrush = '#FFFFFF'; LinkBrush = '#6FD3A4' }
        foreach ($key in $keys) {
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
    $State.Controls.BusyProgress.Visibility = if ($Busy) { 'Visible' } else { 'Collapsed' }
    $State.Controls.CancelCommand.Visibility = $State.Controls.BusyProgress.Visibility
}

function Update-MaestroGuiRuns([hashtable]$State) {
    $selected = $State.Controls.RunsGrid.SelectedItem
    $settings = Get-MaestroSettings (ConvertFrom-MaestroArguments @('run')) $State.ConfigPath
    $rows = @(Get-MaestroRunSummaries $settings.RuntimePath)
    $State.Runs = $rows
    $State.Controls.RunsGrid.ItemsSource = $rows
    Set-MaestroGuiRunsFilter $State
    $State.Controls.RunsHelp.Text = if ($rows.Count) { 'Selecciona un run. Doble clic o Enter abre su resultado. Crear revisión usa el reviewer configurado y puede consumir cuota.' } else { 'Todavía no hay runs. Sus resultados aparecerán aquí.' }
    $State.Controls.LatestText.Text = if ($rows.Count) {
        $latest = $rows[0]
        $task = ([string]$latest.Task).Replace("`r", ' ').Replace("`n", ' ')
        if ($task.Length -gt 120) { $task = $task.Substring(0, 120) + '…' }
        "Último: $($latest.Id) · $($latest.Status) · $($latest.Role)`n$task"
    } else { 'Todavía no hay runs.' }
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
            else { "El comando terminó con código $code. Consulta la salida; tu tarea y adjuntos se conservan." }
        if ($State.Arguments[0] -eq 'update' -and $State.Arguments -contains '--check') { $State.UpdateChecked = $code -eq 0 }
        if ($State.Arguments[0] -in @('run', 'review')) { Update-MaestroGuiRuns $State }
    }
    finally { $State.Process.Dispose(); $State.Process = $null; Set-MaestroGuiBusy $State $false }
}

function Show-MaestroGuiError([hashtable]$State, [string]$Message) {
    $State.Controls.StatusText.Text = $Message
    $State.Controls.OutputText.Text = $Message
}

function Add-MaestroGuiClipboard([hashtable]$State) {
    if ($State.Busy) { return }
    $settings = Get-MaestroSettings (ConvertFrom-MaestroArguments @('run')) $State.ConfigPath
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

function Connect-MaestroGui($Window, [string]$EntryPoint, $InitialSettings = $null) {
    $configPath = Join-Path (Split-Path -Parent (Split-Path -Parent $EntryPoint)) 'config\maestro.yaml'
    $settings = if ($InitialSettings) { $InitialSettings } else { Get-MaestroSettings (ConvertFrom-MaestroArguments @('run')) $configPath }
    $controls = @{}
    foreach ($name in @('Pages', 'VersionText', 'RepoText', 'BrowseRepo', 'DriverChoice', 'RoleChoice', 'ReasoningChoice', 'RoleHelp', 'TaskText', 'TestPanel', 'TestsText', 'AttachFiles', 'PasteImage', 'RemoveAttachment', 'AttachmentsList', 'AllowDirty', 'ExecuteTask', 'PreviewTask', 'RunsGrid', 'RunsHelp', 'RefreshRuns', 'ViewResponse', 'ViewReview', 'ViewDiff', 'ReviewRun', 'OpenRun', 'OpenDocument', 'ShowLimits', 'RunDoctor', 'ProbeSandbox', 'CheckUpdates', 'InstallUpdate', 'ConfigDriver', 'ConfigReviewer', 'ConfigReasoning', 'ConfigSubagents', 'ConfigPreferred', 'ConfigParallel', 'SaveConfig', 'ShowConfig', 'ConfigPathText', 'OutputText', 'CopyOutput', 'StatusText', 'BusyProgress', 'CancelCommand',
        'HomeTab', 'RunsTab', 'NativeTab', 'DropZone', 'LatestResult', 'LatestText', 'ViewPathText', 'ViewPath', 'OpenDefault', 'GoRuns', 'OpenOrca', 'OrcaHint', 'RunsFilter', 'CloseWindow', 'OrcaRepoText', 'BrowseOrcaRepo', 'ThemeChoice', 'ThemeHelp', 'SettingsTab')) {
        $controls[$name] = $Window.FindName($name)
    }
    $state = @{ Window = $Window; EntryPoint = $EntryPoint; ConfigPath = $configPath; WorkingDirectory = (Get-Location).Path; Controls = $controls; Busy = $false; UpdateChecked = $false; DraftId = $null; Runs = @() }
    $state.CommandControls = @($controls.Values | Where-Object { $_ -is [Windows.Controls.Button] -and $_.Name -notin @('CopyOutput', 'CancelCommand', 'GoRuns', 'CloseWindow') })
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
    $controls.ConfigPathText.Text = $configPath
    $themes = [ordered]@{ system = 'Sistema'; light = 'Claro'; dark = 'Oscuro' }
    $controls.ThemeChoice.ItemsSource = @($themes.Values)
    $state.Theme = Get-MaestroGuiTheme
    $controls.ThemeChoice.SelectedItem = $themes[$state.Theme]
    Update-MaestroGuiThemeHelp $state ([string]$Window.Resources['Maestro.Effective'])
    $controls.VersionText.Text = [string]$settings.Version
    $controls.RoleHelp.Text = 'Lead, explore y review trabajan en solo lectura. Implement crea un worktree aislado y exige un sandbox comprobado.'
    $controls.DriverChoice.Add_SelectionChanged({ $state.Controls.ReasoningChoice.IsEnabled = $state.Controls.DriverChoice.SelectedItem -eq 'codex' }.GetNewClosure())
    $controls.ReasoningChoice.IsEnabled = $settings.Driver -eq 'codex'
    $controls.RoleChoice.Add_SelectionChanged({ $state.Controls.TestPanel.Visibility = if ($state.Controls.RoleChoice.SelectedItem -eq 'implement') { 'Visible' } else { 'Collapsed' } }.GetNewClosure())
    $state.Timer = New-Object Windows.Threading.DispatcherTimer
    $state.Timer.Interval = [TimeSpan]::FromMilliseconds(150)
    $state.Timer.Add_Tick({ try { Complete-MaestroGuiCommand $state } catch { Show-MaestroGuiError $state $_.Exception.Message } }.GetNewClosure())
    foreach ($name in @('ExecuteTask', 'PreviewTask')) {
        $preview = $name -eq 'PreviewTask'
        $controls[$name].Add_Click({
            try {
                $arguments = @(New-MaestroTaskArguments (Get-MaestroGuiTaskValues $state) @($state.Controls.AttachmentsList.Items) '' $preview)
                Start-MaestroGuiCommand $state $arguments
            }
            catch { Show-MaestroGuiError $state $_.Exception.Message }
        }.GetNewClosure())
    }
    $controls.PasteImage.Add_Click({ try { Add-MaestroGuiClipboard $state } catch { Show-MaestroGuiError $state $_.Exception.Message } }.GetNewClosure())
    $controls.AttachFiles.Add_Click({
        try {
            $dialog = New-Object Microsoft.Win32.OpenFileDialog
            $dialog.Title = 'Adjuntar archivos'; $dialog.Multiselect = $true; $dialog.Filter = 'Todos los archivos|*.*|Imágenes|*.png;*.jpg;*.jpeg;*.gif;*.bmp;*.webp'
            if ($dialog.ShowDialog($state.Window)) { foreach ($file in $dialog.FileNames) { if (-not $state.Controls.AttachmentsList.Items.Contains($file)) { [void]$state.Controls.AttachmentsList.Items.Add($file) } } }
        }
        catch { Show-MaestroGuiError $state $_.Exception.Message }
    }.GetNewClosure())
    $controls.RemoveAttachment.Add_Click({ $selected = $state.Controls.AttachmentsList.SelectedItem; if ($selected) { $state.Controls.AttachmentsList.Items.Remove($selected) } }.GetNewClosure())
    $browseRepo = {
        try {
            Add-Type -AssemblyName System.Windows.Forms
            $dialog = New-Object Windows.Forms.FolderBrowserDialog
            $dialog.Description = 'Elige el repositorio Git'; $dialog.ShowNewFolderButton = $false; $dialog.SelectedPath = $state.Controls.RepoText.Text
            try { if ($dialog.ShowDialog() -eq 'OK') { $state.Controls.RepoText.Text = $dialog.SelectedPath } } finally { $dialog.Dispose() }
        }
        catch { Show-MaestroGuiError $state $_.Exception.Message }
    }.GetNewClosure()
    # Un solo repositorio: el de Orca (Inicio) y el del respaldo nativo comparten valor (enlace directo, no depende de la pestaña visible).
    foreach ($name in @('BrowseRepo', 'BrowseOrcaRepo')) { $controls[$name].Add_Click($browseRepo) }
    $repoBinding = New-Object Windows.Data.Binding 'Text'
    $repoBinding.Source = $controls.RepoText; $repoBinding.Mode = 'TwoWay'; $repoBinding.UpdateSourceTrigger = 'PropertyChanged'
    [void]$controls.OrcaRepoText.SetBinding([Windows.Controls.TextBox]::TextProperty, $repoBinding)
    $controls.CloseWindow.Add_Click({ $state.Window.Close() }.GetNewClosure())
    $controls.ThemeChoice.Add_SelectionChanged({
        try {
            $theme = @{ 'Sistema' = 'system'; 'Claro' = 'light'; 'Oscuro' = 'dark' }[[string]$state.Controls.ThemeChoice.SelectedItem]
            if (-not $theme -or $theme -eq $state.Theme) { return }
            $state.Theme = $theme
            Update-MaestroGuiThemeHelp $state (Set-MaestroGuiTheme $state.Window $theme)
            Save-MaestroGuiTheme $theme
            $state.Controls.StatusText.Text = 'Tema guardado para tu usuario.'
        }
        catch { Show-MaestroGuiError $state $_.Exception.Message }
    }.GetNewClosure())
    # Sistema y alto contraste se vuelven a leer al reactivar la ventana: sin hilos ni eventos globales.
    $Window.Add_Activated({ try { Update-MaestroGuiThemeHelp $state (Set-MaestroGuiTheme $state.Window $state.Theme) } catch { } }.GetNewClosure())
    $controls.RefreshRuns.Add_Click({ try { Update-MaestroGuiRuns $state } catch { Show-MaestroGuiError $state $_.Exception.Message } }.GetNewClosure())
    $controls.RunsGrid.Add_SelectionChanged({
        $selected = $state.Controls.RunsGrid.SelectedItem
        if ($selected) {
            $task = ([string]$selected.Task).Replace("`r", ' ').Replace("`n", ' ')
            if ([string]::IsNullOrWhiteSpace($task)) { $task = 'Este run no tiene una descripción guardada.' }
            if ($task.Length -gt 300) { $task = $task.Substring(0, 300) + '…' }
            $state.Controls.RunsHelp.Text = $task + $(if ($selected.Started) { "`n" + $selected.Started } else { '' })
            $state.Controls.RunsHelp.ToolTip = [string]$selected.Task
        }
        else { $state.Controls.RunsHelp.Text = 'Selecciona un run. Crear revisión usa el reviewer configurado y puede consumir cuota.'; $state.Controls.RunsHelp.ToolTip = $null }
    }.GetNewClosure())
    foreach ($action in @(@{ Name = 'ViewResponse'; Args = @('view') }, @{ Name = 'ViewReview'; Args = @('view', '--review') }, @{ Name = 'ViewDiff'; Args = @('diff') }, @{ Name = 'ReviewRun'; Args = @('review') }, @{ Name = 'OpenRun'; Args = @('open') })) {
        $runArgs = $action.Args
        $controls[$action.Name].Add_Click({
            try {
                $selected = $state.Controls.RunsGrid.SelectedItem
                if (-not $selected) { throw 'Selecciona un run de la lista.' }
                Start-MaestroGuiCommand $state ($runArgs + @('--', $selected.Directory))
            }
            catch { Show-MaestroGuiError $state $_.Exception.Message }
        }.GetNewClosure())
    }
    foreach ($action in @(@{ Name = 'ShowLimits'; Args = @('limits') }, @{ Name = 'RunDoctor'; Args = @('doctor') }, @{ Name = 'ProbeSandbox'; Args = @('doctor', '--probe') }, @{ Name = 'CheckUpdates'; Args = @('update', '--check') }, @{ Name = 'ShowConfig'; Args = @('config', 'show') })) {
        $commandArgs = $action.Args
        $controls[$action.Name].Add_Click({ try { Start-MaestroGuiCommand $state $commandArgs } catch { Show-MaestroGuiError $state $_.Exception.Message } }.GetNewClosure())
    }
    $controls.OpenDocument.Add_Click({
        try {
            $dialog = New-Object Microsoft.Win32.OpenFileDialog
            $dialog.Title = 'Ver documento'; $dialog.Filter = 'Documentos|*.md;*.markdown;*.pdf;*.tex|Todos los archivos|*.*'
            if ($dialog.ShowDialog($state.Window)) { $state.Controls.ViewPathText.Text = $dialog.FileName; Start-MaestroGuiView $state $dialog.FileName }
        }
        catch { Show-MaestroGuiError $state $_.Exception.Message }
    }.GetNewClosure())
    $controls.ViewPath.Add_Click({ try { Start-MaestroGuiView $state $state.Controls.ViewPathText.Text } catch { Show-MaestroGuiError $state $_.Exception.Message } }.GetNewClosure())
    $controls.ViewPathText.Add_KeyDown({ param($sender, $event); if ($event.Key -eq 'Return') { $state.Controls.ViewPath.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Button]::ClickEvent))); $event.Handled = $true } }.GetNewClosure())
    $controls.DropZone.Add_DragOver({ param($sender, $event); $event.Effects = if ($event.Data.GetDataPresent([Windows.DataFormats]::FileDrop)) { 'Copy' } else { 'None' }; $event.Handled = $true })
    $controls.DropZone.Add_Drop({
        param($sender, $event)
        try {
            $files = @($event.Data.GetData([Windows.DataFormats]::FileDrop))
            if (-not $files.Count) { return }
            $state.Controls.ViewPathText.Text = $files[0]
            Start-MaestroGuiView $state $files[0]
            if ($files.Count -gt 1) { $state.Controls.StatusText.Text = 'Se abre el primer archivo; suelta los demás de uno en uno.' }
        }
        catch { Show-MaestroGuiError $state $_.Exception.Message }
    }.GetNewClosure())
    $controls.LatestResult.Add_Click({
        try {
            if (-not $state.Runs.Count) { throw 'Todavía no hay runs con resultados.' }
            Start-MaestroGuiCommand $state @('view', '--', $state.Runs[0].Directory)
        }
        catch { Show-MaestroGuiError $state $_.Exception.Message }
    }.GetNewClosure())
    # Contrato CLI: orchestrate --repo <ruta>. Sale 0 al elegir el checkout, 1 si Orca falla (con ayuda nativa), 2 por uso inválido.
    $controls.OpenOrca.Add_Click({
        try {
            $repo = $state.Controls.RepoText.Text.Trim().Trim('"')
            if (-not $repo) { [void]$state.Controls.OrcaRepoText.Focus(); throw 'Falta el repositorio: elige en Inicio la carpeta que Orca debe abrir.' }
            Start-MaestroGuiCommand $state @('orchestrate', '--repo', $repo)
        }
        catch { Show-MaestroGuiError $state $_.Exception.Message }
    }.GetNewClosure())
    $controls.GoRuns.Add_Click({ $state.Controls.Pages.SelectedItem = $state.Controls.RunsTab; [void]$state.Window.Dispatcher.BeginInvoke([Action]({ [void]$state.Controls.RunsGrid.Focus() }.GetNewClosure()), 'Input') }.GetNewClosure())
    $controls.RunsFilter.Add_TextChanged({ Set-MaestroGuiRunsFilter $state }.GetNewClosure())
    $controls.RunsGrid.Add_MouseDoubleClick({ if ($state.Controls.RunsGrid.SelectedItem) { $state.Controls.ViewResponse.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Button]::ClickEvent))) } }.GetNewClosure())
    $controls.RunsGrid.Add_PreviewKeyDown({ param($sender, $event); if ($event.Key -eq 'Return' -and $state.Controls.RunsGrid.SelectedItem) { $state.Controls.ViewResponse.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Button]::ClickEvent))); $event.Handled = $true } }.GetNewClosure())
    $controls.InstallUpdate.Add_Click({
        try {
            if (-not $state.UpdateChecked) { throw 'Busca actualizaciones primero.' }
            if ([Windows.MessageBox]::Show($state.Window, '¿Instalar la actualización disponible? Maestro comprobará el estado de su repositorio antes de aplicar cambios.', 'Actualizar Maestro', 'YesNo', 'Question', 'No') -eq 'Yes') { Start-MaestroGuiCommand $state @('update', '--yes') }
        }
        catch { Show-MaestroGuiError $state $_.Exception.Message }
    }.GetNewClosure())
    $controls.SaveConfig.Add_Click({
        try {
            Set-MaestroConfigValues $state.ConfigPath (Get-MaestroGuiConfigValues $state)
            $state.Controls.StatusText.Text = 'Configuración guardada. Las siguientes tareas usarán estos valores.'
            $state.Controls.DriverChoice.SelectedItem = $state.Controls.ConfigDriver.SelectedItem
            $state.Controls.ReasoningChoice.SelectedItem = $state.Controls.ConfigReasoning.SelectedItem
            $state.UpdateChecked = $false; $state.Controls.InstallUpdate.IsEnabled = $false
        }
        catch { Show-MaestroGuiError $state $_.Exception.Message }
    }.GetNewClosure())
    $controls.CopyOutput.Add_Click({ try { [Windows.Clipboard]::SetText($state.Controls.OutputText.Text); $state.Controls.StatusText.Text = 'Salida copiada.' } catch { Show-MaestroGuiError $state 'No pude acceder al portapapeles. Selecciona y copia el texto de la salida.' } }.GetNewClosure())
    $Window.Add_PreviewKeyDown({
        param($sender, $event)
        if (($event.KeyboardDevice.Modifiers -band [Windows.Input.ModifierKeys]::Control) -and $event.Key -eq 'Return' -and $state.Controls.Pages.SelectedItem -eq $state.Controls.NativeTab) {
            if (-not $state.Busy) { $state.Controls.ExecuteTask.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Button]::ClickEvent))) }; $event.Handled = $true
        }
        elseif (($event.KeyboardDevice.Modifiers -band [Windows.Input.ModifierKeys]::Alt) -and $event.SystemKey -eq 'V' -or (($event.KeyboardDevice.Modifiers -band [Windows.Input.ModifierKeys]::Control) -and $event.Key -eq 'V' -and $state.Controls.AttachmentsList.IsKeyboardFocusWithin)) {
            if (-not $state.Busy) { $state.Controls.PasteImage.RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Button]::ClickEvent))) }; $event.Handled = $true
        }
    }.GetNewClosure())
    $controls.CancelCommand.Add_Click({
        try {
            if ([Windows.MessageBox]::Show($state.Window, '¿Detener el comando en curso? Una tarea interrumpida no se reintenta.', 'Detener', 'YesNo', 'Warning', 'No') -eq 'Yes') { Stop-MaestroGuiCommand $state }
        }
        catch { Show-MaestroGuiError $state $_.Exception.Message }
    }.GetNewClosure())
    $Window.Add_Closing({ param($sender, $event); if ($state.Busy) { $event.Cancel = $true; $state.Controls.StatusText.Text = 'Hay un comando en curso. Espera su resultado o pulsa Detener antes de cerrar Maestro.' } }.GetNewClosure())
    $Window.Add_Closed({ $state.Timer.Stop() }.GetNewClosure())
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

function Invoke-MaestroGui([string]$EntryPoint, $InitialSettings = $null) {
    $window = New-MaestroGuiWindow
    $null = Set-MaestroGuiInitialSize $window
    $null = Connect-MaestroGui $window $EntryPoint $InitialSettings
    $window.Add_ContentRendered({ param($sender, $event); [void]$sender.FindName('OpenDocument').Focus() })
    [void]$window.ShowDialog()
}
