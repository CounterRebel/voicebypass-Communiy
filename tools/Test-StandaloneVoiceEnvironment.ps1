[CmdletBinding()]
param([Parameter(Mandatory = $true)][string]$OutputPath)
$ErrorActionPreference = 'Stop'
$source = Join-Path $PSScriptRoot 'Start-UT4Voice.ps1'
$tokens = $null
$errors = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile($source, [ref]$tokens, [ref]$errors)
if ($errors.Count) { throw 'Start-UT4Voice.ps1 has syntax errors.' }
$function = $ast.Find({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Start-StandaloneVoiceProcess' }, $true)
if (-not $function) { throw 'Standalone voice launch environment helper not found.' }
Invoke-Expression $function.Extent.Text

$oldMode = [Environment]::GetEnvironmentVariable('NCP_CONVERGENCE_MODE', 'Process')
$oldSession = [Environment]::GetEnvironmentVariable('NCP_CONVERGENCE_SESSION_FILE', 'Process')
$hadMode = [Environment]::GetEnvironmentVariables('Process').Contains('NCP_CONVERGENCE_MODE')
$hadSession = [Environment]::GetEnvironmentVariables('Process').Contains('NCP_CONVERGENCE_SESSION_FILE')
try {
	[Environment]::SetEnvironmentVariable('NCP_CONVERGENCE_MODE', 'disabled', 'Process')
	[Environment]::SetEnvironmentVariable('NCP_CONVERGENCE_SESSION_FILE', 'C:\Fixture\launcher-owned-session.bin', 'Process')
	[Environment]::SetEnvironmentVariable('VOICE_ENV_TEST_OUTPUT', [IO.Path]::GetFullPath($OutputPath), 'Process')
	$childScript = '[IO.File]::WriteAllText($env:VOICE_ENV_TEST_OUTPUT, (@{ mode = $env:NCP_CONVERGENCE_MODE; sessionFile = $env:NCP_CONVERGENCE_SESSION_FILE } | ConvertTo-Json -Compress))'
	$encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($childScript))
	$process = Start-StandaloneVoiceProcess -FilePath (Join-Path $PSHOME 'powershell.exe') `
		-ArgumentList @('-NoProfile', '-EncodedCommand', $encoded) -Wait
	if (-not $process -or $process.ExitCode -ne 0 -or -not (Test-Path -LiteralPath $OutputPath -PathType Leaf)) {
		throw 'Standalone environment child process did not finish successfully.'
	}
	$child = Get-Content -LiteralPath $OutputPath -Raw | ConvertFrom-Json
	if ($child.mode -ne 'session' -or $child.sessionFile) {
		throw "Standalone child environment is wrong: mode=$($child.mode), file=$($child.sessionFile)"
	}
	if ([Environment]::GetEnvironmentVariable('NCP_CONVERGENCE_MODE', 'Process') -ne 'disabled' -or
		[Environment]::GetEnvironmentVariable('NCP_CONVERGENCE_SESSION_FILE', 'Process') -ne 'C:\Fixture\launcher-owned-session.bin') {
		throw 'Standalone launch modified the parent launch session environment.'
	}
	Write-Output 'PASS: real child gets standalone session mode without inherited isolated-session file; parent environment is restored.'
} finally {
	Remove-Item -LiteralPath $OutputPath -Force -ErrorAction SilentlyContinue
	if ($hadMode) { [Environment]::SetEnvironmentVariable('NCP_CONVERGENCE_MODE', $oldMode, 'Process') }
	else { [Environment]::SetEnvironmentVariable('NCP_CONVERGENCE_MODE', $null, 'Process') }
	if ($hadSession) { [Environment]::SetEnvironmentVariable('NCP_CONVERGENCE_SESSION_FILE', $oldSession, 'Process') }
	else { [Environment]::SetEnvironmentVariable('NCP_CONVERGENCE_SESSION_FILE', $null, 'Process') }
	[Environment]::SetEnvironmentVariable('VOICE_ENV_TEST_OUTPUT', $null, 'Process')
}
