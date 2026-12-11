# Ayuda, argumentos, config/maestro.yaml, config show y doctor.
# ponytail: el YAML admite mapas y escalares. Sin listas, anclas ni multilinea.

function Read-MaestroText([string]$Path) {
    $utf8 = New-Object System.Text.UTF8Encoding $false
    return [System.IO.File]::ReadAllText($Path, $utf8)
}

function Convert-MaestroYamlScalar([string]$Text) {
    $value = $Text.Trim()
    if ($value.Length -ge 2 -and (($value.StartsWith("'") -and $value.EndsWith("'")) -or ($value.StartsWith('"') -and $value.EndsWith('"')))) {
        return $value.Substring(1, $value.Length - 2).Replace("''", "'")
    }
    $comment = $value.IndexOf(' #')
    if ($comment -ge 0) { $value = $value.Substring(0, $comment).Trim() }
    $lower = $value.ToLowerInvariant()
    if ($value -eq '' -or $lower -eq '~' -or $lower -eq 'null') { return $null }
    if ($lower -eq 'true') { return $true }
    if ($lower -eq 'false') { return $false }
    if ($value -match '^-?\d+$') {
        $number = 0
        if (-not [int]::TryParse($value, [ref]$number)) { Fail "config/maestro.yaml: entero fuera de rango '$value'." }
        return $number
    }
    return $value
}

function Read-MaestroYaml([string]$Text) {
    $root = @{}
    $stack = New-Object System.Collections.Generic.List[object]
    $stack.Add(@{ Indent = -1; Node = $root })
    $lineNo = 0
    foreach ($raw in ($Text -split "`r?`n")) {
        $lineNo++
        if ($raw -match "`t") { Fail "config/maestro.yaml linea ${lineNo}: no uses tabuladores." }
        if ($raw -match '^\s*$' -or $raw -match '^\s*#') { continue }
        if ($raw.Trim() -eq '---' -or $raw.Trim() -eq '...') { Fail "config/maestro.yaml linea ${lineNo}: no uses marcadores de documento." }
        if ($raw -match '^\s*-') { Fail "config/maestro.yaml linea ${lineNo}: las listas no estan soportadas." }
        if ($raw -notmatch '^([ ]*)([A-Za-z_][A-Za-z0-9_-]*):\s*(.*)$') {
            Fail "config/maestro.yaml linea ${lineNo}: no entiendo '$($raw.Trim())'."
        }
        $indent = $Matches[1].Length
        if (($indent % 2) -ne 0) { Fail "config/maestro.yaml linea ${lineNo}: la sangria debe ser de 2 espacios." }
        $key = $Matches[2]
        $rest = $Matches[3].Trim()
        while ($stack.Count -gt 1 -and [int]$stack[$stack.Count - 1].Indent -ge $indent) {
            $stack.RemoveAt($stack.Count - 1)
        }
        $parent = $stack[$stack.Count - 1].Node
        if ($parent -isnot [System.Collections.IDictionary]) {
            Fail "config/maestro.yaml linea ${lineNo}: '$key' no cabe bajo un valor simple."
        }
        if ($rest -eq '|' -or $rest -eq '>') { Fail "config/maestro.yaml linea ${lineNo}: el texto multilinea no esta soportado." }
        if ($parent.Contains($key)) { Fail "config/maestro.yaml linea ${lineNo}: '$key' esta repetida." }
        if ($rest -eq '' -or $rest.StartsWith('#')) {
            $parent[$key] = @{}
            $stack.Add(@{ Indent = $indent; Node = $parent[$key] })
            continue
        }
        $parent[$key] = Convert-MaestroYamlScalar $rest
    }
    return $root
}

function Find-MaestroYamlValue($Node, [string]$Path) {
    $current = $Node
    foreach ($part in $Path.Split('.')) {
        if ($null -ne $current -and $current -isnot [System.Collections.IDictionary]) {
            Fail "config/maestro.yaml: '$Path' necesita un grupo, no un valor simple."
        }
        if ($null -eq $current -or -not $current.Contains($part)) {
            return @{ Found = $false; Value = $null }
        }
        $current = $current[$part]
    }
    return @{ Found = $true; Value = $current }
}

function Get-MaestroYamlString($Node, [string]$Path) {
    $hit = Find-MaestroYamlValue $Node $Path
    if (-not $hit.Found -or $null -eq $hit.Value -or $hit.Value -is [System.Collections.IDictionary]) {
        if ($hit.Found -and $hit.Value -is [System.Collections.IDictionary]) {
            Fail "config/maestro.yaml: '$Path' debe ser un valor, no un grupo."
        }
        return @{ Found = $false; Value = $null }
    }
    $text = [string]$hit.Value
    if ($text -eq '') { return @{ Found = $false; Value = $null } }
    return @{ Found = $true; Value = $text }
}

function Get-MaestroYamlBool($Node, [string]$Path, [bool]$Default) {
    $hit = Find-MaestroYamlValue $Node $Path
    if (-not $hit.Found -or $null -eq $hit.Value) { return @{ Found = $false; Value = $Default } }
    if ($hit.Value -isnot [bool]) { Fail "config/maestro.yaml: '$Path' debe ser true o false." }
    return @{ Found = $true; Value = [bool]$hit.Value }
}

function Get-MaestroYamlInt($Node, [string]$Path, [int]$Default) {
    $hit = Find-MaestroYamlValue $Node $Path
    if (-not $hit.Found -or $null -eq $hit.Value) { return @{ Found = $false; Value = $Default } }
    if ($hit.Value -isnot [int] -and $hit.Value -isnot [long]) { Fail "config/maestro.yaml: '$Path' debe ser un entero." }
    return @{ Found = $true; Value = [int]$hit.Value }
}

function Get-MaestroOptionName([string]$Token) {
    if ($Token -notmatch '^-') { return $null }
    $raw = ($Token -replace '^-+', '').ToLowerInvariant()
    if (-not $raw) { return 'unknown' }
    switch ($raw) {
        'repo' { return 'repo' }
        'driver' { return 'driver' }
        'role' { return 'role' }
        'task' { return 'task' }
        'model' { return 'model' }
        'reasoning' { return 'reasoning' }
        'image' { return 'image' }
        'attach' { return 'image' }
        'clipboard' { return 'clipboard' }
        'capture-draft' { return 'capturedraft' }
        'probe' { return 'probe' }
        'pack' { return 'pack' }
        'run' { return 'run' }
        'dry-run' { return 'dryrun' }
        'dryrun' { return 'dryrun' }
        'allow-dirty' { return 'allowdirty' }
        'allowdirty' { return 'allowdirty' }
        'help' { return 'help' }
        'h' { return 'help' }
        '?' { return 'help' }
        'version' { return 'version' }
        'verbose' { return 'verbose' }
        'review' { return 'reviewopt' }
        'select' { return 'select' }
        'engine' { return 'engine' }
        'open-default' { return 'opendefault' }
        'test' { return 'test' }
        'test-timeout' { return 'testtimeout' }
        'stat' { return 'stat' }
        'native' { return 'native' }
        'demo' { return 'demo' }
        default { return 'unknown' }
    }
}

function ConvertFrom-MaestroArguments {
    param([object[]]$ArgumentList)
    if ($null -eq $ArgumentList) { $ArgumentList = @() }
    if ($ArgumentList.Count -ge 2 -and $ArgumentList[0] -eq 'academia' -and
        $ArgumentList[1] -in @('pendientes', 'asistencia')) {
        $action = $ArgumentList[1].ToLowerInvariant()
        if ($ArgumentList.Count -eq 3 -and $ArgumentList[2] -in @('--help', '-h')) {
            return @{ Command = 'academia'; Subcommand = $action; Help = $true }
        }
        $direct = @{ Command = 'academia'; Subcommand = $action }
        if ($action -eq 'pendientes' -and $ArgumentList.Count -eq 3 -and $ArgumentList[2] -eq '--demo') {
            $direct.Demo = $true
            return $direct
        }
        $options = @{ '--url' = 'MoodleUrl'; '--cuenta' = 'MoodleAccount' }
        for ($i = 2; $i -lt $ArgumentList.Count; $i += 2) {
            $key = $options[[string]$ArgumentList[$i]]
            $value = [string]$ArgumentList[$i + 1]
            if (!$key -or $direct.ContainsKey($key) -or !$value.Trim() -or $value.StartsWith('-')) {
                Fail 'Usa maestro academia --help. Indica solo los selectores admitidos y evita incluir credenciales secretas.'
            }
            $direct[$key] = $value
        }
        return $direct
    }
    if ($ArgumentList.Count -ge 2 -and $ArgumentList[0] -eq 'academia' -and $ArgumentList[1] -eq 'moodle') {
        $action = [string]$ArgumentList[2]
        if ($ArgumentList.Count -eq 3 -and $action -in @('--help', '-h')) {
            return @{ Command = 'academia'; Help = $true }
        }
        if ($ArgumentList.Count -eq 3 -and $action -in @('estado', 'olvidar')) {
            return @{ Command = 'academia'; Subcommand = $action.ToLowerInvariant() }
        }
        if ($ArgumentList.Count -eq 5 -and $action -in @('recordar', 'agenda') -and $ArgumentList[3] -eq '--url') {
            return @{ Command = 'academia'; Subcommand = $action.ToLowerInvariant(); MoodleUrl = [string]$ArgumentList[4] }
        }
        Fail 'Usa maestro academia --help. Las acciones de Moodle no aceptan tokens por argumento.'
    }

    $values = @{ repo = $null; driver = $null; role = $null; task = $null; model = $null; pack = $null; run = $null; select = $null; engine = $null; test = $null; testtimeout = $null; reasoning = $null; capturedraft = $null }
    $switches = @{ help = $false; version = $false; dryrun = $false; allowdirty = $false; verbose = $false; reviewopt = $false; opendefault = $false; stat = $false; clipboard = $false; probe = $false; native = $false; demo = $false }
    $updateOpt = @{ check = $false; yes = $false; force = $false }
    $positionals = New-Object System.Collections.Generic.List[string]
    $images = New-Object System.Collections.Generic.List[string]
    for ($i = 0; $i -lt $ArgumentList.Count; $i++) {
        $token = [string]$ArgumentList[$i]
        if ($token -eq '--') {
            for ($j = $i + 1; $j -lt $ArgumentList.Count; $j++) { $positionals.Add([string]$ArgumentList[$j]) }
            break
        }
        $name = Get-MaestroOptionName $token
        if ($null -eq $name) { $positionals.Add($token); continue }
        if ($name -eq 'unknown') {
            if ($positionals.Count -gt 0 -and $positionals[0] -eq 'academia') { Fail 'Usa maestro academia --help para ver los comandos.' }
            if ($token -match '^--?(view|review|diff|gui|menu)$') { Fail "Usa maestro $($Matches[1]) como subcomando. Ejemplo: maestro $($Matches[1]) archivo" }
            $flag = ($token -replace '^-+', '').ToLowerInvariant()
            if ($flag -in @('check', 'yes', 'force')) {
                $updateOpt[$flag] = $true
                continue
            }
            Fail "Opcion desconocida: $token. Usa --help."
        }
        if ($switches.ContainsKey($name)) { $switches[$name] = $true; continue }
        if ($i + 1 -ge $ArgumentList.Count) { Fail "Falta el valor de $token." }
        $next = [string]$ArgumentList[$i + 1]
        # Una tarea puede empezar con una vineta: "- arreglar login".
        if ($next.StartsWith('-') -and $name -ne 'task') { Fail "Falta el valor de $token." }
        if ($name -eq 'image') { $images.Add($next); $i++; continue }
        if ($values[$name]) { Fail "Opcion repetida: $token." }
        $values[$name] = $next
        $i++
    }

    $command = $null
    $rest = New-Object System.Collections.Generic.List[string]
    if ($positionals.Count -gt 0) {
        $command = $positionals[0].ToLowerInvariant()
        for ($n = 1; $n -lt $positionals.Count; $n++) { $rest.Add($positionals[$n]) }
    }
    $known = @('check', 'prepare', 'dry-run', 'run', 'review', 'diff', 'view', 'open', 'config', 'doctor', 'help', 'update', 'menu', 'tui', 'gui', 'limits', 'usage', 'orchestrate', 'academia')
    if ($command -and -not $switches.help -and -not $switches.version -and ($known -notcontains $command)) {
        Fail "Comando desconocido: $command. Usa --help."
    }

    $task = $values.task
    $runId = $values.run
    $sub = $null
    if ($command -eq 'run' -or $command -eq 'prepare') {
        if ($rest.Count -gt 0) {
            if ($task) { Fail 'Indica la tarea con --task o al final, no de las dos formas.' }
            $task = ($rest.ToArray() -join ' ')
        }
    }
    elseif ($command -eq 'review' -or $command -eq 'view' -or $command -eq 'open' -or $command -eq 'diff') {
        if ($rest.Count -gt 1) { Fail "$command acepta un solo target ademas de las opciones. Usa comillas para rutas con espacios." }
        if ($rest.Count -eq 1) {
            if ($runId) { Fail 'Indica el run con --run o como argumento, no de las dos formas.' }
            $runId = $rest[0]
        }
    }
    elseif ($command -eq 'config') {
        if ($rest.Count -gt 1) { Fail 'Uso: maestro config [show]' }
        if ($rest.Count -eq 1) { $sub = $rest[0].ToLowerInvariant() }
        if ($sub -and $sub -ne 'show' -and -not $switches.help) { Fail "Subcomando desconocido: config $sub. Usa maestro config --help." }
    }
    elseif ($command -eq 'help') {
        if ($rest.Count -gt 1) { Fail 'Uso: maestro help [comando]' }
        if ($rest.Count -eq 1) { $sub = $rest[0].ToLowerInvariant() }
    }
    elseif ($command -eq 'update') {
        if (-not $switches.help) {
            foreach ($optName in @('repo', 'driver', 'role', 'task', 'model', 'pack', 'run')) {
                if ($values[$optName]) { Fail "update no acepta --$optName. Actualiza la instalacion de Maestro, no el directorio actual." }
            }
            if ($switches.dryrun -or $switches.allowdirty) { Fail 'update no acepta --dry-run ni --allow-dirty.' }
            if ($rest.Count -gt 0) { Fail "Argumentos de mas: $($rest.ToArray() -join ' '). Usa --help." }
        }
    }
    elseif ($command -eq 'orchestrate' -and -not $switches.help) {
        $otherValues = @($values.Keys | Where-Object { $_ -ne 'repo' -and $null -ne $values[$_] })
        $otherSwitches = @($switches.Keys | Where-Object { $_ -notin @('native', 'version') -and $switches[$_] })
        if ($rest.Count -or $images.Count -or $otherValues.Count -or $otherSwitches.Count) {
            Fail 'Uso: maestro orchestrate [--repo ruta] [--native]. Inicia las tareas desde la interfaz que elijas.'
        }
    }
    elseif ($command -eq 'academia' -and -not $switches.help) {
        $extraValues = @($values.Values | Where-Object { $null -ne $_ })
        $extraSwitches = @($switches.Keys | Where-Object { $_ -notin @('demo', 'version') -and $switches[$_] })
        if ($rest.Count -or $images.Count -or $extraValues.Count -or $extraSwitches.Count) {
            Fail 'Usa maestro academia --help.'
        }
    }
    elseif ($rest.Count -gt 0 -and -not $switches.help) {
        Fail "Argumentos de mas: $($rest.ToArray() -join ' '). Usa --help."
    }
    if (-not $switches.help) {
        if ($switches.native -and $command -ne 'orchestrate') { Fail 'Solo orchestrate acepta --native.' }
        if ($switches.demo -and $command -ne 'academia') { Fail 'Solo academia acepta --demo.' }
        if ($switches.clipboard -and $command -ne 'run') { Fail 'Solo run acepta --clipboard.' }
        if ($images.Count -and $command -ne 'run') { Fail 'Solo run acepta --image.' }
        if ($switches.probe -and $command -ne 'doctor') { Fail 'Solo doctor acepta --probe.' }
        if ($values.reasoning) {
            $values.reasoning = $values.reasoning.ToLowerInvariant()
            if ($command -notin @('run', 'review', 'dry-run') -or $values.reasoning -notin @('low', 'medium', 'high', 'xhigh')) { Fail 'Esfuerzo invalido. Usa --reasoning low, medium, high o xhigh en run/review/dry-run.' }
        }
        if ($values.capturedraft -and ($command -ne 'run' -or $values.capturedraft -notmatch '^[0-9a-f]{32}$')) { Fail 'Draft de capturas invalido.' }
        if (($values.engine -or $switches.opendefault) -and $command -ne 'view') { Fail 'Solo view acepta --engine y --open-default.' }
        if ($values.engine) {
            $values.engine = $values.engine.ToLowerInvariant()
            if ($values.engine -notin @('latexmk', 'tectonic', 'xelatex', 'lualatex', 'pdflatex')) { Fail "Motor invalido: $($values.engine). Usa latexmk, tectonic, xelatex, lualatex o pdflatex." }
        }
        if ($values.select -and $command -ne 'open') { Fail 'Solo open acepta --select.' }
        if ($values.test -and $command -ne 'run') { Fail 'Solo run acepta --test.' }
        if ($values.testtimeout -and $command -ne 'run') { Fail 'Solo run acepta --test-timeout.' }
        if ($switches.stat -and $command -ne 'diff') { Fail 'Solo diff acepta --stat.' }
        if ($values.testtimeout) {
            $timeoutNumber = 0
            if (-not [int]::TryParse([string]$values.testtimeout, [ref]$timeoutNumber) -or $timeoutNumber -lt 1) {
                Fail "Timeout de pruebas invalido: $($values.testtimeout)."
            }
            $values.testtimeout = [string]$timeoutNumber
        }
        if ($switches.reviewopt -and $command -ne 'view') { Fail 'Solo view acepta --review.' }
        if ($values.select) { $values.select = $values.select.ToLowerInvariant() }
        if ($command -eq 'open' -and $values.select -and ($values.select -notin @('response', 'review'))) {
            Fail "Valor invalido para --select: $($values.select). Usa response o review."
        }
    }

    $updateFlags = @()
    if ($updateOpt.check) { $updateFlags += '--check' }
    if ($updateOpt.yes) { $updateFlags += '--yes' }
    if ($updateOpt.force) { $updateFlags += '--force' }
    if ($updateFlags.Count -gt 0 -and $command -ne 'update') {
        Fail "Opcion desconocida: $($updateFlags[0]). Usa --help."
    }

    $driver = $null
    if ($values.driver) {
        $driver = $values.driver.ToLowerInvariant()
        if ($driver -notin @('codex', 'claude')) { Fail "Driver invalido: $($values.driver). Usa codex o claude." }
    }
    $role = $null
    if ($values.role) {
        $role = $values.role.ToLowerInvariant()
        if ($role -notin @('lead', 'implement', 'explore', 'review')) {
            Fail "Rol invalido: $($values.role). Usa lead, implement, explore o review."
        }
    }

    return @{
        Command    = $command
        Subcommand = $sub
        Help       = [bool]$switches.help
        Version    = [bool]$switches.version
        Repo       = $values.repo
        Driver     = $driver
        Role       = $role
        Task       = $task
        Model      = $values.model
        Pack       = $values.pack
        Run        = $runId
        DryRun      = [bool]$switches.dryrun
        AllowDirty  = [bool]$switches.allowdirty
        Verbose     = [bool]$switches.verbose
        Review      = [bool]$switches.reviewopt
        Select      = $(if ($values.select) { [string]$values.select } else { $null })
        Engine      = $values.engine
        OpenDefault = [bool]$switches.opendefault
        UpdateCheck = [bool]$updateOpt.check
        UpdateYes   = [bool]$updateOpt.yes
        UpdateForce = [bool]$updateOpt.force
        Test        = $values.test
        TestTimeout = $values.testtimeout
        Stat        = [bool]$switches.stat
        Reasoning   = $values.reasoning
        Clipboard   = [bool]$switches.clipboard
        Images      = @($images.ToArray())
        Attachments = @($images.ToArray())
        CaptureDraft = $values.capturedraft
        Probe       = [bool]$switches.probe
        Native      = [bool]$switches.native
        Demo        = [bool]$switches.demo
    }
}

function Find-MaestroGitRoot {
    $prev = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    $out = & git rev-parse --show-toplevel 2>$null
    $code = $LASTEXITCODE
    $ErrorActionPreference = $prev
    if ($code -ne 0 -or -not $out) { return $null }
    $text = ([string]@($out)[0]).Trim()
    if (-not $text) { return $null }
    return [System.IO.Path]::GetFullPath($text)
}

# Preferencias del usuario fuera del checkout: cambiar el driver no ensucia Git ni frena maestro update.
# config/maestro.yaml (versionado) da los valores por defecto; este archivo los pisa clave a clave.
function Get-MaestroUserConfigPath {
    if ($env:LOCALAPPDATA) { return Join-Path $env:LOCALAPPDATA 'Maestro\config.yaml' }
    return $null
}

function Merge-MaestroYaml($Base, $Over) {
    foreach ($key in @($Over.Keys)) {
        if ($Base[$key] -is [Collections.IDictionary] -and $Over[$key] -is [Collections.IDictionary]) { Merge-MaestroYaml $Base[$key] $Over[$key] }
        else { $Base[$key] = $Over[$key] }
    }
}

function Get-MaestroSettings {
    param(
        [Parameter(Mandatory = $true)]$Cli,
        [string]$ConfigPath,
        [string]$UserConfigPath
    )
    $yaml = @{}
    $configFound = $false
    if ($ConfigPath -and (Test-Path -LiteralPath $ConfigPath)) {
        $configFound = $true
        $yaml = Read-MaestroYaml (Read-MaestroText $ConfigPath)
    }
    $userYaml = @{}
    if ($UserConfigPath -and (Test-Path -LiteralPath $UserConfigPath)) {
        try { $userYaml = Read-MaestroYaml (Read-MaestroText $UserConfigPath) }
        catch { Fail ($_.Exception.Message -replace '^config/maestro\.yaml', $UserConfigPath) }
        Merge-MaestroYaml $yaml $userYaml
    }
    $file = 'config/maestro.yaml'
    $origin = { param([string]$Key) if ((Find-MaestroYamlValue $userYaml $Key).Found) { 'preferencias de usuario' } else { $file } }

    $driver = 'codex'
    $driverSource = 'default'
    $driverHit = Get-MaestroYamlString $yaml 'driver.default'
    if ($driverHit.Found) {
        $driver = $driverHit.Value.ToLowerInvariant()
        $driverSource = & $origin 'driver.default'
    }
    if ($Cli.Driver) {
        $driver = [string]$Cli.Driver
        $driverSource = 'cli'
    }
    if ($driver -notin @('codex', 'claude')) { Fail "Driver invalido: $driver. Usa codex o claude." }

    $reviewer = 'codex'
    $reviewerSource = 'default'
    $reviewHit = Get-MaestroYamlString $yaml 'review.driver'
    if ($reviewHit.Found) {
        $reviewer = $reviewHit.Value.ToLowerInvariant()
        $reviewerSource = & $origin 'review.driver'
    }
    if ($reviewer -notin @('codex', 'claude')) { Fail "review.driver invalido: $reviewer. Usa codex o claude." }

    $reasoning = 'medium'
    $reasoningSource = 'default'
    $reasonHit = Get-MaestroYamlString $yaml 'reasoning.default'
    if ($reasonHit.Found) {
        $reasoning = $reasonHit.Value.ToLowerInvariant()
        $reasoningSource = & $origin 'reasoning.default'
    }
    if ($reasoning -notin @('low', 'medium', 'high', 'xhigh')) { Fail "reasoning.default invalido: $reasoning. Usa low, medium, high o xhigh." }
    if ($Cli.Reasoning) { $reasoning = $Cli.Reasoning; $reasoningSource = 'cli' }
    if ($reasoning -notin @('low', 'medium', 'high', 'xhigh')) { Fail "--reasoning invalido: $reasoning. Usa low, medium, high o xhigh." }
    $reasonMax = Get-MaestroYamlString $yaml 'reasoning.max'
    if ($reasonMax.Found -and ($reasonMax.Value.ToLowerInvariant() -notin @('low', 'medium', 'high', 'xhigh'))) {
        Fail "reasoning.max invalido: $($reasonMax.Value). Usa low, medium, high o xhigh."
    }
    $adaptive = Get-MaestroYamlBool $yaml 'reasoning.adaptive' $false
    $subagents = Get-MaestroYamlBool $yaml 'subagents.enabled' $true
    $preferred = Get-MaestroYamlString $yaml 'subagents.preferred'
    if ($preferred.Found -and ($preferred.Value.Length -gt 128 -or $preferred.Value -notmatch '^[A-Za-z0-9_.:-]+$')) { Fail 'subagents.preferred necesita un driver, alias o slug de modelo sin espacios.' }
    $parallel = Get-MaestroYamlInt $yaml 'subagents.max_parallel' 1
    if ([int]$parallel.Value -lt 1) { Fail 'subagents.max_parallel debe ser 1 o mas.' }
    $autodetect = Get-MaestroYamlBool $yaml 'repository.autodetect' $true
    $rounds = Get-MaestroYamlInt $yaml 'routing.max_review_rounds' 2
    $cross = Get-MaestroYamlBool $yaml 'routing.preferred_cross_family_review' $true
    $openAi = 'auto'
    $openHit = Get-MaestroYamlString $yaml 'openai.default_model'
    if ($openHit.Found) { $openAi = $openHit.Value }
    $family = Get-MaestroYamlString $yaml 'openai.preferred_family'
    $testCommand = Get-MaestroYamlString $yaml 'implement.test_command'
    $testTimeout = Get-MaestroYamlInt $yaml 'implement.test_timeout_sec' 120
    if ([int]$testTimeout.Value -lt 1) { Fail 'implement.test_timeout_sec debe ser 1 o mas.' }
    $claudeDefaults = @{ lead = 'opus'; implement = 'sonnet'; explore = 'haiku'; review = 'opus' }
    $claude = @{}
    foreach ($roleName in @('lead', 'implement', 'explore', 'review')) {
        $hit = Get-MaestroYamlString $yaml "claude.$roleName"
        if ($hit.Found) { $claude[$roleName] = $hit.Value } else { $claude[$roleName] = $claudeDefaults[$roleName] }
    }

    $repoValue = $null
    $repoSource = 'none'
    if ($Cli.Repo) {
        $repoValue = [string]$Cli.Repo
        if (Test-Path -LiteralPath $repoValue) { $repoValue = (Resolve-Path -LiteralPath $repoValue).Path }
        $repoSource = 'cli'
    }
    elseif ([bool]$autodetect.Value) {
        $repoValue = Find-MaestroGitRoot
        if ($repoValue) { $repoSource = 'autodetected' }
    }
    else { $repoSource = 'disabled' }

    $roleValue = 'lead'
    $roleSource = 'default'
    if ($Cli.Role) {
        $roleValue = [string]$Cli.Role
        $roleSource = 'cli'
    }

    return @{
        ConfigFound              = $configFound
        Driver                   = $driver
        DriverSource             = $driverSource
        Reviewer                 = $reviewer
        ReviewerSource           = $reviewerSource
        Reasoning                = $reasoning
        ReasoningSource          = $reasoningSource
        ReasoningAdaptive        = [bool]$adaptive.Value
        ReasoningAdaptiveFound   = [bool]$adaptive.Found
        ReasoningMax             = $(if ($reasonMax.Found) { $reasonMax.Value.ToLowerInvariant() } else { $null })
        Subagents                = $(if ([bool]$subagents.Value) { 'enabled' } else { 'disabled' })
        SubagentsSource          = $(if ($subagents.Found) { & $origin 'subagents.enabled' } else { 'default' })
        SubagentsPreferred       = $(if ($preferred.Found) { $preferred.Value } else { $null })
        SubagentsMaxParallel     = [int]$parallel.Value
        SubagentsMaxParallelFound = [bool]$parallel.Found
        Autodetect               = [bool]$autodetect.Value
        MaxReviewRounds          = [int]$rounds.Value
        MaxReviewRoundsFound     = [bool]$rounds.Found
        CrossFamily              = [bool]$cross.Value
        OpenAiModel              = $openAi
        PreferredFamily          = $(if ($family.Found) { $family.Value } else { $null })
        ClaudeModels             = $claude
        Repo                     = $repoValue
        RepoSource               = $repoSource
        Role                     = $roleValue
        RoleSource               = $roleSource
        Version                  = $(if ($script:MaestroVersion) { [string]$script:MaestroVersion } else { '' })
        TestCommand              = $(if ($Cli.Test) { [string]$Cli.Test } elseif ($testCommand.Found) { [string]$testCommand.Value } else { $null })
        TestTimeoutSec           = $(if ($Cli.TestTimeout) { [int]$Cli.TestTimeout } else { [int]$testTimeout.Value })
        RuntimePath              = Get-MaestroRuntimePath $yaml
    }
}

function Resolve-MaestroRequiredRepo($Settings) {
    if ($Settings.Repo) { return [string]$Settings.Repo }
    if (-not $Settings.Autodetect) {
        Fail "No se indico un repositorio y repository.autodetect es false. Usa --repo `"C:\ruta\al\repo`"."
    }
    Fail "No hay un repositorio Git en el directorio actual.`nEntra en el repo o indica la ruta con --repo `"C:\ruta\al\repo`"."
}

function Write-MaestroField([string]$Name, [string]$Value) {
    if ($null -eq $Value -or $Value -eq '') { $Value = '(ninguno)' }
    Write-Output ('{0,-16} {1}' -f $Name, $Value)
}

function Show-MaestroConfig($Settings) {
    $repoShown = if ($Settings.Repo) { [string]$Settings.Repo } else { '(no detectado)' }
    Write-Output 'Configuracion efectiva'
    Write-Output ''
    Write-MaestroField 'version' $Settings.Version
    Write-MaestroField 'repository' $repoShown
    Write-MaestroField 'driver' $Settings.Driver
    Write-MaestroField 'reasoning' $Settings.Reasoning
    Write-MaestroField 'subagents' $Settings.Subagents
    Write-MaestroField 'reviewer' $Settings.Reviewer
    Write-MaestroField 'role' $Settings.Role
    Write-MaestroField 'runtime' $Settings.RuntimePath
    Write-MaestroField 'subagents.max_parallel' ([string]$Settings.SubagentsMaxParallel)
    Write-MaestroField 'subagents.preferred' $Settings.SubagentsPreferred
    Write-Output ''
    Write-Output 'Origen'
    Write-Output ''
    Write-MaestroField 'version' 'maestro.ps1'
    Write-MaestroField 'repository' $Settings.RepoSource
    Write-MaestroField 'driver' $Settings.DriverSource
    Write-MaestroField 'reasoning' $Settings.ReasoningSource
    Write-MaestroField 'subagents' $Settings.SubagentsSource
    Write-MaestroField 'reviewer' $Settings.ReviewerSource
    Write-MaestroField 'role' $Settings.RoleSource
    $pending = New-Object System.Collections.Generic.List[string]
    if ($Settings.ReasoningAdaptiveFound) {
        $adaptiveText = if ($Settings.ReasoningAdaptive) { 'true' } else { 'false' }
        $pending.Add("reasoning.adaptive = $adaptiveText")
    }
    if ($Settings.ReasoningMax) { $pending.Add("reasoning.max = $($Settings.ReasoningMax)") }
    if ($Settings.MaxReviewRoundsFound) { $pending.Add("routing.max_review_rounds = $($Settings.MaxReviewRounds)") }
    if ($Settings.PreferredFamily) { $pending.Add("openai.preferred_family = $($Settings.PreferredFamily) (no se envia a la CLI)") }
    if ($pending.Count -gt 0) {
        Write-Output ''
        Write-Output 'Sin efecto todavia'
        Write-Output ''
        foreach ($line in $pending) { Write-Output $line }
    }
}

function Test-MaestroCommand([string]$Name) {
    return [bool](Get-Command $Name -ErrorAction SilentlyContinue)
}

function Invoke-MaestroDoctor($Settings, [string]$Root) {
    $errors = 0
    $warnings = 0
    if (Test-MaestroCommand 'git') { Write-Output '[OK] Git' }
    else { Write-Output '[XX] Git no esta en PATH'; $errors++ }

    if ($Settings.RepoSource -eq 'autodetected' -or $Settings.RepoSource -eq 'cli') {
        $repoPath = [string]$Settings.Repo
        $gitOk = $false
        if ($repoPath -and (Test-Path -LiteralPath $repoPath)) {
            $prev = $ErrorActionPreference
            $ErrorActionPreference = 'Continue'
            & git -C $repoPath rev-parse --is-inside-work-tree 1>$null 2>$null
            $gitOk = ($LASTEXITCODE -eq 0)
            $ErrorActionPreference = $prev
        }
        if ($gitOk) { Write-Output "[OK] Repositorio detectado: $repoPath" }
        else { Write-Output "[XX] No es un repositorio Git: $repoPath"; $errors++ }
    }
    elseif ($Settings.RepoSource -eq 'disabled') {
        Write-Output '[--] Autodeteccion desactivada. Usa --repo.'
    }
    else {
        Write-Output '[!!] No se detecto un repositorio Git. Entra en uno o usa --repo.'
        $warnings++
    }

    foreach ($name in @('codex', 'claude')) {
        $label = if ($name -eq 'codex') { 'Codex' } else { 'Claude' }
        $present = Test-MaestroCommand $name
        $selected = ($Settings.Driver -eq $name)
        if ($selected -and $present) { Write-Output "[OK] $label CLI" }
        elseif ($selected) { Write-Output "[XX] $label CLI no esta en PATH. Es el driver elegido."; Write-Output '  Instalalo e inicia sesion, o cambia el driver con maestro config.'; Write-Output '  Sin agentes tambien funcionan maestro view, maestro gui y maestro config.'; $errors++ }
        elseif ($present) { Write-Output "[--] $label CLI disponible pero no seleccionado" }
        else { Write-Output "[!!] $label CLI no esta disponible. El driver elegido es $($Settings.Driver)."; $warnings++ }
    }
    $info = Get-ImplementDriverInfo 'codex'
    Write-Output ''
    Write-Output 'Codex'
    Write-MaestroField 'Version' $info.Version
    Write-MaestroField 'Read-only' $(if ($info.Available) { 'disponible' } else { 'no disponible' })
    if ($cli.Probe) {
        if ($env:CI -or $env:MAESTRO_STUB_CODE -or -not $info.Identity -or $info.ExitCode -ne 0) {
            Write-Output '[!!] Probe bloqueado: requiere Windows local y un binario Codex identificado; no se ejecuta en CI ni stubs.'
            $errors++
        }
        else {
            Write-Output 'Probando solo un repo y worktree desechables...'
            $probe = Invoke-MaestroCodexProbe $info
            $info.ProbeStatus = $probe.Status
            Write-MaestroField 'Motivo' $probe.Reason
            if ($probe.Status -ne 'ready') { $errors++ }
        }
    }
    $preflight = Get-ImplementPreflight 'codex' ([Environment]::OSVersion.Platform.ToString()) $Root $info
    Write-MaestroField 'Implement' $(if ($preflight.CanExecute) { 'compatible' } else { 'bloqueado' })
    Write-MaestroField 'Sandbox' $(if ($preflight.CanExecute) { 'OK (probe vigente)' } else { $preflight.PolicyStatus })
    if (-not $preflight.CanExecute) {
        if ($info.Available) { Write-Output '  Ejecuta maestro doctor --probe para comprobar el binario actual.' }
        $warnings++
    }
    Write-MaestroField 'Runtime' $Settings.RuntimePath

    if ($Settings.ConfigFound) { Write-Output '[OK] config/maestro.yaml' }
    else { Write-Output '[XX] No esta config/maestro.yaml'; $errors++ }

    $missing = New-Object System.Collections.Generic.List[string]
    foreach ($rel in @('prompts\handoff.md', 'prompts\run.md', 'prompts\reviewer.md', 'prompts\implement.md', 'prompts\reviewer-implement.md')) {
        if (-not (Test-Path -LiteralPath (Join-Path $Root $rel))) { $missing.Add(($rel -replace '\\', '/')) }
    }
    if ($missing.Count -eq 0) { Write-Output '[OK] prompts' }
    else { Write-Output ('[XX] Faltan prompts: ' + ($missing.ToArray() -join ', ')); $errors++ }

    $updateNotice = @{ Lines = @('[--] No fue posible comprobar actualizaciones'); Hint = $null }
    try {
        $updateOffer = Get-MaestroUpdateOffer -Root $Root -CurrentVersion ([string]$script:MaestroVersion) -TimeoutSec $script:MaestroDoctorTimeoutSec
        $updateNotice = Get-MaestroDoctorUpdateLines -Offer $updateOffer -CurrentVersion ([string]$script:MaestroVersion)
    }
    catch {
        $updateNotice = @{ Lines = @('[--] No fue posible comprobar actualizaciones'); Hint = $null }
    }
    foreach ($updateLine in @($updateNotice.Lines)) {
        if ($updateLine) { Write-Output $updateLine }
    }

    Write-Output ''
    if ($updateNotice.Hint) {
        Write-Output $updateNotice.Hint
        Write-Output ''
    }
    if ($errors -gt 0) { Write-Output 'Maestro no esta listo.'; exit 1 }
    if ($warnings -gt 0) { Write-Output 'Maestro puede usarse, con advertencias.'; exit 0 }
    Write-Output 'Maestro esta listo.'
    exit 0
}

function Format-MaestroDriver([string]$Name) {
    if ($Name -eq 'claude') { return 'Claude' }
    if ($Name -eq 'codex') { return 'Codex' }
    if ($Name) { return $Name }
    return 'el revisor'
}

function Format-HumanDuration([double]$Seconds) {
    if ($Seconds -lt 0 -or [double]::IsNaN($Seconds)) { $Seconds = 0 }
    $total = [int][Math]::Round($Seconds, [System.MidpointRounding]::AwayFromZero)
    if ($total -lt 60) { return "$total s" }
    $sec = $total % 60
    $minsTotal = [int][Math]::Floor($total / 60)
    $min = $minsTotal % 60
    $hour = [int][Math]::Floor($minsTotal / 60)
    $parts = New-Object System.Collections.Generic.List[string]
    if ($hour -gt 0) { $parts.Add("$hour h") }
    if ($min -gt 0) { $parts.Add("$min min") }
    if ($sec -gt 0 -or $parts.Count -eq 0) { $parts.Add("$sec s") }
    return ($parts.ToArray() -join ' ')
}

function Format-MaestroModelName([string]$Resolved, [string]$Requested) {
    $resolvedText = if ($Resolved) { $Resolved.Trim() } else { '' }
    if ($resolvedText -and $resolvedText -notin @('null', 'auto', 'none', 'default')) { return $resolvedText }
    $requestedText = if ($Requested) { $Requested.Trim() } else { '' }
    if (-not $requestedText) { return $null }
    switch ($requestedText.ToLowerInvariant()) {
        'opus' { return 'Claude Opus' }
        'sonnet' { return 'Claude Sonnet' }
        'haiku' { return 'Claude Haiku' }
        'auto' { return $null }
        'null' { return $null }
        'none' { return $null }
        'default' { return $null }
        default { return $requestedText }
    }
}

function Format-ExplorerArgument([string]$Path, [bool]$Select) {
    $full = [System.IO.Path]::GetFullPath($Path)
    $quoted = '"' + ($full.Replace('"', '\"')) + '"'
    if ($Select) { return '/select,' + $quoted }
    return $quoted
}

function Get-MaestroCitedPlanPaths([string]$Text) {
    $found = New-Object System.Collections.Generic.List[string]
    if (-not $Text) { return @() }
    $rx = [regex]'[A-Za-z]:\\(?:[^\\/:*?"<>|`\r\n]+\\)*\.claude\\plans\\[^\\/:*?"<>|`\r\n]+\.md'
    foreach ($match in $rx.Matches($Text)) {
        $path = $match.Value.TrimEnd('.', ',', ';', ')', ']')
        if (-not $found.Contains($path)) { $found.Add($path) }
    }
    return @($found.ToArray())
}

function Expand-MaestroClaudeCiteText([string]$Stdout, [string]$ParsedText, [string]$Stderr) {
    $flat = ([string]$Stdout) -replace '\\\\', '\'
    return (([string]$ParsedText) + "`n" + $flat + "`n" + ([string]$Stderr))
}

function Resolve-MaestroClaudePlan {
    param([string]$Text, [string[]]$Existing, [datetime]$Started)
    $cited = @(Get-MaestroCitedPlanPaths $Text)
    if ($cited.Count -eq 0) { return @{ Status = 'none'; Path = $null } }
    $known = @{}
    foreach ($item in @($Existing)) {
        if (-not $item) { continue }
        $known[[System.IO.Path]::GetFullPath([string]$item).ToLowerInvariant()] = $true
    }
    $accepted = New-Object System.Collections.Generic.List[string]
    foreach ($path in $cited) {
        if (-not (Test-Path -LiteralPath $path)) { continue }
        $full = [System.IO.Path]::GetFullPath($path)
        if ($known.ContainsKey($full.ToLowerInvariant())) { continue }
        $info = Get-Item -LiteralPath $full
        if ($info.LastWriteTime -lt $Started.AddSeconds(-3)) { continue }
        if ($info.Directory.Name -ne 'plans' -or $info.Directory.Parent.Name -ne '.claude') { continue }
        if (-not $accepted.Contains($full)) { $accepted.Add($full) }
    }
    if ($accepted.Count -eq 1) { return @{ Status = 'cited'; Path = $accepted[0] } }
    return @{ Status = 'unattributed'; Path = $null }
}

function Resolve-MaestroReviewFile([string]$Dir) {
    $full = Join-Path $Dir 'review-full.md'
    if ((Test-Path -LiteralPath $full) -and (Get-Item -LiteralPath $full).Length -gt 0) { return $full }
    $summary = Join-Path $Dir 'review-response.md'
    if (Test-Path -LiteralPath $summary) { return $summary }
    return $null
}

function Get-MaestroLimitsHelp {
    return (@(
        'USO',
        '  maestro limits',
        '  maestro usage',
        '',
        'ARGUMENTOS',
        '  Ninguno. usage es un alias de limits.',
        '',
        'OPCIONES',
        '  --verbose               Muestra el mecanismo y el error, sin secretos.',
        '  --help, -h              Ayuda.',
        '',
        'DEFAULTS',
        '  No requiere un repositorio.',
        '  Codex: codex app-server --stdio y account/rateLimits/read.',
        '  Claude: lee el resumen local de statusLine si existe; /usage abre el detalle en Claude Code.',
        '  No crea runs ni worktrees. No depende de las versiones de implement.',
        '',
        'EJEMPLOS',
        '  maestro limits',
        '  maestro limits --verbose',
        '  maestro usage'
    ) -join "`n")
}

function Get-MaestroHelpText([string]$Topic) {
    $common = @(
        '  --repo, -Repo           Ruta del repositorio. Pisa la autodeteccion.',
        '  --driver, -Driver       codex o claude. Pisa la configuracion en esta ejecucion.',
        '  --help, -h              Ayuda.'
    )
    switch ($Topic) {
        '' {
            return (@(
                'Maestro - caja de herramientas para desarrollo de software',
                '',
                'USO',
                '  maestro <comando> [opciones]',
                '',
                'COMANDOS',
                '  orchestrate Abre Orca para el repo actual. --native abre la TUI de Maestro.',
                '  academia  Demo, pendientes, asistencia y agenda de Moodle.',
                '  run       Ejecuta un rol. lead, explore y review son de solo lectura.',
                '  review    Revisa un run ya hecho.',
                '  diff      Muestra el patch de un run implement.',
                '  view      Muestra el resultado de un run o documentos .md, .tex, .pdf.',
                '  menu      Espacio de trabajo en la terminal (TUI).',
                '  tui       Alias de menu.',
                '  gui       Caja de herramientas de Windows (tambien maestro sin argumentos).',
                '  open      Abre los archivos de un run en el Explorador',
                '  check     Comprueba git, node, npm, claude y codex.',
                '  prepare   Escribe un context pack. No lanza un agente.',
                '  dry-run   Muestra el comando. No lanza un agente.',
                '  config    Edita la configuracion. config show la muestra con su origen.',
                '  doctor    Comprueba el entorno. No modifica nada.',
                '  update    Comprueba e instala una version mas reciente de Maestro',
                '  limits    Muestra el uso restante de Codex y Claude.',
                '  usage     Alias de limits.',
                '  help      Esta ayuda.',
                '',
                'OPCIONES GLOBALES',
                '  --repo, -Repo       Ruta del repositorio. Pisa la autodeteccion.',
                '  --driver, -Driver   codex o claude. Pisa config/maestro.yaml.',
                '  --help, -h          Ayuda del comando, o la global.',
                '  --version           Version de Maestro.',
                '',
                'PRECEDENCIA',
                '  defaults internos, config/maestro.yaml, preferencias de usuario y argumentos.',
                '',
                'EJEMPLOS',
                '  maestro orchestrate',
                '  maestro academia --demo',
                '  maestro run "Inspecciona el actualizador"',
                '  maestro view <run-id>',
                '  maestro view README.md',
                '  maestro menu',
                '  maestro open <run-id>',
                '  maestro doctor',
                '  maestro limits',
                '  maestro usage',
                '  maestro update --check',
                '  maestro config show',
                '  maestro --help',
                '',
                'Codigos de salida: 0 correcto, 1 fallo, 2 uso, 3 limite de uso del agente.',
                "Version: $($script:MaestroVersion)"
            ) -join "`n")
        }
        'orchestrate' {
            return (@(
                'USO',
                '  maestro orchestrate [--repo ruta] [--native]', '',
                'Abre Orca en Windows y selecciona el checkout Git actual. Registra el repo si hace falta.',
                'La apertura no crea runs, worktrees ni agentes.', '',
                'OPCIONES',
                '  --repo ruta   Usa ese repositorio o una carpeta dentro de el.',
                '  --native      Abre la TUI de Maestro para iniciar tareas manualmente.',
                '  --help, -h    Muestra esta ayuda.', '',
                'Si Orca falta o falla, ejecuta maestro orchestrate --native para usar Maestro.', '',
                'EJEMPLOS',
                '  maestro orchestrate --repo "C:\ruta con espacios\repo"',
                '  maestro orchestrate --native'
            ) -join "`n")
        }
        'academia pendientes' {
            return (@(
                'USO',
                '  maestro academia pendientes --url <sitio HTTPS> --cuenta <usuario>',
                '  maestro academia pendientes --demo', '',
                'Muestra curso, tarea, vencimiento y estado. Incluye tareas sin fecha y estados por verificar.',
                'Inicia sesion en Academia (GUI) y guarda la sesion para ese sitio y usuario.'
            ) -join "`n")
        }
        'academia asistencia' {
            return (@(
                'USO',
                '  maestro academia asistencia --url <sitio HTTPS> --cuenta <usuario>', '',
                'Muestra las sesiones registradas por el docente y el total programado, si Moodle devuelve el resumen.',
                'Inicia sesion en Academia (GUI) y guarda la sesion para ese sitio y usuario.'
            ) -join "`n")
        }
        'academia' {
            return (@(
                'USO',
                '  maestro academia --demo',
                '  maestro academia pendientes --url <sitio HTTPS> --cuenta <usuario>',
                '  maestro academia pendientes --demo',
                '  maestro academia asistencia --url <sitio HTTPS> --cuenta <usuario>',
                '  maestro academia moodle recordar --url <endpoint HTTPS>',
                '  maestro academia moodle agenda --url <endpoint HTTPS>',
                '  maestro academia moodle estado',
                '  maestro academia moodle olvidar', '',
                'La demo muestra cursos, tareas y vencimientos ficticios, sin conexion.',
                'Pendientes muestra tareas por hacer, borradores y estados por verificar.',
                'Asistencia muestra las sesiones registradas y el total programado, cuando Moodle ofrece el resumen.',
                'Para estos dos comandos, inicia sesion en Academia (GUI) y guarda la sesion del sitio y usuario elegidos.',
                'Recordar pide el token con entrada oculta y guarda o reemplaza el registro local.',
                'Estado comprueba el registro sin mostrar el token. Olvidar elimina el registro.',
                'Agenda consulta cursos, tareas y vencimientos desde la URL vinculada al token.'
            ) -join "`n")
        }
        'run' {
            $lines = @(
                'USO',
                '  maestro run [opciones] "tarea"',
                '',
                'ARGUMENTOS',
                '  tarea                   Objetivo. Puede ir al final, sin --task.',
                '',
                'OPCIONES'
            ) + $common + @(
                '  --role, -Role           lead, implement, explore o review.',
                '                          implement escribe solo en un worktree aislado.',
                '                          No hace commit, push ni merge.',
                '  --model, -Model         Alias o slug. Si se omite, sale del rol y de la config.',
                '  --reasoning <nivel>     Esfuerzo de Codex: low, medium, high o xhigh. Claude no lo recibe.',
                '  --clipboard             Adjunta la imagen del portapapeles al run, fuera del repo.',
                '  --image <archivo>       Adjunta una imagen. Repetible.',
                '  --attach <archivo>      Conserva un archivo como evidencia. Repetible.',
                '  --task, -Task           La misma tarea que el argumento final.',
                '  --test, -Test           Comando de pruebas del proyecto, en el worktree.',
                '  --test-timeout          Segundos de ese comando. Default: 120.',
                '  --dry-run, -DryRun      Crea el context pack y no lanza el agente.',
                '  --allow-dirty, -AllowDirty',
                '                          Permite un working tree sucio, solo para inspeccion.',
                '  --verbose               Muestra ruta, comando, codigo de salida y duracion exacta.',
                '',
                'DEFAULTS',
                '  repo        git rev-parse --show-toplevel, si repository.autodetect es true.',
                '  driver      driver.default de config/maestro.yaml. Interno: codex.',
                '  role        lead.',
                '  model       claude.<rol>, u openai.default_model si el driver es codex.',
                '  reasoning   reasoning.default. Solo se envia a Codex.',
                '',
                'EJEMPLOS',
                '  maestro run "Disenar una funcionalidad"',
                '  maestro run --verbose "Disenar una funcionalidad"',
                '  maestro run --driver claude "Disenar una funcionalidad"',
                '  maestro run --role implement "Anadir la validacion"',
                '  maestro run --role implement --test "pytest -q" "Anadir la validacion"',
                '  maestro run --repo "C:\ruta\repo" --driver codex --role lead "Disenar una funcionalidad"',
                '  .\scripts\maestro.ps1 run -Repo "C:\ruta\repo" -Driver codex -Role lead -Task "Disenar una funcionalidad" -DryRun'
            )
            return ($lines -join "`n")
        }
        'review' {
            return (@(
                'USO',
                '  maestro review --run <run-id>',
                '  maestro review <run-id>',
                '',
                'ARGUMENTOS',
                '  run-id                  Id del run, o la carpeta en runtime/.',
                '',
                'OPCIONES',
                '  --run, -Run             El mismo run-id.',
                '  --driver, -Driver       Revisor de esta ejecucion. Pisa review.driver.',
                '  --model, -Model         Alias o slug del revisor.',
                '  --reasoning <nivel>     Esfuerzo de Codex: low, medium, high o xhigh.',
                '  --dry-run, -DryRun      Escribe la review y no lanza el agente.',
                '  --verbose               Muestra ruta, comando, codigo de salida y duracion exacta.',
                '  --help, -h              Ayuda.',
                '',
                'DEFAULTS',
                '  driver      review.driver, salvo un run implement: ahi el default es la otra familia.',
                '  repo        El del run. implement revisa dentro de su worktree.',
                '',
                'EJEMPLOS',
                '  maestro review --run abc12345',
                '  maestro review abc12345',
                '  maestro review --driver claude --run abc12345 --dry-run',
                '  maestro review abc12345 --verbose'
            ) -join "`n")
        }
        'limits' { return (Get-MaestroLimitsHelp) }
        'gui' { return "USO`n  maestro gui [--repo ruta]`n`nCaja de herramientas de Windows para consultar artefactos y ejecutar comandos de Maestro.`n  maestro sin argumentos la abre desde una terminal interactiva." }
        'tui' { return (Get-MaestroHelpText 'menu') }
        'usage' { return (Get-MaestroLimitsHelp) }
        'diff' {
            return (@(
                'USO',
                '  maestro diff <run-id>',
                '  maestro diff <run-id> --stat',
                '',
                'ARGUMENTOS',
                '  run-id                  Id del run implement.',
                '',
                'OPCIONES',
                '  --run, -Run             El mismo run-id.',
                '  --stat                  Resumen de archivos, en vez del patch.',
                '  --help, -h              Ayuda.',
                '',
                'DEFAULTS',
                '  Lee changes.patch. --stat lee changes-stat.txt.',
                '  Si el run se interrumpio y el worktree sigue, reconstruye el diff sin modificarlo.',
                '',
                'EJEMPLOS',
                '  maestro diff abc12345',
                '  maestro diff abc12345 --stat'
            ) -join "`n")
        }
        'view' {
            return (@(
                'USO',
                '  maestro view <target> [--engine <motor>] [--open-default]',
                '  maestro view <run-id> --review',
                '',
                'ARGUMENTOS',
                '  target                  Archivo .md, .tex, .pdf, o run-id/carpeta de run.',
                '                          Un archivo existente tiene prioridad sobre un run-id.',
                '',
                'OPCIONES',
                '  --run, -Run             El mismo run-id.',
                '  --review                Muestra la revision, no response.md.',
                '  --engine <motor>        Solo .tex: tectonic, xelatex, lualatex, pdflatex, latexmk.',
                '  --open-default          Apertura explicita de otros documentos conocidos.',
                '  --help, -h              Ayuda.',
                '',
                'DEFAULTS',
                '  Sin --review muestra response.md.',
                '  Con --review muestra review-full.md si existe; si no, review-response.md.',
                '  Markdown: HTML temporal offline en el navegador, sin HTML activo.',
                '  .tex: compila sin shell escape; solo compila documentos de confianza.',
                '  .pdf: visor predeterminado. Previews en %LOCALAPPDATA%\Maestro\previews.',
                '  --review solo acepta runs; --engine solo acepta .tex.',
                '',
                'EJEMPLOS',
                '  maestro view abc12345',
                '  maestro view abc12345 --review',
                '  maestro view README.md',
                '  maestro view "C:\Mis notas\apuntes.tex" --engine xelatex',
                '  maestro view informe.pdf',
                '  maestro view informe.docx --open-default'
            ) -join "`n")
        }
        'menu' {
            return (@(
                'USO', '  maestro menu', '  maestro tui [--repo "C:\ruta\repo"]', '',
                'ARGUMENTOS', '  Ninguno.', '',
                'OPCIONES', '  --repo, -Repo           Repositorio inicial. Pisa la autodeteccion.', '  --help, -h              Ayuda.', '',
                'DEFAULTS', '  Pantallas: 1 Panel, 2 Nueva tarea, 3 Actividad, 4 Herramientas. ? muestra todos los atajos.',
                '  Ctrl+E ejecuta, Ctrl+P lanza una vista previa, Ctrl+X detiene, q o Ctrl+Q sale.',
                '  Cada accion llama la CLI: run, review, diff, view, open, limits, config, doctor, update.',
                '  NO_COLOR quita colores; MAESTRO_TUI_ASCII=1 usa bordes ASCII.',
                '  Sin terminal interactiva (salida redirigida o CI) solo lista los comandos equivalentes.', '',
                'EJEMPLOS', '  maestro tui', '  maestro tui --repo "C:\ruta\repo"', '  maestro menu --help'
            ) -join "`n")
        }
        'open' {
            return (@(
                'USO',
                '  maestro open <run-id>',
                '  maestro open <run-id> --select response',
                '  maestro open <run-id> --select review',
                '',
                'ARGUMENTOS',
                '  run-id                  Id del run, o la carpeta en runtime/.',
                '',
                'OPCIONES',
                '  --run, -Run             El mismo run-id.',
                '  --select, -Select       response o review. El Explorador selecciona ese archivo.',
                '  --help, -h              Ayuda.',
                '',
                'DEFAULTS',
                '  Sin --select abre la carpeta del run.',
                '  --select response selecciona response.md.',
                '  --select review selecciona review-full.md si existe; si no, review-response.md.',
                '',
                'EJEMPLOS',
                '  maestro open abc12345',
                '  maestro open abc12345 --select response',
                '  maestro open abc12345 --select review'
            ) -join "`n")
        }
        'config' {
            $lines = @(
                'USO',
                '  maestro config',
                '  maestro config show',
                '',
                'ARGUMENTOS',
                '  (ninguno)               Editor con flechas: driver, reviewer, esfuerzo y subagentes.',
                '  show                    Muestra la configuracion efectiva. No la edita.',
                '',
                'OPCIONES'
            ) + $common + @(
                '',
                'DEFAULTS',
                '  El editor guarda en %LOCALAPPDATA%\Maestro\config.yaml solo al elegir Guardar. Esc no guarda.',
                '  Sin terminal interactiva, maestro config equivale a config show.',
                '  Lee config/maestro.yaml y, si toca, el repositorio del directorio actual.',
                '  --driver cambia lo mostrado en esta ejecucion. No guarda el YAML.',
                '',
                'EJEMPLOS',
                '  maestro config',
                '  maestro config show',
                '  maestro config show --driver claude',
                '  maestro config show --repo "C:\ruta\repo"'
            )
            return ($lines -join "`n")
        }
        'doctor' {
            $lines = @(
                'USO',
                '  maestro doctor',
                '',
                'ARGUMENTOS',
                '  (ninguno)',
                '',
                'OPCIONES'
            ) + $common + @(
                '  --probe                 Prueba el sandbox de Codex en un repo desechable. Usa cuota.',
                '',
                'DEFAULTS',
                '  Comprueba Git, el repositorio, Codex, Claude, config/maestro.yaml y los prompts.',
                '  [OK] correcto, [--] informacion, [!!] advertencia, [XX] error.',
                '  Si falta el CLI que no es el driver elegido, doctor avisa y no falla.',
                '  Si hay una version mas nueva, la menciona. Sin red, avisa y no falla.',
                '  Codex implement exige un probe vigente (7 dias) del binario actual. Sin el, bloquea.',
                '',
                'EJEMPLOS',
                '  maestro doctor',
                '  maestro doctor --probe',
                '  maestro doctor --repo "C:\ruta\repo"'
            )
            return ($lines -join "`n")
        }
        'check' {
            return (@(
                'USO',
                '  maestro check',
                '',
                'ARGUMENTOS',
                '  (ninguno)',
                '',
                'OPCIONES',
                '  --help, -h              Ayuda.',
                '',
                'DEFAULTS',
                '  Lista git, node, npm, claude y codex. No lee el repositorio.',
                '',
                'EJEMPLOS',
                '  maestro check',
                '  .\scripts\maestro.ps1 check'
            ) -join "`n")
        }
        'prepare' {
            $lines = @(
                'USO',
                '  maestro prepare [opciones] ["tarea"]',
                '',
                'ARGUMENTOS',
                '  tarea                   Opcional. Si falta, el pack deja (completar).',
                '',
                'OPCIONES'
            ) + $common + @(
                '  --role, -Role           lead, implement, explore o review.',
                '  --model, -Model',
                '  --task, -Task',
                '',
                'DEFAULTS',
                '  repo        Autodetectado, si repository.autodetect es true.',
                '  driver      driver.default. Interno: codex.',
                '  role        lead.',
                '',
                'EJEMPLOS',
                '  maestro prepare "objetivo breve"',
                '  maestro prepare --repo "C:\ruta\repo" --driver claude --role lead "objetivo breve"'
            )
            return ($lines -join "`n")
        }
        'update' {
            return (@(
                'USO',
                '  maestro update [opciones]',
                '',
                'OPCIONES',
                '  --check     Solo comprobar actualizaciones',
                '  --yes       No pedir confirmacion',
                '  --force     Reinstalar la version mas reciente',
                '  --help      Mostrar esta ayuda',
                '',
                'EJEMPLOS',
                '  maestro update --check',
                '  maestro update',
                '  maestro update --yes',
                '  maestro update --force',
                '',
                'Actualiza la instalacion de este comando, no el directorio actual.',
                '--check no modifica archivos. --force no omite las comprobaciones.'
            ) -join "`n")
        }
        'dry-run' {
            $lines = @(
                'USO',
                '  maestro dry-run [opciones]',
                '',
                'ARGUMENTOS',
                '  (ninguno)',
                '',
                'OPCIONES'
            ) + $common + @(
                '  --role, -Role',
                '  --model, -Model',
                '  --pack, -Pack           Context pack. Si falta, usa el ultimo del runtime.',
                '  --reasoning <nivel>     Esfuerzo de Codex: low, medium, high o xhigh.',
                '',
                'DEFAULTS',
                '  driver      driver.default. Interno: codex.',
                '  repo        --repo, si no el pack, si no el repositorio autodetectado.',
                '',
                'EJEMPLOS',
                '  maestro dry-run',
                '  maestro dry-run --driver claude --role lead',
                '  maestro dry-run --repo "C:\ruta\repo" --driver codex'
            )
            return ($lines -join "`n")
        }
        default { return $null }
    }
}

function Show-MaestroHelp([string]$Topic) {
    if (-not $Topic -or $Topic -eq 'help') { $Topic = '' }
    $text = Get-MaestroHelpText $Topic
    if (-not $text) { Fail "No hay ayuda para '$Topic'. Usa --help." }
    Write-Output $text
}

function Assert-MaestroCli {
    $sample = "driver:`r`n  default: codex`r`nreasoning:`r`n  default: medium`r`nsubagents:`r`n  enabled: true`r`n"
    $doc = Read-MaestroYaml $sample
    $driver = Get-MaestroYamlString $doc 'driver.default'
    $reason = Get-MaestroYamlString $doc 'reasoning.default'
    $enabled = Get-MaestroYamlBool $doc 'subagents.enabled' $false
    if ($driver.Value -ne 'codex' -or $reason.Value -ne 'medium' -or $enabled.Value -ne $true) {
        Fail 'parser de config/maestro.yaml roto'
    }
    $parsed = ConvertFrom-MaestroArguments -ArgumentList @('run', '--driver', 'claude', 'Inspecciona')
    if ($parsed.Command -ne 'run' -or $parsed.Driver -ne 'claude' -or $parsed.Task -ne 'Inspecciona') {
        Fail 'parser de argumentos roto'
    }
    $old = ConvertFrom-MaestroArguments -ArgumentList @('prepare', '-Repo', 'C:\repo', '-Task', 'hola', '-DryRun')
    if ($old.Command -ne 'prepare' -or $old.Repo -ne 'C:\repo' -or $old.Task -ne 'hola' -or -not $old.DryRun) {
        Fail 'parser compatible roto'
    }
    $view = ConvertFrom-MaestroArguments -ArgumentList @('view', 'abc12345', '--review')
    if ($view.Command -ne 'view' -or $view.Run -ne 'abc12345' -or -not $view.Review) { Fail 'parser de view roto' }
    if ((Format-HumanDuration 42) -ne '42 s') { Fail 'duracion humana rota' }
    if ((Format-HumanDuration 117) -ne '1 min 57 s') { Fail 'duracion humana rota' }
    if ((Format-HumanDuration 575.7) -ne '9 min 36 s') { Fail 'duracion humana rota' }
    if ((Format-MaestroModelName $null 'opus') -ne 'Claude Opus') { Fail 'nombre de modelo roto' }
    if ((Format-MaestroModelName 'claude-opus-4' 'opus') -ne 'claude-opus-4') { Fail 'modelo resuelto roto' }
}

function Set-MaestroConfigValues([string]$Path, [hashtable]$Values) {
    # Unico editor para TUI y GUI. Valor vacio borra la clave; la validacion es la misma que al cargar.
    # TUI y GUI escriben en Get-MaestroUserConfigPath; el primer guardado crea el archivo.
    if (-not $Path) { throw 'LOCALAPPDATA no esta definido: no hay donde guardar tus preferencias.' }
    $text = if (Test-Path -LiteralPath $Path) { Read-MaestroText $Path } else { "# Preferencias de Maestro para este usuario. Pisan config/maestro.yaml clave a clave.`r`n" }
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $Path) | Out-Null
    $newline = if ($text.Contains("`r`n")) { "`r`n" } else { "`n" }
    $lines = New-Object System.Collections.Generic.List[string]
    foreach ($line in ($text -split "`r?`n")) { $lines.Add($line) }
    foreach ($key in @($Values.Keys)) {
        if ($key -notmatch '^([A-Za-z_][A-Za-z0-9_-]*)\.([A-Za-z_][A-Za-z0-9_-]*)$') { throw "Clave de configuracion invalida: $key" }
        $sectionName = $Matches[1]; $name = $Matches[2]
        $value = [string]$Values[$key]
        if ($value -match "[`r`n]") { throw "El valor de $key no puede tener saltos de linea." }
        $value = $value.Trim()
        $header = -1; $keyLine = -1
        for ($i = 0; $i -lt $lines.Count; $i++) {
            # Cabecera de seccion, con o sin comentario; la siguiente cabecera cierra la seccion.
            if ($lines[$i] -match '^([A-Za-z_][A-Za-z0-9_-]*):') {
                if ($header -ge 0) { break }
                if ($Matches[1] -eq $sectionName) { $header = $i }
                continue
            }
            if ($header -ge 0 -and $lines[$i] -match ('^  ' + [regex]::Escape($name) + ':')) { $keyLine = $i }
        }
        if (-not $value) { if ($keyLine -ge 0) { $lines.RemoveAt($keyLine) }; continue }
        $entry = "  ${name}: $value"
        if ($keyLine -ge 0) { $lines[$keyLine] = $entry }
        elseif ($header -ge 0) { $lines.Insert($header + 1, $entry) }
        else {
            $at = $lines.Count
            while ($at -gt 0 -and -not $lines[$at - 1].Trim()) { $at-- }
            $lines.Insert($at, "${sectionName}:"); $lines.Insert($at + 1, $entry)
        }
    }
    $candidate = ($lines.ToArray() -join $newline).TrimEnd() + $newline
    $temporary = $Path + '.' + [guid]::NewGuid().ToString('N') + '.tmp'
    try {
        Write-Utf8 $temporary $candidate
        $null = Get-MaestroSettings @{} $temporary
        # PowerShell convierte $null en '' para parametros string de .NET; sin copia de respaldo.
        if (Test-Path -LiteralPath $Path) { [IO.File]::Replace($temporary, $Path, [NullString]::Value) } else { [IO.File]::Move($temporary, $Path) }
    }
    finally { if (Test-Path -LiteralPath $temporary) { Remove-Item -LiteralPath $temporary -Force } }
}

function New-MaestroTaskArguments([hashtable]$Values, [string[]]$Attachments = @(), [string]$CaptureDraft = '', [bool]$Preview = $false) {
    # Argv comun de GUI y TUI para maestro run; el core valida el resto.
    if ([string]::IsNullOrWhiteSpace($Values.repo)) { throw 'Elige un repositorio Git.' }
    if ([string]::IsNullOrWhiteSpace($Values.task)) { throw 'Escribe la tarea antes de iniciar.' }
    $arguments = @('run', '--repo', $Values.repo.Trim().Trim('"'), '--driver', $Values.driver, '--role', $Values.role, '--task', $Values.task)
    if ($Values.driver -eq 'codex' -and $Values.reasoning) { $arguments += @('--reasoning', $Values.reasoning) }
    if ($Values.role -eq 'implement' -and $Values.tests) { $arguments += @('--test', $Values.tests) }
    foreach ($attachment in $Attachments) { $arguments += @('--attach', $attachment) }
    if ($CaptureDraft) { $arguments += @('--capture-draft', $CaptureDraft) }
    if ($Values.allowDirty) { $arguments += '--allow-dirty' }
    if ($Preview) { $arguments += '--dry-run' }
    return $arguments
}
