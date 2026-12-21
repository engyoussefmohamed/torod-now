# Builds what goes on the server into deploy/out. Example:
#   powershell deploy/build.ps1 -Api https://api.example.com -Tiles "https://tiles.example.com/{z}/{x}/{y}.png?key=..."
param([Parameter(Mandatory)][string]$Api, [string]$Tiles = '')
$ErrorActionPreference = 'Stop'
if ($Api -notmatch '^https://[^/]+$') { throw 'Api must look like https://api.example.com' }
$root = Split-Path $PSScriptRoot
$out = "$PSScriptRoot\out"
if (Test-Path $out) { Remove-Item -Recurse -Force $out }

# Carries .NET with it, so the server needs no .NET of its own.
dotnet publish "$root\backend\src\Torod.Api" -c Release -r linux-x64 --self-contained -o "$out\api" -v q --nologo
if ($LASTEXITCODE -ne 0) { throw 'the server did not build' }
Remove-Item "$out\api\appsettings.Development.json" -ErrorAction SilentlyContinue

$options = @('--no-web-resources-cdn', "--dart-define=API_URL=$Api/")
if ($Tiles) { $options += "--dart-define=TILE_URL=$Tiles" }
Push-Location "$root\admin"
flutter build web @options -o "$out\admin"
$failed = $LASTEXITCODE -ne 0
Pop-Location
if ($failed) { throw 'the admin site did not build' }

New-Item -ItemType Directory "$out\files" | Out-Null
foreach ($file in Get-ChildItem "$PSScriptRoot\server" -File) {
    # Linux scripts break with Windows line ends.
    $text = [IO.File]::ReadAllText($file.FullName).Replace("`r`n", "`n")
    [IO.File]::WriteAllText("$out\files\$($file.Name)", $text)
}
tar -czf "$out\torod.tar.gz" -C $out api admin files
if ($LASTEXITCODE -ne 0) { throw 'tar failed' }
"ready: $out\torod.tar.gz"
