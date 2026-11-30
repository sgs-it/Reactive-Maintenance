$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$config = Join-Path $root '.local/rmcs-dev.env'
$origin = 'http://127.0.0.1:8080'
$email = 'developer@example.test'

$databaseLine = @(Get-Content -LiteralPath $config | Where-Object { $_ -match '^DATABASE_URL=' })
if ($databaseLine.Count -ne 1) { throw 'The local configuration needs one DATABASE_URL.' }
$databaseUrl = $databaseLine[0].Substring('DATABASE_URL='.Length)
$database = [Uri]$databaseUrl
if ($database.Scheme -ne 'postgresql' -or $database.Host -ne '127.0.0.1' -or
    $database.Port -ne 54369 -or $database.AbsolutePath -ne '/rmcs_dev') {
    throw 'This helper creates accounts only in the local rmcs_dev database.'
}

$listener = Get-NetTCPConnection -State Listen -LocalPort 8080 -ErrorAction SilentlyContinue |
    Where-Object LocalAddress -eq '127.0.0.1' | Select-Object -First 1
if (-not $listener) { throw 'Start the standalone RMCS app on port 8080 first.' }
$owner = Get-CimInstance Win32_Process -Filter "ProcessId=$($listener.OwningProcess)"
if ($owner.Name -ne 'node.exe' -or $owner.CommandLine -notmatch 'rmcs-dev\.env.*src[/\\]server\.ts') {
    throw 'The listener on port 8080 is not the standalone RMCS app.'
}

do {
    $secret = Read-Host 'Choose your local RMCS password' -AsSecureString
    $password = [System.Net.NetworkCredential]::new('', $secret).Password
    $secret.Dispose()
    $valid = $password.Length -ge 14 -and $password.Length -le 256 -and $password -ceq $password.Trim()
    if (-not $valid) { Write-Host 'Use 14 to 256 characters with no spaces at the beginning or end.' }
} until ($valid)

$variables = @{
    DATABASE_URL = $databaseUrl
    RMCS_AUTH_MODE = 'local'
    RMCS_DATABASE_MANAGED = 'false'
    RMCS_USER_EMAIL = $email
    RMCS_USER_NAME = 'Local RMCS Manager'
    RMCS_USER_ROLE = 'manager'
    RMCS_USER_PASSWORD = $password
}
$previous = @{}
Push-Location (Join-Path $root 'server')
try {
    foreach ($name in $variables.Keys) {
        $previous[$name] = [Environment]::GetEnvironmentVariable($name, 'Process')
        [Environment]::SetEnvironmentVariable($name, $variables[$name], 'Process')
    }
    node src/seed.ts
    if ($LASTEXITCODE -ne 0) { throw 'The local manager account could not be created.' }

    $body = @{ email = $email; password = $password } | ConvertTo-Json -Compress
    $signedIn = Invoke-RestMethod -Uri "$origin/api/login" -Method Post -ContentType 'application/json' -Body $body -TimeoutSec 10 -MaximumRedirection 0
    $headers = @{ Authorization = "Bearer $($signedIn.token)" }
    try {
        if ($signedIn.user.role -ne 'manager') { throw 'The verified account has an unexpected role.' }
        $null = Invoke-RestMethod -Uri "$origin/api/workspace" -Headers $headers -TimeoutSec 10 -MaximumRedirection 0
        Write-Host "Local manager sign-in and workspace verified for $email."
    } finally {
        $null = Invoke-RestMethod -Uri "$origin/api/logout" -Method Post -Headers $headers -TimeoutSec 10 -MaximumRedirection 0
    }
} finally {
    foreach ($name in $previous.Keys) {
        [Environment]::SetEnvironmentVariable($name, $previous[$name], 'Process')
    }
    Pop-Location
    Remove-Variable password, body, signedIn, headers, variables -ErrorAction SilentlyContinue
}
