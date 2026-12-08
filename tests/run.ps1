# Unica lista de suites para validacion local, PRs y el gate de release.
$ErrorActionPreference = 'Stop'
foreach ($suite in @('core', 'limits', 'attachments', 'capabilities', 'subagents', 'tui', 'gui', 'runtime', 'implement', 'cli', 'update', 'documents', 'smoke')) {
    Write-Output "SUITE $suite"
    & powershell.exe -STA -NoProfile -File (Join-Path $PSScriptRoot ($suite + '.ps1'))
    if ($LASTEXITCODE -ne 0) { throw "Fallo $suite con codigo $LASTEXITCODE." }
}
Write-Output 'ALL SUITES OK'
