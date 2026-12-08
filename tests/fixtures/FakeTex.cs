using System;
using System.IO;

// Executable fixture: exercises argument quoting, capture, cwd and TEXINPUTS without a TeX installation.
public static class FakeTex
{
    public static int Main(string[] args)
    {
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
        if (output == null || output != Environment.CurrentDirectory) return 2;
        File.WriteAllText(Path.Combine(output, Path.GetFileNameWithoutExtension(args[args.Length - 1]) + ".pdf"), "Simulated PDF");
        return 0;
    }
}
