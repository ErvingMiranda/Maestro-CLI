# Pruebas de maestro update. No tocan el clon real: el remoto se simula o es un Git temporal.
$ErrorActionPreference = 'Continue'
$Root = Split-Path -Parent $PSScriptRoot
$Maestro = Join-Path $Root 'scripts\maestro.ps1'
$script:failed = 0
$script:temps = New-Object System.Collections.Generic.List[string]
$realBefore = (& git -C $Root status --porcelain | Out-String)

function Check([string]$Name, [bool]$Ok, [string]$Detail) {
    if ($Ok) { Write-Output "OK  $Name"; return }
    Write-Output "FAIL $Name"
    if ($Detail) {
        $shown = $Detail.Trim()
        if ($shown.Length -gt 900) { $shown = $shown.Substring(0, 900) }
        Write-Output $shown
    }
    $script:failed++
}

function Norm([string]$Text) {
    if ($null -eq $Text) { return '' }
    return (($Text -replace "`r`n", "`n").Trim())
}

function New-TempDir([string]$Name) {
    $path = Join-Path $env:TEMP ("maestro-update-$Name-" + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $path | Out-Null
    $script:temps.Add($path)
    return $path
}

function Invoke-Maestro([string]$WorkDir, [string[]]$ArgList) {
    Push-Location $WorkDir
    try {
        $text = & powershell.exe -NoProfile -File $Maestro @ArgList 2>&1 | Out-String
        return @{ Code = $LASTEXITCODE; Out = $text }
    }
    finally { Pop-Location }
}

function Fail { param([string]$Message, [int]$Code = 2); throw $Message }
. (Join-Path $Root 'scripts\Maestro.Cli.ps1')
. (Join-Path $Root 'scripts\Maestro.Update.ps1')

function Capture([scriptblock]$Body) {
    $script:MaestroUpdateExit = -1
    $text = (& $Body | Out-String)
    return @{ Code = $script:MaestroUpdateExit; Out = (Norm $text) }
}

function Git-C([string]$Repo, [string[]]$GitArgs) {
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    $out = & git -C $Repo -c commit.gpgsign=false -c user.name=maestro-test -c user.email=maestro-test@example.com @GitArgs 2>&1
    $code = $LASTEXITCODE
    $ErrorActionPreference = $prev
    if ($code -ne 0) { throw (("git " + ($GitArgs -join ' ') + " -> " + (Norm ($out | Out-String)))) }
}

function Write-Stub([string]$Repo, [string]$Version, [string]$Reported, [string]$Extra) {
    if (-not $Reported) { $Reported = $Version }
    $dir = Join-Path $Repo 'scripts'
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
    $lines = @(
        "`$script:MaestroVersion = '$Version'"
        "if (`$args -contains '--version') { Write-Output 'maestro $Reported'; exit 0 }"
    )
    if ($Extra) { $lines += "# $Extra" }
    $path = Join-Path $dir 'maestro.ps1'
    [System.IO.File]::WriteAllText($path, ($lines -join "`r`n") + "`r`n")
}

function Init-Repo([string]$Repo) {
    & git -C $Repo init -q -b main
    if ($LASTEXITCODE -ne 0) { & git -C $Repo init -q }
    if ($LASTEXITCODE -ne 0) { throw "init fallo en $Repo" }
}

function New-Pair([string]$Version) {
    $origin = New-TempDir 'origin'
    $clone = New-TempDir 'clone'
    Init-Repo $origin
    Write-Stub $origin $Version
    Git-C $origin @('add', '--', 'scripts/maestro.ps1')
    Git-C $origin @('commit', '-q', '-m', "v$Version")
    & git clone -q $origin $clone
    if ($LASTEXITCODE -ne 0) { throw "clone fallo" }
    return @{ Origin = $origin; Clone = ([System.IO.Path]::GetFullPath($clone)) }
}

function Publish([string]$Origin, [string]$Version, [string]$Reported, [string]$Extra) {
    Write-Stub $Origin $Version $Reported $Extra
    Git-C $Origin @('add', '--', 'scripts/maestro.ps1')
    Git-C $Origin @('commit', '-q', '-m', "pub $Version")
}

function Head-Of([string]$Repo) {
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    $sha = Norm (& git -C $Repo rev-parse HEAD | Out-String)
    $ErrorActionPreference = $prev
    return $sha
}

function Disk-Version([string]$Repo) {
    return Get-MaestroVersionFromSource ([System.IO.File]::ReadAllText((Join-Path $Repo 'scripts\maestro.ps1')))
}

function Run-Update {
    param(
        [string]$Repo,
        [string]$Current,
        [bool]$Check,
        [bool]$Yes,
        [bool]$Force,
        [scriptblock]$Confirm
    )
    $boundRepo = $Repo
    $boundCurrent = $Current
    $boundCheck = $Check
    $boundYes = $Yes
    $boundForce = $Force
    $boundConfirm = $Confirm
    $body = {
        Invoke-MaestroUpdateCommand -Root $boundRepo -CurrentVersion $boundCurrent -Check:$boundCheck -Yes:$boundYes -Force:$boundForce -TimeoutSec 20 -Confirm $boundConfirm
    }.GetNewClosure()
    return (Capture $body)
}

try {
    Check '0.10.0 > 0.9.0' ((Compare-MaestroSemVer '0.10.0' '0.9.0') -eq 1) 'comparacion'
    Check '0.9.0 < 0.10.0' ((Compare-MaestroSemVer '0.9.0' '0.10.0') -eq -1) 'comparacion'
    Check '0.2 == 0.2.0' ((Compare-MaestroSemVer '0.2' '0.2.0') -eq 0) 'comparacion'
    Check 'v0.3.0 == 0.3.0' ((Compare-MaestroSemVer 'v0.3.0' '0.3.0') -eq 0) 'comparacion'
    Check 'version invalida' ($null -eq (Compare-MaestroSemVer '0.2.0' 'latest')) 'comparacion'
    $lex = '0.9.0' -gt '0.10.0'
    Check 'no es orden de texto' ($lex -and ((Compare-MaestroSemVer '0.10.0' '0.9.0') -eq 1)) 'el texto diria lo contrario'

    $src = [System.IO.File]::ReadAllText($Maestro)
    $hits = [regex]::Matches($src, '(?m)^[ \t]*\$script:MaestroVersion\s*=')
    $declaredVersion = Get-MaestroVersionFromSource $src
    Check 'una sola fuente' ($hits.Count -eq 1 -and $declaredVersion -match '^\d+\.\d+\.\d+$') $src.Substring(0, 120)

    $parsed = ConvertFrom-MaestroArguments -ArgumentList @('update', '--check')
    Check 'parser --check' ($parsed.Command -eq 'update' -and $parsed.UpdateCheck -and -not $parsed.UpdateYes -and -not $parsed.UpdateForce) ''
    $parsedYes = ConvertFrom-MaestroArguments -ArgumentList @('update', '--yes', '--force')
    Check 'parser --yes --force' ($parsedYes.UpdateYes -and $parsedYes.UpdateForce -and -not $parsedYes.UpdateCheck) ''
    $badOpt = ''
    try { ConvertFrom-MaestroArguments -ArgumentList @('run', '--yes') } catch { $badOpt = [string]$_.Exception.Message }
    Check 'run rechaza --yes' ($badOpt -match 'desconocida') $badOpt
    $badRepo = ''
    try { ConvertFrom-MaestroArguments -ArgumentList @('update', '--repo', 'C:\otro') } catch { $badRepo = [string]$_.Exception.Message }
    Check 'update rechaza --repo' ($badRepo -match 'no acepta') $badRepo

    $up = Get-MaestroDoctorUpdateLines -Offer @{ Ok = $true; Remote = '0.3.0' } -CurrentVersion '0.2.0'
    $upText = Norm (@($up.Lines) -join "`n")
    Check 'doctor ve actualizacion' ($upText -eq '[!] Maestro 0.2.0 - disponible 0.3.0' -and $up.Hint -eq 'Ejecuta `maestro update` para actualizar.' -and -not $up.Error) $upText
    $off = Get-MaestroDoctorUpdateLines -Offer @{ Ok = $false; Kind = 'offline' } -CurrentVersion '0.2.0'
    Check 'doctor sin red no falla' ((Norm (@($off.Lines) -join "`n")) -eq '[--] No fue posible comprobar actualizaciones' -and -not $off.Error -and -not $off.Hint) ''
    $sameDoc = Get-MaestroDoctorUpdateLines -Offer @{ Ok = $true; Remote = '0.2.0' } -CurrentVersion '0.2.0'
    Check 'doctor al dia calla' (@($sameDoc.Lines).Count -eq 0 -and -not $sameDoc.Error) ''

    $script:spy = 0
    $checkNew = Capture {
        Invoke-MaestroUpdateCommand -Root 'C:\no' -CurrentVersion '0.2.0' -Check -TimeoutSec 5 -Query {
            @{ Ok = $true; Remote = '0.3.0'; Sha = 'abc'; Dirty = $false; Ahead = 0; Install = 'C:\no' }
        } -Apply { $script:spy++; @{ Ok = $true; Version = '0.3.0' } }
    }
    $wantNew = @'
Maestro 0.2.0
Ultima version disponible: 0.3.0

Hay una actualizacion disponible.
Ejecuta `maestro update` para instalarla.
'@
    Check 'check con actualizacion' ($checkNew.Code -eq 0 -and $checkNew.Out -eq (Norm $wantNew) -and $script:spy -eq 0) $checkNew.Out

    $script:spy = 0
    $checkSame = Capture {
        Invoke-MaestroUpdateCommand -Root 'C:\no' -CurrentVersion '0.2.0' -Check -TimeoutSec 5 -Query {
            @{ Ok = $true; Remote = '0.2.0'; Sha = 'abc'; Dirty = $false; Ahead = 0; Install = 'C:\no' }
        } -Apply { $script:spy++; @{ Ok = $true; Version = '0.2.0' } }
    }
    $wantSame = @'
Maestro 0.2.0
Ya estas usando la version mas reciente.
'@
    Check 'check al dia' ($checkSame.Code -eq 0 -and $checkSame.Out -eq (Norm $wantSame) -and $script:spy -eq 0) $checkSame.Out

    $script:spy = 0
    $rejected = Capture {
        Invoke-MaestroUpdateCommand -Root 'C:\no' -CurrentVersion '0.2.0' -TimeoutSec 5 -Query {
            @{ Ok = $true; Remote = '0.3.0'; Sha = 'abc'; Dirty = $false; Ahead = 0; Install = 'C:\Maestro' }
        } -Apply { $script:spy++; @{ Ok = $true; Version = '0.3.0' } } -Confirm { $false }
    }
    $wantNo = @'
Buscando actualizaciones...

Instalada:   0.2.0
Disponible:  0.3.0

Actualizar? [Y/n]
Actualizacion cancelada. No se modifico nada.
'@
    Check 'confirmacion rechazada' ($rejected.Code -eq 0 -and $rejected.Out -eq (Norm $wantNo) -and $script:spy -eq 0) $rejected.Out

    $script:spy = 0
    $script:asked = 0
    $yes = Capture {
        Invoke-MaestroUpdateCommand -Root 'C:\no' -CurrentVersion '0.2.0' -Yes -TimeoutSec 5 -Query {
            @{ Ok = $true; Remote = '0.3.0'; Sha = 'abc'; Dirty = $false; Ahead = 0; Install = 'C:\Maestro' }
        } -Apply { $script:spy++; @{ Ok = $true; Version = '0.3.0' } } -Confirm { $script:asked++; $false }
    }
    Check '--yes no pregunta' ($yes.Code -eq 0 -and $script:spy -eq 1 -and $script:asked -eq 0 -and $yes.Out -match '\[OK\] Maestro 0\.3\.0' -and $yes.Out -match 'Actualizacion completada\.') $yes.Out

    $script:spy = 0
    $forced = Capture {
        Invoke-MaestroUpdateCommand -Root 'C:\no' -CurrentVersion '0.2.0' -Force -Yes -TimeoutSec 5 -Query {
            @{ Ok = $true; Remote = '0.2.0'; Sha = 'abc'; Dirty = $false; Ahead = 0; Install = 'C:\Maestro' }
        } -Apply { $script:spy++; @{ Ok = $true; Version = '0.2.0' } }
    }
    Check '--force reinstala' ($forced.Code -eq 0 -and $script:spy -eq 1 -and $forced.Out -match 'Se reinstalara la version mas reciente\.' -and $forced.Out -match 'Actualizacion completada\.') $forced.Out

    $script:spy = 0
    $offline = Capture {
        Invoke-MaestroUpdateCommand -Root 'C:\no' -CurrentVersion '0.2.0' -Yes -TimeoutSec 5 -Query {
            @{ Ok = $false; Kind = 'offline'; Lines = @('No hay conexion para consultar actualizaciones.', 'Maestro no se modifico.') }
        } -Apply { $script:spy++; @{ Ok = $true; Version = '0.3.0' } }
    }
    Check 'fallo de red' ($offline.Code -eq 1 -and $script:spy -eq 0 -and $offline.Out -match 'No hay conexion' -and $offline.Out -match 'no se modifico') $offline.Out

    $script:spy = 0
    $badVer = Capture {
        Invoke-MaestroUpdateCommand -Root 'C:\no' -CurrentVersion '0.2.0' -Check -TimeoutSec 5 -Query {
            @{ Ok = $true; Remote = 'latest'; Sha = 'abc'; Dirty = $false; Ahead = 0; Install = 'C:\no' }
        } -Apply { $script:spy++; @{ Ok = $true; Version = 'latest' } }
    }
    Check 'version remota invalida' ($badVer.Code -eq 1 -and $script:spy -eq 0 -and $badVer.Out -match 'no es valida' -and $badVer.Out -match 'no se modifico') $badVer.Out

    $script:spy = 0
    $older = Capture {
        Invoke-MaestroUpdateCommand -Root 'C:\no' -CurrentVersion '0.3.0' -Yes -TimeoutSec 5 -Query {
            @{ Ok = $true; Remote = '0.2.0'; Sha = 'abc'; Dirty = $false; Ahead = 0; Install = 'C:\no' }
        } -Apply { $script:spy++; @{ Ok = $true; Version = '0.2.0' } }
    }
    Check 'remoto mas antiguo' ($older.Code -eq 1 -and $script:spy -eq 0 -and $older.Out -match 'mas antigua' -and $older.Out -match 'no se modifico') $older.Out

    $script:spy = 0
    $dirtyFake = Capture {
        Invoke-MaestroUpdateCommand -Root 'C:\no' -CurrentVersion '0.2.0' -Yes -TimeoutSec 5 -Query {
            @{ Ok = $true; Remote = '0.3.0'; Sha = 'abc'; Dirty = $true; Ahead = 0; Install = 'C:\Maestro' }
        } -Apply { $script:spy++; @{ Ok = $true; Version = '0.3.0' } }
    }
    Check 'cambios locales' ($dirtyFake.Code -eq 1 -and $script:spy -eq 0 -and $dirtyFake.Out -match 'cambios locales' -and $dirtyFake.Out -notmatch 'Actualizando') $dirtyFake.Out

    $realProbe = Get-MaestroRunningVersion $Maestro
    Check 'probe de la CLI real' ($realProbe.Ok -and $realProbe.File -eq $declaredVersion -and $realProbe.Reported -eq $declaredVersion) "file=$($realProbe.File) reported=$($realProbe.Reported)"

    $pair = New-Pair '0.2.0'
    Publish $pair.Origin '0.3.0'
    $head = Head-Of $pair.Clone
    $cwd = New-TempDir 'cwd'
    Push-Location $cwd
    try {
        $offer = Get-MaestroUpdateOffer -Root $pair.Clone -CurrentVersion '0.2.0' -TimeoutSec 20
    }
    finally { Pop-Location }
    Check 'no usa el directorio actual' ($offer.Ok -and $offer.Install -eq $pair.Clone -and $offer.Remote -eq '0.3.0' -and $offer.Ahead -eq 0) ("install=$($offer.Install) remote=$($offer.Remote) kind=$($offer.Kind)")
    $checked = Run-Update -Repo $pair.Clone -Current '0.2.0' -Check $true
    Check 'check real no cambia HEAD' ($checked.Code -eq 0 -and (Head-Of $pair.Clone) -eq $head -and (Disk-Version $pair.Clone) -eq '0.2.0' -and $checked.Out -match '0\.3\.0') $checked.Out
    $rejectedGit = Run-Update -Repo $pair.Clone -Current '0.2.0' -Confirm { $false }
    Check 'rechazo real no cambia archivos' ($rejectedGit.Code -eq 0 -and (Head-Of $pair.Clone) -eq $head -and $rejectedGit.Out -match 'cancelada' -and $rejectedGit.Out -notmatch 'Actualizando') $rejectedGit.Out
    $updated = Run-Update -Repo $pair.Clone -Current '0.2.0' -Yes $true
    $afterProbe = Get-MaestroRunningVersion (Join-Path $pair.Clone 'scripts\maestro.ps1')
    Check 'yes instala y verifica' ($updated.Code -eq 0 -and $updated.Out -match '\[OK\] Archivos obtenidos' -and $updated.Out -match '\[OK\] Instalacion actualizada' -and $updated.Out -match '\[OK\] Maestro 0\.3\.0' -and (Disk-Version $pair.Clone) -eq '0.3.0' -and $afterProbe.Reported -eq '0.3.0' -and (Head-Of $pair.Clone) -ne $head) $updated.Out

    $samePair = New-Pair '0.2.0'
    Publish $samePair.Origin '0.2.0' $null 'rebuilt'
    $sameHead = Head-Of $samePair.Clone
    $sameCheck = Run-Update -Repo $samePair.Clone -Current '0.2.0' -Check $true
    Check 'misma version no se mueve' ($sameCheck.Code -eq 0 -and $sameCheck.Out -match 'Ya estas usando la version mas reciente\.' -and (Head-Of $samePair.Clone) -eq $sameHead) $sameCheck.Out
    $sameForce = Run-Update -Repo $samePair.Clone -Current '0.2.0' -Force $true -Yes $true
    $forcedText = [System.IO.File]::ReadAllText((Join-Path $samePair.Clone 'scripts\maestro.ps1'))
    Check 'force real reinstala' ($sameForce.Code -eq 0 -and (Head-Of $samePair.Clone) -ne $sameHead -and (Disk-Version $samePair.Clone) -eq '0.2.0' -and $forcedText -match 'rebuilt' -and $sameForce.Out -match 'Actualizacion completada\.') $sameForce.Out

    $dirtyPair = New-Pair '0.2.0'
    Publish $dirtyPair.Origin '0.3.0'
    Add-Content -LiteralPath (Join-Path $dirtyPair.Clone 'scripts\maestro.ps1') -Value '# local' -Encoding Ascii
    $dirtyHead = Head-Of $dirtyPair.Clone
    $dirtyRun = Run-Update -Repo $dirtyPair.Clone -Current '0.2.0' -Yes $true
    Check 'git sucio se detiene' ($dirtyRun.Code -eq 1 -and $dirtyRun.Out -match 'cambios locales' -and $dirtyRun.Out -notmatch 'Actualizando' -and (Head-Of $dirtyPair.Clone) -eq $dirtyHead -and (Disk-Version $dirtyPair.Clone) -eq '0.2.0') $dirtyRun.Out

    $aheadPair = New-Pair '0.2.0'
    Publish $aheadPair.Origin '0.3.0'
    Add-Content -LiteralPath (Join-Path $aheadPair.Clone 'scripts\maestro.ps1') -Value '# mine' -Encoding Ascii
    Git-C $aheadPair.Clone @('add', '--', 'scripts/maestro.ps1')
    Git-C $aheadPair.Clone @('commit', '-q', '-m', 'local')
    $aheadHead = Head-Of $aheadPair.Clone
    $aheadRun = Run-Update -Repo $aheadPair.Clone -Current '0.2.0' -Yes $true
    Check 'commits locales se detienen' ($aheadRun.Code -eq 1 -and $aheadRun.Out -match 'commits locales' -and (Head-Of $aheadPair.Clone) -eq $aheadHead -and $aheadRun.Out -notmatch 'Actualizando') $aheadRun.Out
    $aheadOffer = Get-MaestroUpdateOffer -Root $aheadPair.Clone -CurrentVersion '0.2.0' -TimeoutSec 20
    if ($aheadOffer.Ok -and $aheadOffer.Sha) {
        $blocked = Install-MaestroGitUpdate -Install $aheadPair.Clone -Sha $aheadOffer.Sha -ExpectedVersion '0.3.0' -PreviousVersion '0.2.0'
    }
    else {
        $blocked = @{ Ok = $true; Lines = @('la oferta no trajo un sha') }
    }
    Check 'no reemplaza si no es fast-forward' (-not $blocked.Ok -and (Head-Of $aheadPair.Clone) -eq $aheadHead -and (Norm (@($blocked.Lines) -join "`n")) -match 'No hice merge') (Norm (@($blocked.Lines) -join "`n"))

    $oldPair = New-Pair '0.2.0'
    Write-Stub $oldPair.Clone '0.3.0'
    Git-C $oldPair.Clone @('add', '--', 'scripts/maestro.ps1')
    Git-C $oldPair.Clone @('commit', '-q', '-m', 'local-new')
    $oldHead = Head-Of $oldPair.Clone
    $oldRun = Run-Update -Repo $oldPair.Clone -Current '0.3.0' -Yes $true
    Check 'remoto antiguo real' ($oldRun.Code -eq 1 -and $oldRun.Out -match 'mas antigua' -and (Head-Of $oldPair.Clone) -eq $oldHead -and (Disk-Version $oldPair.Clone) -eq '0.3.0') $oldRun.Out

    $badPair = New-Pair '0.2.0'
    Publish $badPair.Origin 'latest'
    $badHead = Head-Of $badPair.Clone
    $badRun = Run-Update -Repo $badPair.Clone -Current '0.2.0' -Check $true
    Check 'metadata remota invalida' ($badRun.Code -eq 1 -and $badRun.Out -match 'no es valida' -and (Head-Of $badPair.Clone) -eq $badHead) $badRun.Out

    $rollPair = New-Pair '0.2.0'
    Publish $rollPair.Origin '0.3.0' '9.9.9'
    $rollHead = Head-Of $rollPair.Clone
    $roll = Run-Update -Repo $rollPair.Clone -Current '0.2.0' -Yes $true
    Check 'version final incorrecta vuelve atras' ($roll.Code -eq 1 -and $roll.Out -match 'Volvi a la revision anterior' -and $roll.Out -notmatch 'Actualizacion completada' -and (Head-Of $rollPair.Clone) -eq $rollHead -and (Disk-Version $rollPair.Clone) -eq '0.2.0') $roll.Out

    $empty = New-TempDir 'empty'
    $unknown = Get-MaestroUpdateOffer -Root $empty -CurrentVersion '0.2.0' -TimeoutSec 5
    Check 'instalacion no reconocida' ($unknown.Kind -eq 'unrecognized' -and (Norm (@($unknown.Lines) -join "`n")) -match 'No reconozco') (Norm (@($unknown.Lines) -join "`n"))

    $lone = New-TempDir 'lone'
    Init-Repo $lone
    Write-Stub $lone '0.2.0'
    Git-C $lone @('add', '--', 'scripts/maestro.ps1')
    Git-C $lone @('commit', '-q', '-m', 'solo')
    $noRemote = Get-MaestroUpdateOffer -Root $lone -CurrentVersion '0.2.0' -TimeoutSec 5
    Check 'sin remoto' ($noRemote.Kind -eq 'remote' -and (Norm (@($noRemote.Lines) -join "`n")) -match 'no tiene un remoto') (Norm (@($noRemote.Lines) -join "`n"))
    $gitDir = Norm (& git -C $lone rev-parse --git-dir | Out-String)
    if (-not [System.IO.Path]::IsPathRooted($gitDir)) { $gitDir = Join-Path $lone $gitDir }
    [System.IO.File]::WriteAllText((Join-Path $gitDir 'MERGE_HEAD'), (Head-Of $lone) + "`n")
    $busy = Get-MaestroUpdateOffer -Root $lone -CurrentVersion '0.2.0' -TimeoutSec 5
    Check 'actualizacion interrumpida' ($busy.Kind -eq 'interrupted' -and (Norm (@($busy.Lines) -join "`n")) -match 'merge o rebase') (Norm (@($busy.Lines) -join "`n"))

    $net = New-TempDir 'net'
    Init-Repo $net
    Write-Stub $net '0.2.0'
    Git-C $net @('add', '--', 'scripts/maestro.ps1')
    Git-C $net @('commit', '-q', '-m', 'net')
    Git-C $net @('remote', 'add', 'origin', 'https://127.0.0.1:9/maestro.git')
    $netHead = Head-Of $net
    $netOffer = Get-MaestroUpdateOffer -Root $net -CurrentVersion '0.2.0' -TimeoutSec 5
    $netText = Norm (@($netOffer.Lines) -join "`n")
    Check 'remoto inalcanzable' (-not $netOffer.Ok -and $netText -match 'no se modifico' -and (Head-Of $net) -eq $netHead -and ($netOffer.Kind -in @('offline', 'timeout', 'remote'))) "$($netOffer.Kind) $netText"

    $other = New-TempDir 'other'
    $help = Invoke-Maestro $other @('update', '--help')
    $helpOk = $help.Code -eq 0 -and $help.Out -match '(?m)^USO\s*$' -and $help.Out -match 'maestro update \[opciones\]' -and $help.Out -match '--check\s+Solo comprobar actualizaciones' -and $help.Out -match '--yes\s+No pedir confirmacion' -and $help.Out -match '--force\s+Reinstalar la version mas reciente' -and $help.Out -match '--help\s+Mostrar esta ayuda' -and $help.Out -match 'EJEMPLOS' -and $help.Out -match 'maestro update --yes' -and $help.Out -match 'maestro update --force'
    Check 'update --help' $helpOk $help.Out
    $global = Invoke-Maestro $other @('--help')
    Check 'help global incluye update' ($global.Code -eq 0 -and $global.Out -match 'update\s+Comprueba e instala una version mas reciente de Maestro') $global.Out
    $version = Invoke-Maestro $other @('--version')
    Check 'version no busca red' ($version.Code -eq 0 -and (Norm $version.Out) -eq "maestro $declaredVersion" -and $version.Out -notmatch 'Buscando') $version.Out
    $statusBeforeCheck = (& git -C $Root status --porcelain | Out-String)
    $live = Invoke-Maestro $other @('update', '--check')
    $statusAfterCheck = (& git -C $Root status --porcelain | Out-String)
    $liveSameFiles = $statusBeforeCheck -eq $statusAfterCheck
    $liveNotCwd = $live.Out -notmatch [regex]::Escape($other)
    $liveNoRemote = $live.Code -eq 1 -and $live.Out -match 'no tiene un remoto' -and $live.Out -match [regex]::Escape($Root)
    $liveCurrent = $live.Code -eq 0 -and $live.Out -match 'version mas reciente|Hay una actualizacion disponible'
    $liveOlder = $live.Code -eq 1 -and $live.Out -match 'mas antigua' -and $live.Out -match 'Maestro no se modifico'
    Check 'check real no toca esta instalacion' ($liveSameFiles -and $liveNotCwd -and ($liveNoRemote -or $liveCurrent -or $liveOlder)) $live.Out
    $stubDir = New-TempDir 'doctor-stub'
    [IO.File]::WriteAllText((Join-Path $stubDir 'out.txt'), 'codex-cli 0.162.1')
    [IO.File]::WriteAllText((Join-Path $stubDir 'err.txt'), '')
    $env:MAESTRO_STUB_CODE = '0'; $env:MAESTRO_STUB_STDOUT = Join-Path $stubDir 'out.txt'; $env:MAESTRO_STUB_STDERR = Join-Path $stubDir 'err.txt'
    $doctor = Invoke-Maestro $other @('doctor')
    Remove-Item Env:\MAESTRO_STUB_CODE, Env:\MAESTRO_STUB_STDOUT, Env:\MAESTRO_STUB_STDERR
    # Updates may be current (quiet), newer (hint), or unreachable (advisory).
    # Missing Codex/Claude on CI is an independent doctor error, not a network error.
    $readinessErrors = @($doctor.Out -split '\r?\n' | Where-Object { $_ -match '^\[XX\]' })
    $badUpdateError = $doctor.Out -match '(?im)^\[XX\].*actualizaci[oó]n'
    $readinessSummary = $doctor.Out -match 'Maestro (no esta listo|puede usarse, con advertencias|esta listo)\.'
    $expectedExit = if ($readinessErrors.Count) { 1 } else { 0 }
    Check 'doctor avisa sin convertir la red en XX' ($doctor.Code -eq $expectedExit -and -not $badUpdateError -and $readinessSummary) $doctor.Out
    $usage = Invoke-Maestro $other @('update', '--repo', 'C:\otro')
    Check 'cli rechaza --repo' ($usage.Code -eq 2 -and $usage.Out -match 'no acepta') $usage.Out

    # Instalacion real (copia del HEAD): cambiar el driver con el editor de config no ensucia Git ni frena update.
    $prefOrigin = New-TempDir 'pref-origin'; $prefClone = New-TempDir 'pref-clone'; $prefLocal = New-TempDir 'pref-local'
    & git clone -q $Root $prefOrigin; & git clone -q $prefOrigin $prefClone
    $prefEntry = Join-Path $prefClone 'scripts\maestro.ps1'
    $savedLocal = $env:LOCALAPPDATA
    try {
        $env:LOCALAPPDATA = $prefLocal
        # El mismo editor que usan GUI y TUI al pulsar Guardar, con el codigo del clon instalado.
        $prefSave = (& powershell.exe -NoProfile -Command ". '$(Join-Path $prefClone 'tests\TestSupport.ps1')'; Set-MaestroConfigValues (Get-MaestroUserConfigPath) @{ 'driver.default' = 'claude' }" 2>&1 | Out-String)
        $prefStatus = (& git -C $prefClone status --porcelain | Out-String).Trim()
        $prefShow = (& powershell.exe -NoProfile -File $prefEntry config show 2>&1 | Out-String)
        $parts = $declaredVersion.Split('.'); $next = "$($parts[0]).$($parts[1]).$([int]$parts[2] + 1)"
        $originEntry = Join-Path $prefOrigin 'scripts\maestro.ps1'
        [IO.File]::WriteAllText($originEntry, ([IO.File]::ReadAllText($originEntry) -replace "MaestroVersion = '[^']+'", "MaestroVersion = '$next'"), (New-Object Text.UTF8Encoding $false))
        Git-C $prefOrigin @('commit', '-q', '-am', "pub $next")
        Push-Location $prefClone
        try { $prefUpdate = (& powershell.exe -NoProfile -File $prefEntry update --yes 2>&1 | Out-String); $prefUpdateCode = $LASTEXITCODE }
        finally { Pop-Location }
        $prefAfter = (& powershell.exe -NoProfile -File $prefEntry config show 2>&1 | Out-String)
    }
    finally { $env:LOCALAPPDATA = $savedLocal }
    Check 'cambiar driver deja el checkout limpio' (-not $prefStatus -and $prefShow -match '(?m)^driver\s+claude' -and $prefShow -match '(?m)^driver\s+preferencias de usuario') ($prefSave + $prefStatus + $prefShow)
    Check 'update funciona tras cambiar driver y conserva la preferencia' ($prefUpdateCode -eq 0 -and $prefUpdate -match "Maestro $([regex]::Escape($next))" -and (Disk-Version $prefClone) -eq $next -and $prefAfter -match '(?m)^driver\s+claude' -and -not (& git -C $prefClone status --porcelain | Out-String).Trim()) ($prefUpdate + $prefAfter)
}
finally {
    foreach ($dir in $script:temps) {
        if (-not $dir -or -not (Test-Path -LiteralPath $dir)) { continue }
        Get-ChildItem -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue | ForEach-Object { $_.Attributes = 'Normal' }
        Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
    }
}

$realAfter = (& git -C $Root status --porcelain | Out-String)
Check 'el clon real no cambio' ($realBefore -eq $realAfter) $realAfter

if ($script:failed -gt 0) {
    Write-Output "FAILED $($script:failed)"
    exit 1
}
Write-Output 'ALL OK'
exit 0
