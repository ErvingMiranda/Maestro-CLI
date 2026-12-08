# Entrypoint y despacho reales con el PowerShell que ejecuta esta suite (5.1 en run.ps1, 7 en CI).
$ErrorActionPreference = 'Stop'
$shell = (Get-Process -Id $PID).Path
$entry = Join-Path (Split-Path -Parent $PSScriptRoot) 'scripts\maestro.ps1'
$runtime = Join-Path ([IO.Path]::GetTempPath()) ('maestro-test-' + [guid]::NewGuid().ToString('N'))
$env:MAESTRO_RUNTIME_PATH = $runtime
$failed = 0
try {
    foreach ($case in @(
            @{ Args = @('--version'); Code = 0 },
            @{ Args = @('config', 'show'); Code = 0 },
            @{ Args = @('run', '--dry-run', '--allow-dirty', '--task', '- smoke sin agente'); Code = 0 },
            @{ Args = @('comando-inexistente'); Code = 2 })) {
        $out = & $shell -NoProfile -File $entry @($case.Args) 2>&1 | Out-String
        if ($LASTEXITCODE -eq $case.Code) { Write-Output "OK  $($PSVersionTable.PSVersion) maestro $($case.Args -join ' ') -> $LASTEXITCODE" }
        else { $failed++; Write-Output "FAIL maestro $($case.Args -join ' ') devolvio $LASTEXITCODE (esperado $($case.Code))`n$out" }
    }
}
finally { if (Test-Path -LiteralPath $runtime) { Remove-Item -LiteralPath $runtime -Recurse -Force } }
if ($failed) { Write-Output "FAILED $failed"; exit 1 }
Write-Output 'ALL OK'; exit 0
