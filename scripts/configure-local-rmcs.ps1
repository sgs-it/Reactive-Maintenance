$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$config = Join-Path $root '.local/rmcs-dev.env'
$pg = 'C:/Program Files/PostgreSQL/18/bin'
$devPort = '54369'
$devUser = 'rmcs_dev'

if (Test-Path -LiteralPath $config) {
    throw 'A local RMCS environment file already exists. Review it before changing its settings.'
}

& "$pg/pg_isready.exe" -h 127.0.0.1 -p $devPort -t 3
if ($LASTEXITCODE -ne 0) { throw 'Start the local RMCS PostgreSQL instance on port 54369 first.' }

$secret = Read-Host 'Enter the PostgreSQL password you set for rmcs_dev' -AsSecureString
$password = [System.Net.NetworkCredential]::new('', $secret).Password
if ([string]::IsNullOrEmpty($password)) { throw 'Enter the database password.' }

$previousPassword = [Environment]::GetEnvironmentVariable('PGPASSWORD', 'Process')
try {
    $env:PGPASSWORD = $password
    $connection = @('-X', '-qAt', '-w', '-h', '127.0.0.1', '-p', $devPort, '-U', $devUser)
    $exists = & "$pg/psql.exe" @connection -d postgres -c "SELECT 1 FROM pg_database WHERE datname = 'rmcs_dev'"
    if ($LASTEXITCODE -ne 0) { throw 'PostgreSQL rejected the connection. Check the local database password.' }
    if ($exists -ne '1') {
        & "$pg/createdb.exe" -w -h 127.0.0.1 -p $devPort -U $devUser rmcs_dev
        if ($LASTEXITCODE -ne 0) { throw 'Could not create the local rmcs_dev database.' }
    }

    $connectedDatabase = & "$pg/psql.exe" @connection -d rmcs_dev -c 'SELECT current_database()'
    if ($LASTEXITCODE -ne 0 -or $connectedDatabase -ne 'rmcs_dev') {
        throw 'Could not verify the local rmcs_dev database connection.'
    }

    $encoded = [Uri]::EscapeDataString($password)
    $settings = @(
        "DATABASE_URL=postgresql://rmcs_dev:${encoded}@127.0.0.1:${devPort}/rmcs_dev"
        'RMCS_AUTH_MODE=local'
        'RMCS_DATABASE_MANAGED=false'
        'HOST=127.0.0.1'
        'PORT=8080'
        'COMPANYCAM_KEY='
    )
    [IO.File]::WriteAllLines($config, $settings, [Text.UTF8Encoding]::new($false))
    Write-Host 'Saved .local/rmcs-dev.env and verified the local rmcs_dev database connection.'
} finally {
    [Environment]::SetEnvironmentVariable('PGPASSWORD', $previousPassword, 'Process')
    Remove-Variable password, encoded, settings -ErrorAction SilentlyContinue
    $secret.Dispose()
}
