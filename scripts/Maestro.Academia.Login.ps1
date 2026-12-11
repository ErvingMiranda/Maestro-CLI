function ConvertTo-MaestroMoodleSite([string]$Value) {
    $site = $null
    $Value = $Value.Trim()
    if ($Value -notmatch '\Ahttps://[a-z0-9.-]+(?::[0-9]{1,5})?(?:/[a-z0-9._~-]+)*/?\z' -or
        $Value -match '/\.{1,2}(?:/|$)' -or
        -not [Uri]::TryCreate($Value, [UriKind]::Absolute, [ref]$site) -or
        $site.Port -lt 1) {
        return $null
    }
    return [uri]($site.AbsoluteUri.TrimEnd('/') + '/')
}

function Invoke-MaestroMoodleMobileRequest($Client, [uri]$Uri, $Content) {
    $response = $null
    try {
        $response = $Client.PostAsync($Uri, $Content).GetAwaiter().GetResult()
        $status = [int]$response.StatusCode
        $data = $null
        if ($response.IsSuccessStatusCode -or $status -in @(400, 401, 403)) {
            try { $data = Read-MaestroMoodleJson $response }
            catch { }
        }
        return @{ Status = $status; Data = $data }
    }
    finally { if ($response) { $response.Dispose() } }
}

function Get-MaestroMoodleMobileSession {
    param([uri]$Site, [string]$Username, [securestring]$Password, [scriptblock]$NewHttpHandler)

    $unsupported = 'Este sitio no ofrece inicio directo con la app móvil. Usa el acceso oficial de Moodle o consulta con soporte.'
    $redirect = 'Moodle intentó redirigir la conexión. Confirma con soporte la URL HTTPS final o usa el acceso oficial si requiere navegador.'
    $client = $content = $null
    try {
        $client = New-MaestroMoodleHttpClient $NewHttpHandler
        # La comprobación pública del cliente oficial no recibe usuario, contraseña ni token.
        $configUri = [uri]::new($Site, 'lib/ajax/service-nologin.php?info=tool_mobile_get_public_config')
        $content = [Net.Http.StringContent]::new('[{"index":0,"methodname":"tool_mobile_get_public_config","args":{}}]', [Text.Encoding]::UTF8, 'application/json')
        $result = Invoke-MaestroMoodleMobileRequest $client $configUri $content
        $content.Dispose()
        $content = $null
        if ($result.Status -ge 300 -and $result.Status -lt 400) { return @{ Error = $redirect } }
        if ($result.Status -ge 500) { return @{ Error = 'Moodle no está disponible en este momento. Inténtalo más tarde.' } }
        $envelope = $result.Data
        if ($result.Status -ne 200 -or $envelope -isnot [array] -or $envelope.Length -ne 1 -or
            $envelope[0] -isnot [Collections.IDictionary] -or $envelope[0]['error'] -isnot [bool] -or
            $envelope[0]['error'] -or $envelope[0]['data'] -isnot [Collections.IDictionary]) {
            return @{ Error = $unsupported }
        }
        $config = $envelope[0]['data']
        $confirmedSite = ConvertTo-MaestroMoodleSite ([string]$config['httpswwwroot'])
        if (!$confirmedSite -or $confirmedSite.AbsoluteUri -cne $Site.AbsoluteUri) {
            return @{ Error = 'La URL del sitio informado por Moodle es distinta. Confirma con soporte la URL HTTPS oficial.' }
        }
        if ([string]$config['enablewebservices'] -notin @('1','True') -or
            [string]$config['enablemobilewebservice'] -notin @('1','True')) {
            return @{ Error = 'El sitio no tiene habilitado el servicio móvil de Moodle. Consulta con soporte o usa el acceso oficial.' }
        }
        if ([string]$config['typeoflogin'] -ne '1' -or
            ($config.ContainsKey('showloginform') -and [string]$config['showloginform'] -in @('0','False'))) {
            return @{ Error = 'Este sitio requiere otro método de acceso, como navegador o SSO. Abre el Moodle oficial para iniciar sesión.' }
        }
        if ([string]$config['maintenanceenabled'] -in @('1','True')) {
            return @{ Error = 'Moodle está en mantenimiento. Inténtalo más tarde.' }
        }

        if (!$Password.Length) { return @{} }

        $fields = [Collections.Generic.Dictionary[string,string]]::new()
        $buffer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($Password)
        try {
            $fields.Add('username', $Username)
            $fields.Add('password', [Runtime.InteropServices.Marshal]::PtrToStringBSTR($buffer))
            $fields.Add('service', 'moodle_mobile_app')
            $content = [Net.Http.FormUrlEncodedContent]::new($fields)
        }
        finally {
            $fields.Clear()
            [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($buffer)
        }
        $result = Invoke-MaestroMoodleMobileRequest $client ([uri]::new($Site, 'login/token.php')) $content
        $data = $result.Data
        $code = if ($data -is [Collections.IDictionary]) { [string]$data['errorcode'] } else { '' }
        if ($result.Status -ge 300 -and $result.Status -lt 400) { return @{ Error = $redirect } }
        if ($code -in @('enablewsdescription', 'servicenotavailable', 'webservicesdisabled') -or $result.Status -in @(404, 405)) {
            return @{ Error = $unsupported }
        }
        if ($code -eq 'invalidlogin' -or $result.Status -eq 401) {
            return @{ Error = 'Moodle rechazó el usuario o la contraseña. Comprueba los datos de tu cuenta.' }
        }
        if ($code -or $result.Status -eq 403) {
            return @{ Error = 'Moodle denegó el inicio de sesión móvil. Comprueba tu cuenta en el sitio oficial o consulta con soporte.' }
        }
        if ($result.Status -ge 500) { return @{ Error = 'Moodle no está disponible en este momento. Inténtalo más tarde.' } }
        if ($result.Status -ne 200 -or $data -isnot [Collections.IDictionary] -or $data.ContainsKey('exception') -or
            $data['token'] -isnot [string] -or $data['token'] -cnotmatch '\A[!-~]{1,1280}\z') {
            return @{ Error = 'Moodle no devolvió una sesión móvil válida. Usa el acceso oficial del sitio o consulta con soporte.' }
        }

        # El token privado no autentica la agenda. Solo se conserva en memoria para ocultar posibles reflejos.
        $session = @{}
        foreach ($key in @('token', 'privatetoken')) {
            if ($data[$key] -isnot [string] -or !$data[$key]) { continue }
            $secret = [securestring]::new()
            foreach ($character in $data[$key].ToCharArray()) { $secret.AppendChar($character) }
            $secret.MakeReadOnly()
            $session[$key] = $secret
        }
        return $session
    }
    catch {
        return @{ Error = 'No se pudo verificar la conexión HTTPS con Moodle. Comprueba la URL y la disponibilidad del sitio.' }
    }
    finally {
        if ($content) { $content.Dispose() }
        if ($client) { $client.Dispose() }
    }
}
