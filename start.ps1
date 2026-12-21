# Runs the whole system on this computer for trying it out. Closing this window stops it.
$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot

& "$PSScriptRoot\backend\db.ps1"
if ($LASTEXITCODE -ne 0) { throw 'the database did not start' }

foreach ($name in 'app', 'admin') {
    $built = Get-Item "$name\build\web\index.html" -ErrorAction SilentlyContinue
    $changed = Get-ChildItem "$name\lib", "$name\web", "$name\pubspec.yaml", 'core\lib', 'core\pubspec.yaml' -Recurse -File |
        Sort-Object LastWriteTime | Select-Object -Last 1
    if ($built -and $built.LastWriteTime -gt $changed.LastWriteTime) { continue }
    "building $name, this takes a minute or two..."
    Push-Location $name
    flutter build web --no-web-resources-cdn
    $failed = $LASTEXITCODE -ne 0
    Pop-Location
    if ($failed) { throw "$name did not build" }
}

dotnet build backend/src/Torod.Api -v q --nologo
if ($LASTEXITCODE -ne 0) { throw 'the server did not build' }
$api = "$PSScriptRoot\backend\src\Torod.Api"
$env:ASPNETCORE_ENVIRONMENT = 'Development'
$env:ASPNETCORE_URLS = 'http://localhost:3000'
$dll = "$api\bin\Debug\net10.0\Torod.Api.dll"
Push-Location $api
dotnet $dll make-admin 01000000009
$running = @()
try {
    $running += Start-Process dotnet "`"$dll`"" -WorkingDirectory $api -NoNewWindow -PassThru
    Pop-Location
    $running += Start-Process node "`"$PSScriptRoot\e2e\sites.mjs`"" -NoNewWindow -PassThru
    foreach ($i in 1..60) {
        try { Invoke-RestMethod http://localhost:3000/health | Out-Null; break } catch { Start-Sleep -Milliseconds 500 }
        if ($i -eq 60) { throw 'the server did not answer' }
    }
    if (-not $env:NO_BROWSER) {
        foreach ($port in 5001, 5003, 5004, 5002) { Start-Process "http://localhost:$port" }
    }
    ''
    'Seller:  http://localhost:5001'
    'Buyer:   http://localhost:5003'
    'Carrier: http://localhost:5004'
    'Admin:   http://localhost:5002  (log in with 01000000009)'
    'Press Ctrl+C to stop.'
    Wait-Process -Id $running.Id
}
finally {
    $running | Where-Object { -not $_.HasExited } | Stop-Process -Force
}
