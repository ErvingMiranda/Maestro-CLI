. (Join-Path $PSScriptRoot 'TestSupport.ps1')

$fixture = New-TestDirectory
try {
    $scripts = Join-Path $fixture 'scripts'
    New-Item -ItemType Directory -Path $scripts | Out-Null
    # La copia carece del backend nativo y solo usa el manejador HTTP simulado.
    Copy-Item -Path (Join-Path $Root 'scripts\Maestro.*.ps1'), (Join-Path $Root 'scripts\maestro.ps1') -Destination $scripts
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'fixtures\FakeMoodleHttp.cs') -Destination $scripts
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'fixtures\FakeMoodleTaskHttp.cs') -Destination $scripts
    Add-Content -LiteralPath (Join-Path $scripts 'Maestro.Academia.ps1') -Encoding UTF8 -Value @'

function Get-MaestroAcademiaCredentialStore {
    return @{
        ReadMobile = {
            param([string]$Binding)
            $approved = ConvertTo-MaestroMoodleEndpoint 'https://moodle.example.test/campus/webservice/rest/server.php'
            if ($Binding -ceq (Get-MaestroMoodleEndpointBinding $approved 'estudiante-ficticio')) {
                ConvertTo-SecureString 'fakeToken42' -AsPlainText -Force
            }
        }
        ReadBound = {
            param([string]$Binding)
            $approved = ConvertTo-MaestroMoodleEndpoint 'https://moodle.example.test/campus/webservice/rest/server.php'
            if ((Split-Path -Leaf (Get-Location).Path) -ne 'sin-registro' -and
                $Binding -ceq (Get-MaestroMoodleEndpointBinding $approved)) {
                ConvertTo-SecureString 'solo-fixture+&70' -AsPlainText -Force
            }
        }
        Write = { throw 'El fixture de agenda no permite escrituras.' }
        Delete = { throw 'El fixture de agenda no permite borrar.' }
    }
}
'@

    Add-Content -LiteralPath (Join-Path $scripts 'Maestro.Academia.Moodle.ps1') -Encoding UTF8 -Value @'

$script:realHandlerFactory = (Get-Command New-MaestroMoodleHttpHandler).ScriptBlock
function New-MaestroMoodleHttpHandler {
    $realHandler = & $script:realHandlerFactory
    try {
        if ($realHandler.AllowAutoRedirect -or $realHandler.UseDefaultCredentials -or
            $realHandler.UseCookies -or $realHandler.UseProxy) {
            throw 'El transporte real incumple el contrato local.'
        }
    } finally { $realHandler.Dispose() }
    $scenario = Split-Path -Leaf (Get-Location).Path
    if ($scenario -like 'direct-*') {
        Add-Type -Path (Join-Path $PSScriptRoot 'FakeMoodleTaskHttp.cs') -ReferencedAssemblies System.Net.Http, System.Web
        $handler = [FakeMoodleTaskHttp]::new()
        $handler.Scenario = $scenario.Substring(7)
        if ($scenario -match '^direct-(pending|attendance)') { $handler.Scenario = $scenario }
        return $handler
    }
    Add-Type -Path (Join-Path $PSScriptRoot 'FakeMoodleHttp.cs') -ReferencedAssemblies System.Net.Http, System.Web
    return [FakeMoodleHttp]::new()
}
'@

    $endpoint = 'https://moodle.example.test/campus/webservice/rest/server.php'
    $shell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $entry = Join-Path $scripts 'maestro.ps1'
    $marker = 'solo-fixture+&70'
    $noLeaks = @{ Passed = $true }
    function Invoke-FixtureAgenda([string]$Scenario, [string]$Url = $endpoint) {
        $cwd = Join-Path $fixture $Scenario
        [void][IO.Directory]::CreateDirectory($cwd)
        $result = Invoke-Captured $shell @('-NoProfile', '-NonInteractive', '-File', $entry, 'academia', 'moodle', 'agenda', '--url', $Url) $cwd '' 45
        $output = $result.Stdout + $result.Stderr
        if ($output.Contains($marker) -or $output.Contains([Net.WebUtility]::UrlEncode($marker)) -or
            @(Get-ChildItem -LiteralPath $cwd -Force).Count -ne 0) { $noLeaks.Passed = $false }
        return $result
    }

    $result = Invoke-FixtureAgenda agenda 'https://MOODLE.example.test:443/campus/webservice/rest/server.php'
    $first = [DateTimeOffset]::FromUnixTimeSeconds(1709258526).ToLocalTime().ToString('yyyy-MM-dd HH:mm:ss zzz', [Globalization.CultureInfo]::InvariantCulture)
    $second = [DateTimeOffset]::FromUnixTimeSeconds(1709258527).ToLocalTime().ToString('yyyy-MM-dd HH:mm:ss zzz', [Globalization.CultureInfo]::InvariantCulture)
    $future = [DateTimeOffset]::FromUnixTimeSeconds(2147483648).ToLocalTime().ToString('yyyy-MM-dd HH:mm:ss zzz', [Globalization.CultureInfo]::InvariantCulture)
    $expected = '(?s)' + [regex]::Escape("$first | A Calculo | Primero") + '.*' +
        [regex]::Escape("$second | B Redes | Despues") + '.*' + [regex]::Escape("$future | B Redes | Fecha posterior a 2038") + '.*Sin fecha'
    Check 'la CLI muestra el curso sin tareas y ordena vencimientos UNIX, con cero al final' (
        $result.ExitCode -eq 0 -and -not $result.Stderr -and $result.Stdout -match $expected -and
        $result.Stdout -match 'Sin actividades \| sin tareas visibles' -and $result.Stdout -notmatch '\x1b' -and
        $result.Stdout -match 'Reflejado \[oculto\] \[oculto\]'
    ) ($result.Stdout + $result.Stderr)

    $result = Invoke-FixtureAgenda 'sin-cursos'
    Check 'matricula vacia es un resultado valido' ($result.ExitCode -eq 0 -and $result.Stdout -match 'Sin cursos devueltos' -and -not $result.Stderr)

    $cases = [ordered]@{
        'respuesta-invalida' = 'respuesta inesperada'
        'json-invalido' = 'no se pudo leer como JSON'
        'permiso' = 'permita mod_assign_get_assignments'
        'token-invalido' = 'rechazo el token'
        'parcial' = 'resultado incompleto'
        'redireccion' = 'redireccion bloqueada'
        'prohibido' = 'denego el acceso'
        'fallo-http' = 'error HTTP \(503\)'
        'fallo-transporte' = 'conexion HTTPS'
        'timeout' = 'tiempo de espera'
        'sin-registro' = 'No hay token vinculado'
    }
    foreach ($scenario in $cases.Keys) {
        $result = Invoke-FixtureAgenda $scenario
        $safeOutput = ($result.Stdout + $result.Stderr).Replace($marker, '[oculto]')
        Check "error seguro y especifico en $scenario" (
            $result.ExitCode -eq 1 -and $result.Stdout -match $cases[$scenario] -and
            $result.Stdout -notmatch 'Solo lectura|No mostrar|otro\.example' -and -not $result.Stderr
        ) $safeOutput
    }

    $result = Invoke-FixtureAgenda 'otra-ruta' 'https://moodle.example.test/otro/webservice/rest/server.php'
    Check 'mismo origen con otra ruta no puede recuperar ni enviar el token' (
        $result.ExitCode -eq 1 -and $result.Stdout -match 'No hay token vinculado' -and -not $result.Stderr
    )
    $result = Invoke-FixtureAgenda 'otro-origen' 'https://otro.example.test/campus/webservice/rest/server.php'
    Check 'otro origen no puede recuperar ni enviar el token' (
        $result.ExitCode -eq 1 -and $result.Stdout -match 'No hay token vinculado' -and -not $result.Stderr
    )
    $result = Invoke-FixtureAgenda 'url-invalida' ($endpoint + '?wstoken=ARGUMENTO-FICTICIO')
    Check 'la CLI rechaza parametros en URL sin repetir su contenido' (
        $result.ExitCode -eq 2 -and $result.Stdout -match 'endpoint HTTPS' -and
        $result.Stdout -notmatch 'ARGUMENTO-FICTICIO' -and -not $result.Stderr
    )
    Check 'los flujos de agenda no dejan tokens en la salida ni archivos en el directorio de trabajo' $noLeaks.Passed

    function Invoke-FixtureDirect([string]$Scenario, [string[]]$Arguments) {
        $cwd = Join-Path $fixture $Scenario
        [void][IO.Directory]::CreateDirectory($cwd)
        $result = Invoke-Captured $shell (@('-NoProfile', '-NonInteractive', '-File', $entry, 'academia') + $Arguments) $cwd '' 45
        $noLeaks.Passed = $noLeaks.Passed -and !$result.Stderr -and
            ($result.Stdout -notmatch 'fakeToken42|SECRETO-FICTICIO') -and
            @(Get-ChildItem -LiteralPath $cwd -Force).Count -eq 0
        return $result
    }
    $selection = @('--cuenta', 'estudiante-ficticio', '--url', 'https://MOODLE.example.test:443/campus')
    $result = Invoke-FixtureDirect 'direct-pending' (@('pendientes') + $selection)
    Check 'pendientes conserva tareas sin fecha y marca el estado desconocido sin confirmar el total' (
        $result.ExitCode -eq 0 -and $result.Stdout -match 'total de pendientes no est. confirmado' -and
        $result.Stdout -match 'Curso & equipo \| Tarea uno \| [^\r\n]+ \| Pendiente' -and
        $result.Stdout -match 'Curso & equipo \| Tarea dos \| Sin fecha \| Desconocido' -and
        $result.Stdout -notmatch 'Actividad presencial|DEMO'
    ) $result.Stdout
    $result = Invoke-FixtureDirect 'direct-normal' (@('pendientes') + $selection)
    Check 'pendientes omite las tareas entregadas' ($result.ExitCode -eq 0 -and $result.Stdout -match 'Tarea uno' -and $result.Stdout -notmatch 'Tarea dos')
    $result = Invoke-FixtureDirect 'direct-empty' (@('pendientes') + $selection)
    Check 'pendientes solo informa vacío cuando el catálogo es completo' ($result.ExitCode -eq 0 -and $result.Stdout -match 'Sin tareas pendientes')
    $result = Invoke-FixtureDirect 'direct-partial-empty' (@('pendientes') + $selection)
    Check 'un catálogo incompleto y vacío no confirma ausencia de pendientes' ($result.ExitCode -eq 0 -and $result.Stdout -match 'incomplet' -and $result.Stdout -notmatch 'Sin tareas pendientes')
    $result = Invoke-FixtureDirect 'direct-expired' (@('pendientes') + $selection)
    Check 'sesión vencida pide reconectar en Academia' ($result.ExitCode -eq 1 -and $result.Stdout -match 'venci. .*Academia')
    foreach ($invalidSelection in @(
        @{ Url = 'https://moodle.example.test/otro'; Account = 'estudiante-ficticio' },
        @{ Url = 'https://moodle.example.test/campus'; Account = 'otro-estudiante' }
    )) {
        $result = Invoke-FixtureDirect 'direct-wrong-selection' @('pendientes', '--url', $invalidSelection.Url, '--cuenta', $invalidSelection.Account)
        Check 'un sitio o cuenta diferente no recupera la sesión' ($result.ExitCode -eq 1 -and $result.Stdout -match 'No hay una sesi.n guardada')
    }
    $result = Invoke-FixtureDirect 'direct-missing' @('pendientes', '--url', 'https://moodle.example.test/campus')
    Check 'solo pide los selectores faltantes' ($result.ExitCode -eq 2 -and $result.Stdout -match '--cuenta' -and $result.Stdout -notmatch '--url|DEMO')
    $result = Invoke-FixtureDirect 'direct-demo' @('pendientes', '--demo')
    Check 'demo explícita con columnas y datos ficticios' ($result.ExitCode -eq 0 -and $result.Stdout -match 'DEMO local \| Datos ficticios' -and $result.Stdout -match '\| Pendiente')
    $result = Invoke-FixtureDirect 'direct-secret' @('pendientes', '--token', 'SECRETO-FICTICIO')
    Check 'rechaza opciones secretas sin repetir su valor' ($result.ExitCode -eq 2 -and $result.Stdout -match 'selectores admitidos')
    $result = Invoke-FixtureDirect 'direct-url-secret' (@('pendientes', '--cuenta', 'estudiante-ficticio', '--url', 'https://moodle.example.test/campus?wstoken=SECRETO-FICTICIO'))
    Check 'rechaza parámetros de autenticación en la URL' ($result.ExitCode -eq 2 -and $result.Stdout -match 'HTTPS base')
    $result = Invoke-FixtureDirect 'direct-help' @('asistencia', '--help')
    Check 'asistencia tiene ayuda directa' ($result.ExitCode -eq 0 -and $result.Stdout -match 'asistencia --url' -and $result.Stdout -match 'sesiones registradas por el docente')
    foreach ($scenario in @('direct-attendance', 'direct-attendance-unknown', 'direct-attendance-exposed',
            'direct-attendance-mobile-missing', 'direct-attendance-mobile-invalid', 'direct-attendance-mobile-denied')) {
        $result = Invoke-FixtureDirect $scenario (@('asistencia') + $selection)
        Check "asistencia informa resumen no disponible ($scenario)" (
            $result.ExitCode -eq 0 -and !$result.Stderr -and $result.Stdout -match 'Asistencia no disponible' -and
            $result.Stdout -match 'Faltas y estados por fecha: no disponibles' -and $result.Stdout -notmatch '\d|Total programado'
        ) $result.Stdout
    }
    foreach ($case in @(@{ Mode = 'valid'; Taken = 26; Total = 31 }, @{ Mode = 'zero'; Taken = 0; Total = 0 })) {
        $result = Invoke-FixtureDirect "direct-attendance-mobile-$($case.Mode)" (@('asistencia') + $selection)
        Check "asistencia muestra los conteos del curso y nunca infiere las faltas ($($case.Mode))" (
            $result.ExitCode -eq 0 -and !$result.Stderr -and
            $result.Stdout -match "Curso & equipo \| Registro \| Sesiones registradas por el docente: $($case.Taken) \| Total programado: $($case.Total)" -and
            $result.Stdout -match 'Faltas y estados por fecha: no disponibles' -and $result.Stdout -notmatch 'Oculto|no disponible mediante'
        ) $result.Stdout
    }
    $result = Invoke-FixtureDirect 'direct-attendance-mobile-many' (@('asistencia') + $selection)
    $lines = @($result.Stdout.Trim() -split '\r?\n')
    Check 'CLI conserva el orden, el formato y las filas repetidas con barras en los títulos' (
        $result.ExitCode -eq 0 -and !$result.Stderr -and $lines.Count -eq 70 -and
        $lines[0] -ceq 'Curso | Código 100 | Registro | Laboratorio | Sesiones registradas por el docente: 26 | Total programado: 31' -and
        $lines[1] -ceq $lines[0] -and
        $lines[68] -ceq 'Curso | Código 122 | Registro práctico | Sesiones registradas por el docente: 26 | Total programado: 31' -and
        $lines[69] -ceq 'Faltas y estados por fecha: no disponibles.'
    ) $result.Stderr
    Check 'los comandos directos no dejan secretos ni archivos locales' $noLeaks.Passed

    . (Join-Path $Root 'scripts\Maestro.Academia.Moodle.ps1')
    foreach ($url in @(
        'http://moodle.example.test/webservice/rest/server.php',
        'https://user@moodle.example.test/webservice/rest/server.php',
        'https://moodle.example.test/webservice/rest/server.php#fragment',
        'https://moodle.example.test/../webservice/rest/server.php',
        'https://moodle.example.test/%2e/webservice/rest/server.php',
        'https://moodle.example.test:0/webservice/rest/server.php',
        'https://moodle.example.test'
    )) {
        Check 'validador rechaza una URL fuera del contrato' (Rejects { ConvertTo-MaestroMoodleEndpoint $url })
    }
} finally { Remove-TestDirectory $fixture }

Complete-Tests
