NextGen Local Lab Windows EXE

Build on Windows with .NET 8 SDK:
  dotnet publish .\installer\NextGen.LocalLab.Setup\NextGen.LocalLab.Setup.csproj -c Release -r win-x64 --self-contained true -p:PublishSingleFile=true

Publish the signed output as:
  downloads/NextGen-LocalLab-Setup.exe

The Student Portal keeps the existing dashboard design and secure enrollment flow. It displays a one-time code and downloads the EXE only after checking the same-origin HTTPS file endpoint.

This source bundle does not contain a compiled or signed EXE. Build, sign, and test on Windows before publishing.
