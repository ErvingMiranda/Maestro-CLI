# Regresion del arranque real: "maestro gui" desde el perfil instalado, "& maestro.ps1 gui" y -File.
# Cada arranque corre en un powershell.exe 5.1 STA propio con perfil, LOCALAPPDATA y UI_LOG temporales.
# La ventana abre minimizada, sin activarse ni aparecer en la barra de tareas: no hay entrada del escritorio,
# los clics son eventos Click reales de WPF lanzados con RaiseEvent dentro del bucle de ShowDialog.
. (Join-Path $PSScriptRoot 'TestSupport.ps1')
. (Join-Path $Root 'scripts\Maestro.Profile.ps1')
$temp = New-TestDirectory
$beforeEnv = @{}
foreach ($name in @('LOCALAPPDATA', 'MAESTRO_UI_LOG')) { $beforeEnv[$name] = [Environment]::GetEnvironmentVariable($name) }
$driver = @'
param([string]$Mode, [string]$Maestro, [string]$ProfilePath, [string]$ResultPath)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework
$app = New-Object Windows.Application
$app.ShutdownMode = 'OnExplicitShutdown'
$style = New-Object Windows.Style ([Windows.Window])
$style.Setters.Add((New-Object Windows.Setter ([Windows.Window]::ShowActivatedProperty), $false))
$style.Setters.Add((New-Object Windows.Setter ([Windows.Window]::ShowInTaskbarProperty), $false))
$style.Setters.Add((New-Object Windows.Setter ([Windows.Window]::WindowStateProperty), ([Windows.WindowState]::Minimized)))
$app.Resources.Add([Windows.Window], $style)
$steps = New-Object Collections.ArrayList
[Windows.EventManager]::RegisterClassHandler([Windows.Window], [Windows.FrameworkElement]::LoadedEvent, [Windows.RoutedEventHandler]({
    param($window)
    if ($steps.Count) { return }
    [void]$steps.Add(@{ Name = 'ventana cargada'; Ok = $true; Detail = '' })
    [void]$window.Dispatcher.BeginInvoke([Windows.Threading.DispatcherPriority]::ApplicationIdle, [Action]({
        $pages = $window.FindName('Pages')
        $step = {
            param([string]$Name, [scriptblock]$Act, [scriptblock]$Expect)
            $detail = ''
            try { & $Act; $null = $window.Dispatcher.Invoke([Windows.Threading.DispatcherPriority]::Background, [Action]{}) }
            catch { $detail = $_.Exception.Message }
            $ok = -not $detail -and [bool](& $Expect)
            if (-not $ok -and -not $detail) { $detail = 'seccion: ' + $pages.SelectedItem.Name }
            [void]$steps.Add(@{ Name = $Name; Ok = $ok; Detail = $detail })
        }
        $click = { param([string]$Control) $window.FindName($Control).RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Primitives.ButtonBase]::ClickEvent))) }
        try {
            & $step 'abre en Inicio' {} { $pages.SelectedItem.Name -eq 'HomeTab' }
            & $step 'Inicio -> Herramientas' { & $click 'GoTools' } { $pages.SelectedItem.Name -eq 'ToolsTab' }
            & $step 'Herramientas -> Tarea nativa' { & $click 'GoNative' } { $pages.SelectedItem.Name -eq 'NativeTab' }
            & $step 'Tarea nativa -> volver a Herramientas' { & $click 'BackToTools' } { $pages.SelectedItem.Name -eq 'ToolsTab' }
            & $step 'navegacion -> Inicio' { $window.FindName('HomeTab').IsSelected = $true } { $pages.SelectedItem.Name -eq 'HomeTab' }
            & $step 'Inicio -> Academia' { & $click 'GoAcademia' } { $pages.SelectedItem.Name -eq 'AcademiaTab' }
            & $step 'Academia -> demo con Asistencia plegada' {
                $academia = $window.FindName('AcademiaHost').Child
                $academia.FindName('ShowDemo').RaiseEvent((New-Object Windows.RoutedEventArgs ([Windows.Controls.Primitives.ButtonBase]::ClickEvent)))
            } {
                $academia = $window.FindName('AcademiaHost').Child
                $attendance = $academia.FindName('Attendance')
                $academia.FindName('Agenda').Visibility -eq 'Visible' -and
                $attendance -is [Windows.Controls.Expander] -and !$attendance.IsExpanded
            }
            & $step 'barra de estado muestra actividad' { & $click 'ToggleActivity' } { $window.FindName('ActivityPanel').Visibility -eq 'Visible' }
            & $step 'actividad se oculta' { & $click 'HideActivity' } { $window.FindName('ActivityPanel').Visibility -ne 'Visible' }
        }
        finally {
            ConvertTo-Json -InputObject @($steps) -Depth 3 | Set-Content -LiteralPath $ResultPath -Encoding UTF8
            $window.Close()
        }
    }.GetNewClosure()))
}.GetNewClosure()))
switch ($Mode) {
    'profile' { . $ProfilePath; maestro gui }
    'direct' { & $Maestro gui }
    'file' { . $Maestro gui }
}
exit $LASTEXITCODE
'@
try {
    $env:LOCALAPPDATA = Join-Path $temp 'app data'
    $env:MAESTRO_UI_LOG = Join-Path $temp 'ui.log'
    $maestro = Join-Path $Root 'scripts\maestro.ps1'
    $driverPath = Join-Path $temp 'driver.ps1'
    $profilePath = Join-Path $temp 'Microsoft.PowerShell_profile.ps1'
    [IO.File]::WriteAllText($driverPath, $driver, (New-Object Text.UTF8Encoding $true))
    # Mismo bloque que escribe install.ps1, en un perfil sintetico: el perfil real no se lee ni se toca.
    [IO.File]::WriteAllText($profilePath, (New-MaestroProfileBlock $maestro), (New-Object Text.UTF8Encoding $true))
    # profile: funcion "maestro" del perfil (& script). direct: & maestro.ps1. file: semantica de powershell -File (punto).
    foreach ($mode in @('profile', 'direct', 'file')) {
        $resultPath = Join-Path $temp "$mode.json"
        $info = New-Object Diagnostics.ProcessStartInfo 'powershell.exe'
        $info.Arguments = '-NoProfile -STA -ExecutionPolicy Bypass -File "{0}" -Mode {1} -Maestro "{2}" -ProfilePath "{3}" -ResultPath "{4}"' -f $driverPath, $mode, $maestro, $profilePath, $resultPath
        $info.UseShellExecute = $false; $info.CreateNoWindow = $true
        $info.RedirectStandardOutput = $true; $info.RedirectStandardError = $true
        $process = [Diagnostics.Process]::Start($info)
        $stdout = $process.StandardOutput.ReadToEndAsync(); $stderr = $process.StandardError.ReadToEndAsync()
        if (-not $process.WaitForExit(120000)) { $process.Kill(); Check "$mode termina" $false 'la ventana no se cerro en 120 s'; continue }
        $output = ($stdout.Result + $stderr.Result).Trim()
        if (-not (Test-Path -LiteralPath $resultPath)) { Check "$mode abre la ventana" $false "codigo $($process.ExitCode): $output"; continue }
        # Parentesis: ConvertFrom-Json de 5.1 emite el arreglo como un solo objeto.
        $steps = @((Get-Content -LiteralPath $resultPath -Raw -Encoding UTF8 | ConvertFrom-Json))
        foreach ($step in $steps) { Check "$mode $($step.Name)" ([bool]$step.Ok) $step.Detail }
        Check "$mode recorre todas las rutas" ($steps.Count -eq 10) "pasos: $($steps.Count)"
        Check "$mode sale con codigo 0" ($process.ExitCode -eq 0) "codigo $($process.ExitCode): $output"
    }
    # Los manejadores que la prueba no pulsa quedan cubiertos por construccion: ninguno usa GetNewClosure.
    $gui = [Management.Automation.Language.Parser]::ParseFile((Join-Path $Root 'scripts\Maestro.Gui.ps1'), [ref]$null, [ref]$null)
    $connect = $gui.Find({ $args[0] -is [Management.Automation.Language.FunctionDefinitionAst] -and $args[0].Name -eq 'Connect-MaestroGui' }, $true)
    $closures = @($connect.FindAll({ $args[0] -is [Management.Automation.Language.InvokeMemberExpressionAst] -and $args[0].Member.Value -eq 'GetNewClosure' }, $true))
    Check 'Connect-MaestroGui no registra manejadores con GetNewClosure' ($closures.Count -eq 0) (($closures | ForEach-Object { 'linea ' + $_.Extent.StartLineNumber }) -join ', ')
    Check 'ningun arranque abre apps externas' (-not (Test-Path -LiteralPath $env:MAESTRO_UI_LOG)) (Get-Content -LiteralPath $env:MAESTRO_UI_LOG -Raw -ErrorAction SilentlyContinue)
}
finally {
    foreach ($name in $beforeEnv.Keys) { [Environment]::SetEnvironmentVariable($name, $beforeEnv[$name]) }
    Remove-TestDirectory $temp
}
Complete-Tests
