function Stop-MaestroMoodleTaskOperation([string]$Code, [string]$Message) {
    $failure = [InvalidOperationException]::new($Message)
    $failure.Data['MoodleCode'] = $Code
    throw $failure
}

function Get-MaestroMoodlePlainSecret([securestring]$Secret) {
    $buffer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($Secret)
    try { [Runtime.InteropServices.Marshal]::PtrToStringBSTR($buffer) }
    finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($buffer) }
}

function New-MaestroMoodleTaskConnection($Endpoint, $SecureToken, $NewHttpHandler, $ExtraSecrets) {
    try { $endpoint = ConvertTo-MaestroMoodleEndpoint ([string]$Endpoint) }
    catch { Stop-MaestroMoodleTaskOperation InvalidEndpoint 'Selecciona el endpoint REST HTTPS exacto de la sesión de Moodle.' }
    if (!$SecureToken -or !$SecureToken.Length) {
        Stop-MaestroMoodleTaskOperation SessionExpired 'Inicia sesión en Moodle para continuar.'
    }
    $token = Get-MaestroMoodlePlainSecret $SecureToken
    if ($token -cnotmatch '\A[!-~]{1,1280}\z' -or $Endpoint.AbsoluteUri.Contains($token)) {
        Stop-MaestroMoodleTaskOperation SessionExpired 'La sesión de Moodle no es válida.'
    }
    $secrets = @($token) + @(foreach ($secret in $ExtraSecrets) {
        if ($secret -and $secret.Length) { Get-MaestroMoodlePlainSecret $secret }
    })
    try { $client = New-MaestroMoodleHttpClient $NewHttpHandler }
    catch { Stop-MaestroMoodleTaskOperation Transport 'No se pudo iniciar la conexión HTTPS con Moodle.' }
    return @{
        Endpoint = $endpoint
        Site = [uri]::new($endpoint, '../../')
        Client = $client
        Token = $token
        Redactions = @(foreach ($secret in $secrets) {
            $secret
            [Net.WebUtility]::UrlEncode($secret)
            [uri]::EscapeDataString($secret)
        })
    }
}

function ConvertTo-MaestroMoodleDisplayText($Connection, [string]$Text, [switch]$Body) {
    $Text = $Text -replace '(?is)<!--.*?(?:-->|$)|<(script|style|iframe|object)\b[^>]*>.*?(?:</\1\s*>|$)', ''
    if ($Body) { $Text = $Text -replace '(?i)<(?:br\b|/(?:p|div|li|h[1-6])\b)[^>]*>', ([string][char]10) }
    $Text = [Net.WebUtility]::HtmlDecode(($Text -replace '(?s)<[^>]*>', ''))
    $Text = $Text -replace '(?i)(?:https?://|//)[^\s<>"]+|(?:\S*[?&])?(?:wstoken|token|privatetoken|sesskey|password)=[^\s<>"]+', '[enlace oculto]'
    foreach ($secret in $Connection.Redactions) { $Text = $Text.Replace($secret, '[oculto]') }
    $Text = $Text -replace '[<>\p{Cf}]', ''
    if ($Body) { return ($Text -replace '[\p{Cc}-[\r\n\t]]', ' ').Trim() }
    return ($Text -replace '[\p{Cc}]', ' ').Trim()
}

function ConvertTo-MaestroMoodleFileName([string]$Name) {
    $Name = ($Name -replace '[<>:"/\\|?*\p{C}]', '_').Trim().TrimEnd('.')
    if (!$Name -or $Name -match '^(?:CON|PRN|AUX|NUL|COM[1-9¹²³]|LPT[1-9¹²³])(?: *\.|$)') {
        $Name = '_' + $Name
    }
    if ($Name.Length -gt 180) { return $Name.Substring(0, 180).TrimEnd('.', ' ') }
    return $Name
}

function Invoke-MaestroMoodleTaskPost($Connection, [uri]$Uri, $Content) {
    try { $response = $Connection.Client.PostAsync($Uri, $Content).GetAwaiter().GetResult() }
    catch {
        if ($_.Exception.GetBaseException() -is [OperationCanceledException]) {
            Stop-MaestroMoodleTaskOperation Timeout 'Moodle no respondió dentro del tiempo de espera.'
        }
        Stop-MaestroMoodleTaskOperation Transport 'No se pudo completar la conexión HTTPS con Moodle.'
    }
    $status = [int]$response.StatusCode
    if ($response.IsSuccessStatusCode -and $status -ne 206) { return $response }
    $response.Dispose()
    if ($status -ge 300 -and $status -lt 400) {
        Stop-MaestroMoodleTaskOperation Redirect 'Moodle devolvió una redirección bloqueada. Comprueba la URL HTTPS oficial.'
    }
    if ($status -eq 401) { Stop-MaestroMoodleTaskOperation SessionExpired 'Moodle rechazó la sesión. Vuelve a iniciar sesión.' }
    if ($status -eq 403) { Stop-MaestroMoodleTaskOperation PermissionDenied 'Moodle denegó esta operación para tu sesión.' }
    if ($status -in @(404, 405)) { Stop-MaestroMoodleTaskOperation Unavailable 'Moodle no ofrece esta operación en la ruta de la sesión.' }
    Stop-MaestroMoodleTaskOperation HttpError "Moodle devolvió un error HTTP ($status)."
}

function New-MaestroMoodleTaskForm([hashtable]$Fields) {
    $values = [Collections.Generic.Dictionary[string,string]]::new()
    foreach ($key in $Fields.Keys) { $values.Add($key, [string]$Fields[$key]) }
    return [Net.Http.FormUrlEncodedContent]::new($values)
}

function Read-MaestroMoodleTaskResponse($Response) {
    try { $data = Read-MaestroMoodleJson $Response }
    catch { Stop-MaestroMoodleTaskOperation InvalidResponse 'Moodle devolvió una respuesta que no se pudo verificar.' }
    if ($data -is [Collections.IDictionary] -and ($data.ContainsKey('exception') -or $data.ContainsKey('errorcode'))) {
        switch ([string]$data['errorcode']) {
            { $_ -in @('invalidtoken', 'expiredtoken', 'invalidtimedtoken', 'invalidsession', 'requireloginerror') } {
                Stop-MaestroMoodleTaskOperation SessionExpired 'Moodle rechazó la sesión. Vuelve a iniciar sesión.'
            }
            { $_ -in @('accessexception', 'nopermissions', 'nopermission', 'required_capability_exception', 'cannotaccess') } {
                if ([string]$data['debuginfo'] -match '\A(?:Invalid token - token expired|Invalid session based token - session not found or expired)\b') {
                    Stop-MaestroMoodleTaskOperation SessionExpired 'Moodle rechazó la sesión. Vuelve a iniciar sesión.'
                }
                Stop-MaestroMoodleTaskOperation PermissionDenied 'Moodle denegó la operación. Comprueba los permisos del servicio.'
            }
            { $_ -in @('servicenotavailable', 'webservicesdisabled', 'wsfunctionnotavailable') } {
                Stop-MaestroMoodleTaskOperation Unavailable 'La operación no está habilitada en este servicio de Moodle.'
            }
            default { Stop-MaestroMoodleTaskOperation Rejected 'Moodle rechazó la operación.' }
        }
    }
    return ,$data
}

function Invoke-MaestroMoodleTaskRest($Connection, [string]$Function, [hashtable]$Fields = @{}) {
    $Fields['wstoken'] = $Connection.Token
    $Fields['wsfunction'] = $Function
    $Fields['moodlewsrestformat'] = 'json'
    $content = New-MaestroMoodleTaskForm $Fields
    $response = $null
    try {
        $response = Invoke-MaestroMoodleTaskPost $Connection $Connection.Endpoint $content
        return ,(Read-MaestroMoodleTaskResponse $response)
    }
    finally {
        if ($response) { $response.Dispose() }
        $content.Dispose()
    }
}

function Get-MaestroMoodleTaskService($Connection) {
    try { $site = Invoke-MaestroMoodleTaskRest $Connection 'core_webservice_get_site_info' }
    catch {
        if ($_.Exception.Data['MoodleCode'] -in @('PermissionDenied', 'Unavailable', 'Rejected')) { return @{} }
        throw
    }
    if ($site -isnot [Collections.IDictionary] -or $site['functions'] -isnot [array]) { return @{} }
    $reported = $null
    if (![uri]::TryCreate([string]$site['siteurl'], [UriKind]::Absolute, [ref]$reported) -or
        $reported.AbsoluteUri.TrimEnd('/') -cne $Connection.Site.AbsoluteUri.TrimEnd('/')) {
        Stop-MaestroMoodleTaskOperation SiteMismatch 'Moodle informó una URL distinta de la sesión configurada.'
    }
    return @{
        Known = $true
        UserId = $site['userid']
        Functions = @(foreach ($functionInfo in $site['functions']) {
            if ($functionInfo -is [Collections.IDictionary] -and $functionInfo['name'] -is [string]) { $functionInfo['name'] }
        })
        Upload = $site['uploadfiles'] -in @(1, '1', $true)
        Download = $site['downloadfiles'] -in @(1, '1', $true)
    }
}

function Read-MaestroMoodleTaskCatalog($Connection, [long]$CourseId = 0) {
    $fields = @{}
    if ($CourseId -gt 0) { $fields['courseids[0]'] = $CourseId }
    $data = Invoke-MaestroMoodleTaskRest $Connection 'mod_assign_get_assignments' $fields
    if ($data -isnot [Collections.IDictionary] -or $data['courses'] -isnot [array] -or $data['warnings'] -isnot [array]) {
        Stop-MaestroMoodleTaskOperation InvalidResponse 'Moodle no devolvió un catálogo de tareas verificable.'
    }
    $ids = [Collections.Generic.HashSet[long]]::new()
    $entries = @(foreach ($course in $data['courses']) {
        if ($course -isnot [Collections.IDictionary] -or $course['assignments'] -isnot [array] -or
            $course['fullname'] -isnot [string] -or [string]$course['id'] -notmatch '^[1-9][0-9]{0,9}$' -or
            ($CourseId -gt 0 -and $course['id'] -ne $CourseId)) {
            Stop-MaestroMoodleTaskOperation InvalidResponse 'Moodle devolvió un curso inesperado.'
        }
        foreach ($assignment in $course['assignments']) {
            if ($assignment -isnot [Collections.IDictionary] -or $assignment['name'] -isnot [string] -or
                [string]$assignment['id'] -notmatch '^[1-9][0-9]{0,9}$' -or
                [string]$assignment['duedate'] -notmatch '^[0-9]{1,12}$' -or
                [long]$assignment['duedate'] -gt [DateTimeOffset]::MaxValue.ToUnixTimeSeconds() -or
                !$ids.Add([long]$assignment['id'])) {
                Stop-MaestroMoodleTaskOperation InvalidResponse 'Moodle devolvió una tarea inesperada.'
            }
            @{ CourseId = [long]$course['id']; Course = $course['fullname']; Data = $assignment }
        }
    })
    return @{ Entries = $entries; Complete = $data['warnings'].Count -eq 0 }
}

function Read-MaestroMoodleTaskStatus($Connection, [long]$TaskId, $Service) {
    if ($Service.Known -and 'mod_assign_get_submission_status' -notin $Service.Functions) {
        return @{ Code = 'Unavailable'; Message = 'El servicio de Moodle no habilita la consulta del estado de entrega.' }
    }
    try {
        $status = Invoke-MaestroMoodleTaskRest $Connection 'mod_assign_get_submission_status' @{ assignid = $TaskId }
        if ($status -isnot [Collections.IDictionary] -or $status['warnings'] -isnot [array]) {
            Stop-MaestroMoodleTaskOperation InvalidResponse 'Moodle no devolvió un estado de entrega verificable.'
        }
        if ($status['warnings'].Count) {
            Stop-MaestroMoodleTaskOperation Partial 'Moodle devolvió información incompleta sobre esta entrega.'
        }
        return @{ Data = $status }
    }
    catch {
        if (!$_.Exception.Data.Contains('MoodleCode') -or $_.Exception.Data['MoodleCode'] -in @('SessionExpired', 'Redirect')) { throw }
        return @{ Code = $_.Exception.Data['MoodleCode']; Message = $_.Exception.Message }
    }
}

function ConvertFrom-MaestroMoodleTaskFlag($Value) {
    # REST serializa PARAM_BOOL de Moodle como 0 o 1.
    if ($Value -is [bool]) { return $Value }
    if ($Value -is [int] -and $Value -in @(0, 1)) { return $Value -eq 1 }
}

function ConvertTo-MaestroMoodleTaskSummary($Connection, $Entry, $Status) {
    $assignment = $Entry.Data
    $attempt = @{}
    if ($Status.Data -and $Status.Data['lastattempt'] -is [Collections.IDictionary]) {
        $attempt = $Status.Data['lastattempt']
    }
    $state = 'Unknown'
    $isTeam = $assignment['teamsubmission'] -eq 1
    if ($isTeam -or $null -ne (ConvertFrom-MaestroMoodleTaskFlag $attempt['submissionsenabled'])) {
        $record = if ($isTeam) { $attempt['teamsubmission'] } else { $attempt['submission'] }
        if (!$isTeam -and $null -eq $record) { $state = 'Pending' }
        elseif ($record -is [Collections.IDictionary]) {
            switch -CaseSensitive ($record['status']) {
                submitted { $state = 'Submitted' }
                draft { $state = 'Draft' }
                { $_ -cin @('new', 'reopened') } { $state = 'Pending' }
            }
        }
    }
    if ($assignment['nosubmissions'] -eq 1 -and $state -ne 'Submitted') { $state = 'NotRequired' }
    $due = [long]$assignment['duedate']
    if ([string]$attempt['extensionduedate'] -match '^[0-9]{1,12}$' -and
        [long]$attempt['extensionduedate'] -le [DateTimeOffset]::MaxValue.ToUnixTimeSeconds()) {
        $due = [Math]::Max($due, [long]$attempt['extensionduedate'])
    }
    return [pscustomobject]@{
        Id = [long]$assignment['id']
        CourseId = $Entry.CourseId
        Course = ConvertTo-MaestroMoodleDisplayText $Connection $Entry.Course
        Name = ConvertTo-MaestroMoodleDisplayText $Connection $assignment['name']
        Timestamp = $due
        Due = $(if ($due) { [DateTimeOffset]::FromUnixTimeSeconds($due).ToLocalTime() })
        State = $state
        StatusCode = $(if ($state -eq 'Unknown') { if ($Status.Code) { $Status.Code } else { 'Unverified' } })
        StatusMessage = $(if ($state -eq 'Unknown') {
            if ($Status.Message) { $Status.Message }
            elseif ($isTeam) { 'Moodle no informó el estado de entrega del equipo.' }
            else { 'Moodle no informó el estado personal de entrega.' }
        })
    }
}

function Get-MaestroMoodleValueHash([string]$Value) {
    $sha = [Security.Cryptography.SHA256]::Create()
    try { [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($Value))).Replace('-', '') }
    finally { $sha.Dispose() }
}

function Get-MaestroMoodleAttachmentPath($Connection, [string]$Url, [long]$SubmissionId) {
    $uri = $null
    $path = $null
    if ($Url -match '\\|[\p{C}]' -or
        ![uri]::TryCreate($Url, [UriKind]::Absolute, [ref]$uri) -or $uri.UserInfo -or $uri.Fragment -or
        $uri.GetLeftPart([UriPartial]::Authority) -cne $Connection.Site.GetLeftPart([UriPartial]::Authority)) { return }
    # Se extrae solo el argumento de archivo. El destino HTTP se construye desde la sesión.
    foreach ($route in @('webservice/pluginfile.php', 'pluginfile.php')) {
        $prefix = $Connection.Site.AbsolutePath + $route
        if ($uri.AbsolutePath.StartsWith($prefix + '/', [StringComparison]::Ordinal)) {
            $encoded = $uri.AbsolutePath.Substring($prefix.Length)
            if ($encoded -match '(?i)%2f|%5c') { return }
            $path = [uri]::UnescapeDataString($encoded)
            break
        }
        if ($uri.AbsolutePath -ceq $prefix -and $uri.Query -match '(?:^\?|&)file=([^&]+)') {
            $path = [uri]::UnescapeDataString($Matches[1].Replace('+', ' '))
            break
        }
    }
    $area = if ($SubmissionId -gt 0) { "assignsubmission_file/submission_files/$SubmissionId" }
        else { 'mod_assign/(?:intro|introattachment|activityattachment)' }
    if ($path -cmatch "\A/[1-9][0-9]*/$area/[^\\%?#\p{C}]+\z" -and
        $path -notmatch '/(?:\.{1,2})(?:/|$)|//|/$' -and !$path.Contains($Connection.Token)) { return $path }
}

function Read-MaestroMoodleTaskDetail($Connection, [long]$CourseId, [long]$TaskId) {
    if ($CourseId -lt 1 -or $TaskId -lt 1) { Stop-MaestroMoodleTaskOperation InvalidSelection 'Selecciona una tarea de Moodle.' }
    $service = Get-MaestroMoodleTaskService $Connection
    $catalog = Read-MaestroMoodleTaskCatalog $Connection $CourseId
    $entry = $catalog.Entries | Where-Object { $_.Data['id'] -eq $TaskId }
    if (!$entry) { Stop-MaestroMoodleTaskOperation Unavailable 'Moodle no devolvió la tarea seleccionada.' }

    $status = Read-MaestroMoodleTaskStatus $Connection $TaskId $service
    $task = ConvertTo-MaestroMoodleTaskSummary $Connection $entry $status
    $assignment = $entry.Data
    $attempt = @{}
    $assignmentData = @{}
    if ($status.Data) {
        if ($status.Data['lastattempt'] -is [Collections.IDictionary]) { $attempt = $status.Data['lastattempt'] }
        if ($status.Data['assignmentdata'] -is [Collections.IDictionary]) { $assignmentData = $status.Data['assignmentdata'] }
    }
    $isTeam = $assignment['teamsubmission'] -eq 1
    $record = if ($isTeam) { $attempt['teamsubmission'] } else { $attempt['submission'] }
    $statusAttachments = $assignmentData['attachments']
    $fileSets = @($assignment['introfiles']) + @($assignment['introattachments']) + @($assignment['activityattachments'])
    if ($statusAttachments -is [Collections.IDictionary]) {
        $fileSets += @($statusAttachments['intro']) + @($statusAttachments['activity'])
    }
    $paths = @{}
    $attachments = @(foreach ($file in $fileSets) {
        if ($file -isnot [Collections.IDictionary] -or $file['filename'] -isnot [string]) { continue }
        $path = Get-MaestroMoodleAttachmentPath $Connection $file['fileurl']
        $id = Get-MaestroMoodleValueHash "$($Connection.Endpoint.AbsoluteUri)|$CourseId|$TaskId|$path|$($file['filename'])"
        if ($paths.ContainsKey($id)) { continue }
        $paths[$id] = $path
        [pscustomobject]@{
            Id = $id
            Name = ConvertTo-MaestroMoodleFileName (ConvertTo-MaestroMoodleDisplayText $Connection $file['filename'])
            Size = $(if ([string]$file['filesize'] -match '^[0-9]{1,18}$') { [long]$file['filesize'] })
            CanDownload = [bool]($path -and (!$service.Known -or $service.Download))
            DownloadMessage = $(if (!$path) { 'Moodle no devolvió una ruta de archivo admitida para este sitio.' }
                elseif ($service.Known -and !$service.Download) { 'El servicio no permite descargar archivos.' })
        }
    })

    $submittedAreas = @(if ($record -is [Collections.IDictionary]) {
        foreach ($plugin in $record['plugins']) {
            if ($plugin -isnot [Collections.IDictionary] -or $plugin['type'] -ne 'file') { continue }
            foreach ($area in $plugin['fileareas']) {
                if ($area -is [Collections.IDictionary] -and $area['area'] -eq 'submission_files') { $area }
            }
        }
    })
    $submittedFiles = @(foreach ($area in $submittedAreas) {
        foreach ($file in $area['files']) {
            if ($file -is [Collections.IDictionary] -and $file['filename'] -is [string]) { $file }
        }
    })
    $teamFilesAvailable = $isTeam -and $submittedAreas.Count -eq 1 -and $submittedAreas[0]['files'] -is [array] -and
        $submittedAreas[0]['files'].Count -eq $submittedFiles.Count
    $submissionId = if ($task.State -eq 'Submitted' -and ($isTeam -or [string]$assignment['teamsubmission'] -eq '0') -and
        [string]$record['id'] -cmatch '\A[1-9][0-9]{0,9}\z') { [long]$record['id'] }
    $statement = ConvertTo-MaestroMoodleDisplayText $Connection $assignment['submissionstatement'] -Body
    $activity = if ($assignmentData['activity'] -is [string]) { $assignmentData['activity'] } else { $assignment['activity'] }
    $description = @(
        ConvertTo-MaestroMoodleDisplayText $Connection $assignment['intro'] -Body
        ConvertTo-MaestroMoodleDisplayText $Connection $activity -Body
    ) | Where-Object { $_ } | Select-Object -Unique

    $plugins = @($assignment['configs'] | Where-Object { $_ -is [Collections.IDictionary] -and $_['subtype'] -eq 'assignsubmission' })
    $fileConfigs = @($plugins | Where-Object { $_['plugin'] -eq 'file' })
    $fileLimits = @($fileConfigs | Where-Object { $_['name'] -eq 'maxfilesubmissions' -and [string]$_['value'] -match '^[1-9][0-9]*$' })
    # Moodle incluye comentarios como plugin de entrega, aunque no acepta contenido de entrega.
    $otherPlugins = @($plugins | Where-Object { $_['plugin'] -notin @('file', 'comments') })
    $draftsKnown = [string]$assignment['submissiondrafts'] -in @('0', '1')
    $teamMode = [string]$assignment['teamsubmission']
    $drafts = $assignment['submissiondrafts'] -eq 1
    $statementRequired = $assignment['requiresubmissionstatement'] -eq 1
    $common = $null
    if (!$service.Known) { $common = 'Moodle no permitió verificar las funciones de escritura de esta sesión.' }
    elseif ($task.State -eq 'Unknown') { $common = $task.StatusMessage }
    elseif (!$catalog.Complete) { $common = 'Moodle devolvió un catálogo incompleto. Maestro requiere verificar la tarea antes de modificar la entrega.' }
    # El guardado REST reemplaza el conjunto de archivos y no acepta una revisión esperada.
    elseif ($isTeam) { $common = 'La edición grupal en Maestro está deshabilitada para proteger los archivos compartidos. Usa «Editar entrega» en Moodle.' }
    elseif ($teamMode -ne '0') { $common = 'Moodle no informó si la entrega es individual o en equipo.' }
    elseif (!$fileConfigs.Count) { $common = 'Moodle no informó que esta tarea admita entrega por archivos.' }
    elseif ($fileLimits.Count -ne 1) { $common = 'Moodle no devolvió un límite de archivos positivo y verificable para esta entrega.' }
    elseif ($otherPlugins.Count) { $common = 'La tarea tiene otros tipos de entrega activos que Maestro no admite. Gestiona la entrega en Moodle.' }
    elseif (!$draftsKnown) { $common = 'Moodle no informó si la tarea usa borradores. Maestro necesita ese dato para confirmar el efecto de la entrega.' }
    elseif ($false -eq (ConvertFrom-MaestroMoodleTaskFlag $attempt['submissionsenabled'])) { $common = 'Moodle indica que la tarea no admite entregas.' }
    elseif ([string]$assignment['requiresubmissionstatement'] -notin @('0','1') -or ($statementRequired -and !$statement)) {
        $common = 'Moodle no devolvió los requisitos completos de la declaración de entrega.'
    }
    $uploadMessage = if ($common) { $common }
        elseif (!$service.Upload) { 'El servicio de Moodle no habilita la subida de archivos.' }
        elseif ('mod_assign_save_submission' -notin $service.Functions) { 'El servicio de Moodle no habilita el guardado de entregas.' }
        elseif ($task.State -ne 'Pending' -or $submittedFiles.Count) { 'La tarea ya tiene una entrega o un borrador. Moodle puede reemplazar archivos al guardar.' }
        elseif (!(ConvertFrom-MaestroMoodleTaskFlag $attempt['caneditowner'])) { 'Moodle no confirma que puedas editar la entrega en este momento.' }
        elseif (!$drafts -and $statementRequired) { 'Esta entrega exige aceptar una declaración que Moodle no admite al guardar directamente.' }
    $submitMessage = if ($common) { $common }
        elseif ('mod_assign_submit_for_grading' -notin $service.Functions) { 'El servicio no habilita el envío final de borradores.' }
        elseif (!$drafts -or $task.State -ne 'Draft' -or !$submittedFiles.Count) {
            'Moodle no confirma un borrador disponible para envío final.'
        }
        elseif (!(ConvertFrom-MaestroMoodleTaskFlag $attempt['cansubmit'])) { 'Moodle no confirma que puedas enviar el borrador en este momento.' }

    $activityUrl = if ($catalog.Complete -and [string]$assignment['course'] -ceq [string]$CourseId -and
        [string]$assignment['cmid'] -cmatch '\A[1-9][0-9]{0,9}\z') {
        # view.php recibe el cmid del catálogo, distinto del id de tarea de las funciones REST.
        [uri]::new($Connection.Site, "mod/assign/view.php?id=$($assignment['cmid'])").AbsoluteUri
    }

    $detail = [pscustomobject]@{
        Id = $task.Id; CourseId = $task.CourseId; Course = $task.Course; Name = $task.Name
        Timestamp = $task.Timestamp; Due = $task.Due; State = $task.State
        StatusCode = $task.StatusCode; StatusMessage = $task.StatusMessage
        ActivityUrl = $activityUrl
        Description = $description -join ([string][char]10 + [char]10)
        Attachments = $attachments
        IsTeam = $isTeam; TeamFilesAvailable = $teamFilesAvailable
        SubmittedFiles = @(foreach ($file in $submittedFiles) {
            $path = if ($submissionId) { Get-MaestroMoodleAttachmentPath $Connection $file['fileurl'] $submissionId }
            if ($path) {
                $relative = ($path -split '/', 6)[5]
                if (($relative -split '/')[-1] -cne $file['filename'] -or
                    ($null -ne $file['filepath'] -and '/' + $relative -cne ([string]$file['filepath'] + $file['filename']))) { $path = $null }
            }
            $id = Get-MaestroMoodleValueHash "$($Connection.Endpoint.AbsoluteUri)|$CourseId|$TaskId|submission|$submissionId|$path|$($file['filename'])|$($file['filesize'])|$($file['timemodified'])"
            $paths[$id] = $path
            [pscustomobject]@{
                Id = $id
                Name = ConvertTo-MaestroMoodleFileName (ConvertTo-MaestroMoodleDisplayText $Connection $file['filename'])
                Size = $(if ([string]$file['filesize'] -match '^[0-9]{1,18}$') { [long]$file['filesize'] })
                CanDownload = [bool]($path -and (!$service.Known -or $service.Download))
                DownloadMessage = $(if ($task.State -eq 'Submitted') {
                    if (!$path) { 'Moodle no ofreció una descarga para este archivo.' }
                    elseif ($service.Known -and !$service.Download) { 'La sesión de Moodle no permite descargar este archivo.' }
                })
            }
        })
        UploadMode = $(if ($draftsKnown) { if ($drafts) { 'SaveDraft' } else { 'SubmitFile' } })
        CanUpload = !$uploadMessage; UploadMessage = $uploadMessage
        CanSubmit = !$submitMessage; SubmitMessage = $submitMessage
        StatementRequired = $statementRequired; Statement = $statement
    }
    $revision = Get-MaestroMoodleValueHash (ConvertTo-Json -Depth 12 -Compress -InputObject @(
        $task.Name, $task.Course, $task.Timestamp, $task.State, $assignment['submissiondrafts'],
        $assignment['requiresubmissionstatement'], $assignment['submissionstatement'], $record
    ))
    $submission = $null
    if ($record -is [Collections.IDictionary]) {
        $fileMetadata = @(foreach ($file in ($submittedFiles | Sort-Object { $_['filepath'] }, { $_['filename'] })) {
            ,@($file['filepath'], $file['filename'], $file['filesize'], $file['timemodified'])
        })
        $submission = Get-MaestroMoodleValueHash (ConvertTo-Json -Depth 5 -Compress -InputObject @(
            $record['id'], $record['attemptnumber'], $fileMetadata
        ))
    }
    return @{ Detail = $detail; Paths = $paths; Revision = $revision; Files = $submittedFiles; Submission = $submission }
}

function Get-MaestroMoodleTaskDetail {
    param([uri]$Endpoint, [securestring]$SecureToken, [long]$CourseId, [long]$TaskId,
        [scriptblock]$NewHttpHandler = { New-MaestroMoodleHttpHandler }, [securestring[]]$ExtraSecrets)
    $connection = New-MaestroMoodleTaskConnection $Endpoint $SecureToken $NewHttpHandler $ExtraSecrets
    try { return (Read-MaestroMoodleTaskDetail $connection $CourseId $TaskId).Detail }
    finally { $connection.Client.Dispose() }
}

function Save-MaestroMoodleTaskAttachment {
    param([uri]$Endpoint, [securestring]$SecureToken, [long]$CourseId, [long]$TaskId,
        [string]$AttachmentId, [string]$DestinationPath,
        [scriptblock]$NewHttpHandler = { New-MaestroMoodleHttpHandler }, [securestring[]]$ExtraSecrets, [switch]$FromSubmission)
    $connection = New-MaestroMoodleTaskConnection $Endpoint $SecureToken $NewHttpHandler $ExtraSecrets
    $limit = 64MB
    $connection.Client.MaxResponseContentBufferSize = $limit
    $content = $response = $null
    try {
        $task = Read-MaestroMoodleTaskDetail $connection $CourseId $TaskId
        $files = if ($FromSubmission) { $task.Detail.SubmittedFiles } else { $task.Detail.Attachments }
        $selectedFiles = @($files | Where-Object Id -ceq $AttachmentId)
        if ($selectedFiles.Count -ne 1 -or ($FromSubmission -and $task.Detail.State -ne 'Submitted')) {
            Stop-MaestroMoodleTaskOperation InvalidSelection 'El archivo seleccionado ya no está disponible para esta tarea.'
        }
        $attachment = $selectedFiles[0]
        if (!$attachment.CanDownload) { Stop-MaestroMoodleTaskOperation Unavailable $attachment.DownloadMessage }
        # shortcut: transferencia en búfer de hasta 64 MiB, usar streaming con límite y cancelación si se necesitan adjuntos mayores.
        if ($attachment.Size -gt $limit) { Stop-MaestroMoodleTaskOperation FileTooLarge 'Este archivo supera el límite de 64 MiB de Maestro.' }
        if ($DestinationPath -notmatch '^[a-zA-Z]:[\\/]' -or $DestinationPath.Substring(2).Contains(':') -or [IO.Path]::GetFileName($DestinationPath) -cne
            (ConvertTo-MaestroMoodleFileName ([IO.Path]::GetFileName($DestinationPath)))) {
            Stop-MaestroMoodleTaskOperation InvalidFile 'Elige un archivo de destino válido en una carpeta local.'
        }
        $content = New-MaestroMoodleTaskForm @{ token = $connection.Token; file = $task.Paths[$attachment.Id] }
        $response = Invoke-MaestroMoodleTaskPost $connection ([uri]::new($connection.Site, 'webservice/pluginfile.php')) $content
        if (!$response.Content.Headers.ContentDisposition) {
            if ($response.Content.Headers.ContentType.MediaType -eq 'application/json') { $null = Read-MaestroMoodleTaskResponse $response }
            Stop-MaestroMoodleTaskOperation InvalidResponse 'Moodle no devolvió un archivo descargable.'
        }
        $bytes = $response.Content.ReadAsByteArrayAsync().GetAwaiter().GetResult()
        if ($null -ne $attachment.Size -and $bytes.Length -ne $attachment.Size) {
            Stop-MaestroMoodleTaskOperation InvalidResponse 'El archivo devuelto por Moodle tiene un tamaño distinto del esperado.'
        }
        $temporary = $null
        try {
            $full = [IO.Path]::GetFullPath($DestinationPath)
            $candidate = [IO.Path]::Combine([IO.Path]::GetDirectoryName($full), ('.maestro-' + [guid]::NewGuid().ToString('N') + '.download'))
            $stream = [IO.File]::Open($candidate, [IO.FileMode]::CreateNew)
            $temporary = $candidate
            try { $stream.Write($bytes, 0, $bytes.Length) }
            finally { $stream.Dispose() }
            [IO.File]::Move($temporary, $full)
            $temporary = $null
        }
        catch { Stop-MaestroMoodleTaskOperation FileWrite 'No se pudo guardar el archivo. Comprueba la carpeta y elige un destino libre.' }
        finally { if ($temporary) { try { [IO.File]::Delete($temporary) } catch { } } }
        return [pscustomobject]@{ Path = $full; Size = $bytes.Length }
    }
    finally {
        if ($response) { $response.Dispose() }
        if ($content) { $content.Dispose() }
        $connection.Client.Dispose()
    }
}

function Send-MaestroMoodleTaskDraftFile($Connection, $Stream, [string]$FileName) {
    $content = [Net.Http.MultipartFormDataContent]::new()
    $response = $null
    try {
        $content.Add([Net.Http.StringContent]::new($Connection.Token), 'token')
        $content.Add([Net.Http.StringContent]::new('0'), 'itemid')
        $content.Add([Net.Http.StreamContent]::new($Stream), 'file_1', $FileName)
        $response = Invoke-MaestroMoodleTaskPost $Connection ([uri]::new($Connection.Site, 'webservice/upload.php')) $content
        $data = Read-MaestroMoodleTaskResponse $response
        if ($data -isnot [array] -or $data.Count -ne 1 -or $data[0] -isnot [Collections.IDictionary] -or
            $data[0].ContainsKey('error') -or $data[0].ContainsKey('errortype') -or
            $data[0]['component'] -ne 'user' -or $data[0]['filearea'] -ne 'draft' -or
            $data[0]['filename'] -cne $FileName -or $data[0]['filepath'] -ne '/' -or
            [string]$data[0]['itemid'] -notmatch '^[1-9][0-9]{0,9}$') {
            Stop-MaestroMoodleTaskOperation FileRejected 'Moodle no confirmó el archivo en su área temporal. Comprueba el tipo y el tamaño permitidos.'
        }
        return [long]$data[0]['itemid']
    }
    finally {
        if ($response) { $response.Dispose() }
        $content.Dispose()
    }
}

function Invoke-MaestroMoodleTaskSubmission {
    param([uri]$Endpoint, [securestring]$SecureToken, [long]$CourseId, [long]$TaskId,
        [ValidateSet('SaveFile', 'SubmitDraft')][string]$Action, [string]$LiteralPath, [scriptblock]$ConfirmAction,
        [scriptblock]$NewHttpHandler = { New-MaestroMoodleHttpHandler }, [securestring[]]$ExtraSecrets)
    if (!$ConfirmAction -or !$Action -or ($Action -eq 'SubmitDraft' -and $LiteralPath)) {
        Stop-MaestroMoodleTaskOperation ConfirmationRequired 'La operación requiere una confirmación explícita de la tarea y del archivo.'
    }
    $connection = New-MaestroMoodleTaskConnection $Endpoint $SecureToken $NewHttpHandler $ExtraSecrets
    $stream = $mutex = $null
    $locked = $false
    try {
        $task = Read-MaestroMoodleTaskDetail $connection $CourseId $TaskId
        $detail = $task.Detail
        if ($detail.State -eq 'Unknown') { Stop-MaestroMoodleTaskOperation $detail.StatusCode $detail.StatusMessage }
        if ($Action -eq 'SaveFile') {
            if (!$detail.CanUpload) { Stop-MaestroMoodleTaskOperation Unavailable $detail.UploadMessage }
            try {
                if ($LiteralPath -notmatch '^[a-zA-Z]:[\\/]' -or $LiteralPath.Substring(2).Contains(':')) { throw 'Ruta no válida.' }
                $selectedPath = [IO.Path]::GetFullPath($LiteralPath)
                $stream = [IO.File]::Open($selectedPath, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
                $size = $stream.Length
                if (!$size) { throw 'Archivo vacío.' }
            }
            catch { Stop-MaestroMoodleTaskOperation InvalidFile 'Elige un archivo local no vacío que Maestro pueda leer.' }
            $selectedName = [IO.Path]::GetFileName($selectedPath)
            # shortcut: nombre ASCII en multipart de .NET Framework, usar UTF-8 directo si se cambia el transporte.
            $name = ConvertTo-MaestroMoodleFileName (($selectedName.Normalize([Text.NormalizationForm]::FormD) -replace '\p{Mn}', '') -replace '[^\x20-\x7e]', '_')
            $visibleFiles = @([pscustomobject]@{
                Name = ConvertTo-MaestroMoodleDisplayText $connection $name
                Size = $size
                SelectedName = ConvertTo-MaestroMoodleDisplayText $connection $selectedName
            })
            $kind = $detail.UploadMode
        }
        else {
            if (!$detail.CanSubmit) { Stop-MaestroMoodleTaskOperation Unavailable $detail.SubmitMessage }
            $visibleFiles = $detail.SubmittedFiles
            $kind = 'SubmitDraft'
        }
        $prompt = [pscustomobject]@{
            Kind = $kind; IsFinal = $kind -ne 'SaveDraft'; TaskId = $TaskId; CourseId = $CourseId
            Name = $detail.Name; Course = $detail.Course; Files = $visibleFiles
            StatementRequired = $kind -eq 'SubmitDraft' -and $detail.StatementRequired
            Statement = $(if ($kind -eq 'SubmitDraft' -and $detail.StatementRequired) { $detail.Statement })
        }
        # El llamador debe mostrar el efecto y los archivos del prompt antes de devolver un único booleano.
        try { $answer = & $ConfirmAction $prompt }
        catch { Stop-MaestroMoodleTaskOperation ConfirmationRequired 'Maestro no pudo obtener la confirmación de esta operación.' }
        if ($answer -isnot [bool] -or !$answer) { Stop-MaestroMoodleTaskOperation Cancelled 'Operación cancelada.' }

        $key = Get-MaestroMoodleValueHash "$($connection.Endpoint.AbsoluteUri)|$TaskId"
        $mutex = [Threading.Mutex]::new($false, "Local\MaestroMoodleTask-$key")
        try { $locked = $mutex.WaitOne(0) }
        catch [Threading.AbandonedMutexException] { $locked = $true }
        if (!$locked) { Stop-MaestroMoodleTaskOperation Conflict 'Hay otra operación de Maestro en curso para esta tarea.' }

        if ($Action -eq 'SaveFile') {
            $current = Read-MaestroMoodleTaskDetail $connection $CourseId $TaskId
            if ($current.Revision -cne $task.Revision -or !$current.Detail.CanUpload) {
                Stop-MaestroMoodleTaskOperation Conflict 'La tarea cambió desde la confirmación. Revisa su estado antes de continuar.'
            }
            $itemId = Send-MaestroMoodleTaskDraftFile $connection $stream $name
        }
        $current = Read-MaestroMoodleTaskDetail $connection $CourseId $TaskId
        if ($current.Revision -cne $task.Revision -or
            ($Action -eq 'SaveFile' -and !$current.Detail.CanUpload) -or
            ($Action -eq 'SubmitDraft' -and !$current.Detail.CanSubmit)) {
            Stop-MaestroMoodleTaskOperation Conflict 'La tarea cambió desde la confirmación. Revisa su estado antes de continuar.'
        }

        $function = 'mod_assign_submit_for_grading'
        $fields = @{ assignmentid = $TaskId }
        $expected = 'Submitted'
        if ($Action -eq 'SaveFile') {
            $function = 'mod_assign_save_submission'
            $fields['plugindata[files_filemanager]'] = $itemId
            if ($kind -eq 'SaveDraft') { $expected = 'Draft' }
        }
        else { $fields['acceptsubmissionstatement'] = [int]$detail.StatementRequired }
        $writeCode = $writeMessage = $null
        try {
            $warnings = Invoke-MaestroMoodleTaskRest $connection $function $fields
            if ($warnings -isnot [array] -or $warnings.Count) { $writeCode = 'Rejected' }
        }
        catch {
            $writeCode = $_.Exception.Data['MoodleCode']
            if ($writeCode) { $writeMessage = $_.Exception.Message }
        }
        try { $after = Read-MaestroMoodleTaskDetail $connection $CourseId $TaskId }
        catch {
            if ($writeCode -eq 'SessionExpired') { throw }
            Stop-MaestroMoodleTaskOperation Unverified 'No se pudo verificar el resultado en Moodle. Consulta el estado antes de reintentar.'
        }
        $filesMatch = if ($Action -eq 'SubmitDraft') { $after.Submission -ceq $task.Submission }
            else { $after.Files.Count -eq 1 -and $after.Files[0]['filename'] -ceq $name -and $after.Files[0]['filesize'] -eq $size }
        if ($after.Detail.State -eq $expected -and $filesMatch) {
            return $after.Detail
        }
        if ($writeCode -in @('Rejected', 'PermissionDenied', 'SessionExpired', 'Unavailable') -and
            $after.Revision -ceq $task.Revision) {
            if (!$writeMessage) { $writeMessage = 'Moodle rechazó la operación.' }
            Stop-MaestroMoodleTaskOperation $writeCode "$writeMessage La consulta posterior conserva el estado anterior."
        }
        Stop-MaestroMoodleTaskOperation Unverified 'Moodle no confirmó el resultado esperado. Consulta el estado antes de reintentar.'
    }
    finally {
        if ($locked) { $mutex.ReleaseMutex() }
        if ($mutex) { $mutex.Dispose() }
        if ($stream) { $stream.Dispose() }
        $connection.Client.Dispose()
    }
}

function Get-MaestroMoodleTasks {
    param([uri]$Endpoint, [securestring]$SecureToken, [scriptblock]$NewHttpHandler = { New-MaestroMoodleHttpHandler },
        [securestring[]]$ExtraSecrets, [switch]$IncludeAttendance)
    $connection = New-MaestroMoodleTaskConnection $Endpoint $SecureToken $NewHttpHandler $ExtraSecrets
    try {
        $service = Get-MaestroMoodleTaskService $connection
        $catalog = Read-MaestroMoodleTaskCatalog $connection
        $tasks = @(foreach ($entry in $catalog.Entries) {
            $status = if ($entry.Data['nosubmissions'] -eq 1) { @{} }
                else { Read-MaestroMoodleTaskStatus $connection $entry.Data['id'] $service }
            ConvertTo-MaestroMoodleTaskSummary $connection $entry $status
        })
        $tasks = @($tasks | Sort-Object { $_.Timestamp -eq 0 }, Timestamp, Course, Name)
        $pending = @($tasks | Where-Object State -in @('Pending', 'Draft'))
        $unknown = @($tasks | Where-Object State -eq 'Unknown').Count
        $attendance = if ($IncludeAttendance) {
            try { Read-MaestroMoodleAttendance $connection $service }
            catch {
                if (!$_.Exception.Data['MoodleCode']) { throw }
            }
        }
        return [pscustomobject]@{
            Tasks = $tasks
            Pending = $pending
            PendingCount = $(if ($catalog.Complete -and !$unknown) { $pending.Count })
            UnknownCount = $unknown
            CatalogComplete = $catalog.Complete
            Attendance = $attendance
            Message = $(if (!$catalog.Complete -or $unknown) { 'Moodle devolvió una lista o estados incompletos. El total de pendientes no está confirmado.' })
        }
    }
    finally { $connection.Client.Dispose() }
}
