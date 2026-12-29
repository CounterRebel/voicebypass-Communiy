$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'Start-UT4Voice.ps1')
$script:GamePath = 'C:\Fixture\UE4-Win64-Shipping.exe'
$script:launches = @()
[Environment]::SetEnvironmentVariable('NCP_CONVERGENCE_MODE', 'disabled', 'Process')
[Environment]::SetEnvironmentVariable('NCP_CONVERGENCE_SESSION_FILE', 'C:\Fixture\isolated-session.bin', 'Process')
function Test-Path { return $true }
function Test-UT4GameRunning { return $false }
function Test-SavedVoiceAccount([string]$Directory) { return $true }
function Start-Process {
	param([string]$FilePath, [string[]]$ArgumentList, [string]$WindowStyle, [switch]$PassThru)
	$script:launches += [pscustomobject]@{
		FilePath = $FilePath
		Arguments = $ArgumentList
		Mode = [Environment]::GetEnvironmentVariable('NCP_CONVERGENCE_MODE', 'Process')
		SessionFile = [Environment]::GetEnvironmentVariable('NCP_CONVERGENCE_SESSION_FILE', 'Process')
	}
}
try {
	Start-VoiceClient
	if ($launches.Count -ne 2 -or
		[IO.Path]::GetFileName($launches[0].FilePath) -ne 'voice_login.exe' -or
		$launches[0].Arguments[0] -ne '--launch-game-ready' -or
		$launches[0].Arguments[1] -ne ('"' + $GamePath + '"') -or
		$launches[0].Mode -ne 'session' -or $launches[0].SessionFile -or
		$launches[1].Arguments -notmatch '-Overlay' -or
		$launches[1].Mode -ne 'disabled' -or $launches[1].SessionFile -ne 'C:\Fixture\isolated-session.bin' -or
		[Environment]::GetEnvironmentVariable('NCP_CONVERGENCE_MODE', 'Process') -ne 'disabled' -or
		[Environment]::GetEnvironmentVariable('NCP_CONVERGENCE_SESSION_FILE', 'Process') -ne 'C:\Fixture\isolated-session.bin') {
		throw ('Standalone launch mismatch: launches=' + ($launches | ConvertTo-Json -Compress -Depth 4) + '; mode=' + [Environment]::GetEnvironmentVariable('NCP_CONVERGENCE_MODE', 'Process') + '; session=' + [Environment]::GetEnvironmentVariable('NCP_CONVERGENCE_SESSION_FILE', 'Process'))
	}
} finally {
	[Environment]::SetEnvironmentVariable('NCP_CONVERGENCE_MODE', $null, 'Process')
	[Environment]::SetEnvironmentVariable('NCP_CONVERGENCE_SESSION_FILE', $null, 'Process')
}
Write-Output 'PASS: standalone launch starts the game helper and overlay with isolated launcher state restored.'
