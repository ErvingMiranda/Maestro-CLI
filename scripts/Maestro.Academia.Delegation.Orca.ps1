# Adaptador local. Orca agent launch no documenta aislamiento por sesion ni fijar una cuenta.
# sealed-text-only exige que el adaptador pueda abrir un chat nuevo ligado a la cuenta, sin herramientas
# de Moodle, ejecucion, red, archivos del usuario ni subagentes, antes de entregar el encargo.
# Launch abre el chat vacio. Send mantiene esa vinculacion al entregar el texto y devuelve el recibo.
# Observe vincula el resultado al turno exclusivo que corresponde al recibo de Send.
function Get-MaestroPreparationOrca($Workspace) {
    $executable = Resolve-MaestroOrcaCli
    if (-not $executable) { return @{ Reason = 'orca-unavailable' } }
    if (-not $Workspace -or $Workspace.Selector -cnotmatch '\Aidentity:wt2:local:[a-f0-9-]{36}\z' -or
        -not [IO.Path]::IsPathRooted($Workspace.Path) -or -not (Test-Path -LiteralPath $Workspace.Path -PathType Container)) {
        return @{ Reason = 'workspace-unverified' }
    }
    $path = [IO.Path]::GetFullPath($Workspace.Path)
    $lookup = Invoke-MaestroOrcaCli $executable $path @('worktree', 'show', '--worktree', $Workspace.Selector)
    $tree = $lookup.result.worktree
    if (-not $lookup.ok -or $tree.hostId -cne 'local' -or $tree.address.environment -cne 'local' -or
        $tree.address.worktree -cne $Workspace.Selector -or $tree.isArchived -isnot [bool] -or $tree.isArchived -or
        $tree.isBare -isnot [bool] -or $tree.isBare -or
        -not $tree.path -or [IO.Path]::GetFullPath($tree.path) -ne $path) {
        return @{ Reason = 'workspace-unverified' }
    }
    $installed = Invoke-MaestroOrcaCli $executable $path @('agent', 'installed', '--worktree', $Workspace.Selector)
    if (-not $installed.ok -or $installed.result.agents -isnot [array]) { return @{ Reason = 'availability-unverified' } }
    $ids = @($installed.result.agents | ForEach-Object { $_.id })
    $options = @(
        @{ Id = 'codex-a'; Provider = 'codex'; Installed = 'codex' -cin $ids },
        @{ Id = 'codex-b'; Provider = 'codex'; Installed = 'codex' -cin $ids },
        @{ Id = 'claude'; Provider = 'claude'; Installed = 'claude' -cin $ids }
    )
    # shortcut: el CLI solo confirma el proveedor instalado; habilitar despacho al verificar aislamiento y cuenta vinculados al lanzamiento.
    return @{ Reason = 'isolation-unverified'; Workspace = $Workspace.Selector; Options = $options }
}
