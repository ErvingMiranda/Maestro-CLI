using System;
using System.IO;
using System.Diagnostics;
using System.Threading;

// Executable fixture: exercises argument quoting, capture, cwd and TEXINPUTS without a TeX installation.
public static class FakeTex
{
    public static int Main(string[] args)
    {
        if (args.Length == 1 && args[0] == "--fixture-child")
        {
            Thread.Sleep(60000);
            return 0;
        }
        var probe = Environment.GetEnvironmentVariable("MAESTRO_TEST_TEX_PROBE");
        if (!String.IsNullOrEmpty(probe))
        {
            var executable = Process.GetCurrentProcess().MainModule.FileName;
            using (var child = Process.Start(new ProcessStartInfo(executable, "--fixture-child")
                { UseShellExecute = false, CreateNoWindow = true }))
                File.AppendAllText(probe, Process.GetCurrentProcess().Id + "," + child.Id + Environment.NewLine);
            Thread.Sleep(Int32.Parse(Environment.GetEnvironmentVariable("MAESTRO_TEST_TEX_DELAY")));
        }
        Console.WriteLine("cwd=" + Environment.CurrentDirectory);
        Console.WriteLine("TEXINPUTS=" + Environment.GetEnvironmentVariable("TEXINPUTS"));
        Console.WriteLine("untrusted=" + Environment.GetEnvironmentVariable("TECTONIC_UNTRUSTED_MODE"));
        foreach (var arg in args) Console.WriteLine("arg=" + arg);
        if (Environment.GetEnvironmentVariable("MAESTRO_TEST_TEX_FAIL") == "1")
        {
            Console.Error.WriteLine("Simulated compilation error");
            return 1;
        }
        string output = null;
        for (int i = 0; i < args.Length; i++)
        {
            if (args[i].StartsWith("-output-directory=")) output = args[i].Substring(18);
            if (args[i] == "--outdir") output = args[i + 1];
        }
        if (output == null || Path.GetFullPath(output) != Environment.CurrentDirectory) return 2;
        var pdf = Path.Combine(output, Path.GetFileNameWithoutExtension(args[args.Length - 1]) + ".pdf");
        var fixture = Environment.GetEnvironmentVariable("MAESTRO_TEST_TEX_PDF");
        if (String.IsNullOrEmpty(fixture)) File.WriteAllText(pdf, "Simulated PDF");
        else File.Copy(fixture, pdf);
        return 0;
    }
}
