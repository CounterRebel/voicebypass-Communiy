param(
	[Parameter(Mandatory = $true)][version]$Version,
	[string]$SignerThumbprint = '75124CE39DA8C5ADCA4D2A9A2BB969F418B1B661',
	[string]$OutputDirectory = (Join-Path (Split-Path -Parent $PSScriptRoot) 'dist'),
	[string]$CMakeExecutable = 'cmake.exe'
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$package = Join-Path $OutputDirectory 'UT4VoiceClient-GUI'
$build = Join-Path $root 'build-convergence-payload\proxy'
$null = New-Item -ItemType Directory -Force -Path $package
$disclaimerSource = Join-Path $root 'dist\UT4VoiceClient-GUI\DISCLAIMER.txt'
$disclaimerDestination = Join-Path $package 'DISCLAIMER.txt'
if ([IO.Path]::GetFullPath($disclaimerSource) -ne [IO.Path]::GetFullPath($disclaimerDestination)) {
	Copy-Item -LiteralPath $disclaimerSource -Destination $disclaimerDestination -Force
}
$curlVersion = '8.24.0_5'
$curlArchiveHash = '601C5D07538D7DFE3350F4C73C6ED6A49B21A6CF2C8D072FB609FB1CB8340042'
$curlTemporary = Join-Path ([IO.Path]::GetTempPath()) ('ut4-curl-' + [guid]::NewGuid().ToString('N'))
try {
	$null = New-Item -ItemType Directory -Path $curlTemporary
	$curlArchive = Join-Path $curlTemporary 'curl.zip'
	Invoke-WebRequest -UseBasicParsing -Uri "https://curl.se/windows/dl-$curlVersion/curl-$curlVersion-win64-mingw.zip" -OutFile $curlArchive
	if ((Get-FileHash -LiteralPath $curlArchive -Algorithm SHA256).Hash -ne $curlArchiveHash) {
		throw 'Official curl fallback package checksum mismatch.'
	}
	$curlExpanded = Join-Path $curlTemporary 'expanded'
	Expand-Archive -LiteralPath $curlArchive -DestinationPath $curlExpanded
	$curlRoot = Join-Path $curlExpanded "curl-$curlVersion-win64-mingw"
	Copy-Item -LiteralPath (Join-Path $curlRoot 'bin\curl.exe') -Destination (Join-Path $package 'curl-openssl.exe') -Force
	Copy-Item -LiteralPath (Join-Path $curlRoot 'COPYING.txt') -Destination (Join-Path $package 'CURL-COPYING.txt') -Force
} finally {
	Remove-Item -LiteralPath $curlTemporary -Recurse -Force -ErrorAction SilentlyContinue
}
$signer = Get-Item -LiteralPath "Cert:\CurrentUser\My\$SignerThumbprint"
if (-not $signer.HasPrivateKey) { throw 'The publisher signing key is not available.' }
if ($SignerThumbprint -ne '75124CE39DA8C5ADCA4D2A9A2BB969F418B1B661') {
	throw 'Publisher rotation requires updating the package verification trust pin first.'
}
$cmake = Get-Command $CMakeExecutable -CommandType Application -ErrorAction SilentlyContinue
if (-not $cmake) { throw 'CMake was not found. Add cmake.exe to PATH or pass -CMakeExecutable with its full path.' }
$cmakePath = $cmake.Source
& (Join-Path $PSScriptRoot 'Build-ConvergencePayload.ps1') -CMakeExecutable $cmakePath
foreach ($dll in @('version.dll', 'vivoxsdk_x64.dll')) {
	$subdir = if ($dll -eq 'version.dll') { 'proxy' } else { 'sdk' }
	Copy-Item -LiteralPath (Join-Path $root "build-convergence-payload\$subdir\Release\$dll") -Destination (Join-Path $package $dll) -Force
}
& $cmakePath --build $build --config Release --target voice_login voice_client_gui_installer
if ($LASTEXITCODE -ne 0) { throw 'Client build failed.' }
$signTool = Get-ChildItem (Join-Path ${env:ProgramFiles(x86)} 'Windows Kits\10\bin\*\x64\signtool.exe') | Sort-Object FullName -Descending | Select-Object -First 1
if (-not $signTool) { throw 'Windows SDK signtool.exe was not found.' }
foreach ($name in @('voice_login.exe', 'UT4VoiceClient-GUI-Installer.exe')) {
	Copy-Item -LiteralPath (Join-Path $build "Release\$name") -Destination (Join-Path $package $name) -Force
	& $signTool.FullName sign /sha1 $SignerThumbprint /s My /fd SHA256 (Join-Path $package $name)
	if ($LASTEXITCODE -ne 0) { throw "Could not sign $name" }
}
Copy-Item -LiteralPath (Join-Path $package 'UT4VoiceClient-GUI-Installer.exe') -Destination (Join-Path $package 'UT4VoiceClient-Uninstaller.exe') -Force
Copy-Item -LiteralPath (Join-Path $package 'UT4VoiceClient-GUI-Installer.exe') -Destination (Join-Path $package 'UT4 Community Convergence Installer.exe') -Force
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'Start-UT4Voice.ps1') -Destination $package -Force
Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'VoiceClient-INSTALL.txt') -Destination (Join-Path $package 'INSTALL.txt') -Force
$files = @('voice_login.exe', 'version.dll', 'vivoxsdk_x64.dll', 'UT4VoiceClient-GUI-Installer.exe', 'Start-UT4Voice.ps1',
	'curl-openssl.exe', 'CURL-COPYING.txt')
$manifest = [ordered]@{ version = $Version.ToString() }
foreach ($name in $files) { $manifest[$name] = (Get-FileHash -LiteralPath (Join-Path $package $name) -Algorithm SHA256).Hash }
$content = [Text.UTF8Encoding]::new($false).GetBytes(($manifest | ConvertTo-Json))
[IO.File]::WriteAllBytes((Join-Path $package 'client-release.json'), $content)
Add-Type -AssemblyName System.Security
$cms = New-Object Security.Cryptography.Pkcs.SignedCms -ArgumentList @(
	(New-Object Security.Cryptography.Pkcs.ContentInfo -ArgumentList (,$content)), $true)
$cmsSigner = New-Object Security.Cryptography.Pkcs.CmsSigner -ArgumentList $signer
$cmsSigner.DigestAlgorithm = New-Object Security.Cryptography.Oid('2.16.840.1.101.3.4.2.1')
$cms.ComputeSignature($cmsSigner)
$signature = $cms.Encode()
[IO.File]::WriteAllBytes((Join-Path $package 'client-release.p7s'), $signature)
$verified = New-Object Security.Cryptography.Pkcs.SignedCms -ArgumentList @(
	(New-Object Security.Cryptography.Pkcs.ContentInfo -ArgumentList (,$content)), $true)
$verified.Decode($signature)
$verified.CheckSignature($true)
if ($verified.SignerInfos.Count -ne 1 -or $verified.SignerInfos[0].Certificate.Thumbprint -ne $SignerThumbprint) {
	throw 'Signed package verification failed.'
}
foreach ($name in $files) {
	if ((Get-FileHash -LiteralPath (Join-Path $package $name) -Algorithm SHA256).Hash -ne $manifest[$name]) {
		throw "Package verification failed for $name."
	}
}
$archiveNames = $files + @('UT4VoiceClient-Uninstaller.exe', 'UT4 Community Convergence Installer.exe',
	'DISCLAIMER.txt', 'INSTALL.txt', 'client-release.json', 'client-release.p7s')
$archiveFiles = @($archiveNames | ForEach-Object { Join-Path $package $_ })
Compress-Archive -LiteralPath $archiveFiles -DestinationPath (Join-Path $OutputDirectory 'UT4VoiceClient-GUI.zip') -Force
Write-Output "Built and verified client $Version at $OutputDirectory."
