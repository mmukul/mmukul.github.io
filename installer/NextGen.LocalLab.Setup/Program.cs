using System.Diagnostics;
using System.Reflection;
using System.Text;
using System.Windows.Forms;

namespace NextGen.LocalLab.Setup;

internal static class Program
{
    // Public browser-safe Supabase settings from student-portal/js/supabase-config.js.
    // Never replace this with a service_role key.
    private const string SupabaseUrl = "https://hkpvigvtdckxhmnsvdrh.supabase.co";
    private const string SupabaseAnonKey = "sb_publishable_JlIrNdsEXgjikrh9F_YxYg_DBrgimoQ";

    [STAThread]
    private static void Main()
    {
        ApplicationConfiguration.Initialize();
        using var handoff = new BrowserHandoff(SupabaseUrl);
        try
        {
            handoff.Start();
            Process.Start(new ProcessStartInfo(handoff.AuthorizationUrl) { UseShellExecute = true });
            using var window = new ProgressWindow();
            window.Shown += async (_, _) =>
            {
                try
                {
                    window.Append("Waiting for secure authorization in the signed-in Student Portal…");
                    var enrollmentCode = await handoff.WaitForEnrollmentAsync(TimeSpan.FromMinutes(5));
                    window.Append("Authorization received. Starting the bundled Local Lab runner…");
                    await RunRunnerAsync(enrollmentCode, window);
                }
                catch (Exception ex) { window.Append(ex.Message); window.Finish(false, -1); }
            };
            window.ShowDialog();
        }
        catch (Exception ex)
        {
            MessageBox.Show(ex.Message, "NextGen Local Lab", MessageBoxButtons.OK, MessageBoxIcon.Error);
        }
    }

    private static async Task RunRunnerAsync(string enrollmentCode, ProgressWindow window)
    {
        var root = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "NextGen", "LocalLabRunner");
        Directory.CreateDirectory(root);
        var script = Path.Combine(root, "NextGen-LocalLabRunner.ps1");
        var assembly = Assembly.GetExecutingAssembly();
        using (var resource = assembly.GetManifestResourceStream("NextGen.LocalLab.Setup.Runner.ps1")
            ?? throw new InvalidOperationException("Embedded Local Lab runner is missing."))
        using (var output = File.Create(script)) resource.CopyTo(output);
        var profiles = Path.Combine(root, "course-resource-profiles.json");
        using (var resource = assembly.GetManifestResourceStream("NextGen.LocalLab.Setup.CourseProfiles.json")
            ?? throw new InvalidOperationException("Embedded course resource profiles are missing."))
        using (var output = File.Create(profiles)) resource.CopyTo(output);

        try
        {
                var psi = new ProcessStartInfo("powershell.exe")
                {
                    UseShellExecute = false,
                    CreateNoWindow = true,
                    RedirectStandardOutput = true,
                    RedirectStandardError = true,
                    StandardOutputEncoding = Encoding.UTF8,
                    StandardErrorEncoding = Encoding.UTF8,
                    WorkingDirectory = root
                };
                psi.ArgumentList.Add("-NoLogo");
                psi.ArgumentList.Add("-NoProfile");
                psi.ArgumentList.Add("-NonInteractive");
                psi.ArgumentList.Add("-ExecutionPolicy"); psi.ArgumentList.Add("Bypass");
                psi.ArgumentList.Add("-File"); psi.ArgumentList.Add(script);
                psi.ArgumentList.Add("-SupabaseUrl"); psi.ArgumentList.Add(SupabaseUrl);
                psi.ArgumentList.Add("-ApiKey"); psi.ArgumentList.Add(SupabaseAnonKey);
                psi.Environment["NEXTGEN_LOCAL_LAB_ENROLLMENT_CODE"] = enrollmentCode;
                psi.Environment["NEXTGEN_LOCAL_LAB_VBOX_INSTALL_APPROVED"] = "0";
                using var process = new Process { StartInfo = psi, EnableRaisingEvents = true };
                process.OutputDataReceived += (_, e) => { if (e.Data is not null) window.Append(e.Data); };
                process.ErrorDataReceived += (_, e) => { if (e.Data is not null) window.Append(e.Data); };
                if (!process.Start()) throw new InvalidOperationException("Could not start the bundled setup engine.");
                process.BeginOutputReadLine(); process.BeginErrorReadLine();
                await process.WaitForExitAsync();
                window.Finish(process.ExitCode == 0, process.ExitCode);
        }
        catch (Exception ex) { window.Append(ex.Message); window.Finish(false, -1); }
    }
}

internal sealed class BrowserHandoff : IDisposable
{
    private readonly HttpListener listener = new();
    private readonly string nonce = Convert.ToHexString(System.Security.Cryptography.RandomNumberGenerator.GetBytes(32)).ToLowerInvariant();
    private readonly int port;
    private readonly string portalUrl = "https://nextgendevsecops.in/student-portal/";
    public string AuthorizationUrl => $"{portalUrl}?localLabInstallerPort={port}&localLabInstallerNonce={nonce}";
    public BrowserHandoff(string supabaseUrl)
    {
        var tcp = new System.Net.Sockets.TcpListener(System.Net.IPAddress.Loopback, 0);
        tcp.Start(); port = ((System.Net.IPEndPoint)tcp.LocalEndpoint).Port; tcp.Stop();
        listener.Prefixes.Add($"http://127.0.0.1:{port}/");
    }
    public void Start() => listener.Start();
    public async Task<string> WaitForEnrollmentAsync(TimeSpan timeout)
    {
        using var cts = new CancellationTokenSource(timeout);
        while (!cts.IsCancellationRequested)
        {
            var context = await listener.GetContextAsync().WaitAsync(cts.Token);
            var req = context.Request; var res = context.Response;
            res.Headers["Access-Control-Allow-Origin"] = "https://nextgendevsecops.in";
            res.Headers["Access-Control-Allow-Methods"] = "POST, OPTIONS";
            res.Headers["Access-Control-Allow-Headers"] = "Content-Type";
            if (req.HttpMethod == "OPTIONS") { res.StatusCode = 204; res.Close(); continue; }
            if (req.HttpMethod != "POST" || req.Url?.AbsolutePath != "/enrollment") { res.StatusCode = 404; res.Close(); continue; }
            using var reader = new StreamReader(req.InputStream, req.ContentEncoding);
            var body = await reader.ReadToEndAsync(cts.Token);
            using var doc = System.Text.Json.JsonDocument.Parse(body);
            var suppliedNonce = doc.RootElement.GetProperty("nonce").GetString() ?? "";
            var code = doc.RootElement.GetProperty("code").GetString() ?? "";
            var expected = System.Text.Encoding.UTF8.GetBytes(nonce);
            var actual = System.Text.Encoding.UTF8.GetBytes(suppliedNonce);
            if (expected.Length != actual.Length || !System.Security.Cryptography.CryptographicOperations.FixedTimeEquals(expected, actual) || !System.Text.RegularExpressions.Regex.IsMatch(code, "^[a-f0-9]{36}$"))
            { res.StatusCode = 403; await using var w = new StreamWriter(res.OutputStream); await w.WriteAsync("Unauthorized"); res.Close(); continue; }
            res.StatusCode = 200; res.ContentType = "text/plain"; await using (var w = new StreamWriter(res.OutputStream)) await w.WriteAsync("Authorized"); res.Close();
            return code;
        }
        throw new TimeoutException("Secure authorization timed out. Close the installer and start Connect & Setup again.");
    }
    public void Dispose() => listener.Close();
}

internal sealed class ProgressWindow : Form
{
    private readonly TextBox log = new() { Dock = DockStyle.Fill, Multiline = true, ReadOnly = true, ScrollBars = ScrollBars.Vertical };
    private readonly Label status = new() { Dock = DockStyle.Bottom, Height = 34, Text = "Connecting securely…", TextAlign = System.Drawing.ContentAlignment.MiddleLeft };
    private readonly Button close = new() { Dock = DockStyle.Bottom, Height = 38, Text = "Close", Enabled = false };
    public ProgressWindow()
    {
        Text = "NextGen Local Lab Setup"; Width = 780; Height = 520; StartPosition = FormStartPosition.CenterScreen;
        Controls.Add(log); Controls.Add(close); Controls.Add(status); close.Click += (_, _) => Close();
    }
    public void Append(string line) { if (InvokeRequired) { BeginInvoke(new Action(() => Append(line))); return; } log.AppendText(line + Environment.NewLine); }
    public void Finish(bool success, int exitCode) { if (InvokeRequired) { BeginInvoke(new Action(() => Finish(success, exitCode))); return; } status.Text = success ? "Device setup completed." : $"Setup stopped (exit {exitCode}). See diagnostic log."; close.Enabled = true; }
}
