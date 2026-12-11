# La vista se monta como contenido WPF en el hilo STA del anfitrión.
. (Join-Path $PSScriptRoot 'Maestro.Academia.ps1')

# Tareas ficticias propias de la GUI (nombres "de ejemplo"): ningún dato real. Cubren los estados que la vista distingue.
function Get-MaestroAcademiaGuiDemoTasks([datetime]$Today = [datetime]::Today) {
    $day = $Today.Date
    @(
        [pscustomobject]@{ Id = 'demo-1'; Course = 'Redes de ejemplo'; Name = 'Práctica de paquetes'; Due = $day.AddHours(17); State = 'Pending'
            Description = "Captura el tráfico de la red de laboratorio ficticia y explica tres paquetes: una consulta DNS, el saludo de tres vías de TCP y una petición HTTP.`n`nEntrega un PDF de hasta dos páginas con las capturas y una tabla que resuma origen, destino y propósito de cada paquete."
            Attachments = @([pscustomobject]@{ Name = 'guia-practica-ejemplo.pdf'; Size = 245760 }, [pscustomobject]@{ Name = 'captura-base-ejemplo.pcapng'; Size = 1258291 }) }
        [pscustomobject]@{ Id = 'demo-2'; Course = 'Cálculo de ejemplo'; Name = 'Hoja de derivadas'; Due = $day.AddHours(20); State = 'Draft'
            Description = "Resuelve los ejercicios 1 a 12 de la hoja adjunta mostrando el procedimiento. Escribe la respuesta final de cada ejercicio en un recuadro."
            Attachments = @([pscustomobject]@{ Name = 'hoja-derivadas-ejemplo.pdf'; Size = 98304 }) }
        [pscustomobject]@{ Id = 'demo-3'; Course = 'Diseño de ejemplo'; Name = 'Boceto comentado'; Due = $day.AddDays(1).AddHours(16); State = 'Pending'
            Description = "Sube un boceto a mano alzada de la pantalla de inicio de una app inventada y comenta en cinco líneas qué decisión tomaste en jerarquía, color y espacio."
            Attachments = @() }
        [pscustomobject]@{ Id = 'demo-4'; Course = 'Cálculo de ejemplo'; Name = 'Ejercicios de límites'; Due = $day.AddDays(2).AddHours(10); State = 'Pending'
            Description = "Calcula los límites de la sección 2.3 del material de clase ficticio. Indica en cada caso si aplicaste factorización o racionalización."
            Attachments = @([pscustomobject]@{ Name = 'limites-ejemplo.pdf'; Size = 131072 }) }
        [pscustomobject]@{ Id = 'demo-5'; Course = 'Redes de ejemplo'; Name = 'Informe de latencia'; Due = $day.AddDays(3).AddHours(18); State = 'Submitted'
            Description = "Mide la latencia hacia tres servidores de prueba y compara los resultados en una gráfica."
            Attachments = @() }
    )
}

# Agenda: lo que tiene fecha y, aunque no la tenga, lo que sigue pendiente o en borrador (sin fecha no se pierde).
function Select-MaestroAcademiaGuiTasks([object[]]$Tasks) {
    @($Tasks | Where-Object { $_ -and ([long]$_.Timestamp -gt 0 -or $_.State -in @('Pending', 'Draft')) })
}

# El modo token no identifica al usuario. Su perfil dura lo que la sesión.
function Get-MaestroAcademiaGuiProfile([string]$Endpoint, [string]$Account) {
    if (!$Account -and $Endpoint -cne 'demo') { return [guid]::NewGuid() }
    $sha = [Security.Cryptography.SHA256]::Create()
    try { $bytes = $sha.ComputeHash([Text.Encoding]::UTF8.GetBytes("maestro-academia-gui:$Endpoint`n$Account")) } finally { $sha.Dispose() }
    [guid]::new([byte[]]$bytes[0..15])
}

# Fila de la vista a partir de una tarea. Acepta la forma de la agenda (Course, Title, Due) y la del servicio de tareas
# de Moodle (Name, State, Description, Attachments{Name, Size}); lo que no llega queda en $null y la vista lo dice.
# Autocontenida a propósito: se invoca desde manejadores WPF donde las funciones de este archivo no se resuelven.
function ConvertTo-MaestroAcademiaGuiRow($Task, [datetime]$Today) {
    $culture = [Globalization.CultureInfo]::GetCultureInfo('es-NI')
    $has = { param($name) $null -ne $Task.PSObject.Properties[$name] -or ($Task -is [hashtable] -and $Task.ContainsKey($name)) }
    $title = if ($Task.Title) { [string]$Task.Title } else { [string]$Task.Name }
    # Due llega como DateTime (fixtures, agenda) o DateTimeOffset (servicio de tareas); sin fecha (Timestamp 0) va al final.
    $due = if ($Task.Due -is [datetime]) { $Task.Due } elseif ($Task.Due -is [DateTimeOffset]) { $Task.Due.LocalDateTime }
        elseif ([long]$Task.Timestamp -gt 0) { [DateTimeOffset]::FromUnixTimeSeconds([long]$Task.Timestamp).LocalDateTime } else { [datetime]::MaxValue }
    $days = if ($due -eq [datetime]::MaxValue) { [int]::MaxValue } else { ($due.Date - $Today.Date).Days }
    $time = $due.ToString('HH:mm', $culture)
    $label = if ($days -eq [int]::MaxValue) { 'Sin fecha' } elseif ($days -eq 0) { "Hoy, $time" } elseif ($days -eq 1) { "Mañana, $time" }
        elseif ($days -gt 1 -and $days -lt 7) { $culture.TextInfo.ToTitleCase($due.ToString('dddd', $culture)) + ", $time" }
        else { $due.ToString("d 'de' MMMM, HH:mm", $culture) }
    $status = switch ([string]$(if (& $has 'State') { $Task.State } else { $Task.Status })) {
        'Pending' { 'pending' } 'Draft' { 'ready' } 'Submitted' { 'submitted' } 'NotRequired' { 'notrequired' } default { $null }
    }
    $stateText = @{ pending = 'Pendiente'; ready = 'Lista para revisar'; submitted = '✓ Entregada'; notrequired = 'Sin entrega' }[[string]$status]
    $description = if (& $has 'Description') { [string]$Task.Description } elseif (& $has 'Instructions') { [string]$Task.Instructions } else { $null }
    # Asignación dentro del if: un if que devuelve un arreglo de un elemento lo desenrolla.
    $attachments = $null
    if (& $has 'Attachments') {
        $attachments = @(foreach ($file in @($Task.Attachments)) {
            if ($null -eq $file) { continue }
            $size = if ($file.Size -is [ValueType] -and $file.Size -ge 1MB) { ($file.Size / 1MB).ToString('0.#', $culture) + ' MB' }
                elseif ($file.Size -is [ValueType]) { [Math]::Max(1, [Math]::Round($file.Size / 1KB)).ToString($culture) + ' KB' } else { [string]$file.Size }
            [pscustomobject]@{ Name = [string]$file.Name; Size = $size }
        })
    }
    $speech = "$title, $($Task.Course), " + $(if ($days -eq [int]::MaxValue) { 'sin fecha' } else { "vence $($label.ToLower($culture))" }) + $(if ($stateText) { ", $stateText" } else { '' })
    $long = if ($days -eq [int]::MaxValue) { 'sin fecha de vencimiento' } else { $due.ToString("dddd d 'de' MMMM 'de' yyyy, HH:mm", $culture) }
    [pscustomobject]@{
        Course = [string]$Task.Course; Title = $title; Due = $due; DateText = $label; IsToday = $days -eq 0
        DueLong = $long.Substring(0, 1).ToUpper($culture) + $long.Substring(1)
        Status = $status; StateText = $stateText; Open = $status -notin @('submitted', 'notrequired')
        Description = $description; Attachments = $attachments; Speech = $speech; Source = $Task
    }
}

function New-MaestroAcademiaView {
    param(
        [hashtable]$CredentialStore,
        [scriptblock]$NewHttpHandler,
        [Nullable[datetime]]$Today,
        # Pruebas: sustituyen los diálogos y la apertura del navegador sin cambiar el flujo.
        [scriptblock]$ConfirmAction,
        [scriptblock]$PickFile,
        [scriptblock]$PickFolder,
        [scriptblock]$PickSaveFile,
        [scriptblock]$PickDownloadFile,
        [scriptblock]$OpenActivity = { param($Url) Start-Process -FilePath $Url }
    )

    Add-Type -AssemblyName PresentationFramework -ErrorAction Stop
    $reader = [Xml.XmlReader]::Create((Join-Path $PSScriptRoot 'Maestro.Academia.Gui.xaml'))
    try { $view = [Windows.Markup.XamlReader]::Load($reader) }
    finally { $reader.Dispose() }

    $controls = @{}
    foreach ($name in @('Status', 'Loading', 'Welcome', 'OpenConnection', 'ShowDemo', 'Connection',
            'Site', 'Username', 'Password', 'Endpoint', 'Token', 'DirectLogin', 'AdvancedLogin',
            'Advanced', 'Remember', 'RememberHelp', 'Consult', 'Agenda', 'AgendaSummary', 'AgendaGrid', 'TaskPane', 'TaskList', 'EmptyTasks',
            'DetailPane', 'DetailEmpty', 'DetailContent', 'DetailCourse', 'DetailTitle', 'DetailDue', 'DetailStateNote', 'DetailBody',
            'DetailAttachments', 'DetailNoAttachments', 'Submission', 'SubmissionHeading', 'SubmissionText', 'SubmissionFiles',
            'DownloadAction', 'PrepareAction', 'SubmitAction', 'DelegateAction',
            'OpenActivityAction', 'ActionsHelp', 'Attendance', 'AttendanceUnavailable', 'AttendanceCourseChoice',
            'AttendanceScroll', 'AttendanceSelection', 'Back')) {
        $controls[$name] = $view.FindName($name)
    }
    $state = @{ Worker = $null; Pending = $null; Secret = $null; Session = $null; Details = @{}; OnDone = $null }
    $scriptDirectory = $PSScriptRoot
    # Capturadas como scriptblock: los manejadores no resuelven funciones de este archivo al lanzar desde el perfil.
    $demoTasks = ${function:Get-MaestroAcademiaGuiDemoTasks}
    $toRow = ${function:ConvertTo-MaestroAcademiaGuiRow}
    $profileOf = ${function:Get-MaestroAcademiaGuiProfile}
    $format = [Globalization.CultureInfo]::GetCultureInfo('es-NI')

    $setStatus = {
        param([string]$Message)
        $controls.Status.Text = $Message
        $peer = [Windows.Automation.Peers.UIElementAutomationPeer]::FromElement($controls.Status)
        if ($peer) { $peer.RaiseAutomationEvent([Windows.Automation.Peers.AutomationEvents]::LiveRegionChanged) }
    }.GetNewClosure()

    $showPage = {
        param([string]$Page, [string]$Message)
        foreach ($section in @('Welcome', 'Connection', 'Agenda', 'Loading')) {
            $controls[$section].Visibility = if ($section -eq $Page) { 'Visible' } else { 'Collapsed' }
        }
        $controls.AgendaSummary.Visibility = $controls.Agenda.Visibility
        $controls.Back.Visibility = if ($Page -in @('Welcome', 'Loading')) { 'Collapsed' } else { 'Visible' }
        $controls.Back.Content = if ($Page -eq 'Connection') { '_Volver a Academia' } else { '_Volver' }
        & $setStatus $Message
        $view.ScrollToTop()
    }.GetNewClosure()

    # Acciones separadas: Descargar (adjuntos de la consigna), Preparar entrega (sube un archivo; según la tarea queda en
    # borrador o es final, y la confirmación lo dice), Enviar borrador (envío final de un borrador ya guardado) y Delegar.
    # Solo se activan con una sesión real y un detalle verificado por Moodle; la demo nunca finge operar.
    # Delegar solo prepara: Orca no permite fijar al lanzar un agente sin herramientas de Moodle ni escritura, así que
    # el encargo (modo estudio: la política de IA del curso no se conoce) se guarda en un archivo que eliges tú.
    $delegateNote = 'Delegar prepara un encargo de estudio y lo guarda en tu equipo; no lanza ningún agente porque Orca no garantiza que no pueda escribir en Moodle.'

    $setActions = {
        param($Detail)
        $session = [bool]$state.Session
        $files = @(if ($Detail) { @($Detail.Attachments) | Where-Object { $_ -and $_.CanDownload } })
        $controls.DownloadAction.IsEnabled = !$state.Worker -and $session -and $files.Count -gt 0
        $controls.SubmissionFiles.IsEnabled = !$state.Worker -and $session -and [bool]$Detail
        $controls.PrepareAction.IsEnabled = !$state.Worker -and $session -and $Detail -and $Detail.CanUpload
        $controls.SubmitAction.IsEnabled = !$state.Worker -and $session -and $Detail -and $Detail.CanSubmit
        $controls.SubmitAction.Visibility = if ($Detail -and $Detail.CanSubmit) { 'Visible' } else { 'Collapsed' }
        $controls.DelegateAction.IsEnabled = !$state.Worker -and $controls.TaskList.SelectedItem -and (!$session -or $Detail)
        $controls.OpenActivityAction.IsEnabled = !$state.Worker -and $session -and $Detail -and [bool]$Detail.ActivityUrl
        $controls.OpenActivityAction.Visibility = if ($controls.OpenActivityAction.IsEnabled) { 'Visible' } else { 'Collapsed' }
        $controls.ActionsHelp.Text = if (!$session) { 'Vista de ejemplo: Descargar y entregar necesitan una sesión de Moodle. ' + $delegateNote }
            elseif (!$Detail) { 'Las acciones se activan cuando Moodle confirma el detalle de la tarea.' }
            else {
                @(
                    if (!$files.Count -and @($Detail.Attachments).Count) { @($Detail.Attachments)[0].DownloadMessage }
                    if ($Detail.State -eq 'Draft' -and !$Detail.CanSubmit) { $Detail.SubmitMessage }
                    elseif ($Detail.State -eq 'Pending' -and !$Detail.CanUpload) { $Detail.UploadMessage }
                    $delegateNote
                ) -join ' '
            }
    }.GetNewClosure()

    $showDetail = {
        $row = $controls.TaskList.SelectedItem
        $controls.DetailEmpty.Visibility = if ($row) { 'Collapsed' } else { 'Visible' }
        $controls.DetailContent.Visibility = if ($row) { 'Visible' } else { 'Collapsed' }
        if (!$row) { return }
        $key = "$($row.Source.CourseId)/$($row.Source.Id)"
        $detail = $state.Details[$key]
        if ($detail) { $row = & $toRow $detail $row.Due.Date }
        $controls.DetailContent.DataContext = $row
        $controls.DetailCourse.Text = $row.Course
        $controls.DetailTitle.Text = $row.Title
        $controls.DetailDue.Text = 'Vence: ' + $row.DueLong
        $controls.DetailStateNote.Text = switch ($row.Status) {
            'ready' { 'Hay un borrador guardado: revísalo antes de entregarlo.' }
            'submitted' { 'Ya está entregada. Puedes consultar la consigna; no hay nada pendiente.' }
            'notrequired' { 'Esta tarea no requiere entrega en Moodle.' }
            'pending' { '' }
            default { if ($row.Source.StatusMessage) { [string]$row.Source.StatusMessage } else { 'Estado de entrega no verificado mediante la conexión actual.' } }
        }
        $controls.DetailStateNote.Visibility = if ($controls.DetailStateNote.Text) { 'Visible' } else { 'Collapsed' }
        $loading = $state.Session -and !$detail
        $controls.DetailBody.Text = if ($loading) { 'Cargando la consigna desde Moodle…' }
            elseif ($null -eq $row.Description) { 'La consigna no está disponible mediante la conexión actual.' }
            elseif ($row.Description.Trim()) { $row.Description.Trim() } else { 'Esta tarea no tiene una consigna escrita.' }
        $controls.DetailAttachments.ItemsSource = $row.Attachments
        $controls.DetailNoAttachments.Text = if ($loading) { '' }
            elseif ($null -eq $row.Attachments) { 'Los adjuntos no están disponibles mediante la conexión actual.' }
            elseif (!$row.Attachments.Count) { 'Esta tarea no tiene adjuntos.' } else { '' }
        $controls.DetailNoAttachments.Visibility = if ($controls.DetailNoAttachments.Text) { 'Visible' } else { 'Collapsed' }
        $submitted = $detail -and $detail.State -eq 'Submitted'
        $showSubmission = $detail -and ($detail.IsTeam -or ($submitted -and $detail.SubmittedFiles.Count))
        $controls.Submission.Visibility = if ($showSubmission) { 'Visible' } else { 'Collapsed' }
        $controls.SubmissionHeading.Text = if ($detail -and $detail.IsTeam) { 'Entrega del equipo' } else { 'Entrega individual' }
        $controls.SubmissionFiles.ItemsSource = if ($submitted) { ,$detail.SubmittedFiles }
        $controls.SubmissionText.Text = if ($showSubmission) {
            @(
                if ($detail.State -eq 'Unknown') { 'Estado no disponible.' } else { $row.StateText }
                if ($detail.IsTeam) {
                    if (!$detail.TeamFilesAvailable) { 'Archivos de la entrega no disponibles.' }
                    elseif (!$detail.SubmittedFiles.Count) { 'Sin archivos en la entrega del equipo.' }
                    elseif (!$submitted) { $detail.SubmittedFiles.Name }
                }
            ) -join "`n"
        } else { '' }
        & $setActions $detail
        if ($loading) { & $state.RequestDetail $row }
    }.GetNewClosure()
    $controls.TaskList.Add_SelectionChanged({ & $showDetail }.GetNewClosure())

    $controls.AttendanceCourseChoice.Add_SelectionChanged({
        $course = $controls.AttendanceCourseChoice.SelectedItem
        $controls.AttendanceSelection.Content = $course
        $controls.AttendanceScroll.Visibility = if ($course) { 'Visible' } else { 'Collapsed' }
        $controls.AttendanceScroll.ScrollToTop()
    }.GetNewClosure())
    $controls.AttendanceSelection.AddHandler([Windows.Controls.Button]::ClickEvent, [Windows.RoutedEventHandler]{
        param($sender, $event)
        $button = $event.OriginalSource
        $course = $controls.AttendanceCourseChoice.SelectedItem
        if (!$state.Session -or !$course -or !$button.IsVisible -or !$controls.Agenda.IsVisible) { return }
        $activity = $button.DataContext
        if (!$activity.StudentUrl -or $activity -notin $course.Activities) { return }
        try { & $OpenActivity $activity.StudentUrl | Out-Null }
        catch { & $setStatus 'Windows no pudo abrir la asistencia en el navegador.' }
    }.GetNewClosure())

    $showAgenda = {
        param([object[]]$Tasks, [string]$Message, [bool]$Focus, [switch]$Demo, [string]$Summary, [object[]]$Attendance)
        $day = if ($null -eq $Today) { [datetime]::Today } else { $Today.Date }
        if ($Demo) { $Tasks = @(& $demoTasks $day) }
        # Lo que toca hacer primero, por vencimiento; lo entregado o sin entrega, al final.
        $rows = @($Tasks | ForEach-Object { & $toRow $_ $day } | Where-Object { $_.Due -ge $day } |
            Sort-Object @{ Expression = { -not $_.Open } }, Due, Title)
        $controls.TaskList.ItemsSource = $rows
        $controls.EmptyTasks.Visibility = if ($rows.Count) { 'Collapsed' } else { 'Visible' }
        $open = @($rows | Where-Object Open)
        $controls.AgendaSummary.Text = if ($Summary) { $Summary } elseif (!$open.Count) { 'Nada pendiente por ahora.' }
            elseif ($open[0].Due -eq [datetime]::MaxValue) { "$($open.Count) por hacer · sin fecha de entrega" }
            else { "$($open.Count) por hacer · la próxima vence $($open[0].DateText.ToLower($format))" }
        $controls.Attendance.IsExpanded = $false
        $controls.AttendanceCourseChoice.ItemsSource = @(foreach ($course in $Attendance) {
            if (!$course.Id) { continue }
            [pscustomobject]@{
                Name = $course.Name
                Activities = @($course.Activities)
                Notice = if (!$course.Available) { 'Asistencia no disponible en este curso.' }
                    elseif (!$course.Activities.Count) { 'Sin actividades de asistencia visibles.' }
                    else { 'Recuento personal hasta hoy no disponible. Moodle móvil solo informa sesiones registradas y programadas.' }
            }
        })
        $controls.AttendanceCourseChoice.IsEnabled = $controls.AttendanceCourseChoice.Items.Count -gt 0
        $controls.AttendanceScroll.Visibility = 'Collapsed'
        $controls.AttendanceUnavailable.Visibility = if (!$Attendance.Count -or @($Attendance | Where-Object { !$_.Id }).Count) {
            'Visible'
        } else { 'Collapsed' }
        & $showPage 'Agenda' $Message
        $controls.TaskList.SelectedIndex = if ($rows.Count) { 0 } else { -1 }
        & $showDetail
        if ($Focus) { [void]$view.Focus() }
    }.GetNewClosure()

    # Por debajo de 700 px el detalle pasa debajo de la lista; la página entera sigue desplazándose.
    $view.Add_SizeChanged({
        $narrow = $view.ActualWidth -lt 700
        [Windows.Controls.Grid]::SetColumn($controls.DetailPane, [int](!$narrow))
        [Windows.Controls.Grid]::SetRow($controls.DetailPane, [int]$narrow)
        [Windows.Controls.Grid]::SetColumnSpan($controls.TaskPane, 1 + [int]$narrow)
        [Windows.Controls.Grid]::SetColumnSpan($controls.DetailPane, 1 + [int]$narrow)
        $controls.AgendaGrid.ColumnDefinitions[1].Width = if ($narrow) { [Windows.GridLength]::new(0) } else { [Windows.GridLength]::new(3, 'Star') }
        $controls.DetailPane.Margin = if ($narrow) { [Windows.Thickness]::new(0, 14, 0, 0) } else { [Windows.Thickness]::new(14, 0, 0, 0) }
    }.GetNewClosure())

    $showLoginMode = {
        $advanced = [bool]$controls.Advanced.IsChecked
        $controls.DirectLogin.Visibility = if ($advanced) { 'Collapsed' } else { 'Visible' }
        $controls.AdvancedLogin.Visibility = if ($advanced) { 'Visible' } else { 'Collapsed' }
        $controls.Consult.Content = if ($advanced) { 'C_onsultar agenda' } else { '_Iniciar sesión' }
        $controls.RememberHelp.Text = if ($advanced) {
            'Windows guarda el token para ese endpoint. Para reutilizarlo, deja el campo de token vacío.'
        } else {
            'Windows guarda solo el token de sesión. Para reutilizarlo, indica el mismo sitio y usuario y deja la contraseña vacía.'
        }
    }.GetNewClosure()
    & $showLoginMode
    $controls.Advanced.Add_Checked({
        $controls.Password.Clear()
        $controls.Remember.IsChecked = $false
        & $showLoginMode
        & $setStatus 'Acceso avanzado con token'
        [void]$controls.Endpoint.Focus()
    }.GetNewClosure())
    $controls.Advanced.Add_Unchecked({
        $controls.Token.Clear()
        $controls.Password.Clear()
        $controls.Remember.IsChecked = $false
        & $showLoginMode
        & $setStatus 'Conectar Moodle'
        [void]$controls.Site.Focus()
    }.GetNewClosure())
    $controls.OpenConnection.Add_Click({
        $controls.Advanced.IsChecked = $false
        & $showPage 'Connection' 'Conectar Moodle'
        [void]$controls.Site.Focus()
    }.GetNewClosure())
    $controls.ShowDemo.Add_Click({
        if ($state.Worker) { return }
        & $state.EndSession
        & $showAgenda -Demo -Message 'Demo local · Datos ficticios' -Focus $true
    }.GetNewClosure())
    # La sesión (copia del token en SecureString) vive solo mientras la agenda real está abierta: Volver o una nueva
    # consulta la liberan. Cambiar de sección no la cierra.
    $state.EndSession = {
        if ($state.Session) { $state.Session.Token.Dispose() }
        $state.Session = $null
        $state.Details = @{}
        $controls.Attendance.IsExpanded = $false
        $controls.AttendanceCourseChoice.IsDropDownOpen = $false
        $controls.AttendanceCourseChoice.ItemsSource = $null
    }.GetNewClosure()
    $controls.Back.Add_Click({
        if ($state.Worker) { return }
        & $state.EndSession
        $controls.Token.Clear()
        $controls.Password.Clear()
        $controls.Remember.IsChecked = $false
        $controls.TaskList.ItemsSource = $null
        & $showPage 'Welcome' 'Sin conexión a Moodle.'
        [void]$controls.OpenConnection.Focus()
    }.GetNewClosure())
    $view.Add_Unloaded({
        $controls.Token.Clear()
        $controls.Password.Clear()
    }.GetNewClosure())

    # El runspace comparte el proceso, pero ni el token ni los errores del transporte pasan a la salida WPF.
    $query = {
        param($Directory, [string]$Url, [string]$Username, [securestring]$Secret, [bool]$Advanced, [bool]$Remember, $Store, $Handler)
        $ErrorActionPreference = 'Stop'
        function Fail([string]$Message, [int]$Code) { throw $Message }
        . (Join-Path $Directory 'Maestro.Academia.Gui.ps1')
        . (Join-Path $Directory 'Maestro.Academia.Moodle.ps1')
        . (Join-Path $Directory 'Maestro.Academia.Login.ps1')

        $ownedToken = $privateToken = $null
        try {
            if ($Advanced) {
                try { $endpoint = ConvertTo-MaestroMoodleEndpoint $Url }
                catch { return @{ Error = 'Revisa el endpoint HTTPS oficial de Moodle. Debe terminar en /webservice/rest/server.php y venir sin parámetros.' } }
                $binding = Get-MaestroMoodleEndpointBinding $endpoint
                $read = 'ReadBound'
                $write = 'Write'
                $token = $Secret
                $missing = 'Ingresa un token de Moodle. No hay un token guardado para esta URL.'
            }
            else {
                $site = ConvertTo-MaestroMoodleSite $Url
                if (!$site) { return @{ Error = 'Escribe la URL HTTPS oficial del sitio de Moodle, sin usuario, parámetros ni fragmentos.' } }
                $Username = $Username.Trim()
                if (!$Username -or $Username.Length -gt 255 -or $Username -match '[\p{C}]') {
                    return @{ Error = 'Escribe el nombre de usuario de tu cuenta de Moodle.' }
                }
                $endpoint = ConvertTo-MaestroMoodleEndpoint ([uri]::new($site, 'webservice/rest/server.php')).AbsoluteUri
                $binding = Get-MaestroMoodleEndpointBinding $endpoint $Username
                $read = 'ReadMobile'
                $write = 'WriteMobile'
                $missing = 'Escribe tu contraseña. No hay una sesión guardada para este sitio y usuario.'
            }

            if (!$Secret.Length) {
                if (!$Store) { $Store = Get-MaestroAcademiaCredentialStore }
                $ownedToken = & $Store[$read] $binding
                if (!$ownedToken) { return @{ Error = $missing } }
                $token = $ownedToken
            }
            if (!$Advanced) {
                if (!$Handler) { $Handler = { New-MaestroMoodleHttpHandler } }
                $session = Get-MaestroMoodleMobileSession $site $Username $Secret $Handler
                if ($session.Error) { return @{ Error = $session.Error } }
                $privateToken = $session.privatetoken
                if ($Secret.Length) { $ownedToken = $token = $session.token }
            }

            $parameters = @{ Endpoint = $endpoint; SecureToken = $token }
            if (!$Advanced) { $parameters.ExtraSecrets = @($Secret, $privateToken) }
            if ($Handler) { $parameters.NewHttpHandler = $Handler }
            # Servicio de tareas (Maestro.Academia.Moodle.Tasks.ps1): estado verificado por tarea; consigna y adjuntos
            # llegan después, al abrir cada una. Lo pendiente sin fecha entra al final de la lista.
            $list = Get-MaestroMoodleTasks @parameters -IncludeAttendance
            $tasks = @(Select-MaestroAcademiaGuiTasks $list.Tasks)
            $open = @($tasks | Where-Object { $_.State -in @('Pending', 'Draft') -and (!$_.Due -or $_.Due.LocalDateTime -ge [datetime]::Today) })
            $summary = if ($null -eq $list.PendingCount) { "$($open.Count) por hacer confirmadas · hay estados o tareas sin verificar" } else { $null }
            $message = 'Agenda de Moodle'
            if ($Remember -and $Secret.Length) {
                try {
                    if (!$Store) { $Store = Get-MaestroAcademiaCredentialStore }
                    if (!(& $Store[$write] $token $binding)) { throw 'No se guardó el token.' }
                    $message = if ($Advanced) { 'Agenda de Moodle · Token guardado para esta URL.' }
                        else { 'Agenda de Moodle · Sesión guardada para este sitio y usuario.' }
                }
                catch { $message = 'Agenda de Moodle · Windows no pudo guardar el token.' }
            }
            # La consulta terminó bien: la vista conserva una copia del token para el detalle y las acciones.
            $profile = Get-MaestroAcademiaGuiProfile $endpoint.AbsoluteUri $(if (!$Advanced) { $Username })
            return @{ Tasks = $tasks; Message = $message; Summary = $summary; Attendance = $list.Attendance
                Session = @{ Endpoint = $endpoint; Token = $token.Copy(); Profile = $profile } }
        }
        catch {
            $message = if ($Advanced) { 'No se pudo consultar Moodle. Revisa la URL, el token y los permisos de lectura e inténtalo de nuevo.' }
                else { 'No se pudo cargar la agenda de Moodle. Vuelve a iniciar sesión o consulta con soporte por el acceso móvil y los permisos de lectura.' }
            return @{ Error = $message }
        }
        finally {
            if ($privateToken) { $privateToken.Dispose() }
            if ($ownedToken) { $ownedToken.Dispose() }
            $Error.Clear()
        }
    }.ToString()

    $finish = {
        if ($state.Worker) { $state.Worker.Dispose() }
        if ($state.Secret) { $state.Secret.Dispose() }
        $state.Worker = $state.Pending = $state.Secret = $null
    }.GetNewClosure()

    $showError = {
        param($Result, [bool]$Focus)
        & $showPage 'Connection' $Result.Error
        if ($Focus) { [void]$controls.Status.Focus() }
    }.GetNewClosure()

    $fallback = @{ Error = 'No se pudo iniciar la consulta de Moodle. Inténtalo de nuevo.' }
    $timer = [Windows.Threading.DispatcherTimer]::new()
    $timer.Interval = [TimeSpan]::FromMilliseconds(50)
    $timer.Add_Tick({
        if (!$state.Pending.IsCompleted) { return }
        $timer.Stop()
        $result = $fallback
        try {
            $output = $state.Worker.EndInvoke($state.Pending)
            if ($output.Count -eq 1 -and $output[0] -is [hashtable]) { $result = $output[0] }
        }
        catch { }
        finally { & $finish }

        & $state.OnDone $result $view.IsKeyboardFocusWithin
    }.GetNewClosure())

    $loginDone = {
        param($Result, [bool]$Focus)
        if ($Result.Error) { & $showError $Result $Focus; return }
        & $state.EndSession
        $state.Session = $Result.Session
        & $showAgenda $Result.Tasks $Result.Message $Focus -Summary $Result.Summary -Attendance $Result.Attendance
    }.GetNewClosure()

    # Operaciones del servicio de tareas en un runspace aparte. Lista cerrada de comandos; el token no sale del worker
    # y los errores llegan como Código + mensaje saneado del servicio (Exception.Data['MoodleCode']).
    $operation = {
        param($Directory, [string]$Command, [hashtable]$Arguments, $Handler, $Dispatcher, $Confirm)
        $ErrorActionPreference = 'Stop'
        function Fail([string]$Message, [int]$Code) { throw $Message }
        . (Join-Path $Directory 'Maestro.Academia.ps1')
        . (Join-Path $Directory 'Maestro.Academia.Moodle.ps1')
        try {
            if ($Handler) { $Arguments.NewHttpHandler = $Handler }
            # La confirmación corre en el hilo WPF; el worker espera su único booleano.
            if ($Confirm) { $Arguments.ConfirmAction = { param($Prompt) $Dispatcher.Invoke($Confirm, [object[]]@(, $Prompt)) -eq $true }.GetNewClosure() }
            switch ($Command) {
                'Detail' { return @{ Value = Get-MaestroMoodleTaskDetail @Arguments } }
                'DownloadSubmission' { return @{ Value = Save-MaestroMoodleTaskAttachment @Arguments -FromSubmission } }
                'Submit' { return @{ Value = Invoke-MaestroMoodleTaskSubmission @Arguments } }
                'Delegate' {
                    Import-Module (Join-Path $Directory 'Maestro.Academia.Delegation.psm1') -Force
                    $task = $Arguments
                    $reader = { param($Profile, $CourseId, $TaskId)
                        @{ Profile = $Profile; CourseId = $CourseId; TaskId = $TaskId; Title = $task.Title; Text = $task.Text; Sources = @() } }.GetNewClosure()
                    # Sin Workspace: el módulo no consulta ni lanza Orca y deja el encargo en estado local.
                    return @{ Value = Start-MaestroPreparation -Profile $task.Profile -CourseId $task.CourseId -TaskId $task.TaskId -ReadTask $reader -UserInitiated }
                }
                'Download' {
                    $folder = $Arguments.Folder; $files = $Arguments.Files
                    $Arguments.Remove('Folder'); $Arguments.Remove('Files')
                    $saved = @(foreach ($file in $files) { Save-MaestroMoodleTaskAttachment @Arguments -AttachmentId $file.Id -DestinationPath (Join-Path $folder $file.Name) })
                    return @{ Value = $saved }
                }
            }
            return @{ Code = 'Failed'; Error = 'Operación desconocida.' }
        }
        catch {
            $code = $_.Exception.Data['MoodleCode']
            if ($code) { return @{ Code = [string]$code; Error = $_.Exception.Message } }
            if ($Command -eq 'Delegate') { return @{ Code = 'Failed'; Error = 'No se pudo preparar el encargo: ' + $_.Exception.Message } }
            return @{ Code = 'Failed'; Error = 'No se pudo completar la operación con Moodle. Inténtalo de nuevo.' }
        }
        finally { $Error.Clear() }
    }.ToString()

    $state.RunOperation = {
        param([string]$Command, [string]$Kind, $Row, [hashtable]$Arguments, [string]$Message)
        if ($state.Worker -or (!$state.Session -and $Command -ne 'Delegate')) { return }
        if ($Command -ne 'Delegate') {
            $Arguments.Endpoint = $state.Session.Endpoint
            $Arguments.SecureToken = $state.Session.Token
            $Arguments.CourseId = [long]$Row.Source.CourseId
            $Arguments.TaskId = [long]$Row.Source.Id
        }
        $state.OpRow = $Row
        $state.OnDone = $state.Done[$Kind]
        $state.Worker = [PowerShell]::Create()
        [void]$state.Worker.AddScript($operation).AddArgument($scriptDirectory).AddArgument($Command).AddArgument($Arguments).
            AddArgument($NewHttpHandler).AddArgument($view.Dispatcher).AddArgument($(if ($Command -eq 'Submit') { $state.ConfirmDelegate }))
        $state.Pending = $state.Worker.BeginInvoke()
        $controls.Loading.Visibility = 'Visible'
        & $setActions $null
        if ($Message) { & $setStatus $Message }
        $timer.Start()
    }.GetNewClosure()

    # Tras cualquier operación: cancelada no cambia nada; sesión caducada vuelve al inicio de sesión; cualquier otro
    # fallo (incluido Unverified) descarta el detalle y lo vuelve a pedir antes de permitir un nuevo intento.
    $afterOperation = {
        param($Result, [string]$Success)
        $row = $state.OpRow
        $controls.Loading.Visibility = 'Collapsed'
        $key = "$($row.Source.CourseId)/$($row.Source.Id)"
        if ($Result.Code -eq 'SessionExpired') {
            & $state.EndSession
            & $showPage 'Connection' 'La sesión de Moodle caducó o ya no es válida. Vuelve a iniciar sesión.'
            return
        }
        if ($Result.Code -eq 'Cancelled') { & $setStatus 'Operación cancelada. No se cambió nada en Moodle.'; & $showDetail; return }
        if ($Result.Error) {
            $state.Details.Remove($key)
            & $setStatus $(if ($Result.Code -eq 'Unverified') { $Result.Error + ' Maestro vuelve a consultar el estado.' } else { $Result.Error })
        }
        else {
            if ($Result.Value -and $Result.Value.PSObject.Properties['State']) {
                $state.Details[$key] = $Result.Value
                $updated = & $toRow $Result.Value $row.Due.Date
                $row.Status = $updated.Status; $row.StateText = $updated.StateText; $row.Open = $updated.Open
                $controls.TaskList.Items.Refresh()
            }
            & $setStatus $Success
        }
        & $showDetail
    }.GetNewClosure()

    $state.Done = @{
        Detail = {
            param($Result)
            $row = $state.OpRow
            $controls.Loading.Visibility = 'Collapsed'
            if ($Result.Code -eq 'SessionExpired') { & $afterOperation $Result ''; return }
            if ($Result.Error) { & $setStatus $Result.Error; & $setActions $null; return }
            $state.Details["$($row.Source.CourseId)/$($row.Source.Id)"] = $Result.Value
            # Si mientras tanto se eligió otra tarea, se muestra (y se pide) la actual.
            & $showDetail
        }.GetNewClosure()
        Download = { param($Result) & $afterOperation $Result "Adjuntos guardados en $($state.OpFolder)." }.GetNewClosure()
        DownloadSubmission = { param($Result) & $afterOperation $Result 'Archivo de la entrega guardado.' }.GetNewClosure()
        Prepare = {
            param($Result)
            $text = if ($Result.Value.State -eq 'Draft') { 'Borrador guardado y verificado en Moodle. Revísalo y envíalo cuando esté listo.' }
                else { 'Entrega guardada y verificada en Moodle.' }
            & $afterOperation $Result $text
        }.GetNewClosure()
        Submit = { param($Result) & $afterOperation $Result 'Entrega enviada y verificada en Moodle.' }.GetNewClosure()
        Delegate = {
            param($Result)
            $controls.Loading.Visibility = 'Collapsed'
            $prep = $Result.Value
            if ($Result.Error -or !$prep.Brief) {
                & $setStatus $(if ($Result.Error) { $Result.Error } elseif ($prep.Status -eq 'busy') { 'Ya se está preparando este encargo.' }
                    else { 'Este encargo ya se había registrado; Maestro no lo vuelve a preparar.' })
                & $showDetail; return
            }
            $row = $state.OpRow
            $path = if ($PickSaveFile) { & $PickSaveFile $row } else {
                $dialog = [Microsoft.Win32.SaveFileDialog]::new()
                $dialog.Title = 'Guardar el encargo preparado'
                $dialog.FileName = 'encargo-' + (($row.Title -replace '[^\p{L}\p{Nd}]+', '-').Trim('-')) + '.md'
                $dialog.Filter = 'Markdown (*.md)|*.md|Texto (*.txt)|*.txt'
                if ($dialog.ShowDialog([Windows.Window]::GetWindow($view))) { $dialog.FileName }
            }
            $launched = ' No se lanzó ningún agente ni se escribió en Moodle.'
            if (!$path) { & $setStatus ('Encargo preparado, sin guardar.' + $launched) }
            else {
                try { [IO.File]::WriteAllText([string]$path, $prep.Brief, [Text.UTF8Encoding]::new($false)); & $setStatus ("Encargo guardado en $path." + $launched) }
                catch { & $setStatus 'Windows no pudo guardar el encargo en esa ubicación.' }
            }
            & $showDetail
        }.GetNewClosure()
    }

    $state.RequestDetail = {
        param($Row)
        if ($state.Worker -or !$Row.Source.Id) { return }
        & $state.RunOperation 'Detail' 'Detail' $Row @{}
    }.GetNewClosure()

    # Confirmación en el hilo WPF: tarea, archivos, efecto y declaración antes de devolver un único booleano.
    $confirmUi = if ($ConfirmAction) { $ConfirmAction } else {
        {
            param($Prompt)
            $lines = @("Tarea: $($Prompt.Name)", "Curso: $($Prompt.Course)", '', 'Archivos:')
            $lines += @(foreach ($file in @($Prompt.Files)) { '  • ' + $file.Name + $(if ($file.Size) { " ($([Math]::Max(1, [Math]::Round($file.Size / 1KB))) KB)" }) })
            $lines += ''
            $lines += if ($Prompt.IsFinal) { 'Efecto: se ENVÍA para calificación. Después puede que no puedas modificar la entrega.' }
                else { 'Efecto: se guarda como borrador en Moodle. Todavía no se envía para calificación.' }
            if ($Prompt.StatementRequired) { $lines += @('', 'Al continuar aceptas esta declaración:', [string]$Prompt.Statement) }
            $owner = [Windows.Window]::GetWindow($view)
            $title = if ($Prompt.IsFinal) { 'Confirmar envío final' } else { 'Confirmar borrador' }
            $icon = if ($Prompt.IsFinal) { 'Warning' } else { 'Question' }
            [Windows.MessageBox]::Show($owner, ($lines -join "`n"), $title, 'YesNo', $icon, 'No') -eq 'Yes'
        }.GetNewClosure()
    }
    $state.ConfirmDelegate = [Func[object, object]]$confirmUi

    $controls.DownloadAction.Add_Click({
        $row = $controls.TaskList.SelectedItem
        $detail = $state.Details["$($row.Source.CourseId)/$($row.Source.Id)"]
        $files = @(@($detail.Attachments) | Where-Object { $_ -and $_.CanDownload } | ForEach-Object { @{ Id = $_.Id; Name = $_.Name } })
        if (!$files.Count) { return }
        $folder = if ($PickFolder) { & $PickFolder } else {
            Add-Type -AssemblyName System.Windows.Forms
            $dialog = [Windows.Forms.FolderBrowserDialog]::new()
            $dialog.Description = 'Carpeta donde guardar los adjuntos (no se sobrescribe nada)'
            try { if ($dialog.ShowDialog() -eq 'OK') { $dialog.SelectedPath } } finally { $dialog.Dispose() }
        }
        if (!$folder) { return }
        $state.OpFolder = [string]$folder
        & $state.RunOperation 'Download' 'Download' $row @{ Folder = [string]$folder; Files = $files } 'Descargando adjuntos…'
    }.GetNewClosure())

    $controls.SubmissionFiles.AddHandler([Windows.Controls.Button]::ClickEvent, [Windows.RoutedEventHandler]({
        param($sender, $event)
        $button = $event.OriginalSource
        if ($button -isnot [Windows.Controls.Button] -or !$button.IsEnabled -or $state.Worker -or !$state.Session) { return }
        $row = $controls.TaskList.SelectedItem
        $session = $state.Session
        $detail = $state.Details["$($row.Source.CourseId)/$($row.Source.Id)"]
        $file = $button.DataContext
        if (!$detail -or !$file.CanDownload -or $file -notin $detail.SubmittedFiles) { return }

        $path = if ($PickDownloadFile) { & $PickDownloadFile $file.Name } else {
            $dialog = [Microsoft.Win32.SaveFileDialog]::new()
            $dialog.Title = 'Guardar archivo de la entrega'
            $dialog.FileName = $file.Name
            $dialog.AddExtension = $false
            $dialog.OverwritePrompt = $false
            if ($dialog.ShowDialog([Windows.Window]::GetWindow($view))) { $dialog.FileName }
        }
        if (![object]::ReferenceEquals($session, $state.Session)) { return }
        if (!$path -or ![object]::ReferenceEquals($row, $controls.TaskList.SelectedItem)) {
            & $setStatus 'Descarga cancelada.'
            return
        }
        & $state.RunOperation 'DownloadSubmission' 'DownloadSubmission' $row @{
            AttachmentId = $file.Id; DestinationPath = [string]$path
        } 'Descargando archivo de la entrega…'
    }.GetNewClosure()))

    $controls.PrepareAction.Add_Click({
        $row = $controls.TaskList.SelectedItem
        $path = if ($PickFile) { & $PickFile } else {
            $dialog = [Microsoft.Win32.OpenFileDialog]::new()
            $dialog.Title = 'Archivo para la entrega'
            if ($dialog.ShowDialog([Windows.Window]::GetWindow($view))) { $dialog.FileName }
        }
        if (!$path) { return }
        & $state.RunOperation 'Submit' 'Prepare' $row @{ Action = 'SaveFile'; LiteralPath = [string]$path } 'Preparando la entrega…'
    }.GetNewClosure())

    $controls.DelegateAction.Add_Click({
        $row = $controls.TaskList.SelectedItem
        if (!$row) { return }
        $detail = $state.Details["$($row.Source.CourseId)/$($row.Source.Id)"]
        $source = if ($detail) { $detail } else { $row.Source }
        & $state.RunOperation 'Delegate' 'Delegate' $row @{
            Profile = if ($state.Session) { $state.Session.Profile } else { & $profileOf 'demo' }
            CourseId = if ($state.Session) { [long]$row.Source.CourseId } else { 1 }
            TaskId = if ($state.Session) { [long]$row.Source.Id } else { [long]([string]$row.Source.Id -replace '\D') }
            Title = [string]$row.Title; Text = [string]$source.Description
        } 'Preparando el encargo en tu equipo…'
    }.GetNewClosure())

    $controls.SubmitAction.Add_Click({
        $row = $controls.TaskList.SelectedItem
        & $state.RunOperation 'Submit' 'Submit' $row @{ Action = 'SubmitDraft' } 'Enviando el borrador…'
    }.GetNewClosure())

    $controls.OpenActivityAction.Add_Click({
        if (!$controls.OpenActivityAction.IsEnabled) { return }
        $row = $controls.TaskList.SelectedItem
        $detail = $state.Details["$($row.Source.CourseId)/$($row.Source.Id)"]
        if (!$detail.ActivityUrl) { return }
        try { & $OpenActivity $detail.ActivityUrl | Out-Null }
        catch { & $setStatus 'Windows no pudo abrir la actividad de Moodle en el navegador.' }
    }.GetNewClosure())

    $controls.Consult.Add_Click({
        if ($state.Worker) { return }
        try {
            $advanced = [bool]$controls.Advanced.IsChecked
            $inputBox = if ($advanced) { $controls.Token } else { $controls.Password }
            $url = if ($advanced) { $controls.Endpoint.Text } else { $controls.Site.Text }
            $state.Secret = $inputBox.SecurePassword
            $inputBox.Clear()
            & $showPage 'Loading' 'Conectando con Moodle…'
            [void]$view.Focus()
            $state.Worker = [PowerShell]::Create()
            [void]$state.Worker.AddScript($query).AddArgument($scriptDirectory).AddArgument($url).
                AddArgument($controls.Username.Text).AddArgument($state.Secret).AddArgument($advanced).AddArgument([bool]$controls.Remember.IsChecked).
                AddArgument($CredentialStore).AddArgument($NewHttpHandler)
            $state.OnDone = $loginDone
            $state.Pending = $state.Worker.BeginInvoke()
            $timer.Start()
        }
        catch {
            & $finish
            & $showError $fallback $true
        }
    }.GetNewClosure())

    return $view
}
