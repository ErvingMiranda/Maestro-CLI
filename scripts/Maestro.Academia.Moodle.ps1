function ConvertTo-MaestroMoodleEndpoint([string]$Value) {
    $endpoint = $null
    # Solo se acepta la URL completa del servicio REST, sin datos de autenticacion.
    if ($Value -notmatch '\Ahttps://[a-z0-9.-]+(?::[0-9]{1,5})?/(?:[a-z0-9._~-]+/)*webservice/rest/server\.php\z' -or
        $Value -match '/\.{1,2}/' -or
        -not [Uri]::TryCreate($Value, [UriKind]::Absolute, [ref]$endpoint) -or
        $endpoint.Port -lt 1 -or
        -not $endpoint.AbsolutePath.EndsWith('/webservice/rest/server.php', [StringComparison]::Ordinal)) {
        Fail 'Indica con --url el endpoint HTTPS oficial de Web services de Moodle, sin usuario, consulta ni fragmento.' 2
    }
    return $endpoint
}

function Get-MaestroMoodleEndpointBinding([uri]$Endpoint, [string]$MobileAccount) {
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        $value = $Endpoint.AbsoluteUri
        $prefix = 'moodle-rest-sha256:'
        if ($MobileAccount) {
            $prefix = 'moodle-mobile-sha256:'
            $value += "`n" + $MobileAccount
        }
        return $prefix + [BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($value))).Replace('-', '')
    }
    finally { $sha.Dispose() }
}

function New-MaestroMoodleHttpHandler {
    $handler = [Net.Http.HttpClientHandler]::new()
    $handler.AllowAutoRedirect = $false
    $handler.UseCookies = $false
    $handler.UseDefaultCredentials = $false
    $handler.UseProxy = $false
    return $handler
}

function New-MaestroMoodleHttpClient([scriptblock]$NewHttpHandler) {
    Add-Type -AssemblyName System.Net.Http, System.Web.Extensions -ErrorAction Stop
    if ($null -ne [Net.ServicePointManager]::ServerCertificateValidationCallback) {
        throw 'Se requiere la validacion TLS predeterminada.'
    }
    $client = [Net.Http.HttpClient]::new((& $NewHttpHandler))
    $client.Timeout = [TimeSpan]::FromSeconds(15)
    $client.MaxResponseContentBufferSize = 4MB
    return $client
}

function Read-MaestroMoodleJson($Response) {
    $json = [Web.Script.Serialization.JavaScriptSerializer]::new()
    $json.MaxJsonLength = 4MB
    $json.RecursionLimit = 64
    return ,($json.DeserializeObject($Response.Content.ReadAsStringAsync().GetAwaiter().GetResult()))
}

function ConvertFrom-MaestroMoodleAgenda($Data) {
    $invalid = 'Moodle devolvio una respuesta inesperada para cursos y tareas.'
    if ($Data -isnot [Collections.IDictionary]) { Fail $invalid 1 }
    if ($Data.ContainsKey('exception') -or $Data.ContainsKey('errorcode')) {
        if ($Data['errorcode'] -eq 'invalidtoken') {
            Fail 'Moodle rechazo el token. Comprueba su vigencia y que corresponda al servicio autorizado.' 1
        }
        Fail 'Moodle rechazo la consulta. Confirma que Web services permita mod_assign_get_assignments a tu usuario.' 1
    }
    if ($Data['courses'] -isnot [array] -or $Data['warnings'] -isnot [array]) { Fail $invalid 1 }
    if ($Data['warnings'].Length -gt 0) {
        Fail 'Moodle devolvio un resultado incompleto. Comprueba los permisos de lectura en tus cursos y tareas.' 1
    }

    $courses = [Collections.Generic.List[object]]::new()
    $tasks = [Collections.Generic.List[object]]::new()
    foreach ($course in $Data['courses']) {
        if ($course -isnot [Collections.IDictionary] -or $course['fullname'] -isnot [string] -or
            [string]::IsNullOrWhiteSpace($course['fullname']) -or $course['assignments'] -isnot [array]) { Fail $invalid 1 }
        $courses.Add([pscustomobject]@{ Name = $course['fullname']; Count = $course['assignments'].Length })
        foreach ($task in $course['assignments']) {
            if ($task -isnot [Collections.IDictionary] -or $task['name'] -isnot [string] -or
                [string]::IsNullOrWhiteSpace($task['name'])) { Fail $invalid 1 }

            $timestamp = $task['duedate']
            if (($timestamp -isnot [int] -and $timestamp -isnot [long]) -or
                $timestamp -lt 0 -or $timestamp -gt [DateTimeOffset]::MaxValue.ToUnixTimeSeconds()) { Fail $invalid 1 }
            $tasks.Add([pscustomobject]@{
                Course = $course['fullname']
                Name = $task['name']
                Timestamp = $timestamp
            })
        }
    }
    return @{ Courses = $courses; Tasks = $tasks }
}

function Get-MaestroMoodleAgenda {
    param(
        [uri]$Endpoint,
        [securestring]$SecureToken,
        [scriptblock]$NewHttpHandler = { New-MaestroMoodleHttpHandler },
        [securestring[]]$ExtraSecrets
    )

    $client = $form = $response = $plainToken = $null
    $tokenBuffer = [IntPtr]::Zero
    try {
        try {
            $client = New-MaestroMoodleHttpClient $NewHttpHandler
            $tokenBuffer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secureToken)
            $plainToken = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($tokenBuffer)
            [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($tokenBuffer)
            $tokenBuffer = [IntPtr]::Zero

            if ($plainToken -cnotmatch '\A[!-~]{1,1280}\z') {
                throw 'Formato de token invalido.'
            }
            if ($Endpoint.AbsoluteUri.IndexOf($plainToken, [StringComparison]::Ordinal) -ge 0) {
                throw 'La URL contiene el token.'
            }
            $fields = [Collections.Generic.Dictionary[string,string]]::new()
            $fields.Add('wsfunction', 'mod_assign_get_assignments')
            $fields.Add('moodlewsrestformat', 'json')
            $fields.Add('wstoken', $plainToken)
            $form = [Net.Http.FormUrlEncodedContent]::new($fields)
            $fields.Clear()
            $response = $client.PostAsync($Endpoint, $form).GetAwaiter().GetResult()
        }
        catch {
            if ($_.Exception.GetBaseException() -is [OperationCanceledException]) {
                Fail 'La consulta de Moodle supero el tiempo de espera.' 1
            }
            Fail 'No se pudo completar la conexion HTTPS con Moodle. Comprueba la URL, el certificado y la disponibilidad del servicio.' 1
        }

        $status = [int]$response.StatusCode
        if ($status -ge 300 -and $status -lt 400) {
            Fail 'Moodle devolvio una redireccion bloqueada. Confirma con soporte la URL final autorizada.' 1
        }
        if ($status -in @(401, 403)) {
            Fail 'Moodle denego el acceso. Confirma el token y el permiso de lectura del servicio.' 1
        }
        if (-not $response.IsSuccessStatusCode) { Fail "El servicio de Moodle devolvio un error HTTP ($status)." 1 }

        try {
            $data = Read-MaestroMoodleJson $response
        }
        catch { Fail 'Moodle devolvio una respuesta que no se pudo leer como JSON.' 1 }

        # La salida usa solo nombres y fechas. Nunca imprime errores, URLs ni el JSON del servidor.
        $agenda = ConvertFrom-MaestroMoodleAgenda $data
        $secrets = @($plainToken) + @(foreach ($extra in $ExtraSecrets) {
            if (!$extra -or !$extra.Length) { continue }
            $buffer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($extra)
            try { [Runtime.InteropServices.Marshal]::PtrToStringBSTR($buffer) }
            finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($buffer) }
        })
        $redactions = @(foreach ($secret in $secrets) {
            $secret
            [Net.WebUtility]::UrlEncode($secret)
            [Uri]::EscapeDataString($secret)
        })
        $cleanName = {
            param([string]$Name)
            foreach ($secret in $redactions) { $Name = $Name.Replace($secret, '[oculto]') }
            $Name = [Net.WebUtility]::HtmlDecode($Name)
            foreach ($secret in $redactions) { $Name = $Name.Replace($secret, '[oculto]') }
            return ($Name -replace '[\p{C}]', ' ').Trim()
        }
        foreach ($course in $agenda.Courses) { $course.Name = & $cleanName $course.Name }
        foreach ($task in $agenda.Tasks) {
            $task.Name = & $cleanName $task.Name
            $task.Course = & $cleanName $task.Course
        }

        return $agenda
    }
    finally {
        if ($tokenBuffer -ne [IntPtr]::Zero) { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($tokenBuffer) }
        if ($response) { $response.Dispose() }
        if ($form) { $form.Dispose() }
        if ($client) { $client.Dispose() }
        $plainToken = $null
    }
}

. (Join-Path $PSScriptRoot 'Maestro.Academia.Moodle.Tasks.ps1')
. (Join-Path $PSScriptRoot 'Maestro.Academia.Moodle.Attendance.ps1')

function Invoke-MaestroMoodleAgenda([string]$Url) {
    $endpoint = ConvertTo-MaestroMoodleEndpoint $Url
    $binding = Get-MaestroMoodleEndpointBinding $endpoint
    $secureToken = $null
    try {
        try {
            $store = Get-MaestroAcademiaCredentialStore
            $secureToken = & $store.ReadBound $Binding
        }
        catch { Fail 'Academia no pudo consultar su registro de credenciales local.' 1 }
        if ($null -eq $secureToken) {
            Fail 'No hay token vinculado a esta URL. Usa academia moodle recordar con la URL oficial autorizada.' 1
        }

        $agenda = Get-MaestroMoodleAgenda -Endpoint $endpoint -SecureToken $secureToken
        Write-Output 'Academia | Moodle | Solo lectura'
        Write-Output 'Cursos'
        if ($agenda.Courses.Count -eq 0) { Write-Output 'Sin cursos devueltos.' }
        foreach ($course in ($agenda.Courses | Sort-Object Name)) {
            $count = if ($course.Count -eq 0) { 'sin tareas visibles' } else { "$($course.Count) tarea(s)" }
            Write-Output ("  {0} | {1}" -f $course.Name, $count)
        }
        Write-Output ''
        Write-Output 'Vencimientos (hora local del equipo)'
        if ($agenda.Tasks.Count -eq 0) { Write-Output 'Sin tareas visibles.' }
        foreach ($task in ($agenda.Tasks | Sort-Object { $_.Timestamp -eq 0 }, Timestamp, Course, Name)) {
            $due = if ($task.Timestamp -eq 0) { 'Sin fecha' } else {
                [DateTimeOffset]::FromUnixTimeSeconds($task.Timestamp).ToLocalTime().ToString('yyyy-MM-dd HH:mm:ss zzz', [Globalization.CultureInfo]::InvariantCulture)
            }
            Write-Output ("  {0} | {1} | {2}" -f $due, $task.Course, $task.Name)
        }
    }
    finally { if ($secureToken) { $secureToken.Dispose() } }
}
