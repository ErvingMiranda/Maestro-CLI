param([switch]$NativeCredentialFixture)

. (Join-Path $PSScriptRoot 'TestSupport.ps1')
. (Join-Path $Root 'scripts\Maestro.Academia.ps1')
. (Join-Path $Root 'scripts\Maestro.Academia.Moodle.ps1')
$moodleUrl = 'https://moodle.example.test/webservice/rest/server.php'
$endpointBinding = Get-MaestroMoodleEndpointBinding (ConvertTo-MaestroMoodleEndpoint $moodleUrl)

$panel = @(Show-MaestroAcademiaDemo ([datetime]'2024-02-29T12:00:00'))
$text = $panel -join "`n"
$rows = @($panel | Where-Object { $_ -match '^20\d\d-' })
$dates = @($rows | ForEach-Object { $_.Substring(0, 16) })
Check 'Hoy y proximas tareas se agrupan y ordenan al cambiar de mes' (
    ($dates -join '|') -eq '2024-02-29 17:00|2024-02-29 20:00|2024-03-01 16:00|2024-03-02 10:00|2024-03-03 18:00' -and
    $text -match '(?s)Hoy \| 2024-02-29.*2024-02-29 20:00.*Próximas tareas.*2024-03-01 16:00'
) $text
Check 'la demo solo muestra curso, tarea y vencimiento' (
    $rows.Count -eq 5 -and $text -match 'Solo lectura' -and $text -match 'Datos ficticios' -and
    $text -notmatch 'Pendiente|Entregada|Desconocida|Abierta|Materiales ficticios|Asistencia simulada'
) $text
Check 'la demo declara lo que no esta implementado' (
    $text -match 'materiales, entregas, asistencia ni Google en la demo' -and $text -match 'La demo no escribe en Moodle'
) $text

$shell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$entry = Join-Path $Root 'scripts\maestro.ps1'
function Invoke-AcademiaCli([string[]]$Arguments) {
    Invoke-Captured $shell (@('-NoProfile', '-File', $entry) + $Arguments) ([IO.Path]::GetTempPath()) '' 30
}

$demo = Invoke-AcademiaCli @('academia', '--demo')
Check 'entrada Windows PowerShell imprime datos ficticios en UTF-8' (
    $demo.ExitCode -eq 0 -and $demo.Stdout -match 'Academia \| DEMO local' -and $demo.Stdout -match 'Próximas tareas' -and -not $demo.Stderr
) ($demo.Stdout + $demo.Stderr)
$help = Invoke-AcademiaCli @('academia', '--help')
$general = Invoke-AcademiaCli @('--help')
Check 'ayuda global y de Academia anuncian la demo' (
    $help.ExitCode -eq 0 -and $general.ExitCode -eq 0 -and $help.Stdout -match 'academia --demo' -and
    $general.Stdout -match '(?m)^  academia\s' -and $help.Stdout -notmatch 'DEMO local'
) ($help.Stdout + $general.Stdout)

foreach ($arguments in @(
    ,@('academia')
    ,@('academia', '--demo', '--repo', 'C:\repo de prueba')
    ,@('academia', '--demo', '--real')
    ,@('academia', '--demo', 'entregar')
    ,@('academia', '--demo', '--token=MARCADOR-FICTICIO')
    ,@('academia', 'moodle', 'recordar', 'MARCADOR-FICTICIO')
    ,@('academia', 'moodle', 'recordar', '--token=MARCADOR-FICTICIO')
    ,@('academia', 'moodle', 'olvidar', '--demo')
    ,@('academia', 'moodle', 'mostrar')
    ,@('check', '--demo')
)) {
    $rejected = Invoke-AcademiaCli $arguments
    Check ('rechaza ' + ($arguments -join ' ')) (
        $rejected.ExitCode -eq 2 -and $rejected.Stdout -match 'academia' -and
        ($rejected.Stdout + $rejected.Stderr) -notmatch 'DEMO local|MARCADOR-FICTICIO'
    ) ($rejected.Stdout + $rejected.Stderr)
}

$help = Invoke-AcademiaCli @('academia', '--help')
Check 'ayuda explica recordar, estado y olvidar' (
    $help.Stdout -match '(?s)moodle recordar.*moodle estado.*moodle olvidar'
)
$redirected = Invoke-AcademiaCli @('academia', 'moodle', 'recordar', '--url', $moodleUrl)
Check 'recordar con entrada redirigida cancela antes de tocar el almacen' (
    $redirected.ExitCode -eq 0 -and $redirected.Stdout -match 'Guardado cancelado' -and -not $redirected.Stderr
)

# Los dobles reciben y devuelven SecureString. Ninguna prueba usa el identificador de produccion.
$fictional = 'ficticio-' + [guid]::NewGuid().ToString('N')
function New-FakeMoodleToken { ConvertTo-SecureString $fictional -AsPlainText -Force }
$memory = @{ Token = $null; Writes = 0 }
$mockStore = @{
    Read = { if ($memory.Token) { $memory.Token.Copy() } }
    Write = {
        param([securestring]$Token)
        $memory.Writes++
        if ($memory.Token) { $memory.Token.Dispose() }
        $memory.Token = $Token.Copy()
        return $true
    }
    Delete = {
        if (-not $memory.Token) { return $false }
        $memory.Token.Dispose()
        $memory.Token = $null
        return $true
    }
}
$fixture = New-TestDirectory
Push-Location -LiteralPath $fixture
try {
    $missing = Invoke-MaestroAcademiaMoodleCredential estado $mockStore
    $cancelled = Invoke-MaestroAcademiaMoodleCredential recordar $mockStore { New-Object Security.SecureString }
    Check 'sin registro y entrada vacia sin escritura' (
        $missing -match 'No hay token' -and $cancelled -match 'cancelado' -and $memory.Writes -eq 0
    )

    $saved = Invoke-MaestroAcademiaMoodleCredential recordar $mockStore { New-FakeMoodleToken }
    $reused = Invoke-MaestroAcademiaMoodleCredential estado $mockStore
    $fixtureToken = & $mockStore.Read
    try {
        $available = $fixtureToken.Length -eq $fictional.Length
    } finally { $fixtureToken.Dispose() }
    Check 'recuerda con consentimiento y recupera el registro sin mostrarlo' (
        $saved -match 'guardado' -and $reused -match 'Hay un token de Moodle guardado' -and $memory.Writes -eq 1 -and $available
    )

    foreach ($action in @('recordar', 'estado', 'olvidar')) {
        $broken = @{ Write = { throw $fictional }; Read = { throw $fictional }; Delete = { throw $fictional } }
        $caught = ''
        try { $null = Invoke-MaestroAcademiaMoodleCredential $action $broken { New-FakeMoodleToken } }
        catch { $caught = $_.Exception.Message }
        Check "fallo de $action devuelve mensaje seguro" (
            $caught -match '^Academia no pudo completar' -and -not $caught.Contains($fictional)
        )
    }

    $deleted = Invoke-MaestroAcademiaMoodleCredential olvidar $mockStore
    $alreadyDeleted = Invoke-MaestroAcademiaMoodleCredential olvidar $mockStore
    $emptyAgain = Invoke-MaestroAcademiaMoodleCredential estado $mockStore
    Check 'olvida, es idempotente y vuelve a estado sin registro' (
        $deleted -match 'eliminado' -and $alreadyDeleted -match 'No hay token' -and $emptyAgain -match 'No hay token'
    )
    $messages = @($missing, $cancelled, $saved, $reused, $deleted, $alreadyDeleted, $emptyAgain) -join '|'
    Check 'el flujo simulado no imprime el token ni crea archivos' (
        -not $messages.Contains($fictional) -and @(Get-ChildItem -LiteralPath $fixture -Force).Count -eq 0
    )

    if ($NativeCredentialFixture) {
        $scripts = Join-Path $fixture 'scripts'
        New-Item -ItemType Directory -Path $scripts | Out-Null
        Copy-Item -Path (Join-Path $Root 'scripts\Maestro.*.ps1'), $entry -Destination $scripts
        $fixedTarget = 'ErvingMiranda.Maestro.Academia/MoodleToken'
        $isolatedTarget = 'Maestro.Academia.Tests/' + [guid]::NewGuid().ToString('N')
        $sourceName = 'Maestro.Academia.Credential.cs'
        $nativeSource = Read-Utf8 (Join-Path $Root "scripts\$sourceName")
        if ([regex]::Matches($nativeSource, [regex]::Escape($fixedTarget)).Count -ne 1) {
            throw 'No se pudo aislar el identificador nativo del fixture.'
        }
        $isolatedSource = Join-Path $scripts $sourceName
        Write-Utf8 $isolatedSource ($nativeSource.Replace($fixedTarget, $isolatedTarget))
        Add-Type -Path $isolatedSource
        $fixtureEntry = Join-Path $scripts 'maestro.ps1'
        function Invoke-IsolatedAcademia([string]$Action) {
            Invoke-Captured $shell @('-NoProfile', '-NonInteractive', '-File', $fixtureEntry, 'academia', 'moodle', $Action) $fixture '' 30
        }
        $baseline = @(Get-ChildItem -LiteralPath $fixture -Force -Recurse | Select-Object -ExpandProperty FullName)
        $initial = Invoke-IsolatedAcademia estado
        if ($initial.ExitCode -ne 0 -or $initial.Stdout -notmatch 'No hay token' -or $initial.Stderr) {
            throw 'No se pudo confirmar un fixture nativo vacio.'
        }
        try {
            $nativeSaved = Invoke-MaestroAcademiaMoodleCredential recordar -ReadToken { New-FakeMoodleToken } -EndpointBinding $endpointBinding
            $nativeToken = [Maestro.AcademiaMoodleCredential]::ReadBound($endpointBinding)
            $nativeBytes = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($nativeToken)
            try {
                $roundTrip = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($nativeBytes) -ceq $fictional
            } finally {
                [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($nativeBytes)
                $nativeToken.Dispose()
            }
            $wrongBinding = Get-MaestroMoodleEndpointBinding (ConvertTo-MaestroMoodleEndpoint 'https://other.example.test/webservice/rest/server.php')
            $wrongToken = [Maestro.AcademiaMoodleCredential]::ReadBound($wrongBinding)
            try { Check 'Windows solo recupera el secreto para la URL vinculada' ($null -eq $wrongToken) }
            finally { if ($wrongToken) { $wrongToken.Dispose() } }
            $freshProcess = Invoke-IsolatedAcademia estado
            Check 'Windows guarda y recupera el token ficticio, incluso en otro PowerShell 5.1' (
                $nativeSaved -match 'guardado' -and $roundTrip -and $freshProcess.ExitCode -eq 0 -and
                $freshProcess.Stdout -match 'Hay un token de Moodle guardado' -and -not $freshProcess.Stderr
            )

            $invalid = ConvertTo-SecureString 'con espacio' -AsPlainText -Force
            try {
                Check 'Win32 rechaza una entrada con espacios sin eliminar el registro' (
                    -not [Maestro.AcademiaMoodleCredential]::TryWrite($invalid, $endpointBinding) -and
                    (Invoke-IsolatedAcademia estado).Stdout -match 'Hay un token de Moodle guardado'
                )
            } finally { $invalid.Dispose() }

            $forget = Invoke-IsolatedAcademia olvidar
            $stillEmpty = Invoke-IsolatedAcademia estado
            Check 'Windows olvida el fixture desde otro proceso y queda sin registro' (
                $forget.ExitCode -eq 0 -and $forget.Stdout -match 'eliminado' -and -not $forget.Stderr -and
                $stillEmpty.ExitCode -eq 0 -and $stillEmpty.Stdout -match 'No hay token' -and -not $stillEmpty.Stderr
            )

            $output = $nativeSaved + $freshProcess.Stdout + $freshProcess.Stderr + $forget.Stdout + $forget.Stderr + $stillEmpty.Stdout + $stillEmpty.Stderr
            $leaked = @(Get-ChildItem -LiteralPath $fixture -Force -Recurse -File | Where-Object {
                (Read-Utf8 $_.FullName).Contains($fictional)
            })
            $after = @(Get-ChildItem -LiteralPath $fixture -Force -Recurse | Select-Object -ExpandProperty FullName)
            Check 'el flujo de Windows no muestra el token ni crea archivos fuera del fixture de codigo' (
                -not $output.Contains($fictional) -and $leaked.Count -eq 0 -and
                @(Compare-Object $baseline $after).Count -eq 0
            )
        } finally {
            $null = [Maestro.AcademiaMoodleCredential]::Delete()
        }
    }
} finally {
    if ($memory.Token) { $memory.Token.Dispose() }
    Pop-Location
    Remove-TestDirectory $fixture
}

Complete-Tests
