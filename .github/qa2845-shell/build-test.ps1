$ErrorActionPreference = 'Stop'
$framework = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319'
$references = 'UIAutomationClient', 'UIAutomationTypes', 'WindowsBase' | ForEach-Object {
    '/r:' + (Join-Path $framework "WPF\$_.dll")
}
$program = Join-Path $PSScriptRoot 'ShellProbe.exe'
& (Join-Path $framework 'csc.exe') /nologo /warnaserror /platform:anycpu /r:System.Windows.Forms.dll /r:System.Drawing.dll @references "/out:$program" (Join-Path $PSScriptRoot 'ShellProbe.cs')
if ($LASTEXITCODE -ne 0) { throw 'Test harness failed to compile' }
& $program --self-test
if ($LASTEXITCODE -ne 0) { throw 'Test harness failed its offline checks' }
