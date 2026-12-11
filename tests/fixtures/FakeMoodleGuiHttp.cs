using System;
using System.Net;
using System.Net.Http;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using System.Web;

public sealed class FakeMoodleGuiHttp : HttpMessageHandler
{
    public static readonly string Token = "fixture+&" + Guid.NewGuid().ToString("N");
    public static readonly string Password = " contraseña+&" + Guid.NewGuid().ToString("N") + " ";
    public static readonly string PrivateToken = "private+&" + Guid.NewGuid().ToString("N");
    public const string Site = "https://moodle.example.test/campus/";
    public const string Endpoint = Site + "webservice/rest/server.php";
    public const string Username = "alumno-fixture";
    public string Scenario = "success";
    public int Requests;
    public int PasswordPosts;
    public int RestRequests;

    protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken)
    {
        Requests++;
        string body = await request.Content.ReadAsStringAsync();
        if (request.Method != HttpMethod.Post || request.Headers.Authorization != null || request.Headers.Contains("Cookie"))
            throw new InvalidOperationException("Unexpected Moodle request.");

        if (request.RequestUri.AbsoluteUri == Site + "lib/ajax/service-nologin.php?info=tool_mobile_get_public_config")
        {
            if (Requests != 1 || request.Content.Headers.ContentType.MediaType != "application/json" ||
                body != @"[{""index"":0,""methodname"":""tool_mobile_get_public_config"",""args"":{}}]")
                throw new InvalidOperationException("Unexpected public configuration request.");
            if (Scenario == "config-redirect") return Redirect();
            int login = Scenario == "sso" ? 2 : Scenario == "embedded" ? 3 : 1;
            int mobile = Scenario == "disabled" ? 0 : 1;
            int showLogin = Scenario == "hidden-login" ? 0 : 1;
            string root = Scenario == "canonical-mismatch" ? "https://other.example.test/campus" : Site.TrimEnd('/');
            return Json(200, @"[{""error"":false,""data"":{""httpswwwroot"":""" + root +
                @""",""enablewebservices"":1,""enablemobilewebservice"":" + mobile + @",""typeoflogin"":" + login +
                @",""showloginform"":" + showLogin + @"}}]");
        }

        var form = HttpUtility.ParseQueryString(body);
        if (request.RequestUri.AbsoluteUri == Site + "login/token.php")
        {
            PasswordPosts++;
            if (Requests != 2 || request.Content.Headers.ContentType.MediaType != "application/x-www-form-urlencoded" ||
                form.Count != 3 || form["service"] != "moodle_mobile_app" ||
                form["username"] != Username || form["password"] != Password)
                throw new InvalidOperationException("Unexpected mobile login request.");
            if (Scenario == "login-redirect") return Redirect();
            if (Scenario == "login-error") throw new HttpRequestException("Sensitive diagnostic " + Password);
            if (Scenario == "invalidlogin")
                return Json(200, @"{""errorcode"":""invalidlogin"",""error"":""" + Password + @"""}");
            if (Scenario == "denied")
                return Json(403, @"{""errorcode"":""usernotconfirmed"",""error"":""" + Password + @"""}");
            if (Scenario == "invalid-response")
                return Json(200, @"{""token"":null,""error"":""" + Password + @"""}");
            return Json(200, @"{""token"":""" + Token + @""",""privatetoken"":""" + PrivateToken + @"""}");
        }

        // Servicio de tareas: site_info y catálogo (también filtrado por curso para el detalle). Sin consulta de estado:
        // la GUI debe mostrar el estado como no verificado, nunca inventarlo.
        string function = form["wsfunction"];
        if (request.RequestUri.AbsoluteUri != Endpoint || form["wstoken"] != Token || form["moodlewsrestformat"] != "json" ||
            (function != "core_webservice_get_site_info" && function != "mod_assign_get_assignments") ||
            (form["courseids[0]"] != null && form["courseids[0]"] != "7"))
            throw new InvalidOperationException("Unexpected Moodle request.");
        RestRequests++;

        await Task.Delay(150, cancellationToken);
        if (Scenario == "error")
            throw new HttpRequestException("Sensitive Moodle diagnostic " + Token);

        if (Scenario == "redirect") return Redirect();
        if (function == "core_webservice_get_site_info")
            return Json(200, @"{""siteurl"":""" + Site.TrimEnd('/') + @""",""uploadfiles"":0,""downloadfiles"":0,""functions"":[{""name"":""mod_assign_get_assignments""}]}");

        string today = new DateTimeOffset(new DateTime(2026, 4, 21, 16, 0, 0)).ToUnixTimeSeconds().ToString();
        string tomorrow = new DateTimeOffset(new DateTime(2026, 4, 22, 17, 0, 0)).ToUnixTimeSeconds().ToString();
        string json = Scenario == "empty" ? @"{""courses"":[],""warnings"":[]}" : @"{""warnings"":[], ""courses"":[
            {""id"":7,""fullname"":""Redes " + Token + @""",""assignments"":[
                {""id"":21,""name"":""Informe " + WebUtility.UrlEncode(Token) + @""",""duedate"":" + tomorrow + @"},
                {""id"":22,""name"":""Práctica" + (Scenario == "mobile" ? " " + WebUtility.UrlEncode(Password) + " " + PrivateToken : "") +
                @""",""duedate"":" + today + @"},
                {""id"":23,""name"":""Actividad sin fecha"",""duedate"":0},
                {""id"":24,""name"":""Actividad anterior"",""duedate"":1709258527}]}]}";
        return Json(200, json);
    }

    private static HttpResponseMessage Redirect()
    {
        var redirect = new HttpResponseMessage(HttpStatusCode.TemporaryRedirect);
        redirect.Headers.Location = new Uri("https://redirect.example.test/");
        return redirect;
    }

    private static HttpResponseMessage Json(int status, string json)
    {
        return new HttpResponseMessage((HttpStatusCode)status)
        {
            Content = new StringContent(json, Encoding.UTF8, "application/json")
        };
    }
}
