$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$installer = Join-Path $PSScriptRoot '..\dist\UT4VoiceServer-Automatic\Install-VoiceServer.ps1'
$tokens = $null
$errors = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile($installer, [ref]$tokens, [ref]$errors)
if ($errors.Count) { throw 'Installer has syntax errors.' }
$function = $ast.Find({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Get-ObserverFirewallPlan' }, $true)
if (-not $function) { throw 'Installer observer firewall planner not found.' }
Invoke-Expression $function.Extent.Text

function Assert-Plan($Plan, [int[]]$ExpectedRemove, [int]$ExpectedAdd, [string]$ExpectedRemote, [string]$Description) {
	$actualRemove = @($Plan.RemovePorts)
	if (($actualRemove -join ',') -ne ($ExpectedRemove -join ',') -or
		$Plan.AddPort -ne $ExpectedAdd -or $Plan.AddRemoteAddress -ne $ExpectedRemote) {
		throw "$Description failed: remove=[$($actualRemove -join ',')], add=$($Plan.AddPort), remote=$($Plan.AddRemoteAddress)"
	}
	Write-Output "PASS: $Description"
}

$plan = Get-ObserverFirewallPlan -PreviousPort 52021 -OptionsSpecified $false -Disable $false -Port 0 -BindAddress '' -RemoteAddress ''
Assert-Plan $plan @() 0 '' 'routine rerun preserves existing observer firewall rule'

$plan = Get-ObserverFirewallPlan -PreviousPort 52021 -OptionsSpecified $true -Disable $false -Port 52022 -BindAddress '0.0.0.0' -RemoteAddress '203.0.113.25'
Assert-Plan $plan @(52021) 52022 '203.0.113.25' 'reconfiguration replaces old port and restricts new listener'

$plan = Get-ObserverFirewallPlan -PreviousPort 52021 -OptionsSpecified $true -Disable $false -Port 52021 -BindAddress '0.0.0.0' -RemoteAddress '203.0.113.26'
Assert-Plan $plan @(52021) 52021 '203.0.113.26' 'same-port reconfiguration refreshes source-IP rule'

$plan = Get-ObserverFirewallPlan -PreviousPort 52021 -OptionsSpecified $true -Disable $false -Port 52021 -BindAddress '127.0.0.1' -RemoteAddress ''
Assert-Plan $plan @(52021) 0 '' 'switch to loopback removes obsolete remote firewall rule'

$plan = Get-ObserverFirewallPlan -PreviousPort 52021 -OptionsSpecified $false -Disable $true -Port 0 -BindAddress '' -RemoteAddress ''
Assert-Plan $plan @(52021) 0 '' 'disabling observer removes its firewall rule'

$plan = Get-ObserverFirewallPlan -PreviousPort 0 -OptionsSpecified $true -Disable $false -Port 52021 -BindAddress '0.0.0.0' -RemoteAddress '203.0.113.25'
Assert-Plan $plan @() 52021 '203.0.113.25' 'initial remote observer configuration adds restricted rule'
