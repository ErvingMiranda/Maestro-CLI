# Unica fuente de version; preservada para instalacion, updates y releases.
$script:MaestroVersion = '0.9.0'
$maestroArguments = @($args)
try {
    . (Join-Path $PSScriptRoot 'Maestro.Core.ps1')
    if ([Console]::IsOutputRedirected) { [Console]::OutputEncoding = $script:Utf8 }
    # Cada rama termina con exit N; si una cae sin exit, $LASTEXITCODE nulo o heredado de git nunca vale como exito.
    $global:LASTEXITCODE = $null
    . (Join-Path $PSScriptRoot 'Maestro.Commands.ps1') @maestroArguments
    if ($null -eq $LASTEXITCODE) { Write-Output 'Maestro termino sin un codigo de salida explicito.'; exit 1 }
    exit $LASTEXITCODE
}
catch {
    $maestroFailure = $_
    if (Get-Command Save-MaestroCommandFailure -ErrorAction SilentlyContinue) {
        try { Save-MaestroCommandFailure $maestroFailure.Exception.Message } catch { }
    }
    Write-Output $maestroFailure.Exception.Message
    $code = 1
    if ($maestroFailure.Exception.Data.Contains('MaestroExitCode')) { $code = [int]$maestroFailure.Exception.Data['MaestroExitCode'] }
    exit $code
}
