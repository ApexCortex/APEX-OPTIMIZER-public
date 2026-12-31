#Requires -Version 5.1
[CmdletBinding()]
param()
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot -Parent
. (Join-Path $root 'Planning.ps1')
$results=New-Object 'Collections.Generic.List[object]'
function Assert { param([bool]$Value,[string]$Message='Assertion failed') if (-not $Value) { throw $Message } }
function New-TestDefinition { param([string]$Id,[string[]]$Dependencies=@())
    return [ordered]@{ Id=$Id; Version=1; Classification='SAFE'; Dependencies=$Dependencies; Conflicts=@(); Resources=@(@{ Root='HKCU'; Sub='Software\NfbTest'; Name=$Id }); AutomaticEligible=$true }
}
function Check { param([string]$Name,[scriptblock]$Body)
    try { & $Body; $results.Add(@{ Name=$Name; Result='PASS' }); Write-Host "PASS $Name" }
    catch { $results.Add(@{ Name=$Name; Result='FAIL'; Detail=$_.Exception.Message }); Write-Host "FAIL $Name : $($_.Exception.Message)" }
}
Check 'Dependencies execute in deterministic topological order' {
    $d=@{ C=(New-TestDefinition C @('B')); B=(New-TestDefinition B @('A')); A=(New-TestDefinition A) }
    $p=Resolve-NfbExecutionPlan @('C','A','B') $d
    Assert (($p.OrderedIds -join ',') -eq 'A,B,C')
}
Check 'Missing dependencies are not silently approved' {
    $d=@{ A=(New-TestDefinition A @('B')); B=(New-TestDefinition B) }
    $p=Resolve-NfbExecutionPlan @('A') $d
    Assert ($p.OrderedIds.Count -eq 0 -and $p.Rejected.Contains('A'))
}
Check 'Dependency cycles and their dependents are blocked' {
    $d=@{ A=(New-TestDefinition A @('B')); B=(New-TestDefinition B @('A')); C=(New-TestDefinition C @('A')); D=(New-TestDefinition D) }
    $p=Resolve-NfbExecutionPlan @('A','B','C','D') $d
    Assert (($p.OrderedIds -join ',') -eq 'D' -and $p.Rejected.Count -eq 3)
}
Check 'One-sided conflict metadata blocks both selections' {
    $d=@{ A=(New-TestDefinition A); B=(New-TestDefinition B) }; $d.A.Conflicts=@('B')
    $p=Resolve-NfbExecutionPlan @('B','A') $d
    Assert ($p.OrderedIds.Count -eq 0 -and $p.Rejected.Count -eq 2)
}
Check 'Shared Windows resource claims block both controllers' {
    $d=@{ A=(New-TestDefinition A); B=(New-TestDefinition B) }; $d.B.Resources=$d.A.Resources
    $p=Resolve-NfbExecutionPlan @('A','B') $d
    Assert ($p.OrderedIds.Count -eq 0)
}
Check 'Organization, Windows and unknown ownership block changes' {
    foreach ($owner in @('OrganizationManaged','WindowsManaged','Unknown')) {
        $d=@{ A=(New-TestDefinition A) }; $owners=@{}; $owners[(Get-NfbResourceKey $d.A.Resources[0])]=$owner
        $p=Resolve-NfbExecutionPlan @('A') $d -ResourceOwners $owners
        Assert ($p.OrderedIds.Count -eq 0)
    }
}
Check 'Startup needs exact version approval and application ownership' {
    $d=@{ A=(New-TestDefinition A) }; $owners=@{}; $owners[(Get-NfbResourceKey $d.A.Resources[0])]='ApplicationManaged'
    foreach ($approvals in @(@{},@{ A=2 })) {
        $p=Resolve-NfbExecutionPlan @('A') $d -Mode Startup -ResourceOwners $owners -ApprovedVersions $approvals
        Assert ($p.OrderedIds.Count -eq 0)
    }
    $p=Resolve-NfbExecutionPlan @('A') $d -Mode Startup -ResourceOwners $owners -ApprovedVersions @{ A=1 }
    Assert (($p.OrderedIds -join ',') -eq 'A')
}
Check 'Startup rejects user-owned resources and new unapproved contracts' {
    $d=@{ A=(New-TestDefinition A) }; $owners=@{}; $owners[(Get-NfbResourceKey $d.A.Resources[0])]='UserManaged'
    $p=Resolve-NfbExecutionPlan @('A') $d -Mode Startup -ResourceOwners $owners -ApprovedVersions @{ A=1 }
    Assert ($p.OrderedIds.Count -eq 0)
    $d.A.AutomaticEligible=$false; $owners[(Get-NfbResourceKey $d.A.Resources[0])]='ApplicationManaged'
    $p=Resolve-NfbExecutionPlan @('A') $d -Mode Startup -ResourceOwners $owners -ApprovedVersions @{ A=1 }
    Assert ($p.OrderedIds.Count -eq 0)
}
Check 'Unsupported and experimental dependencies block descendants' {
    foreach ($classification in @('EXPERIMENTAL','UNSUPPORTED')) {
        $d=@{ A=(New-TestDefinition A); B=(New-TestDefinition B @('A')); C=(New-TestDefinition C @('B')) }; $d.A.Classification=$classification
        $p=Resolve-NfbExecutionPlan @('C','B','A') $d
        Assert ($p.OrderedIds.Count -eq 0 -and $p.Rejected.Count -eq 3)
    }
}
Check 'Failed, missing and merely skipped dependencies cannot authorize execution' {
    $d=@{ A=(New-TestDefinition A); B=(New-TestDefinition B @('A')) }
    $p=Resolve-NfbExecutionPlan @('B','A') $d
    foreach ($r in @(@{},@{ A=@{ Status='Failed' } },@{ A=@{ Status='Skipped' } })) { Assert (-not (Test-NfbDependenciesSucceeded B $p $r)) }
    Assert (Test-NfbDependenciesSucceeded B $p @{ A=@{ Status='Applied' } })
    Assert (Test-NfbDependenciesSucceeded B $p @{ A=@{ Status='Skipped'; VerifiedDesiredState=$true } })
}
Check 'Unknown IDs and malformed contracts are rejected' {
    $d=@{ A=@{ Id='A' } }
    $p=Resolve-NfbExecutionPlan @('A','Missing') $d
    Assert ($p.OrderedIds.Count -eq 0 -and $p.Rejected.Count -eq 2)
}
Check 'Empty requests are harmless' {
    $p=Resolve-NfbExecutionPlan @() @{}
    Assert ($p.OrderedIds.Count -eq 0 -and $p.Rejected.Count -eq 0)
}
Check 'The real batch governor skips failed dependents but permits independent work' {
    . (Join-Path $root 'Governor.ps1')
    $script:fixtureDefinitions=@{ A=(New-TestDefinition A); B=(New-TestDefinition B @('A')); C=(New-TestDefinition C @('B')); D=(New-TestDefinition D) }
    $script:executed=New-Object 'Collections.Generic.List[string]'
    function Get-NfbContract { param([string]$Id) return $script:fixtureDefinitions[$Id] }
    function Invoke-TweakOperation { param([string]$Id)
        $script:executed.Add($Id)
        if ($Id -eq 'A') { return @{ Status='Failed'; Message='Injected prerequisite failure' } }
        return @{ Status='Applied'; Message='' }
    }
    $r=Invoke-ApplyCore @('C','B','D','A')
    Assert ($r.Applied -eq 1 -and $r.Failed -eq 1 -and $r.Skipped -eq 2)
    Assert (($script:executed -join ',') -eq 'A,D')
}
$failed=@($results | Where-Object Result -eq FAIL)
$report=[ordered]@{ Schema='nfb-plan-evidence-v1'; Host=$PSVersionTable.PSVersion.ToString(); Scope='Pure planner with synthetic contracts; no Windows reads or writes'; Passed=($results.Count-$failed.Count); Failed=$failed.Count; Tests=$results.ToArray(); PlanningSHA256=(Get-FileHash (Join-Path $root 'Planning.ps1') -Algorithm SHA256).Hash }
$null = [IO.Directory]::CreateDirectory((Join-Path $root 'TestResults'))
$report | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath (Join-Path $root 'TestResults/planning-latest.json') -Encoding UTF8
if ($failed.Count) { exit 1 }
