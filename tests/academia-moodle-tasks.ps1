. (Join-Path $PSScriptRoot 'TestSupport.ps1')
. (Join-Path $Root 'scripts\Maestro.Academia.Moodle.ps1')
Add-Type -Path (Join-Path $PSScriptRoot 'fixtures\FakeMoodleTaskHttp.cs') -ReferencedAssemblies System.Net.Http,System.Web

$fixture = New-TestDirectory
$token = ConvertTo-SecureString ([FakeMoodleTaskHttp]::Token) -AsPlainText -Force
$connection = @{
    Endpoint = 'https://moodle.example.test/campus/webservice/rest/server.php'
    SecureToken = $token
    NewHttpHandler = { $script:fake }
}
$selection = @{ CourseId = 7; TaskId = 11 }
$source = Join-Path $fixture 'informe.txt'
$destination = Join-Path $fixture 'destino.pdf'
[IO.File]::WriteAllText($source, 'fixture work')

function Reset-FakeTask([string]$Scenario = '') {
    $script:fake = [FakeMoodleTaskHttp]::new()
    $script:fake.Scenario = $Scenario
}
function Get-FixtureFailure([scriptblock]$Body) {
    try { $null = & $Body; return 'Success' }
    catch {
        if ($_.Exception.Message.Contains([FakeMoodleTaskHttp]::Token)) { throw 'Se filtró el token ficticio.' }
        if ($_.Exception.Data.Contains('MoodleCode')) { return $_.Exception.Data['MoodleCode'] }
        throw
    }
}

try {
    Reset-FakeTask
    $list = Get-MaestroMoodleTasks @connection
    $a = $list.Tasks | Where-Object Id -eq 11
    Check 'pendientes comprobados y vencimiento efectivo' ($list.PendingCount -eq 1 -and $list.Pending[0].Id -eq 11 -and
        $a.Due.ToUnixTimeSeconds() -eq 1900000000 -and $a.Name -eq 'Tarea uno' -and $a.Course -eq 'Curso & equipo')
    Check 'entregado y sin entrega separadas' (($list.Tasks | Where-Object Id -eq 12).State -eq 'Submitted' -and
        ($list.Tasks | Where-Object Id -eq 13).State -eq 'NotRequired' -and $script:fake.StatusReads -eq 2)
    Reset-FakeTask 'boolean-status'
    Check 'indicadores booleanos siguen siendo válidos' ((Get-MaestroMoodleTaskDetail @connection @selection).CanUpload)

    foreach ($scenario in @('denied', 'no-status', 'no-attempt', 'broken-status')) {
        Reset-FakeTask $scenario
        $list = Get-MaestroMoodleTasks @connection
        Check "estado desconocido $scenario" ($null -eq $list.PendingCount -and $list.UnknownCount -eq 2 -and $list.Message)
        if ($scenario -eq 'no-status') { Check 'omitir función ausente' ($script:fake.StatusReads -eq 0) }
    }
    Reset-FakeTask 'partial-empty'
    $list = Get-MaestroMoodleTasks @connection
    Check 'catálogo vacío parcial' ($null -eq $list.PendingCount -and !$list.CatalogComplete)
    Reset-FakeTask 'empty'
    $list = Get-MaestroMoodleTasks @connection
    Check 'catálogo vacío completo' ($list.PendingCount -eq 0 -and $list.CatalogComplete)
    foreach ($scenario in @('expired', 'expired-debug')) {
        Reset-FakeTask $scenario
        Check "sesión vencida $scenario" ((Get-FixtureFailure { Get-MaestroMoodleTasks @connection }) -eq 'SessionExpired')
    }
    Reset-FakeTask 'wrong-site'
    Check 'ruta exacta del sitio' ((Get-FixtureFailure { Get-MaestroMoodleTasks @connection }) -eq 'SiteMismatch')

    Reset-FakeTask 'team'
    $script:fake.Drafts = $false
    $script:fake.State = 'submitted'
    $team = Get-MaestroMoodleTaskDetail @connection @selection
    Check 'entrega de equipo con archivos compartidos ofrece el enlace oficial' (
        $team.IsTeam -and $team.TeamFilesAvailable -and $team.State -eq 'Submitted' -and
        ($team.SubmittedFiles.Name -join ',') -ceq 'informe.txt,diagrama.pdf' -and $team.Attachments.Name -contains 'guia.pdf' -and
        !$team.CanUpload -and !$team.CanSubmit -and $team.UploadMessage -match 'Editar entrega' -and
        $team.ActivityUrl -ceq 'https://moodle.example.test/campus/mod/assign/view.php?id=111')
    $confirmTeam = { $script:fake.Confirmed = $true; $true }
    $teamSave = Get-FixtureFailure {
        Invoke-MaestroMoodleTaskSubmission @connection @selection -Action SaveFile -LiteralPath $source -ConfirmAction $confirmTeam
    }
    $teamSubmit = Get-FixtureFailure {
        Invoke-MaestroMoodleTaskSubmission @connection @selection -Action SubmitDraft -ConfirmAction $confirmTeam
    }
    Check 'editar o finalizar la entrega grupal queda bloqueado antes de confirmar o escribir' (
        $teamSave -eq 'Unavailable' -and $teamSubmit -eq 'Unavailable' -and
        !$script:fake.Confirmed -and !$script:fake.Uploads -and !$script:fake.Saves -and !$script:fake.Submits)
    foreach ($scenario in @('team-empty', 'team-omitted', 'team-no-record')) {
        Reset-FakeTask $scenario
        $script:fake.State = 'submitted'
        $team = Get-MaestroMoodleTaskDetail @connection @selection
        $expected = if ($scenario -eq 'team-no-record') { 'Unknown' } else { 'Submitted' }
        Check "el estado y la disponibilidad de archivos del equipo son independientes ($scenario)" (
            $team.IsTeam -and $team.TeamFilesAvailable -eq ($scenario -eq 'team-empty') -and
            $team.State -eq $expected -and $team.SubmittedFiles.Count -eq 0 -and !$team.CanUpload -and !$team.CanSubmit)
    }

    Reset-FakeTask
    $detail = Get-MaestroMoodleTaskDetail @connection @selection
    $visible = ConvertTo-Json -InputObject $detail -Depth 8
    Check 'detalle saneado y enlace canónico con el identificador del módulo' ($detail.Description -match 'Lee la guía\nTexto' -and
        $detail.Description -match 'Actividad ampliada' -and $detail.Description -notmatch '[<>]|secret\(' -and
        !$visible.Contains([FakeMoodleTaskHttp]::Token) -and !$visible.Contains('other.example.test') -and
        $detail.ActivityUrl -ceq 'https://moodle.example.test/campus/mod/assign/view.php?id=111' -and
        !$detail.IsTeam -and !$detail.TeamFilesAvailable -and $detail.SubmittedFiles.Count -eq 0)
    $valid = $detail.Attachments | Where-Object CanDownload
    $invalid = $detail.Attachments | Where-Object { !$_.CanDownload }
    Check 'nombre seguro y solo ruta del sitio' ($valid.Name -eq 'guia.pdf' -and $invalid.Name -notmatch '[\\/]' -and $script:fake.Downloads -eq 0)
    $download = @{ AttachmentId = $valid.Id; DestinationPath = $destination }
    $result = Save-MaestroMoodleTaskAttachment @connection @selection @download
    Check 'descarga al destino elegido' ($result.Path -eq $destination -and [IO.File]::ReadAllText($destination) -ceq 'PDF')
    Check 'descarga evita sobrescribir' ((Get-FixtureFailure { Save-MaestroMoodleTaskAttachment @connection @selection @download }) -eq 'FileWrite' -and
        [IO.File]::ReadAllText($destination) -ceq 'PDF')
    foreach ($scenario in @('redirect', 'download-denied', 'no-download')) {
        Reset-FakeTask $scenario
        $download.DestinationPath = Join-Path $fixture "$scenario.pdf"
        $expected = @{ redirect = 'Redirect'; 'download-denied' = 'PermissionDenied'; 'no-download' = 'Unavailable' }[$scenario]
        Check "descarga rechazada $scenario" ((Get-FixtureFailure { Save-MaestroMoodleTaskAttachment @connection @selection @download }) -eq $expected -and
            ![IO.File]::Exists($download.DestinationPath))
    }
    Reset-FakeTask
    $download.AttachmentId = $invalid.Id
    Check 'adjunto externo nunca solicitado' ((Get-FixtureFailure { Save-MaestroMoodleTaskAttachment @connection @selection @download }) -eq 'Unavailable' -and
        $script:fake.Downloads -eq 0)

    foreach ($scenario in @('team-download', 'individual-download')) {
        Reset-FakeTask $scenario
        $script:fake.State = 'submitted'
        $detail = Get-MaestroMoodleTaskDetail @connection @selection
        $teamDownload = $scenario -eq 'team-download'
        $file = $detail.SubmittedFiles[-1]
        $download = @{ AttachmentId = $file.Id; DestinationPath = Join-Path $fixture "$scenario.pdf"; FromSubmission = $true }
        $result = Save-MaestroMoodleTaskAttachment @connection @selection @download
        $expected = if ($teamDownload) { 'PDF' } else { 'TXT' }
        Check "la descarga de la entrega guarda solo el archivo elegido ($scenario)" (
            $detail.IsTeam -eq $teamDownload -and $detail.SubmittedFiles.Count -eq (1 + [int]$teamDownload) -and
            (!$teamDownload -or $detail.Attachments.Count -eq 0) -and $file.CanDownload -and
            $result.Path -ceq $download.DestinationPath -and [IO.File]::ReadAllText($result.Path) -ceq $expected -and
            $script:fake.SubmissionDownloads -eq 1 -and $script:fake.Downloads -eq 0 -and
            (ConvertTo-Json $detail -Depth 6) -notmatch 'fakeToken42|pluginfile\.php')
        Check 'la descarga de la entrega no sobrescribe' (
            (Get-FixtureFailure { Save-MaestroMoodleTaskAttachment @connection @selection @download }) -eq 'FileWrite' -and
            [IO.File]::ReadAllText($result.Path) -ceq $expected)
    }
    $download.DestinationPath = Join-Path $fixture 'otra-tarea.pdf'
    Check 'el identificador de otro detalle no autoriza el archivo ni cruza tipos de descarga' (
        (Get-FixtureFailure { Save-MaestroMoodleTaskAttachment @connection -CourseId 7 -TaskId 12 @download }) -eq 'InvalidSelection' -and
        (Get-FixtureFailure { Save-MaestroMoodleTaskAttachment @connection @selection -AttachmentId $file.Id -DestinationPath $download.DestinationPath }) -eq 'InvalidSelection' -and
        $script:fake.SubmissionDownloads -eq 2 -and ![IO.File]::Exists($download.DestinationPath))
    $script:fake.State = 'draft'
    Check 'una entrega que dejó de estar enviada se vuelve a verificar' (
        (Get-FixtureFailure { Save-MaestroMoodleTaskAttachment @connection @selection @download }) -eq 'InvalidSelection' -and
        $script:fake.SubmissionDownloads -eq 2 -and ![IO.File]::Exists($download.DestinationPath))

    foreach ($mode in @('missing', 'disabled', 'external', 'other-root', 'other-item', 'denied', 'redirect')) {
        Reset-FakeTask 'team-download'
        $script:fake.State = 'submitted'
        $script:fake.SubmissionDownloadMode = $mode
        $detail = Get-MaestroMoodleTaskDetail @connection @selection
        $file = $detail.SubmittedFiles[0]
        $download.AttachmentId = $file.Id
        $expected = if ($mode -eq 'denied') { 'PermissionDenied' } elseif ($mode -eq 'redirect') { 'Redirect' } else { 'Unavailable' }
        Check "descarga de la entrega bloqueada sin guardar ($mode)" (
            $file.Name -eq 'informe.txt' -and $detail.ActivityUrl -like 'https://moodle.example.test/campus/mod/assign/view.php*' -and
            $file.CanDownload -eq ($expected -ne 'Unavailable') -and
            (Get-FixtureFailure { Save-MaestroMoodleTaskAttachment @connection @selection @download }) -eq $expected -and
            $script:fake.SubmissionDownloads -eq [int]$file.CanDownload -and !$script:fake.Downloads -and
            ![IO.File]::Exists($download.DestinationPath))
    }
    foreach ($scenario in @('invalid-cmid', 'wrong-course')) {
        Reset-FakeTask $scenario
        Check "catálogo con datos de actividad inválidos no produce un enlace ($scenario)" (!(Get-MaestroMoodleTaskDetail @connection @selection).ActivityUrl)
    }

    $upload = @{ Action = 'SaveFile'; LiteralPath = $source }
    $confirm = {
        param($Prompt)
        if ($Prompt.TaskId -ne 11 -or $Prompt.CourseId -ne 7 -or $Prompt.Files.Count -ne 1 -or
            $Prompt.Files[0].Name -cne 'informe.txt' -or $Prompt.Files[0].Size -ne 12 -or
            $Prompt.IsFinal -ne ($Prompt.Kind -ne 'SaveDraft')) { return $false }
        $script:fake.Confirmed = $true
        return $true
    }
    Check 'confirmación obligatoria' ((Get-FixtureFailure { Invoke-MaestroMoodleTaskSubmission @connection @selection @upload }) -eq 'ConfirmationRequired')
    Check 'cancelación sin subida ni entrega' ((Get-FixtureFailure {
        Invoke-MaestroMoodleTaskSubmission @connection @selection @upload -ConfirmAction { $false }
    }) -eq 'Cancelled' -and !$script:fake.Uploads -and !$script:fake.Saves)
    Check 'archivo inexistente' ((Get-FixtureFailure {
        Invoke-MaestroMoodleTaskSubmission @connection @selection -Action SaveFile -LiteralPath ($source + '.missing') -ConfirmAction $confirm
    }) -eq 'InvalidFile' -and !$script:fake.Uploads)

    $draft = Invoke-MaestroMoodleTaskSubmission @connection @selection @upload -ConfirmAction $confirm
    Check 'guardar borrador verificado' ($draft.State -eq 'Draft' -and $draft.CanSubmit -and $draft.SubmittedFiles[0].Name -eq 'informe.txt' -and
        $script:fake.Uploads -eq 1 -and $script:fake.Saves -eq 1 -and !$script:fake.Submits)
    Check 'borrador existente queda protegido' ((Get-FixtureFailure {
        Invoke-MaestroMoodleTaskSubmission @connection @selection @upload -ConfirmAction $confirm
    }) -eq 'Unavailable' -and $script:fake.Uploads -eq 1)
    $script:fake.Confirmed = $false
    $script:fake.StatementAccepted = $true
    $script:fake.Scenario = 'no-final'
    Check 'función final ausente' ((Get-FixtureFailure {
        Invoke-MaestroMoodleTaskSubmission @connection @selection -Action SubmitDraft -ConfirmAction $confirm
    }) -eq 'Unavailable' -and !$script:fake.Submits)
    $script:fake.Scenario = ''
    Check 'cancelar el envío final preserva el borrador' ((Get-FixtureFailure {
        Invoke-MaestroMoodleTaskSubmission @connection @selection -Action SubmitDraft -ConfirmAction { $false }
    }) -eq 'Cancelled' -and $script:fake.State -eq 'draft' -and !$script:fake.Submits)
    $final = Invoke-MaestroMoodleTaskSubmission @connection @selection -Action SubmitDraft -ConfirmAction {
        param($Prompt)
        if ($Prompt.Kind -ne 'SubmitDraft' -or !$Prompt.IsFinal -or !$Prompt.StatementRequired -or
            $Prompt.Statement -ne 'Declaro autoría.' -or $Prompt.Files[0].Name -ne 'informe.txt') { return $false }
        & $confirm $Prompt
    }
    Check 'envío final con declaración verificado' ($final.State -eq 'Submitted' -and $script:fake.Submits -eq 1)

    Reset-FakeTask 'changed-final-file'
    $script:fake.State = 'draft'
    Check 'estado final con otro archivo queda sin verificar' ((Get-FixtureFailure {
        Invoke-MaestroMoodleTaskSubmission @connection @selection -Action SubmitDraft -ConfirmAction $confirm
    }) -eq 'Unverified' -and $script:fake.Submits -eq 1)
    foreach ($scenario in @('closed', 'invalid-submit')) {
        Reset-FakeTask $scenario
        $script:fake.State = 'draft'
        Check "borrador sin permiso final $scenario" ((Get-FixtureFailure {
            Invoke-MaestroMoodleTaskSubmission @connection @selection -Action SubmitDraft -ConfirmAction $confirm
        }) -eq 'Unavailable' -and !$script:fake.Submits -and !$script:fake.Confirmed)
    }

    Reset-FakeTask
    $script:fake.Drafts = $false
    $final = Invoke-MaestroMoodleTaskSubmission @connection @selection @upload -ConfirmAction {
        param($Prompt)
        if ($Prompt.Kind -ne 'SubmitFile' -or !$Prompt.IsFinal) { return $false }
        & $confirm $Prompt
    }
    Check 'guardar sin borradores exige confirmación final' ($final.State -eq 'Submitted' -and $script:fake.Saves -eq 1 -and !$script:fake.Submits)

    Reset-FakeTask 'save-denied'
    $failure = try { $null = Invoke-MaestroMoodleTaskSubmission @connection @selection @upload -ConfirmAction $confirm }
        catch { $_.Exception }
    Check 'guardado denegado conserva el motivo seguro tras verificar el estado' (
        $failure -and $failure.Data['MoodleCode'] -eq 'PermissionDenied' -and
        $failure.Message -match 'permisos del servicio' -and !$failure.Message.Contains([FakeMoodleTaskHttp]::Token) -and
        $script:fake.Saves -eq 1 -and $script:fake.State -eq 'new')

    foreach ($case in @(
        @{ Scenario = 'team'; Message = 'Editar entrega' }
        @{ Scenario = 'unknown-team'; Message = 'si la entrega es individual o en equipo' }
        @{ Scenario = 'no-file'; Message = 'entrega por archivos' }
        @{ Scenario = 'invalid-file-limit'; Message = 'límite de archivos' }
        @{ Scenario = 'mixed-plugins'; Message = 'otros tipos de entrega' }
        @{ Scenario = 'unknown-drafts'; Message = 'si la tarea usa borradores' }
    )) {
        Reset-FakeTask $case.Scenario
        $script:fake.Drafts = $false
        $blocked = Get-MaestroMoodleTaskDetail @connection @selection
        $failure = try { $null = Invoke-MaestroMoodleTaskSubmission @connection @selection @upload -ConfirmAction $confirm }
            catch { $_.Exception }
        Check "configuración bloqueada con motivo específico ($($case.Scenario))" (
            $blocked.State -eq 'Pending' -and !$blocked.CanUpload -and !$blocked.CanSubmit -and
            $blocked.UploadMessage.Contains($case.Message) -and $blocked.SubmitMessage -eq $blocked.UploadMessage -and
            $failure.Data['MoodleCode'] -eq 'Unavailable' -and $failure.Message -eq $blocked.UploadMessage -and
            !$script:fake.Confirmed -and !$script:fake.Uploads -and !$script:fake.Saves -and !$script:fake.Submits
        ) $blocked.UploadMessage
    }

    foreach ($scenario in @('no-upload', 'no-save', 'no-site-info', 'denied', 'closed', 'invalid-edit', 'expired',
            'file-rejected', 'save-warning', 'concurrent', 'uncertain', 'response-lost')) {
        Reset-FakeTask $scenario
        $expected = @{
            'no-upload' = 'Unavailable'; 'no-save' = 'Unavailable'; 'no-site-info' = 'Unavailable'
            denied = 'PermissionDenied'; closed = 'Unavailable'; 'invalid-edit' = 'Unavailable'
            expired = 'SessionExpired'; 'file-rejected' = 'FileRejected'; 'save-warning' = 'Rejected'
            concurrent = 'Conflict'; uncertain = 'Unverified'; 'response-lost' = 'Success'
        }[$scenario]
        $actual = Get-FixtureFailure { Invoke-MaestroMoodleTaskSubmission @connection @selection @upload -ConfirmAction $confirm }
        $expectedSaves = [int]($scenario -in @('save-warning', 'uncertain', 'response-lost'))
        $expectedUploads = [int]($expectedSaves -or $scenario -in @('file-rejected', 'concurrent'))
        Check "transición $scenario" ($actual -eq $expected -and $script:fake.Uploads -eq $expectedUploads -and
            $script:fake.Saves -eq $expectedSaves -and !$script:fake.Submits) "$actual, se esperaba $expected"
    }
}
finally {
    $token.Dispose()
    Remove-TestDirectory $fixture
}
Complete-Tests
