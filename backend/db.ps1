# Private MySQL for development: own data folder, own port, this machine only.
# It never touches the MySQL service already installed on port 3306.
param([ValidateSet('start', 'stop')][string]$Action = 'start')
$ErrorActionPreference = 'Stop'

$bin = if ($env:MYSQL_BIN) { $env:MYSQL_BIN } else { 'C:\Program Files\MySQL\MySQL Server 8.0\bin' }
# Outside the project: OneDrive syncing a running database can corrupt it.
$root = Join-Path $env:LOCALAPPDATA 'torod-now-devdb'
$data = Join-Path $root 'data'
$port = 3307

function Test-Up {
    $client = New-Object System.Net.Sockets.TcpClient
    try { $client.Connect('127.0.0.1', $port); return $true } catch { return $false } finally { $client.Dispose() }
}

if ($Action -eq 'stop') {
    & "$bin\mysqladmin.exe" -uroot -h127.0.0.1 "-P$port" shutdown
    exit $LASTEXITCODE
}
if (Test-Up) { "dev MySQL already running on $port"; exit 0 }
New-Item -ItemType Directory -Force $root | Out-Null
if (-not (Test-Path $data)) {
    'creating the dev database folder...'
    & "$bin\mysqld.exe" --no-defaults --initialize-insecure "--datadir=$data"
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
}
$options = "--no-defaults `"--datadir=$data`" --port=$port --bind-address=127.0.0.1 --mysqlx=OFF --character-set-server=utf8mb4 `"--log-error=$root\mysqld.log`""
Start-Process "$bin\mysqld.exe" $options -WindowStyle Hidden
foreach ($i in 1..300) {
    if (Test-Up) { "dev MySQL running on $port"; exit 0 }
    Start-Sleep -Milliseconds 200
}
Write-Error "dev MySQL did not start, see $root\mysqld.log"
