# Windows PowerShell 5.1. No navegador, Explorer, visor PDF ni motor TeX reales.
$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
$Entry = Join-Path $Root 'scripts\maestro.ps1'
$script:failed = 0
$temp = Join-Path $env:TEMP ('maestro-documents-' + [guid]::NewGuid().ToString('N'))
$previousLocal = $env:LOCALAPPDATA
$previousLog = $env:MAESTRO_UI_LOG
$previousPath = $env:PATH
$previousFail = $env:MAESTRO_TEST_TEX_FAIL
$realLocal = if ($previousLocal) { [IO.Path]::GetFullPath($previousLocal) } else { [Environment]::GetFolderPath('LocalApplicationData') }
$hiddenAncestor = Join-Path $realLocal ('maestro-documents-' + [guid]::NewGuid().ToString('N'))
$utf8 = New-Object Text.UTF8Encoding $false

function Check([string]$Name, [bool]$Ok, [string]$Detail = '') {
    if ($Ok) { Write-Output "OK  $Name" }
    else { $script:failed++; Write-Output "FAIL $Name`n$Detail" }
}
function Fail { param([string]$Message, [int]$Code = 2); throw $Message }
function Add-MaestroUiLog([string]$Line) { [IO.File]::AppendAllText($env:MAESTRO_UI_LOG, $Line + "`n", $utf8) }
function Invoke-Cli([string[]]$Arguments, [string]$InputText = '') {
    $psi = New-Object Diagnostics.ProcessStartInfo
    $psi.FileName = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    # Fixture arguments do not contain double quotes or trailing backslashes.
    $psi.Arguments = '-NoProfile -ExecutionPolicy Bypass -File "' + $Entry + '" ' + ((@($Arguments) | ForEach-Object { '"' + $_ + '"' }) -join ' ')
    $psi.WorkingDirectory = $temp
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.RedirectStandardInput = $true
    $proc = New-Object Diagnostics.Process
    $proc.StartInfo = $psi
    [IO.File]::WriteAllText($env:MAESTRO_UI_LOG, '', $utf8)
    try {
        [void]$proc.Start()
        $out = $proc.StandardOutput.ReadToEndAsync()
        $err = $proc.StandardError.ReadToEndAsync()
        $proc.StandardInput.Write($InputText)
        $proc.StandardInput.Close()
        if (-not $proc.WaitForExit(30000)) { $proc.Kill(); throw 'CLI test timed out' }
        return @{ Code = $proc.ExitCode; Out = $out.Result + $err.Result; Ui = [IO.File]::ReadAllText($env:MAESTRO_UI_LOG, $utf8) }
    }
    finally { $proc.Dispose() }
}
function Document-Path($Result) {
    if ($Result.Ui -match '(?m)^document\t(.+)$') { return $Matches[1].Trim() }
    return ''
}
function Same-DocumentFile([string]$Actual, [string]$Expected) {
    if (-not (Test-Path -LiteralPath $Actual -PathType Leaf) -or -not (Test-Path -LiteralPath $Expected -PathType Leaf)) { return $false }
    $sameName = [IO.Path]::GetFileName($Actual) -eq [IO.Path]::GetFileName($Expected)
    $sameRun = [IO.Path]::GetFileName([IO.Path]::GetDirectoryName($Actual)) -eq [IO.Path]::GetFileName([IO.Path]::GetDirectoryName($Expected))
    return ($sameName -and $sameRun -and (Get-FileHash -LiteralPath $Actual).Hash -eq (Get-FileHash -LiteralPath $Expected).Hash)
}
function Throws([scriptblock]$Body, [string]$Pattern) {
    try { & $Body | Out-Null; return $false }
    catch { return $_.Exception.Message -match $Pattern }
}

try {
    New-Item -ItemType Directory -Path $temp | Out-Null
    $env:LOCALAPPDATA = Join-Path $temp 'local app data'
    $env:MAESTRO_UI_LOG = Join-Path $temp 'ui.log'
    . (Join-Path $Root 'scripts\Maestro.Cli.ps1')
    . (Join-Path $Root 'scripts\Maestro.Documents.ps1')
    . (Join-Path $Root 'scripts\Maestro.Menu.ps1')
    . (Join-Path $Root 'scripts\Maestro.Tui.ps1')

    # Exercise actual LocalAppData ancestors and a hidden directory without changing the user's AppData attributes.
    New-Item -ItemType Directory -Path $hiddenAncestor | Out-Null
    [IO.File]::SetAttributes($hiddenAncestor, ([IO.File]::GetAttributes($hiddenAncestor) -bor [IO.FileAttributes]::Hidden))
    try {
        $env:LOCALAPPDATA = Join-Path $hiddenAncestor 'Local'
        $result = Invoke-Cli @('view', (Join-Path $Root 'README.md'))
        $hiddenPreview = Document-Path $result
        Check 'README bajo LOCALAPPDATA real con ancestro oculto' ($result.Code -eq 0 -and (Test-Path -LiteralPath $hiddenPreview -PathType Leaf) -and $hiddenPreview.StartsWith($env:LOCALAPPDATA) -and ([IO.File]::GetAttributes($hiddenAncestor) -band [IO.FileAttributes]::Hidden)) $result.Out
    }
    finally { $env:LOCALAPPDATA = Join-Path $temp 'local app data' }

    $marks = -join @([char]0x00E1, [char]0x00F1, [char]0x00BF)
    $md = Join-Path $temp 'notas con espacios.md'
    $markdown = @'
# TITLE

- primero
- segundo

| Nombre | Valor |
| --- | --- |
| A | 1 |

```powershell
Write-Output "<script>code</script>"
```

`inline` y [enlace](https://example.com/) y <https://example.org/> y <reader@example.com>

> Cita

![local](image.png)
![remota](https://example.com/tracker.png)
![svg](bad.svg)
![fuera](../outside.png)

<script>alert('bad')</script>
<img src="x" onerror="alert('bad')">
<iframe src="https://example.com/"></iframe>
[js](javascript:alert%281%29)
[data](data:text/html,bad)
[archivo](file:///C:/Windows/notepad.exe)
[entidad](javascript&#58;alert%281%29)
[referencia][evil]

[evil]: javascript:alert%281%29

$A^{-1}A = I$

$$
Ax=b
$$
'@
    [IO.File]::WriteAllText($md, $markdown.Replace('TITLE', $marks), $utf8)
    [IO.File]::WriteAllBytes((Join-Path $temp 'image.png'), [Convert]::FromBase64String('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Wl6bAAAAABJRU5ErkJggg=='))
    [IO.File]::WriteAllText((Join-Path $temp 'bad.svg'), '<svg onload="alert(1)"></svg>')
    $result = Invoke-Cli @('view', $md)
    $preview = Document-Path $result
    Check 'Markdown UTF-8 y ruta con espacios' ($result.Code -eq 0 -and (Test-Path -LiteralPath $preview)) $result.Out
    $html = [IO.File]::ReadAllText($preview, $utf8)
    Check 'pagina HTML completa con UTF-8 y titulo' ($html -match '^<!doctype html>' -and $html -match '<html lang="es"><head><meta charset="utf-8">' -and $html -match '<title>notas con espacios.md</title>' -and $html -match '</head><body><main>' -and $html -match '</main></body></html>\s*$')
    Check 'titulos listas tablas codigo citas enlaces' ($html.Contains($marks) -and $html -match '<h1>' -and $html -match '<ul>' -and $html -match '<table>' -and $html -match '<pre><code' -and $html -match '<code>inline</code>' -and $html -match '<blockquote>' -and $html -match 'href="https://example.com/' -and $html -match 'href="mailto:reader@example.com"')
    Check 'HTML malicioso neutralizado' ($html -notmatch '<script|<iframe|onerror="|href="(?:javascript|data|file):' -and $html -match '&lt;script&gt;' -and $html -match "script-src 'none'" -and $html -match "default-src 'none'")
    Check 'imagenes locales copiadas sin red ni SVG' ($html -match 'src="[0-9a-f]{32}\.png"' -and $html -notmatch 'src="https:|src=".*\.svg"' -and @(Get-ChildItem -LiteralPath (Split-Path -Parent $preview) -Filter '*.png').Count -eq 1)
    Check 'matematicas reconocidas como LaTeX escapado' ($html -match 'A\^\{-1\}A = I' -and $html -match 'Ax=b' -and $html -notmatch '<script')
    $previewMarker = [IO.Path]::GetFileName($temp) + '/local app data/Maestro/previews/'
    $previewUnderCache = $preview.Replace('\', '/').IndexOf($previewMarker, [StringComparison]::OrdinalIgnoreCase) -ge 0
    Check 'temporales fuera del repositorio y runtime' ($previewUnderCache -and -not $preview.StartsWith($Root) -and $preview -notmatch '\\runtime\\')
    $script:openedPath = ''
    function Start-Process { param([string]$FilePath); $script:openedPath = $FilePath }
    try {
        $env:MAESTRO_UI_LOG = $null
        Open-MaestroDocument $preview
        Check 'solicita apertura HTML por la aplicacion del sistema' ($script:openedPath -eq $preview -and (Test-Path -LiteralPath $script:openedPath -PathType Leaf))
    }
    finally {
        Remove-Item Function:Start-Process
        $env:MAESTRO_UI_LOG = Join-Path $temp 'ui.log'
    }
    $result2 = Invoke-Cli @('view', $md)
    Check 'previews sin colisiones' ((Document-Path $result2) -ne $preview)

    $pdf = Join-Path $temp 'informe con espacios.pdf'
    [IO.File]::WriteAllText($pdf, 'fixture PDF')
    $result = Invoke-Cli @('view', $pdf)
    Check 'PDF visor simulado' ($result.Code -eq 0 -and (Same-DocumentFile (Document-Path $result) $pdf)) $result.Out
    $result = Invoke-Cli @('view', $pdf, '--review')
    Check 'archivo nunca se interpreta como run con review' ($result.Code -ne 0 -and $result.Out -match 'solo acepta un run') $result.Out
    $result = Invoke-Cli @('view', 'missing.md')
    Check 'error target inexistente' ($result.Code -ne 0 -and $result.Out -match 'archivo' -and $result.Out -match 'run') $result.Out
    foreach ($argsCase in @(@('view', $pdf, '--engine', 'xelatex'), @('view', $pdf, '--engine', 'bad'), @('run', '--engine', 'xelatex'), @('view', $pdf, '--engine'))) {
        $result = Invoke-Cli $argsCase
        Check ('opciones invalidas: ' + ($argsCase -join ' ')) ($result.Code -ne 0 -and -not $result.Ui) $result.Out
    }
    $docx = Join-Path $temp 'informe.docx'
    [IO.File]::WriteAllText($docx, 'fixture')
    $result = Invoke-Cli @('view', $docx)
    Check 'no soportado no abre app' ($result.Code -ne 0 -and $result.Out -match 'no tiene un visor' -and $result.Out -match '--open-default' -and -not $result.Ui)
    $result = Invoke-Cli @('view', $docx, '--open-default')
    Check 'fallback explicito de documento' ($result.Code -eq 0 -and (Same-DocumentFile (Document-Path $result) $docx))
    $exe = Join-Path $temp 'danger.exe'
    [IO.File]::WriteAllText($exe, 'fixture')
    $result = Invoke-Cli @('view', $exe, '--open-default')
    Check 'fallback no ejecuta programas' ($result.Code -ne 0 -and -not $result.Ui)

    $tex = Join-Path $temp 'apuntes con espacios.tex'
    [IO.File]::WriteAllText($tex, '\documentclass{article}\begin{document}\input{parte}\end{document}')
    [IO.File]::WriteAllText((Join-Path $temp 'parte.tex'), 'contenido')
    $bin = Join-Path $temp 'bin'
    New-Item -ItemType Directory -Path $bin | Out-Null
    Add-Type -Path (Join-Path $PSScriptRoot 'fixtures\FakeTex.cs') -OutputAssembly (Join-Path $bin 'xelatex.exe') -OutputType ConsoleApplication
    $env:PATH = $bin + ';' + $previousPath
    $result = Invoke-Cli @('view', $tex, '--engine', 'xelatex')
    $generatedPdf = Document-Path $result
    Check 'TeX con ejecutable simulado' ($result.Code -eq 0 -and (Test-Path -LiteralPath $generatedPdf)) $result.Out
    $log = [IO.File]::ReadAllText((Join-Path (Split-Path -Parent $generatedPdf) 'compiler.log'))
    $texInputTail = [IO.Path]::GetFileName($temp) + '//;'
    $texInputsSafe = $log -match ('(?m)^TEXINPUTS=.*' + [regex]::Escape($texInputTail) + '\r?$')
    Check 'TeX cwd cache includes y sin shell escape' ($log.Contains('cwd=' + (Split-Path -Parent $generatedPdf)) -and $texInputsSafe -and $log -match 'arg=-no-shell-escape' -and $log -match 'arg=-halt-on-error' -and $log -match 'untrusted=1') $log
    Check 'TeX no ensucia origen' (@(Get-ChildItem -LiteralPath $temp -File | Where-Object { $_.Extension -in @('.aux', '.log', '.out') -and $_.Name -ne 'ui.log' }).Count -eq 0)
    $env:MAESTRO_TEST_TEX_FAIL = '1'
    $result = Invoke-Cli @('view', $tex, '--engine', 'xelatex')
    Check 'error compilacion muestra log sin abrir PDF' ($result.Code -ne 0 -and $result.Out -match 'Consulta el log:' -and -not $result.Ui) $result.Out
    Remove-Item Env:MAESTRO_TEST_TEX_FAIL

    # Mock discovery only; integration above exercised the real process launcher.
    function Get-Command { param($Name, $CommandType, $ErrorAction); return $null }
    Check 'ningun motor disponible' (Throws { Find-MaestroTexEngine '' } 'No encontre un motor')
    Check 'motor solicitado ausente' (Throws { Find-MaestroTexEngine 'tectonic' } 'no esta instalado')
    Check 'motor invalido' (Throws { Find-MaestroTexEngine 'invalid' } 'Motor invalido')
    function Get-Command { param($Name, $CommandType, $ErrorAction); return @{ Source = $Name + '.exe' } }
    Check 'prioridad automatica tectonic' ((Find-MaestroTexEngine '').Name -eq 'tectonic')
    foreach ($name in @('latexmk', 'tectonic', 'xelatex', 'lualatex', 'pdflatex')) {
        Check ("engine valido $name") ((Find-MaestroTexEngine $name).Name -eq $name)
        $argv = @(Get-MaestroTexArguments $name $tex 'C:\cache with spaces')
        $safe = if ($name -eq 'tectonic') { $argv -contains '--untrusted' } else { $argv -contains '-no-shell-escape' -and $argv -contains '-interaction=nonstopmode' }
        Check ("argumentos seguros $name") ($safe -and $argv[-1] -eq $tex)
    }
    $latexmk = @(Get-MaestroTexArguments 'latexmk' $tex $temp)
    Check 'latexmk ignora rc y herramientas auxiliares' ($latexmk -contains '-norc' -and $latexmk -contains '-bibtex-' -and ($latexmk -join ' ') -match '\$makeindex = ""')
    Check 'MiKTeX desactiva instalador de paquetes' (@(Get-MaestroTexArguments 'xelatex' $tex $temp $true) -contains '-disable-installer')
    Check 'MiKTeX latexmk desactiva instalador del motor' ((@(Get-MaestroTexArguments 'latexmk' $tex $temp $true) -join ' ') -match '-pdflatex=pdflatex -disable-installer')
    Remove-Item Function:Get-Command

    $cache = Split-Path -Parent (New-MaestroPreviewDirectory)
    $old = Join-Path $cache ([guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $old | Out-Null
    [IO.File]::WriteAllText((Join-Path $old 'preview.html'), 'old')
    (Get-Item -LiteralPath $old).LastWriteTimeUtc = [datetime]::UtcNow.AddDays(-8)
    $unknown = Join-Path $cache 'other-data'
    New-Item -ItemType Directory -Path $unknown | Out-Null
    (Get-Item -LiteralPath $unknown).LastWriteTimeUtc = [datetime]::UtcNow.AddDays(-8)
    $new = New-MaestroPreviewDirectory
    Check 'limpieza solo previews UUID antiguas' (-not (Test-Path -LiteralPath $old) -and (Test-Path -LiteralPath $unknown) -and (Test-Path -LiteralPath $preview) -and (Test-Path -LiteralPath $new))

    $result = Invoke-Cli @('menu', '--help')
    Check 'menu --help' ($result.Code -eq 0 -and $result.Out -match 'USO' -and $result.Out -match 'maestro menu')
    $result = Invoke-Cli @('--help')
    Check 'help descubre menu y documentos' ($result.Code -eq 0 -and $result.Out -match '\.md, \.tex, \.pdf' -and $result.Out -match 'menu')
    $result = Invoke-Cli @('view', '--help')
    Check 'view --help descubre formatos run y engine' ($result.Code -eq 0 -and $result.Out -match 'run-id' -and $result.Out -match 'README.md' -and $result.Out -match 'informe.pdf' -and $result.Out -match '--engine')
    $result = Invoke-Cli @('menu') "9`n7`n5`n3`n$pdf`n0`n"
    Check 'menu redirigido vuelve a CLI sin leer teclas ni abrir documentos' ($result.Code -eq 0 -and $result.Out -match 'terminal interactiva' -and -not (Document-Path $result)) $result.Out
    $result = Invoke-Cli @('menu') ''
    Check 'menu sale con EOF' ($result.Code -eq 0)
}
catch { $script:failed++; Write-Output "FAIL exception: $_`n$($_.ScriptStackTrace)" }
finally {
    $env:LOCALAPPDATA = $previousLocal
    $env:MAESTRO_UI_LOG = $previousLog
    $env:PATH = $previousPath
    $env:MAESTRO_TEST_TEX_FAIL = $previousFail
    if ((Split-Path -Parent $hiddenAncestor) -eq $realLocal.TrimEnd('\') -and (Split-Path -Leaf $hiddenAncestor) -match '^maestro-documents-[0-9a-f]{32}$') {
        Remove-Item -LiteralPath $hiddenAncestor -Recurse -Force -ErrorAction SilentlyContinue
    }
    if ($temp -and (Split-Path -Parent $temp) -eq $env:TEMP -and (Split-Path -Leaf $temp) -match '^maestro-documents-[0-9a-f]{32}$') {
        Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue
    }
}
if ($script:failed) { Write-Output "FAILED $script:failed"; exit 1 }
Write-Output 'ALL OK'; exit 0
