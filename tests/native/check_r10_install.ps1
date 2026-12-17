# Read-only evidence collection. No installer, game or uninstall process is launched.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('Before','Payload','Installed','Removed')][string]$Phase,
    [string]$PayloadRoot,
    [string]$ManifestSHA256,
    [string]$PlayerFile,
    [switch]$CheckWorkspaces, [string]$PlayerSHA256
)
$ErrorActionPreference = 'Stop'
function Test-MeridianShortcut($Link,$Root) {
    $file = Get-Item -LiteralPath $Link -ErrorAction Stop
    if ($file.PSIsContainer -or $file.Extension -ne '.lnk') { throw 'Expected a .lnk file' }
    $rootPath = (Get-Item -LiteralPath $Root -ErrorAction Stop).FullName
    $s = (New-Object -ComObject WScript.Shell).CreateShortcut($file.FullName)
    $target = Join-Path $rootPath 'Play Meridian.cmd'
    $icon = Join-Path $rootPath 'VTX Native Flight.exe'
    if ($s.TargetPath -ne $target -or $s.Arguments -ne '' -or
        $s.WorkingDirectory.TrimEnd([char]92) -ne $rootPath -or
        $s.IconLocation -notmatch '^(.*),\s*0\s*$' -or
        $Matches[1].Trim().Trim('"') -ne $icon) {
        throw 'Shortcut properties do not match'
    }
    $s.TargetPath
}

$root = Join-Path $env:LOCALAPPDATA 'VTX\Applications\Meridian-R10'
$key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\VTXMeridian-R10'
$links = @(
    (Join-Path ([Environment]::GetFolderPath('DesktopDirectory')) 'VTX Meridian R10.lnk'),
    (Join-Path ([Environment]::GetFolderPath('Programs')) 'VTX\VTX Meridian R10.lnk')
)
if ($Phase -eq 'Before' -or $Phase -eq 'Removed') {
    foreach ($path in @($root,$key) + $links) {
        if (Test-Path -LiteralPath $path) { throw "Unexpected R10 entry $path" }
    }
    if ($Phase -eq 'Before') {
        foreach ($directory in 'VTX\Applications','VTX\Meridian') {
            $path = Join-Path $env:LOCALAPPDATA $directory
            if (Test-Path -LiteralPath $path) { throw "Use a fresh test account without $path" }
        }
    } elseif (!$PlayerFile -or !$PlayerSHA256 -or
              (Get-FileHash -LiteralPath $PlayerFile).Hash -ne $PlayerSHA256) {
        throw 'A matching player file and pre-removal hash are required'
    }
    Write-Output "PASS $Phase R10 paths and registration"
    return
}
if ($Phase -eq 'Payload') {
    if (!$PayloadRoot) { throw 'Specify an extracted payload folder' }
    $root = (Get-Item -LiteralPath $PayloadRoot).FullName
} else {
    $entry = Get-ItemProperty -LiteralPath $key
    if ($entry.InstallLocation -ne $root -or $entry.DisplayVersion -ne 'R10' -or
        $entry.UninstallString -ne ('"' + $root + '\Uninstall.exe"') -or
        !(Test-Path -LiteralPath "$root\Uninstall.exe" -PathType Leaf)) { throw 'Registration mismatch' }
    foreach ($link in $links) { Test-MeridianShortcut $link $root }
}
$manifest = Join-Path $root 'BUILD_MANIFEST.json'
if (!$ManifestSHA256 -or (Get-FileHash -LiteralPath $manifest).Hash -ne $ManifestSHA256) {
    throw 'Manifest must match the independent build receipt'
}
$data = Get-Content -Raw -LiteralPath $manifest | ConvertFrom-Json
if ($data.update_channel -ne 'R10') { throw 'Unexpected update channel' }
$files = $data.files.PSObject.Properties
foreach ($name in 'Play Meridian.cmd','runtime/msvcp140.dll','runtime/msvcp140_atomic_wait.dll',
          'runtime/python.exe','VTX Native Flight.exe','game/launch_backend.py','devtools/WorkspaceHost.exe') {
    if (!$data.files.$name) { throw "Required component missing from inventory $name" }
}
foreach ($item in $files) {
    $path = [IO.Path]::GetFullPath((Join-Path $root $item.Name))
    if (!$path.StartsWith($root + '\', [StringComparison]::OrdinalIgnoreCase) -or
        (Get-FileHash -LiteralPath $path).Hash -ne $item.Value) { throw "Mismatch $path" }
}
Write-Output "PASS $Phase $(@($files).Count) files from $($data.physics_source)"

if (!$CheckWorkspaces) { return }
# Resolve WebView2 through the actual workspace loader without opening a view.
$webview = @"
import ctypes
from pathlib import Path
import sys
loader = ctypes.WinDLL(str(Path(sys.argv[1]) / "devtools/WebView2Loader.dll"))
version = ctypes.c_wchar_p()
result = loader.GetAvailableCoreWebView2BrowserVersionString(None, ctypes.byref(version))
if result or not version.value:
    raise SystemExit("Developer workspaces require Microsoft Edge WebView2 Runtime")
print("WebView2", version.value)
ctypes.windll.ole32.CoTaskMemFree(version)
"@
$webview | & "$root\runtime\python.exe" -I -B - $root
if ($LASTEXITCODE) { throw 'WebView2 check failed' }
