# Lista git, node, npm, claude y codex. No instala ni autentica.
$prevEap = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
$MaestroMissing = New-Object System.Collections.Generic.List[string]

function Show-Cli {
    param([string]$Name)
    $cmd = Get-Command $Name -ErrorAction SilentlyContinue
    if (-not $cmd) {
        Write-Output "NO  $Name"
        $MaestroMissing.Add($Name)
        return
    }
    Write-Output "OK  $Name"
    Write-Output "    path: $($cmd.Source)"
    $text = & cmd.exe /d /c "$Name --version 2>&1"
    ($text | Out-String).Trim() | Write-Output
}

Write-Output 'Maestro environment'
Show-Cli 'git'
Show-Cli 'node'
Show-Cli 'npm'
Show-Cli 'claude'
Show-Cli 'codex'

$ErrorActionPreference = $prevEap

if ($MyInvocation.InvocationName -ne '.') {
    if ($MaestroMissing.Count -gt 0) { exit 1 }
    exit 0
}
