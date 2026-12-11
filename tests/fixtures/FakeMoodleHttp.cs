using System;
using System.Collections.Specialized;
using System.IO;
using System.Net;
using System.Net.Http;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using System.Web;

public sealed class FakeMoodleHttp : HttpMessageHandler
{
    private const string Token = "solo-fixture+&70";
    private int requests;

    protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken)
    {
        if (++requests != 1 || request.Method != HttpMethod.Post ||
            request.RequestUri.AbsoluteUri != "https://moodle.example.test/campus/webservice/rest/server.php" ||
            request.Headers.Authorization != null || request.Headers.Contains("Cookie") ||
            request.Content.Headers.ContentType.MediaType != "application/x-www-form-urlencoded")
            throw new InvalidOperationException("Unexpected Moodle HTTP request.");

        NameValueCollection fields = HttpUtility.ParseQueryString(await request.Content.ReadAsStringAsync());
        if (fields.Count != 3 || fields["wstoken"] != Token ||
            fields["wsfunction"] != "mod_assign_get_assignments" || fields["moodlewsrestformat"] != "json")
            throw new InvalidOperationException("Unexpected Moodle form.");

        switch (Path.GetFileName(Directory.GetCurrentDirectory()))
        {
            case "agenda":
                return Response(200, @"{""warnings"":[],""courses"":[
                    {""id"":2,""fullname"":""Sin actividades"",""assignments"":[]},
                    {""id"":1,""fullname"":""B Redes"",""assignments"":[
                        {""name"":""Sin vencimiento"",""duedate"":0},
                        {""name"":""Despues"",""duedate"":1709258527},
                        {""name"":""Fecha posterior a 2038"",""duedate"":2147483648},
                        {""name"":""Reflejado " + Token + " " + WebUtility.UrlEncode(Token) + @"\u001b[B"",""duedate"":0}]},
                    {""id"":3,""fullname"":""A Calculo"",""assignments"":[
                        {""name"":""Primero"",""duedate"":1709258526}]}]}");
            case "sin-cursos":
                return Response(200, @"{""courses"":[],""warnings"":[]}");
            case "respuesta-invalida":
                return Response(200, @"{""courses"":[{""fullname"":""No mostrar"",""assignments"":[
                    {""name"":""Sin contrato"",""duedate"":""1709258527""}]}],""warnings"":[]}");
            case "json-invalido":
                return Response(200, "{ mal formado " + Token);
            case "permiso":
                return Response(200, @"{""exception"":""webservice_access_exception"",
                    ""errorcode"":""accessexception"",""message"":""" + Token + @"""}");
            case "token-invalido":
                return Response(200, @"{""errorcode"":""invalidtoken"",""message"":""" + Token + @"""}");
            case "parcial":
                return Response(200, @"{""courses"":[],""warnings"":[{""item"":""course"",
                    ""itemid"":5,""warningcode"":""1"",""message"":""" + Token + @"""}]}");
            case "redireccion":
                var redirect = Response(307, Token);
                redirect.Headers.Location = new Uri("https://otro.example.test/otra-url");
                return redirect;
            case "prohibido":
                return Response(403, Token);
            case "fallo-http":
                return Response(503, Token);
            case "fallo-transporte":
                throw new HttpRequestException(Token);
            case "timeout":
                await Task.Delay(TimeSpan.FromMinutes(1), cancellationToken);
                throw new InvalidOperationException("Timeout was not enforced.");
            default:
                throw new InvalidOperationException("Unknown HTTP fixture scenario.");
        }
    }

    private static HttpResponseMessage Response(int status, string body)
    {
        return new HttpResponseMessage((HttpStatusCode)status)
        {
            Content = new StringContent(body, Encoding.UTF8, "application/json")
        };
    }
}
