param(
    [string]$Ip
)

$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$envFile = Join-Path $repoRoot '.env'

if (-not (Test-Path -LiteralPath $envFile -PathType Leaf)) {
    throw "Root .env file not found: $envFile"
}

Get-Content -LiteralPath $envFile | ForEach-Object {
    if ($_ -match '^\s*([^#=\s]+)\s*=\s*(.*?)\s*$') {
        $name = $matches[1]
        $value = $matches[2]
        if ($value.Length -ge 2 -and
            (($value.StartsWith('"') -and $value.EndsWith('"')) -or
                ($value.StartsWith("'") -and $value.EndsWith("'")))) {
            $value = $value.Substring(1, $value.Length - 2)
        }
        [Environment]::SetEnvironmentVariable($name, $value, 'Process')
    }
}

function Test-PrivateIPv4 {
    param([string]$Address)

    $parsed = $null
    if (-not [System.Net.IPAddress]::TryParse($Address, [ref]$parsed) -or
        $parsed.AddressFamily -ne [System.Net.Sockets.AddressFamily]::InterNetwork -or
        [System.Net.IPAddress]::IsLoopback($parsed)) {
        return $false
    }

    $octets = $Address.Split('.') | ForEach-Object { [int]$_ }
    if ($octets[0] -eq 10) {
        return $octets[1] -ne 2 -or $octets[2] -ne 0
    }
    return ($octets[0] -eq 172 -and $octets[1] -ge 16 -and $octets[1] -le 31) -or
        ($octets[0] -eq 192 -and $octets[1] -eq 168)
}

if ([string]::IsNullOrWhiteSpace($Ip)) {
    $excludedAdapter = '(?i)(vpn|virtual|vbox|virtualbox|vmware|hyper-v|wsl|docker|container|loopback|tailscale|zerotier|wireguard|tap|tunnel|openvpn|anyconnect|fortinet|globalprotect|pulse|hamachi|bridge)'
    $candidates = foreach ($configuration in Get-NetIPConfiguration) {
        if (-not $configuration.IPv4Address -or
            ($configuration.NetAdapter -and $configuration.NetAdapter.Status -ne 'Up')) {
            continue
        }

        $adapter = Get-NetAdapter -Name $configuration.InterfaceAlias -ErrorAction SilentlyContinue
        $description = if ($adapter) { $adapter.InterfaceDescription } else { '' }
        if ($configuration.InterfaceAlias -match $excludedAdapter -or $description -match $excludedAdapter) {
            continue
        }

        foreach ($address in $configuration.IPv4Address) {
            if (-not (Test-PrivateIPv4 $address.IPAddress)) {
                continue
            }

            $octets = $address.IPAddress.Split('.')
            if ($octets[0] -eq '10' -and $octets[1] -eq '2' -and $octets[2] -eq '0') {
                continue
            }

            [pscustomobject]@{
                Address = $address.IPAddress
                HasGateway = [bool]$configuration.IPv4DefaultGateway
                IsWifi = $configuration.InterfaceAlias -match '(?i)wi-?fi|wireless'
            }
        }
    }

    $selected = $candidates | Sort-Object `
        @{ Expression = { $_.HasGateway }; Descending = $true },
        @{ Expression = { $_.IsWifi }; Descending = $true } |
        Select-Object -First 1
    if (-not $selected) {
        throw 'No suitable private LAN IPv4 address was found. Connect to Wi-Fi/Ethernet or pass -Ip.'
    }
    $Ip = $selected.Address
}
else {
    $parsedIp = $null
    if (-not [System.Net.IPAddress]::TryParse($Ip, [ref]$parsedIp) -or
        $parsedIp.AddressFamily -ne [System.Net.Sockets.AddressFamily]::InterNetwork -or
        [System.Net.IPAddress]::IsLoopback($parsedIp)) {
        throw "The -Ip value must be a non-loopback IPv4 address: $Ip"
    }
}

$env:ENV = 'development'
$env:PUBLIC_URL = "http://${Ip}:3000"
$env:API_URL = "http://${Ip}:8080/api/v1"
$env:INTERNAL_API_URL = 'http://127.0.0.1:8080/api/v1'
$env:ALLOWED_ORIGINS = "http://${Ip}:3000"
$env:COOKIE_DOMAIN = ''
$env:COOKIE_SECURE = 'auto'

$backendPath = Join-Path $repoRoot 'backend'
$frontendPath = Join-Path $repoRoot 'frontend'
$listeningPorts = Get-NetTCPConnection -State Listen |
    Where-Object { $_.LocalPort -in 8080, 3000 } |
    Select-Object -ExpandProperty LocalPort -Unique
if ($listeningPorts) {
    $portList = ($listeningPorts | Sort-Object | ForEach-Object { "$_" }) -join ', '
    throw "Cannot start LAN services: port(s) $portList are already in use. Stop the listening process(es) and retry."
}

$env:PORT = '8080'
Start-Process -FilePath 'powershell.exe' `
    -WorkingDirectory $backendPath `
    -ArgumentList @('-NoExit', '-Command', 'go run .\cmd\app')
Start-Process -FilePath 'powershell.exe' `
    -WorkingDirectory $frontendPath `
    -ArgumentList @('-NoExit', '-Command', 'Remove-Item Env:PORT; npm.cmd run dev -- --hostname 0.0.0.0 --port 3000')

Write-Host "Phone URL: $($env:PUBLIC_URL)"

$psql = Get-Command psql.exe -ErrorAction SilentlyContinue
if (-not $psql) {
    Write-Warning 'psql.exe is unavailable; the table URL cannot be determined automatically.'
    Write-Host 'Open the venue dashboard and use an active table QR code.'
    exit 0
}

$dbHost = if ($env:DB_HOST) { $env:DB_HOST } else { 'localhost' }
$dbPort = if ($env:DB_PORT) { $env:DB_PORT } else { '5432' }
$dbUser = if ($env:DB_USER) { $env:DB_USER } else { 'namakdan' }
$dbName = if ($env:DB_NAME) { $env:DB_NAME } else { 'namakdan' }
$query = 'SELECT t.table_code FROM tables t JOIN businesses b ON b.id = t.business_id WHERE t.is_active = TRUE AND b.is_active = TRUE ORDER BY b.is_demo DESC, t.id LIMIT 1;'
$env:PGPASSWORD = $env:DB_PASSWORD
$env:PGSSLMODE = if ($env:DB_SSLMODE) { $env:DB_SSLMODE } else { 'require' }
$tableCode = $null

try {
    for ($attempt = 0; $attempt -lt 30 -and -not $tableCode; $attempt++) {
        $result = & $psql.Source -X -A -t -v ON_ERROR_STOP=1 `
            -h $dbHost -p $dbPort -U $dbUser -d $dbName -c $query 2>$null
        if ($LASTEXITCODE -ne 0) {
            Write-Warning 'The active demo table lookup failed; check PostgreSQL and the DB_* values in root .env.'
            break
        }

        $tableCode = ($result | Where-Object { -not [string]::IsNullOrWhiteSpace($_) } |
            Select-Object -First 1)
        if (-not $tableCode -and $attempt -lt 29) {
            Start-Sleep -Seconds 3
        }
    }
}
finally {
    Remove-Item Env:\PGPASSWORD -ErrorAction SilentlyContinue
    Remove-Item Env:\PGSSLMODE -ErrorAction SilentlyContinue
}

if ($tableCode) {
    $tableCode = $tableCode.Trim()
    Write-Host "Table URL (first active table; demo tables preferred): $($env:PUBLIC_URL)/t/$tableCode"
}
else {
    Write-Host 'Table URL: unavailable (no active table code was found). After creating or seeding a table, rerun this script or use a table QR code in the venue dashboard.'
}
