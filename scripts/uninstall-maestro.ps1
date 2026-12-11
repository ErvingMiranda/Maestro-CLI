# Quita la funcion maestro del perfil de PowerShell del usuario actual.
# No toca el PATH del sistema.
param(
    [string]$ProfilePath = $PROFILE
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Maestro.Profile.ps1')

$profileData = Read-MaestroProfile $ProfilePath
# El separador que agrego install (o el salto previo) sale junto con el bloque; el resto queda intacto.
$pattern = '(?:\r?\n)?' + $MaestroBlockPattern + '(?:\r?\n)?'
if (-not [regex]::IsMatch($profileData.Text, $pattern)) {
    Write-Output 'No habia una instalacion de maestro en este perfil.'
    exit 0
}
Write-MaestroProfile $ProfilePath ([regex]::Replace($profileData.Text, $pattern, '')) $profileData.Encoding
Write-Output "Quitada la funcion maestro de:"
Write-Output "  $ProfilePath"
Write-Output 'Abre una terminal nueva para que deje de existir.'
exit 0
