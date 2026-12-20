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
        using var prompt = new CodePrompt();
        if (prompt.ShowDialog() != DialogResult.OK || string.IsNullOrWhiteSpace(prompt.Code)) return;
        RunRunner(prompt.Code.Trim(), prompt.AllowVirtualBoxInstall);
    }

    private static void RunRunner(string enrollmentCode, bool allowVirtualBoxInstall)
    {
        var root = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "NextGen", "LocalLabRunner");
        Directory.CreateDirectory(root);
        var script = Path.Combine(root, "NextGen-LocalLabRunner.ps1");
        using (var resource = Assembly.GetExecutingAssembly().GetManifestResourceStream("NextGen.LocalLab.Setup.Runner.ps1")
            ?? throw new InvalidOperationException("Embedded Local Lab runner is missing."))
        using (var output = File.Create(script)) resource.CopyTo(output);

        using var window = new ProgressWindow();
        window.Shown += async (_, _) =>
        {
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
                // The user has just supplied a fresh one-time Student Portal code.
                // Force redemption even when this Windows profile has an older saved
                // runner token; the runner preserves the existing device ID and only
                // replaces the token after the backend accepts the new code.
                psi.ArgumentList.Add("-ResetRegistration");
                psi.Environment["NEXTGEN_LOCAL_LAB_ENROLLMENT_CODE"] = enrollmentCode;
                psi.Environment["NEXTGEN_LOCAL_LAB_VBOX_INSTALL_APPROVED"] = allowVirtualBoxInstall ? "1" : "0";
                using var process = new Process { StartInfo = psi, EnableRaisingEvents = true };
                process.OutputDataReceived += (_, e) => { if (e.Data is not null) window.Append(e.Data); };
                process.ErrorDataReceived += (_, e) => { if (e.Data is not null) window.Append(e.Data); };
                if (!process.Start()) throw new InvalidOperationException("Could not start the bundled setup engine.");
                process.BeginOutputReadLine(); process.BeginErrorReadLine();
                await process.WaitForExitAsync();
                window.Finish(process.ExitCode == 0, process.ExitCode);
            }
            catch (Exception ex) { window.Append(ex.Message); window.Finish(false, -1); }
        };
        window.ShowDialog();
    }
}

internal sealed class CodePrompt : Form
{
    private readonly TextBox code = new() { Left = 20, Top = 58, Width = 430, UseSystemPasswordChar = true };
    public string Code => code.Text;
    public bool AllowVirtualBoxInstall => allowVirtualBox.Checked;
    private readonly CheckBox allowVirtualBox = new() { Left = 20, Top = 92, Width = 430, Text = "Allow setup to download and install VirtualBox if it is missing" };
    public CodePrompt()
    {
        Text = "NextGen Local Lab — Connect device"; Width = 500; Height = 245; StartPosition = FormStartPosition.CenterScreen; FormBorderStyle = FormBorderStyle.FixedDialog; MaximizeBox = false; MinimizeBox = false;
        Controls.Add(new Label { Left = 20, Top = 20, Width = 430, Text = "Enter the one-time connection code from your Student Portal:" });
        Controls.Add(code);
        Controls.Add(allowVirtualBox);
        var ok = new Button { Text = "Connect and set up", Left = 260, Top = 130, Width = 190, DialogResult = DialogResult.OK };
        var cancel = new Button { Text = "Cancel", Left = 155, Top = 130, Width = 95, DialogResult = DialogResult.Cancel };
        Controls.Add(ok); Controls.Add(cancel); AcceptButton = ok; CancelButton = cancel;
    }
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
