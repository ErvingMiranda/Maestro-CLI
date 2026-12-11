function Get-MaestroAcademiaDemoTasks([datetime]$Today = [datetime]::Today) {
    $day = $Today.Date
    @(
        @{ Course = 'Redes de ejemplo'; Title = 'Informe de latencia'; Due = $day.AddDays(3).AddHours(18) }
        @{ Course = 'Cálculo de ejemplo'; Title = 'Hoja de derivadas'; Due = $day.AddHours(20) }
        @{ Course = 'Diseño de ejemplo'; Title = 'Boceto comentado'; Due = $day.AddDays(1).AddHours(16) }
        @{ Course = 'Redes de ejemplo'; Title = 'Práctica de paquetes'; Due = $day.AddHours(17) }
        @{ Course = 'Cálculo de ejemplo'; Title = 'Ejercicios de límites'; Due = $day.AddDays(2).AddHours(10) }
    ) | Sort-Object { $_.Due }, { $_.Title }
}

function Show-MaestroAcademiaDemo([datetime]$Today = [datetime]::Today) {
    $day = $Today.Date
    $culture = [Globalization.CultureInfo]::InvariantCulture
    $tasks = @(Get-MaestroAcademiaDemoTasks $day)

    # Mismos campos que la agenda real de solo lectura (curso, tarea y vencimiento); nada mas.
    Write-Output 'Academia | DEMO local | Solo lectura'
    Write-Output 'Datos ficticios. Sin conexion a Moodle ni a Google. Fechas en hora local del equipo.'
    foreach ($section in @(
        @{ Title = 'Hoy | ' + $day.ToString('yyyy-MM-dd', $culture); Tasks = @($tasks | Where-Object { $_.Due.Date -eq $day }) }
        @{ Title = 'Próximas tareas'; Tasks = @($tasks | Where-Object { $_.Due.Date -gt $day }) }
    )) {
        Write-Output ''
        Write-Output $section.Title
        $columns = '{0,-16}  {1,-18}  {2}'
        Write-Output ($columns -f 'Vence', 'Curso', 'Tarea')
        foreach ($task in $section.Tasks) {
            Write-Output ($columns -f $task.Due.ToString('yyyy-MM-dd HH:mm', $culture), $task.Course, $task.Title)
        }
    }

    Write-Output @(
        ''
        'No implementado: materiales, entregas, asistencia ni Google en la demo. La demo no escribe en Moodle.'
        'Agenda real: maestro academia moodle agenda --url <endpoint HTTPS> (ver maestro academia --help).'
    )
}

function Get-MaestroAcademiaCredentialStore {
    if (-not ('Maestro.AcademiaMoodleCredential' -as [type])) {
        Add-Type -Path (Join-Path $PSScriptRoot 'Maestro.Academia.Credential.cs') -ErrorAction Stop
    }
    return @{
        Read = { [Maestro.AcademiaMoodleCredential]::Read() }
        ReadBound = { param([string]$Binding) [Maestro.AcademiaMoodleCredential]::ReadBound($Binding) }
        Write = { param([securestring]$Token, [string]$Binding) [Maestro.AcademiaMoodleCredential]::TryWrite($Token, $Binding) }
        ReadMobile = { param([string]$Binding) [Maestro.AcademiaMoodleCredential]::ReadMobile($Binding) }
        WriteMobile = { param([securestring]$Token, [string]$Binding) [Maestro.AcademiaMoodleCredential]::TryWriteMobile($Token, $Binding) }
        Delete = { [Maestro.AcademiaMoodleCredential]::Delete() }
    }
}

function Read-MaestroAcademiaMoodleToken {
    if ([Console]::IsInputRedirected -or [Console]::IsOutputRedirected) {
        return $null
    }
    return (Read-Host -Prompt 'Token de Moodle para recordar en este equipo (Enter vacio cancela)' -AsSecureString -ErrorAction Stop)
}

function Invoke-MaestroAcademiaMoodleCredential {
    param(
        [string]$Action,
        [hashtable]$Store,
        [scriptblock]$ReadToken = { Read-MaestroAcademiaMoodleToken },
        [string]$EndpointBinding
    )

    $token = $null
    try {
        if ($Action -eq 'recordar') {
            $token = & $ReadToken
            if ($null -eq $token -or $token.Length -eq 0) {
                return 'Guardado cancelado. Ingresa el token en una consola interactiva.'
            }
        }
        if ($null -eq $Store) { $Store = Get-MaestroAcademiaCredentialStore }

        switch ($Action) {
            'recordar' {
                if (& $Store.Write $token $EndpointBinding) { return 'Token de Moodle guardado para este usuario y equipo.' }
            }
            'estado' {
                $token = & $Store.Read
                if ($null -eq $token) { return 'No hay token de Moodle guardado.' }
                return 'Hay un token de Moodle guardado. La agenda requiere que este vinculado a su URL.'
            }
            'olvidar' {
                if (& $Store.Delete) { return 'Token de Moodle eliminado de este equipo.' }
                return 'No hay token de Moodle guardado.'
            }
        }
    }
    catch {
        Fail 'Academia no pudo completar la operacion local del token de Moodle. Usa academia moodle estado para comprobar si hay un registro.' 1
    }
    finally {
        if ($null -ne $token) { $token.Dispose() }
    }
    Fail 'Ingresa un token de Moodle de hasta 1280 caracteres ASCII visibles, sin espacios.' 2
}
