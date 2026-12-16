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
        RunRunner(prompt.Code.Trim());
    }

    private static void RunRunner(string enrollmentCode)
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
                psi.Environment["NEXTGEN_LOCAL_LAB_ENROLLMENT_CODE"] = enrollmentCode;
                // Clicking "Connect and set up" is the student's consent to install
                // VirtualBox if an approved, signed lab job requires it. Windows
                // still displays its normal elevation prompt before installation.
                psi.Environment["NEXTGEN_LOCAL_LAB_VBOX_INSTALL_APPROVED"] = "1";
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
    public CodePrompt()
    {
        Text = "NextGen Local Lab"; Width = 500; Height = 220; StartPosition = FormStartPosition.CenterScreen; FormBorderStyle = FormBorderStyle.FixedDialog; MaximizeBox = false; MinimizeBox = false;
        Controls.Add(new Label { Left = 20, Top = 20, Width = 440, Height = 36, Text = "Enter the one-time connection code from your Student Portal:" });
        Controls.Add(code);
        Controls.Add(new Label { Left = 20, Top = 96, Width = 440, Height = 36, Text = "Clicking Connect allows setup to install required components when needed. Windows may ask for administrator approval." });
        var ok = new Button { Text = "Connect", Left = 330, Top = 145, Width = 120, DialogResult = DialogResult.OK };
        var cancel = new Button { Text = "Cancel", Left = 225, Top = 145, Width = 95, DialogResult = DialogResult.Cancel };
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
