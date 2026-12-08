using System;
using System.IO;
using System.Reflection;

public static class FakeOrca
{
    public static int Main(string[] args)
    {
        string executable = Assembly.GetExecutingAssembly().Location;
        string exe = Path.GetFileNameWithoutExtension(executable);
        string fixture = Directory.GetParent(Path.GetDirectoryName(executable)).FullName;
        string line = exe + "\t" + Environment.CurrentDirectory + "\t" + string.Join("\t", args) + Environment.NewLine;
        if (!exe.Equals("orca", StringComparison.OrdinalIgnoreCase))
        {
            File.AppendAllText(Path.Combine(fixture, "agents.log"), line);
            return 97;
        }

        string log = Path.Combine(fixture, "orca.log");
        File.AppendAllText(log, line);
        // Control by file: Maestro deliberately filters the environment of the Orca process.
        string mode = File.ReadAllText(Path.Combine(fixture, "orca mode.txt")).Trim();
        if (Environment.GetEnvironmentVariable("ORCA_PAIRING_CODE") != null ||
            Environment.GetEnvironmentVariable("MAESTRO_TEST_ORCA_SENTINEL") != null)
            return Error("unexpected_environment");

        string argv = string.Join("\t", args);
        string local = "\t--environment\tlocal\t--json";
        if (argv == "open" + local)
            return mode == "failure" ? Error("open_failed") : Ok("{}");
        if (argv == "worktree\tshow\t--worktree\tpath:" + Environment.CurrentDirectory + local)
            return mode == "unregistered" && !File.ReadAllText(log).Contains("\trepo\tadd\t")
                ? Error("selector_not_found")
                : Ok("{\"worktree\":{\"hostId\":\"local\",\"address\":{\"environment\":\"local\",\"worktree\":\"id:fixture\"}}}");
        if (argv == "repo\tshow\t--repo\tpath:" + Environment.CurrentDirectory + local)
            return Error("repo_not_found");
        if (argv == "repo\tadd\t--path\t" + Environment.CurrentDirectory + local)
            return Ok("{}");
        if (argv == "worktree\tactivate\t--worktree\tid:fixture" + local)
            return mode == "activate-failure" ? Error("activation_failed") : Ok("{}");

        return Error("unexpected_arguments");
    }

    private static int Ok(string result)
    {
        Console.WriteLine("{\"ok\":true,\"result\":" + result + "}");
        return 0;
    }

    private static int Error(string code)
    {
        Console.WriteLine("{\"ok\":false,\"error\":{\"code\":\"" + code + "\"}}");
        return 41;
    }
}
