# Previews documentales. El parser solo despacha; las aperturas se simulan con MAESTRO_UI_LOG.
$script:MaestroDocumentsDirectory = $PSScriptRoot

function New-MaestroPreviewDirectory {
    $localData = $env:LOCALAPPDATA
    if (-not $localData) { $localData = [Environment]::GetFolderPath('LocalApplicationData') }
    $cache = [IO.Path]::GetFullPath((Join-Path $localData 'Maestro\previews'))
    New-Item -ItemType Directory -Path $cache -Force | Out-Null
    for ($ancestor = $cache; $ancestor; $ancestor = Split-Path -Parent $ancestor) {
        if ((Get-Item -LiteralPath $ancestor -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) { throw '[!!] La carpeta de previews no puede pasar por un enlace o junction.' }
    }
    foreach ($old in @(Get-ChildItem -LiteralPath $cache -Directory)) {
        if ($old.Name -notmatch '^[0-9a-f]{32}$' -or $old.LastWriteTimeUtc -ge [datetime]::UtcNow.AddDays(-7)) { continue }
        # Never recurse through a junction, even if it was placed inside the cache.
        if ((Split-Path -Parent $old.FullName) -ne $cache -or ($old.Attributes -band [IO.FileAttributes]::ReparsePoint)) { continue }
        $links = @(Get-ChildItem -LiteralPath $old.FullName -Recurse -Force -ErrorAction SilentlyContinue | Where-Object { $_.Attributes -band [IO.FileAttributes]::ReparsePoint })
        if ($links.Count) { continue }
        Remove-Item -LiteralPath $old.FullName -Recurse -Force -ErrorAction SilentlyContinue
    }
    $path = Join-Path $cache ([guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $path | Out-Null
    return $path
}

function Open-MaestroDocument([string]$Path) {
    if ($env:MAESTRO_UI_LOG) {
        Add-MaestroUiLog "document`t$Path"
        return
    }
    try { Start-Process -FilePath $Path | Out-Null }
    catch { throw "[!!] No pude abrir el documento con la aplicacion predeterminada: $Path" }
}

function ConvertTo-MaestroMarkdownPreview(
    [string]$Path,
    [string]$MermaidDirectory = (Join-Path $script:MaestroDocumentsDirectory 'vendor\mermaid')
) {
    if (-not ('MaestroMarkdown' -as [type])) {
        $vendor = Join-Path $script:MaestroDocumentsDirectory 'vendor\markdig'
        $assemblies = @('System.Runtime.CompilerServices.Unsafe.dll', 'System.Numerics.Vectors.dll', 'System.Buffers.dll', 'System.Memory.dll', 'Markdig.dll')
        $references = @()
        foreach ($name in $assemblies) {
            $dll = Join-Path $vendor $name
            Add-Type -Path $dll
            $references += $dll
        }
        Add-Type -Path (Join-Path $script:MaestroDocumentsDirectory 'Maestro.Markdown.cs') -ReferencedAssemblies $references
    }
    $preview = New-MaestroPreviewDirectory
    $text = [IO.File]::ReadAllText($Path, [Text.Encoding]::UTF8)
    $hasDiagrams = $false
    $body = [MaestroMarkdown]::Render($text, (Split-Path -Parent $Path), $preview, [ref]$hasDiagrams)
    $title = [System.Net.WebUtility]::HtmlEncode([IO.Path]::GetFileName($Path))
    $scripts = ''
    $scriptPolicy = "'none'"
    $imagePolicy = if ($hasDiagrams) { 'data:' } else { "'self'" }
    $bundle = Join-Path $MermaidDirectory 'mermaid.min.js'
    $bootstrap = Join-Path $script:MaestroDocumentsDirectory 'Maestro.Mermaid.js'
    if ($hasDiagrams -and (Test-Path -LiteralPath $bundle -PathType Leaf) -and (Test-Path -LiteralPath $bootstrap -PathType Leaf)) {
        Copy-Item -LiteralPath $bundle -Destination $preview
        Copy-Item -LiteralPath $bootstrap -Destination $preview
        $nonce = [guid]::NewGuid().ToString('N')
        $scriptPolicy = "'nonce-$nonce'"
        $scripts = "<script defer nonce=`"$nonce`" src=`"mermaid.min.js`"></script><script defer nonce=`"$nonce`" src=`"Maestro.Mermaid.js`"></script>"
    }
    $html = @"
<!doctype html>
<html lang="es"><head><meta charset="utf-8">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src $scriptPolicy; img-src $imagePolicy; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'; object-src 'none'">
<meta name="referrer" content="no-referrer">
<meta name="viewport" content="width=device-width, initial-scale=1"><title>$title</title>
$scripts
<style>
body{font:17px/1.65 system-ui,Segoe UI,sans-serif;color:#20242b;background:#fff;margin:2rem auto;padding:0 1.2rem;max-width:900px;overflow-wrap:anywhere}
h1,h2,h3{line-height:1.25}a{color:#1754ae}a:focus-visible{outline:3px solid #1754ae}
pre{overflow:auto;padding:1rem;background:#f3f5f7;border-radius:6px}code{font-family:Consolas,monospace;background:#f3f5f7}pre code{white-space:pre}
table{display:block;overflow:auto;border-collapse:collapse}th,td{border:1px solid #bbc2cb;padding:.4rem .7rem}blockquote{border-left:4px solid #bbc2cb;margin-left:0;padding-left:1rem;color:#4b5563}img{max-width:100%;height:auto}
.mermaid-diagram{margin:1rem 0;overflow:auto}.mermaid-diagram svg{display:block;height:auto;min-width:min(100%,28rem)}
@media(prefers-color-scheme:dark){body{color:#e5e7eb;background:#181b20}a{color:#9fc5ff}pre,code{background:#252a32}blockquote{color:#bbc2cb}}
</style></head><body><main>$body</main></body></html>
"@
    $output = Join-Path $preview 'preview.html'
    [IO.File]::WriteAllText($output, $html, (New-Object Text.UTF8Encoding $false))
    return $output
}

function Find-MaestroTexEngine([string]$Engine) {
    $order = @('tectonic', 'xelatex', 'lualatex', 'pdflatex', 'latexmk')
    if ($Engine) {
        if ($Engine -notin $order) { throw "[!!] Motor invalido: $Engine. Usa $($order -join ', ')." }
        $order = @($Engine)
    }
    foreach ($name in $order) {
        $command = Get-Command $name -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($command) {
            $miktex = $false
            if (Test-Path -LiteralPath $command.Source -PathType Leaf) {
                $miktex = [Diagnostics.FileVersionInfo]::GetVersionInfo($command.Source).ProductName -eq 'MiKTeX'
            }
            return @{ Name = $name; Path = $command.Source; MiKTeX = $miktex }
        }
    }
    if ($Engine) { throw "[!!] El motor $Engine no esta instalado o no esta en PATH." }
    throw '[!!] No encontre un motor TeX en PATH. Instala Tectonic o una distribucion TeX (MiKTeX/TeX Live), o usa --engine con un motor instalado.'
}

function Get-MaestroTexArguments([string]$Engine, [string]$Path, [string]$OutputDirectory, [bool]$MiKTeX = $false) {
    if ($Engine -eq 'tectonic') {
        return @('-X', 'compile', '--untrusted', '--keep-logs', '--outdir', $OutputDirectory, $Path)
    }
    $common = @('-no-shell-escape', '-interaction=nonstopmode', '-halt-on-error', "-output-directory=$OutputDirectory")
    if ($Engine -eq 'latexmk') {
        # Only the fixed PDF engine is allowed; no project/user rc, bibliography, index or conversion commands.
        $wrapper = @('-norc', '-pdf', '-bibtex-', '-e', '$makeindex = ""; $dvipdf = ""; $dvips = ""; $ps2pdf = "";')
        if ($MiKTeX) { $wrapper += '-pdflatex=pdflatex -disable-installer %O %S' }
        return $wrapper + $common + @($Path)
    }
    if ($MiKTeX) { $common += '-disable-installer' }
    return $common + @($Path)
}

function Invoke-MaestroTexProcess($Engine, [string[]]$Arguments, [string]$Directory, [string]$SourceDirectory) {
    $psi = New-Object Diagnostics.ProcessStartInfo
    $psi.FileName = $Engine.Path
    $psi.Arguments = (@($Arguments | ForEach-Object { ConvertTo-WinArg $_ }) -join ' ')
    $psi.WorkingDirectory = $Directory
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.EnvironmentVariables['TEXINPUTS'] = $SourceDirectory.Replace('\', '/') + '//;' + $env:TEXINPUTS
    $psi.EnvironmentVariables['TECTONIC_UNTRUSTED_MODE'] = '1'
    $proc = New-Object Diagnostics.Process
    $proc.StartInfo = $psi
    try {
        [void]$proc.Start()
        $stdout = $proc.StandardOutput.ReadToEndAsync()
        $stderr = $proc.StandardError.ReadToEndAsync()
        if (-not $proc.WaitForExit(120000)) {
            # Windows taskkill also stops latexmk's engine child.
            & (Join-Path $env:SystemRoot 'System32\taskkill.exe') /PID $proc.Id /T /F > $null 2>&1
            [void]$proc.WaitForExit(5000)
            return @{ Code = 124; Out = 'Compilacion detenida tras 120 segundos.'; Err = '' }
        }
        return @{ Code = $proc.ExitCode; Out = $stdout.Result; Err = $stderr.Result }
    }
    finally { $proc.Dispose() }
}

function ConvertTo-MaestroTexPreview([string]$Path, [string]$EngineName) {
    $engine = Find-MaestroTexEngine $EngineName
    $preview = New-MaestroPreviewDirectory
    $log = Join-Path $preview 'compiler.log'
    $arguments = Get-MaestroTexArguments $engine.Name $Path $preview $engine.MiKTeX
    Write-Output "Compilando con $($engine.Name)..." | Out-Host
    # shortcut: direct engines run once; use tectonic/latexmk when automatic reruns are needed.
    try { $result = Invoke-MaestroTexProcess $engine $arguments $preview (Split-Path -Parent $Path) }
    catch { $result = @{ Code = 1; Out = ''; Err = $_.Exception.Message } }
    [IO.File]::WriteAllText($log, ($result.Out + "`n" + $result.Err), (New-Object Text.UTF8Encoding $false))
    $pdf = Join-Path $preview ([IO.Path]::GetFileNameWithoutExtension($Path) + '.pdf')
    if ($result.Code -ne 0 -or -not (Test-Path -LiteralPath $pdf -PathType Leaf)) {
        throw "[!!] No pude compilar $([IO.Path]::GetFileName($Path)) con $($engine.Name).`nConsulta el log: $log"
    }
    return $pdf
}

function Get-MaestroDocumentExtension([string]$Path) {
    $extension = [IO.Path]::GetExtension($Path).ToLowerInvariant()
    if ($extension -eq '.markdown') { return '.md' }
    return $extension
}

function Get-MaestroDocumentTarget([string]$Path, [string]$Engine, [bool]$OpenDefault) {
    $extension = Get-MaestroDocumentExtension $Path
    if ($Engine -and $extension -ne '.tex') { throw '[!!] --engine solo se aplica a archivos .tex.' }
    switch ($extension) {
        '.md' { return ConvertTo-MaestroMarkdownPreview $Path }
        '.tex' { return ConvertTo-MaestroTexPreview $Path $Engine }
        '.pdf' { return $Path }
        default {
            if (-not $OpenDefault) { throw "[!!] Maestro no tiene un visor para `"$extension`".`nPara abrirlo con su aplicacion predeterminada: maestro view `"$Path`" --open-default" }
            # A document fallback must never become an executable launcher.
            if ($extension -notin @('.docx', '.doc', '.odt', '.rtf', '.txt', '.csv', '.xlsx', '.xls', '.pptx', '.ppt')) {
                throw "[!!] No permito abrir `"$extension`" desde view. Abre ese archivo manualmente."
            }
            return $Path
        }
    }
}

function Show-MaestroDocument([string]$Path, [string]$Engine, [bool]$OpenDefault) {
    $target = Get-MaestroDocumentTarget $Path $Engine $OpenDefault
    Open-MaestroDocument $target
    Write-Output "Abriendo $([IO.Path]::GetFileName($Path))"
}
