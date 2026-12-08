# Contrato compartido entre los adaptadores, sin llamadas a modelos.
. (Join-Path $PSScriptRoot 'TestSupport.ps1')
$core = Join-Path $Root 'scripts\Maestro.Core.ps1'
Check 'core cargable sin despacho CLI' (Test-Path -LiteralPath $core)
$images = @()
try { $images = (ConvertFrom-MaestroArguments @('run', '--image', 'C:\captura uno.png', '--image', 'C:\dos.png', 'analiza')).Images } catch {}
Check 'imagenes repetibles conservan rutas' ($images.Count -eq 2 -and $images[0] -eq 'C:\captura uno.png')
$tip = ''
try { ConvertFrom-MaestroArguments @('--view', 'informe.md') | Out-Null } catch { $tip = $_.Exception.Message }
Check 'error --view sugiere subcomando' ($tip -match 'maestro view') $tip
Check 'image solo run' (Rejects { ConvertFrom-MaestroArguments @('review', 'abc12345', '--image', 'C:\a.png') })
$fixture = New-TestDirectory
try {
    $config = Join-Path $fixture 'config.yaml'
    Write-Utf8 $config "reasoning:`n  default: high`nsubagents:`n  enabled: false`n  max_parallel: 2`n"
    $settings = Get-MaestroSettings (ConvertFrom-MaestroArguments @('run')) $config
    Check 'reasoning usa config' ($settings.Reasoning -eq 'high')
    Check 'subagents.enabled false desde YAML desactiva el pool' ($settings.Subagents -eq 'disabled' -and $settings.SubagentsMaxParallel -eq 2)
    $notRepo = Join-Path $fixture 'not a repo'
    New-Item -ItemType Directory -Path $notRepo | Out-Null
    $gitError = ''
    try { $null = Get-CachedNameStatus $notRepo } catch { $gitError = $_.Exception.Message }
    Check 'Git sin respuesta bloquea invariantes en vez de parecer limpio' ($gitError -match 'principal queda bloqueado') $gitError
    $settings = Get-MaestroSettings (ConvertFrom-MaestroArguments @('run', '--reasoning', 'xhigh')) $config
    Check 'override razonamiento precede config' ($settings.Reasoning -eq 'xhigh' -and $settings.ReasoningSource -eq 'cli')
    Check 'preferencia con slash rechazada antes guardar' (Rejects { Set-MaestroConfigValues $config @{ 'subagents.preferred' = 'luna/bad' } })

    # Editor YAML compartido: copia real de config/maestro.yaml.
    $real = Join-Path $fixture 'maestro.yaml'
    Copy-Item -LiteralPath (Join-Path $Root 'config\maestro.yaml') -Destination $real
    $original = Read-Utf8 $real
    Set-MaestroConfigValues $real @{ 'reasoning.default' = 'xhigh' }
    $edited = Read-Utf8 $real
    Check 'editar clave existente conserva comentarios y resto' ((Get-MaestroSettings @{} $real).Reasoning -eq 'xhigh' -and $edited.Replace("`r`n", "`n").Replace("default: xhigh", "default: medium") -eq $original.Replace("`r`n", "`n").TrimEnd() + "`n")
    Set-MaestroConfigValues $real @{ 'subagents.preferred' = '' }
    $removed = Get-MaestroSettings @{} $real
    Check 'borrar preferred elimina la clave y deja YAML valido' ($null -eq $removed.SubagentsPreferred -and (Read-Utf8 $real) -notmatch '(?m)^  preferred:' -and $removed.Subagents -eq 'enabled' -and $removed.SubagentsMaxParallel -eq 3)
    Set-MaestroConfigValues $real @{ 'subagents.preferred' = 'haiku' }
    Check 'preferred vuelve a crearse dentro de su seccion' ((Get-MaestroSettings @{} $real).SubagentsPreferred -eq 'haiku')
    $before = Read-Utf8 $real
    foreach ($bad in @(@{ 'subagents.max_parallel' = '0' }, @{ 'subagents.max_parallel' = '4abc' }, @{ 'subagents.preferred' = 'luna: inject' }, @{ 'subagents.preferred' = "auto`n  enabled: false" }, @{ 'reasoning.default' = 'extreme' }, @{ 'bad key' = 'x' })) {
        Check "valor invalido rechazado sin tocar archivo ($(@($bad.Keys)[0]))" ((Rejects { Set-MaestroConfigValues $real $bad }) -and (Read-Utf8 $real) -eq $before)
    }
    $commented = Join-Path $fixture 'commented.yaml'
    Write-Utf8 $commented "subagents:  # pool`n  enabled: false`n  max_parallel: 3`n"
    Set-MaestroConfigValues $commented @{ 'subagents.preferred' = 'codex'; 'subagents.enabled' = 'false' }
    $kept = Get-MaestroSettings @{} $commented
    Check 'cabecera con comentario no duplica seccion ni reactiva subagentes' ($kept.Subagents -eq 'disabled' -and $kept.SubagentsMaxParallel -eq 3 -and $kept.SubagentsPreferred -eq 'codex' -and ([regex]::Matches((Read-Utf8 $commented), '(?m)^subagents:')).Count -eq 1)
    Write-Utf8 $commented "subagents:`n  enabled: false`nsubagents:`n  enabled: true`n"
    Check 'seccion duplicada rechazada' (Rejects { Get-MaestroSettings @{} $commented })
    Write-Utf8 $commented "subagents: false`n"
    Check 'seccion escrita como valor simple rechazada' (Rejects { Get-MaestroSettings @{} $commented })
    Write-Utf8 $commented "reasoning:`n  default: extreme`n"
    Check 'reasoning invalido en YAML no se oculta con override' (Rejects { Get-MaestroSettings (ConvertFrom-MaestroArguments @('run', '--reasoning', 'high')) $commented })
    Check 'tarea que empieza con vineta' ((ConvertFrom-MaestroArguments @('run', '--task', '- arreglar login')).Task -eq '- arreglar login')
    $shared = New-MaestroTaskArguments @{ repo = 'C:\r'; task = 't'; driver = 'claude'; role = 'lead'; reasoning = 'high' } @() 'abc'
    Check 'argv de tarea compartido GUI/TUI' ($shared -notcontains '--reasoning' -and $shared -contains '--capture-draft')
    $minimal = Join-Path $fixture 'minimal.yaml'
    Write-Utf8 $minimal "driver:`n  default: codex`n"
    Set-MaestroConfigValues $minimal @{ 'review.driver' = 'claude'; 'subagents.enabled' = 'false'; 'subagents.preferred' = 'haiku'; 'subagents.max_parallel' = '2' }
    $reopened = Get-MaestroSettings @{} $minimal
    Check 'guardar secciones faltantes conserva valores efectivos' ($reopened.Reviewer -eq 'claude' -and $reopened.Subagents -eq 'disabled' -and $reopened.SubagentsPreferred -eq 'haiku' -and $reopened.SubagentsMaxParallel -eq 2)
    $script:MaestroSettings = $settings; $script:MaestroSettings.RuntimePath = Join-Path $fixture 'state'
    $created = New-RunDirectory (Join-Path $fixture 'target')
    Check 'run visible antes de lanzar agentes' ((Read-YamlScalar (Join-Path $created.Dir 'run.yaml') 'status') -eq 'running')
    Save-MaestroCommandFailure 'el principal queda bloqueado por una mutacion'
    Check 'fallo durante analisis conserva run e invariantes' ((Read-YamlScalar (Join-Path $created.Dir 'run.yaml') 'status') -eq 'invariant_violation' -and (Test-Path -LiteralPath (Join-Path $created.Dir 'failure.txt')))
    if (Get-Command Get-MaestroRunSummaries -ErrorAction SilentlyContinue) {
        $run = Join-Path $fixture '20261013-120000-repo-abc12345'
        New-Item -ItemType Directory -Path $run | Out-Null
        Write-Utf8 (Join-Path $run 'run.yaml') "run_id: 'abc12345'`nrepo: 'C:\repo'`nrole: 'explore'`ndriver: 'codex'`nstatus: 'completed'`ntimestamp: '2026-10-13 12:00:00'`ngoal: 'Verificar rutas'`n"
        $summaries = @(Get-MaestroRunSummaries $fixture | Where-Object { Test-PathInside $fixture $_.Directory })
        Check 'catalogo compartido filtra carpetas sin run' ($summaries.Count -eq 1 -and $summaries[0].Id -eq 'abc12345' -and $summaries[0].Task -eq 'Verificar rutas')
    } else { Check 'catalogo compartido disponible' $false }
    # Propagacion extremo a extremo del entrypoint real con despachos simulados (PS 5.1, -File).
    $entryDir = Join-Path $fixture 'entry\scripts'
    New-Item -ItemType Directory -Path $entryDir | Out-Null
    Copy-Item -LiteralPath (Join-Path $Root 'scripts\maestro.ps1') -Destination $entryDir
    # Fail real del core: TestSupport lo sustituye por un throw simple.
    $coreAst = [Management.Automation.Language.Parser]::ParseFile($core, [ref]$null, [ref]$null)
    $coreFail = $coreAst.Find({ param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Fail' }, $false).Extent.Text
    Write-Utf8 (Join-Path $entryDir 'Maestro.Core.ps1') ('$script:Utf8 = New-Object Text.UTF8Encoding $false' + "`n" + $coreFail)
    foreach ($case in @(
            @{ Name = 'exit desde funcion del despacho conserva 3'; Body = 'function Complete { exit 3 }; Complete'; Code = 3 },
            @{ Name = 'Fail conserva su codigo'; Body = 'Fail "fallo controlado" 2'; Code = 2 },
            @{ Name = 'throw inesperado nunca es exito'; Body = 'throw "roto"'; Code = 1 },
            @{ Name = 'despacho sin exit nunca es exito'; Body = '$null = 1'; Code = 1 },
            @{ Name = 'exit 0 explicito sigue siendo exito'; Body = 'exit 0'; Code = 0 })) {
        Write-Utf8 (Join-Path $entryDir 'Maestro.Commands.ps1') $case.Body
        $null = & powershell.exe -NoProfile -File (Join-Path $entryDir 'maestro.ps1') 2>&1
        Check $case.Name ($LASTEXITCODE -eq $case.Code) "codigo $LASTEXITCODE"
    }
    # Un observador (TUI o GUI) lee run.yaml mientras el run lo reescribe: la lectura no debe bloquear ni fallar.
    $shared = Join-Path $fixture 'shared run.yaml'
    Write-Utf8 $shared "status: 'running'`n"
    $writer = [IO.File]::Open($shared, [IO.FileMode]::Open, [IO.FileAccess]::ReadWrite, [IO.FileShare]::ReadWrite)
    try { $readWhileWriting = Read-YamlScalar $shared 'status' } catch { $readWhileWriting = $_.Exception.Message } finally { $writer.Dispose() }
    Check 'leer el estado mientras otro proceso escribe no lo bloquea' ($readWhileWriting -eq 'running') $readWhileWriting
} finally { Remove-TestDirectory $fixture }
Complete-Tests
