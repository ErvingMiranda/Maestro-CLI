# Quita la funcion maestro del perfil de PowerShell del usuario actual.
# No toca el PATH del sistema.
param(
    [string]$ProfilePath = $PROFILE
)
$ErrorActionPreference = 'Stop'

if (-not (Test-Path -LiteralPath $ProfilePath)) {
    Write-Output 'No habia una instalacion de maestro en este perfil.'
    exit 0
}
$current = [System.IO.File]::ReadAllText($ProfilePath)
$pattern = '(?s)\r?\n*# >>> maestro >>>.*?# <<< maestro <<<\r?\n*'
if ($current -notmatch '# >>> maestro >>>') {
    Write-Output 'No habia una instalacion de maestro en este perfil.'
    exit 0
}
$updated = [regex]::Replace($current, $pattern, "`r`n")
$utf8 = New-Object System.Text.UTF8Encoding $false
[System.IO.File]::WriteAllText($ProfilePath, $updated.TrimEnd() + "`r`n", $utf8)
Write-Output "Quitada la funcion maestro de:"
Write-Output "  $ProfilePath"
Write-Output 'Abre una terminal nueva para que deje de existir.'
exit 0
