#Requires -Version 5.1
[CmdletBinding()]
param()
$ErrorActionPreference='Stop'
Set-StrictMode -Version 3.0
$root=Split-Path $PSScriptRoot -Parent
$testRoot=Join-Path $root ('TestResults\Startup-'+[Guid]::NewGuid().ToString('N'))
$null=[IO.Directory]::CreateDirectory($testRoot)
foreach ($module in @('Core.ps1','TweakCatalog.ps1','Contracts.ps1','Recovery.ps1','Planning.ps1','Security.ps1','Ownership.ps1','Governor.ps1','Startup.ps1','Scheduler.ps1')) { . (Join-Path $root $module) }
$script:State.Paths.LogPath=$null; $script:State.Paths.JsonLogPath=$null
$results=New-Object 'Collections.Generic.List[object]'
$script:realQualified=${function:Get-NfbStartupQualification}
$script:realProtected=${function:Assert-NfbProtectedPath}
$script:realAuthorization=${function:Assert-NfbSensitiveAuthorization}
$script:realSave=${function:Save-NfbControllerState}
$script:realApply=${function:Invoke-TweakOperation}
function Assert { param([bool]$Value,[string]$Message='Assertion failed') if (-not $Value) { throw $Message } }
function Rejects { param([scriptblock]$Body) $rejected=$false; try { & $Body | Out-Null } catch { $rejected=$true }; Assert $rejected 'Expected rejection' }
function Copy-Data { param($Data) return ConvertFrom-Json (ConvertTo-Json -InputObject $Data -Depth 32) }
function Get-NfbIdentity { return 'S-1-5-21-0-0-0-1001' }
function Get-NfbExecutionIdentity { return $script:identity }
function Get-NfbStartupQualification { return $true } # Test-only; production gate is asserted below.
function Assert-NfbProtectedPath { param([string]$Path,[string[]]$AdditionalWriters=@()) if ($script:denyPath) { throw 'Injected unsafe ACL' } }
function Get-NfbInstalledPaths { param([string]$Scope,[string]$Sid) return $script:paths }
function Get-NfbEligibility { param([string]$Id) return @{ Eligible=(-not $script:incompatible); Reason='Injected compatibility result' } }
function Get-NfbPolicyObservation { param($Contract) return @{ Status=$script:policy; Reason='Synthetic policy observation' } }
function Get-NfbUtcNow { return $script:now }
function Assert-NfbSensitiveAuthorization { param([string]$Action,[string]$Sid,[string]$Digest) if (-not $script:authorized) { throw 'Injected missing authorization' } }
function Read-NfbRegistryState { param($Resource)
    $script:reads++; if ($script:failRead) { throw 'Injected setting read failure' }
    if ($script:registry.ContainsKey($Resource.Name)) { return Copy-Data $script:registry[$Resource.Name] }
    return @{ Exists=$false; Kind=$null; Value=$null }
}
function Write-NfbRegistryState { param($Resource,$State)
    $script:writes++
    $id=@($script:NfbContracts.Values | Where-Object { @($_.Resources).Count -gt 0 -and @($_.Resources.Name) -contains $Resource.Name })[0].Id
    $journal=Read-NfbJournal $id
    Assert ($journal.State -in @('Applying','Restoring')) 'No durable recovery intent'
    $ledger=Read-NfbControllerState (Join-Path $script:paths.State 'controller-state.json') $script:approval
    Assert ($ledger.Records[$id].Status -eq 'Attempting') 'No durable controller intent'
    $script:registry[$Resource.Name]=Copy-Data $State
}
function Invoke-NfbSchedulerAdapter { param([string]$Operation,$Spec)
    $script:taskCalls.Add($Operation)
    switch ($Operation) {
        'Read' { return $script:task }
        'Create' { Assert (-not $script:task) 'Unexpected replacement'; $script:task=@{ Name=$Spec.Name; Xml=$Spec.Xml; Sddl=$Spec.Sddl; Enabled=$false }; if ($script:tamperTask) { $script:task.Xml=$script:task.Xml.Replace('IgnoreNew','Parallel') } }
        'Enable' { $script:task.Enabled=$true; $script:task.Xml=$script:task.Xml.Replace('<Enabled>false</Enabled>','<Enabled>true</Enabled>') }
        'Disable' { $script:task.Enabled=$false; $script:task.Xml=$script:task.Xml.Replace('<Settings><MultipleInstancesPolicy>','<Settings><MultipleInstancesPolicy>'); $script:task.Xml=$script:task.Xml.Replace('<AllowStartOnDemand>true</AllowStartOnDemand><Enabled>true</Enabled>','<AllowStartOnDemand>true</AllowStartOnDemand><Enabled>false</Enabled>') }
        'Remove' { $script:task=$null }
    }
}
function Reset-Fixture {
    . (Join-Path $root 'Contracts.ps1')
    foreach ($contract in $script:NfbContracts.Values) { $contract.AutomaticEligible=$true }
    $dir=Join-Path $testRoot ([Guid]::NewGuid().ToString('N')); $null=[IO.Directory]::CreateDirectory($dir)
    $script:State.Runtime.RecoveryRoot=$dir
    $script:paths=@{ State=$dir; Policy=(Join-Path $dir 'approval.json'); Code='C:\Program Files\ApexOptimizer'; Host='C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe' }
    $script:identity=@{ Sid=(Get-NfbIdentity); System=$false; Elevated=$false }
    $script:registry=@{ PhoneLink=@{ Exists=$true; Kind='String'; Value='approved original' }; YourPhone=@{ Exists=$false; Kind=$null; Value=$null } }
    $script:reads=0; $script:writes=0; $script:failRead=$false; $script:denyPath=$false; $script:incompatible=$false
    $script:authorized=$false; $script:policy='Unmanaged'; $script:now=[DateTime]::UtcNow; $script:task=$null; $script:tamperTask=$false
    $script:taskCalls=New-Object 'Collections.Generic.List[string]'
    Set-Item function:Save-NfbControllerState $script:realSave
    Set-Item function:Invoke-TweakOperation $script:realApply
    $entry=New-Entry 'DisablePhoneLink'
    $script:approval=Copy-Data @{ Schema='nfb-approval-v1'; Scope='CurrentUser'; Identity=(Get-NfbIdentity); Enabled=$true; Revision=1; ApprovalId=[Guid]::NewGuid().ToString('N'); Profiles=@(@{ Id='Main'; Entries=@($entry) }) }
    $null=Write-AtomicJson $script:paths.Policy $script:approval
}
function New-Entry { param([string]$Id)
    $c=Get-NfbContract $Id
    return @{ Id=$Id; Version=$c.Version; ContractDigest=(Get-NfbContractDigest $c); Ownership='ApplicationManaged'; Intent='MaintainAbsent'; Baseline=@($c.Resources | ForEach-Object { @{ Resource=$_; Original=(Read-NfbRegistryState $_) } }) }
}
function Run-Controller { return Invoke-NfbReconciliation $script:approval $script:paths.State }
function Get-Ledger { return Read-NfbControllerState (Join-Path $script:paths.State 'controller-state.json') $script:approval }
function Set-Ledger { param($Ledger) Save-NfbControllerState (Join-Path $script:paths.State 'controller-state.json') $Ledger $script:approval }
function Check { param([string]$Name,[scriptblock]$Body)
    Reset-Fixture
    try { & $Body; $results.Add(@{ Name=$Name; Result='PASS' }); Write-Host "PASS $Name" }
    catch { $results.Add(@{ Name=$Name; Result='FAIL'; Detail=$_.Exception.Message; Location=$_.ScriptStackTrace }); Write-Host "FAIL $Name : $($_.Exception.Message)" }
}
Check 'Production qualification and authentication remain closed' {
    Assert (-not (& $script:realQualified))
    Rejects { & $script:realAuthorization ApproveStartup (Get-NfbIdentity) 'untrusted' }
    $text=Get-Content (Join-Path $root 'Startup-Runner.ps1') -Raw
    Assert ($text.IndexOf("throw 'Development") -lt $text.IndexOf('foreach ($module'))
}
Check 'Approved baseline applies through the real governor and durable journals' {
    $r=Run-Controller; Assert ($r.Results.DisablePhoneLink.Status -eq 'Applied')
    Assert ($script:writes -eq 1); Assert ((Read-NfbJournal DisablePhoneLink).Entries[0].Original.Value -ceq 'approved original')
    Assert ((Get-Ledger).Records.DisablePhoneLink.Attempts -eq 1)
}
Check 'Already-correct resources skip writes and repeated hardware scans' {
    $null=Run-Controller; $script:writes=0; $script:reads=0
    $r=Run-Controller
    Assert ($r.Results.DisablePhoneLink.VerifiedDesiredState -and $script:writes -eq 0)
    Assert ($script:reads -eq 2) 'Only the two approved resources should be read'
    Assert (-not (Get-Command Scan-Hardware -ErrorAction SilentlyContinue)) 'Headless suite loaded hardware scanning'
}
Check 'Approval requires explicit opt-in and exact contract fingerprint' {
    $script:approval.Enabled=$false; Rejects { Run-Controller }
    $script:approval.Enabled=$true; $script:approval.Profiles[0].Entries[0].ContractDigest='invalid'; Rejects { Run-Controller }; Assert ($script:writes -eq 0)
}
Check 'Unknown and managed policy ownership prevent automatic mutation' {
    foreach ($policy in @('Unknown','Managed')) { Reset-Fixture; $script:policy=$policy; $r=Run-Controller; Assert ($r.Results.DisablePhoneLink.Status -eq 'Suspended'); Assert ($script:writes -eq 0) }
}
Check 'Policy suspension stays suspended after policy evidence changes' {
    $script:policy='Managed'; $null=Run-Controller; $script:policy='Unmanaged'; $null=Run-Controller
    Assert ((Get-Ledger).Records.DisablePhoneLink.Status -eq 'Suspended'); Assert ($script:writes -eq 0)
}
Check 'External modification before the first apply suspends ownership' {
    $script:registry.PhoneLink.Value='user override'; $r=Run-Controller
    Assert ($r.Results.DisablePhoneLink.Status -eq 'Suspended'); Assert ($script:writes -eq 0)
}
Check 'Recreated original after success is still an ambiguous external override' {
    $null=Run-Controller; $script:registry.PhoneLink=@{ Exists=$true; Kind='String'; Value='approved original' }; $script:writes=0
    $r=Run-Controller; Assert ($r.Results.DisablePhoneLink.Status -eq 'Suspended'); Assert ($script:writes -eq 0)
}
Check 'Restoration overrides startup even when state resembles its baseline' {
    $null=Run-Controller
    $j=Read-NfbJournal DisablePhoneLink; $j.State='Restored'; Save-NfbJournal $j
    $script:registry.PhoneLink=@{ Exists=$true; Kind='String'; Value='approved original' }; $script:writes=0
    $r=Run-Controller; Assert ($r.Results.DisablePhoneLink.Status -eq 'Suspended'); Assert ($script:writes -eq 0)
}
Check 'Dependencies and conflicts span active profiles' {
    $script:NfbContracts.DisableTeamsAutoStart.Conflicts=@('DisablePhoneLink')
    $second=New-Entry DisableTeamsAutoStart
    $script:approval.Profiles+=Copy-Data @{ Id='Second'; Entries=@($second) }
    $r=Run-Controller; Assert ($r.Results.Count -eq 2); Assert ($script:writes -eq 0)
    Assert ($r.Results.DisablePhoneLink.Status -eq 'Suspended' -and $r.Results.DisableTeamsAutoStart.Status -eq 'Suspended')
}
Check 'Cross-profile dependencies execute before their dependents' {
    $script:NfbContracts.DisableTeamsAutoStart.Dependencies=@('DisablePhoneLink')
    $second=New-Entry DisableTeamsAutoStart; $script:approval.Profiles+=Copy-Data @{ Id='Second'; Entries=@($second) }
    $r=Run-Controller; Assert ($r.Results.DisablePhoneLink.Status -eq 'Applied'); Assert ($r.Results.DisableTeamsAutoStart.VerifiedDesiredState)
}
Check 'Missing approved dependencies and duplicate profile entries fail closed' {
    $script:NfbContracts.DisablePhoneLink.Dependencies=@('DisableTeamsAutoStart'); $script:approval.Profiles[0].Entries[0].ContractDigest=Get-NfbContractDigest (Get-NfbContract DisablePhoneLink)
    $r=Run-Controller; Assert ($r.Results.DisablePhoneLink.Status -eq 'Suspended')
    $script:approval.Profiles+=Copy-Data @{ Id='Duplicate'; Entries=@($script:approval.Profiles[0].Entries[0]) }; Rejects { Run-Controller }
}
Check 'Operation budget defers independent approved settings deterministically' {
    $second=New-Entry DisableTeamsAutoStart; $script:approval.Profiles+=Copy-Data @{ Id='Second'; Entries=@($second) }
    $r=Invoke-NfbReconciliation $script:approval $script:paths.State -MaximumOperations 1
    Assert ($r.Operations -eq 1 -and $r.Results.DisableTeamsAutoStart.Status -eq 'Deferred')
}
Check 'Current compatibility is revalidated before applying' {
    $script:incompatible=$true; $r=Run-Controller; Assert ($script:writes -eq 0); Assert ($r.Results.DisablePhoneLink.Status -eq 'Retry')
}
Check 'Controller overlap is rejected without state changes' {
    $lock=Enter-NfbControllerLock $script:paths.State
    try { $r=Run-Controller; Assert ($r.Status -eq 'Busy'); Assert ($script:writes -eq 0); Assert (-not (Test-Path (Join-Path $script:paths.State 'controller-state.json'))) } finally { $lock.Dispose() }
}
Check 'Manual mutation lock also prevents the scheduled governor from writing' {
    $lock=Enter-NfbMutationLock
    try { $r=Run-Controller; Assert ($r.Results.DisablePhoneLink.Status -eq 'Retry'); Assert ($script:writes -eq 0) } finally { $lock.Dispose() }
}
Check 'Three failures persist across restarts and quarantine with backoff' {
    $script:failRead=$true
    for ($i=1; $i -le 3; $i++) {
        $r=Run-Controller; Assert ((Get-Ledger).Records.DisablePhoneLink.Failures -eq $i)
        if ($i -lt 3) { $r=Run-Controller; Assert ($r.Results.DisablePhoneLink.Status -eq 'Backoff') }
        $script:now=$script:now.AddMinutes(10)
    }
    Assert ((Get-Ledger).Records.DisablePhoneLink.Status -eq 'Quarantined')
    $script:failRead=$false; $r=Run-Controller; Assert ($r.Results.DisablePhoneLink.Status -eq 'Quarantined'); Assert ($script:writes -eq 0)
}
Check 'Interrupted controller attempts require independent recovery' {
    $s=New-NfbControllerState $script:approval; $s.Records.DisablePhoneLink.Status='Attempting'; $s.Records.DisablePhoneLink.Attempts=1; Set-Ledger $s
    $r=Run-Controller; Assert ($r.Results.DisablePhoneLink.Status -eq 'RecoveryRequired'); Assert ($script:writes -eq 0)
}
Check 'Interrupted recovery journals prevent autonomous retries' {
    $null=Run-Controller; $j=Read-NfbJournal DisablePhoneLink; $j.State='Applying'; Save-NfbJournal $j; $script:writes=0
    $r=Run-Controller; Assert ($r.Results.DisablePhoneLink.Status -eq 'RecoveryRequired'); Assert ($script:writes -eq 0)
}
Check 'Failure ledger persistence failure stops before mutation' {
    function Save-NfbControllerState { throw 'Injected disk full' }
    Rejects { Run-Controller }; Assert ($script:writes -eq 0)
}
Check 'Corrupt and stale approval ledgers are never reset silently' {
    $path=Join-Path $script:paths.State 'controller-state.json'; Set-Content $path '{bad'
    Rejects { Run-Controller }; Assert ($script:writes -eq 0)
    $s=New-NfbControllerState $script:approval; Set-Ledger $s; $script:approval.Revision=2
    Rejects { Run-Controller }; Assert ($script:writes -eq 0)
}
Check 'Tampered recovery resources cannot be restored or reapplied' {
    $null=Run-Controller; $p=Get-NfbJournalPath DisablePhoneLink; $j=Read-NfbJournal DisablePhoneLink
    $j.Entries[0].Resource.Sub='Software\Unauthorized'; $null=Write-AtomicJson $p $j; $script:writes=0
    $r=Run-Controller; Assert ($r.Results.DisablePhoneLink.Status -eq 'Retry'); Assert ($script:writes -eq 0)
    $r=Restore-TweakCore DisablePhoneLink; Assert ($r.Status -eq 'Failed')
}
Check 'Cross-user, elevated user and SYSTEM user-scope execution are refused' {
    foreach ($identity in @(@{ Sid='S-1-5-21-0-0-0-1002'; Elevated=$false; System=$false },@{ Sid=(Get-NfbIdentity); Elevated=$true; System=$false },@{ Sid='S-1-5-18'; Elevated=$true; System=$true })) {
        $script:identity=$identity; Rejects { Run-Controller }; Assert ($script:writes -eq 0)
    }
}
Check 'User-owned contracts cannot enter a machine approval' {
    $script:approval.Scope='Machine'; $script:approval.Identity='S-1-5-18'; $script:identity=@{ Sid='S-1-5-18'; Elevated=$true; System=$true }
    Rejects { Run-Controller }; Assert ($script:writes -eq 0)
}
Check 'Protected code and configuration ACL failures block task registration' {
    $script:denyPath=$true; $script:authorized=$true; $script:identity.Elevated=$true
    Rejects { Sync-NfbStartupTask Register CurrentUser (Get-NfbIdentity) }; Assert ($script:taskCalls.Count -eq 0)
}
Check 'Synthetic ACLs reject user write, ownership and parent replacement rights' {
    foreach ($right in @('Write','Delete','DeleteSubdirectoriesAndFiles','ChangePermissions','TakeOwnership')) {
        $acl=New-Object Security.AccessControl.DirectorySecurity
        $acl.SetOwner((New-Object Security.Principal.SecurityIdentifier('S-1-5-32-544')))
        $acl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule((New-Object Security.Principal.SecurityIdentifier('S-1-5-32-544')),'FullControl','Allow')))
        Assert-NfbAclDescriptor $acl (Get-NfbTrustedWriters)
        $acl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule((New-Object Security.Principal.SecurityIdentifier('S-1-5-32-545')),$right,'Allow')))
        Rejects { Assert-NfbAclDescriptor $acl (Get-NfbTrustedWriters) }
    }
}
Check 'Actual checkout fails protected-path validation' {
    Rejects { & $script:realProtected (Join-Path $root 'Startup-Runner.ps1') }
}
Check 'Approval publication cannot bypass missing master-password provider' {
    Rejects { Save-NfbApproval $script:approval $script:paths.Policy }
    Assert ($script:writes -eq 0)
}
Check 'Scheduler opt-in creates disabled, verifies, enables and is idempotent' {
    $script:identity.Elevated=$true; $script:authorized=$true
    $r=Sync-NfbStartupTask Register CurrentUser (Get-NfbIdentity); Assert ($r.Status -eq 'Registered')
    Assert (($script:taskCalls -join ',') -eq 'Read,Create,Read,Enable,Read')
    $script:taskCalls.Clear(); $r=Sync-NfbStartupTask Register CurrentUser (Get-NfbIdentity)
    Assert ($r.Status -eq 'Unchanged' -and ($script:taskCalls -join ',') -eq 'Read')
}
Check 'Scheduler uses SID-specific logon, least privilege and bounded execution' {
    $spec=New-NfbTaskSpec $script:approval $script:paths
    Assert ($spec.Xml.Contains('<LogonType>InteractiveToken</LogonType>') -and $spec.Xml.Contains('<RunLevel>LeastPrivilege</RunLevel>'))
    Assert ($spec.Xml.Contains('<ExecutionTimeLimit>PT30S</ExecutionTimeLimit>') -and $spec.Xml.Contains('IgnoreNew'))
    Assert (-not $spec.Xml.Contains('ExecutionPolicy') -and -not $spec.Xml.Contains('GUI.ps1'))
    Assert ($spec.Xml.Contains('Startup-Runner.ps1'))
}
Check 'Scheduler removal verifies identity and is idempotent' {
    $script:identity.Elevated=$true; $script:authorized=$true; $null=Sync-NfbStartupTask Register CurrentUser (Get-NfbIdentity)
    $r=Sync-NfbStartupTask Remove CurrentUser (Get-NfbIdentity); Assert ($r.Status -eq 'Removed')
    $r=Sync-NfbStartupTask Remove CurrentUser (Get-NfbIdentity); Assert ($r.Status -eq 'Absent')
}
Check 'Task XML modification is refused without overwriting the existing task' {
    $script:identity.Elevated=$true; $script:authorized=$true; $null=Sync-NfbStartupTask Register CurrentUser (Get-NfbIdentity)
    $script:task.Xml=$script:task.Xml.Replace('Startup-Runner.ps1','malicious.ps1'); $script:taskCalls.Clear()
    Rejects { Sync-NfbStartupTask Remove CurrentUser (Get-NfbIdentity) }; Assert (($script:taskCalls -join ',') -eq 'Read')
}
Check 'Failed registration read-back leaves the task disabled' {
    $script:identity.Elevated=$true; $script:authorized=$true; $script:tamperTask=$true
    Rejects { Sync-NfbStartupTask Register CurrentUser (Get-NfbIdentity) }
    Assert (-not $script:task.Enabled -and -not $script:taskCalls.Contains('Enable'))
}
Check 'Unauthorized scheduler changes do not reach the adapter' {
    $script:identity.Elevated=$true; Rejects { Sync-NfbStartupTask Register CurrentUser (Get-NfbIdentity) }; Assert ($script:taskCalls.Count -eq 0)
    $script:authorized=$true; $script:identity.Elevated=$false; Rejects { Sync-NfbStartupTask Register CurrentUser (Get-NfbIdentity) }; Assert ($script:taskCalls.Count -eq 0)
}
Check 'Emergency disable persists without password or restoring configurations' {
    $r=Disable-NfbAutonomy $script:approval $script:paths.State
    Assert ($r.Status -eq 'Disabled' -and -not $r.Restored)
    $r=Run-Controller; Assert ($r.Status -eq 'Disabled'); Assert ($script:writes -eq 0)
}
Check 'Emergency recovery refuses another user identity' {
    $script:identity.Sid='S-1-5-21-0-0-0-1002'
    Rejects { Disable-NfbAutonomy $script:approval $script:paths.State }; Assert ($script:writes -eq 0)
}
Check 'Controller rejects string, fractional, negative and oversized counters' {
    foreach ($value in @('1',1.5,-1,4,$true)) {
        $s=New-NfbControllerState $script:approval; $s.Records.DisablePhoneLink.Attempts=$value
        Rejects { Set-Ledger $s }
    }
}
Check 'Policy changes between planning and the governor prevent writes' {
    $script:observations=0
    function Get-NfbPolicyObservation { param($Contract)
        $script:observations++; $status='Unmanaged'; if ($script:observations -gt 1) { $status='Managed' }; return @{ Status=$status; Reason='Policy race' }
    }
    $r=Run-Controller; Assert ($r.Results.DisablePhoneLink.Status -eq 'Retry'); Assert ($script:writes -eq 0)
}
Check 'Baseline changes after ownership observation are checked again under the mutation lock' {
    function Get-NfbOwnershipDecision { param($Entry,$Journal,[bool]$PreviouslyApplied)
        $script:registry.PhoneLink.Value='concurrent override'; return 'ApplyApprovedBaseline'
    }
    $r=Run-Controller; Assert ($r.Results.DisablePhoneLink.Status -eq 'Retry'); Assert ($script:writes -eq 0)
}
Check 'Task activation rejects an unknown policy before scheduler access' {
    $script:identity.Elevated=$true; $script:authorized=$true; $script:policy='Unknown'
    Rejects { Sync-NfbStartupTask Register CurrentUser (Get-NfbIdentity) }; Assert ($script:taskCalls.Count -eq 0)
}
Check 'Task ACL tampering prevents removal of a foreign task' {
    $script:identity.Elevated=$true; $script:authorized=$true; $null=Sync-NfbStartupTask Register CurrentUser (Get-NfbIdentity)
    $script:task.Sddl+='(A;;GA;;;BU)'; $script:taskCalls.Clear()
    Rejects { Sync-NfbStartupTask Remove CurrentUser (Get-NfbIdentity) }; Assert (($script:taskCalls -join ',') -eq 'Read')
}
Check 'Disabled tasks are not silently reactivated' {
    $script:identity.Elevated=$true; $script:authorized=$true; $null=Sync-NfbStartupTask Register CurrentUser (Get-NfbIdentity)
    $spec=New-NfbTaskSpec $script:approval $script:paths; Invoke-NfbSchedulerAdapter Disable $spec; $script:taskCalls.Clear()
    Rejects { Sync-NfbStartupTask Register CurrentUser (Get-NfbIdentity) }; Assert (($script:taskCalls -join ',') -eq 'Read')
}
Check 'Injected second actions and XML entities cannot pass verification' {
    $spec=New-NfbTaskSpec $script:approval $script:paths
    $a=@{ Name=$spec.Name; Sddl=$spec.Sddl; Enabled=$false; Xml=$spec.Xml.Replace('</Actions>','<Exec><Command>evil.exe</Command></Exec></Actions>') }
    Rejects { Assert-NfbTaskMatches $a $spec $false }
    Rejects { ConvertTo-NfbTaskCanonicalXml ('<!DOCTYPE Task [<!ENTITY x SYSTEM "file:///C:/secret">]>'+$spec.Xml) $false }
}
Check 'Untrusted filesystem ownership fails even with a restrictive DACL' {
    $acl=New-Object Security.AccessControl.DirectorySecurity
    $acl.SetOwner((New-Object Security.Principal.SecurityIdentifier((Get-NfbIdentity))))
    $acl.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule((New-Object Security.Principal.SecurityIdentifier('S-1-5-32-544')),'FullControl','Allow')))
    Rejects { Assert-NfbAclDescriptor $acl (Get-NfbTrustedWriters) }
}
Check 'Oversized approval files and executable legacy approval formats are rejected' {
    Set-Content -LiteralPath $script:paths.Policy -Value ('x'*262145) -Encoding UTF8
    Rejects { Read-NfbApproval $script:paths.Policy CurrentUser (Get-NfbIdentity) }
    $script:approval.Schema='legacy-commands'; Rejects { Assert-NfbApproval $script:approval CurrentUser (Get-NfbIdentity) }
}
Check 'Machine task architecture uses a boot trigger and SYSTEM with no user paths' {
    # Synthetic machine contract exists only to test task construction. No machine
    # registry adapter or production optimization is enabled by this fixture.
    $script:NfbContracts.DisablePhoneLink.Scope='Machine'
    $script:approval.Scope='Machine'; $script:approval.Identity='S-1-5-18'
    $script:approval.Profiles[0].Entries[0].ContractDigest=Get-NfbContractDigest (Get-NfbContract DisablePhoneLink)
    function Get-NfbIdentity { return 'S-1-5-18' }
    $spec=New-NfbTaskSpec $script:approval $script:paths
    Assert ($spec.Name -eq 'Machine-Startup' -and $spec.Xml.Contains('<BootTrigger>') -and $spec.Xml.Contains('<LogonType>ServiceAccount</LogonType>'))
    Assert (-not $spec.Xml.Contains('<LogonTrigger>') -and -not $spec.Xml.Contains('LocalAppData'))
}
$failed=@($results | Where-Object Result -eq FAIL)
$fingerprints=@(Get-ChildItem $root -Filter '*.ps1' | Sort-Object Name | ForEach-Object { @{ Path=$_.Name; SHA256=(Get-FileHash $_.FullName -Algorithm SHA256).Hash } })
$fingerprints+=@{ Path='Tests/Test-Startup.ps1'; SHA256=(Get-FileHash $PSCommandPath -Algorithm SHA256).Hash }
$report=[ordered]@{ Schema='nfb-startup-evidence-v1'; Host=$PSVersionTable.PSVersion.ToString(); GitRevision=(& git -C $root rev-parse HEAD | Out-String).Trim(); Scope='Mocked policy, registry, identity, scheduler and protected-path adapters; actual repository-local journals and synthetic Windows ACL objects. No task registration or Windows settings changed.'; Passed=($results.Count-$failed.Count); Failed=$failed.Count; Tests=$results.ToArray(); SourceFingerprints=$fingerprints }
$null = [IO.Directory]::CreateDirectory((Join-Path $root 'TestResults'))
$report | ConvertTo-Json -Depth 16 | Set-Content (Join-Path $root 'TestResults/startup-latest.json') -Encoding UTF8
Write-Host "Startup results: $($report.Passed) passed, $($report.Failed) failed"
if ($failed.Count) { exit 1 }
