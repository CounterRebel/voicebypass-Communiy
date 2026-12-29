[CmdletBinding()]
param(
	[string]$DataDirectory = (Join-Path $env:ProgramData 'UT4VoiceServer'),
	[string]$ProgramDirectory = (Join-Path $env:ProgramFiles 'UT4VoiceServer'),
	[string[]]$TaskNames = @('UT4 Voice Relay', 'UT4 Voice Ticket Service', 'UT4 Voice Ticket Service TLS Proxy'),
	[string[]]$LogFiles = @('relay.log', 'relay-error.log', 'ticket_service.log', 'ticket_service-error.log', 'caddy-output.log', 'caddy.log')
)

$ErrorActionPreference = 'Stop'
$restartTasks = @()
$processPaths = @(
	(Join-Path $ProgramDirectory 'relay_server.exe'),
	(Join-Path $ProgramDirectory 'ticket_service.exe'),
	(Join-Path $ProgramDirectory 'caddy.exe')
) | ForEach-Object { [IO.Path]::GetFullPath($_) }

try {
	foreach ($taskName in $TaskNames) {
		$task = Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue
		if ($task -and $task.State -eq 'Running') { $restartTasks += $taskName }
		if ($task) { Stop-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue }
	}

	$deadline = (Get-Date).AddSeconds(30)
	do {
		$ownedProcesses = @(Get-CimInstance Win32_Process -ErrorAction Stop | Where-Object {
			$_.ExecutablePath -and $processPaths -contains [IO.Path]::GetFullPath($_.ExecutablePath)
		})
		foreach ($process in $ownedProcesses) {
			Stop-Process -Id $process.ProcessId -Force -ErrorAction SilentlyContinue
		}
		if ($ownedProcesses.Count -eq 0) { break }
		Start-Sleep -Milliseconds 200
	} while ((Get-Date) -lt $deadline)

	$remaining = @(Get-CimInstance Win32_Process -ErrorAction Stop | Where-Object {
		$_.ExecutablePath -and $processPaths -contains [IO.Path]::GetFullPath($_.ExecutablePath)
	})
	if ($remaining.Count -gt 0) { throw 'Server processes did not release their log handles; log files were not cleared.' }

	foreach ($name in $LogFiles) {
		$path = Join-Path $DataDirectory $name
		if (Test-Path -LiteralPath $path -PathType Leaf) { Clear-Content -LiteralPath $path -Force }
	}
} finally {
	foreach ($taskName in $restartTasks) {
		Start-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue
	}
}