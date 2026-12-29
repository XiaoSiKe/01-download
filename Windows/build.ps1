param([switch] $Test)
$ErrorActionPreference = "Stop"
Set-Location $PSScriptRoot
$vswhere = Join-Path ${env:ProgramFiles(x86)} "Microsoft Visual Studio\Installer\vswhere.exe"
$compiler = & $vswhere -latest -products * -requires Microsoft.Component.MSBuild -find 'MSBuild\**\Bin\Roslyn\csc.exe' | Select-Object -First 1
if (!$compiler) { throw "Install Visual Studio Build Tools (MSBuild, .NET desktop, .NET Framework 4.8 targeting pack)." }
$ref = Join-Path ${env:ProgramFiles(x86)} "Reference Assemblies\Microsoft\Framework\.NETFramework\v4.8"
$libs = @("mscorlib","System","System.Core","System.Xaml","System.Xml","Microsoft.CSharp","System.Drawing","System.Windows.Forms","System.Net.Http","System.Web.Extensions","PresentationCore","PresentationFramework","WindowsBase")
$flags = @("/nologo","/nostdlib+","/noconfig","/langversion:7.3","/codepage:65001","/platform:anycpu","/optimize+","/deterministic","/win32icon:..\assets\Icon.ico","/resource:..\assets\Mark.png,Mark.png")
foreach ($lib in $libs) { $flags += "/reference:$ref\$lib.dll" }
[void](New-Item -ItemType Directory -Force out)
& $compiler @flags /target:winexe /out:out\01-Download-Windows.exe Program.cs Schedule.cs Packages.cs
if ($LASTEXITCODE) { throw "Windows build failed" }
if ($Test) {
    & $compiler @flags /target:exe /define:VERIFY /main:OneFetch.Tests /out:out\Verify.exe Program.cs Schedule.cs Packages.cs Tests.cs
    if ($LASTEXITCODE) { throw "Windows verification build failed" }
    Push-Location out
    try {
        & .\Verify.exe
        if ($LASTEXITCODE) { throw "Windows verification failed" }
    } finally { Pop-Location }
}
