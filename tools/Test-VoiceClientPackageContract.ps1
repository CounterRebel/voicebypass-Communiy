$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$builderPath = Join-Path $PSScriptRoot 'Build-VoiceClient.ps1'
$builder = [IO.File]::ReadAllText($builderPath)
if (-not $builder.Contains("Copy-Item -LiteralPath (Join-Path `$PSScriptRoot 'Start-UT4Voice.ps1') -Destination `$package -Force") -or
	$builder -notmatch '(?s)\$files\s*=\s*@\([^\)]*''Start-UT4Voice\.ps1''' -or
	$builder -notmatch 'client-release\.p7s') {
	throw 'Client package builder must copy the current launch script, include it in its hash list, and sign the release manifest.'
}
Write-Output 'PASS: future signed package builds copy and sign the current standalone launch script.'

Add-Type -AssemblyName System.Security
function Get-FileSha256([string]$Path) {
	$sha = [Security.Cryptography.SHA256]::Create()
	try { return [BitConverter]::ToString($sha.ComputeHash([IO.File]::ReadAllBytes($Path))).Replace('-', '') }
	finally { $sha.Dispose() }
}
$packages = @(
	(Join-Path $root 'dist\UT4VoiceClient-GUI'),
	(Join-Path $root 'dist\UT4VoiceClient-1.4.0.33-Microsoft\UT4VoiceClient-GUI')
)
foreach ($package in $packages) {
	$jsonPath = Join-Path $package 'client-release.json'
	$signaturePath = Join-Path $package 'client-release.p7s'
	$scriptPath = Join-Path $package 'Start-UT4Voice.ps1'
	if (-not (Test-Path $jsonPath) -or -not (Test-Path $signaturePath) -or -not (Test-Path $scriptPath)) {
		throw "Incomplete packaged client release: $package"
	}
	$content = [IO.File]::ReadAllBytes($jsonPath)
	$manifest = [Text.UTF8Encoding]::new($false, $true).GetString($content) | ConvertFrom-Json
	$expected = [string]$manifest.'Start-UT4Voice.ps1'
	$actual = Get-FileSha256 $scriptPath
	if ($expected -ne $actual) { throw "Packaged launch script hash does not match release manifest: $package" }
	$cms = New-Object Security.Cryptography.Pkcs.SignedCms -ArgumentList @(
		(New-Object Security.Cryptography.Pkcs.ContentInfo -ArgumentList (,$content)), $true)
	$cms.Decode([IO.File]::ReadAllBytes($signaturePath))
	$cms.CheckSignature($true)
	if ($cms.SignerInfos.Count -ne 1 -or $cms.SignerInfos[0].Certificate.Thumbprint -ne '75124CE39DA8C5ADCA4D2A9A2BB969F418B1B661') {
		throw "Existing release manifest is not signed by the pinned publisher: $package"
	}
	$sourceHash = Get-FileSha256 (Join-Path $PSScriptRoot 'Start-UT4Voice.ps1')
	if ($actual -eq $sourceHash) {
		Write-Output "PASS: existing signed package matches current launcher source: $package"
	} else {
		Write-Output "STALE: existing signed package is valid but predates current launcher source: $package"
	}
}
