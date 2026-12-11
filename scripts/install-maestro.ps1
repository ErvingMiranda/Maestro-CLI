# Agrega la funcion maestro al perfil de PowerShell del usuario actual.
# No toca el PATH del sistema. Hay que ejecutarlo a proposito.
param(
    [string]$ProfilePath = $PROFILE
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Maestro.Profile.ps1')

$target = Join-Path $PSScriptRoot 'maestro.ps1'
if (-not (Test-Path -LiteralPath $target)) { Write-Output "No esta $target"; exit 1 }

$profileDir = Split-Path -Parent $ProfilePath
if (-not (Test-Path -LiteralPath $profileDir)) { New-Item -ItemType Directory -Path $profileDir -Force | Out-Null }

$profileData = Read-MaestroProfile $ProfilePath
$current = $profileData.Text
$block = New-MaestroProfileBlock $target
if ([regex]::IsMatch($current, $MaestroBlockPattern)) {
    $updated = [regex]::Replace($current, $MaestroBlockPattern, $block.Replace('$', '$$'))
}
else {
    # Solo se agrega al final; uninstall quita exactamente este separador y el bloque.
    $prefix = if ($current) { $current + "`r`n" } else { '' }
    $updated = $prefix + $block + "`r`n"
}
Write-MaestroProfile $ProfilePath $updated $profileData.Encoding

Write-Output "Instalado en el perfil de PowerShell:"
Write-Output "  $ProfilePath"
Write-Output 'Abre una terminal nueva, o ejecuta: . $PROFILE'
Write-Output 'Prueba: maestro --help'
Write-Output 'No se modifico el PATH del sistema.'
Write-Output 'Para quitarlo: powershell -NoProfile -File .\scripts\uninstall-maestro.ps1'
exit 0
