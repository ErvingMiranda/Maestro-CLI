param(
    [Parameter(Mandatory = $true)][string]$Pdf,
    [Parameter(Mandatory = $true)][string]$FixtureRoot,
    [string]$RealTexBin
)

$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
Add-Type -AssemblyName PresentationFramework
$app = [Windows.Application]::new()
$app.ShutdownMode = 'OnExplicitShutdown'
$style = [Windows.Style]::new([Windows.Window])
$style.Setters.Add([Windows.Setter]::new([Windows.Window]::ShowActivatedProperty, $false))
$style.Setters.Add([Windows.Setter]::new([Windows.Window]::ShowInTaskbarProperty, $false))
$app.Resources.Add([Windows.Window], $style)
$state = @{ Started = $false; Error = $null; Passed = $false }
$listener = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback, 0)
$listener.Start()
try {
    $env:LOCALAPPDATA = Join-Path $FixtureRoot 'gui-local'
    $env:APPDATA = Join-Path $FixtureRoot 'gui-roaming'
    $env:MAESTRO_UI_LOG = Join-Path $FixtureRoot 'gui-ui.log'
    $env:MAESTRO_TEST_TEX_PROBE = Join-Path $FixtureRoot 'tex-pids.log'
    $env:MAESTRO_TEST_TEX_PDF = $Pdf
    $env:MAESTRO_TEST_TEX_DELAY = '4500'
    $env:MAESTRO_TEST_TEX_FAIL = '0'
    $engine = Join-Path $FixtureRoot 'pdflatex.exe'
    Add-Type -TypeDefinition ([IO.File]::ReadAllText((Join-Path $PSScriptRoot 'FakeTex.cs'))) -OutputAssembly $engine -OutputType ConsoleApplication
    $systemPath = (Split-Path -Parent (Get-Command git -CommandType Application | Select-Object -First 1).Source) + ';' +
        (Join-Path $env:SystemRoot 'System32')
    $env:PATH = $FixtureRoot + ';' + $systemPath
    $texPath = Join-Path $FixtureRoot 'diagrama grande.tex'
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'view-diagram.tex') -Destination $texPath
    $texHash = (Get-FileHash -LiteralPath $texPath).Hash
    $outside = Join-Path $FixtureRoot 'outside.png'
    Copy-Item -LiteralPath (Join-Path $FixtureRoot 'fixture.png') -Destination $outside
    $htmlFolder = New-Item -ItemType Directory -Path (Join-Path $FixtureRoot 'html')
    Copy-Item -LiteralPath $outside -Destination (Join-Path $htmlFolder 'fixture.png')
    [IO.File]::WriteAllText((Join-Path $htmlFolder 'sibling.css'), 'h1 { display: none !important; }')
    $html = [IO.File]::ReadAllText((Join-Path $PSScriptRoot 'view-static.html')).Replace(
        '__PORT__', [string]$listener.LocalEndpoint.Port).Replace('__FILE__', ([uri]$outside).AbsoluteUri)
    $htmlPath = Join-Path $htmlFolder 'fixture.html'
    $htmPath = Join-Path $htmlFolder 'fixture.HTM'
    [IO.File]::WriteAllText($htmlPath, $html)
    [IO.File]::WriteAllText($htmPath, $html)

    [Windows.EventManager]::RegisterClassHandler([Windows.Window], [Windows.FrameworkElement]::LoadedEvent,
        [Windows.RoutedEventHandler]({
            param($window)
            if ($state.Started) { return }
            $state.Started = $true
            [void]$window.Dispatcher.BeginInvoke([Windows.Threading.DispatcherPriority]::ApplicationIdle, [Action]({
                function Assert-View([bool]$Ok, [string]$Name) {
                    if (-not $Ok) { throw $Name }
                    [Console]::WriteLine("OK  $Name")
                }
                function Until([scriptblock]$Predicate, [string]$Description, [int]$Limit = 12) {
                    $deadline = [datetime]::UtcNow.AddSeconds($Limit)
                    while (-not (& $Predicate)) {
                        if ([datetime]::UtcNow -ge $deadline) { throw $Description }
                        $null = $window.Dispatcher.Invoke([Windows.Threading.DispatcherPriority]::Background, [Action]{})
                        Start-Sleep -Milliseconds 25
                    }
                }
                function Click-View($Button) {
                    $Button.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Primitives.ButtonBase]::ClickEvent))
                }
                function Open-View([string]$Path) {
                    $window.FindName('ViewPathText').Text = $Path
                    Click-View ($window.FindName('ViewPath'))
                }
                function Invoke-ViewScript($View, [string]$Script) {
                    $task = $View.Browser.CoreWebView2.ExecuteScriptAsync($Script)
                    Until { $task.IsCompleted } 'WebView2 no devolvió el DOM'
                    return $task.GetAwaiter().GetResult() | ConvertFrom-Json
                }
                function Wait-ViewBrowser($View, [string]$Description) {
                    Until {
                        if ($View.LoadError) { throw ('WebView2: ' + $View.LoadError) }
                        $View.Browser -and $View.Browser.Visibility -eq 'Visible'
                    } $Description 30
                }
                function Get-TexRuns {
                    Get-Content -LiteralPath $env:MAESTRO_TEST_TEX_PROBE -ErrorAction SilentlyContinue |
                        Where-Object { $_ -match '^\d+,\d+$' }
                }
                function Assert-NoOrphans([int]$Run) {
                    Until { @(Get-TexRuns).Count -gt $Run } 'el compilador ficticio no registró sus procesos'
                    $ids = [int[]](@(Get-TexRuns)[$Run].Split(','))
                    Until { -not (Get-Process -Id $ids -ErrorAction SilentlyContinue) } 'el compilador o su hijo quedó vivo'
                    Assert-View $true "compilador e hijo terminados (ejecución $($Run + 1))"
                }

                try {
                    $pages = $window.FindName('Pages')
                    $hostSlot = $window.FindName('DocumentHost')
                    foreach ($path in @($htmlPath, $htmPath)) {
                        Open-View $path
                        Assert-View ($pages.SelectedItem.Name -eq 'ViewerTab') 'el entrypoint abre el archivo en el visor'
                        $layout = $hostSlot.Child
                        $surface = $layout.Children[1]
                        Wait-ViewBrowser $surface 'HTML no visible en WebView2'
                        $core = $surface.Browser.CoreWebView2
                        $dom = Invoke-ViewScript $surface ('[document.getElementById("title").textContent, ' +
                            'getComputedStyle(document.querySelector("h1")).color, ' +
                            '...Array.from(document.images, i => i.naturalWidth)]')
                        Assert-View ($dom[0] -eq 'Maestro HTML fixture' -and $dom[1] -eq 'rgb(1, 62, 96)' -and
                            $dom[2] -eq 1 -and ($dom[3..6] -join ',') -eq '0,0,0,0') 'HTML conserva estilos e imagen embebidos y bloquea otros recursos'
                        Assert-View (!$core.Settings.IsScriptEnabled -and !$core.Settings.AreHostObjectsAllowed -and
                            !$core.Settings.IsWebMessageEnabled) 'HTML sin scripts ni puente de objetos'
                        $null = Invoke-ViewScript $surface 'document.getElementById("external").click(); true'
                        Assert-View (!$listener.Pending() -and $surface.Browser.Source.Host.EndsWith('.maestro.invalid') -and
                            ![IO.File]::Exists($env:MAESTRO_UI_LOG)) 'HTML no contacta el servidor de prueba ni abre aplicaciones'
                    }
                    Click-View $layout.Children[0].Children[1]
                    Assert-View ((Get-Content -LiteralPath $env:MAESTRO_UI_LOG -Encoding UTF8) -like "document*$htmPath") 'abrir fuera usa el original solo con un clic'
                    $window.FindName('HomeTab').IsSelected = $true
                    $clock = [Diagnostics.Stopwatch]::StartNew()
                    Open-View $texPath
                    $tex = $hostSlot.Child
                    $panel = $tex.Children[0]
                    Assert-View ($tex.GetType().Name -eq 'MaestroTexSurface' -and @(Get-TexRuns).Count -eq 0) 'abrir LaTeX requiere la decisión de confianza'
                    Click-View $panel.Children[1]
                    $openTime = $clock.ElapsedMilliseconds
                    Assert-View ($panel.Children[0].Text -eq 'Compilando LaTeX…' -and
                        $panel.Children[2].Visibility -eq 'Visible') "Compilando LaTeX y Cancelar al iniciar ($openTime ms)"
                    Until { $panel.Children[2].IsVisible } 'Cancelar no llegó a mostrarse'
                    Until { @(Get-TexRuns).Count -eq 1 } 'el compilador lento no arrancó'
                    foreach ($tab in @('HomeTab', 'AcademiaTab', 'ToolsTab', 'RunsTab')) {
                        $window.FindName($tab).IsSelected = $true
                        $null = $window.Dispatcher.Invoke([Windows.Threading.DispatcherPriority]::Background, [Action]{})
                        Assert-View ($pages.SelectedItem.Name -eq $tab -and $panel.Children[0].Text -eq 'Compilando LaTeX…') "navegación durante LaTeX: $tab"
                    }
                    Until { $tex.Children[0].GetType().Name -eq 'MaestroDocumentSurface' } 'la compilación no produjo la vista PDF'
                    $window.FindName('ViewerTab').IsSelected = $true
                    $surface = $tex.Children[0]
                    Wait-ViewBrowser $surface 'PDF compilado no visible'
                    $mime = Invoke-ViewScript $surface 'document.querySelector("embed")?.type'
                    Assert-View ($mime -eq 'application/pdf' -and @(Get-TexRuns).Count -eq 1 -and
                        (Get-FileHash -LiteralPath $texPath).Hash -eq $texHash) 'al volver se muestra el PDF sin recompilar ni cambiar el .tex'
                    $log = Get-ChildItem -LiteralPath $env:LOCALAPPDATA -Recurse -Filter 'compiler.log' | Select-Object -First 1
                    Assert-View ((Get-Content $log.FullName -Raw) -match 'arg=-no-shell-escape' -and
                        (Get-FileHash -LiteralPath (Join-Path $log.DirectoryName 'document.pdf')).Hash -eq (Get-FileHash -LiteralPath $Pdf).Hash) 'argumentos sin shell escape y PDF exacto de la compilación'
                    Assert-NoOrphans 0

                    Open-View $texPath
                    $tex = $hostSlot.Child
                    Click-View $tex.Children[0].Children[1]
                    Until { @(Get-TexRuns).Count -eq 2 } 'no arrancó la compilación que se reemplaza'
                    Open-View $htmlPath
                    $replacement = $hostSlot.Child
                    Assert-NoOrphans 1
                    Assert-View ($hostSlot.Child -eq $replacement -and $window.FindName('ViewerTitle').Text -eq 'fixture.html') 'elegir otro archivo conserva su vista y cancela LaTeX'

                    Open-View $texPath
                    $panel = $hostSlot.Child.Children[0]
                    Click-View $panel.Children[1]
                    Until { @(Get-TexRuns).Count -eq 3 } 'no arrancó la compilación que se cancela'
                    Click-View $panel.Children[2]
                    Until { $panel.Children[0].Text -eq 'Compilación cancelada.' } 'el botón Cancelar no terminó la compilación'
                    Assert-NoOrphans 2

                    $oldView = $hostSlot.Child
                    $env:MAESTRO_TEST_TEX_DELAY = '15000'
                    $short = [MaestroTexSurface]::new($texPath, $FixtureRoot,
                        (Join-Path $FixtureRoot 'short-profile'), [TimeSpan]::FromSeconds(4))
                    $hostSlot.Child = $short
                    $oldView.Dispose()
                    $panel = $short.Children[0]
                    Click-View $panel.Children[1]
                    Until { $panel.Children[0].Text -match '(?s)tiempo límite.*Registro:' } 'timeout sin diagnóstico'
                    Assert-NoOrphans 3
                    $short.Dispose()

                    $partial = Join-Path $FixtureRoot 'fragment.tex'
                    [IO.File]::WriteAllText($partial, '\draw (0,0) -- (1,1);')
                    Open-View $partial
                    $panel = $hostSlot.Child.Children[0]
                    Click-View $panel.Children[1]
                    Until { $panel.Children[0].Text -match 'documento LaTeX principal' } 'el fragmento no recibió una sugerencia'
                    Assert-View (@(Get-TexRuns).Count -eq 4) 'un fragmento no inicia el compilador'

                    Open-View $texPath
                    $panel = $hostSlot.Child.Children[0]
                    $env:PATH = $systemPath
                    Click-View $panel.Children[1]
                    Until { $panel.Children[0].Text -match 'en PATH' } 'motor ausente sin diagnóstico'
                    Assert-View (@(Get-TexRuns).Count -eq 4) 'motor ausente se informa dentro de la vista'
                    if ($RealTexBin) {
                        $env:PATH = $RealTexBin + ';' + $systemPath
                        Open-View $texPath
                        $tex = $hostSlot.Child
                        $panel = $tex.Children[0]
                        Click-View $panel.Children[1]
                        Until { $tex.Children[0].GetType().Name -eq 'MaestroDocumentSurface' -or
                            $panel.Children[1].Visibility -eq 'Visible' } 'el motor instalado no terminó a tiempo' 130
                        if ($tex.Children[0].GetType().Name -ne 'MaestroDocumentSurface') { throw $panel.Children[0].Text }
                        $surface = $tex.Children[0]
                        Wait-ViewBrowser $surface 'PDF del motor real no visible'
                        Assert-View ((Invoke-ViewScript $surface 'document.querySelector("embed")?.type') -eq 'application/pdf') 'el motor instalado compila el diagrama y WebView2 muestra su PDF'
                        $pdfToText = Get-Command pdftotext.exe -CommandType Application -ErrorAction SilentlyContinue
                        if ($pdfToText) {
                            $lastPdf = Get-ChildItem -LiteralPath $env:LOCALAPPDATA -Recurse -Filter 'document.pdf' |
                                Sort-Object LastWriteTimeUtc -Descending | Select-Object -First 1
                            Assert-View ((& $pdfToText.Source $lastPdf.FullName - | Out-String) -match 'Maestro: diagrama de prueba') 'el PDF real conserva el título de la fixture'
                        }
                        $missing = Join-Path $FixtureRoot 'sin paquete.tex'
                        [IO.File]::WriteAllText($missing, '\documentclass{article}\usepackage{maestro-fixture-inexistente}\begin{document}A\end{document}')
                        Open-View $missing
                        $panel = $hostSlot.Child.Children[0]
                        Click-View $panel.Children[1]
                        Until { $panel.Children[0].Text -match '(?s)paquetes y recursos locales que falten.*Registro:' } 'un paquete ausente no devolvió un diagnóstico en el visor' 60
                        Assert-View $true 'el motor instalado informa el paquete ausente dentro del visor'
                    }
                    $env:PATH = $FixtureRoot + ';' + $systemPath
                    Open-View $texPath
                    Click-View $hostSlot.Child.Children[0].Children[1]
                    Until { @(Get-TexRuns).Count -eq 5 } 'no arrancó la compilación antes de cerrar'
                    $state.Passed = $true
                }
                catch { $state.Error = $_ }
                finally { $window.Close() }
            }.GetNewClosure()))
        }.GetNewClosure()))
    $repo = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
    & (Join-Path $repo 'scripts\maestro.ps1') gui
    if ($state.Error) { throw $state.Error }
    if (-not $state.Passed -or $LASTEXITCODE -ne 0) { throw "No terminó la prueba de maestro gui ($LASTEXITCODE)" }
    $last = [IO.File]::ReadAllLines($env:MAESTRO_TEST_TEX_PROBE) | Select-Object -Last 1
    $ids = [int[]]($last.Split(','))
    $deadline = [datetime]::UtcNow.AddSeconds(5)
    while (Get-Process -Id $ids -ErrorAction SilentlyContinue) {
        if ([datetime]::UtcNow -ge $deadline) { throw 'Quedó un proceso del compilador al cerrar Maestro' }
        Start-Sleep -Milliseconds 50
    }
    'OK  cerrar Maestro termina el compilador y su hijo'
}
finally { $listener.Stop() }
