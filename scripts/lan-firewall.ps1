#Requires -RunAsAdministrator
param(
    [switch]$Remove
)

$ErrorActionPreference = 'Stop'
$rules = @(
    @{ Name = 'NamakdanLAN-TCP-3000'; Port = 3000 },
    @{ Name = 'NamakdanLAN-TCP-8080'; Port = 8080 }
)

foreach ($rule in $rules) {
    if ($Remove) {
        Get-NetFirewallRule -Name $rule.Name -ErrorAction SilentlyContinue |
            Remove-NetFirewallRule
        continue
    }

    Get-NetFirewallRule -Name $rule.Name -ErrorAction SilentlyContinue |
        Remove-NetFirewallRule
    New-NetFirewallRule `
        -Name $rule.Name `
        -DisplayName 'Namakdan LAN' `
        -Direction Inbound `
        -Action Allow `
        -Protocol TCP `
        -LocalPort $rule.Port `
        -Profile Private `
        -Enabled True | Out-Null
}

if ($Remove) {
    Write-Host 'Removed Namakdan LAN firewall rules.'
}
else {
    Write-Host 'Added Namakdan LAN inbound TCP rules for ports 3000 and 8080 (Private profile only).'
}
