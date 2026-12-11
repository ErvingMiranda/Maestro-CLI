. (Join-Path $PSScriptRoot 'Maestro.Documents.ps1')

function New-MaestroDocumentView {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [string]$WebView2Directory = (Join-Path $PSScriptRoot 'vendor\webview2')
    )

    Add-Type -AssemblyName PresentationFramework -ErrorAction Stop
    $fallback = [Windows.Controls.StackPanel]::new()
    $fallback.Margin = [Windows.Thickness]::new(12)
    $message = [Windows.Controls.TextBlock]::new()
    $message.TextWrapping = 'Wrap'
    $message.SetResourceReference([Windows.Controls.TextBlock]::ForegroundProperty, 'TextBrush')
    $message.Margin = [Windows.Thickness]::new(0,0,0,8)
    [void]$fallback.Children.Add($message)

    if ($Path -notmatch '^(?:[a-zA-Z]:[\\/]|\\\\[^\\])' -or -not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        $message.Text = 'Elige la ruta absoluta de un archivo que exista.'
        return $fallback
    }

    $extension = Get-MaestroDocumentExtension $Path
    $html = $extension -in @('.html', '.htm')
    $target = $Path
    if (-not $html -and $extension -ne '.tex') {
        try { $target = Get-MaestroDocumentTarget $Path -OpenDefault $true }
        catch {
            $message.Text = $_.Exception.Message
            return $fallback
        }
    }

    $buttonPanel = $fallback
    $errorLabel = $message
    if ($html) {
        $buttonPanel = [Windows.Controls.StackPanel]::new()
        $buttonPanel.Margin = [Windows.Thickness]::new(12)
        $notice = [Windows.Controls.TextBlock]::new()
        $notice.Text = 'Vista estática. Para usar scripts o recursos externos, abre el original solo si confías en él.'
        $notice.TextWrapping = 'Wrap'
        $notice.SetResourceReference([Windows.Controls.TextBlock]::ForegroundProperty, 'TextBrush')
        $notice.Margin = [Windows.Thickness]::new(0,0,0,8)
        [void]$buttonPanel.Children.Add($notice)
        $errorLabel = $notice
    }
    if ($extension -ne '.tex') {
        $open = ${function:Open-MaestroDocument}
        $writeLog = ${function:Add-MaestroUiLog}
        $button = [Windows.Controls.Button]::new()
        $button.Content = if ($html) { '_Abrir original fuera de Maestro' } else { '_Abrir en la aplicación predeterminada' }
        $button.HorizontalAlignment = 'Left'
        $button.Add_Click({
            try {
                if ($env:MAESTRO_UI_LOG -and $writeLog) { & $writeLog ("document" + [char]9 + $target) }
                else { & $open $target }
            }
            catch { $errorLabel.Text = 'No se pudo abrir la aplicación predeterminada.' }
        }.GetNewClosure())
        [void]$buttonPanel.Children.Add($button)
    }
    if ($html) {
        $layout = [Windows.Controls.DockPanel]::new()
        [Windows.Controls.DockPanel]::SetDock($buttonPanel, 'Top')
        [void]$layout.Children.Add($buttonPanel)
    }

    if (-not $html -and $extension -notin @('.md', '.tex', '.pdf')) {
        $message.Text = 'Abre este tipo de archivo con su aplicación predeterminada.'
        return $fallback
    }

    $message.Text = 'La vista integrada requiere Microsoft Edge WebView2 Runtime. Si no carga, abre el archivo fuera de Maestro.'
    $view = $fallback
    try {
        $sdk = @(foreach ($name in @('Core', 'Wpf')) {
            Join-Path $WebView2Directory "Microsoft.Web.WebView2.$name.dll"
        })
        foreach ($dll in $sdk) {
            if (-not (Test-Path -LiteralPath $dll -PathType Leaf)) {
                throw 'Faltan los componentes locales de WebView2 para la vista integrada.'
            }
        }
        if (-not ('MaestroDocumentSurface' -as [type])) {
            foreach ($dll in $sdk) { Add-Type -Path $dll -ErrorAction Stop }
            $wpf = @([Windows.Window].Assembly.Location, [Windows.Media.Visual].Assembly.Location,
                [Windows.DependencyObject].Assembly.Location, [System.Xaml.XamlReader].Assembly.Location)
            $sources = @('Maestro.View.WebView2.cs', 'Maestro.View.Tex.cs', 'Maestro.View.TexProcess.cs') |
                ForEach-Object { Join-Path $PSScriptRoot $_ }
            Add-Type -Path $sources -ReferencedAssemblies ($sdk + $wpf) -ErrorAction Stop
        }

        if ($extension -eq '.tex') {
            $work = New-MaestroPreviewDirectory
            $profile = Join-Path (Split-Path -Parent $work) 'webview2-profile'
            return [MaestroTexSurface]::new($Path, $work, $profile, [TimeSpan]::FromSeconds(120))
        }

        if ($html) {
            $reader = [IO.BinaryReader]::new([IO.File]::OpenRead($Path))
            try {
                $bytes = $reader.ReadBytes(8MB + 1)
                if ($bytes.Length -gt 8MB) { throw 'El HTML supera el límite de 8 MB de la vista integrada.' }
            }
            finally { $reader.Dispose() }
            $preview = New-MaestroPreviewDirectory
            $profile = Join-Path (Split-Path -Parent $preview) 'webview2-static-profile'
            $view = [MaestroDocumentSurface]::new((Join-Path $preview 'document.html'), $profile, $fallback, $false, $bytes)
        }
        else {
            $preview = $target
            if ($extension -ne '.md') {
                # Map only the generated preview, never the directory of the original PDF.
                $preview = Join-Path (New-MaestroPreviewDirectory) 'document.pdf'
                Copy-Item -LiteralPath $target -Destination $preview -ErrorAction Stop
            }
            $profile = Join-Path (Split-Path -Parent (Split-Path -Parent $preview)) 'webview2-profile'
            $view = [MaestroDocumentSurface]::new($preview, $profile, $fallback, ($extension -eq '.md'), $null)
        }
    }
    catch {
        $message.Text = 'No se pudo preparar la vista integrada. ' + $_.Exception.Message
    }
    if ($html) {
        [void]$layout.Children.Add($view)
        return $layout
    }
    return $view
}
