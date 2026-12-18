# NextGen Local Lab Windows installer build

This self-contained Windows x64 GUI installer embeds `NextGen-LocalLabRunner.ps1`. Students only download, install and connect; they do not need the .NET SDK or PowerShell commands.

## Maintainer build (Windows with .NET 8 SDK)

Run from this directory:

```powershell
dotnet publish .\NextGen.LocalLab.Setup.csproj -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true -p:EnableCompressionInSingleFile=true -o .
```

The output is `NextGen-LocalLab-Setup.exe` in this same existing tracked directory. Review and test the executable on Windows before publishing. Never embed a Supabase service-role key.
