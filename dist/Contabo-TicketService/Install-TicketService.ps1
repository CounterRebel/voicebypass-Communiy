#Requires -RunAsAdministrator
# Installs ticket_service (the per-account auto-auth ticket issuer) on this
# VPS, fronted by automatic, publicly-trusted HTTPS via Caddy. The owned
# voice.ut4convergence.com DNS record must point at this VPS before installation
# so Caddy can issue and renew its certificate.
#
# ticket_service.exe itself only ever listens on 127.0.0.1 -- it is never
# reachable except through Caddy's TLS front door.
[CmdletBinding()]
param()

$ErrorActionPreference = 'Stop'
$ticketPort = 8743
$installDirectory = Join-Path $env:ProgramFiles 'UT4VoiceTicketService'
$serviceSource = Join-Path $PSScriptRoot 'ticket_service.exe'
$serviceDestination = Join-Path $installDirectory 'ticket_service.exe'
$keyFile = Join-Path $installDirectory 'ticket-key.txt'
$launcherFile = Join-Path $installDirectory 'Start-TicketService.ps1'
$logFile = Join-Path $installDirectory 'ticket_service.log'
$taskName = 'UT4 Voice Ticket Service'
$caddyDirectory = Join-Path $installDirectory 'caddy'
$caddyExecutable = Join-Path $caddyDirectory 'caddy.exe'
$caddyfile = Join-Path $caddyDirectory 'Caddyfile'
$caddyLogFile = Join-Path $caddyDirectory 'caddy.log'
$caddyTaskName = 'UT4 Voice Ticket Service TLS Proxy'
$hostName = 'voice.ut4convergence.com'
$caddyDownloadUrl = 'https://github.com/caddyserver/caddy/releases/download/v2.8.4/caddy_2.8.4_windows_amd64.zip'

if (-not (Test-Path -LiteralPath $serviceSource)) {
	throw "ticket_service.exe must be in the same folder as this installer."
}

New-Item -ItemType Directory -Path $installDirectory -Force | Out-Null
New-Item -ItemType Directory -Path $caddyDirectory -Force | Out-Null
Copy-Item -LiteralPath $serviceSource -Destination $serviceDestination -Force

# VIVOX_TICKET_KEY only needs to exist on this one machine -- nothing else
# ever needs to know it, so generate it instead of asking the operator to
# invent or type one.
$keyBytes = New-Object byte[] 32
[Security.Cryptography.RandomNumberGenerator]::Fill($keyBytes)
$ticketKey = ($keyBytes | ForEach-Object { $_.ToString('x2') }) -join ''
[IO.File]::WriteAllText($keyFile, $ticketKey, [Text.Encoding]::ASCII)

& icacls.exe $keyFile /inheritance:r /grant:r '*S-1-5-18:F' '*S-1-5-32-544:F' | Out-Null
if ($LASTEXITCODE -ne 0) {
	throw 'Failed to secure ticket-key.txt permissions.'
}

$launcher = @'
$ErrorActionPreference = 'Stop'
$installDirectory = Split-Path -Parent $PSCommandPath
$keyFile = Join-Path $installDirectory 'ticket-key.txt'
$serviceExecutable = Join-Path $installDirectory 'ticket_service.exe'
$logFile = Join-Path $installDirectory 'ticket_service.log'
$env:VIVOX_TICKET_KEY = ([IO.File]::ReadAllText($keyFile)).Trim()
$env:TICKET_SERVICE_BIND_ADDRESS = '127.0.0.1'
$env:TICKET_SERVICE_PORT = '8743'
& $serviceExecutable *>> $logFile
exit $LASTEXITCODE
'@
[IO.File]::WriteAllText($launcherFile, $launcher, [Text.UTF8Encoding]::new($false))

$action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument ('-NoProfile -ExecutionPolicy Bypass -File "{0}"' -f $launcherFile)
$trigger = New-ScheduledTaskTrigger -AtStartup
$principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
$settings = New-ScheduledTaskSettingsSet -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1) -ExecutionTimeLimit ([TimeSpan]::Zero)
Register-ScheduledTask -TaskName $taskName -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Force | Out-Null
Start-ScheduledTask -TaskName $taskName

Write-Host 'Waiting for ticket_service to start listening on 127.0.0.1:8743...' -ForegroundColor Cyan
$listener = $null
for ($attempt = 0; $attempt -lt 10 -and -not $listener; $attempt++) {
	Start-Sleep -Seconds 1
	$listener = Get-NetTCPConnection -LocalPort $ticketPort -State Listen -ErrorAction SilentlyContinue
}
if (-not $listener) {
	throw "ticket_service did not begin listening. Check $logFile"
}

Write-Host 'Setting up the automatic HTTPS front door (Caddy)...' -ForegroundColor Cyan
if (-not (Test-Path -LiteralPath $caddyExecutable)) {
	$zipPath = Join-Path $caddyDirectory 'caddy.zip'
	Invoke-WebRequest -Uri $caddyDownloadUrl -OutFile $zipPath
	Expand-Archive -LiteralPath $zipPath -DestinationPath $caddyDirectory -Force
	Remove-Item -LiteralPath $zipPath -Force
}
if (-not (Test-Path -LiteralPath $caddyExecutable)) {
	throw "Caddy did not extract correctly into $caddyDirectory"
}

$caddyfileContent = @"
$hostName {
	tls {
		key_type rsa2048
		protocols tls1.2 tls1.3
		ciphers TLS_ECDHE_RSA_WITH_AES_128_GCM_SHA256 TLS_ECDHE_RSA_WITH_AES_256_GCM_SHA384 TLS_ECDHE_RSA_WITH_CHACHA20_POLY1305_SHA256 TLS_ECDHE_RSA_WITH_AES_128_CBC_SHA TLS_ECDHE_RSA_WITH_AES_256_CBC_SHA
	}
	reverse_proxy 127.0.0.1:$ticketPort
}
"@
[IO.File]::WriteAllText($caddyfile, $caddyfileContent, [Text.UTF8Encoding]::new($false))

$caddyLauncher = @'
$ErrorActionPreference = 'Stop'
$caddyDirectory = Split-Path -Parent $PSCommandPath
Set-Location $caddyDirectory
& .\caddy.exe run --config .\Caddyfile *>> .\caddy.log
exit $LASTEXITCODE
'@
$caddyLauncherFile = Join-Path $caddyDirectory 'Start-Caddy.ps1'
[IO.File]::WriteAllText($caddyLauncherFile, $caddyLauncher, [Text.UTF8Encoding]::new($false))

$caddyAction = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument ('-NoProfile -ExecutionPolicy Bypass -File "{0}"' -f $caddyLauncherFile)
$caddyTrigger = New-ScheduledTaskTrigger -AtStartup
Register-ScheduledTask -TaskName $caddyTaskName -Action $caddyAction -Trigger $caddyTrigger -Principal $principal -Settings $settings -Force | Out-Null
Start-ScheduledTask -TaskName $caddyTaskName

$firewallRuleName = 'UT4 Voice Ticket Service HTTPS 443'
Get-NetFirewallRule -DisplayName $firewallRuleName -ErrorAction SilentlyContinue | Remove-NetFirewallRule
New-NetFirewallRule -DisplayName $firewallRuleName -Direction Inbound -Action Allow -Protocol TCP -LocalPort 443 -Profile Any | Out-Null

# Caddy's automatic certificate issuance and renewal defaults to the ACME
# HTTP-01 challenge over port 80 (falling back to TLS-ALPN-01 on 443 alone is
# possible but less reliable for long-term renewal), so open 80 too.
$httpFirewallRuleName = 'UT4 Voice Ticket Service ACME HTTP 80'
Get-NetFirewallRule -DisplayName $httpFirewallRuleName -ErrorAction SilentlyContinue | Remove-NetFirewallRule
New-NetFirewallRule -DisplayName $httpFirewallRuleName -Direction Inbound -Action Allow -Protocol TCP -LocalPort 80 -Profile Any | Out-Null

Write-Host ''
Write-Host 'Waiting for Caddy to obtain a certificate and start listening on 443...' -ForegroundColor Cyan
$httpsUp = $false
for ($attempt = 0; $attempt -lt 30 -and -not $httpsUp; $attempt++) {
	Start-Sleep -Seconds 2
	try {
		Invoke-WebRequest -Uri "https://$hostName/enroll" -Method Post -Body '{}' -ContentType 'application/json' -UseBasicParsing -TimeoutSec 5 | Out-Null
		$httpsUp = $true
	} catch [System.Net.WebException] {
		# A 400 (missing exchange_code) means TLS + the proxy + the service are all working; keep it.
		if ($_.Exception.Response -and [int]$_.Exception.Response.StatusCode -ge 200) { $httpsUp = $true }
	} catch {
		# Certificate still being issued, or Caddy still starting up; keep waiting.
	}
}

Write-Host ''
if ($httpsUp) {
	Write-Host 'Installed successfully. ticket_service is reachable over HTTPS.' -ForegroundColor Green
} else {
	Write-Host "Installed, but could not yet confirm HTTPS is reachable. Check $caddyLogFile and $logFile." -ForegroundColor Yellow
}
Write-Host "Public endpoint: https://$hostName/enroll"
Write-Host "Install folder: $installDirectory"
Write-Host "Ticket service log: $logFile"
Write-Host "Caddy (TLS proxy) log: $caddyLogFile"
Write-Host ''
Write-Host 'On every player machine that runs tools/voice_login.exe, set:' -ForegroundColor Cyan
Write-Host "  setx VIVOX_TICKET_HOST $hostName"
Write-Host '(VIVOX_TICKET_PORT defaults to 443, so it does not need to be set.)'
Write-Host ''
Write-Host 'If this VPS has a Contabo cloud firewall assigned (separate from Windows' -ForegroundColor Yellow
Write-Host 'Firewall), also add Accept rules there for TCP 443 and TCP 80, or players' -ForegroundColor Yellow
Write-Host 'will not be able to reach this endpoint even though everything above' -ForegroundColor Yellow
Write-Host 'succeeded, and certificate renewal may fail later.' -ForegroundColor Yellow
