# Builds what the screen test needs, apart from the copies start.cmd uses.
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot
dotnet publish "$root\backend\src\Torod.Api" -c Release -o "$PSScriptRoot\build\server" -v q --nologo
if ($LASTEXITCODE -ne 0) { throw 'the server did not build' }
foreach ($name in 'app', 'admin') {
    Push-Location "$root\$name"
    # No place search in the test: its answers would change what the address field holds.
    flutter build web --no-web-resources-cdn --no-wasm-dry-run --dart-define=SEMANTICS=true `
        --dart-define=API_URL=http://localhost:3100/ --dart-define=GEOCODE_URL= -o "$PSScriptRoot\build\$name"
    $failed = $LASTEXITCODE -ne 0
    Pop-Location
    if ($failed) { throw "$name did not build" }
}
