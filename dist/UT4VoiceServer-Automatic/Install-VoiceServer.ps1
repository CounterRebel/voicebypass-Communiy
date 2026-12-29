#Requires -RunAsAdministrator
[CmdletBinding()]
param(
	[ValidateRange(0, 65535)]
	[int]$ObserverPort = 0,
	[string]$ObserverAccountId = '',
	[string]$ObserverBindAddress = '',
	[string]$ObserverRemoteAddress = '',
	[switch]$DisableObserver
)
$ErrorActionPreference = 'Stop'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$root = Join-Path $env:ProgramFiles 'UT4VoiceServer'
$data = Join-Path $env:ProgramData 'UT4VoiceServer'
$hostName = 'voice.ut4convergence.com'
$tasks = @('UT4 Voice Relay', 'UT4 Voice Ticket Service', 'UT4 Voice Ticket Service TLS Proxy')
$logCleanupTaskName = 'UT4 Voice Server Log Cleanup'
$keyRotationTaskName = 'UT4 Voice Server Key Rotation'
foreach ($name in @('relay_server.exe', 'ticket_service.exe', 'Manage-VoiceBans.ps1', 'Rotate-VoiceServerKeys.ps1', 'Auto-RotateVoiceServerKeys.ps1', 'Clear-VoiceServerLogs.ps1')) {
	if (-not (Test-Path -LiteralPath (Join-Path $PSScriptRoot $name))) { throw "Missing bundled $name. Extract the complete ZIP first." }
}
if ($ObserverPort -gt 0) {
	foreach ($name in @('observer_client.exe','Get-UT4RosterSnapshot.ps1')) {
		if (-not (Test-Path -LiteralPath (Join-Path $PSScriptRoot $name))) { throw "Observer mode requires bundled $name." }
	}
}
New-Item -ItemType Directory -Path $root,$data -Force | Out-Null
& icacls.exe $data /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' | Out-Null
if ($LASTEXITCODE -ne 0) { throw 'Could not protect server credentials directory.' }
function Ensure-Key([string]$path) {
	if (Test-Path -LiteralPath $path) {
		if (([IO.File]::ReadAllText($path)).Trim() -notmatch '^[0-9a-fA-F]{64}$') { throw "Invalid existing credential file: $path. Not replacing it." }
		return
	}
	$bytes = New-Object byte[] 32
	$rng = [Security.Cryptography.RandomNumberGenerator]::Create()
	try { $rng.GetBytes($bytes) } finally { $rng.Dispose() }
	[IO.File]::WriteAllText($path, (($bytes | ForEach-Object { $_.ToString('x2') }) -join ''))
	[Array]::Clear($bytes,0,$bytes.Length)
}
function Get-ObserverFirewallPlan {
	param(
		[int]$PreviousPort,
		[bool]$OptionsSpecified,
		[bool]$Disable,
		[int]$Port,
		[string]$BindAddress,
		[string]$RemoteAddress
	)
	$removePorts = @()
	$addPort = 0
	$addRemoteAddress = ''
	if ($OptionsSpecified -or $Disable) {
		if ($PreviousPort -gt 0) { $removePorts = @($PreviousPort) }
		if (-not $Disable -and $Port -gt 0 -and $BindAddress -and $BindAddress -ne '127.0.0.1') {
			$addPort = $Port
			$addRemoteAddress = $RemoteAddress
		}
	}
	[pscustomobject]@{ RemovePorts = $removePorts; AddPort = $addPort; AddRemoteAddress = $addRemoteAddress }
}
Ensure-Key (Join-Path $data 'relay-key.txt')
Ensure-Key (Join-Path $data 'ticket-key.txt')
$observerConfig = Join-Path $data 'observer-config.txt'
$previousObserverPort = 0
if (Test-Path -LiteralPath $observerConfig) {
	$previousObserverLines = @(Get-Content -LiteralPath $observerConfig)
	if ($previousObserverLines.Count -gt 0 -and $previousObserverLines[0] -match '^\d+$') { $previousObserverPort = [int]$previousObserverLines[0] }
}
$observerOptionsSpecified = $ObserverPort -gt 0 -or $ObserverAccountId -or $ObserverBindAddress -or $ObserverRemoteAddress
if ($DisableObserver) {
	if ($ObserverPort -gt 0 -or $ObserverAccountId -or $ObserverBindAddress -or $ObserverRemoteAddress) {
		throw 'Do not combine -DisableObserver with observer configuration parameters.'
	}
	Remove-Item -LiteralPath $observerConfig -Force -ErrorAction SilentlyContinue
} elseif ($ObserverPort -gt 0 -and $ObserverAccountId) {
	if ($ObserverAccountId -notmatch '^[0-9a-fA-F]{32}$') { throw '-ObserverAccountId must be exactly 32 hexadecimal characters.' }
	if ($ObserverBindAddress) {
		$parsedObserverAddress = $null
		if (-not [Net.IPAddress]::TryParse($ObserverBindAddress, [ref]$parsedObserverAddress) -or
			$parsedObserverAddress.AddressFamily -ne [Net.Sockets.AddressFamily]::InterNetwork) {
			throw '-ObserverBindAddress must be a valid IPv4 address.'
		}
	}
	if ($ObserverBindAddress -and $ObserverBindAddress -ne '127.0.0.1') {
		$parsedRemoteAddress = $null
		if (-not $ObserverRemoteAddress -or
			-not [Net.IPAddress]::TryParse($ObserverRemoteAddress, [ref]$parsedRemoteAddress) -or
			$parsedRemoteAddress.AddressFamily -ne [Net.Sockets.AddressFamily]::InterNetwork) {
			throw 'A non-loopback observer bind requires a valid IPv4 -ObserverRemoteAddress for firewall restriction.'
		}
	} elseif ($ObserverRemoteAddress) {
		throw '-ObserverRemoteAddress is only used with a non-loopback -ObserverBindAddress.'
	}
	[IO.File]::WriteAllLines($observerConfig, @($ObserverPort.ToString(),$ObserverAccountId,$ObserverBindAddress), [Text.Encoding]::ASCII)
} elseif ($ObserverPort -gt 0 -or $ObserverAccountId -or $ObserverBindAddress -or $ObserverRemoteAddress) {
	throw 'Supply both -ObserverPort and -ObserverAccountId to enable observer routing; -ObserverBindAddress and -ObserverRemoteAddress are optional.'
}
$banList = Join-Path $data 'voice-bans.txt'
if (-not (Test-Path -LiteralPath $banList)) { [IO.File]::WriteAllText($banList, '', [Text.Encoding]::ASCII) }
foreach ($task in $tasks + @($logCleanupTaskName,$keyRotationTaskName)) {
	if (Get-ScheduledTask -TaskName $task -ErrorAction SilentlyContinue) { Stop-ScheduledTask -TaskName $task }
}
Start-Sleep -Seconds 2
foreach ($name in @('relay_server.exe', 'ticket_service.exe', 'Manage-VoiceBans.ps1', 'Rotate-VoiceServerKeys.ps1', 'Auto-RotateVoiceServerKeys.ps1', 'Clear-VoiceServerLogs.ps1')) { Copy-Item -LiteralPath (Join-Path $PSScriptRoot $name) -Destination (Join-Path $root $name) -Force }
$caddy = Join-Path $root 'caddy.exe'
if (-not (Test-Path -LiteralPath $caddy)) {
	$base = 'https://github.com/caddyserver/caddy/releases/download/v2.8.4'
	$archiveName = 'caddy_2.8.4_windows_amd64.zip'
	$archive = Join-Path $root $archiveName
	$checksums = Join-Path $root 'caddy-checksums.txt'
	Invoke-WebRequest "$base/$archiveName" -OutFile $archive -UseBasicParsing
	Invoke-WebRequest "$base/caddy_2.8.4_checksums.txt" -OutFile $checksums -UseBasicParsing
	$entry = @(Get-Content $checksums | Where-Object { $_ -match ('\s+' + [regex]::Escape($archiveName) + '$') })
	if ($entry.Count -ne 1) { throw 'Caddy checksum entry missing or ambiguous.' }
	$expected = ($entry[0] -split '\s+')[0]
	if ($expected -notmatch '^[0-9a-fA-F]{128}$' -or (Get-FileHash $archive -Algorithm SHA512).Hash -ne $expected) { throw 'Caddy download checksum mismatch.' }
	Expand-Archive -LiteralPath $archive -DestinationPath $root -Force
	Remove-Item -LiteralPath $archive,$checksums
}
$caddyfile = @"
{
	auto_https disable_redirects
	admin off
}
$hostName {
	tls {
		issuer acme {
			disable_http_challenge
		}
	}
	reverse_proxy 127.0.0.1:8743
}
"@
[IO.File]::WriteAllText((Join-Path $root 'Caddyfile'),$caddyfile)
& $caddy validate --config (Join-Path $root 'Caddyfile') --adapter caddyfile
if ($LASTEXITCODE -ne 0) { throw 'Caddy configuration validation failed.' }
$launcher = @'
param([ValidateSet('relay','ticket','tls')][string]$Mode)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSCommandPath
$data = Join-Path $env:ProgramData 'UT4VoiceServer'
if ($Mode -eq 'tls') {
	$env:XDG_DATA_HOME = $data
	$process = Start-Process -FilePath "$root\caddy.exe" -ArgumentList @('run','--config',('"{0}"' -f "$root\Caddyfile"),'--adapter','caddyfile') -RedirectStandardOutput "$data\caddy-output.log" -RedirectStandardError "$data\caddy.log" -NoNewWindow -Wait -PassThru
} else {
	$env:VIVOX_RELAY_KEY = ([IO.File]::ReadAllText("$data\relay-key.txt")).Trim()
	$env:VIVOX_TICKET_KEY = ([IO.File]::ReadAllText("$data\ticket-key.txt")).Trim()
	$relayKeyPrevious = Join-Path $data 'relay-key-previous.txt'
	$ticketKeyPrevious = Join-Path $data 'ticket-key-previous.txt'
	if (Test-Path -LiteralPath $relayKeyPrevious) { $env:VIVOX_RELAY_KEY_PREVIOUS = ([IO.File]::ReadAllText($relayKeyPrevious)).Trim() }
	if (Test-Path -LiteralPath $ticketKeyPrevious) { $env:VIVOX_TICKET_KEY_PREVIOUS = ([IO.File]::ReadAllText($ticketKeyPrevious)).Trim() }
	if ($Mode -eq 'relay') {
		$env:VIVOX_BAN_LIST = "$data\voice-bans.txt"
		Remove-Item Env:VIVOX_OBSERVER_PORT,Env:VIVOX_OBSERVER_ACCOUNT_ID,Env:VIVOX_OBSERVER_BIND_ADDRESS -ErrorAction SilentlyContinue
		$observerConfig = Join-Path $data 'observer-config.txt'
		if (Test-Path -LiteralPath $observerConfig) {
			$observerLines = @(Get-Content -LiteralPath $observerConfig)
			$observerAddress = $null
			if ($observerLines.Count -ne 3 -or $observerLines[0] -notmatch '^\d+$' -or
				[int]$observerLines[0] -lt 1 -or [int]$observerLines[0] -gt 65535 -or
				$observerLines[1] -notmatch '^[0-9a-fA-F]{32}$' -or
				($observerLines[2] -and -not [Net.IPAddress]::TryParse($observerLines[2], [ref]$observerAddress)) -or
				($observerAddress -and $observerAddress.AddressFamily -ne [Net.Sockets.AddressFamily]::InterNetwork)) {
				throw 'Invalid observer-config.txt; reinstall with valid observer settings or remove the file to disable observer mode.'
			}
			$env:VIVOX_OBSERVER_PORT = $observerLines[0]
			$env:VIVOX_OBSERVER_ACCOUNT_ID = $observerLines[1]
			if ($observerLines[2]) { $env:VIVOX_OBSERVER_BIND_ADDRESS = $observerLines[2] }
		}
		$process = Start-Process -FilePath "$root\relay_server.exe" -ArgumentList @('52020','0.0.0.0') -RedirectStandardOutput "$data\relay.log" -RedirectStandardError "$data\relay-error.log" -NoNewWindow -Wait -PassThru
	} else {
		$env:TICKET_SERVICE_BIND_ADDRESS = '127.0.0.1'
		$env:TICKET_SERVICE_PORT = '8743'
		$env:CONVERGENCE_BAN_LIST = "$data\voice-bans.txt"
		$process = Start-Process -FilePath "$root\ticket_service.exe" -RedirectStandardOutput "$data\ticket_service.log" -RedirectStandardError "$data\ticket_service-error.log" -NoNewWindow -Wait -PassThru
	}
}
exit $process.ExitCode
'@
[IO.File]::WriteAllText((Join-Path $root 'Start-VoiceServer.ps1'),$launcher)
foreach ($port in @(443,52020)) {
	$name = "UT4 Automatic Voice TCP $port"
	Get-NetFirewallRule -DisplayName $name -ErrorAction SilentlyContinue | Remove-NetFirewallRule
	New-NetFirewallRule -DisplayName $name -Direction Inbound -Action Allow -Protocol TCP -LocalPort $port -Profile Any | Out-Null
}
$observerFirewallPlan = Get-ObserverFirewallPlan -PreviousPort $previousObserverPort `
	-OptionsSpecified ([bool]$observerOptionsSpecified) -Disable ([bool]$DisableObserver) `
	-Port $ObserverPort -BindAddress $ObserverBindAddress -RemoteAddress $ObserverRemoteAddress
foreach ($port in $observerFirewallPlan.RemovePorts) {
	Get-NetFirewallRule -DisplayName "UT4 Automatic Voice TCP $port" -ErrorAction SilentlyContinue | Remove-NetFirewallRule
}
if ($observerFirewallPlan.AddPort -gt 0) {
	$name = "UT4 Automatic Voice TCP $($observerFirewallPlan.AddPort)"
	Get-NetFirewallRule -DisplayName $name -ErrorAction SilentlyContinue | Remove-NetFirewallRule
	New-NetFirewallRule -DisplayName $name -Direction Inbound -Action Allow -Protocol TCP `
		-LocalPort $observerFirewallPlan.AddPort -RemoteAddress $observerFirewallPlan.AddRemoteAddress -Profile Any | Out-Null
}
$principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
$settings = New-ScheduledTaskSettingsSet -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1) -ExecutionTimeLimit ([TimeSpan]::Zero)
$modes = @('relay','ticket','tls')
for ($i=0; $i -lt $tasks.Count; $i++) {
	$arguments = '-NoProfile -ExecutionPolicy Bypass -File "{0}\Start-VoiceServer.ps1" -Mode {1}' -f $root,$modes[$i]
	$action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument $arguments
	Register-ScheduledTask -TaskName $tasks[$i] -Action $action -Trigger (New-ScheduledTaskTrigger -AtStartup) -Principal $principal -Settings $settings -Force | Out-Null
	Start-ScheduledTask -TaskName $tasks[$i]
}
$logCleanupArguments = '-NoProfile -ExecutionPolicy Bypass -File "{0}\Clear-VoiceServerLogs.ps1" -DataDirectory "{1}"' -f $root,$data
$logCleanupAction = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument $logCleanupArguments
$logCleanupTrigger = New-ScheduledTaskTrigger -Once -At (Get-Date).AddHours(48) -RepetitionInterval (New-TimeSpan -Hours 48) -RepetitionDuration (New-TimeSpan -Days 3650)
Register-ScheduledTask -TaskName $logCleanupTaskName -Action $logCleanupAction -Trigger $logCleanupTrigger -Principal $principal -Settings $settings -Force | Out-Null
$keyRotationArguments = '-NoProfile -ExecutionPolicy Bypass -File "{0}\Auto-RotateVoiceServerKeys.ps1" -RotationIntervalDays 30 -GracePeriodHours 48' -f $root
$keyRotationAction = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument $keyRotationArguments
$keyRotationTrigger = New-ScheduledTaskTrigger -Once -At (Get-Date).AddDays(1).AddHours(1) -RepetitionInterval (New-TimeSpan -Days 1) -RepetitionDuration (New-TimeSpan -Days 3650)
Register-ScheduledTask -TaskName $keyRotationTaskName -Action $keyRotationAction -Trigger $keyRotationTrigger -Principal $principal -Settings $settings -Force | Out-Null
foreach ($port in @(52020,8743,443)) {
	$listener = $null
	for ($attempt=0; $attempt -lt 20 -and -not $listener; $attempt++) {
		Start-Sleep -Seconds 1
		$listener = Get-NetTCPConnection -LocalPort $port -State Listen -ErrorAction SilentlyContinue
	}
	if (-not $listener) { throw "Service did not listen on $port. Check logs in $data." }
}
$ready = $false
for ($attempt=0; $attempt -lt 30 -and -not $ready; $attempt++) {
	try {
		Invoke-WebRequest -Uri "https://$hostName/enroll" -Method Post -ContentType 'application/json' -Body '{}' -UseBasicParsing -TimeoutSec 5 | Out-Null
		throw 'Unexpected successful response to an empty enrollment request.'
	} catch [Net.WebException] {
		if ($_.Exception.Response -and [int]$_.Exception.Response.StatusCode -eq 400) { $ready=$true }
		else { Write-Host "Waiting for trusted HTTPS: $($_.Exception.Message)" }
	}
	if (-not $ready) { Start-Sleep -Seconds 2 }
}
if (-not $ready) { throw "HTTPS is not verified. Check $data\caddy.log and inbound TCP 443 in Contabo. Do not distribute the client yet." }
Write-Host 'Relay and ticket service installed; trusted HTTPS verified. No key entry required.' -ForegroundColor Green
Write-Host "Endpoint: https://$hostName/enroll"
Write-Host "Logs: $data"
Write-Host 'Now test TCP 52020 from the gaming PC and use the compatible account-bound client.'
Write-Host 'Relay and ticket keys rotate automatically every 30 days with a 48-hour compatibility window.'
Write-Host 'Relay and service logs are cleared every 48 hours; this briefly restarts services.'
Write-Host 'Rotate-VoiceServerKeys.ps1 remains available for immediate manual rotation after a suspected leak.'
if ($ObserverPort -gt 0) { Write-Host "Trusted observer team routing is enabled on port $ObserverPort. Team audio fails closed until the configured observer connects. The roster sampler is experimental and must be explicitly trusted." -ForegroundColor Yellow }
