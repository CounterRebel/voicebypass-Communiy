[CmdletBinding()]
param([string]$Root = (Split-Path -Parent $PSScriptRoot))
$ErrorActionPreference = 'Stop'
$rootPath = [IO.Path]::GetFullPath($Root)
$included = @('CMakeLists.txt','README.md','relay','ticket_service','tools','dist\UT4VoiceServer-Automatic')
$excludedExtensions = @('.exe','.dll','.zip','.pdb','.obj','.lib','.exp','.ilk','.idb')
$files = foreach ($item in $included) {
	$path = Join-Path $rootPath $item
	if (-not (Test-Path -LiteralPath $path)) { continue }
	if ((Get-Item -LiteralPath $path).PSIsContainer) {
		Get-ChildItem -LiteralPath $path -File -Recurse | Where-Object {
			$_.Name -ne 'BUILD-MANIFEST.txt' -and $_.Extension.ToLowerInvariant() -notin $excludedExtensions
		}
	} else { Get-Item -LiteralPath $path }
}
$rootUri = New-Object Uri(($rootPath.TrimEnd('\') + '\'))
function Get-RelativeSourcePath([string]$FullName) {
	$fileUri = New-Object Uri($FullName)
	return [Uri]::UnescapeDataString($rootUri.MakeRelativeUri($fileUri).ToString()).Replace('\','/')
}
$sourceFiles = @($files)
if ($sourceFiles.Count -eq 0) { throw 'No source inputs were found for the source fingerprint.' }
$filesByPath = [System.Collections.Generic.SortedDictionary[string, System.IO.FileInfo]]::new([StringComparer]::Ordinal)
foreach ($file in $sourceFiles) {
	$relative = Get-RelativeSourcePath $file.FullName
	if ($filesByPath.ContainsKey($relative)) { throw "Duplicate source path in fingerprint: $relative" }
	$filesByPath.Add($relative, $file)
}
$hash = [Security.Cryptography.IncrementalHash]::CreateHash([Security.Cryptography.HashAlgorithmName]::SHA256)
try {
	foreach ($entry in $filesByPath.GetEnumerator()) {
		$file = $entry.Value
		$relative = $entry.Key
		$pathBytes = [Text.UTF8Encoding]::new($false).GetBytes($relative)
		$hash.AppendData($pathBytes)
		$hash.AppendData([byte[]]@(0))
		$stream = [IO.File]::OpenRead($file.FullName)
		try {
			$buffer = [byte[]]::new(65536)
			while (($count = $stream.Read($buffer, 0, $buffer.Length)) -gt 0) { $hash.AppendData($buffer, 0, $count) }
		} finally { $stream.Dispose() }
		$hash.AppendData([byte[]]@(255))
	}
	$digest = [BitConverter]::ToString($hash.GetHashAndReset()).Replace('-', '')
	$result = [pscustomobject]@{
		algorithm = 'sha256-path-content-ordinal-v2'
		sha256 = $digest
		file_count = $filesByPath.Count
	}
	$result | ConvertTo-Json -Compress
} finally { $hash.Dispose() }
