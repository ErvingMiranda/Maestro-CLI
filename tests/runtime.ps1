# PNG, transporte visual y self-hosting: proveedores y agentes simulados.
. (Join-Path $PSScriptRoot 'TestSupport.ps1')
Add-Type -AssemblyName System.Drawing
$temp = New-TestDirectory
$beforeEnv = @{}
foreach ($name in @('MAESTRO_RUNTIME_PATH', 'MAESTRO_STUB_CODE', 'MAESTRO_STUB_STDOUT', 'MAESTRO_STUB_STDERR', 'MAESTRO_STUB_VERSION_STDOUT', 'MAESTRO_STUB_PROBE', 'MAESTRO_STUB_ACTION', 'MAESTRO_UI_LOG')) { $beforeEnv[$name] = [Environment]::GetEnvironmentVariable($name) }
function Invoke-TestCli([string]$Entry, [string]$Cwd, [string[]]$Arguments) {
    Push-Location $Cwd
    try { $out = & powershell.exe -NoProfile -File $Entry @Arguments 2>&1 | Out-String; return @{ Code = $LASTEXITCODE; Out = $out } }
    finally { Pop-Location }
}
try {
    $runtime = Join-Path $temp 'external runtime with spaces'
    $env:MAESTRO_RUNTIME_PATH = $runtime
    $script:MaestroSettings = @{ RuntimePath = $runtime; Reasoning = 'xhigh'; Subagents = 'disabled' }
    $script:MaestroCodexCapabilities = @{ Subagents = $true }
    $draftId = [guid]::NewGuid().ToString('N')
    $draft = Join-Path (Join-Path $runtime 'drafts') $draftId
    $attachments = Join-Path $draft 'attachments'
    $one = Save-MaestroClipboard $attachments { New-Object Drawing.Bitmap 2, 3 }
    $two = Save-MaestroClipboard $attachments { New-Object Drawing.Bitmap 3, 2 }
    Check 'capturas consecutivas 01 y 02' ($one.Attached -and $two.Attached -and [IO.Path]::GetFileName($one.Path) -eq 'clipboard-01.png' -and [IO.Path]::GetFileName($two.Path) -eq 'clipboard-02.png')
    $bytes = [IO.File]::ReadAllBytes($one.Path)
    $png = [Drawing.Image]::FromFile($one.Path)
    Check 'PNG valido y dimensiones' ([BitConverter]::ToString($bytes[0..7]) -eq '89-50-4E-47-0D-0A-1A-0A' -and $png.Width -eq 2 -and $png.Height -eq 3 -and $png.RawFormat.Guid -eq [Drawing.Imaging.ImageFormat]::Png.Guid)
    $png.Dispose()
    $empty = Save-MaestroClipboard $attachments { $null }
    $locked = Save-MaestroClipboard $attachments { throw 'clipboard ocupado' }
    Check 'clipboard vacio o ocupado conserva tarea y capturas' (-not $empty.Attached -and -not $locked.Attached -and $empty.Message -match 'tarea se conserva' -and @(Get-MaestroAttachments $draft).Count -eq 2)
    Check 'CLI clipboard y draft' ((ConvertFrom-MaestroArguments @('run', '--clipboard', '--capture-draft', $draftId, 'tarea')).Clipboard)
    Check 'draft no acepta rutas arbitrarias' (Rejects { ConvertFrom-MaestroArguments @('run', '--capture-draft', '..\other', 'tarea') })
    Check 'runtime externo normal y self' (-not (Rejects { Assert-MaestroRuntimeOutside $runtime $Root }))
    Check 'runtime dentro del target rechazado' (Rejects { Assert-MaestroRuntimeOutside (Join-Path $Root 'runtime') $Root })
    Check 'runtime relativo rechazado' (Rejects { $env:MAESTRO_RUNTIME_PATH = 'relative'; Get-MaestroRuntimePath @{} })
    $env:MAESTRO_RUNTIME_PATH = $runtime
    $fixture = Join-Path $temp 'Maestro source with spaces'
    New-Item -ItemType Directory -Path $fixture | Out-Null
    foreach ($dir in @('scripts', 'config', 'prompts')) { Copy-Item -LiteralPath (Join-Path $Root $dir) -Destination $fixture -Recurse }
    & git -C $fixture init -q -b develop
    & git -C $fixture add -- .
    & git -C $fixture -c user.name='Maestro fixture' -c user.email=fixture@invalid -c core.hooksPath=NUL -c commit.gpgsign=false commit -q -m fixture
    if ($LASTEXITCODE) { throw 'No pude preparar fixture.' }
    $head = (& git -C $fixture rev-parse HEAD | Out-String).Trim()
    $entry = Join-Path $fixture 'scripts\maestro.ps1'
    Write-Utf8 (Join-Path $temp 'out.txt') 'simulated agent'
    Write-Utf8 (Join-Path $temp 'err.txt') ''
    Write-Utf8 (Join-Path $temp 'version.txt') 'codex-cli 0.999.0'
    Write-Utf8 (Join-Path $temp 'action.ps1') "param([string]`$Worktree)`n[IO.File]::WriteAllText((Join-Path `$Worktree 'implemented.txt'),'change')"
    $env:MAESTRO_STUB_CODE = '1'; $env:MAESTRO_STUB_STDOUT = Join-Path $temp 'out.txt'; $env:MAESTRO_STUB_STDERR = Join-Path $temp 'err.txt'
    $env:MAESTRO_STUB_VERSION_STDOUT = Join-Path $temp 'version.txt'; $env:MAESTRO_STUB_PROBE = 'ready'; $env:MAESTRO_STUB_ACTION = Join-Path $temp 'action.ps1'
    $run = Invoke-TestCli $entry $fixture @('run', '--role', 'implement', '--capture-draft', $draftId, 'Self hosting with captures')
    $runId = [regex]::Match($run.Out, 'maestro diff ([0-9a-f]{8})').Groups[1].Value
    $runDir = @(Get-ChildItem -LiteralPath $runtime -Directory | Where-Object { $_.Name -like "*-$runId" })[0].FullName
    $yaml = Read-Utf8 (Join-Path $runDir 'run.yaml')
    $request = Read-Utf8 (Join-Path $runDir 'request.md')
    $patch = Read-Utf8 (Join-Path $runDir 'changes.patch')
    $manifest = (Read-Utf8 (Join-Path $runDir 'attachments.json')) | ConvertFrom-Json
    Check 'self hosting implement en source propio con runtime externo' ($runId -and $run.Code -eq 1 -and $yaml -match "status: 'failed'" -and (& git -C $fixture rev-parse HEAD) -eq $head) $run.Out
    Check 'capturas metadata request y preservadas tras fallo' ($yaml -match 'attachments_count: 2' -and $yaml -match "visual_transport: 'local_image'" -and $request -match 'clipboard-01.png' -and @(Get-MaestroAttachments $runDir).Count -eq 2 -and $manifest[0].path -eq 'attachments/clipboard-01.png') $yaml
    Check 'attachments y runtime nunca entran en patch' ($patch -match 'implemented.txt' -and $patch -notmatch 'clipboard|attachments|external runtime|run.yaml|cache|probes') $patch
    Check 'Codex recibe imagen local por argv sin ampliar permisos' ($yaml -match '--image' -and $yaml -match 'model_reasoning_effort' -and $yaml -notmatch '--add-dir|danger-full-access|bypassPermissions') $yaml
    $env:MAESTRO_STUB_CODE = '0'
    Remove-Item Env:\MAESTRO_STUB_ACTION
    $review = Invoke-TestCli $entry $fixture @('review', '--driver', 'codex', $runId)
    $reviewYaml = Read-Utf8 (Join-Path $runDir 'review.yaml')
    Check 'review Codex conoce adjuntos visuales' ($review.Code -eq 0 -and $reviewYaml -match '--image' -and $reviewYaml -match 'attachments_count: 2' -and (Read-Utf8 (Join-Path $runDir 'review-request.md')) -match 'clipboard-02.png') $review.Out
    $legacyRun = Join-Path $temp 'historic run outside current runtime'
    Copy-Item -LiteralPath $runDir -Destination $legacyRun -Recurse
    Remove-Item -LiteralPath (Join-Path $legacyRun 'review.yaml') -Force
    $legacyReview = Invoke-TestCli $entry $fixture @('review', '--driver', 'codex', $legacyRun)
    $legacyMeta = Join-Path $legacyRun 'review.yaml'
    $analysisManifest = Read-YamlScalar $legacyMeta 'subagents_manifest'
    Check 'review historica reutiliza evidencia y nuevo analisis externo' ($legacyReview.Code -eq 0 -and (Test-PathInside $runtime $analysisManifest) -and (Test-Path -LiteralPath $analysisManifest) -and (Read-YamlScalar $legacyMeta 'attachments_count') -eq '2') $legacyReview.Out
    $claudePlan = Get-AgentPlan 'claude' 'implement' '' $fixture (Add-MaestroAttachmentContext 'task' 'claude' @(Get-MaestroAttachments $runDir)) '' $false @(Get-MaestroAttachments $runDir)
    Check 'Claude conserva restricted sin simular vision' ($claudePlan.ProcArgs -contains '--restricted' -and $claudePlan.ProcArgs -notcontains '--image' -and $claudePlan.Stdin -match 'no envia imagenes' -and $claudePlan.ProcArgs[-1] -notmatch '\*')
    $env:MAESTRO_UI_LOG = Join-Path $temp 'ui.log'
    $open = Invoke-TestCli $entry $fixture @('open', $runId)
    Check 'open encuentra capturas en carpeta run' ($open.Code -eq 0 -and (Read-Utf8 $env:MAESTRO_UI_LOG) -match [regex]::Escape($runDir)) $open.Out
    $env:MAESTRO_RUNTIME_PATH = Join-Path $fixture 'unsafe runtime'
    $blocked = Invoke-TestCli $entry $fixture @('run', '--dry-run', 'unsafe')
    Check 'self hosting runtime configurado dentro rechazado' ($blocked.Code -ne 0 -and $blocked.Out -match 'runtime.*dentro' -and -not (Test-Path -LiteralPath $env:MAESTRO_RUNTIME_PATH)) $blocked.Out
    $env:MAESTRO_RUNTIME_PATH = $runtime
    $normal = Invoke-TestCli (Join-Path $Root 'scripts\maestro.ps1') $fixture @('run', '--dry-run', 'normal repo')
    Check 'repo normal sigue disponible' ($normal.Code -eq 0) $normal.Out
    $self = Invoke-TestCli (Join-Path $Root 'scripts\maestro.ps1') $Root @('run', '--allow-dirty', '--dry-run', 'self inspection')
    Check 'checkout Maestro actual acepta estado externo sin contaminar' ($self.Code -eq 0 -and -not (Test-Path -LiteralPath (Join-Path $Root 'external runtime with spaces'))) $self.Out
}
catch { $script:failed++; Write-Output "FAIL exception $_ $($_.ScriptStackTrace)" }
finally {
    if ($fixture -and (Test-Path -LiteralPath (Join-Path $fixture '.git'))) {
        foreach ($line in @(& git -C $fixture worktree list --porcelain)) {
            if ($line -match '^worktree (.+)$' -and (Test-PathInside $runtime $Matches[1])) { & git -C $fixture worktree remove --force -- $Matches[1] 2>$null | Out-Null }
        }
    }
    foreach ($name in $beforeEnv.Keys) { [Environment]::SetEnvironmentVariable($name, $beforeEnv[$name]) }
    Remove-TestDirectory $temp
}
Complete-Tests
