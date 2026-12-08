# Motor de la TUI: lienzo con volcado por diferencias (Maestro.Tui.cs), teclado normalizado y widgets sin E/S.
# Las pantallas viven en Maestro.TuiApp.ps1; las operaciones siguen siendo las del entrypoint compartido.
$script:MaestroTuiEsc = [string][char]27

function Test-MaestroInteractive {
    if ($env:CI -or [Console]::IsInputRedirected -or [Console]::IsOutputRedirected) { return $false }
    # Hosts sin consola real (ISE, algunos IDE) no pueden leer teclas.
    try { $null = [Console]::KeyAvailable; return $true } catch { return $false }
}

function Initialize-MaestroTuiNative {
    if (-not ('Maestro.TuiCanvas' -as [type])) { Add-Type -Path (Join-Path $PSScriptRoot 'Maestro.Tui.cs') }
}

# Paleta propia sobre fondo oscuro: el contraste no depende del tema de la terminal. NO_COLOR deja solo atributos.
function Initialize-MaestroTuiTheme([bool]$NoColor = [bool]$env:NO_COLOR, [bool]$Ascii = [bool]$env:MAESTRO_TUI_ASCII) {
    $bg = '17;20;24'; $bar = '25;29;36'; $sel = '36;45;58'; $field = '27;32;40'; $fieldOn = '34;41;52'; $over = '29;34;42'
    $text = '214;218;224'; $muted = '128;137;151'; $line = '55;62;73'; $accent = '94;196;182'; $amber = '229;181;87'
    $green = '126;198;129'; $red = '240;124;124'; $blue = '125;170;240'; $white = '242;244;247'
    $styles = [ordered]@{
        base = @($text, $bg); muted = @($muted, $bg); strong = @($white, $bg, 1); accent = @($accent, $bg); heading = @($accent, $bg, 1)
        border = @($line, $bg); focus = @($accent, $bg); title = @($text, $bg, 1)
        bar = @($text, $bar); barMuted = @($muted, $bar); barAccent = @($accent, $bar, 1); key = @($accent, $bar, 1)
        tab = @($muted, $bar); tabOn = @($accent, $bg, 1)
        sel = @($white, $sel); selMuted = @($muted, $sel); selAccent = @($accent, $sel, 1)
        ok = @($green, $bg); warn = @($amber, $bg); err = @($red, $bg); info = @($blue, $bg)
        okSel = @($green, $sel); warnSel = @($amber, $sel); errSel = @($red, $sel); infoSel = @($blue, $sel)
        okBar = @($green, $bar); warnBar = @($amber, $bar); errBar = @($red, $bar); infoBar = @($blue, $bar)
        field = @($text, $field); fieldMuted = @($muted, $field); fieldOn = @($white, $fieldOn); fieldOnMuted = @($muted, $fieldOn)
        button = @($text, $field); buttonOn = @($bg, $accent, 1); choice = @($muted, $bg); choiceOn = @($bg, $accent, 1); choiceSel = @($white, $field)
        add = @($green, $bg); del = @($red, $bg); hunk = @($blue, $bg); code = @('190;197;208', $bar)
        overlay = @($text, $over); overlayMuted = @($muted, $over); overlayBorder = @($accent, $over); overlayTitle = @($white, $over, 1)
        overlayKey = @($accent, $over, 1)
    }
    # Sin color: seleccion y foco por inversion o negrita, legibles en cualquier tema.
    $plain = @{ strong = '1'; heading = '1'; title = '1'; barAccent = '1'; key = '1'; tabOn = '1;4'; focus = '1'; overlayTitle = '1'; overlayKey = '1'; overlayBorder = '1'
        sel = '7'; selMuted = '7'; selAccent = '7;1'; okSel = '7'; warnSel = '7'; errSel = '7'; infoSel = '7'; fieldOn = '4'; fieldOnMuted = '4'
        buttonOn = '7;1'; choiceOn = '7;1'; err = '1'; errBar = '1'; muted = '2'; barMuted = '2'; tab = '2' }
    $ids = @{}; $sgr = New-Object 'Collections.Generic.List[string]'
    foreach ($name in $styles.Keys) {
        $ids[$name] = [byte]$sgr.Count
        if ($NoColor) { $sgr.Add($(if ($plain.ContainsKey($name)) { $script:MaestroTuiEsc + '[' + $plain[$name] + 'm' } else { '' })); continue }
        $spec = $styles[$name]
        $attr = if ($spec.Count -gt 2) { "$($spec[2]);" } else { '' }
        $sgr.Add("$script:MaestroTuiEsc[${attr}38;2;$($spec[0]);48;2;$($spec[1])m")
    }
    $script:TS = $ids
    $script:MaestroTuiSgr = $sgr.ToArray()
    $script:TG = if ($Ascii) {
        @{ tl = '+'; tr = '+'; bl = '+'; br = '+'; h = '-'; v = '|'; dot = '*'; ring = 'o'; mark = '>'; sep = '-'; note = '#'; arrow = '>'; up = '^'; down = 'v'; lr = '<>'; ell = '~'; check = '+'; cross = 'x'; spin = @('-', '\', '|', '/') }
    }
    else {
        @{ tl = [string][char]0x250C; tr = [string][char]0x2510; bl = [string][char]0x2514; br = [string][char]0x2518; h = [string][char]0x2500; v = [string][char]0x2502
            dot = [string][char]0x25CF; ring = [string][char]0x25CB; mark = [string][char]0x258C; sep = [string][char]0x00B7; note = [string][char]0x266B; arrow = [string][char]0x203A
            up = [string][char]0x2191; down = [string][char]0x2193; lr = [string][char]0x2190 + [char]0x2192; ell = [string][char]0x2026; check = [string][char]0x221A; cross = [string][char]0x00D7
            spin = @('-', '\', '|', '/') }
    }
    if ('Maestro.TuiCanvas' -as [type]) { [Maestro.TuiCanvas]::Ellipsis = $script:TG.ell }
}

# Tecla normalizada: Char para texto (incluido AltGr) y nombres tipo Ctrl+E, Alt+V, Shift+Tab para atajos.
function ConvertTo-MaestroTuiKey([ConsoleKeyInfo]$Info) {
    $ctrl = [bool]($Info.Modifiers -band [ConsoleModifiers]::Control)
    $alt = [bool]($Info.Modifiers -band [ConsoleModifiers]::Alt)
    $char = $Info.KeyChar
    # AltGr llega como Ctrl+Alt con caracter: en teclados espanoles escribe @, #, [ o \.
    if ([int]$char -ne 0 -and -not [char]::IsControl($char) -and $ctrl -eq $alt) { return @{ Name = 'Char'; Char = $char } }
    $name = $Info.Key.ToString()
    if ($name -eq 'Tab' -and ($Info.Modifiers -band [ConsoleModifiers]::Shift)) { $name = 'Shift+Tab' }
    if ($alt) { $name = 'Alt+' + $name }
    if ($ctrl) { $name = 'Ctrl+' + $name }
    return @{ Name = $name; Char = $char }
}

function New-MaestroTuiKey([string]$Spec) {
    if ($Spec.Length -eq 1) { return @{ Name = 'Char'; Char = [char]$Spec } }
    return @{ Name = $Spec; Char = [char]0 }
}

function Get-MaestroTuiClipboardText {
    if ([Threading.Thread]::CurrentThread.ApartmentState -ne 'STA') { throw 'El portapapeles necesita PowerShell en STA.' }
    Add-Type -AssemblyName System.Windows.Forms
    return [string][Windows.Forms.Clipboard]::GetText()
}

function Set-MaestroTuiClipboardText([string]$Text) {
    if ([Threading.Thread]::CurrentThread.ApartmentState -ne 'STA') { throw 'El portapapeles necesita PowerShell en STA.' }
    Add-Type -AssemblyName System.Windows.Forms
    [Windows.Forms.Clipboard]::SetText($(if ($Text) { $Text } else { ' ' }))
}

function New-MaestroTuiEditor([string]$Text = '', [bool]$Multiline = $false) {
    if ($null -eq $Text) { $Text = '' }
    return @{ Text = $Text; Pos = $Text.Length; Multi = $Multiline; Top = 0; Column = -1 }
}

function Find-MaestroTuiWord([string]$Text, [int]$Pos, [int]$Step) {
    # Salta espacios y despues una palabra, como Ctrl+flecha en un editor.
    $i = $Pos
    if ($Step -lt 0) {
        while ($i -gt 0 -and [char]::IsWhiteSpace($Text[$i - 1])) { $i-- }
        while ($i -gt 0 -and -not [char]::IsWhiteSpace($Text[$i - 1])) { $i-- }
    }
    else {
        while ($i -lt $Text.Length -and -not [char]::IsWhiteSpace($Text[$i])) { $i++ }
        while ($i -lt $Text.Length -and [char]::IsWhiteSpace($Text[$i])) { $i++ }
    }
    return $i
}

function Get-MaestroTuiEditorRow([int[]]$Rows, [int]$Pos) {
    $row = 0
    for ($r = 0; $r -lt $Rows.Count / 2; $r++) { if ($Rows[2 * $r] -le $Pos) { $row = $r } }
    return $row
}

# Editor de texto puro: muta el estado y devuelve '' (atendida), 'ignored', 'up', 'down' o 'submit'.
function Update-MaestroTuiEditor([hashtable]$Editor, [hashtable]$Key, [int]$Width = 60) {
    $text = [string]$Editor.Text; $pos = [Math]::Max(0, [Math]::Min($text.Length, [int]$Editor.Pos))
    $keepColumn = $false
    $insert = $null
    switch ($Key.Name) {
        'Char' { $insert = [string]$Key.Char }
        'Enter' { if ($Editor.Multi) { $insert = "`n" } else { return 'submit' } }
        'Tab' { if ($Editor.Multi -and $Key.Burst) { $insert = '    ' } else { return 'ignored' } }
        'Ctrl+V' {
            try { $insert = (Get-MaestroTuiClipboardText) -replace "`r`n?", "`n" } catch { return 'ignored' }
            if (-not $Editor.Multi) { $insert = $insert -replace "`n", ' ' }
        }
        'Backspace' { if ($pos -gt 0) { $text = $text.Remove($pos - 1, 1); $pos-- } }
        'Ctrl+Backspace' { $start = Find-MaestroTuiWord $text $pos -1; $text = $text.Remove($start, $pos - $start); $pos = $start }
        'Delete' { if ($pos -lt $text.Length) { $text = $text.Remove($pos, 1) } }
        'Ctrl+Delete' { $end = Find-MaestroTuiWord $text $pos 1; $text = $text.Remove($pos, $end - $pos) }
        'LeftArrow' { $pos = [Math]::Max(0, $pos - 1) }
        'RightArrow' { $pos = [Math]::Min($text.Length, $pos + 1) }
        'Ctrl+LeftArrow' { $pos = Find-MaestroTuiWord $text $pos -1 }
        'Ctrl+RightArrow' { $pos = Find-MaestroTuiWord $text $pos 1 }
        'Home' { $pos = if ($pos -gt 0) { $text.LastIndexOf("`n", $pos - 1) + 1 } else { 0 } }
        'End' { $end = $text.IndexOf("`n", $pos); $pos = if ($end -lt 0) { $text.Length } else { $end } }
        'Ctrl+Home' { $pos = 0 }
        'Ctrl+End' { $pos = $text.Length }
        { $_ -in @('UpArrow', 'DownArrow') } {
            if (-not $Editor.Multi) { return $(if ($_ -eq 'UpArrow') { 'up' } else { 'down' }) }
            $rows = [Maestro.TuiCanvas]::EditorRows($text, $Width)
            $row = Get-MaestroTuiEditorRow $rows $pos
            $target = if ($_ -eq 'UpArrow') { $row - 1 } else { $row + 1 }
            if ($target -lt 0) { return 'up' }
            if ($target -ge $rows.Count / 2) { return 'down' }
            # La columna deseada se conserva al cruzar filas mas cortas.
            if ($Editor.Column -lt 0) { $Editor.Column = [Maestro.TuiCanvas]::TextWidth($text.Substring($rows[2 * $row], $pos - $rows[2 * $row])) }
            $pos = [Maestro.TuiCanvas]::PositionAt($text, $rows[2 * $target], $rows[2 * $target + 1], $Editor.Column)
            $keepColumn = $true
        }
        default { return 'ignored' }
    }
    if ($null -ne $insert) {
        $insert = ($insert -replace "`r", '') -replace "`t", '    '
        $text = $text.Insert($pos, $insert); $pos += $insert.Length
    }
    $Editor.Text = $text; $Editor.Pos = $pos
    if (-not $keepColumn) { $Editor.Column = -1 }
    return ''
}

# Lista con seleccion y desplazamiento. Devuelve $true si la tecla movio la seleccion.
function Update-MaestroTuiList([hashtable]$List, [int]$Count, [hashtable]$Key, [int]$Page = 10) {
    $before = [int]$List.Index
    $index = $before
    switch ($Key.Name) {
        'UpArrow' { $index-- }
        'DownArrow' { $index++ }
        'PageUp' { $index -= [Math]::Max(1, $Page) }
        'PageDown' { $index += [Math]::Max(1, $Page) }
        'Home' { $index = 0 }
        'End' { $index = $Count - 1 }
        default { return $false }
    }
    $List.Index = [Math]::Max(0, [Math]::Min($Count - 1, $index))
    if ($Count -le 0) { $List.Index = 0 }
    return $true
}

function Get-MaestroTuiListTop([hashtable]$List, [int]$Count, [int]$Height) {
    $List.Index = [Math]::Max(0, [Math]::Min([Math]::Max(0, $Count - 1), [int]$List.Index))
    $top = [int]$List.Top
    if ($List.Index -lt $top) { $top = $List.Index }
    if ($List.Index -ge $top + $Height) { $top = $List.Index - $Height + 1 }
    $List.Top = [Math]::Max(0, [Math]::Min($top, [Math]::Max(0, $Count - $Height)))
    return $List.Top
}

function Write-MaestroTuiText($Canvas, [int]$X, [int]$Y, [string]$Text, [string]$Style, [int]$Width) {
    if ($Width -le 0) { return 0 }
    return $Canvas.Put($X, $Y, [Maestro.TuiCanvas]::Fit($Text, $Width), $script:TS[$Style], $Width)
}

# Escribe segmentos @(texto, estilo, texto, estilo...) en una fila y devuelve la columna final.
function Write-MaestroTuiLine($Canvas, [int]$X, [int]$Y, [object[]]$Parts, [int]$Width) {
    $col = $X
    for ($i = 0; $i -lt $Parts.Count; $i += 2) {
        $left = $X + $Width - $col
        if ($left -le 0) { break }
        $col += Write-MaestroTuiText $Canvas $col $Y ([string]$Parts[$i]) ([string]$Parts[$i + 1]) $left
    }
    return $col
}

function Write-MaestroTuiBox($Canvas, [int]$X, [int]$Y, [int]$W, [int]$H, [string]$Title, [bool]$Focused, [string]$Note = '', [string]$Fill = 'base') {
    if ($W -lt 4 -or $H -lt 2) { return }
    $border = if ($Fill -eq 'overlay') { 'overlayBorder' } elseif ($Focused) { 'focus' } else { 'border' }
    $Canvas.Fill($X, $Y, $W, $H, $script:TS[$Fill])
    $g = $script:TG
    [void]$Canvas.Put($X, $Y, $g.tl + ($g.h * ($W - 2)) + $g.tr, $script:TS[$border], $W)
    for ($row = 1; $row -lt $H - 1; $row++) {
        [void]$Canvas.Put($X, $Y + $row, $g.v, $script:TS[$border], 1)
        [void]$Canvas.Put($X + $W - 1, $Y + $row, $g.v, $script:TS[$border], 1)
    }
    [void]$Canvas.Put($X, $Y + $H - 1, $g.bl + ($g.h * ($W - 2)) + $g.br, $script:TS[$border], $W)
    $titleStyle = if ($Fill -eq 'overlay') { 'overlayTitle' } elseif ($Focused) { 'heading' } else { 'title' }
    $used = 0
    if ($Title) { $used = Write-MaestroTuiText $Canvas ($X + 2) $Y " $Title " $titleStyle ($W - 4) }
    if ($Note -and $W - 6 - $used -gt 4) {
        $noteText = [Maestro.TuiCanvas]::Fit(" $Note ", $W - 6 - $used)
        [void]$Canvas.Put($X + $W - 2 - [Maestro.TuiCanvas]::TextWidth($noteText), $Y, $noteText, $script:TS[$(if ($Fill -eq 'overlay') { 'overlayMuted' } else { 'muted' })], -1)
    }
}

# Editor dibujado en un rectangulo; devuelve la posicion del cursor si tiene foco.
function Write-MaestroTuiEditor($Canvas, [hashtable]$Editor, [int]$X, [int]$Y, [int]$W, [int]$H, [bool]$Focused, [string]$Placeholder = '') {
    $style = if ($Focused) { 'fieldOn' } else { 'field' }
    $Canvas.Fill($X, $Y, $W, $H, $script:TS[$style])
    $inner = [Math]::Max(1, $W - 2)
    $text = [string]$Editor.Text
    if (-not $text) {
        if ($Placeholder) { $null = Write-MaestroTuiText $Canvas ($X + 1) $Y $Placeholder $(if ($Focused) { 'fieldOnMuted' } else { 'fieldMuted' }) $inner }
        if ($Focused) { return @{ X = $X + 1; Y = $Y } }
        return $null
    }
    $rows = [Maestro.TuiCanvas]::EditorRows($text, $inner)
    $count = $rows.Count / 2
    $row = Get-MaestroTuiEditorRow $rows ([int]$Editor.Pos)
    $top = [int]$Editor.Top
    if ($row -lt $top) { $top = $row }
    if ($row -ge $top + $H) { $top = $row - $H + 1 }
    $Editor.Top = [Math]::Max(0, $top)
    for ($r = 0; $r -lt $H -and $Editor.Top + $r -lt $count; $r++) {
        $index = $Editor.Top + $r
        [void]$Canvas.Put($X + 1, $Y + $r, $text.Substring($rows[2 * $index], $rows[2 * $index + 1]), $script:TS[$style], $inner)
    }
    if ($count -gt $H -and $W -gt 3) {
        if ($Editor.Top -gt 0) { [void]$Canvas.Put($X + $W - 1, $Y, $script:TG.up, $script:TS.fieldMuted, 1) }
        if ($Editor.Top + $H -lt $count) { [void]$Canvas.Put($X + $W - 1, $Y + $H - 1, $script:TG.down, $script:TS.fieldMuted, 1) }
    }
    if (-not $Focused) { return $null }
    $column = [Maestro.TuiCanvas]::TextWidth($text.Substring($rows[2 * $row], [int]$Editor.Pos - $rows[2 * $row]))
    return @{ X = $X + 1 + [Math]::Min($column, $inner - 1); Y = $Y + $row - $Editor.Top }
}

function Enter-MaestroTuiConsole {
    $state = @{ Encoding = [Console]::OutputEncoding; CtrlC = [Console]::TreatControlCAsInput; Mode = [long]-1 }
    $state.Mode = [Maestro.TuiConsole]::EnableVirtualTerminal()
    if ($state.Mode -lt 0) { throw 'La TUI necesita una consola con secuencias VT (Windows 10 o posterior, sin consola heredada). Usa maestro gui o la CLI.' }
    [Console]::OutputEncoding = $script:Utf8
    [Console]::TreatControlCAsInput = $true
    # Pantalla alternativa, cursor oculto y sin ajuste automatico: el historial de la terminal queda intacto.
    $e = $script:MaestroTuiEsc
    [Console]::Out.Write("$e[?1049h$e[?25l$e[?7l$e[2J")
    return $state
}

function Exit-MaestroTuiConsole([hashtable]$State) {
    $e = $script:MaestroTuiEsc
    try { [Console]::Out.Write("$e[0m$e[0 q$e[?7h$e[?25h$e[?1049l"); [Console]::Out.Flush() } catch { }
    try { [Console]::TreatControlCAsInput = [bool]$State.CtrlC } catch { }
    try { [Console]::OutputEncoding = $State.Encoding } catch { }
    try { [Maestro.TuiConsole]::Restore([long]$State.Mode) } catch { }
}

function Get-MaestroTuiSize {
    try { return @{ W = [Console]::WindowWidth; H = [Console]::WindowHeight } } catch { return @{ W = 80; H = 25 } }
}

function Read-MaestroTuiInput {
    if (-not [Console]::KeyAvailable) { return $null }
    $key = ConvertTo-MaestroTuiKey ([Console]::ReadKey($true))
    # Teclas ya encoladas tras esta: es un pegado, no tecleo.
    $key.Burst = [Console]::KeyAvailable
    return $key
}

function Write-MaestroTuiOutput([string]$Text) {
    if (-not $Text) { return }
    [Console]::Out.Write($Text)
    [Console]::Out.Flush()
}

function Format-MaestroTuiCursor($Cursor) {
    $e = $script:MaestroTuiEsc
    if (-not $Cursor) { return "$e[?25l" }
    return "$e[$($Cursor.Y + 1);$($Cursor.X + 1)H$e[5 q$e[?25h"
}

function Invoke-MaestroTuiLoop([hashtable]$App) {
    $canvas = $null
    $e = $script:MaestroTuiEsc
    while (-not $App.Quit) {
        $size = Get-MaestroTuiSize
        if (-not $canvas -or $canvas.Width -ne $size.W -or $canvas.Height -ne $size.H) {
            # Redimension: lienzo nuevo y una limpieza unica; el resto de cuadros solo reescribe diferencias.
            $canvas = New-Object Maestro.TuiCanvas ([Math]::Max(1, $size.W)), ([Math]::Max(1, $size.H))
            Write-MaestroTuiOutput "$e[?25l$e[0m$e[2J"
            $App.Dirty = $true
        }
        if (Update-MaestroTuiTick $App) { $App.Dirty = $true }
        $handled = 0
        while ($handled -lt 512 -and -not $App.Quit) {
            $key = Read-MaestroTuiInput
            if (-not $key) { break }
            Invoke-MaestroTuiKey $App $key
            $App.Dirty = $true
            $handled++
        }
        if ($App.Dirty -and -not $App.Quit) {
            $null = Format-MaestroTuiFrame $App $canvas
            Write-MaestroTuiOutput ("$e[?2026h$e[?25l" + $canvas.Render($script:MaestroTuiSgr) + (Format-MaestroTuiCursor $App.Cursor) + "$e[?2026l")
            $App.Dirty = $false
        }
        elseif (-not $handled) { Start-Sleep -Milliseconds 25 }
    }
}

function Invoke-MaestroTui([string]$EntryPoint, [string]$Version, [string]$Screen = 'home', [string]$Repo = '') {
    if (-not (Test-MaestroInteractive)) {
        Write-Output "Maestro $Version - la TUI requiere una terminal interactiva."
        Write-Output 'Usa: maestro run, review, diff, view, open, limits, config show, doctor, update --check.'
        return
    }
    Initialize-MaestroTuiNative
    Initialize-MaestroTuiTheme
    $app = New-MaestroTuiApp $EntryPoint $Version $Repo
    $app.Screen = $Screen
    if ($Screen -eq 'tools') { $app.Tools.Focus = 'config' }
    $console = Enter-MaestroTuiConsole
    try { Invoke-MaestroTuiLoop $app }
    finally {
        # Salir nunca deja un comando huerfano escribiendo en tuberias cerradas.
        if ($app.Job -and -not $app.Job.Done) { try { Stop-MaestroProcessTree $app.Job.Id } catch { } }
        Exit-MaestroTuiConsole $console
    }
    foreach ($note in $app.ExitNotes) { Write-Output $note }
}

function Invoke-MaestroConfigTui($Settings, [string]$Path) {
    if (-not (Test-MaestroInteractive)) {
        Write-Output 'Configuracion interactiva requiere una terminal. Usa maestro config show.'
        Show-MaestroConfig $Settings
        return
    }
    Invoke-MaestroTui (Join-Path $PSScriptRoot 'maestro.ps1') ([string]$Settings.Version) 'tools'
}
