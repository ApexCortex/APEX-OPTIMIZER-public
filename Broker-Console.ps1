#Requires -Version 5.1
[CmdletBinding()]
param([Parameter(Mandatory)][ValidateSet('Enroll','ChangePassword','ResetPassword','RepairDeployment','ApproveStartup','RegisterTask','RemoveTask','Deploy','RollbackDeployment','AttestPolicy')][string]$Action,[ValidateSet('Machine','CurrentUser')][string]$Scope='CurrentUser',[string]$TargetSid,[string]$InputPath,[string]$SourceDirectory,[string]$Reason,[switch]$Acknowledge)
$ErrorActionPreference='Stop'
Set-StrictMode -Version 3.0
# Bootstrap functions are identical to Startup-Runner.ps1; independent tests enforce parity.
function Get-NfbBootstrapRoots {
    if ([Environment]::Is64BitOperatingSystem -and -not [Environment]::Is64BitProcess) { throw 'The protected bootstrap requires the native 64-bit host.' }
    $code=Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'ApexOptimizer'
    $data=Join-Path ([Environment]::GetFolderPath('CommonApplicationData')) 'ApexOptimizer'
    return @{ Code=$code; Releases=(Join-Path $code 'Releases'); Pointer=(Join-Path $code 'active.json'); RecoveryPointer=(Join-Path $code 'recovery.json'); Journal=(Join-Path $data 'Deployment\transaction.json'); Host=(Join-Path ([Environment]::GetFolderPath('Windows')) 'System32\WindowsPowerShell\v1.0\powershell.exe') }
}

function Assert-NfbBootstrapPath { param([string]$Path)
    if ($Path -notmatch '^[A-Za-z]:\\' -or $Path.StartsWith('\\') -or $Path.Substring(2).Contains(':')) { throw 'Unsafe bootstrap path.' }
    $writers=@('S-1-5-18','S-1-5-32-544','S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464')
    $candidate=[IO.Path]::GetFullPath($Path)
    $mask=[Security.AccessControl.FileSystemRights]::Write -bor [Security.AccessControl.FileSystemRights]::Delete -bor [Security.AccessControl.FileSystemRights]::DeleteSubdirectoriesAndFiles -bor [Security.AccessControl.FileSystemRights]::ChangePermissions -bor [Security.AccessControl.FileSystemRights]::TakeOwnership
    while ($candidate) {
        $item=Get-Item -LiteralPath $candidate -Force -ErrorAction Stop
        if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Bootstrap cannot traverse reparse points.' }
        $acl=Get-Acl -LiteralPath $candidate -ErrorAction Stop
        if ($writers -notcontains $acl.GetOwner([Security.Principal.SecurityIdentifier]).Value) { throw 'Bootstrap filesystem ownership is untrusted.' }
        $raw=New-Object Security.AccessControl.RawSecurityDescriptor($acl.GetSecurityDescriptorBinaryForm(),0)
        if ($null -eq $raw.DiscretionaryAcl) { throw 'Bootstrap ACL cannot be null.' }
        foreach ($rule in $acl.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier])) {
            if ($rule.PropagationFlags -band [Security.AccessControl.PropagationFlags]::InheritOnly) { continue }
            if ($rule.AccessControlType -eq 'Allow' -and ($rule.FileSystemRights -band $mask) -and $writers -notcontains $rule.IdentityReference.Value) { throw 'Bootstrap path is writable or replaceable by an untrusted principal.' }
        }
        $parent=[IO.Path]::GetDirectoryName($candidate); if ($parent -eq $candidate) { break }; $candidate=$parent
    }
}

function Read-NfbBootstrapJson { param([string]$Path,[int]$Bound=65536)
    Assert-NfbBootstrapPath $Path
    $stream=New-Object IO.FileStream($Path,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
    try {
        if ($stream.Length -gt $Bound) { throw 'Bootstrap record is oversized.' }
        $reader=New-Object IO.StreamReader($stream,[Text.Encoding]::UTF8,$true)
        try { return $reader.ReadToEnd() | ConvertFrom-Json -ErrorAction Stop } finally { $reader.Dispose() }
    } finally { $stream.Dispose() }
}

function Get-NfbBootstrapSelection { param([string]$ScriptPath,[switch]$Recovery)
    $roots=Get-NfbBootstrapRoots
    $name='Startup-Runner.ps1'; if ($Recovery) { $name='Broker-Console.ps1' }
    if ([IO.Path]::GetFullPath($ScriptPath) -cne (Join-Path $roots.Code $name)) { throw 'Bootstrap is outside the fixed installed root.' }
    Assert-NfbBootstrapPath $ScriptPath; Assert-NfbBootstrapPath $roots.Host
    $pointerPath=$roots.Pointer; if ($Recovery) { $pointerPath=$roots.RecoveryPointer }
    $pointer=Read-NfbBootstrapJson $pointerPath 2048
    $schema='nfb-active-v1'; if ($Recovery) { $schema='nfb-recovery-payload-v1' }
    if ($pointer.Schema -cne $schema -or $pointer.ReleaseId -notmatch '^[A-F0-9]{64}$') { throw 'Untrusted deployment pointer.' }
    if (-not $Recovery) {
        $journal=Read-NfbBootstrapJson $roots.Journal 16384
        if ($journal.Schema -cne 'nfb-deployment-journal-v1' -or $journal.State -notin @('Committed','RolledBack')) { throw 'Interrupted deployment blocks privileged loading.' }
        $expected=$journal; if ($journal.State -eq 'RolledBack') { $expected=$journal.Previous }
        if (-not $expected -or $expected.Transaction -cne $pointer.Transaction -or $expected.ReleaseId -cne $pointer.ReleaseId) { throw 'Deployment pointer and intent do not agree.' }
    }
    $slot=Join-Path $roots.Releases $pointer.ReleaseId; Assert-NfbBootstrapPath $slot
    $manifest=Read-NfbBootstrapJson (Join-Path $slot 'manifest.json')
    $allowed=@('APEX-OPTIMIZER.ps1','Core.ps1','Theme.ps1','Widgets.ps1','TweakCatalog.ps1','Contracts.ps1','Recovery.ps1','Engine.ps1','Planning.ps1','Governor.ps1','Security.ps1','Ownership.ps1','Startup.ps1','Scheduler.ps1','Startup-Runner.ps1','Authentication.ps1','Deployment.ps1','PolicyProvenance.ps1','Broker-Console.ps1','DashboardPanel.ps1','Dialogs.ps1','GUI.ps1','Recovery-Console.ps1','Run-APEX-OPTIMIZER.bat')
    if ($manifest.Schema -cne 'nfb-deployment-manifest-v1' -or $manifest.ReleaseId -cne $pointer.ReleaseId -or @($manifest.Files).Count -ne $allowed.Count -or @(Get-ChildItem -LiteralPath $slot -Force).Count -ne $allowed.Count+1) { throw 'Incomplete or unexpected bootstrap payload.' }
    $seen=@{}; $selfHash=''
    foreach ($file in @($manifest.Files)) {
        if ($allowed -cnotcontains $file.Path -or $seen.ContainsKey($file.Path) -or $file.SHA256 -notmatch '^[A-F0-9]{64}$') { throw 'Untrusted bootstrap manifest entry.' }
        $seen[$file.Path]=$true
        $path=Join-Path $slot $file.Path; Assert-NfbBootstrapPath $path
        $item=Get-Item -LiteralPath $path -Force
        if ($item.PSIsContainer -or $item.Length -gt 4MB -or (Get-FileHash $path -Algorithm SHA256).Hash -cne $file.SHA256) { throw 'Module integrity verification failed before loading.' }
        if ($file.Path -ceq $name) { $selfHash=$file.SHA256 }
    }
    [string[]]$lines=@($manifest.Files | ForEach-Object { $_.Path+':'+$_.SHA256 })
    [Array]::Sort($lines,[StringComparer]::Ordinal)
    $hash=[Security.Cryptography.SHA256]::Create()
    try { $id=([BitConverter]::ToString($hash.ComputeHash([Text.Encoding]::UTF8.GetBytes(($lines -join "`n"))))).Replace('-','') } finally { $hash.Dispose() }
    if ($id -cne $pointer.ReleaseId -or (Get-FileHash $ScriptPath -Algorithm SHA256).Hash -cne $selfHash) { throw 'Bootstrap or manifest digest mismatch.' }
    return @{ Root=$roots.Code; Release=$slot; ReleaseId=$id }
}

# Independent administrative entry point. No password is accepted on the command line.
# This gate precedes every module import and must remain closed until architecture/VM review.
throw 'Development authentication broker is disabled pending independent security qualification.'
$selection=Get-NfbBootstrapSelection $PSCommandPath -Recovery
foreach ($module in @('Security.ps1','Core.ps1','TweakCatalog.ps1','Contracts.ps1','Recovery.ps1','Planning.ps1','Authentication.ps1','Deployment.ps1','Ownership.ps1','PolicyProvenance.ps1','Scheduler.ps1')) { . (Join-Path $selection.Release $module) }
$actor=Assert-NfbBrokerHost
if(-not $TargetSid){ $TargetSid=$actor.Sid }
$result=$null; $password=$null; $newPassword=$null
try {
 switch($Action){
  'Enroll' { $password=Read-Host 'New master passphrase' -AsSecureString; $result=Register-NfbMasterPassword $password }
  'ChangePassword' { $password=Read-Host 'Current master passphrase' -AsSecureString; $newPassword=Read-Host 'New master passphrase' -AsSecureString; $result=Set-NfbMasterPassword $password $newPassword }
  'ResetPassword' { $result=Reset-NfbMasterPassword $TargetSid $Reason -Acknowledge:$Acknowledge }
  'RepairDeployment' { $result=Repair-NfbInterruptedDeployment -Acknowledge:$Acknowledge }
  default {
   $operation=$Action; $digest=''; $input=$null; $contract=$null
   switch($Action){
    'ApproveStartup' { $input=Read-NfbBoundedJson $InputPath; Assert-NfbApproval $input $Scope $TargetSid; $digest=Get-NfbDataDigest $input }
    'AttestPolicy' { $input=Read-NfbBoundedJson $InputPath 32768; $contract=Get-NfbContract $input.ContractId; if(-not $contract){throw 'Unknown policy contract'}; Assert-NfbPolicyProof $input $contract $actor.Sid; $digest=Get-NfbDataDigest $input }
    'Deploy' { $Scope='Machine'; $TargetSid='S-1-5-18'; $input=Read-NfbBoundedJson $InputPath 65536; Assert-NfbDeploymentManifest $input; $digest=Get-NfbDataDigest $input }
    'RollbackDeployment' { $Scope='Machine'; $TargetSid='S-1-5-18'; $j=Read-NfbDeploymentJournal (Get-NfbDeploymentPaths); if(-not $j.Previous){throw 'No prior committed release'}; $digest=Get-NfbDataDigest @{ Transaction=$j.Transaction; ReleaseId=$j.Previous.ReleaseId } }
    { $_ -in @('RegisterTask','RemoveTask') } { $operation='TaskRegister'; if($Action -eq 'RemoveTask'){$operation='TaskRemove'}; $paths=Get-NfbInstalledPaths $Scope $TargetSid; $approved=Read-NfbApproval $paths.Policy $Scope $TargetSid; $spec=New-NfbTaskSpec $approved $paths; $digest=Get-NfbTextDigest $spec.Xml }
   }
   $password=Read-Host 'Master passphrase' -AsSecureString
   $script:NfbBrokerAuthorization=Request-NfbAuthorization $operation $Scope $TargetSid $digest $password
   switch($Action){
    'ApproveStartup' { Save-NfbApproval $input (Get-NfbInstalledPaths $Scope $TargetSid).Policy; $result=@{ Status='Approved' } }
    'AttestPolicy' { Save-NfbPolicyProof $input $contract; $result=@{ Status='Attested' } }
    'Deploy' { $result=Invoke-NfbProtectedDeployment $SourceDirectory $input }
    'RollbackDeployment' { $result=Invoke-NfbDeploymentRollback }
    'RegisterTask' { $result=Sync-NfbStartupTask Register $Scope $TargetSid }
    'RemoveTask' { $result=Sync-NfbStartupTask Remove $Scope $TargetSid }
   }
  }
 }
 $result | ConvertTo-Json -Depth 8
} finally {
 $script:NfbBrokerAuthorization=$null
 if($password){$password.Dispose()}; if($newPassword){$newPassword.Dispose()}
}