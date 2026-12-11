using System;
using System.Diagnostics;
using System.IO;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;

public sealed class MaestroTexSurface : Grid, IDisposable
{
    private readonly string source;
    private readonly string workDirectory;
    private readonly string profile;
    private readonly TimeSpan timeout;
    private readonly StackPanel panel = new StackPanel { Margin = new Thickness(12) };
    private readonly TextBlock status = new TextBlock { TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 0, 0, 8) };
    private readonly Button compile = new Button { Content = "_Compilar documento de confianza", HorizontalAlignment = HorizontalAlignment.Left };
    private readonly Button cancel = new Button { Content = "_Cancelar", HorizontalAlignment = HorizontalAlignment.Left, Visibility = Visibility.Collapsed };
    private Window owner;
    private CancellationTokenSource pending;
    private MaestroDocumentSurface pdfView;
    private bool disposed;

    public MaestroTexSurface(string source, string workDirectory, string profile, TimeSpan timeout)
    {
        this.source = source;
        this.workDirectory = workDirectory;
        this.profile = profile;
        this.timeout = timeout;
        status.Text = "Compila únicamente documentos LaTeX completos de confianza. TeX puede leer archivos de tu cuenta.";
        status.SetResourceReference(TextBlock.ForegroundProperty, "TextBrush");
        AutomationProperties.SetLiveSetting(status, AutomationLiveSetting.Polite);
        panel.Children.Add(status);
        panel.Children.Add(compile);
        panel.Children.Add(cancel);
        Children.Add(panel);
        compile.Click += async (sender, args) => await CompileAsync();
        cancel.Click += (sender, args) =>
        {
            if (pending == null) return;
            cancel.IsEnabled = false;
            pending.Cancel();
            status.Text = "Cancelando compilación…";
        };
        Loaded += (sender, args) =>
        {
            if (owner != null || disposed) return;
            owner = Window.GetWindow(this);
            if (owner != null) owner.Closed += CloseWithWindow;
        };
    }

    private async Task CompileAsync()
    {
        if (disposed || pending != null) return;
        var job = new CancellationTokenSource();
        pending = job;
        status.Text = "Compilando LaTeX…";
        compile.Visibility = Visibility.Collapsed;
        cancel.IsEnabled = true;
        cancel.Visibility = Visibility.Visible;
        try
        {
            var pdf = await Task.Run(() => Compile(job.Token));
            if (disposed) return;
            job.Token.ThrowIfCancellationRequested();
            status.Text = "PDF generado. Si no aparece, comprueba que Microsoft Edge WebView2 Runtime esté disponible.";
            Children.Remove(panel);
            pdfView = new MaestroDocumentSurface(pdf, profile, panel, false, null);
            Children.Add(pdfView);
        }
        catch (OperationCanceledException) { if (!disposed) status.Text = "Compilación cancelada."; }
        catch (Exception error)
        {
            if (disposed) return;
            status.Text = error.Message;
            if (panel.Parent == null) Children.Add(panel);
        }
        finally
        {
            pending = null;
            job.Dispose();
            if (!disposed)
            {
                cancel.Visibility = Visibility.Collapsed;
                compile.Visibility = pdfView == null ? Visibility.Visible : Visibility.Collapsed;
            }
        }
    }

    private string Compile(CancellationToken cancellation)
    {
        var directory = Directory.CreateDirectory(Path.Combine(workDirectory, Guid.NewGuid().ToString("N"))).FullName;
        var copy = Path.Combine(directory, "document.tex");
        File.Copy(source, copy);
        // shortcut: recognize standalone sources, use a project runner for split preambles.
        var text = Regex.Replace(File.ReadAllText(copy), @"(?<!\\)%[^\r\n]*", "");
        if (!Regex.IsMatch(text, @"\\documentclass\b") || !Regex.IsMatch(text, @"\\begin\s*\{\s*document\s*\}"))
            throw new InvalidOperationException("Selecciona el documento LaTeX principal, con \\documentclass y \\begin{document}.");

        var engine = FindEngine();
        string arguments;
        if (Path.GetFileName(engine).Equals("tectonic.exe", StringComparison.OrdinalIgnoreCase))
            arguments = "-X compile --only-cached --untrusted --keep-logs --outdir . document.tex";
        else
        {
            var miktex = String.Equals(FileVersionInfo.GetVersionInfo(engine).ProductName, "MiKTeX", StringComparison.OrdinalIgnoreCase);
            var safety = miktex ? "--disable-installer --disable-write18 --dont-parse-first-line" : "-no-shell-escape -no-parse-first-line";
            arguments = safety + " -interaction=nonstopmode -halt-on-error -output-directory=. document.tex";
        }

        var log = Path.Combine(directory, "compiler.log");
        uint result;
        try { result = MaestroTexProcess.Run(engine, arguments, directory, log, timeout, cancellation); }
        catch (TimeoutException)
        {
            throw new InvalidOperationException("La compilación superó el tiempo límite (" + timeout.TotalSeconds +
                " s). Revisa el documento o compila un proyecto más pequeño.\nRegistro: " + log);
        }
        catch (System.ComponentModel.Win32Exception error)
        {
            throw new InvalidOperationException("No se pudo iniciar o supervisar el compilador. Revisa la instalación de " +
                Path.GetFileName(engine) + ".\n" + error.Message);
        }
        var pdf = Path.Combine(directory, "document.pdf");
        if (result != 0 || !HasPdfHeader(pdf))
            throw new InvalidOperationException("El motor no produjo un PDF válido. Revisa el registro para corregir el documento " +
                "o identificar paquetes y recursos locales que falten.\nRegistro: " + log);
        return pdf;
    }

    private static string FindEngine()
    {
        var paths = (Environment.GetEnvironmentVariable("PATH") ?? "").Split(';');
        // Prefer direct PDF output over XeLaTeX's additional conversion process.
        foreach (var name in new[] { "tectonic.exe", "pdflatex.exe", "xelatex.exe" })
        {
            foreach (var entry in paths)
            {
                var directory = entry.Trim().Trim('"');
                if (!Regex.IsMatch(directory, @"^(?:[a-zA-Z]:[\\/])")) continue;
                var candidate = Path.Combine(directory, name);
                if (File.Exists(candidate)) return candidate;
            }
        }
        throw new InvalidOperationException("No se encontró Tectonic, XeLaTeX ni pdfLaTeX en PATH. Configura un motor local para compilar o abre un PDF ya generado.");
    }

    private static bool HasPdfHeader(string path)
    {
        if (!File.Exists(path)) return false;
        using (var stream = File.OpenRead(path))
        {
            var header = new byte[5];
            return stream.Read(header, 0, header.Length) == header.Length && Encoding.ASCII.GetString(header) == "%PDF-";
        }
    }

    private void CloseWithWindow(object sender, EventArgs args) { Dispose(); }

    public void Dispose()
    {
        if (disposed) return;
        disposed = true;
        if (owner != null) owner.Closed -= CloseWithWindow;
        if (pending != null) pending.Cancel();
        if (pdfView != null) pdfView.Dispose();
    }
}
