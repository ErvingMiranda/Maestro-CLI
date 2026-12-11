# Edicion del perfil de PowerShell para install/uninstall. Conserva la codificacion y el contenido del usuario.
# Windows PowerShell 5.1 lee un .ps1 sin BOM como ANSI: por eso el bloque de maestro es ASCII puro.

$script:MaestroBlockPattern = '(?s)# >>> maestro >>>.*?# <<< maestro <<<'

# BOM si lo hay; si no, UTF-8 cuando los bytes son UTF-8 valido y ANSI en otro caso. Perfil nuevo: UTF-8 con BOM.
function Read-MaestroProfile([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path) -or (Get-Item -LiteralPath $Path).Length -eq 0) {
        return @{ Text = ''; Encoding = (New-Object Text.UTF8Encoding $true) }
    }
    $bytes = [IO.File]::ReadAllBytes($Path)
    $fallback = New-Object Text.UTF8Encoding $false, $true
    try { $null = $fallback.GetString($bytes) } catch { $fallback = [Text.Encoding]::Default }
    $reader = New-Object IO.StreamReader ((New-Object IO.MemoryStream (, $bytes)), $fallback, $true)
    try { return @{ Text = $reader.ReadToEnd(); Encoding = $reader.CurrentEncoding } } finally { $reader.Dispose() }
}

# Escribe al lado y reemplaza: un fallo a mitad no deja el perfil truncado.
function Write-MaestroProfile([string]$Path, [string]$Text, [Text.Encoding]$Encoding) {
    $temp = $Path + '.maestro-' + [guid]::NewGuid().ToString('N')
    [IO.File]::WriteAllText($temp, $Text, $Encoding)
    if (Test-Path -LiteralPath $Path) { [IO.File]::Replace($temp, $Path, [NullString]::Value) } else { [IO.File]::Move($temp, $Path) }
}

# 'C:\Año\maestro.ps1' -> ('C:\A' + [char]0x00F1 + 'o\maestro.ps1'): valido en cualquier codificacion del perfil.
function ConvertTo-MaestroAsciiLiteral([string]$Value) {
    $escaped = [regex]::Replace($Value.Replace("'", "''"), '[^\x20-\x7E]', { param($m) "' + [char]0x{0:X4} + '" -f [int][char]$m.Value })
    return "('" + $escaped + "')"
}

function New-MaestroProfileBlock([string]$Target) {
    return @('# >>> maestro >>>', 'function maestro {', ('    & ' + (ConvertTo-MaestroAsciiLiteral $Target) + ' @args'), '}', '# <<< maestro <<<') -join "`r`n"
}
