# Estado fuera de la instalacion; los runs historicos se consultan sin migrarlos.
function Get-MaestroRuntimePath($Yaml) {
    $configured = Get-MaestroYamlString $Yaml 'runtime.path'
    $path = if ($env:MAESTRO_RUNTIME_PATH) { $env:MAESTRO_RUNTIME_PATH }
        elseif ($configured.Found) { $configured.Value }
        elseif ($env:LOCALAPPDATA) { Join-Path $env:LOCALAPPDATA 'Maestro\state' }
        else { throw 'No hay LOCALAPPDATA. Configura MAESTRO_RUNTIME_PATH con una ruta absoluta externa.' }
    if (-not [IO.Path]::IsPathRooted($path)) { throw 'El runtime necesita una ruta absoluta.' }
    return [IO.Path]::GetFullPath($path)
}

function Assert-MaestroRuntimeOutside([string]$Runtime, [string]$Target) {
    if (Test-PathInside $Target $Runtime) { throw "El runtime de Maestro cae dentro del repo objetivo ($Target). Configura un runtime externo." }
    # Una junction puede esconder que el destino real cae dentro del repo.
    $cursor = $Runtime
    while ($cursor) {
        if (Test-Path -LiteralPath $cursor) {
            $item = Get-Item -LiteralPath $cursor -Force
            if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'El runtime no admite junctions ni enlaces simbolicos.' }
        }
        $parent = Split-Path -Parent $cursor
        if ($parent -eq $cursor) { break }
        $cursor = $parent
    }
}

function Get-MaestroRuntimeRoots {
    $paths = @($script:MaestroSettings.RuntimePath, (Join-Path $Root 'runtime'))
    return @($paths | Where-Object { $_ } | Select-Object -Unique)
}
