#Requires -Version 5.1
[CmdletBinding()]
param()
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot -Parent
$testRoot=Join-Path $root ('TestResults\Foundation-' + [Guid]::NewGuid().ToString('N'))
[IO.Directory]::CreateDirectory($testRoot) | Out-Null
foreach ($module in @('Core.ps1','TweakCatalog.ps1','Contracts.ps1','Recovery.ps1','Engine.ps1','Planning.ps1','Governor.ps1')) { . (Join-Path $root $module) }
$script:State.Paths.LogPath=$null
$script:State.Paths.JsonLogPath=$null
$script:State.Runtime.RecoveryRoot=$testRoot
$script:results=New-Object 'Collections.Generic.List[object]'
$script:originalSave=${function:Save-NfbJournal}
$script:originalWriteJson=${function:Write-AtomicJson}
function Assert { param([bool]$Condition,[string]$Message='Assertion failed')
    if (-not $Condition) { throw $Message }
}
function Copy-TestValue { param($Value) ConvertFrom-Json (ConvertTo-Json -InputObject $Value -Depth 32) }
function Get-NfbIdentity { 'S-1-5-21-0-0-0-1001' }
function Get-NfbEligibility { param([string]$Id)
    return @{ Eligible=($null -ne (Get-NfbContract $Id)); Reason='Unqualified legacy contract' }
}
function Read-NfbRegistryState { param($Resource)
    $script:reads++
    if ($script:failRead) { throw 'Injected registry read failure' }
    if ($script:registry.ContainsKey($Resource.Name)) { return Copy-TestValue $script:registry[$Resource.Name] }
    return [pscustomobject]@{ Exists=$false; Kind=$null; Value=$null }
}
function Write-NfbRegistryState { param($Resource,$State)
    $saved=Read-NfbJournal DisablePhoneLink
    Assert ($saved.State -in @('Applying','Restoring')) 'Mutation attempted without durable execution intent'
    Assert (@($saved.Entries).Count -eq 2) 'Mutation attempted without complete original-state capture'
    $script:writes++
    if ($script:failWriteAt -eq $script:writes) { throw 'Injected registry write failure' }
    if ($script:suppressWrite) { return }
    $script:registry[$Resource.Name]=Copy-TestValue $State
}
function Reset-Test {
    $script:State.Runtime.RecoveryRoot=Join-Path $testRoot ([Guid]::NewGuid().ToString('N'))
    $script:registry=@{ PhoneLink=@{ Exists=$true; Kind='ExpandString'; Value='%LOCALAPPDATA%\PhoneLink.exe' }; YourPhone=@{ Exists=$true; Kind='String'; Value='custom startup' } }
    $script:reads=0; $script:writes=0; $script:failWriteAt=-1; $script:suppressWrite=$false; $script:failRead=$false
    Set-Item function:Save-NfbJournal $script:originalSave
    Set-Item function:Write-AtomicJson $script:originalWriteJson
}
function Test-Case { param([string]$Name,[scriptblock]$Body)
    Reset-Test
    try { & $Body; $script:results.Add([ordered]@{ Name=$Name; Result='PASS' }); Write-Host "PASS $Name" }
    catch { $script:results.Add([ordered]@{ Name=$Name; Result='FAIL'; Detail=$_.Exception.Message; Location=$_.ScriptStackTrace }); Write-Host "FAIL $Name : $($_.Exception.Message)" }
}

Test-Case 'All active project PowerShell parses under the actual host' {
    $files=@(Get-ChildItem $root -Recurse -Filter '*.ps1' | Where-Object { $_.FullName -notmatch '[\\/](TestResults|artifacts)[\\/]' })
    foreach ($file in $files) {
        $tokens=$null; $parseErrors=$null
        $null=[Management.Automation.Language.Parser]::ParseFile($file.FullName,[ref]$tokens,[ref]$parseErrors)
        Assert ($parseErrors.Count -eq 0) ("Parse error in " + $file.Name + ': ' + ($parseErrors -join '; '))
    }
}
Test-Case 'Apply captures all originals before writing and verifies absent values' {
    $r=Invoke-TweakOperation DisablePhoneLink
    Assert ($r.Status -eq 'Applied') $r.Message
    $j=Read-NfbJournal DisablePhoneLink
    Assert ($j.State -eq 'Applied')
    Assert ($j.Entries[0].Original.Value -ceq '%LOCALAPPDATA%\PhoneLink.exe')
    Assert ($j.Entries[0].Original.Kind -eq 'ExpandString')
    Assert ($script:writes -eq 2)
}
Test-Case 'Backup persistence failure prevents every registry write' {
    function Save-NfbJournal { param($Journal) throw 'Injected disk full' }
    $r=Invoke-TweakOperation DisablePhoneLink
    Assert ($r.Status -eq 'Failed')
    Assert ($script:writes -eq 0) 'A write occurred without a persisted backup'
}
Test-Case 'Read failure does not masquerade as an absent value' {
    $script:failRead=$true
    $r=Invoke-TweakOperation DisablePhoneLink
    Assert ($r.Status -eq 'Failed')
    Assert ($script:writes -eq 0)
}
Test-Case 'Partial apply failure restores original values' {
    $script:failWriteAt=2
    $r=Invoke-TweakOperation DisablePhoneLink
    Assert ($r.Status -eq 'Failed')
    Assert ((Read-NfbJournal DisablePhoneLink).State -eq 'Restored') $r.Message
    Assert ($script:registry.PhoneLink.Value -ceq '%LOCALAPPDATA%\PhoneLink.exe')
    Assert ($script:registry.YourPhone.Value -ceq 'custom startup')
}
Test-Case 'Successful commands without actual state change are rejected' {
    $script:suppressWrite=$true
    $r=Invoke-TweakOperation DisablePhoneLink
    Assert ($r.Status -eq 'Failed')
    Assert ($r.Message -match 'read-back')
}
Test-Case 'Repeated apply preserves the first original and performs no extra writes' {
    $null=Invoke-TweakOperation DisablePhoneLink
    $before=Get-Content -LiteralPath (Get-NfbJournalPath DisablePhoneLink) -Raw
    $r=Invoke-TweakOperation DisablePhoneLink
    Assert ($r.Status -eq 'Skipped') $r.Message
    Assert ($script:writes -eq 2)
    Assert ($before -ceq (Get-Content -LiteralPath (Get-NfbJournalPath DisablePhoneLink) -Raw))
}
Test-Case 'Exact restore verifies type, raw expansion text and absence' {
    $script:registry.Remove('YourPhone')
    $null=Invoke-TweakOperation DisablePhoneLink
    $r=Restore-TweakCore DisablePhoneLink
    Assert ($r.Status -eq 'Restored') $r.Message
    Assert ($script:registry.PhoneLink.Kind -eq 'ExpandString')
    Assert ($script:registry.PhoneLink.Value -ceq '%LOCALAPPDATA%\PhoneLink.exe')
    Assert (-not $script:registry.ContainsKey('YourPhone'))
}
Test-Case 'Binary, multi-string, integer and empty values survive journal round trips' {
    foreach ($state in @(
        @{ Exists=$true; Kind='Binary'; Value=[byte[]]@(0,127,255) },
        @{ Exists=$true; Kind='MultiString'; Value=[string[]]@('A','b') },
        @{ Exists=$true; Kind='QWord'; Value=[long]9223372036854775807 },
        @{ Exists=$true; Kind='DWord'; Value=[int]-1 },
        @{ Exists=$true; Kind='String'; Value='' },
        @{ Exists=$true; Kind='Binary'; Value=[byte[]]@() }
    )) {
        $script:registry.PhoneLink=Copy-TestValue $state
        $null=Invoke-TweakOperation DisablePhoneLink
        $r=Restore-TweakCore DisablePhoneLink
        Assert ($r.Status -eq 'Restored') $r.Message
        Assert (Test-NfbStateEqual $script:registry.PhoneLink $state) 'Registry value changed in serialization'
    }
}
Test-Case 'Restore failure cannot report success' {
    $null=Invoke-TweakOperation DisablePhoneLink
    $script:failWriteAt=$script:writes+1
    $r=Restore-TweakCore DisablePhoneLink
    Assert ($r.Status -eq 'Failed')
    Assert ((Read-NfbJournal DisablePhoneLink).State -eq 'Restoring')
}
Test-Case 'Missing backup leaves Applied status unchanged' {
    $t=Find-TweakById DisablePhoneLink; $t.Status='Applied'
    $r=Restore-TweakCore DisablePhoneLink
    Assert ($r.Status -eq 'NoBackup')
    Assert ($t.Status -eq 'Applied')
    Assert ($script:writes -eq 0)
}
Test-Case 'External changes block apply and restore without overwriting the user' {
    $null=Invoke-TweakOperation DisablePhoneLink
    $script:registry.PhoneLink=@{ Exists=$true; Kind='String'; Value='user override' }
    $before=$script:writes
    Assert ((Invoke-TweakOperation DisablePhoneLink).Status -eq 'Failed')
    Assert ((Restore-TweakCore DisablePhoneLink).Status -eq 'Failed')
    Assert ($script:writes -eq $before)
    Assert ($script:registry.PhoneLink.Value -ceq 'user override')
}
Test-Case 'Interrupted execution requires explicit recovery, not implicit reapply' {
    $null=Invoke-TweakOperation DisablePhoneLink
    $j=Read-NfbJournal DisablePhoneLink; $j.State='Applying'; Save-NfbJournal $j
    $before=$script:writes
    Assert ((Invoke-TweakOperation DisablePhoneLink).Status -eq 'Failed')
    Assert ($script:writes -eq $before)
    Assert ((Restore-TweakCore DisablePhoneLink).Status -eq 'Restored')
}
Test-Case 'Exclusive lock rejects concurrent and reentrant changes' {
    $lock=Enter-NfbMutationLock
    try {
        Assert ((Invoke-TweakOperation DisablePhoneLink).Status -eq 'Failed')
        Assert ($script:writes -eq 0)
    } finally { $lock.Dispose() }
}
Test-Case 'Corrupt JSON fails closed' {
    [IO.Directory]::CreateDirectory((Get-NfbRecoveryRoot)) | Out-Null
    [IO.File]::WriteAllText((Get-NfbJournalPath DisablePhoneLink),'{bad json')
    Assert ((Invoke-TweakOperation DisablePhoneLink).Status -eq 'Failed')
    Assert ((Restore-TweakCore DisablePhoneLink).Status -eq 'Failed')
    Assert ($script:writes -eq 0)
}
Test-Case 'Malformed original registry values are rejected before any restoration' {
    $null=Invoke-TweakOperation DisablePhoneLink
    $j=Read-NfbJournal DisablePhoneLink
    $j.Entries[0].Original.Kind='DWord'; $j.Entries[0].Original.Value='not a number'
    $null=Write-AtomicJson (Get-NfbJournalPath DisablePhoneLink) $j
    $before=$script:writes
    Assert ((Restore-TweakCore DisablePhoneLink).Status -eq 'Failed')
    Assert ($script:writes -eq $before)
}
Test-Case 'Recovery discovery survives cleared GUI state and excludes restored records' {
    $null=Invoke-TweakOperation DisablePhoneLink
    (Find-TweakById DisablePhoneLink).Status='Idle'
    Assert (@(Get-NfbRecoverableIds) -contains 'DisablePhoneLink')
    $null=Restore-TweakCore DisablePhoneLink
    Assert (@(Get-NfbRecoverableIds) -notcontains 'DisablePhoneLink')
}
Test-Case 'Tampered resource paths and foreign user backups are rejected before mutation' {
    $null=Invoke-TweakOperation DisablePhoneLink
    $j=Read-NfbJournal DisablePhoneLink; $j.Entries[0].Resource.Sub='Software\Unrelated'
    $null=Write-AtomicJson (Get-NfbJournalPath DisablePhoneLink) $j
    $before=$script:writes
    Assert ((Restore-TweakCore DisablePhoneLink).Status -eq 'Failed')
    Assert ($script:writes -eq $before)
    $j.Entries[0].Resource.Sub='Software\Microsoft\Windows\CurrentVersion\Run'; $j.Identity='S-1-5-18'
    $null=Write-AtomicJson (Get-NfbJournalPath DisablePhoneLink) $j
    Assert ((Restore-TweakCore DisablePhoneLink).Status -eq 'Failed')
    Assert ($script:writes -eq $before)
}
Test-Case 'Executable legacy backups are rejected without execution' {
    [IO.Directory]::CreateDirectory((Get-NfbRecoveryRoot)) | Out-Null
    $payload=@{ Schema='nfb-backup-v1'; Entries=@(@{ Kind='Cmd'; Undo=@('throw malicious') }) }
    $null=Write-AtomicJson (Get-NfbJournalPath DisablePhoneLink) $payload
    Assert ((Restore-TweakCore DisablePhoneLink).Status -eq 'Failed')
    Assert ($script:writes -eq 0)
}
Test-Case 'Every legacy handler fails closed even when called directly' {
    foreach ($id in $script:TweakMap.Keys) {
        $blocked=$false
        try { & $script:TweakMap[$id] | Out-Null } catch { $blocked=$_.Exception.Message -match 'quarantined' }
        Assert $blocked ("Unsafe legacy route: " + $id)
    }
    Assert ($script:writes -eq 0)
}
Test-Case 'All catalog entries default to manual unselected and no performance claims' {
    Initialize-NfbCatalogSafety
    foreach ($category in $script:TweakCatalog.Keys) {
        foreach ($item in $script:TweakCatalog[$category]) {
            Assert (-not $item.Default -and -not $item.Selected -and -not $item.AutomaticEligible)
            Assert ($item.PerformanceBenefit -eq 'Unmeasured')
        }
    }
}
Test-Case 'Conflicting choices, unapproved dependencies and unsupported bulk actions never write' {
    $r=Invoke-ApplyCore @('UltimatePerformance','HighPerformancePower','RemoveXbox')
    Assert ($r.Applied -eq 0 -and $r.Skipped -eq 3)
    Assert ((Invoke-CoreSection SSD).Status -eq 'Skipped')
    Assert ($script:writes -eq 0)
}
Test-Case 'Atomic JSON replaces complete records' {
    $file=Join-Path $testRoot 'atomic.json'
    Assert (Write-AtomicJson $file @{ Text='first'; Items=@(1,2) })
    Assert (Write-AtomicJson $file @{ Text='second'; Items=@(3) })
    $read=Get-Content -LiteralPath $file -Raw | ConvertFrom-Json
    Assert ($read.Text -ceq 'second' -and $read.Items[0] -eq 3)
}

$failed=@($script:results | Where-Object { $_.Result -eq 'FAIL' })
$revision=(& git -C $root rev-parse HEAD | Out-String).Trim()
$fingerprints=@(Get-ChildItem $root -Recurse -File -Filter '*.ps1' | Where-Object { $_.FullName -notmatch '[\\/](TestResults|artifacts)[\\/]' } | Sort-Object FullName | ForEach-Object { @{ Path=$_.FullName.Substring($root.Length+1).Replace('\','/'); SHA256=(Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash } })
$report=[ordered]@{ Schema='nfb-test-evidence-v1'; TimestampUtc=[DateTime]::UtcNow.ToString('o'); HostVersion=$PSVersionTable.PSVersion.ToString(); Scope='Simulated registry, real repository-local journal I/O. No real Windows configuration mutations.'; GitRevision=$revision; SourceFingerprints=$fingerprints; Tests=$script:results.ToArray(); Passed=($script:results.Count-$failed.Count); Failed=$failed.Count }
$reportPath=Join-Path $root 'TestResults/foundation-latest.json'
$null=Write-AtomicJson $reportPath $report
Write-Host ("Results: " + $report.Passed + ' passed, ' + $report.Failed + ' failed')
if ($failed.Count -gt 0) { exit 1 }
exit 0
