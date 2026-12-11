# Windows PowerShell 5.1 -STA. WPF real, almacén y transporte ficticios.
param([switch]$Navigator)
. (Join-Path $PSScriptRoot 'TestSupport.ps1')
$entry = Join-Path $Root 'scripts\Maestro.Academia.Gui.ps1'
if (-not (Test-Path -LiteralPath $entry -PathType Leaf)) {
    Check 'Academia exporta una vista WPF que se puede montar' $false 'Falta el script de la vista nativa.'
    Complete-Tests
}
. $entry
. (Join-Path $Root 'scripts\Maestro.Academia.Moodle.ps1')
. (Join-Path $Root 'scripts\Maestro.Gui.ps1')
$profileSite = [uri]'https://moodle.example.test/campus/webservice/rest/server.php'
$profileA = Get-MaestroAcademiaGuiProfile $profileSite 'estudiante-a'
$profileB = Get-MaestroAcademiaGuiProfile $profileSite 'estudiante-b'
Check 'delegación: el perfil local distingue cuentas y sesiones sin identidad' (
    $profileA -is [guid] -and $profileA -ne $profileB -and
    $profileA -eq (Get-MaestroAcademiaGuiProfile $profileSite 'estudiante-a') -and
    (Get-MaestroAcademiaGuiProfile $profileSite) -ne (Get-MaestroAcademiaGuiProfile $profileSite)
)
Add-Type -AssemblyName PresentationFramework, System.Net.Http, System.Web
Add-Type -Path (Join-Path $PSScriptRoot 'fixtures\FakeMoodleGuiHttp.cs') -ReferencedAssemblies System.Net.Http, System.Web
Add-Type -Path (Join-Path $Root 'scripts\Maestro.Academia.Credential.cs')
Add-Type -Path (Join-Path $PSScriptRoot 'fixtures\FakeMoodleTaskHttp.cs') -ReferencedAssemblies System.Net.Http, System.Web

function Invoke-Button($Button) {
    $Button.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Button]::ClickEvent))
}
function Invoke-Key($Control, [Windows.Input.Key]$Key, [switch]$Release) {
    $args = [Windows.Input.KeyEventArgs]::new([Windows.Input.Keyboard]::PrimaryDevice,
        [Windows.PresentationSource]::FromVisual($Control), [Environment]::TickCount, $Key)
    $args.RoutedEvent = if ($Release) { [Windows.Input.Keyboard]::KeyUpEvent } else { [Windows.Input.Keyboard]::KeyDownEvent }
    $Control.RaiseEvent($args)
}
function Press-Enter($Control) {
    if (!$Control.IsKeyboardFocused) { throw "Enter requiere foco en $($Control.Name)." }
    $key = [Windows.Input.KeyEventArgs]::new([Windows.Input.Keyboard]::PrimaryDevice,
        [Windows.PresentationSource]::FromVisual($Control), [Environment]::TickCount, [Windows.Input.Key]::Return)
    $key.RoutedEvent = [Windows.Input.Keyboard]::PreviewKeyDownEvent
    # WPF enruta la tecla desde el foco y resuelve el botón predeterminado.
    [void][Windows.Input.InputManager]::Current.ProcessInput($key)
}
function Pump-Dispatcher {
    $frame = [Windows.Threading.DispatcherFrame]::new()
    $callback = [Windows.Threading.DispatcherOperationCallback]{ param($f) $f.Continue = $false; return $null }
    [void][Windows.Threading.Dispatcher]::CurrentDispatcher.BeginInvoke([Windows.Threading.DispatcherPriority]::Background, $callback, $frame)
    [Windows.Threading.Dispatcher]::PushFrame($frame)
}
function Wait-Academia {
    $clock = [Diagnostics.Stopwatch]::StartNew()
    while ($controls.Loading.Visibility -eq 'Visible' -or
           ($controls.DetailBody -and $controls.DetailBody.Text -like 'Cargando la consigna*')) {
        if ($clock.Elapsed.TotalSeconds -gt 10) { throw 'La consulta simulada no terminó.' }
        Start-Sleep -Milliseconds 25
        Pump-Dispatcher
    }
}
function Show-Offscreen($Window) {
    $Window.ShowActivated = $false
    $Window.ShowInTaskbar = $false
    $Window.WindowStartupLocation = 'Manual'
    $Window.Left = $Window.Top = -32000
    $Window.Show()
    Pump-Dispatcher
}
function Get-AttendanceButtons($Element) {
    if ($Element -is [Windows.Controls.Button] -and $Element.Name -eq 'OpenAttendance' -and $Element.IsVisible) { $Element }
    for ($i = 0; $i -lt [Windows.Media.VisualTreeHelper]::GetChildrenCount($Element); $i++) {
        Get-AttendanceButtons ([Windows.Media.VisualTreeHelper]::GetChild($Element, $i))
    }
}
function Get-RenderedText($Element) {
    if ($Element -is [Windows.Controls.TextBlock] -or $Element -is [Windows.Controls.TextBox]) { $Element.Text }
    for ($i = 0; $i -lt [Windows.Media.VisualTreeHelper]::GetChildrenCount($Element); $i++) {
        Get-RenderedText ([Windows.Media.VisualTreeHelper]::GetChild($Element, $i))
    }
}

$memory = @{ Token = $null; Binding = ''; Reads = 0; Writes = 0; Handler = $null; Requests = 0; FailWrite = $false }
$mobile = @{ Token = $null; Binding = ''; Reads = 0; Writes = 0; Handler = $null }
$store = @{
    ReadBound = {
        param($Binding)
        $memory.Reads++
        if ($memory.Token -and $memory.Binding -ceq $Binding) { return $memory.Token.Copy() }
    }.GetNewClosure()
    Write = {
        param([securestring]$Token, [string]$Binding)
        if ($memory.FailWrite) { throw [FakeMoodleGuiHttp]::Token }
        if ($memory.Token) { $memory.Token.Dispose() }
        $memory.Writes++
        $memory.Token = $Token.Copy()
        $memory.Binding = $Binding
        return $true
    }.GetNewClosure()
    ReadMobile = {
        param($Binding)
        $mobile.Reads++
        if ($mobile.Token -and $mobile.Binding -ceq $Binding) { return $mobile.Token.Copy() }
    }.GetNewClosure()
    WriteMobile = {
        param([securestring]$Token, [string]$Binding)
        if ($mobile.Token) { $mobile.Token.Dispose() }
        $mobile.Writes++
        $mobile.Token = $Token.Copy()
        $mobile.Binding = $Binding
        return $true
    }.GetNewClosure()
}
$factory = {
    if ($mobile.Handler) {
        $handler = $mobile.Handler
        $mobile.Handler = $null
        return $handler
    }
    $memory.Requests++
    return $memory.Handler
}.GetNewClosure()
$secret = [FakeMoodleGuiHttp]::Token
$endpoint = [FakeMoodleGuiHttp]::Endpoint
$binding = Get-MaestroMoodleEndpointBinding (ConvertTo-MaestroMoodleEndpoint $endpoint)
$temp = New-TestDirectory
$previousLocation = [IO.Directory]::GetCurrentDirectory()
$window = $null
try {
    [IO.Directory]::SetCurrentDirectory($temp)
    Push-Location $temp
    $checks = @(& {
        $default = New-MaestroAcademiaView
        Check 'constructor sin argumentos devuelve solo un UIElement desconectado' (
            $default -is [Windows.UIElement] -and $default.FindName('Welcome').Visibility -eq 'Visible' -and
            $default.FindName('Agenda').Visibility -eq 'Collapsed')
        Invoke-Button ($default.FindName('OpenConnection'))
        Check 'Conectar Moodle abre el formulario principal de sitio, usuario y contraseña' (
            $default.FindName('Site') -is [Windows.Controls.TextBox] -and
            $default.FindName('Username') -is [Windows.Controls.TextBox] -and
            $default.FindName('Password') -is [Windows.Controls.PasswordBox] -and
            $default.FindName('DirectLogin').Visibility -eq 'Visible') 'Falta el flujo de inicio de sesión móvil.'

        $kept = Select-MaestroAcademiaGuiTasks @(
            [pscustomobject]@{ Id = 1; Timestamp = 0; State = 'Pending' }, [pscustomobject]@{ Id = 2; Timestamp = 0; State = 'Draft' },
            [pscustomobject]@{ Id = 3; Timestamp = 0; State = 'Submitted' }, [pscustomobject]@{ Id = 4; Timestamp = 0; State = 'Unknown' },
            [pscustomobject]@{ Id = 5; Timestamp = 1800000000; State = 'Submitted' })
        $undated = ConvertTo-MaestroAcademiaGuiRow ([pscustomobject]@{ Id = 1; Name = 'Sin fecha'; Timestamp = 0; State = 'Pending' }) ([datetime]'2026-04-21')
        Check 'tareas pendientes o en borrador sin fecha no se pierden y van al final' (
            (@($kept).Id -join ',') -eq '1,2,5' -and $undated.DateText -eq 'Sin fecha' -and $undated.Due -eq [datetime]::MaxValue -and $undated.Open
        ) (@($kept).Id -join ',')

        $view = New-MaestroAcademiaView -Today ([datetime]'2026-04-21') -CredentialStore $store -NewHttpHandler $factory
        $controls = @{}
        foreach ($name in @('Welcome', 'OpenConnection', 'ShowDemo', 'Connection', 'Endpoint', 'Token', 'Remember',
                'Site', 'Username', 'Password', 'Advanced', 'AdvancedLogin', 'DirectLogin',
                'Consult', 'Status', 'Loading', 'Back', 'Agenda', 'AgendaSummary', 'TaskList', 'EmptyTasks', 'DetailContent', 'DetailTitle',
                'DetailBody', 'DetailAttachments', 'DetailNoAttachments', 'DetailStateNote', 'DownloadAction', 'PrepareAction', 'DelegateAction',
                'ActionsHelp', 'Attendance', 'DetailPane')) {
            $controls[$name] = $view.FindName($name)
        }

        # Usa el diccionario real del anfitrión sin conectar sus comandos ni cargar preferencias personales.
        $reader = [Xml.XmlReader]::Create((Join-Path $Root 'scripts\Maestro.Gui.xaml'))
        try { $window = [Windows.Markup.XamlReader]::Load($reader) }
        finally { $reader.Dispose() }
        try {
            $window.Width = 480
            $window.Height = 360
            $hostSlot = [Windows.Controls.ContentControl]::new()
            $window.Content = $hostSlot
            $hostSlot.Content = $view
            $null = Set-MaestroGuiTheme $window 'light'
            Show-Offscreen $window
            $submissions = @{ Count = 0 }
            $controls.Consult.Add_Click({ $submissions.Count++ }.GetNewClosure())

            Check 'montaje a 480x360 parte desconectado y no toca credenciales ni transporte' (
                $view.IsLoaded -and $hostSlot.Content -eq $view -and $view.ActualWidth -le 480 -and $view.ActualHeight -le 360 -and
                $controls.Status.Text -match 'Sin conexión' -and $memory.Reads -eq 0 -and $memory.Requests -eq 0)

            [void]$controls.OpenConnection.Focus()
            $next = [Windows.Input.TraversalRequest]::new([Windows.Input.FocusNavigationDirection]::Next)
            $previous = [Windows.Input.TraversalRequest]::new([Windows.Input.FocusNavigationDirection]::Previous)
            $toDemo = $controls.OpenConnection.MoveFocus($next) -and $controls.ShowDemo.IsKeyboardFocused
            Check 'Tab alcanza Demo y Mayús+Tab vuelve a Conectar Moodle' (
                $toDemo -and $controls.ShowDemo.MoveFocus($previous) -and $controls.OpenConnection.IsKeyboardFocused)

            [void]$controls.ShowDemo.Focus()
            Invoke-Key $controls.ShowDemo Enter
            $window.UpdateLayout()
            $rows = @($controls.TaskList.Items)
            Check 'Demo explícita ordena lo que toca hacer por vencimiento y deja lo entregado al final' (
                $controls.Agenda.Visibility -eq 'Visible' -and $controls.Status.Text -match 'Datos ficticios' -and
                $rows.Count -eq 5 -and $rows[0].DateText -eq 'Hoy, 17:00' -and $rows[0].IsToday -and $rows[2].DateText -match '^Mañana' -and
                ($rows.Status -join ',') -eq 'pending,ready,pending,pending,submitted' -and
                $controls.AgendaSummary.Text -eq '4 por hacer · la próxima vence hoy, 17:00' -and
                $view.ExtentHeight -gt $view.ViewportHeight -and $view.ScrollableWidth -eq 0 -and $memory.Requests -eq 0 -and $memory.Reads -eq 0
            ) (($rows | ForEach-Object { "$($_.DateText)/$($_.Status)" }) -join ' ; ')
            Check 'el detalle muestra consigna clara, adjuntos y tres acciones separadas que no fingen estar conectadas' (
                $controls.TaskList.SelectedIndex -eq 0 -and $controls.DetailContent.IsVisible -and $controls.DetailTitle.Text -eq 'Práctica de paquetes' -and
                $controls.DetailBody.IsReadOnly -and $controls.DetailBody.Text -match 'saludo de tres vías' -and
                @($controls.DetailAttachments.ItemsSource).Count -eq 2 -and @($controls.DetailAttachments.ItemsSource)[1].Size -eq '1.2 MB' -and
                !$controls.DownloadAction.IsEnabled -and !$controls.PrepareAction.IsEnabled -and $controls.DelegateAction.IsEnabled -and
                $controls.ActionsHelp.Text -match 'necesitan una sesión')
            Check 'lista para revisar y entregada se distinguen con texto, no solo color' (
                $rows[1].StateText -eq 'Lista para revisar' -and $rows[4].StateText -match 'Entregada' -and
                ($controls.TaskList.SelectedIndex = 1) -and $controls.DetailStateNote.Text -match 'borrador' -and
                ($controls.TaskList.SelectedIndex = 4) -and $controls.DetailStateNote.Text -match 'Ya está entregada' -and
                $controls.DetailNoAttachments.Text -eq 'Esta tarea no tiene adjuntos.' -and $rows[0].Speech -match 'vence hoy, 17:00, Pendiente')
            $controls.TaskList.SelectedIndex = 0
            Check 'Asistencia inicia plegada y muestra solo su rótulo' (
                $controls.Attendance.IsVisible -and !$controls.Attendance.IsExpanded -and
                !(($view.FindName('AttendanceUnavailable')).IsVisible))
            $header = $controls.Attendance.Template.FindName('HeaderSite', $controls.Attendance)
            [void]$header.Focus()
            Invoke-Key $header Space
            Invoke-Key $header Space -Release
            Check 'Espacio abre Asistencia desde el encabezado con foco' ($controls.Attendance.IsExpanded)
            $window.UpdateLayout()
            $attendanceText = @(Get-RenderedText $controls.Attendance)
            Check 'Demo muestra ausencia de asistencia sin inventar registros ni ceros' (
                $attendanceText -contains 'Asistencia no disponible mediante la conexión actual.' -and
                !$view.FindName('AttendanceCourseChoice').IsEnabled -and
                $view.FindName('AttendanceCourseChoice').Items.Count -eq 0 -and
                !$view.FindName('AttendanceSelection').Content) ($attendanceText -join ' | ')
            $controls.Attendance.IsExpanded = $false
            [void]$view.Focus()
            Press-Enter $view
            Check 'Enter en la agenda demo no acciona el formulario oculto' (
                $controls.Agenda.IsVisible -and $submissions.Count -eq 0)
            Check 'a 480x360 el detalle baja bajo la lista sin desplazamiento horizontal' (
                [Windows.Controls.Grid]::GetRow($controls.DetailPane) -eq 1 -and [Windows.Controls.Grid]::GetColumn($controls.DetailPane) -eq 0 -and $view.ScrollableWidth -eq 0)

            Invoke-Key $view PageDown
            Pump-Dispatcher
            $paged = $view.VerticalOffset -gt 0
            $agendaMoved = $view.MoveFocus($next)
            $firstStop = [Windows.Input.Keyboard]::FocusedElement
            $stops = @(foreach ($i in 1..6) { if (!$controls.Back.IsKeyboardFocused) { [void][Windows.Input.Keyboard]::FocusedElement.MoveFocus($next); [Windows.Input.Keyboard]::FocusedElement.GetType().Name } })
            Check 'Re Pág desplaza la agenda; Tab entra en la lista, pasa por la consigna y alcanza Volver en una ventana pequeña' (
                $paged -and $agendaMoved -and $firstStop -is [Windows.Controls.ListBoxItem] -and $stops -contains 'TextBox' -and
                $stops -contains 'ToggleButton' -and $controls.Back.IsKeyboardFocused
            ) "MoveFocus=$agendaMoved primero=$($firstStop.GetType().Name) paradas=$($stops -join ',') offset=$($view.VerticalOffset)"
            Invoke-Button $controls.Back
            Check 'Volver restaura el foco a Conectar' ($controls.OpenConnection.IsKeyboardFocused)

            Invoke-Key $controls.OpenConnection Enter
            Pump-Dispatcher
            Check 'el modo normal oculta el token y enfoca la URL del sitio' (
                $controls.DirectLogin.IsVisible -and !$controls.AdvancedLogin.IsVisible -and $controls.Site.IsKeyboardFocused)
            [void]$controls.Back.Focus()
            $backLabel = $controls.Back.Content
            Press-Enter $controls.Back
            Check 'Volver a Academia indica el destino y devuelve el foco a Conectar Moodle' (
                $backLabel -eq '_Volver a Academia' -and $controls.Welcome.IsVisible -and
                $controls.OpenConnection.IsKeyboardFocused -and $submissions.Count -eq 0)
            Press-Enter $controls.OpenConnection
            Check 'Enter vuelve a abrir el formulario con foco en Sitio' (
                $controls.Connection.IsVisible -and $controls.Site.IsKeyboardFocused)
            $controls.Advanced.IsChecked = $true
            $light = $controls.Token.Background
            $null = Set-MaestroGuiTheme $window 'dark'
            Pump-Dispatcher
            Check 'campo nativo oculto hereda tema dinámico y tiene ayuda accesible' (
                $controls.Token -is [Windows.Controls.PasswordBox] -and $null -ne $light -and
                $controls.Token.Background -eq $window.Resources['SurfaceBrush'] -and
                ([Windows.SystemParameters]::HighContrast -or $light -ne $controls.Token.Background) -and
                [Windows.Automation.AutomationProperties]::GetHelpText($controls.Token) -match 'contraseña institucional')

            $endpointFocused = $controls.Endpoint.IsKeyboardFocused
            $tabTargets = @('Token', 'Remember', 'Consult', 'Advanced', 'Back')
            $visited = @(foreach ($name in $tabTargets) {
                $current = [Windows.Input.Keyboard]::FocusedElement
                if ($current.MoveFocus($next) -and $controls[$name].IsKeyboardFocused) { $name }
            })
            Check 'orden de Tab del formulario desde el endpoint hasta Volver' (
                $endpointFocused -and ($visited -join ',') -eq ($tabTargets -join ','))

            $controls.Endpoint.Text = $endpoint + '?consulta=fixture'
            $controls.Token.Password = $secret
            [void]$controls.Endpoint.Focus()
            Press-Enter $controls.Endpoint
            Wait-Academia
            Check 'endpoint inválido se rechaza antes de leer, guardar o enviar el token' (
                $controls.Status.Text -match 'endpoint HTTPS oficial' -and $controls.Token.SecurePassword.Length -eq 0 -and
                $memory.Reads -eq 0 -and $memory.Requests -eq 0 -and $memory.Writes -eq 0)

            $controls.Endpoint.Text = $endpoint
            $controls.Token.Password = $secret
            [void]$controls.Token.Focus()
            $controls.Token.SelectAll()
            $peer = [Windows.Automation.Peers.PasswordBoxAutomationPeer]::new($controls.Token)
            Check 'campo de token marcado como contraseña en UI Automation y bloquea copiar y cortar' (
                $peer.IsPassword() -and
                -not [Windows.Input.ApplicationCommands]::Copy.CanExecute($null, $controls.Token) -and
                -not [Windows.Input.ApplicationCommands]::Cut.CanExecute($null, $controls.Token))

            $memory.Handler = [FakeMoodleGuiHttp]::new()
            Press-Enter $controls.Token
            Check 'consulta muestra carga y vacía el PasswordBox antes de recibir la respuesta' (
                $controls.Loading.Visibility -eq 'Visible' -and !$controls.Consult.IsVisible -and
                $controls.Token.SecurePassword.Length -eq 0)
            $started = $submissions.Count
            Press-Enter $view
            Check 'otro Enter durante la carga no acciona Consultar agenda' (
                $controls.Loading.IsVisible -and $submissions.Count -eq $started)
            Wait-Academia
            $window.UpdateLayout()
            Press-Enter $view
            Check 'Enter en la agenda conectada no inicia otra consulta y Volver sigue disponible' (
                $controls.Agenda.IsVisible -and $submissions.Count -eq $started -and
                $controls.Back.IsVisible -and $controls.Back.Content -eq '_Volver')
            $today = $controls.TaskList.Items[0]
            $upcoming = $controls.TaskList.Items[1]
            Check 'agenda sin estado, consigna ni adjuntos lo dice en vez de inventarlos' (
                $controls.DetailBody.Text -eq 'Esta tarea no tiene una consigna escrita.' -and
                $controls.DetailNoAttachments.Text -eq 'Esta tarea no tiene adjuntos.' -and
                $controls.DetailStateNote.Text -match 'no habilita la consulta del estado' -and $null -eq $today.StateText
            ) "$($controls.DetailBody.Text) | $($controls.DetailNoAttachments.Text) | $($controls.DetailStateNote.Text) | $($today.StateText)"
            Check 'Moodle muestra campos estructurados y fechas locales con token reflejado oculto y sin guardar por defecto' (
                $controls.Status.Text -eq 'Agenda de Moodle' -and $memory.Handler.Requests -eq 4 -and $memory.Writes -eq 0 -and
                $controls.TaskList.Items.Count -eq 2 -and $today.IsToday -and !$upcoming.IsToday -and
                $today.Title -eq 'Práctica' -and $today.Course -eq 'Redes [oculto]' -and $today.DateText -match '16:00' -and
                $upcoming.Title -eq 'Informe [oculto]' -and $upcoming.DateText -match '17:00' -and
                (Get-RenderedText $view) -contains 'Redes [oculto]'
            ) "h=$($memory.Handler.Requests) m=$($memory.Requests)"

            Invoke-Button $controls.Back
            Invoke-Button $controls.OpenConnection
            $controls.Advanced.IsChecked = $true
            $controls.Token.Password = $secret
            $controls.Remember.IsChecked = $true
            $memory.Handler = [FakeMoodleGuiHttp]::new()
            $memory.Handler.Scenario = 'empty'
            Invoke-Button $controls.Consult
            Wait-Academia
            Check 'respuesta vacía identifica las dos secciones y solo recuerda por consentimiento para el endpoint exacto' (
                $controls.EmptyTasks.IsVisible -and $controls.AgendaSummary.Text -eq 'Nada pendiente por ahora.' -and
                $controls.Status.Text -match 'Token guardado' -and $memory.Writes -eq 1 -and $memory.Binding -ceq $binding)

            Invoke-Button $controls.Back
            Invoke-Button $controls.OpenConnection
            $controls.Advanced.IsChecked = $true
            $controls.Endpoint.Text = $endpoint.Replace('/campus/', '/otro/')
            Invoke-Button $controls.Consult
            Wait-Academia
            Check 'otra ruta del mismo origen no recupera ni envía un token guardado' (
                $controls.Status.Text -match 'No hay un token guardado' -and $memory.Requests -eq 3 -and $memory.Reads -eq 1) "m=$($memory.Requests) r=$($memory.Reads)"

            $controls.Endpoint.Text = $endpoint
            $memory.Handler = [FakeMoodleGuiHttp]::new()
            [void]$controls.Endpoint.Focus()
            Press-Enter $controls.Endpoint
            Wait-Academia
            Check 'Enter desde el endpoint usa el token guardado dejando vacío el campo' (
                $controls.Agenda.IsVisible -and $memory.Handler.Requests -eq 4 -and $memory.Reads -eq 2 -and $memory.Writes -eq 1) "h=$($memory.Handler.Requests)"

            Invoke-Button $controls.Back
            Invoke-Button $controls.OpenConnection
            $controls.Advanced.IsChecked = $true
            foreach ($scenario in @('redirect', 'error')) {
                $controls.Token.Password = $secret
                $controls.Remember.IsChecked = $true
                $memory.Handler = [FakeMoodleGuiHttp]::new()
                $memory.Handler.Scenario = $scenario
                Invoke-Button $controls.Consult
                Wait-Academia
                Check "fallo $scenario da un mensaje saneado y no sobrescribe el registro" (
                    $controls.Status.Text -match '^No se pudo consultar Moodle' -and $controls.Connection.IsVisible -and
                    !$controls.Agenda.IsVisible -and $memory.Handler.Requests -eq 1 -and $memory.Writes -eq 1 -and
                    $controls.Token.SecurePassword.Length -eq 0 -and !$controls.Status.Text.Contains($secret))
            }

            $controls.Token.Password = $secret
            $memory.Handler = [FakeMoodleGuiHttp]::new()
            $memory.FailWrite = $true
            Invoke-Button $controls.Consult
            Wait-Academia
            Check 'fallo de guardado conserva la consulta exitosa y muestra aviso saneado' (
                $controls.Agenda.IsVisible -and $controls.Status.Text -match 'Windows no pudo guardar' -and
                !$controls.Status.Text.Contains($secret) -and $memory.Writes -eq 1)

            Invoke-Button $controls.Back
            Invoke-Button $controls.OpenConnection
            $controls.Advanced.IsChecked = $true
            $controls.Token.Password = $secret
            $hostSlot.Content = $null
            Pump-Dispatcher
            $hostSlot.Content = $view
            Pump-Dispatcher
            Check 'desmontar y volver a montar limpia el token escrito y recupera una vista operable' (
                $view.IsLoaded -and $controls.Connection.IsVisible -and $controls.Token.SecurePassword.Length -eq 0)

            $controls.Advanced.IsChecked = $false
            $controls.Site.Text = [FakeMoodleGuiHttp]::Site.TrimEnd('/')
            $controls.Username.Text = [FakeMoodleGuiHttp]::Username
            $controls.Password.Password = [FakeMoodleGuiHttp]::Password
            $login = $mobile.Handler = [FakeMoodleGuiHttp]::new()
            $memory.Handler = [FakeMoodleGuiHttp]::new()
            $memory.Handler.Scenario = 'mobile'
            $passwordPeer = [Windows.Automation.Peers.PasswordBoxAutomationPeer]::new($controls.Password)
            Check 'la contraseña de cuenta usa un PasswordBox protegido' ($passwordPeer.IsPassword())
            [void]$controls.Password.Focus()
            Press-Enter $controls.Password
            Check 'inicio móvil limpia el PasswordBox antes de hacer la consulta' (
                $controls.Loading.IsVisible -and $controls.Password.SecurePassword.Length -eq 0)
            Wait-Academia
            Check 'formulario normal verifica Moodle, intercambia la contraseña y muestra la agenda sin persistir por defecto' (
                $controls.Agenda.IsVisible -and $login.Requests -eq 2 -and $login.PasswordPosts -eq 1 -and
                $memory.Handler.Requests -eq 4 -and $mobile.Reads -eq 0 -and $mobile.Writes -eq 0 -and
                $controls.TaskList.Items[0].Title -eq 'Práctica [oculto] [oculto]' -and
                $controls.TaskList.Items[0].Course -eq 'Redes [oculto]'
            ) "l=$($login.Requests) h=$($memory.Handler.Requests) t=$($controls.TaskList.Items[0].Title)"

            Invoke-Button $controls.Back
            Invoke-Button $controls.OpenConnection
            $controls.Remember.IsChecked = $true
            $requests = $memory.Requests
            $user = $controls.Username.Text
            $siteUrl = $controls.Site.Text
            $controls.Site.Text = $siteUrl.Replace('https:', 'http:')
            $controls.Password.Password = [FakeMoodleGuiHttp]::Password
            $login = $mobile.Handler = [FakeMoodleGuiHttp]::new()
            Invoke-Button $controls.Consult
            Wait-Academia
            Check 'una URL sin HTTPS falla antes de enviar credenciales o leer el almacén' (
                $controls.Status.Text -match 'URL HTTPS oficial' -and $login.Requests -eq 0 -and $mobile.Reads -eq 0)
            $controls.Site.Text = $siteUrl

            foreach ($case in @(
                @{ Name = 'sso'; Text = 'navegador o SSO'; Posts = 0 }
                @{ Name = 'embedded'; Text = 'navegador o SSO'; Posts = 0 }
                @{ Name = 'hidden-login'; Text = 'navegador o SSO'; Posts = 0 }
                @{ Name = 'disabled'; Text = 'no tiene habilitado el servicio móvil'; Posts = 0 }
                @{ Name = 'canonical-mismatch'; Text = 'URL del sitio informado por Moodle es distinta'; Posts = 0 }
                @{ Name = 'config-redirect'; Text = 'intentó redirigir'; Posts = 0 }
                @{ Name = 'login-redirect'; Text = 'intentó redirigir'; Posts = 1 }
                @{ Name = 'invalidlogin'; Text = 'rechazó el usuario o la contraseña'; Posts = 1 }
                @{ Name = 'denied'; Text = 'denegó el inicio de sesión'; Posts = 1 }
                @{ Name = 'invalid-response'; Text = 'no devolvió una sesión móvil válida'; Posts = 1 }
                @{ Name = 'login-error'; Text = 'No se pudo verificar la conexión HTTPS'; Posts = 1 }
            )) {
                $controls.Password.Password = [FakeMoodleGuiHttp]::Password
                $login = $mobile.Handler = [FakeMoodleGuiHttp]::new()
                $login.Scenario = $case.Name
                Invoke-Button $controls.Consult
                Wait-Academia
                Check "inicio móvil $($case.Name) termina con mensaje seguro y sin consultar agenda ni recordar sesión" (
                    $controls.Status.Text -match $case.Text -and $controls.Connection.IsVisible -and
                    $login.Requests -eq (1 + $case.Posts) -and $login.PasswordPosts -eq $case.Posts -and
                    $memory.Requests -eq $requests -and $mobile.Writes -eq 0 -and
                    $controls.Password.SecurePassword.Length -eq 0
                ) $controls.Status.Text
            }

            $controls.Password.Password = [FakeMoodleGuiHttp]::Password
            $mobile.Handler = [FakeMoodleGuiHttp]::new()
            $memory.Handler = [FakeMoodleGuiHttp]::new()
            $memory.Handler.Scenario = 'redirect'
            Invoke-Button $controls.Consult
            Wait-Academia
            Check 'si falla la agenda tras autenticarse, no se guarda la sesión' (
                $controls.Status.Text -match 'No se pudo cargar la agenda' -and $mobile.Writes -eq 0)

            $controls.Password.Password = [FakeMoodleGuiHttp]::Password
            $mobile.Handler = [FakeMoodleGuiHttp]::new()
            $memory.Handler = [FakeMoodleGuiHttp]::new()
            Invoke-Button $controls.Consult
            Wait-Academia
            $mobileBinding = Get-MaestroMoodleEndpointBinding ([uri]$endpoint) $user
            $stored = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($mobile.Token)
            try { $savedToken = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($stored) -ceq $secret }
            finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($stored) }
            Check 'recordar guarda solo el token público para el sitio, la ruta y la cuenta seleccionados' (
                $controls.Status.Text -match 'Sesión guardada' -and $savedToken -and $mobile.Writes -eq 1 -and
                $mobile.Binding -ceq $mobileBinding -and $memory.Binding -ceq $binding)

            Invoke-Button $controls.Back
            Invoke-Button $controls.OpenConnection
            $requests = $memory.Requests
            $login = $mobile.Handler = [FakeMoodleGuiHttp]::new()
            $controls.Username.Text = 'otra-cuenta'
            Invoke-Button $controls.Consult
            Wait-Academia
            $otherAccount = $controls.Status.Text -match 'No hay una sesión guardada'
            $controls.Username.Text = $user
            $controls.Site.Text = $siteUrl.Replace('/campus', '/otro')
            Invoke-Button $controls.Consult
            Wait-Academia
            $otherSite = $controls.Status.Text -match 'No hay una sesión guardada'
            Check 'ni otra cuenta ni otra ruta reutilizan la sesión guardada' (
                $otherAccount -and $otherSite -and $memory.Requests -eq $requests -and $login.Requests -eq 0)
            $controls.Site.Text = $siteUrl
            $memory.Handler = [FakeMoodleGuiHttp]::new()
            [void]$controls.Username.Focus()
            Press-Enter $controls.Username
            Wait-Academia
            Check 'el mismo sitio y usuario reutiliza el token sin volver a enviar contraseña' (
                $controls.Agenda.IsVisible -and $login.Requests -eq 1 -and $login.PasswordPosts -eq 0 -and
                $memory.Handler.Requests -eq 4 -and $mobile.Writes -eq 1) "l=$($login.Requests) h=$($memory.Handler.Requests)"
            Get-RenderedText $view | ForEach-Object {
                if ($_ -match 'fixture\+&|contraseña\+&|private\+&') { $_ }
            }

            # Servicio de tareas (fixture del backend): detalle, descarga y entrega con confirmación en el hilo WPF.
            $taskFiles = New-TestDirectory
            $tasks = @{ Fake = [FakeMoodleTaskHttp]::new(); Prompts = [Collections.ArrayList]::new(); Answer = $false
                Folder = (New-Item -ItemType Directory (Join-Path $taskFiles 'adjuntos')).FullName; File = Join-Path $taskFiles 'informe.txt' }
            [IO.File]::WriteAllText($tasks.File, 'fixture work')
            $taskView = New-MaestroAcademiaView -Today ([datetime]'2026-04-21') -CredentialStore $store -NewHttpHandler { $tasks.Fake }.GetNewClosure() `
                -ConfirmAction { param($Prompt) [void]$tasks.Prompts.Add($Prompt); $tasks.Fake.Confirmed = $tasks.Answer; $tasks.Answer }.GetNewClosure() `
                -PickFolder { $tasks.Folder }.GetNewClosure() -PickFile { $tasks.File }.GetNewClosure() -PickSaveFile { $tasks.PickSave }.GetNewClosure() `
                -PickDownloadFile { param($Name)
                    $tasks.SuggestedName = $Name
                    if ($tasks.SwitchTask) { $tasks.List.SelectedItem = $tasks.List.Items | Where-Object Title -eq 'Tarea dos' }
                    $tasks.DownloadPath
                }.GetNewClosure() `
                -OpenActivity { param($Url) $tasks.Opened = $Url }.GetNewClosure()
            $hostSlot.Content = $taskView
            $controls = @{}
            foreach ($name in @('OpenConnection', 'Advanced', 'Endpoint', 'Token', 'Consult', 'Status', 'Loading', 'Connection', 'TaskList',
                    'DetailBody', 'DetailAttachments', 'DownloadAction', 'PrepareAction', 'SubmitAction', 'DelegateAction',
                    'ActionsHelp', 'OpenActivityAction', 'Back', 'Submission', 'SubmissionText', 'SubmissionHeading', 'SubmissionFiles',
                    'Attendance', 'AttendanceScroll', 'AttendanceCourseChoice', 'AttendanceSelection')) {
                $controls[$name] = $taskView.FindName($name)
            }
            $tasks.List = $controls.TaskList
            Invoke-Button $controls.OpenConnection
            $controls.Advanced.IsChecked = $true
            $controls.Endpoint.Text = 'https://moodle.example.test/campus/webservice/rest/server.php'
            $controls.Token.Password = [FakeMoodleTaskHttp]::Token
            $tasks.Fake.AttendanceScenario = 'many'
            Invoke-Button $controls.Consult
            Wait-Academia
            $window.UpdateLayout()
            $task = $controls.TaskList.Items[0]
            Check 'tareas: lista con estado y detalle con consigna saneada, adjuntos y acciones habilitadas' (
                $controls.TaskList.Items.Count -ge 1 -and $task.Title -eq 'Tarea uno' -and $task.Course -eq 'Curso & equipo' -and
                $task.StateText -eq 'Pendiente' -and $controls.DetailBody.Text -match 'Lee la guía' -and
                (@($controls.DetailAttachments.ItemsSource).Name -contains 'guia.pdf') -and
                $controls.DownloadAction.IsEnabled -and $controls.PrepareAction.IsEnabled -and
                !$controls.SubmitAction.IsVisible -and $controls.DelegateAction.IsEnabled
            ) "$($controls.Status.Text) | $($controls.TaskList.Items.Count) | $($controls.DetailBody.Text)"
            $choice = $controls.AttendanceCourseChoice
            Check 'WPF: Asistencia plegada, 24 opciones y ninguna selección inicial' (
                !$controls.Submission.IsVisible -and !$controls.Attendance.IsExpanded -and !$choice.IsVisible -and
                $choice.Items.Count -eq 24 -and $choice.SelectedIndex -eq -1 -and !$controls.AttendanceSelection.Content)
            $controls.Attendance.IsExpanded = $true
            $window.UpdateLayout()
            $courseText = @(Get-RenderedText $controls.Attendance)
            $peer = [Windows.Automation.Peers.ComboBoxAutomationPeer]::new($choice)
            Check 'WPF: selector Curso accesible con marcador y sin exponer el listado' (
                $peer.GetName() -ceq 'Curso' -and $peer.GetHelpText() -ceq 'Selecciona un curso' -and
                !$choice.IsDropDownOpen -and $courseText -contains 'Selecciona un curso' -and
                @($courseText -like 'Curso | Código *').Count -eq 0 -and !$controls.AttendanceScroll.IsVisible)
            [void]$choice.Focus()
            Invoke-Key $choice Home
            $window.UpdateLayout()
            $courseText = @(Get-RenderedText $controls.Attendance)
            $links = @(Get-AttendanceButtons $controls.AttendanceSelection)
            Check 'WPF: solo el curso elegido, con actividades separadas y sin recuentos móviles' (
                $choice.IsKeyboardFocused -and $choice.SelectedIndex -eq 0 -and
                @($courseText -eq 'Registro | Laboratorio').Count -eq 2 -and $courseText -contains 'Registro práctico' -and
                @($courseText -like 'Recuento personal hasta hoy no disponible.*').Count -eq 1 -and
                ($courseText -join ' ') -notmatch '\b(26|31|Puntuación|Descripción|Observaciones)\b' -and
                @($courseText -like 'Curso | Código *').Count -eq 1 -and
                $links.Count -eq 3 -and $taskView.ScrollableWidth -eq 0 -and $controls.AttendanceScroll.ActualHeight -le 220
            ) ($courseText -join ' | ')
            if ($links.Count -eq 3) {
                Invoke-Button $links[1]
                Check 'WPF: solicita abrir solo la ruta estudiantil y el ID del módulo elegido' (
                    $links[1].Focusable -and
                    $tasks.Opened -ceq 'https://moodle.example.test/campus/mod/attendance/view.php?id=100'
                ) "abierto=$($tasks.Opened), disponible=$($links[1].Focusable), estado=$($controls.Status.Text)"
                Invoke-Button $links[2]
                Check 'WPF: reconstruye el enlace oficial aunque Moodle envíe otro origen' (
                    $tasks.Opened -ceq 'https://moodle.example.test/campus/mod/attendance/view.php?id=101') $tasks.Opened
            }
            $visited = @($choice.SelectedIndex; foreach ($i in 1..23) {
                Invoke-Key $choice Down
                $choice.SelectedIndex
            })
            $window.UpdateLayout()
            Check 'WPF: flechas recorren los 24 cursos y el último limpia las actividades anteriores' (
                ($visited -join ',') -ceq ((0..23) -join ',') -and !$choice.IsDropDownOpen -and
                @(Get-RenderedText $controls.AttendanceSelection) -contains 'Sin actividades de asistencia visibles.' -and
                @(Get-AttendanceButtons $controls.AttendanceSelection).Count -eq 0)
            $tasks.Opened = $null
            if ($links.Count -eq 3) { Invoke-Button $links[1] }
            Check 'WPF: una actividad del curso anterior ya no abre el navegador' (!$tasks.Opened)
            Invoke-Key $choice Home
            foreach ($theme in 'light', 'dark') {
                $null = Set-MaestroGuiTheme $window $theme
                $window.UpdateLayout()
                $links = @(Get-AttendanceButtons $controls.AttendanceSelection)
                Check "WPF: selector y acciones siguen la paleta $theme a 480 × 360" (
                    $links.Count -eq 3 -and $choice.Foreground -eq $window.Resources['TextBrush'] -and
                    $choice.Background -eq $window.Resources['SurfaceBrush'] -and
                    $links[0].Foreground -eq $window.Resources['LinkBrush'] -and
                    $controls.Attendance.Foreground -eq $window.Resources['LinkBrush'] -and $taskView.ScrollableWidth -eq 0)
            }
            $controls.Attendance.IsExpanded = $false

            # Delegar: modo preparación local con estado aislado; nunca lanza Orca ni toca Moodle.
            $previousLocal = $env:LOCALAPPDATA
            $env:LOCALAPPDATA = (New-Item -ItemType Directory (Join-Path $taskFiles 'local')).FullName
            try {
                $brief = Join-Path $taskFiles 'encargo.md'
                $tasks.PickSave = $brief
                $uploads = $tasks.Fake.Uploads + $tasks.Fake.Saves + $tasks.Fake.Submits
                Invoke-Button $controls.DelegateAction
                Wait-Academia
                $stateFiles = @(Get-ChildItem -LiteralPath (Join-Path $env:LOCALAPPDATA 'Maestro\state\academia-delegation') -Filter *.json -ErrorAction SilentlyContinue)
                $text = if (Test-Path -LiteralPath $brief) { [IO.File]::ReadAllText($brief) } else { '' }
                Check 'tareas: Delegar prepara y guarda el encargo local sin lanzar agentes ni escribir en Moodle' (
                    $text.Contains('<datos_moodle>') -and $text.Contains('Lee la guía') -and $text.Contains('No redactes una respuesta') -and
                    !$text.Contains([FakeMoodleTaskHttp]::Token) -and $controls.Status.Text -match 'No se lanzó ningún agente' -and
                    $stateFiles.Count -eq 1 -and ([IO.File]::ReadAllText($stateFiles[0].FullName) -match '"Status":"local"') -and
                    !([IO.File]::ReadAllText($stateFiles[0].FullName).Contains('Lee la guía')) -and
                    ($tasks.Fake.Uploads + $tasks.Fake.Saves + $tasks.Fake.Submits) -eq $uploads
                ) $controls.Status.Text
            }
            finally { $env:LOCALAPPDATA = $previousLocal }

            Invoke-Button $controls.DownloadAction
            Wait-Academia
            $saved = Join-Path $tasks.Folder 'guia.pdf'
            Check 'tareas: Descargar guarda el adjunto en la carpeta elegida' (
                (Test-Path -LiteralPath $saved) -and [IO.File]::ReadAllText($saved) -eq 'PDF' -and $tasks.Fake.Downloads -eq 1
            ) $controls.Status.Text

            Invoke-Button $controls.PrepareAction
            Wait-Academia
            Check 'tareas: cancelar la confirmación no sube nada ni cambia el estado' (
                $tasks.Prompts.Count -eq 1 -and !$tasks.Prompts[0].IsFinal -and $tasks.Fake.Uploads -eq 0 -and
                $tasks.Prompts[0].TaskId -eq $task.Source.Id -and $tasks.Prompts[0].CourseId -eq $task.Source.CourseId -and
                $tasks.Prompts[0].Name -eq $task.Title -and $tasks.Prompts[0].Files[0].Name -eq 'informe.txt' -and
                $controls.Status.Text -match 'cancelada' -and $controls.TaskList.Items[0].StateText -eq 'Pendiente'
            ) $controls.Status.Text

            $tasks.Answer = $true
            Invoke-Button $controls.PrepareAction
            Wait-Academia
            Check 'tareas: Preparar entrega confirma, guarda borrador y queda lista para revisar' (
                $tasks.Fake.Saves -eq 1 -and $controls.TaskList.Items[0].StateText -eq 'Lista para revisar' -and
                $controls.SubmitAction.IsVisible -and $controls.SubmitAction.IsEnabled -and $controls.Status.Text -match 'Borrador guardado'
            ) $controls.Status.Text

            Invoke-Button $controls.SubmitAction
            Wait-Academia
            Check 'tareas: Enviar borrador pide confirmación final y verifica la entrega' (
                $tasks.Prompts.Count -eq 3 -and $tasks.Prompts[2].IsFinal -and $tasks.Fake.Submits -eq 1 -and
                $tasks.Prompts[2].TaskId -eq $task.Source.Id -and $tasks.Prompts[2].Files[0].Name -eq 'informe.txt' -and
                $controls.TaskList.Items[0].StateText -match 'Entregada' -and !$controls.SubmitAction.IsVisible
            ) $controls.Status.Text

            $tasks.Fake = [FakeMoodleTaskHttp]::new()
            $tasks.Fake.Scenario = 'expired'
            Invoke-Button $controls.DownloadAction
            Wait-Academia
            Check 'tareas: sesión caducada vuelve a la conexión sin filtrar el token' (
                $controls.Connection.IsVisible -and $controls.Status.Text -match 'caducó' -and
                !((Get-RenderedText $taskView) -match [regex]::Escape([FakeMoodleTaskHttp]::Token))
            ) $controls.Status.Text

            foreach ($case in @(
                @{ Scenario = 'no-upload'; State = 'new'; Message = 'no habilita la subida' }
                @{ Scenario = 'no-save'; State = 'new'; Message = 'no habilita el guardado' }
                @{ Scenario = 'no-final'; State = 'draft'; Message = 'no habilita el envío final' }
                @{ Scenario = 'closed'; State = 'draft'; Message = 'puedas enviar el borrador' }
                @{ Scenario = 'team'; State = 'new'; Message = 'Editar entrega' }
                @{ Scenario = 'team'; State = 'submitted'; GroupText = 'Entregada'; Names = 'informe.txt,diagrama.pdf' }
                @{ Scenario = 'team-empty'; State = 'submitted'; GroupText = 'Entregada\s+Sin archivos en la entrega del equipo' }
                @{ Scenario = 'team-omitted'; State = 'submitted'; GroupText = 'Entregada\s+Archivos de la entrega no disponibles' }
                @{ Scenario = 'invalid-file-limit'; State = 'new'; Message = 'límite de archivos' }
                @{ Scenario = 'unknown-drafts'; State = 'new'; Message = 'si la tarea usa borradores' }
                @{ Scenario = 'invalid-cmid'; State = 'draft' }
            )) {
                $tasks.Fake = [FakeMoodleTaskHttp]::new()
                $tasks.Fake.Scenario = $case.Scenario
                $tasks.Fake.State = $case.State
                if ($case.Scenario -like 'team*') { $tasks.Fake.Drafts = $false; $tasks.Fake.AttendanceScenario = 'missing' }
                if ($case.Scenario -eq 'invalid-cmid') { $tasks.Fake.AttendanceScenario = 'invalid-module' }
                $tasks.Opened = $null
                $controls.Token.Password = [FakeMoodleTaskHttp]::Token
                Invoke-Button $controls.Consult
                Wait-Academia
                if ($case.GroupText) {
                    $controls.Attendance.IsExpanded = $true
                    $window.UpdateLayout()
                    $choice.SelectedIndex = 0
                    $window.UpdateLayout()
                    $courseText = @(Get-RenderedText $controls.Attendance)
                    $controls.TaskList.SelectedItem = $controls.TaskList.Items | Where-Object Title -eq 'Tarea uno'
                    Wait-Academia
                }
                $window.UpdateLayout()
                if ($case.Message) {
                    Check "tareas: muestra el motivo pertinente ($($case.Scenario))" (
                        !$controls.PrepareAction.IsEnabled -and !$controls.SubmitAction.IsEnabled -and
                        $controls.ActionsHelp.Text.Contains($case.Message) -and
                        !$controls.ActionsHelp.Text.Contains('puede reemplazar archivos')
                    ) $controls.ActionsHelp.Text
                }
                if ($case.GroupText) {
                    Check "GUI: estado y archivos del equipo separados de los adjuntos ($($case.Scenario))" (
                        $controls.Submission.IsVisible -and $controls.SubmissionText.Text -match $case.GroupText -and
                        ($controls.SubmissionFiles.ItemsSource.Name -join ',') -eq [string]$case.Names -and
                        (@($controls.DetailAttachments.ItemsSource).Name -contains 'guia.pdf') -and
                        (@($controls.DetailAttachments.ItemsSource).Name -notcontains 'informe.txt') -and
                        $courseText -contains 'Registro' -and
                        @($courseText -like 'Recuento personal hasta hoy no disponible.*').Count -eq 1 -and
                        ($courseText -join ' ') -notmatch '\d'
                    ) "$($controls.SubmissionText.Text) | $($courseText -join ' | ')"
                }
                if ($case.Scenario -ne 'invalid-cmid') {
                    Invoke-Button $controls.OpenActivityAction
                    Check "tareas: abre la URL oficial sin token ($($case.Scenario))" (
                        $controls.OpenActivityAction.IsVisible -and $controls.OpenActivityAction.Focusable -and
                        $tasks.Opened -ceq 'https://moodle.example.test/campus/mod/assign/view.php?id=111' -and
                        ($tasks.Fake.Uploads + $tasks.Fake.Saves + $tasks.Fake.Submits) -eq 0
                    ) $tasks.Opened
                }
                else {
                    Invoke-Button $controls.OpenActivityAction
                    Check 'tareas: omite la apertura con un cmid inválido' (!$controls.OpenActivityAction.IsVisible -and !$tasks.Opened)
                    $controls.Attendance.IsExpanded = $true
                    $choice.SelectedIndex = 0
                    $window.UpdateLayout()
                    Check 'WPF: ignora URL ajena e IDs de módulo manipulados o inválidos' (
                        @(Get-AttendanceButtons $controls.AttendanceSelection).Count -eq 0 -and
                        @(Get-RenderedText $controls.AttendanceSelection | Where-Object { $_ -eq 'Enlace de Moodle no disponible.' }).Count -eq 4 -and
                        !$tasks.Opened)
                    $choice.SelectedIndex = 1
                    $window.UpdateLayout()
                    Check 'WPF: permiso de lectura denegado limpia los enlaces y explica la indisponibilidad' (
                        @(Get-AttendanceButtons $controls.AttendanceSelection).Count -eq 0 -and
                        @(Get-RenderedText $controls.AttendanceSelection) -contains 'Asistencia no disponible en este curso.')
                }
                Invoke-Button $controls.Back
                Check 'WPF: Volver descarta el curso, las opciones y el contenido de asistencia' (
                    !$controls.Attendance.IsExpanded -and !$choice.IsDropDownOpen -and
                    $choice.SelectedIndex -eq -1 -and $choice.Items.Count -eq 0 -and !$controls.AttendanceSelection.Content)
                Invoke-Button $controls.OpenConnection
                $controls.Advanced.IsChecked = $true
                $controls.Endpoint.Text = 'https://moodle.example.test/campus/webservice/rest/server.php'
            }

            foreach ($case in @(
                @{ Scenario = 'team-download'; Index = 1; Name = 'diagrama.pdf'; Heading = 'Entrega del equipo'; Bytes = 'PDF' }
                @{ Scenario = 'individual-download'; Index = 0; Name = 'informe.txt'; Heading = 'Entrega individual'; Bytes = 'TXT' }
                @{ Scenario = 'team-download'; Index = 0; Name = 'informe.txt'; Heading = 'Entrega del equipo'; Mode = 'missing' }
                @{ Scenario = 'team-download'; Index = 0; Name = 'informe.txt'; Heading = 'Entrega del equipo'; Mode = 'denied' }
            )) {
                $tasks.Fake = [FakeMoodleTaskHttp]::new()
                $tasks.Fake.Scenario = $case.Scenario
                $tasks.Fake.State = 'submitted'
                $tasks.Fake.SubmissionDownloadMode = [string]$case.Mode
                $tasks.SuggestedName = $tasks.DownloadPath = $tasks.Opened = $null
                $controls.Token.Password = [FakeMoodleTaskHttp]::Token
                Invoke-Button $controls.Consult
                Wait-Academia
                $controls.TaskList.SelectedItem = $controls.TaskList.Items | Where-Object Title -eq 'Tarea uno'
                Wait-Academia
                $window.UpdateLayout()
                $container = $controls.SubmissionFiles.ItemContainerGenerator.ContainerFromIndex($case.Index)
                $button = $container.ContentTemplate.FindName('DownloadSubmissionFile', $container)
                Check "WPF: acción por archivo con nombre accesible ($($case.Scenario) $($case.Mode))" (
                    $controls.SubmissionHeading.Text -ceq $case.Heading -and $button.IsVisible -and
                    [Windows.Automation.AutomationProperties]::GetName($button) -ceq "Descargar $($case.Name)" -and
                    $controls.DownloadAction.IsEnabled -eq ($case.Scenario -eq 'individual-download'))
                if ($case.Mode -eq 'missing') {
                    Invoke-Button $button
                    Check 'WPF: archivo visible sin enlace queda inactivo y conserva abrir Moodle' (
                        !$button.IsEnabled -and !$tasks.SuggestedName -and !$tasks.Fake.SubmissionDownloads -and
                        (@(Get-RenderedText $controls.SubmissionFiles) -join ' ') -match 'no ofreció una descarga')
                }
                else {
                    if ($case.Bytes) {
                        Invoke-Button $button
                        Check 'WPF: cancelar el diálogo conserva el detalle sin descargar' (
                            $controls.Status.Text -eq 'Descarga cancelada.' -and $tasks.SuggestedName -ceq $case.Name -and
                            $button.IsEnabled -and !$tasks.Fake.SubmissionDownloads)
                    }
                    $tasks.DownloadPath = Join-Path $taskFiles ($case.Scenario + $(if ($case.Mode) { '-denied' }) + '.fixture')
                    if ($case.Scenario -eq 'team-download' -and $case.Bytes) {
                        $tasks.SwitchTask = $true
                        Invoke-Button $button
                        Wait-Academia
                        Check 'WPF: cambiar de tarea durante el diálogo descarta el destino anterior' (
                            $controls.TaskList.SelectedItem.Title -eq 'Tarea dos' -and $controls.Status.Text -eq 'Descarga cancelada.' -and
                            !$tasks.Fake.SubmissionDownloads -and
                            ![IO.File]::Exists($tasks.DownloadPath))
                        $tasks.SwitchTask = $false
                        $controls.TaskList.SelectedItem = $controls.TaskList.Items | Where-Object Title -eq 'Tarea uno'
                        $window.UpdateLayout()
                        $container = $controls.SubmissionFiles.ItemContainerGenerator.ContainerFromIndex($case.Index)
                        $button = $container.ContentTemplate.FindName('DownloadSubmissionFile', $container)
                    }
                    Invoke-Button $button
                    Wait-Academia
                    if ($case.Bytes) {
                        Check "WPF: guarda el archivo elegido ($($case.Scenario))" (
                            $controls.Status.Text -match 'Archivo de la entrega guardado' -and
                            $tasks.Fake.SubmissionDownloads -eq 1 -and [IO.File]::ReadAllText($tasks.DownloadPath) -ceq $case.Bytes)
                    }
                    else {
                        Check 'WPF: un permiso denegado explica el fallo y no guarda' (
                            $controls.Status.Text -match 'Moodle denegó' -and $tasks.Fake.SubmissionDownloads -eq 1 -and
                            ![IO.File]::Exists($tasks.DownloadPath))
                    }
                }
                Invoke-Button $controls.OpenActivityAction
                Check 'WPF: conserva el enlace oficial y la descarga no escribe en Moodle' (
                    $tasks.Opened -ceq 'https://moodle.example.test/campus/mod/assign/view.php?id=111' -and
                    ($tasks.Fake.Uploads + $tasks.Fake.Saves + $tasks.Fake.Submits + $tasks.Fake.Downloads) -eq 0)
                Invoke-Button $controls.Back
                Invoke-Button $controls.OpenConnection
                $controls.Advanced.IsChecked = $true
                $controls.Endpoint.Text = 'https://moodle.example.test/campus/webservice/rest/server.php'
            }

            $tasks.Fake = [FakeMoodleTaskHttp]::new()
            $tasks.Fake.AttendanceScenario = 'no-courses'
            $controls.Token.Password = [FakeMoodleTaskHttp]::OtherToken
            Invoke-Button $controls.Consult
            Wait-Academia
            Check 'WPF: otra cuenta comienza plegada y sin selección anterior' (
                $controls.Attendance.IsVisible -and !$controls.Attendance.IsExpanded -and
                $choice.SelectedIndex -eq -1 -and !$controls.AttendanceSelection.Content)
            $controls.Attendance.IsExpanded = $true
            $window.UpdateLayout()
            Check 'WPF: otra cuenta sin cursos ve el selector deshabilitado y el aviso' (
                !$choice.IsEnabled -and $choice.Items.Count -eq 0 -and
                $taskView.FindName('AttendanceUnavailable').IsVisible)

            $handler = New-MaestroMoodleHttpHandler
            try {
                Check 'transporte por defecto bloquea redirecciones, cookies, credenciales integradas y proxy' (
                    !$handler.AllowAutoRedirect -and !$handler.UseCookies -and !$handler.UseDefaultCredentials -and !$handler.UseProxy)
            } finally { $handler.Dispose() }
        }
        finally { if ($window) { $window.Close() } }

        if ($Navigator) {
            if (!(Get-Command Mount-MaestroGuiAcademia -ErrorAction SilentlyContinue)) {
                throw 'La opción -Navigator requiere el navegador WPF integrado.'
            }
            $ctor = ${function:New-MaestroAcademiaView}
            function New-MaestroAcademiaView { & $ctor -Today ([datetime]'2026-04-21') -CredentialStore $store -NewHttpHandler $factory }
            function Get-MaestroGuiTheme { 'light' }
            function Get-MaestroRunSummaries { @() }
            function Test-MaestroGuiOrchestrate { $false }
            $window = New-MaestroGuiWindow
            try {
                $shell = Connect-MaestroGui $window (Join-Path $Root 'scripts\maestro.ps1') @{
                    Repo = $temp; RuntimePath = $temp; Driver = 'codex'; Reviewer = 'claude'; Reasoning = 'high'
                    Subagents = 'disabled'; SubagentsMaxParallel = 1; Version = 'fixture'
                }
                Show-Offscreen $window
                Invoke-Button $shell.Controls.GoAcademia
                Pump-Dispatcher
                $view = $shell.Controls.AcademiaHost.Child
                Check 'Inicio → Academia monta una vista nueva y desconectada' (
                    $shell.Controls.Pages.SelectedItem -eq $shell.Controls.AcademiaTab -and
                    $view.FindName('Status').Text -match 'Sin conexión' -and !$view.FindName('Site').Text -and
                    !$view.FindName('Username').Text)
                $controls = @{ Loading = $view.FindName('Loading') }
                Invoke-Button ($view.FindName('OpenConnection'))
                $view.FindName('Site').Text = [FakeMoodleGuiHttp]::Site
                $view.FindName('Username').Text = [FakeMoodleGuiHttp]::Username
                $submissions = @{ Count = 0 }
                $view.FindName('Consult').Add_Click({ $submissions.Count++ }.GetNewClosure())
                $shell.Controls.Pages.SelectedItem = $shell.Controls.RunsTab
                Pump-Dispatcher
                [void]$shell.Controls.RunsGrid.Focus()
                Press-Enter $shell.Controls.RunsGrid
                Check 'Enter en Resultados no inicia sesión con el formulario de Academia oculto' (
                    !$view.IsVisible -and $submissions.Count -eq 0 -and $controls.Loading.Visibility -eq 'Collapsed')
                $shell.Controls.Pages.SelectedItem = $shell.Controls.AcademiaTab
                Pump-Dispatcher
                $view.FindName('Password').Password = [FakeMoodleGuiHttp]::Password
                $login = $mobile.Handler = [FakeMoodleGuiHttp]::new()
                $memory.Handler = [FakeMoodleGuiHttp]::new()
                $site = $view.FindName('Site')
                [void]$site.Focus()
                Press-Enter $site
                Wait-Academia
                Check 'Inicio → Academia → Conectar Moodle inicia sesión y carga la agenda' (
                    $view.FindName('Agenda').IsVisible -and $view.FindName('TaskList').Items.Count -ge 1 -and
                    $login.Requests -eq 2 -and $login.PasswordPosts -eq 1 -and $memory.Handler.Requests -eq 4)
            }
            finally { $window.Close() }
        }
    } *>&1)
    $streamText = $checks | Out-String
    $processData = [Environment]::CommandLine + (([Environment]::GetEnvironmentVariables().Values) -join '|')
    $leaks = @(foreach ($value in @($secret, [FakeMoodleGuiHttp]::Password, [FakeMoodleGuiHttp]::PrivateToken)) {
        foreach ($form in @($value, [Net.WebUtility]::UrlEncode($value), [Uri]::EscapeDataString($value))) {
            if ($streamText.Contains($form) -or $processData.Contains($form)) { $true }
        }
    })
    $clean = !$leaks.Count -and @(Get-ChildItem -LiteralPath $temp -Recurse -Force -File).Count -eq 0
    Check 'los secretos ficticios no aparecen en streams, argumentos, entorno ni archivos del directorio de trabajo' $clean
    if ($clean) { $checks }
}
finally {
    if ($memory.Token) { $memory.Token.Dispose() }
    if ($mobile.Token) { $mobile.Token.Dispose() }
    Pop-Location
    [IO.Directory]::SetCurrentDirectory($previousLocation)
    Remove-TestDirectory $temp
    if ($taskFiles) { Remove-TestDirectory $taskFiles }
}
Complete-Tests
