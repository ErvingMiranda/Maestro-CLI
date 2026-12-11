param([switch]$RequireRuntime, [string]$RealTexBin)
. (Join-Path $PSScriptRoot 'TestSupport.ps1')
. (Join-Path $Root 'scripts\Maestro.View.Gui.ps1')

function Find-TestEdge {
    $command = Get-Command msedge.exe -CommandType Application -ErrorAction SilentlyContinue
    if ($command) { return $command.Source }
    foreach ($rootPath in @(${env:ProgramFiles(x86)}, $env:ProgramFiles, $env:LOCALAPPDATA)) {
        if (!$rootPath) { continue }
        $candidate = Join-Path $rootPath 'Microsoft\Edge\Application\msedge.exe'
        if (Test-Path -LiteralPath $candidate -PathType Leaf) { return $candidate }
    }
}

function Get-TestBrowserDom([string]$Edge, [string]$Path, [string]$Profile) {
    $options = @('--headless=new', '--dump-dom', '--virtual-time-budget=8000', '--disable-background-networking',
        '--no-first-run', '--no-default-browser-check', '--disable-sync', '--no-proxy-server',
        '--host-resolver-rules=MAP * ~NOTFOUND', "--user-data-dir=$Profile", ([uri]$Path).AbsoluteUri)
    $info = [Diagnostics.ProcessStartInfo]::new()
    $info.FileName = $Edge
    $info.Arguments = ($options | ForEach-Object { ConvertTo-WinArg $_ }) -join ' '
    $info.UseShellExecute = $false
    $info.CreateNoWindow = $true
    $info.RedirectStandardOutput = $true
    $info.RedirectStandardError = $true
    $info.StandardOutputEncoding = [Text.Encoding]::UTF8
    $process = [Diagnostics.Process]::Start($info)
    try {
        $stdout = $process.StandardOutput.ReadToEndAsync()
        $stderr = $process.StandardError.ReadToEndAsync()
        if (!$process.WaitForExit(35000)) {
            & (Join-Path $env:SystemRoot 'System32\taskkill.exe') /PID $process.Id /T /F > $null 2>&1
            throw 'Edge no terminó la inspección del DOM.'
        }
        if ($process.ExitCode -ne 0) { throw "Edge falló con código $($process.ExitCode): $($stderr.Result)" }
        return $stdout.Result
    }
    finally { $process.Dispose() }
}

function Pump-DocumentDispatcher {
    $frame = [Windows.Threading.DispatcherFrame]::new()
    $callback = [Windows.Threading.DispatcherOperationCallback]{ param($f) $f.Continue = $false; return $null }
    [void][Windows.Threading.Dispatcher]::CurrentDispatcher.BeginInvoke([Windows.Threading.DispatcherPriority]::Background, $callback, $frame)
    [Windows.Threading.Dispatcher]::PushFrame($frame)
    Start-Sleep -Milliseconds 40
}

function Wait-DocumentTask($Task) {
    $clock = [Diagnostics.Stopwatch]::StartNew()
    while (!$Task.IsCompleted -and $clock.Elapsed.TotalSeconds -lt 15) { Pump-DocumentDispatcher }
    if (!$Task.IsCompleted) { throw 'WebView2 no terminó la operación.' }
    return $Task.GetAwaiter().GetResult()
}

function Wait-DocumentView($View) {
    $clock = [Diagnostics.Stopwatch]::StartNew()
    while ($View.Browser -and $View.Browser.Visibility -ne 'Visible' -and $clock.Elapsed.TotalSeconds -lt 20) {
        Pump-DocumentDispatcher
    }
    return $View.Browser -and $View.Browser.Visibility -eq 'Visible'
}

function Get-TestDocumentDom($Core) {
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $dom = ''
    while ($clock.Elapsed.TotalSeconds -lt 10) {
        $task = $Core.ExecuteScriptAsync('document.documentElement.outerHTML')
        while (!$task.IsCompleted -and $clock.Elapsed.TotalSeconds -lt 10) { Pump-DocumentDispatcher }
        if (!$task.IsCompleted) { break }
        $dom = (ConvertFrom-Json ('{"html":' + $task.GetAwaiter().GetResult() + '}')).html
        if ($dom -match '<svg' -and $dom -match 'La configuraci.n dentro del diagrama est. deshabilitada') { break }
        Pump-DocumentDispatcher
    }
    return $dom
}

function Get-TestCliPreview([string]$Source) {
    [IO.File]::WriteAllText($env:MAESTRO_UI_LOG, '')
    $cli = & powershell.exe -STA -NoProfile -File (Join-Path $Root 'scripts\maestro.ps1') view $Source
    $code = $LASTEXITCODE
    $log = [IO.File]::ReadAllText($env:MAESTRO_UI_LOG).Trim()
    $preview = if ($log.StartsWith("document`t")) { $log.Split("`t", 2)[1] }
    Check "CLI acepta $([IO.Path]::GetExtension($Source)) y abre una vista HTML" (
        $code -eq 0 -and $preview -and [IO.Path]::GetExtension($preview) -eq '.html' -and
        (Test-Path -LiteralPath $preview -PathType Leaf)
    ) ($cli | Out-String) | Out-Host
    return $preview
}

function Test-ViewDom([string]$Surface, [string]$Html) {
    $svg = @([regex]::Matches($Html, '(?s)<svg\b.*?</svg>') | ForEach-Object Value)
    $labels = $svg -replace '<[^>]+>', ''
    Check "${Surface}: dos SVG reales y etiquetas de dos tipos de diagrama" (
        [regex]::Matches($Html, '<figure class="mermaid-diagram"><svg').Count -eq 2 -and
        $labels[0] -match 'Inicio local' -and $labels[1] -match 'Consulta local'
    ) "$($svg.Count) elementos SVG"
    Check "${Surface}: diagrama inválido muestra su fuente y deja intacto el documento" (
        $Html -match 'No se pudo interpretar el diagrama' -and $Html -match 'Texto entre diagramas' -and
        $Html -match 'Texto despu.s de los diagramas' -and $Html -match '<pre><code class="language-text">' -and
        $Html -match '<img src="data:image/png;base64,' -and $Html -notmatch 'data-input-script=|src="https:' -and
        $Html -match 'La configuraci.n dentro del diagrama est. deshabilitada'
    )
}

$temp = New-TestDirectory
$oldData = $env:LOCALAPPDATA
$oldLog = $env:MAESTRO_UI_LOG
$window = $null
try {
    $env:LOCALAPPDATA = Join-Path $temp 'Local'
    $source = Join-Path $temp 'diagrama de prueba.md'
    $aliasSource = [IO.Path]::ChangeExtension($source, '.markdown')
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'fixtures\view-mermaid.md') -Destination $source
    Copy-Item -LiteralPath $source -Destination $aliasSource
    [IO.File]::WriteAllBytes((Join-Path $temp 'fixture.png'), [Convert]::FromBase64String(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAusB9Wl6bAAAAABJRU5ErkJggg=='))
    $env:MAESTRO_UI_LOG = Join-Path $temp 'ui.log'
    $preview = Get-TestCliPreview $source
    $aliasPreview = Get-TestCliPreview $aliasSource
    $html = [IO.File]::ReadAllText($preview)
    Check 'cada fence Mermaid tiene su figura y su código de respaldo' (
        [regex]::Matches($html, '<figure class="mermaid-diagram"').Count -eq 4 -and
        $html -match "&lt;script&gt;" -and $html -notmatch '<script>document' -and
        [regex]::Matches($html, '<script defer nonce=').Count -eq 2
    )

    $missing = ConvertTo-MaestroMarkdownPreview $source -MermaidDirectory (Join-Path $temp 'sin mermaid')
    $fallbackHtml = [IO.File]::ReadAllText($missing)
    Check 'sin Mermaid local, conserva el texto y el código sin scripts' (
        $fallbackHtml -match 'Vista del diagrama no disponible' -and
        $fallbackHtml -match 'Inicio local' -and $fallbackHtml -notmatch '<script'
    )

    $edge = Find-TestEdge
    if ($edge) {
        Test-ViewDom 'Edge .md' (Get-TestBrowserDom $edge $preview (Join-Path $temp 'Perfil Edge'))
        if ($aliasPreview) {
            Test-ViewDom 'Edge .markdown' (Get-TestBrowserDom $edge $aliasPreview (Join-Path $temp 'Perfil Edge alias'))
        }
    }
    elseif ($RequireRuntime) { Check 'Edge disponible para la prueba real' $false }
    else { Write-Output 'SKIP Edge no está disponible.' }

    foreach ($path in @($source, $aliasSource)) {
        $fallback = New-MaestroDocumentView -Path $path -WebView2Directory (Join-Path $temp 'sin WebView2')
        Check "sin SDK de WebView2, $([IO.Path]::GetExtension($path)) ofrece apertura externa" (
            $fallback -is [Windows.UIElement] -and $fallback.Children[0].Text -match 'WebView2' -and
            $fallback.Children[1].Content -match 'aplicación predeterminada'
        )
    }

    $view = New-MaestroDocumentView -Path $source
    $window = [Windows.Window]::new()
    $window.Width = 480
    $window.Height = 360
    $slot = [Windows.Controls.ContentControl]::new()
    $window.Content = $slot
    $slot.Content = $view
    $window.Show()
    if ($view.GetType().Name -ne 'MaestroDocumentSurface') {
        if ($RequireRuntime) { Check 'el control WebView2 se construye' $false ($Error[0] | Out-String) }
        else { Write-Output 'SKIP el SDK de WebView2 no está disponible.' }
    }
    else {
        if (!(Wait-DocumentView $view)) {
            if ($RequireRuntime) { Check 'WebView2 muestra la vista integrada' $false }
            else { Write-Output 'SKIP WebView2 no pudo iniciar, se conserva la apertura externa.' }
        }
        else {
            $core = $view.Browser.CoreWebView2
            Check 'WebView2 montado en WPF restringe puentes y diálogos' (
                $view.IsLoaded -and $slot.Content -eq $view -and
                !$core.Settings.AreHostObjectsAllowed -and !$core.Settings.IsWebMessageEnabled -and
                !$core.Settings.AreDefaultScriptDialogsEnabled
            )
            Test-ViewDom 'WPF .md' (Get-TestDocumentDom $core)
            $imageWidth = Wait-DocumentTask ($core.ExecuteScriptAsync('document.querySelector("img[alt=\"Imagen relativa\"]").naturalWidth'))
            Check 'WebView2 decodifica la imagen del documento' ($imageWidth -eq '1')

            $navigation = @{ Canceled = $false }
            $core.Add_NavigationStarting({
                param($sender, $eventArgs)
                $navigation.Canceled = $eventArgs.Cancel
                $eventArgs.Cancel = $true
            }.GetNewClosure())
            $core.Navigate('https://blocked.example.invalid/')
            $clock = [Diagnostics.Stopwatch]::StartNew()
            while (!$navigation.Canceled -and $clock.Elapsed.TotalSeconds -lt 2) { Pump-DocumentDispatcher }
            Check 'WebView2 cancela la navegación fuera del documento antes de transferir datos' $navigation.Canceled

            $pdf = Join-Path $temp 'pdf de prueba.pdf'
            $savedPdf = Wait-DocumentTask ($core.PrintToPdfAsync($pdf))
            $pdfView = New-MaestroDocumentView -Path $pdf
            $slot.Content = $pdfView
            Pump-DocumentDispatcher
            Check 'desmontaje libera la instancia de WebView2' ($null -eq $view.Browser)
            $pdfVisible = Wait-DocumentView $pdfView
            Check 'PDF generado localmente abre en la misma superficie WPF con scripts deshabilitados' (
                $savedPdf -and $pdfVisible -and $pdfView.Browser.Source.AbsolutePath -eq '/document.pdf' -and
                !$pdfView.Browser.CoreWebView2.Settings.IsScriptEnabled
            )
            if ($pdfVisible) {
                $pdfMime = Wait-DocumentTask ($pdfView.Browser.CoreWebView2.ExecuteScriptAsync('document.querySelector("embed")?.type'))
                Check 'WebView2 utiliza el visor PDF integrado' ($pdfMime -eq '"application/pdf"')
            }

            $aliasView = New-MaestroDocumentView -Path $aliasSource
            $slot.Content = $aliasView
            Pump-DocumentDispatcher
            $aliasVisible = Wait-DocumentView $aliasView
            Check 'WPF monta .markdown en el visor integrado' $aliasVisible
            if ($aliasVisible) {
                Test-ViewDom 'WPF .markdown' (Get-TestDocumentDom $aliasView.Browser.CoreWebView2)
            }
            # Give the entrypoint its own window and browser lifetime.
            $window.Close()
            $window = $null
            $gui = [Diagnostics.ProcessStartInfo]::new()
            $gui.FileName = 'powershell.exe'
            $argsGui = @('-STA', '-NoProfile', '-ExecutionPolicy', 'Bypass', '-File',
                (Join-Path $PSScriptRoot 'fixtures\view-entrypoint.ps1'), '-Pdf', $pdf, '-FixtureRoot', $temp)
            if ($RealTexBin) { $argsGui += @('-RealTexBin', $RealTexBin) }
            $gui.Arguments = ($argsGui | ForEach-Object { ConvertTo-WinArg $_ }) -join ' '
            $gui.UseShellExecute = $false
            $gui.CreateNoWindow = $true
            $gui.RedirectStandardOutput = $true
            $gui.RedirectStandardError = $true
            $gui.StandardOutputEncoding = [Text.Encoding]::UTF8
            $gui.StandardErrorEncoding = [Text.Encoding]::UTF8
            $process = [Diagnostics.Process]::Start($gui)
            try {
                $stdout = $process.StandardOutput.ReadToEndAsync()
                $stderr = $process.StandardError.ReadToEndAsync()
                $waitMs = if ($RealTexBin) { 220000 } else { 80000 }
                if (!$process.WaitForExit($waitMs)) {
                    & (Join-Path $env:SystemRoot 'System32\taskkill.exe') /PID $process.Id /T /F > $null 2>&1
                    throw 'maestro gui no cerró la ventana de prueba dentro del plazo.'
                }
                Write-Output $stdout.Result.Trim()
                Check 'maestro gui prueba HTML y el ciclo LaTeX en el entrypoint real' ($process.ExitCode -eq 0) $stderr.Result
            }
            finally { $process.Dispose() }
        }
    }
}
finally {
    if ($window) { $window.Close() }
    $env:LOCALAPPDATA = $oldData
    $env:MAESTRO_UI_LOG = $oldLog
    $core = $null
    [GC]::Collect()
    [GC]::WaitForPendingFinalizers()
    $cleanup = [Diagnostics.Stopwatch]::StartNew()
    while ($true) {
        try { Remove-TestDirectory $temp; break }
        catch {
            if ($cleanup.Elapsed.TotalSeconds -gt 12) { throw }
            Pump-DocumentDispatcher
        }
    }
}
Complete-Tests
