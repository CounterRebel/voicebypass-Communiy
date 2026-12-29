[CmdletBinding()]
param(
	[string]$OutputDirectory = '',
	[string]$BuildDirectory = '',
	[string]$CMakeExecutable = 'cmake.exe'
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
if ([string]::IsNullOrWhiteSpace($OutputDirectory)) { $OutputDirectory = Join-Path $root 'dist' }
elseif (-not [IO.Path]::IsPathRooted($OutputDirectory)) { $OutputDirectory = Join-Path $root $OutputDirectory }
if ([string]::IsNullOrWhiteSpace($BuildDirectory)) { $BuildDirectory = Join-Path $root 'build-server-package' }
elseif (-not [IO.Path]::IsPathRooted($BuildDirectory)) { $BuildDirectory = Join-Path $root $BuildDirectory }
$cmake = Get-Command $CMakeExecutable -CommandType Application -ErrorAction SilentlyContinue
if (-not $cmake) { throw 'CMake was not found. Add cmake.exe to PATH or pass -CMakeExecutable with its full path.' }
$package = Join-Path $OutputDirectory 'UT4VoiceServer-Automatic'
$null = New-Item -ItemType Directory -Force -Path $OutputDirectory,$package,$BuildDirectory
$fingerprintScript = Join-Path $PSScriptRoot 'Get-VoiceServerSourceFingerprint.ps1'
$sourceSnapshotBefore = (& $fingerprintScript -Root $root | ConvertFrom-Json)
& $cmake.Source -S $root -B $BuildDirectory -A x64
if ($LASTEXITCODE -ne 0) { throw 'Server-package CMake configure failed.' }
& $cmake.Source --build $BuildDirectory --config Release --target relay_server ticket_service observer_client
if ($LASTEXITCODE -ne 0) { throw 'Relay, ticket-service, or observer-client build failed.' }
foreach ($name in @('relay_server.exe','ticket_service.exe','observer_client.exe')) {
	Copy-Item -LiteralPath (Join-Path $BuildDirectory "Release\$name") -Destination (Join-Path $package $name) -Force
}
Copy-Item -LiteralPath (Join-Path $root 'tools\Get-UT4RosterSnapshot.ps1') -Destination (Join-Path $package 'Get-UT4RosterSnapshot.ps1') -Force
$sourceSnapshotAfter = (& $fingerprintScript -Root $root | ConvertFrom-Json)
if ($sourceSnapshotBefore.sha256 -ne $sourceSnapshotAfter.sha256) {
	throw 'Source inputs changed during the package build; discard this package and rebuild from a stable source snapshot.'
}
Write-Output "Source snapshot: $($sourceSnapshotAfter.algorithm) $($sourceSnapshotAfter.sha256) ($($sourceSnapshotAfter.file_count) files)"
$manifest = @(
	"source_commit=$((& git -C $root rev-parse HEAD).Trim())"
	"source_worktree_dirty=$([bool]((& git -C $root status --porcelain).Trim()))"
	'source_snapshot_algorithm=sha256-path-content-ordinal-v2'
	"source_snapshot_sha256=$($sourceSnapshotAfter.sha256)"
	"source_snapshot_file_count=$($sourceSnapshotAfter.file_count)"
	'source_snapshot_scope=CMakeLists.txt,README.md,relay/,ticket_service/,tools/,dist/UT4VoiceServer-Automatic/; generated binaries, ZIPs and BUILD-MANIFEST.txt excluded'
	"relay_server_sha256=$((Get-FileHash (Join-Path $package 'relay_server.exe') -Algorithm SHA256).Hash)"
	"ticket_service_sha256=$((Get-FileHash (Join-Path $package 'ticket_service.exe') -Algorithm SHA256).Hash)"
	"observer_client_sha256=$((Get-FileHash (Join-Path $package 'observer_client.exe') -Algorithm SHA256).Hash)"
	"roster_snapshot_script_sha256=$((Get-FileHash (Join-Path $package 'Get-UT4RosterSnapshot.ps1') -Algorithm SHA256).Hash)"
	"installer_sha256=$((Get-FileHash (Join-Path $package 'Install-VoiceServer.ps1') -Algorithm SHA256).Hash)"
	"key_rotation_sha256=$((Get-FileHash (Join-Path $package 'Rotate-VoiceServerKeys.ps1') -Algorithm SHA256).Hash)"
	"automatic_key_rotation_sha256=$((Get-FileHash (Join-Path $package 'Auto-RotateVoiceServerKeys.ps1') -Algorithm SHA256).Hash)"
	"log_cleanup_sha256=$((Get-FileHash (Join-Path $package 'Clear-VoiceServerLogs.ps1') -Algorithm SHA256).Hash)"
)
$manifestPath = [IO.Path]::GetFullPath((Join-Path $package 'BUILD-MANIFEST.txt'))
$manifestContent = ($manifest -join "`r`n") + "`r`n"
[IO.File]::WriteAllText($manifestPath, $manifestContent, [Text.UTF8Encoding]::new($false))
if (-not ([IO.File]::ReadAllText($manifestPath).Contains("source_snapshot_sha256=$($sourceSnapshotAfter.sha256)"))) {
	throw 'The server package manifest does not record the built source snapshot.'
}
$archiveFiles = @(
	'Install-VoiceServer.ps1','INSTALL.txt','Manage-VoiceBans.ps1','Rotate-VoiceServerKeys.ps1',
	'BUILD-MANIFEST.txt','relay_server.exe','ticket_service.exe','observer_client.exe',
	'Get-UT4RosterSnapshot.ps1','Auto-RotateVoiceServerKeys.ps1','Clear-VoiceServerLogs.ps1'
) | ForEach-Object { Join-Path $package $_ }
$archive = Join-Path $OutputDirectory 'UT4VoiceServer-Automatic.zip'
Compress-Archive -LiteralPath $archiveFiles -DestinationPath $archive -Force
Write-Output "Built unsigned server deployment package at $archive. No runtime was changed."
Get-FileHash -LiteralPath ($archiveFiles + $archive) -Algorithm SHA256 | Format-Table Path,Hash -AutoSize
