using System;
using System.IO;
using System.Net;
using System.Net.Http;
using System.Net.Http.Headers;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using System.Web;

public sealed class FakeMoodleTaskHttp : HttpMessageHandler
{
    private const string Root = "https://moodle.example.test/campus/";
    public const string Token = "fakeToken42";
    public const string OtherToken = "fakeToken43";
    public string State = "new";
    public string Scenario = "";
    public string AttendanceScenario = "";
    public string SubmissionDownloadMode = "";
    public int Uploads, Downloads, Saves, Submits, StatusReads;
    public int SubmissionDownloads;
    public bool Drafts = true;
    public bool Confirmed, StatementAccepted;
    private string uploadedName = "informe.txt";

    protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken)
    {
        if (request.Method != HttpMethod.Post || request.RequestUri.Query != "" ||
            request.Headers.Authorization != null || request.Headers.Contains("Cookie"))
            throw new InvalidOperationException("Unexpected HTTP envelope.");

        string url = request.RequestUri.AbsoluteUri;
        if (url == Root + "webservice/upload.php")
        {
            Uploads++;
            if (!Confirmed) throw new InvalidOperationException("Upload without authorization.");
            string body = await request.Content.ReadAsStringAsync();
            if (!body.Contains(Token) || !body.Contains("file_1") ||
                !body.Contains("informe.txt") || !body.Contains("fixture work"))
                throw new InvalidOperationException("Unexpected upload.");
            if (Scenario == "file-rejected") return Json("[{\"errortype\":\"fileoversized\"}]");
            if (Scenario == "concurrent") State = "draft";
            return Json("[{\"component\":\"user\",\"filearea\":\"draft\",\"filename\":\"" + uploadedName +
                "\",\"filepath\":\"/\",\"itemid\":723}]");
        }

        var fields = HttpUtility.ParseQueryString(await request.Content.ReadAsStringAsync());
        if (url == Root + "webservice/pluginfile.php")
        {
            string path = fields["file"];
            bool delivered = path == "/15/assignsubmission_file/submission_files/214/informe.txt" ||
                path == "/15/assignsubmission_file/submission_files/214/equipo/diagrama.pdf" ||
                path == "/15/assignsubmission_file/submission_files/215/informe.txt";
            if (delivered) SubmissionDownloads++; else Downloads++;
            if (fields["token"] != Token || (!delivered && path != "/15/mod_assign/introattachment/0/guia.pdf"))
                throw new InvalidOperationException("Unexpected attachment request.");
            if (Scenario == "redirect" || SubmissionDownloadMode == "redirect") {
                var redirect = new HttpResponseMessage(HttpStatusCode.TemporaryRedirect);
                redirect.Headers.Location = new Uri("https://other.example.test/" + Token);
                return redirect;
            }
            if (Scenario == "download-denied" || SubmissionDownloadMode == "denied") return Json("{\"errorcode\":\"accessexception\",\"message\":\"" + Token + "\"}");
            var response = new HttpResponseMessage(HttpStatusCode.OK);
            response.Content = new ByteArrayContent(Encoding.ASCII.GetBytes(delivered && path.EndsWith("informe.txt") ? "TXT" : "PDF"));
            response.Content.Headers.ContentType = new MediaTypeHeaderValue("application/pdf");
            response.Content.Headers.ContentDisposition = new ContentDispositionHeaderValue("attachment");
            response.Content.Headers.ContentDisposition.FileName = "../../ignore-me.pdf";
            return response;
        }

        if (url != Root + "webservice/rest/server.php" || fields["wstoken"] != (AttendanceScenario == "no-courses" ? OtherToken : Token) || fields["moodlewsrestformat"] != "json")
            throw new InvalidOperationException("Unexpected Moodle site.");
        const string attendancePrefix = "direct-attendance-mobile-";
        string attendance = Scenario.StartsWith(attendancePrefix) ? Scenario.Substring(attendancePrefix.Length) : AttendanceScenario;
        bool attendanceRead = fields["wsfunction"] == "core_enrol_get_users_courses" ||
            fields["wsfunction"] == "core_course_get_contents" || fields["wsfunction"] == "tool_mobile_get_content";
        if (Scenario.StartsWith("direct-attendance") && fields["wsfunction"] != "core_webservice_get_site_info" &&
            (!attendanceRead || attendance == ""))
            throw new InvalidOperationException("Unexpected attendance request.");
        if (Scenario.StartsWith("direct") && !attendanceRead && fields["userid"] != null)
            throw new InvalidOperationException("Direct commands must use the authenticated account.");
        switch (fields["wsfunction"])
        {
            case "core_webservice_get_site_info":
                if (Scenario == "expired") return Json("{\"errorcode\":\"invalidtoken\",\"message\":\"" + Token + "\"}");
                if (Scenario == "expired-debug") return Json("{\"errorcode\":\"accessexception\",\"debuginfo\":\"Invalid token - token expired - " + Token + "\"}");
                if (Scenario == "no-site-info") return Json("{\"errorcode\":\"accessexception\"}");
                if (Scenario == "direct-attendance-unknown") return Json("{\"errorcode\":\"accessexception\"}");
                return Json("{\"siteurl\":\"" + (Scenario == "wrong-site" ? Root + "other" : Root.TrimEnd('/')) + "\",\"uploadfiles\":" +
                    (Scenario == "no-upload" ? "0" : "1") + ",\"downloadfiles\":" + (Scenario == "no-download" || SubmissionDownloadMode == "disabled" ? "0" : "1") +
                    ",\"functions\":[{\"name\":\"mod_assign_get_assignments\"}" +
                    (Scenario == "no-status" ? "" : ",{\"name\":\"mod_assign_get_submission_status\"}") +
                    (Scenario == "no-save" ? "" : ",{\"name\":\"mod_assign_save_submission\"}") +
                    (Scenario == "no-final" ? "" : ",{\"name\":\"mod_assign_submit_for_grading\"}") +
                    (Scenario == "direct-attendance-exposed" ? ", {\"name\":\"mod_attendance_get_sessions\"}" : "") +
                    (attendance == "" ? "" : ",{\"name\":\"core_enrol_get_users_courses\"},{\"name\":\"core_course_get_contents\"},{\"name\":\"tool_mobile_get_content\"}") +
                    "],\"userid\":" + (attendance == "no-courses" ? "43" : "42") + "}");
            case "core_enrol_get_users_courses":
                if (attendance == "no-courses" && fields["userid"] == "43") return Json("[]");
                if (attendance == "" || fields["userid"] != "42") throw new InvalidOperationException("Unexpected attendance user.");
                if (attendance == "many")
                {
                    var courses = new System.Collections.Generic.List<string>();
                    for (int attendanceId = 100; attendanceId < 124; attendanceId++)
                        courses.Add("{\"id\":" + attendanceId + ",\"fullname\":\"Curso | Código " + attendanceId + "\"}");
                    return Json("[" + string.Join(",", courses) + "]");
                }
                return Json("[{\"id\":7,\"fullname\":\"Curso &amp; equipo\"},{\"id\":8,\"fullname\":\"Curso sin asistencia\"}]");
            case "core_course_get_contents":
                int courseId;
                if (attendance == "" || !int.TryParse(fields["courseid"], out courseId) ||
                    (attendance == "many" ? courseId < 100 || courseId >= 124 : courseId != 7 && courseId != 8) ||
                    fields["options[0][name]"] != "modname" || fields["options[0][value]"] != "attendance" ||
                    fields["options[1][name]"] != "excludecontents" || fields["options[1][value]"] != "1")
                    throw new InvalidOperationException("Unexpected course contents request.");
                if (attendance == "many")
                {
                    if (courseId == 123) return Json("[]");
                    return Json("[{\"modules\":[" +
                        "{\"id\":99,\"modname\":\"attendance\",\"name\":\"Registro | Laboratorio\",\"uservisible\":1}," +
                        "{\"id\":100,\"modname\":\"attendance\",\"name\":\"Registro | Laboratorio\",\"uservisible\":1}," +
                        "{\"id\":101,\"modname\":\"attendance\",\"url\":\"https://elsewhere.example.test/mod/attendance/view.php?id=101\",\"name\":\"Registro práctico\",\"uservisible\":1}]}]");
                }
                if (attendance == "invalid-module")
                {
                    if (courseId == 8) return Json("{\"errorcode\":\"nopermissions\"}");
                    return Json("[{\"modules\":[" +
                        "{\"id\":\"99&userid=42\",\"name\":\"Consulta manipulada\",\"modname\":\"attendance\",\"uservisible\":1,\"url\":\"https://elsewhere.example.test/mod/attendance/view.php?id=99\"}," +
                        "{\"id\":0,\"name\":\"Módulo cero\",\"modname\":\"attendance\",\"uservisible\":1}," +
                        "{\"id\":[99],\"name\":\"Módulo no escalar\",\"modname\":\"attendance\",\"uservisible\":1}," +
                        "{\"id\":\"99#otro\",\"name\":\"Fragmento inválido\",\"modname\":\"attendance\",\"uservisible\":1}]}]");
                }
                return Json(fields["courseid"] == "8" ? "[]" : "[{\"modules\":[" +
                    "{\"id\":99,\"modname\":\"attendance\",\"name\":\"Registro\",\"uservisible\":1}," +
                    "{\"id\":98,\"modname\":\"attendance\",\"name\":\"Oculto\",\"uservisible\":0}]}]");
            case "tool_mobile_get_content":
                if (attendance == "" || fields["component"] != "mod_attendance" || fields["method"] != "mobile_view_activity" ||
                    fields["args[0][name]"] != "cmid" || fields["args[1][name]"] != "courseid" ||
                    (attendance == "many"
                        ? Array.IndexOf(new[] { "99", "100", "101" }, fields["args[0][value]"]) < 0 ||
                          !int.TryParse(fields["args[1][value]"], out courseId) || courseId < 100 || courseId >= 123
                        : fields["args[0][value]"] != "99" || fields["args[1][value]"] != "7") ||
                    fields["args[2][name]"] != "userid" || fields["args[2][value]"] != "42")
                    throw new InvalidOperationException("Unexpected mobile view request.");
                if (attendance == "denied") return Json("{\"errorcode\":\"nopermissions\"}");
                string rows = AttendanceRow("sessionscompleted", attendance == "zero" ? "0" : attendance == "invalid" ? "32" : "26");
                if (attendance != "missing") rows += AttendanceRow("sessionstotal", attendance == "zero" ? "0" : "31");
                return Json("{\"disabled\":false,\"templates\":[{\"id\":\"main\",\"html\":\"<ion-grid>" + rows + "</ion-grid>\"}],\"javascript\":\"" + Token + "\"}");
            case "mod_assign_get_assignments":
                if (fields["courseids[0]"] != null && fields["courseids[0]"] != "7") throw new InvalidOperationException("Unexpected course.");
                if (Scenario == "partial-empty") return Json("{\"warnings\":[{}],\"courses\":[]}");
                if (Scenario == "empty") return Json("{\"warnings\":[],\"courses\":[]}");
                return Json("{\"warnings\":[],\"courses\":[{\"id\":7,\"fullname\":\"Curso &amp; equipo\",\"assignments\":[" +
                    Assignment(11, "Tarea <b>uno</b>", 0) + "," + Assignment(12, "Tarea dos", 0) + "," +
                    Assignment(13, "Actividad presencial", 1) + "]}]}");
            case "mod_assign_get_submission_status":
                StatusReads++;
                if (fields["userid"] != null || fields["groupid"] != null)
                    throw new InvalidOperationException("Expected the current Moodle session's submission.");
                if (Scenario == "denied") return new HttpResponseMessage(HttpStatusCode.Forbidden);
                if (Scenario == "broken-status" || (Scenario == "uncertain" && Saves > 0)) return Json("{ X " + Token);
                if (Scenario == "no-attempt") return Json("{\"warnings\":[]}");
                string id = fields["assignid"];
                if (id != "11" && id != "12" && id != "13") throw new InvalidOperationException("Unexpected assignment.");
                if (Scenario == "direct-pending" && id == "12") return Json("{\"warnings\":[]}");
                string current = id == "12" ? "submitted" : State;
                bool downloadable = Scenario == "team-download" || Scenario == "individual-download";
                string item = id == "12" && downloadable ? "215" : "214";
                string sharedFile = Scenario == "team" ? ",{\"filename\":\"diagrama.pdf\",\"filesize\":21}" : "";
                string files = current == "new" ? "[]" :
                    "[{\"type\":\"file\",\"fileareas\":[{\"area\":\"submission_files\",\"files\":[{\"filename\":\"" +
                    uploadedName + "\",\"filesize\":12}" + sharedFile + "]}]}]";
                if (downloadable && current != "new") {
                    files = "[{\"type\":\"file\",\"fileareas\":[{\"area\":\"submission_files\",\"files\":[" +
                        SubmissionFile(item, "/", "informe.txt") + (Scenario == "team-download" && id == "11" ?
                        "," + SubmissionFile(item, "/equipo/", "diagrama.pdf") : "") + "]}]}]";
                }
                if (Scenario == "team-empty" || Scenario == "team-omitted")
                    files = "[{\"type\":\"file\",\"fileareas\":[{\"area\":\"submission_files\"" +
                        (Scenario == "team-empty" ? ",\"files\":[]" : "") + "}]}]";
                string submissionKey = Scenario.StartsWith("team") && Scenario != "team-no-record" ? "teamsubmission" : "submission";
                bool open = Scenario != "closed";
                string enabled = Scenario == "boolean-status" ? "true" : "1";
                string canEdit = Scenario == "invalid-edit" ? "\"1\"" : open && Scenario != "team-download" ? enabled : "0";
                string canSubmit = Scenario == "invalid-submit" ? "2" : open && current == "draft" ? enabled : "0";
                return Json("{\"warnings\":[],\"lastattempt\":{\"submissionsenabled\":" + enabled +
                    ",\"caneditowner\":" + canEdit + ",\"cansubmit\":" + canSubmit + "," +
                    "\"extensionduedate\":1900000000,\"" + submissionKey + "\":{\"id\":" + item + ",\"status\":\"" + current +
                    "\",\"attemptnumber\":0,\"timemodified\":1700000000,\"plugins\":" + files +
                    "}},\"assignmentdata\":{\"activity\":\"<div>Actividad ampliada</div>\"}}");
            case "mod_assign_save_submission":
                Saves++;
                if (!Confirmed || fields["assignmentid"] != "11" || fields["plugindata[files_filemanager]"] != "723")
                    throw new InvalidOperationException("Unexpected save.");
                if (Scenario == "save-denied") return Json("{\"errorcode\":\"nopermissions\",\"message\":\"" + Token + "\"}");
                if (Scenario == "save-warning") return Json("[{\"warningcode\":\"couldnotsavesubmission\",\"message\":\"" + Token + "\"}]");
                State = Drafts ? "draft" : "submitted";
                if (Scenario == "response-lost") throw new HttpRequestException(Token);
                return Json("[]");
            case "mod_assign_submit_for_grading":
                Submits++;
                if (!Confirmed || fields["assignmentid"] != "11" || fields["acceptsubmissionstatement"] != (StatementAccepted ? "1" : "0"))
                    throw new InvalidOperationException("Unexpected final submission.");
                State = "submitted";
                if (Scenario == "changed-final-file") uploadedName = "otro.txt";
                return Json("[]");
            default:
                throw new InvalidOperationException("Unexpected Moodle function.");
        }
    }

    private string Assignment(int id, string name, int noSubmissions)
    {
        string cmid = Scenario == "invalid-cmid" ? "\"2&token=" + Token + "\"" : (id + 100).ToString();
        string team = Scenario.StartsWith("team") ? "1" : Scenario == "unknown-team" ? "null" : "0";
        string drafts = Scenario == "unknown-drafts" ? "null" : Drafts ? "1" : "0";
        string fileLimit = Scenario == "invalid-file-limit" ? "0" : "10";
        string fileConfig = Scenario == "no-file" ? "" :
            "{\"subtype\":\"assignsubmission\",\"plugin\":\"file\",\"name\":\"maxfilesubmissions\",\"value\":\"" + fileLimit + "\"},";
        string textConfig = Scenario == "mixed-plugins" ?
            "{\"subtype\":\"assignsubmission\",\"plugin\":\"onlinetext\",\"name\":\"enabled\",\"value\":\"1\"}," : "";
        return "{\"id\":" + id + ",\"course\":" + (Scenario == "wrong-course" ? "8" : "7") +
            ",\"cmid\":" + cmid + ",\"url\":\"https://other.example.test/?token=" + Token +
            "\",\"name\":\"" + name + "\",\"duedate\":" + (id == 11 ? "1800000000" : "0") +
            ",\"nosubmissions\":" + noSubmissions + ",\"teamsubmission\":" + team +
            ",\"requiresubmissionstatement\":" + (StatementAccepted ? "1" : "0") +
            ",\"submissiondrafts\":" + drafts + ",\"submissionstatement\":\"<p>Declaro autoría.</p>\"" +
            ",\"intro\":\"<p>Lee la guía</p><script>secret()</script><b>Texto</b> https://test.invalid/?token=" + Token +
            " &lt;x&gt; " + Token + "\",\"configs\":[" + fileConfig + textConfig +
            "{\"subtype\":\"assignsubmission\",\"plugin\":\"comments\",\"name\":\"enabled\",\"value\":\"1\"}]," +
            (Scenario == "team-download" ? "\"introattachments\":[]}" : "\"introattachments\":[{\"filename\":\"guia.pdf\",\"filesize\":3,\"fileurl\":\"" + Root +
            "webservice/pluginfile.php/15/mod_assign/introattachment/0/guia.pdf?token=" + Token + "\"}," +
            "{\"filename\":\"../CON\",\"filesize\":3,\"fileurl\":\"https://other.example.test/campus/pluginfile.php/15/mod_assign/intro/foreign.pdf\"}]}");
    }

    private string SubmissionFile(string item, string folder, string filename)
    {
        string root = SubmissionDownloadMode == "external" ? "https://other.example.test/campus/" :
            SubmissionDownloadMode == "other-root" ? "https://moodle.example.test/otro/" : Root;
        string path = "/15/assignsubmission_file/submission_files/" + (SubmissionDownloadMode == "other-item" ? "500" : item) + folder + filename;
        string url = folder == "/" ? root + "webservice/pluginfile.php" + path + "?token=" + Token :
            root + "pluginfile.php?file=" + HttpUtility.UrlEncode(path) + "&token=" + Token;
        return "{\"filename\":\"" + filename + "\",\"filepath\":\"" + folder + "\",\"filesize\":3" +
            (SubmissionDownloadMode == "missing" ? "" : ",\"fileurl\":\"" + url + "\"") + "}";
    }

    private static string AttendanceRow(string key, string value)
    {
        return "<ion-row><ion-col>{{ 'plugin.mod_attendance." + key + "' | translate }}</ion-col><ion-col> " + value + " </ion-col></ion-row>";
    }

    private static HttpResponseMessage Json(string body)
    {
        return new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent(body, Encoding.UTF8, "application/json") };
    }
}
