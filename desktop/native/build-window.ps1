$ErrorActionPreference = 'Stop'
$desktop = Split-Path $PSScriptRoot -Parent
$gac = 'C:\Windows\Microsoft.NET\assembly'
$references = @(
    (Get-Item "$gac\GAC_MSIL\PresentationFramework\*\PresentationFramework.dll").FullName,
    (Get-Item "$gac\GAC_64\PresentationCore\*\PresentationCore.dll").FullName,
    (Get-Item "$gac\GAC_MSIL\WindowsBase\*\WindowsBase.dll").FullName,
    (Get-Item "$gac\GAC_MSIL\System.Xaml\*\System.Xaml.dll").FullName,
    (Join-Path $PSScriptRoot 'lib\Microsoft.Web.WebView2.Core.dll'),
    (Join-Path $PSScriptRoot 'lib\Microsoft.Web.WebView2.Wpf.dll')
)
$compiler = 'C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe'
$arguments = @('/nologo', '/target:winexe', '/platform:x64',
    "/out:$(Join-Path $desktop 'ClipShareWindow.exe')",
    "/win32icon:$(Join-Path $desktop 'icon.ico')")
$arguments += $references | ForEach-Object { "/reference:$_" }
$arguments += (Join-Path $PSScriptRoot 'ClipShareWindow.cs')
& $compiler @arguments
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
Copy-Item (Join-Path $PSScriptRoot 'lib\*.dll') $desktop -Force
