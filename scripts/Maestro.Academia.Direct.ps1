function Write-MaestroAcademiaPendingRows($Tasks) {
    $states = @{ Pending = 'Pendiente'; Draft = 'Lista para revisar'; Unknown = 'Desconocido' }
    Write-Output 'Curso | Tarea | Vencimiento | Estado'
    foreach ($task in $Tasks) {
        if (!$states.ContainsKey($task.State)) { continue }
        $due = if ($task.Due) { $task.Due.ToString('yyyy-MM-dd HH:mm zzz', [Globalization.CultureInfo]::InvariantCulture) }
            else { 'Sin fecha' }
        Write-Output ('{0} | {1} | {2} | {3}' -f $task.Course, $task.Name, $due, $states[$task.State])
    }
}

function Invoke-MaestroAcademiaDirect($Cli) {
    if ($Cli.Demo) {
        Write-Output 'Academia | DEMO local | Datos ficticios | Sin conexión'
        $tasks = Get-MaestroAcademiaDemoTasks | ForEach-Object {
            @{ Course = $_.Course; Name = $_.Title; Due = [DateTimeOffset]$_.Due; State = 'Pending' }
        }
        Write-MaestroAcademiaPendingRows $tasks
        return
    }

    # La bóveda guarda una huella por sitio y cuenta, sin un selector predeterminado.
    $missing = @()
    if (!$Cli.MoodleUrl) { $missing += '--url <sitio HTTPS>' }
    if (!$Cli.MoodleAccount) { $missing += '--cuenta <usuario>' }
    if ($missing.Count) {
        Fail "Indica $($missing -join ' y '). Guarda la sesión correspondiente desde Academia (GUI)."
    }
    . (Join-Path $PSScriptRoot 'Maestro.Academia.Moodle.ps1')
    . (Join-Path $PSScriptRoot 'Maestro.Academia.Login.ps1')
    $site = ConvertTo-MaestroMoodleSite $Cli.MoodleUrl
    if (!$site -or $site.AbsolutePath.EndsWith('/webservice/rest/server.php/', [StringComparison]::OrdinalIgnoreCase)) {
        Fail 'Indica con --url la dirección HTTPS base del sitio Moodle, sin usuario, parámetros ni fragmento.'
    }
    $account = $Cli.MoodleAccount.Trim()
    if (!$account -or $account.Length -gt 255 -or $account -match '[\p{C}]') {
        Fail 'Indica con --cuenta un nombre de usuario válido de Moodle.'
    }
    $endpoint = ConvertTo-MaestroMoodleEndpoint ([uri]::new($site, 'webservice/rest/server.php')).AbsoluteUri
    $binding = Get-MaestroMoodleEndpointBinding $endpoint $account
    try {
        $store = Get-MaestroAcademiaCredentialStore
        $token = & $store.ReadMobile $binding
    }
    catch { Fail 'No se pudo leer la sesión guardada de Academia.' 1 }
    if (!$token) {
        Fail 'No hay una sesión guardada para ese sitio y cuenta. En Academia (GUI), conecta Moodle y guarda la sesión.' 1
    }
    try {
        if ($Cli.Subcommand -eq 'asistencia') {
            $connection = New-MaestroMoodleTaskConnection $endpoint $token { New-MaestroMoodleHttpHandler } @()
            try { Format-MaestroMoodleAttendance @(Read-MaestroMoodleAttendance $connection (Get-MaestroMoodleTaskService $connection)) }
            finally { $connection.Client.Dispose() }
            return
        }
        $result = Get-MaestroMoodleTasks -Endpoint $endpoint -SecureToken $token
        if ($result.PendingCount -eq 0) { Write-Output 'Sin tareas pendientes.'; return }
        if ($result.Message) { Write-Output $result.Message }
        Write-MaestroAcademiaPendingRows $result.Tasks
    }
    catch {
        switch ($_.Exception.Data['MoodleCode']) {
            'SessionExpired' { Fail 'La sesión de Moodle venció o fue rechazada. Conecta Moodle de nuevo en Academia (GUI) y guarda la sesión.' 1 }
            'SiteMismatch' { Fail 'Moodle informó un sitio distinto al de la sesión guardada. Comprueba el sitio desde Academia (GUI).' 1 }
            default { Fail 'No se pudo completar la consulta de solo lectura en Moodle. Revisa la conexión y los permisos de tu cuenta.' 1 }
        }
    }
    finally { $token.Dispose() }
}
