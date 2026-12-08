# Adapter for the official Windows CLI. This flow only opens, registers and selects.
function Resolve-MaestroOrcaCli {
    if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT) { return $null }
    if ($env:ORCA_CLI_COMMAND) {
        $name = $env:ORCA_CLI_COMMAND
        if ([IO.Path]::GetExtension($name) -eq '') { $name += '.exe' }
        if ([IO.Path]::GetExtension($name) -ne '.exe') { return $null }
        if ([IO.Path]::IsPathRooted($name)) {
            if (Test-Path -LiteralPath $name -PathType Leaf) { return $name }
            return $null
        }
        if ($name -match '[\\/]') { return $null }
        return (Get-Command $name -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1).Source
    }
    $command = Get-Command orca.exe -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($command) { return $command.Source }
    if ($env:LOCALAPPDATA) {
        $bundled = Join-Path $env:LOCALAPPDATA 'Programs\orca\resources\bin\orca.exe'
        if (Test-Path -LiteralPath $bundled -PathType Leaf) { return $bundled }
    }
}

function Stop-MaestroOrca([string]$Message) {
    Fail "$Message Usa maestro orchestrate --native para abrir la TUI de Maestro." 1
}

function Invoke-MaestroOrcaCli([string]$Executable, [string]$Checkout, [string[]]$Arguments, [int]$TimeoutSec = 12) {
    $info = New-Object Diagnostics.ProcessStartInfo
    $info.FileName = $Executable
    $info.WorkingDirectory = $Checkout
    $info.Arguments = (@($Arguments) + @('--environment', 'local', '--json') | ForEach-Object { ConvertTo-WinArg $_ }) -join ' '
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.RedirectStandardInput = $true
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $info.StandardOutputEncoding = $script:Utf8
    $info.StandardErrorEncoding = $script:Utf8
    # The CLI and the app it opens only inherit Windows paths, not provider credentials or pairing codes.
    $info.EnvironmentVariables.Clear()
    foreach ($name in @('OS', 'SystemRoot', 'SystemDrive', 'windir', 'ComSpec', 'PATH', 'PATHEXT', 'TEMP', 'TMP', 'USERPROFILE', 'APPDATA', 'LOCALAPPDATA', 'ProgramData', 'ProgramFiles', 'ProgramFiles(x86)', 'HOMEDRIVE', 'HOMEPATH')) {
        $value = [Environment]::GetEnvironmentVariable($name)
        if ($value) { $info.EnvironmentVariables[$name] = $value }
    }

    $process = New-Object Diagnostics.Process
    $process.StartInfo = $info
    try {
        if (-not $process.Start()) { return $null }
        $process.StandardInput.Close()
        $stdout = $process.StandardOutput.ReadToEndAsync()
        $stderr = $process.StandardError.ReadToEndAsync()
        if (-not $process.WaitForExit($TimeoutSec * 1000)) {
            # Stop only the CLI client. Orca may already be running independently.
            try { $process.Kill() } catch { }
            return $null
        }
        if (-not [Threading.Tasks.Task]::WaitAll([Threading.Tasks.Task[]]@($stdout, $stderr), 2000)) { return $null }
        $reply = ConvertFrom-Json -InputObject $stdout.Result -ErrorAction Stop
        if ($reply.ok -isnot [bool] -or ($process.ExitCode -eq 0) -ne $reply.ok) { return $null }
        return $reply
    }
    catch { return $null }
    finally { $process.Dispose() }
}

function Invoke-MaestroOrcaOrchestrate([string]$Repo) {
    try { $executable = Resolve-MaestroOrcaCli }
    catch { $executable = $null }
    if (-not $executable) { Stop-MaestroOrca 'No encontre el CLI de Orca para Windows.' }

    $path = if ($Repo) { $Repo } else { '.' }
    $item = Get-Item -LiteralPath $path -ErrorAction SilentlyContinue
    if ($null -eq $item -or $item.PSProvider.Name -ne 'FileSystem' -or -not $item.PSIsContainer) {
        Fail 'Indica una carpeta Git existente con --repo.'
    }
    if (-not (Get-Command git -CommandType Application -ErrorAction SilentlyContinue)) { Stop-MaestroOrca 'Git no esta disponible para identificar el checkout.' }
    $root = Invoke-Git $item.FullName @('rev-parse', '--show-toplevel')
    if ($root.Code -ne 0 -or $root.Lines.Count -ne 1) { Fail 'Entra en un checkout Git o indica su carpeta con --repo.' }
    $checkout = [IO.Path]::GetFullPath($root.Lines[0])

    $opened = Invoke-MaestroOrcaCli $executable $checkout @('open') 35
    if (-not $opened.ok) { Stop-MaestroOrca 'Orca no pudo abrirse o su interfaz local no respondio.' }

    $lookup = @('worktree', 'show', '--worktree', "path:$checkout")
    $workspace = Invoke-MaestroOrcaCli $executable $checkout $lookup
    if (-not $workspace.ok -and $workspace.error.code -eq 'selector_not_found') {
        # Git lists the primary checkout first. Register that root instead of duplicating a linked worktree.
        $worktrees = Invoke-Git $checkout @('worktree', 'list', '--porcelain')
        if ($worktrees.Code -ne 0 -or $worktrees.Lines[0] -notmatch '^worktree (.+)$') {
            Stop-MaestroOrca 'No pude identificar la raiz que Orca debe registrar.'
        }
        $primary = [IO.Path]::GetFullPath($Matches[1])
        $repoLookup = @('repo', 'show', '--repo', "path:$primary")
        $registered = Invoke-MaestroOrcaCli $executable $checkout $repoLookup
        if (-not $registered.ok -and $registered.error.code -eq 'repo_not_found') {
            $registered = Invoke-MaestroOrcaCli $executable $checkout @('repo', 'add', '--path', $primary)
            if (-not $registered.ok) { $registered = Invoke-MaestroOrcaCli $executable $checkout $repoLookup }
        }
        if (-not $registered.ok) { Stop-MaestroOrca 'Orca no pudo confirmar el registro del repositorio local.' }
        $workspace = Invoke-MaestroOrcaCli $executable $checkout $lookup
    }
    $tree = $workspace.result.worktree
    if (-not $workspace.ok -or $tree.hostId -ne 'local' -or $tree.address.environment -ne 'local' -or $tree.address.worktree -notmatch '^(identity|id):') {
        Stop-MaestroOrca 'Orca no pudo identificar el checkout local. Si es externo, revisa su visibilidad en Orca.'
    }
    $activated = Invoke-MaestroOrcaCli $executable $checkout @('worktree', 'activate', '--worktree', $tree.address.worktree)
    if (-not $activated.ok) { Stop-MaestroOrca 'Orca no pudo seleccionar el checkout.' }
    Write-Output 'Orca abrio el checkout local. Ya puedes iniciar tareas desde Orca.'
}
