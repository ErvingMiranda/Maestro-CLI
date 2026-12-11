function ConvertFrom-MaestroMoodleAttendanceSummary($Response) {
    if ($Response -isnot [Collections.IDictionary] -or $Response['templates'] -isnot [array] -or
        (ConvertFrom-MaestroMoodleTaskFlag $Response['disabled']) -eq $true) { return }

    $counts = @{}
    foreach ($template in $Response['templates']) {
        if ($template -isnot [Collections.IDictionary] -or $template['html'] -isnot [string]) { continue }
        # La vista móvil usa claves de traducción estables. Solo se leen las dos filas del resumen.
        $html = $template['html'] -replace '(?is)<!--.*?(?:-->|$)|<script\b[^>]*>.*?(?:</script\s*>|$)', ''
        foreach ($row in [regex]::Matches($html, '(?s)<ion-row\b[^>]*>(.*?)</ion-row>')) {
            $columns = [regex]::Matches($row.Groups[1].Value, '(?s)<ion-col\b[^>]*>(.*?)</ion-col>')
            if ($columns.Count -ne 2 -or $columns[0].Groups[1].Value -cnotmatch 'plugin\.mod_attendance\.(sessionscompleted|sessionstotal)\b') { continue }
            $key = $Matches[1]
            $value = [Net.WebUtility]::HtmlDecode(($columns[1].Groups[1].Value -replace '<[^>]*>', '')).Trim()
            if ($counts.ContainsKey($key) -or $value -cnotmatch '\A[0-9]{1,9}\z') { return }
            $counts[$key] = [int]$value
        }
    }
    if ($counts.Count -eq 2 -and $counts.sessionscompleted -le $counts.sessionstotal) { return $counts }
}

function Read-MaestroMoodleAttendance($Connection, $Service) {
    try {
        if ([string]$service.UserId -cnotmatch '\A[1-9][0-9]{0,9}\z' -or
            @('core_enrol_get_users_courses', 'core_course_get_contents', 'tool_mobile_get_content' |
                Where-Object { $_ -cnotin $service.Functions }).Count) { return }

        $courses = Invoke-MaestroMoodleTaskRest $connection 'core_enrol_get_users_courses' @{ userid = $service.UserId }
        if ($courses -isnot [array]) { return }
        $summaries = @(foreach ($course in $courses) {
            if ($course -isnot [Collections.IDictionary] -or [string]$course['id'] -cnotmatch '\A[1-9][0-9]{0,9}\z' -or
                $course['fullname'] -isnot [string]) { [pscustomobject]@{ Id = $null }; continue }
            $summary = [pscustomobject]@{
                Id = $course['id']
                Name = ConvertTo-MaestroMoodleDisplayText $connection $course['fullname']
                Available = $false
                Activities = @()
            }
            try {
                $sections = Invoke-MaestroMoodleTaskRest $connection 'core_course_get_contents' @{
                    courseid = $course['id']; 'options[0][name]' = 'modname'; 'options[0][value]' = 'attendance'
                    'options[1][name]' = 'excludecontents'; 'options[1][value]' = '1'
                }
            }
            catch {
                $code = $_.Exception.Data['MoodleCode']
                if (!$code -or $code -in @('SessionExpired', 'Redirect')) { throw }
                $sections = $null
            }
            if ($sections -isnot [array]) { $summary; continue }
            $summary.Available = $true
            $summary.Activities = @(foreach ($section in $sections) {
                if ($section -isnot [Collections.IDictionary] -or $section['modules'] -isnot [array]) { continue }
                foreach ($module in $section['modules']) {
                    if ($module -isnot [Collections.IDictionary] -or $module['modname'] -cne 'attendance' -or
                        (ConvertFrom-MaestroMoodleTaskFlag $module['uservisible']) -eq $false) { continue }
                    $name = ConvertTo-MaestroMoodleDisplayText $connection $module['name']
                    $counts = $null
                    $moduleId = $module['id']
                    $studentUrl = $null
                    if (($moduleId -is [int] -or $moduleId -is [long] -or $moduleId -is [string]) -and
                        [string]$moduleId -cmatch '\A[1-9][0-9]{0,9}\z') {
                        $studentUrl = [uri]::new($connection.Site, "mod/attendance/view.php?id=$moduleId").AbsoluteUri
                        try {
                            $response = Invoke-MaestroMoodleTaskRest $connection 'tool_mobile_get_content' @{
                                component = 'mod_attendance'; method = 'mobile_view_activity'
                                'args[0][name]' = 'cmid'; 'args[0][value]' = $module['id']
                                'args[1][name]' = 'courseid'; 'args[1][value]' = $course['id']
                                'args[2][name]' = 'userid'; 'args[2][value]' = $service.UserId
                            }
                            $counts = ConvertFrom-MaestroMoodleAttendanceSummary $response
                        }
                        catch {
                            $code = $_.Exception.Data['MoodleCode']
                            if (!$code -or $code -in @('SessionExpired', 'Redirect')) { throw }
                        }
                    }
                    [pscustomobject]@{
                        Name = $name
                        StudentUrl = $studentUrl
                        Registered = $counts.sessionscompleted
                        Scheduled = $counts.sessionstotal
                    }
                }
            })
            $summary
        })
        return $summaries
    }
    catch {
        $code = $_.Exception.Data['MoodleCode']
        if (!$code -or $code -in @('SessionExpired', 'Redirect', 'SiteMismatch')) { throw }
    }
}

function Format-MaestroMoodleAttendance([object[]]$Courses) {
    $unavailable = 'Asistencia no disponible mediante la conexión actual.'
    $lines = @(foreach ($course in $Courses) {
        if (!$course.Id) { $unavailable; continue }
        if (!$course.Available) { "$($course.Name) | $unavailable"; continue }
        foreach ($activity in $course.Activities) {
            if ($null -eq $activity.Registered) { "$($course.Name) | $($activity.Name) | $unavailable" }
            else {
                "$($course.Name) | $($activity.Name) | Sesiones registradas por el docente: $($activity.Registered) | Total programado: $($activity.Scheduled)"
            }
        }
    })
    if ($lines.Count) { $lines } else { $unavailable }
    'Faltas y estados por fecha: no disponibles.'
}
