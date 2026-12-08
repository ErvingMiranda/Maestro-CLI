# Actualizacion explicita. No corre al arrancar.
# Fuente actual: el clon Git donde vive scripts/maestro.ps1.
#   Get-MaestroUpdateOffer  consulta la version y obtiene la revision (git fetch).
#   Install-MaestroGitUpdate  instala (fast-forward) y verifica.
# Una GitHub Release sustituye la oferta (paquete y checksum) sin cambiar `maestro update`.
# No hay firma ni checksum aqui: la confianza es el remoto Git ya configurado en el clon.
# ponytail: git merge --ff-only. Si la version final no coincide, reset --hard al HEAD previo.

$script:MaestroUpdateTimeoutSec = 20
$script:MaestroDoctorTimeoutSec = 8

function ConvertTo-MaestroSemVer([string]$Text) {
    if ([string]::IsNullOrWhiteSpace($Text)) { return $null }
    $raw = $Text.Trim()
    if ($raw -notmatch '^[vV]?(\d+)\.(\d+)(?:\.(\d+))?$') { return $null }
    $patch = 0
    if ($Matches[3]) { $patch = [int]$Matches[3] }
    try {
        return (New-Object System.Version -ArgumentList ([int]$Matches[1]), ([int]$Matches[2]), $patch)
    }
    catch { return $null }
}

function Compare-MaestroSemVer([string]$Left, [string]$Right) {
    $a = ConvertTo-MaestroSemVer $Left
    $b = ConvertTo-MaestroSemVer $Right
    if ($null -eq $a -or $null -eq $b) { return $null }
    return [int]$a.CompareTo($b)
}

function Get-MaestroVersionFromSource([string]$Text) {
    if (-not $Text) { return $null }
    $match = [regex]::Match($Text, "(?m)^[ \t]*\`$script:MaestroVersion\s*=\s*'([^']*)'")
    if (-not $match.Success) { return $null }
    $value = $match.Groups[1].Value.Trim()
    if (-not $value) { return $null }
    return $value
}

function Get-MaestroInstallRoot([string]$Root) {
    if (-not $Root) { return $null }
    try { $full = [System.IO.Path]::GetFullPath($Root) }
    catch { return $null }
    $entry = Join-Path $full 'scripts\maestro.ps1'
    if (-not (Test-Path -LiteralPath $entry)) { return $null }
    try { $text = [System.IO.File]::ReadAllText($entry) }
    catch { return $null }
    if (-not (Get-MaestroVersionFromSource $text)) { return $null }
    return $full
}

function Invoke-MaestroGitQuick([string]$Repo, [string[]]$GitArgs) {
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    $out = @(& git -C $Repo @GitArgs 2>$null)
    $code = $LASTEXITCODE
    $ErrorActionPreference = $prev
    $text = ((@($out) | ForEach-Object { "$_" }) -join "`n").Trim()
    return @{ Code = $code; Out = $text }
}

function Invoke-MaestroGitFull([string]$Repo, [string[]]$GitArgs, [int]$TimeoutSec) {
    $stdoutPath = Join-Path $env:TEMP ("maestro-git-" + [guid]::NewGuid().ToString('N') + '.out')
    $stderrPath = Join-Path $env:TEMP ("maestro-git-" + [guid]::NewGuid().ToString('N') + '.err')
    $prevPrompt = $env:GIT_TERMINAL_PROMPT
    $prevGcm = $env:GCM_INTERACTIVE
    $env:GIT_TERMINAL_PROMPT = '0'
    $env:GCM_INTERACTIVE = 'Never'
    $proc = $null
    try {
        # WorkingDirectory evita -C: Start-Process en Windows PowerShell parte mal una ruta con espacios.
        $proc = Start-Process -FilePath 'git' -WorkingDirectory $Repo -ArgumentList $GitArgs -WindowStyle Hidden -PassThru -RedirectStandardOutput $stdoutPath -RedirectStandardError $stderrPath
        $finished = $proc.WaitForExit($TimeoutSec * 1000)
        if (-not $finished) {
            try { $proc.Kill() } catch {}
            try { Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue } catch {}
            try { [void]$proc.WaitForExit(3000) } catch {}
            return @{ Code = 124; Out = ''; Err = 'timeout'; TimedOut = $true }
        }
        $stdout = ''
        $stderr = ''
        if (Test-Path -LiteralPath $stdoutPath) { $stdout = [System.IO.File]::ReadAllText($stdoutPath) }
        if (Test-Path -LiteralPath $stderrPath) { $stderr = [System.IO.File]::ReadAllText($stderrPath) }
        return @{ Code = [int]$proc.ExitCode; Out = $stdout.Trim(); Err = $stderr.Trim(); TimedOut = $false }
    }
    catch {
        return @{ Code = 127; Out = ''; Err = [string]$_.Exception.Message; TimedOut = $false; Missing = $true }
    }
    finally {
        if ($null -eq $prevPrompt) { Remove-Item Env:GIT_TERMINAL_PROMPT -ErrorAction SilentlyContinue }
        else { $env:GIT_TERMINAL_PROMPT = $prevPrompt }
        if ($null -eq $prevGcm) { Remove-Item Env:GCM_INTERACTIVE -ErrorAction SilentlyContinue }
        else { $env:GCM_INTERACTIVE = $prevGcm }
        if ($proc) { $proc.Dispose() }
        Remove-Item -LiteralPath $stdoutPath, $stderrPath -Force -ErrorAction SilentlyContinue
    }
}

function Get-MaestroGitDir([string]$Repo) {
    $quick = Invoke-MaestroGitQuick $Repo @('rev-parse', '--git-dir')
    if ($quick.Code -ne 0 -or -not $quick.Out) { return $null }
    $text = $quick.Out.Trim()
    if (-not [System.IO.Path]::IsPathRooted($text)) {
        $text = Join-Path $Repo $text
    }
    try { return [System.IO.Path]::GetFullPath($text) }
    catch { return $null }
}

function Test-MaestroGitBusy([string]$GitDir) {
    if (-not $GitDir) { return $false }
    foreach ($name in @('MERGE_HEAD', 'CHERRY_PICK_HEAD', 'REBASE_HEAD', 'rebase-merge', 'rebase-apply')) {
        if (Test-Path -LiteralPath (Join-Path $GitDir $name)) { return $true }
    }
    return $false
}

function Get-MaestroFetchFailure([string]$Detail, [bool]$TimedOut, [string]$Label) {
    if ($TimedOut) {
        return @{
            Ok    = $false
            Kind  = 'timeout'
            Lines = @(
                'Se agoto el tiempo al consultar el remoto.',
                'Maestro no se modifico.',
                'Revisa la red y vuelve a ejecutar maestro update.'
            )
        }
    }
    $offline = $Detail -match '(?i)could not resolve|unable to access|failed to connect|connection (refused|timed out|reset)|network is unreachable|temporary failure|no such host|operation timed out|the remote end hung up|could not read from remote'
    if ($offline) {
        return @{
            Ok    = $false
            Kind  = 'offline'
            Lines = @(
                'No hay conexion para consultar actualizaciones.',
                'Maestro no se modifico.',
                'Cuando haya red, ejecuta maestro update --check.'
            )
        }
    }
    $why = 'No pude leer el remoto'
    if ($Label) { $why = "No pude leer el remoto $Label" }
    return @{
        Ok    = $false
        Kind  = 'remote'
        Lines = @(
            "$why.",
            'Maestro no se modifico.',
            'Revisa el acceso con git remote -v, dentro de la carpeta de Maestro.'
        )
    }
}

function Get-MaestroUpdateRemote([string]$Repo) {
    $listed = Invoke-MaestroGitQuick $Repo @('remote')
    if ($listed.Code -ne 0) {
        return @{ Ok = $false; Kind = 'remote'; Lines = @(
                'No pude leer los remotos de la instalacion.',
                'Maestro no se modifico.'
            ) }
    }
    $names = @($listed.Out -split "`r?`n" | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    if ($names.Count -eq 0) {
        return @{ Ok = $false; Kind = 'remote'; Lines = @(
                'Esta instalacion no tiene un remoto Git.',
                "Carpeta: $Repo",
                'Maestro no se modifico.',
                'Agrega el repositorio de origen y vuelve a ejecutar maestro update.'
            ) }
    }
    $upstream = Invoke-MaestroGitQuick $Repo @('rev-parse', '--abbrev-ref', '--symbolic-full-name', '@{upstream}')
    if ($upstream.Code -eq 0 -and $upstream.Out) {
        $text = $upstream.Out.Trim()
        $slash = $text.IndexOf('/')
        if ($slash -gt 0) {
            return @{
                Ok     = $true
                Remote = $text.Substring(0, $slash)
                Branch = $text.Substring($slash + 1)
            }
        }
    }
    $remote = $null
    if ($names -contains 'origin') { $remote = 'origin' }
    elseif ($names.Count -eq 1) { $remote = [string]$names[0] }
    else {
        return @{ Ok = $false; Kind = 'remote'; Lines = @(
                'Hay varios remotos y la rama actual no tiene upstream.',
                'Maestro no se modifico.',
                'En la carpeta de Maestro, enlaza la rama con git branch -u.'
            ) }
    }
    $branch = 'main'
    $symbolic = Invoke-MaestroGitQuick $Repo @('symbolic-ref', '--quiet', "refs/remotes/$remote/HEAD")
    if ($symbolic.Code -eq 0 -and $symbolic.Out) {
        $prefix = "refs/remotes/$remote/"
        $ref = $symbolic.Out.Trim()
        if ($ref.StartsWith($prefix)) { $branch = $ref.Substring($prefix.Length) }
    }
    return @{ Ok = $true; Remote = $remote; Branch = $branch }
}

function Get-MaestroUpdateOffer {
    param(
        [string]$Root,
        [string]$CurrentVersion,
        [int]$TimeoutSec = 20
    )
    try {
        $install = Get-MaestroInstallRoot $Root
        if (-not $install) {
            return @{ Ok = $false; Kind = 'unrecognized'; Lines = @(
                    'No reconozco la instalacion de Maestro.',
                    'El actualizador necesita el clon Git que contiene scripts/maestro.ps1.',
                    'Maestro no se modifico.'
                ) }
        }
        if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
            return @{ Ok = $false; Kind = 'unrecognized'; Lines = @(
                    'Git no esta en PATH.',
                    'Maestro no se modifico.',
                    'Instala Git y vuelve a ejecutar maestro update.'
                ) }
        }
        $inside = Invoke-MaestroGitQuick $install @('rev-parse', '--is-inside-work-tree')
        if ($inside.Code -ne 0 -or $inside.Out -ne 'true') {
            return @{ Ok = $false; Kind = 'unrecognized'; Lines = @(
                    "$install no es un repositorio Git.",
                    'Maestro no se modifico.',
                    'Esta version solo actualiza el clon desde el que corre el comando.'
                ) }
        }
        $gitDir = Get-MaestroGitDir $install
        if (Test-MaestroGitBusy $gitDir) {
            return @{ Ok = $false; Kind = 'interrupted'; Lines = @(
                    "Hay un merge o rebase a medias en $install.",
                    'No continue. Maestro puede no estar en una revision coherente.',
                    'Entra en esa carpeta, ejecuta git status, y si corresponde git merge --abort o git rebase --abort.'
                ) }
        }
        $status = Invoke-MaestroGitQuick $install @('status', '--porcelain', '--untracked-files=no')
        if ($status.Code -ne 0) {
            return @{ Ok = $false; Kind = 'remote'; Lines = @(
                    'No pude leer el estado de la instalacion.',
                    'Maestro no se modifico.'
                ) }
        }
        $dirty = [bool]$status.Out
        $remoteInfo = Get-MaestroUpdateRemote $install
        if (-not $remoteInfo.Ok) { return $remoteInfo }
        $label = "$($remoteInfo.Remote)/$($remoteInfo.Branch)"
        $fetch = Invoke-MaestroGitFull $install @('fetch', '--prune', $remoteInfo.Remote, $remoteInfo.Branch) $TimeoutSec
        if ($fetch.Code -ne 0 -and $remoteInfo.Branch -eq 'main' -and $fetch.Err -match "couldn't find remote ref|not our ref") {
            $fetch = Invoke-MaestroGitFull $install @('fetch', '--prune', $remoteInfo.Remote, 'master') $TimeoutSec
            if ($fetch.Code -eq 0) {
                $remoteInfo.Branch = 'master'
                $label = "$($remoteInfo.Remote)/master"
            }
        }
        if ($fetch.Code -ne 0) {
            return (Get-MaestroFetchFailure (($fetch.Err + "`n" + $fetch.Out).Trim()) ([bool]$fetch.TimedOut) $label)
        }
        $rev = Invoke-MaestroGitQuick $install @('rev-parse', "refs/remotes/$label")
        if ($rev.Code -ne 0 -or $rev.Out -notmatch '^[0-9a-fA-F]{40}$') {
            return @{ Ok = $false; Kind = 'remote'; Lines = @(
                    "No pude resolver $label despues de obtenerlo.",
                    'Maestro no se modifico.'
                ) }
        }
        $sha = $rev.Out.Trim()
        $shown = Invoke-MaestroGitQuick $install @('show', "${sha}:scripts/maestro.ps1")
        if ($shown.Code -ne 0) {
            return @{ Ok = $false; Kind = 'invalid'; Lines = @(
                    "No encontre scripts/maestro.ps1 en $label.",
                    'Esa revision no parece Maestro. Maestro no se modifico.'
                ) }
        }
        $remoteVersion = Get-MaestroVersionFromSource $shown.Out
        if ($null -eq (ConvertTo-MaestroSemVer $remoteVersion)) {
            $bad = if ($remoteVersion) { $remoteVersion } else { '(sin MaestroVersion)' }
            return @{ Ok = $false; Kind = 'invalid'; Lines = @(
                    "La version remota no es valida: $bad.",
                    "Esperaba un SemVer como 0.3.0 en scripts/maestro.ps1 de $label.",
                    'Maestro no se modifico.'
                ) }
        }
        $counts = Invoke-MaestroGitQuick $install @('rev-list', '--left-right', '--count', "HEAD...$sha")
        if ($counts.Code -ne 0 -or $counts.Out -notmatch '^(\d+)\s+(\d+)$') {
            return @{ Ok = $false; Kind = 'remote'; Lines = @(
                    'No pude comparar la historia local con el remoto.',
                    'Maestro no se modifico.'
                ) }
        }
        $aheadCount = [int]$Matches[1]
        $behindCount = [int]$Matches[2]
        return @{
            Ok       = $true
            Kind     = 'ready'
            Install  = $install
            Current  = $CurrentVersion
            Remote   = $remoteVersion
            Sha      = $sha
            Dirty    = [bool]$dirty
            Ahead    = $aheadCount
            Behind   = $behindCount
            Label    = $label
            Lines    = @()
        }
    }
    catch {
        return @{ Ok = $false; Kind = 'remote'; Lines = @(
                'No pude consultar la version remota.',
                'Maestro no se modifico.',
                'Vuelve a ejecutar maestro update --check.'
            ) }
    }
}

function Invoke-MaestroVersionProbe([string]$Entry) {
    # El operador de llamada devuelve texto .NET. Start-Process guardaba la salida de
    # powershell.exe en UTF-16 y la lectura no veia "maestro x.y.z".
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $out = @(& powershell.exe -NoProfile -File $Entry --version 2>$null)
        $code = $LASTEXITCODE
    }
    catch { return @{ Ok = $false; Version = $null } }
    finally { $ErrorActionPreference = $prev }
    $line = @($out | ForEach-Object { "$_" } | Where-Object { $_.Trim() -ne '' } | Select-Object -Last 1)
    if ($code -eq 0 -and [string]$line -match '^maestro\s+(\S+)$') {
        return @{ Ok = $true; Version = $Matches[1] }
    }
    return @{ Ok = $false; Version = $null }
}

function Get-MaestroRunningVersion([string]$Entry) {
    $file = $null
    if (Test-Path -LiteralPath $Entry) {
        try { $file = Get-MaestroVersionFromSource ([System.IO.File]::ReadAllText($Entry)) }
        catch { $file = $null }
    }
    $probe = Invoke-MaestroVersionProbe $Entry
    $match = ($probe.Ok -and $file -and $probe.Version -eq $file)
    return @{ File = $file; Reported = $probe.Version; Ok = [bool]$match }
}

function Restore-MaestroHead([string]$Install, [string]$OldHead) {
    $reset = Invoke-MaestroGitFull $Install @('reset', '--hard', $OldHead) 20
    $now = Invoke-MaestroGitQuick $Install @('rev-parse', 'HEAD')
    return ($reset.Code -eq 0 -and $now.Out.Trim() -eq $OldHead)
}

function Install-MaestroGitUpdate {
    param(
        [Parameter(Mandatory = $true)][string]$Install,
        [Parameter(Mandatory = $true)][string]$Sha,
        [Parameter(Mandatory = $true)][string]$ExpectedVersion,
        [string]$PreviousVersion
    )
    $status = Invoke-MaestroGitQuick $Install @('status', '--porcelain', '--untracked-files=no')
    if ($status.Code -ne 0) {
        return @{ Ok = $false; Lines = @(
                'No pude leer el estado de la instalacion.',
                'Maestro no se modifico.'
            ) }
    }
    if ($status.Out) {
        return @{ Ok = $false; Lines = @(
                "Hay cambios locales en $Install.",
                "No reemplace archivos. Maestro sigue en $PreviousVersion.",
                'Revisa git status en esa carpeta, guarda o revierte esos cambios, y vuelve a ejecutar maestro update.'
            ) }
    }
    $ahead = Invoke-MaestroGitQuick $Install @('rev-list', '--left-right', '--count', "HEAD...$Sha")
    if ($ahead.Code -ne 0 -or $ahead.Out -notmatch '^(\d+)\s+(\d+)$' -or [int]$Matches[1] -ne 0) {
        return @{ Ok = $false; Lines = @(
                'Hay commits locales que el remoto no contiene, o la historia no avanza en fast-forward.',
                "No hice merge ni reset. Maestro sigue en $PreviousVersion.",
                'Integra esos commits a mano. maestro update no mezcla ni borra trabajo local.'
            ) }
    }
    $head = Invoke-MaestroGitQuick $Install @('rev-parse', 'HEAD')
    if ($head.Code -ne 0 -or $head.Out -notmatch '^[0-9a-fA-F]{40}$') {
        return @{ Ok = $false; Lines = @(
                'No pude leer el HEAD de la instalacion.',
                'Maestro no se modifico.'
            ) }
    }
    $old = $head.Out.Trim()
    $prevEdit = $env:GIT_MERGE_AUTOEDIT
    $env:GIT_MERGE_AUTOEDIT = 'no'
    try {
        $merge = Invoke-MaestroGitFull $Install @('merge', '--ff-only', $Sha) 30
    }
    finally {
        if ($null -eq $prevEdit) { Remove-Item Env:GIT_MERGE_AUTOEDIT -ErrorAction SilentlyContinue }
        else { $env:GIT_MERGE_AUTOEDIT = $prevEdit }
    }
    $now = Invoke-MaestroGitQuick $Install @('rev-parse', 'HEAD')
    $landed = if ($now.Code -eq 0) { $now.Out.Trim() } else { '' }
    if ($merge.Code -ne 0 -or $landed -ne $Sha) {
        $intact = ($now.Code -eq 0 -and $now.Out.Trim() -eq $old)
        if (-not $intact) { $intact = Restore-MaestroHead $Install $old }
        $lines = @(
            'No pude reemplazar los archivos de Maestro.',
            $(if ($intact) { "Maestro sigue en $PreviousVersion. No se dejo una actualizacion a medias." } else { "No pude volver a $old. En $Install ejecuta git status y git reflog." })
        )
        return @{ Ok = $false; Lines = $lines }
    }
    $entry = Join-Path $Install 'scripts\maestro.ps1'
    $running = Get-MaestroRunningVersion $entry
    if ($running.Ok -and $running.Reported -eq $ExpectedVersion) {
        return @{ Ok = $true; Version = $running.Reported; Lines = @() }
    }
    $intact = Restore-MaestroHead $Install $old
    if ($running.Reported -and $running.Reported -ne $ExpectedVersion) {
        $why = "La version quedo en $($running.Reported) y se esperaba $ExpectedVersion."
    }
    elseif ($running.File -and $running.File -ne $ExpectedVersion) {
        $why = "La version en disco quedo en $($running.File) y se esperaba $ExpectedVersion."
    }
    else {
        $why = 'No pude comprobar la version ejecutando maestro --version.'
    }
    if ($intact) {
        $back = Get-MaestroVersionFromSource ([System.IO.File]::ReadAllText($entry))
        if (-not $back) { $back = $PreviousVersion }
        return @{ Ok = $false; Lines = @(
                $why,
                "Volvi a la revision anterior. Maestro sigue en $back.",
                'No vuelvas a actualizar hasta revisar el remoto.'
            ) }
    }
    return @{ Ok = $false; Lines = @(
            $why,
            "No pude volver a $old.",
            "En $Install ejecuta git status y git reflog."
        ) }
}

function Read-MaestroUpdateYes {
    if ([Console]::IsInputRedirected) { return $null }
    $typed = [Console]::ReadLine()
    if ($null -eq $typed) { return $null }
    return ($typed -match '^\s*(y|yes|s|si)?\s*$')
}

function Write-MaestroVersionPair([string]$Installed, [string]$Available) {
    Write-Output ('{0,-12} {1}' -f 'Instalada:', $Installed)
    Write-Output ('{0,-12} {1}' -f 'Disponible:', $Available)
}

function Invoke-MaestroUpdateCommand {
    param(
        [string]$Root,
        [string]$CurrentVersion,
        [switch]$Check,
        [switch]$Yes,
        [switch]$Force,
        [int]$TimeoutSec = 20,
        [scriptblock]$Query,
        [scriptblock]$Apply,
        [scriptblock]$Confirm
    )
    $script:MaestroUpdateExit = 1
    if (-not $Check) {
        Write-Output 'Buscando actualizaciones...'
        Write-Output ''
    }
    if ($null -eq (ConvertTo-MaestroSemVer $CurrentVersion)) {
        Write-Output "La version instalada no es un SemVer valido: $CurrentVersion."
        Write-Output 'Maestro no se modifico.'
        return
    }
    if ($Query) { $offer = & $Query $Root $CurrentVersion $TimeoutSec }
    else { $offer = Get-MaestroUpdateOffer -Root $Root -CurrentVersion $CurrentVersion -TimeoutSec $TimeoutSec }
    if (-not $offer -or -not $offer.Ok) {
        $failLines = @('No pude consultar actualizaciones.', 'Maestro no se modifico.')
        if ($offer -and $offer.Lines) { $failLines = @($offer.Lines) }
        foreach ($line in $failLines) { if ($null -ne $line) { Write-Output $line } }
        return
    }
    $cmp = Compare-MaestroSemVer $CurrentVersion $offer.Remote
    if ($null -eq $cmp) {
        Write-Output "La version remota no es valida: $($offer.Remote)."
        Write-Output 'Esperaba un SemVer como 0.3.0 en scripts/maestro.ps1.'
        Write-Output 'Maestro no se modifico.'
        return
    }
    if ($cmp -gt 0) {
        Write-MaestroVersionPair $CurrentVersion $offer.Remote
        Write-Output ''
        Write-Output 'La version remota es mas antigua. No baje de version.'
        Write-Output 'Maestro no se modifico.'
        return
    }
    $same = ($cmp -eq 0)
    if ($same -and -not $Force) {
        if ($Check) {
            Write-Output "Maestro $CurrentVersion"
            Write-Output 'Ya estas usando la version mas reciente.'
        }
        else {
            Write-MaestroVersionPair $CurrentVersion $offer.Remote
            Write-Output ''
            Write-Output 'Ya estas usando la version mas reciente.'
        }
        $script:MaestroUpdateExit = 0
        return
    }
    if ($Check) {
        Write-Output "Maestro $CurrentVersion"
        Write-Output "Ultima version disponible: $($offer.Remote)"
        Write-Output ''
        Write-Output 'Hay una actualizacion disponible.'
        Write-Output 'Ejecuta `maestro update` para instalarla.'
        $script:MaestroUpdateExit = 0
        return
    }
    if ($offer.Dirty) {
        Write-Output "Hay cambios locales en $($offer.Install)."
        Write-Output "No reemplace archivos. Maestro sigue en $CurrentVersion."
        Write-Output 'Revisa git status en esa carpeta, guarda o revierte esos cambios, y vuelve a ejecutar maestro update.'
        return
    }
    if ([int]$offer.Ahead -ne 0) {
        $label = if ($offer.Label) { $offer.Label } else { 'el remoto' }
        Write-Output "Hay commits locales que no estan en $label."
        Write-Output "No hice merge ni reset. Maestro sigue en $CurrentVersion."
        Write-Output 'maestro update no mezcla ni borra ese trabajo. Integra los commits a mano o usa un clon limpio.'
        return
    }
    Write-MaestroVersionPair $CurrentVersion $offer.Remote
    Write-Output ''
    if ($Force -and $same) { Write-Output 'Se reinstalara la version mas reciente.'; Write-Output '' }
    if (-not $Yes) {
        Write-Output 'Actualizar? [Y/n]'
        $accepted = $null
        if ($Confirm) { $accepted = [bool](& $Confirm) }
        else { $accepted = Read-MaestroUpdateYes }
        if ($null -eq $accepted) {
            Write-Output 'No hay confirmacion interactiva. No se modifico nada.'
            Write-Output 'Ejecuta maestro update en una terminal, o maestro update --yes.'
            return
        }
        if (-not $accepted) {
            Write-Output 'Actualizacion cancelada. No se modifico nada.'
            $script:MaestroUpdateExit = 0
            return
        }
    }
    Write-Output 'Actualizando Maestro...'
    Write-Output '[OK] Archivos obtenidos'
    if ($Apply) { $applied = & $Apply $offer }
    else {
        $applied = Install-MaestroGitUpdate -Install $offer.Install -Sha $offer.Sha -ExpectedVersion $offer.Remote -PreviousVersion $CurrentVersion
    }
    if (-not $applied -or -not $applied.Ok) {
        $badLines = @('No pude actualizar la instalacion.', 'Maestro no quedo en la version nueva.')
        if ($applied -and $applied.Lines) { $badLines = @($applied.Lines) }
        foreach ($line in $badLines) { if ($null -ne $line) { Write-Output $line } }
        return
    }
    Write-Output '[OK] Instalacion actualizada'
    Write-Output "[OK] Maestro $($applied.Version)"
    Write-Output ''
    Write-Output 'Actualizacion completada.'
    $script:MaestroUpdateExit = 0
}

function Get-MaestroDoctorUpdateLines {
    param($Offer, [string]$CurrentVersion)
    $quiet = @{ Lines = @(); Hint = $null; Error = $false }
    $unknown = @{ Lines = @('[--] No fue posible comprobar actualizaciones'); Hint = $null; Error = $false }
    if (-not $Offer -or -not $Offer.Ok) { return $unknown }
    $cmp = Compare-MaestroSemVer $CurrentVersion $Offer.Remote
    if ($null -eq $cmp) { return $unknown }
    if ($cmp -lt 0) {
        return @{
            Lines = @("[!] Maestro $CurrentVersion - disponible $($Offer.Remote)")
            Hint  = 'Ejecuta `maestro update` para actualizar.'
            Error = $false
        }
    }
    return $quiet
}
