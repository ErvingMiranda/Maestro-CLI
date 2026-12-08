# Agrega la funcion maestro al perfil de PowerShell del usuario actual.
# No toca el PATH del sistema. Hay que ejecutarlo a proposito.
param(
    [string]$ProfilePath = $PROFILE
)
$ErrorActionPreference = 'Stop'

$target = Join-Path $PSScriptRoot 'maestro.ps1'
if (-not (Test-Path -LiteralPath $target)) { Write-Output "No esta $target"; exit 1 }

$profileDir = Split-Path -Parent $ProfilePath
if (-not (Test-Path -LiteralPath $profileDir)) { New-Item -ItemType Directory -Path $profileDir -Force | Out-Null }
if (-not (Test-Path -LiteralPath $ProfilePath)) { New-Item -ItemType File -Path $ProfilePath -Force | Out-Null }

$escaped = $target.Replace("'", "''")
$block = @"
# >>> maestro >>>
function maestro {
    & '$escaped' @args
}
# <<< maestro <<<
"@
$current = [System.IO.File]::ReadAllText($ProfilePath)
$pattern = '(?s)# >>> maestro >>>.*?# <<< maestro <<<'
$replacement = $block.Replace('$', '$$')
if ([regex]::IsMatch($current, $pattern)) {
    $updated = [regex]::Replace($current, $pattern, $replacement)
}
else {
    $prefix = $current.TrimEnd()
    if ($prefix) { $prefix += "`r`n`r`n" }
    $updated = $prefix + $block + "`r`n"
}
$utf8 = New-Object System.Text.UTF8Encoding $false
[System.IO.File]::WriteAllText($ProfilePath, $updated, $utf8)

Write-Output "Instalado en el perfil de PowerShell:"
Write-Output "  $ProfilePath"
Write-Output 'Abre una terminal nueva, o ejecuta: . $PROFILE'
Write-Output 'Prueba: maestro --help'
Write-Output 'No se modifico el PATH del sistema.'
Write-Output 'Para quitarlo: powershell -NoProfile -File .\scripts\uninstall-maestro.ps1'
exit 0
