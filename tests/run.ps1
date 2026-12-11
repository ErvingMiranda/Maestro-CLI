# Unica lista de suites para validacion local, PRs y el gate de release.
$ErrorActionPreference = 'Stop'
# LOCALAPPDATA aislado: ninguna suite lee ni escribe preferencias, tema, runs o previews del usuario real.
$isolated = Join-Path $env:TEMP ('maestro-suites-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $isolated | Out-Null
$previousLocal = $env:LOCALAPPDATA
$env:LOCALAPPDATA = $isolated
try {
    foreach ($suite in @('core', 'academia', 'academia-moodle', 'academia-moodle-tasks', 'academia-delegation', 'academia-gui', 'limits', 'attachments', 'capabilities', 'subagents', 'tui', 'gui', 'gui-layout', 'runtime', 'implement', 'cli', 'update', 'documents', 'view', 'smoke')) {
        Write-Output "SUITE $suite"
        & powershell.exe -STA -NoProfile -File (Join-Path $PSScriptRoot ($suite + '.ps1'))
        if ($LASTEXITCODE -ne 0) { throw "Fallo $suite con codigo $LASTEXITCODE." }
    }
}
finally {
    $env:LOCALAPPDATA = $previousLocal
    Remove-Item -LiteralPath $isolated -Recurse -Force -ErrorAction SilentlyContinue
}
Write-Output 'ALL SUITES OK'
