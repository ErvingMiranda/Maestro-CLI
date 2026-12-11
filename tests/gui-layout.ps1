# Layout del visor: el documento manda. WPF real fuera de pantalla, visor real, core simulado.
. (Join-Path $PSScriptRoot 'TestSupport.ps1')
. (Join-Path $Root 'scripts\Maestro.Gui.ps1')
Add-Type -AssemblyName PresentationFramework
$temp = New-TestDirectory
$previousLocal = $env:LOCALAPPDATA
$env:LOCALAPPDATA = Join-Path $temp 'app data'
$window = $null
function Get-MaestroSettings { @{ Repo = $temp; RuntimePath = (Join-Path $temp 'runtime'); Driver = 'codex'; Reviewer = 'claude'; Reasoning = 'high'; TestCommand = ''; Subagents = 'disabled'; SubagentsPreferred = ''; SubagentsMaxParallel = 1; Version = 'fixture' } }
function Get-MaestroRunSummaries { @() }
function Set-LayoutSize([int]$W, [int]$H) {
    $window.Width = $W; $window.Height = $H
    foreach ($pass in 1..3) {
        $window.UpdateLayout()
        $null = $window.Dispatcher.Invoke([Windows.Threading.DispatcherPriority]::Background, [Action]{})
    }
}
function Send-Key([Windows.Input.Key]$Key) {
    $source = [Windows.PresentationSource]::FromVisual($window)
    $args = [Windows.Input.KeyEventArgs]::new([Windows.Input.Keyboard]::PrimaryDevice, $source, [Environment]::TickCount, $Key)
    $args.RoutedEvent = [Windows.Input.Keyboard]::PreviewKeyDownEvent
    $window.RaiseEvent($args)
}
function Get-DocumentShare { $state.Controls.DocumentHost.ActualHeight / $window.ActualHeight }
try {
    $doc = Join-Path $temp 'apuntes largos.md'
    Write-Utf8 $doc ("# Apuntes`n`n" + ((1..80 | ForEach-Object { "Párrafo $_ de ejemplo para leer con calma." }) -join "`n`n"))
    $window = New-MaestroGuiWindow
    $state = Connect-MaestroGui $window (Join-Path $temp 'core.ps1')
    $window.ShowActivated = $false; $window.ShowInTaskbar = $false; $window.WindowStartupLocation = 'Manual'
    $window.Left = -32000; $window.Top = -32000
    $window.Show()
    Set-LayoutSize 1920 1080

    Set-MaestroGuiActivity $state $true
    $state.Controls.OutputText.Text = 'historial previo de comandos'
    $shown = Show-MaestroGuiDocument $state $doc
    Set-LayoutSize 1920 1080
    $surface = $state.Controls.DocumentHost.Child
    Check 'abrir un documento pliega Actividad sin borrar su historial' (
        $shown -and $state.Controls.ActivityPanel.Visibility -eq 'Collapsed' -and $state.Controls.ActivityRow.Height.IsAuto -and
        $state.Controls.OutputText.Text -eq 'historial previo de comandos' -and $state.Controls.ToggleActivity.IsEnabled)
    $normal = Get-DocumentShare
    Check '1920x1080: el documento ocupa la mayor parte del alto' ($normal -ge 0.7) "doc=$([Math]::Round($normal, 3))"
    Check 'Ampliar es una acción visible en la barra del visor' (
        $state.Controls.ViewerExpand.IsVisible -and $state.Controls.ViewerExpandText.Text -eq 'Ampliar' -and
        [Windows.Automation.AutomationProperties]::GetName($state.Controls.ViewerExpand) -eq 'Ampliar documento')

    $state.Controls.ViewerExpand.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
    Set-LayoutSize 1920 1080
    $expanded = Get-DocumentShare
    Check '1920x1080 ampliado: sin navegación ni encabezado, el mismo documento crece' (
        $window.Resources['NavBarVisibility'] -eq 'Collapsed' -and $state.Controls.ViewerHeading.Visibility -eq 'Collapsed' -and
        $state.Controls.DocumentHost.Child -eq $surface -and $expanded -gt $normal -and $expanded -ge 0.82 -and
        $state.Controls.ViewerExpandText.Text -eq 'Restaurar') "doc=$([Math]::Round($expanded, 3))"

    Send-Key Escape
    Set-LayoutSize 1920 1080
    Check 'Esc restaura el tamaño normal y sigue en el mismo documento' (
        !$state.ViewerExpanded -and $window.Resources['NavBarVisibility'] -eq 'Visible' -and
        $state.Controls.Pages.SelectedItem -eq $state.Controls.ViewerTab -and $state.Controls.DocumentHost.Child -eq $surface)

    Send-Key F11
    $byKey = $state.ViewerExpanded
    $state.Controls.Pages.SelectedItem = $state.Controls.HomeTab
    $restored = !$state.ViewerExpanded -and $window.Resources['NavBarVisibility'] -eq 'Visible'
    $state.Controls.Pages.SelectedItem = $state.Controls.ViewerTab
    Check 'F11 amplía; cambiar de sección restaura la navegación y el documento sigue abierto' (
        $byKey -and $restored -and $state.Controls.DocumentHost.Child -eq $surface)

    Set-MaestroGuiActivity $state $true
    Send-Key F11
    Check 'ampliar pliega Actividad abierta y conserva su salida' (
        $state.Controls.ActivityPanel.Visibility -eq 'Collapsed' -and $state.Controls.OutputText.Text -eq 'historial previo de comandos')
    Send-Key F11

    Set-LayoutSize 480 360
    $smallNormal = $state.Controls.DocumentHost.ActualHeight
    $top = { param($e) $e.TranslatePoint([Windows.Point]::new(0, 0), $window).Y }
    Check '480x360: barra del visor en una fila, acciones secundarias en icono con nombre y título en la barra' (
        (& $top $state.Controls.ViewerExpand) -eq (& $top $state.Controls.ViewerExternal) -and
        (& $top $state.Controls.ViewerBack) -eq (& $top $state.Controls.ViewerChoose) -and
        $window.Resources['ViewerLabelVisibility'] -eq 'Collapsed' -and $state.Controls.ViewerExpandText.IsVisible -and
        [Windows.Automation.AutomationProperties]::GetName($state.Controls.ViewerExternal) -eq 'Abrir fuera de Maestro' -and
        $state.Controls.ViewerHeading.Visibility -eq 'Collapsed' -and $state.Controls.ViewerInlineTitle.IsVisible -and
        $state.Controls.ViewerInlineTitle.Text -eq 'apuntes largos.md' -and $smallNormal -ge 360 * 0.4
    ) "doc=$smallNormal"
    Send-Key F11
    Set-LayoutSize 480 360
    $smallExpanded = $state.Controls.DocumentHost.ActualHeight
    Check '480x360 ampliado: el documento gana alto útil sin desplazar la ventana' (
        $smallExpanded -gt $smallNormal * 1.4 -and $smallExpanded -ge 360 * 0.55 -and $state.Controls.RootScroll.ScrollableHeight -eq 0
    ) "normal=$smallNormal ampliado=$smallExpanded"
    Send-Key Escape
    Send-Key Escape
    Check 'con el visor normal, Esc sigue volviendo a la sección de origen' ($state.Controls.Pages.SelectedItem -ne $state.Controls.ViewerTab)

    # Actividad abierta a 1080p no roba la sección al encoger la ventana.
    $state.Controls.Pages.SelectedItem = $state.Controls.ToolsTab
    Set-LayoutSize 1920 1080
    Set-MaestroGuiActivity $state $true
    Set-LayoutSize 1920 1080
    $bigActivity = $state.Controls.ActivityPanel.ActualHeight
    Set-LayoutSize 480 360
    Check 'Actividad abierta en grande se limita al encoger a 480x360' (
        $bigActivity -ge 160 -and $state.Controls.ActivityRow.Height.Value -le 126 -and
        $state.Controls.Pages.ActualHeight -gt $state.Controls.ActivityPanel.ActualHeight
    ) "grande=$bigActivity fila=$($state.Controls.ActivityRow.Height.Value) pages=$($state.Controls.Pages.ActualHeight)"
    Set-MaestroGuiActivity $state $false

    # Contrato con el visor (Codex A): HTML y TeX traen sus propios controles; el genérico se oculta.
    function New-MaestroDocumentView([string]$Path) { $view = [Windows.Controls.TextBlock]::new(); $view.Text = $Path; $view }
    $external = foreach ($name in 'pagina.html', 'informe.tex', 'apuntes.md') {
        $file = Join-Path $temp $name; Write-Utf8 $file 'x'
        $null = Show-MaestroGuiDocument $state $file
        $state.Controls.ViewerExternal.Visibility
    }
    $state.Controls.Pages.SelectedItem = $state.Controls.ToolsTab
    $kept = $state.Controls.DocumentHost.Child
    $state.Controls.Pages.SelectedItem = $state.Controls.ViewerTab
    Check 'HTML y TeX ocultan Abrir fuera genérico; Markdown lo conserva; cambiar de sección conserva el documento' (
        ($external -join ',') -eq 'Collapsed,Collapsed,Visible' -and $state.Controls.DocumentHost.Child -eq $kept) ($external -join ',')
}
catch { $script:failed++; Write-Output "FAIL exception $_ $($_.ScriptStackTrace)" }
finally {
    if ($window) {
        if ($window.FindName('DocumentHost').Child -is [IDisposable]) { $window.FindName('DocumentHost').Child.Dispose() }
        $window.Close()
    }
    $env:LOCALAPPDATA = $previousLocal
    # El perfil de WebView2 del visor puede tardar en soltar sus archivos.
    foreach ($try in 1..20) { try { $ErrorActionPreference = 'Stop'; Remove-TestDirectory $temp; break } catch { Start-Sleep -Milliseconds 250 } }
}
Complete-Tests
