using System;
using System.Collections.Generic;
using System.IO;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.Wpf;

public sealed class MaestroDocumentSurface : Grid, IDisposable
{
    private readonly FrameworkElement fallback;
    private readonly string directory;
    private readonly string profile;
    private readonly Uri document;
    private readonly HashSet<string> assets = new HashSet<string>(StringComparer.Ordinal);
    private readonly byte[] staticHtml;
    private readonly bool markdown;
    private bool disposed;

    public WebView2 Browser { get; private set; }
    public string LoadError { get; private set; }

    public MaestroDocumentSurface(string path, string profile, FrameworkElement fallback,
        bool markdown, byte[] staticHtml)
    {
        this.fallback = fallback;
        this.profile = profile;
        this.staticHtml = staticHtml;
        this.markdown = markdown;
        directory = Path.GetDirectoryName(path);
        var origin = "https://" + Guid.NewGuid().ToString("N") + ".maestro.invalid/";
        document = new Uri(origin + Uri.EscapeDataString(Path.GetFileName(path)));
        assets.Add(document.AbsoluteUri);
        if (markdown)
            foreach (var file in Directory.GetFiles(directory))
                assets.Add(origin + Uri.EscapeDataString(Path.GetFileName(file)));

        Children.Add(fallback);
        Loaded += InitializeBrowser;
        Unloaded += (sender, args) => CloseBrowser();
    }

    private async void InitializeBrowser(object sender, RoutedEventArgs args)
    {
        if (disposed || Browser != null) return;
        LoadError = null;
        var browser = new WebView2 { Visibility = Visibility.Hidden };
        AutomationProperties.SetName(browser, "Vista del documento");
        Browser = browser;
        Children.Insert(0, browser);

        try
        {
            var environmentOptions = staticHtml == null ? null : new CoreWebView2EnvironmentOptions
            {
                AdditionalBrowserArguments = "--disable-background-networking --dns-prefetch-disable " +
                    "--proxy-server=http://maestro.invalid:9 --proxy-bypass-list=<-loopback> " +
                    "--host-resolver-rules=\"MAP * ~NOTFOUND\""
            };
            var environment = await CoreWebView2Environment.CreateAsync(null, profile, environmentOptions);
            if (Browser != browser) return;
            var options = environment.CreateCoreWebView2ControllerOptions();
            options.IsInPrivateModeEnabled = true;
            await browser.EnsureCoreWebView2Async(environment, options);
            if (Browser != browser) return;

            var core = browser.CoreWebView2;
            core.Settings.AreHostObjectsAllowed = false;
            core.Settings.IsWebMessageEnabled = false;
            core.Settings.AreDefaultScriptDialogsEnabled = false;
            core.Settings.AreDevToolsEnabled = false;
            core.Settings.AreDefaultContextMenusEnabled = false;
            core.Settings.IsScriptEnabled = markdown;
            core.Settings.IsGeneralAutofillEnabled = false;
            core.Settings.IsPasswordAutosaveEnabled = false;

            core.NavigationStarting += (s, e) => e.Cancel = !IsDocument(e.Uri);
            core.FrameNavigationStarting += (s, e) => e.Cancel = true;
            core.NewWindowRequested += (s, e) => e.Handled = true;
            core.LaunchingExternalUriScheme += (s, e) => e.Cancel = true;
            core.PermissionRequested += (s, e) => e.State = CoreWebView2PermissionState.Deny;
            core.DownloadStarting += (s, e) => { e.Cancel = true; e.Handled = true; };
            core.AddWebResourceRequestedFilter("*", CoreWebView2WebResourceContext.All,
                CoreWebView2WebResourceRequestSourceKinds.All);
            core.WebResourceRequested += (s, e) =>
            {
                if (staticHtml != null)
                {
                    if (e.Request.Uri == document.AbsoluteUri && e.Request.Method == "GET" &&
                        e.ResourceContext == CoreWebView2WebResourceContext.Document)
                    {
                        const string headers = "Content-Type: text/html\r\nX-Content-Type-Options: nosniff\r\n" +
                            "X-DNS-Prefetch-Control: off\r\nReferrer-Policy: no-referrer\r\n" +
                            "Content-Security-Policy: sandbox; default-src 'none'; base-uri 'none'; " +
                            "form-action 'none'; style-src 'unsafe-inline'; img-src data:; font-src data:";
                        e.Response = environment.CreateWebResourceResponse(new MemoryStream(staticHtml, false),
                            200, "OK", headers);
                    }
                    else
                        e.Response = environment.CreateWebResourceResponse(Stream.Null, 403, "Blocked", "");
                    return;
                }
                if (!assets.Contains(e.Request.Uri) &&
                    !(e.ResourceContext == CoreWebView2WebResourceContext.Image &&
                      e.Request.Uri.StartsWith("data:image/", StringComparison.Ordinal)))
                    e.Response = environment.CreateWebResourceResponse(Stream.Null, 403, "Blocked", "");
            };

            core.NavigationCompleted += (s, e) =>
            {
                if (Browser != browser) return;
                if (e.IsSuccess)
                {
                    fallback.Visibility = Visibility.Collapsed;
                    browser.Visibility = Visibility.Visible;
                }
                else if (e.WebErrorStatus != CoreWebView2WebErrorStatus.OperationCanceled)
                {
                    LoadError = e.WebErrorStatus.ToString();
                    CloseBrowser();
                }
            };
            if (staticHtml == null)
                core.SetVirtualHostNameToFolderMapping(document.Host, directory, CoreWebView2HostResourceAccessKind.Deny);
            core.Navigate(document.AbsoluteUri);
        }
        catch (Exception error)
        {
            if (Browser != browser) return;
            LoadError = error.Message;
            CloseBrowser();
        }
    }

    public void Dispose()
    {
        disposed = true;
        CloseBrowser();
    }

    private bool IsDocument(string value)
    {
        Uri uri;
        return Uri.TryCreate(value, UriKind.Absolute, out uri) &&
            String.Equals(uri.GetLeftPart(UriPartial.Path), document.AbsoluteUri, StringComparison.Ordinal) &&
            String.IsNullOrEmpty(uri.Query);
    }

    private void CloseBrowser()
    {
        var browser = Browser;
        Browser = null;
        fallback.Visibility = Visibility.Visible;
        if (browser == null) return;
        Children.Remove(browser);
        browser.Dispose();
    }
}
