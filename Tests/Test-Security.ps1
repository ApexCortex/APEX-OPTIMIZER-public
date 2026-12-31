#Requires -Version 5.1
[CmdletBinding()]
param()
$ErrorActionPreference='Stop'; Set-StrictMode -Version 3.0
$root=Split-Path $PSScriptRoot -Parent
$testRoot=Join-Path $root ('TestResults\Security-'+[Guid]::NewGuid().ToString('N')); $null=[IO.Directory]::CreateDirectory($testRoot)
foreach ($module in @('Core.ps1','TweakCatalog.ps1','Contracts.ps1','Recovery.ps1','Planning.ps1','Security.ps1','Authentication.ps1','Deployment.ps1','Ownership.ps1','PolicyProvenance.ps1','Governor.ps1','Scheduler.ps1')) { . (Join-Path $root $module) }
$script:State.Paths.LogPath=$null; $script:State.Paths.JsonLogPath=$null
$results=New-Object 'Collections.Generic.List[object]'
$script:realHost=${function:Assert-NfbBrokerHost}; $script:realSensitive=${function:Assert-NfbSensitiveAuthorization}; $script:realSaveVault=${function:Save-NfbVault}; $script:realSaveJournal=${function:Save-NfbDeploymentJournal}; $script:realPointer=${function:Set-NfbDeploymentPointer}
$script:realProtected=${function:Assert-NfbProtectedPath}
function Assert { param([bool]$Value,[string]$Message='Assertion failed') if(-not $Value){throw $Message} }
function Rejects { param([scriptblock]$Body) $rejected=$false; try { & $Body | Out-Null } catch { $rejected=$true }; Assert $rejected 'Expected rejection' }
function Copy-Data { param($Value) return ConvertFrom-Json (ConvertTo-Json -InputObject $Value -Depth 32) }
function New-TestPassword {
    $secret=New-Object Security.SecureString
    $random=New-NfbRandomBytes
    foreach($c in [Convert]::ToBase64String($random).ToCharArray()){ $secret.AppendChar($c) }
    $secret.MakeReadOnly(); return $secret
}
function Get-NfbIdentity { return 'S-1-5-21-0-0-0-1001' }
function Get-NfbExecutionIdentity { return $script:actor }
function Get-NfbEpoch { return $script:now }
function Assert-NfbBrokerHost {
    if(-not $script:actor.Elevated -or $script:actor.System -or $script:denyHost){throw 'Injected Windows broker authority failure'}
    return $script:actor
}
function Get-NfbDeploymentQualification { return $true } # Test-only; real system adapters never change live ACLs.
function Get-NfbDeploymentPaths { return $script:paths }
function Assert-NfbProtectedPath { param([string]$Path,[string[]]$AdditionalWriters=@()) if($script:denyAcl){throw 'Injected unsafe permissions'}; if(-not [IO.File]::Exists($Path) -and -not [IO.Directory]::Exists($Path)){throw ('Missing fixture path: '+$Path)} }
function Assert-NfbCredentialStorage { param([string]$Path,[switch]$ParentOnly) if($script:publicCredentialRead -and -not $ParentOnly){throw 'Injected public credential read access'}; Assert-NfbProtectedPath ([IO.Path]::GetDirectoryName($Path)); if([IO.File]::Exists($Path)){Assert-NfbProtectedPath $Path} }
function Set-NfbProvisionedAcl { param([string]$Path,[string]$Role,[string]$Sid) $script:aclCalls.Add(@{ Path=$Path; Role=$Role }); if($script:failProvision){throw 'Injected ACL provisioning failure'} }
function Assert-NfbSensitiveAuthorization { param([string]$Action,[string]$Sid,[string]$Digest) if(-not $script:grant){throw 'Injected missing capability'} }
$script:mockSensitive=${function:Assert-NfbSensitiveAuthorization}
function Get-NfbMachineDigest { return ('A'*64) }
function Get-NfbPolicyProvenanceQualification { return $true }
function Get-NfbPolicyMarkerObservation { param($Contract) return @{ Status=$script:markers; Reason='Simulated live policy inventory' } }
function Get-NfbInstalledPaths { param([string]$Scope,[string]$Sid) return @{ Code=$script:paths.Code; Policy=(Join-Path $script:paths.Policies ($Scope+'-'+$Sid+'.json')); State=$script:State.Runtime.RecoveryRoot; Host=(Join-Path $script:paths.Code 'host.exe') } }
function Read-NfbRegistryState { param($Resource) return @{ Exists=$false; Kind=$null; Value=$null } }
function Write-NfbRegistryState { throw 'This suite must not execute a real setting mutation' }
function New-Source { param([string]$Label)
    $dir=Join-Path $script:fixture $Label; $null=[IO.Directory]::CreateDirectory($dir)
    foreach($name in Get-NfbPayloadNames){ [IO.File]::WriteAllText((Join-Path $dir $name),("throw 'An inert payload was executed'`n# "+$name+':'+$Label),(New-Object Text.UTF8Encoding($false))) }
    return $dir
}
function New-Proof {
    $c=Get-NfbContract DisablePhoneLink
    return Copy-Data @{ Schema='nfb-policy-proof-v1'; ContractId=$c.Id; Identity=(Get-NfbIdentity); ContractDigest=(Get-NfbContractDigest $c); MachineDigest=(Get-NfbMachineDigest); Authority='WindowsAdministratorInventory'; SurveyId=[Guid]::NewGuid().ToString('N'); IssuedEpoch=$script:now; ExpiresEpoch=($script:now+300); ResourceKeys=@($c.Resources | ForEach-Object { Get-NfbResourceKey $_ }); Observations=@(foreach($name in @('GPO','MDM','LocalPolicy','ManagementAgents','UserOverride')){ @{ Source=$name; Complete=$true; Status='Unmanaged'; EvidenceKind='AuthoritativeInventory'; EvidenceDigest=('B'*64) } }) }
}
$script:now=[long]1700000000; $script:password=New-TestPassword; $script:wrongPassword=New-TestPassword
$script:template=New-NfbVault (Get-NfbIdentity) $script:password
function Reset-Fixture {
    $script:fixture=Join-Path $testRoot ([Guid]::NewGuid().ToString('N')); $code=Join-Path $script:fixture 'Code'; $data=Join-Path $script:fixture 'Data'
    $script:paths=@{ Code=$code; Releases=(Join-Path $code 'Releases'); Data=$data; Deployment=(Join-Path $data 'Deployment'); Auth=(Join-Path $data 'Auth'); Policies=(Join-Path $data 'Policies'); State=(Join-Path $data 'State'); Pointer=(Join-Path $code 'active.json'); RecoveryPointer=(Join-Path $code 'recovery.json'); Journal=(Join-Path $data 'Deployment\transaction.json'); Bootstrap=(Join-Path $code 'Startup-Runner.ps1') }
    foreach($dir in @($code,$data,$script:paths.Releases,$script:paths.Deployment,$script:paths.Auth,$script:paths.Policies,$script:paths.State)){ $null=[IO.Directory]::CreateDirectory($dir) }
    $script:actor=@{ Sid=(Get-NfbIdentity); Elevated=$true; System=$false }; $script:now=[long]1700000000
    $script:denyHost=$false; $script:denyAcl=$false; $script:publicCredentialRead=$false; $script:failProvision=$false; $script:grant=$true; $script:markers='NoKnownMarkers'
    $script:aclCalls=New-Object 'Collections.Generic.List[object]'; $script:NfbBrokerAuthorization=$null
    $script:State.Runtime.RecoveryRoot=$script:paths.State
    Set-Item function:Save-NfbVault $script:realSaveVault; Set-Item function:Save-NfbDeploymentJournal $script:realSaveJournal; Set-Item function:Set-NfbDeploymentPointer $script:realPointer
    Set-Item function:script:Assert-NfbSensitiveAuthorization $script:mockSensitive
    $script:source=New-Source 'VersionOne'; $script:manifest=New-NfbDeploymentManifest $script:source
    Save-NfbVault (Copy-Data $script:template)
    $script:aclCalls.Clear()
}
function New-Token { param([string]$Action='ApproveStartup',[string]$Scope='CurrentUser',[string]$Target=(Get-NfbIdentity),[string]$Digest=('C'*64))
    return Request-NfbAuthorization $Action $Scope $Target $Digest $script:password
}
function Check { param([string]$Name,[scriptblock]$Body)
    Reset-Fixture
    try { & $Body; $results.Add(@{ Name=$Name; Result='PASS' }); Write-Host "PASS $Name" }
    catch { $results.Add(@{ Name=$Name; Result='FAIL'; Detail=$_.Exception.Message; Location=$_.ScriptStackTrace }); Write-Host "FAIL $Name : $($_.Exception.Message)" }
}
Check 'All production qualification gates remain closed' {
    Assert (-not (Get-NfbStartupQualification))
    Rejects { & $script:realHost }
    $text=Get-Content (Join-Path $root 'Deployment.ps1') -Raw; Assert ($text.Contains('function Get-NfbDeploymentQualification { return $false }'))
    $text=Get-Content (Join-Path $root 'PolicyProvenance.ps1') -Raw; Assert ($text.Contains('function Get-NfbPolicyProvenanceQualification { return $false }'))
}
Check 'Enrollment uses random salt and key and does not store plaintext secrets' {
    $path=Get-NfbVaultPath (Get-NfbIdentity); [IO.File]::Move($path,$path+'.seed')
    $r=Register-NfbMasterPassword $script:password; Assert ($r.Status -eq 'Enrolled')
    $v=Read-NfbVault (Get-NfbIdentity); Assert ($v.Salt -cne $script:template.Salt -and $v.AuthorizationKey -cne $script:template.AuthorizationKey)
    $outer=Get-Content $path -Raw; Assert (-not $outer.Contains($v.Verifier) -and -not $outer.Contains($v.AuthorizationKey))
    Rejects { Register-NfbMasterPassword $script:password }
}
Check 'Enrollment rejects short passwords and SYSTEM credentials' {
    $short=New-Object Security.SecureString; $short.AppendChar('x')
    try { Rejects { New-NfbVault (Get-NfbIdentity) $short } } finally { $short.Dispose() }
    Rejects { Get-NfbVaultPath 'S-1-5-18' }
}
Check 'Correct authentication issues an action-bound one-use capability' {
    $token=New-Token
    Assert (Use-NfbAuthorization $token ApproveStartup (Get-NfbIdentity) ('C'*64))
    Rejects { Use-NfbAuthorization $token ApproveStartup (Get-NfbIdentity) ('C'*64) }
    Assert (@((Read-NfbVault (Get-NfbIdentity)).Pending).Count -eq 0)
}
Check 'Wrong passwords consume persistent retry attempts before verification' {
    for($i=1;$i -le 5;$i++){
        Rejects { Request-NfbAuthorization ApproveStartup CurrentUser (Get-NfbIdentity) ('C'*64) $script:wrongPassword }
        $v=Read-NfbVault (Get-NfbIdentity); Assert ($v.Attempts -eq $i); if($i -lt 5){$script:now=$v.NextAllowedEpoch}
    }
    Assert ($v.NextAllowedEpoch-$script:now -eq 900)
    Rejects { New-Token }; Assert (@((Read-NfbVault (Get-NfbIdentity)).Pending).Count -eq 0)
}
Check 'Authorization expiry, future time and clock rollback fail closed' {
    $t=New-Token; $script:now=$t.ExpiresEpoch; Rejects { Use-NfbAuthorization $t ApproveStartup (Get-NfbIdentity) ('C'*64) }
    $script:now=[long]1699999999; Rejects { New-Token }
}
Check 'Capabilities reject action, digest, target and identity mismatch without consuming valid consent' {
    $t=New-Token
    Rejects { Use-NfbAuthorization $t TaskRemove (Get-NfbIdentity) ('C'*64) }
    Rejects { Use-NfbAuthorization $t ApproveStartup (Get-NfbIdentity) ('D'*64) }
    Rejects { Use-NfbAuthorization $t ApproveStartup 'S-1-5-21-0-0-0-1002' ('C'*64) }
    $script:actor.Sid='S-1-5-21-0-0-0-1002'; Rejects { Use-NfbAuthorization $t ApproveStartup (Get-NfbIdentity) ('C'*64) }; $script:actor.Sid=Get-NfbIdentity
    Assert (Use-NfbAuthorization $t ApproveStartup (Get-NfbIdentity) ('C'*64))
}
Check 'Authorization MAC tampering is detected' {
    $t=New-Token; $bad=Copy-Data $t; $bad.Digest='D'*64
    Rejects { Use-NfbAuthorization $bad ApproveStartup (Get-NfbIdentity) ('D'*64) }
    Assert (Use-NfbAuthorization $t ApproveStartup (Get-NfbIdentity) ('C'*64))
}
Check 'Credential corruption never creates a default password or authorization key' {
    $path=Get-NfbVaultPath (Get-NfbIdentity); $outer=Read-NfbBoundedJson $path; $outer.Cipher='bad'; $null=Write-AtomicJson $path $outer
    Rejects { Read-NfbVault (Get-NfbIdentity) }; Rejects { New-Token }; Rejects { Register-NfbMasterPassword $script:password }
}
Check 'Credential KDF downgrade and retry-counter tampering are rejected' {
    $v=Copy-Data $script:template; $v.Iterations=1000; Rejects { Save-NfbVault $v }
    $v=Copy-Data $script:template; $v.Attempts='0'; Rejects { Save-NfbVault $v }
}
Check 'DPAPI binds protected records to their identity entropy and detects corruption' {
    $bytes=[Text.Encoding]::UTF8.GetBytes('public non-secret encryption test'); $protected=Protect-NfbVaultBytes $bytes (Get-NfbIdentity)
    Assert (Test-NfbFixedWorkEqual $bytes (Unprotect-NfbVaultBytes $protected (Get-NfbIdentity)))
    Rejects { Unprotect-NfbVaultBytes $protected 'S-1-5-21-0-0-0-1002' }
    $protected[0]=$protected[0] -bxor 1; Rejects { Unprotect-NfbVaultBytes $protected (Get-NfbIdentity) }
}
Check 'Authenticated password change invalidates all existing capabilities' {
    $old=New-Token; $new=New-TestPassword
    try {
        $r=Set-NfbMasterPassword $script:password $new; Assert ($r.Status -eq 'Changed')
        Rejects { Use-NfbAuthorization $old ApproveStartup (Get-NfbIdentity) ('C'*64) }
        $token=Request-NfbAuthorization ApproveStartup CurrentUser (Get-NfbIdentity) ('C'*64) $new
        Assert (Use-NfbAuthorization $token ApproveStartup (Get-NfbIdentity) ('C'*64))
    } finally { $new.Dispose() }
}
Check 'Unauthorized Windows identities cannot enroll, authenticate or reset credentials' {
    $script:actor.Elevated=$false; Rejects { New-Token }; Rejects { Reset-NfbMasterPassword (Get-NfbIdentity) 'recovery' -Acknowledge }
    $script:actor.Elevated=$true; $script:actor.System=$true; Rejects { New-Token }
}
Check 'Administrator reset preserves corrupt credential evidence and does not restore settings' {
    $path=Get-NfbVaultPath (Get-NfbIdentity); [IO.File]::WriteAllText($path,'corrupt credential')
    Rejects { Reset-NfbMasterPassword (Get-NfbIdentity) 'reviewed recovery' }
    $script:actor.Sid='S-1-5-21-0-0-0-1002'
    $r=Reset-NfbMasterPassword (Get-NfbIdentity) 'reviewed recovery' -Acknowledge
    Assert ($r.Status -eq 'Reset' -and -not $r.RestorationPerformed -and -not [IO.File]::Exists($path))
    Assert (@(Get-ChildItem $script:paths.Auth -Filter '*.audit.json').Count -eq 1)
    Assert (@(Get-ChildItem $script:paths.Auth | Where-Object Name -match 'recovery-[a-f0-9]{32}$').Count -eq 1)
}
Check 'Concurrent authentication and consume operations are serialized' {
    $lock=Enter-NfbAuthLock (Get-NfbIdentity)
    try { Rejects { New-Token }; Assert ((Read-NfbVault (Get-NfbIdentity)).Attempts -eq 0) } finally { $lock.Dispose() }
}
Check 'Failed credential intent persistence prevents capability issuance' {
    function Save-NfbVault { throw 'Injected credential disk full' }
    Rejects { New-Token }; Assert (@((Read-NfbVault (Get-NfbIdentity)).Pending).Count -eq 0)
}
Check 'Failed durable consumption prevents the authorized side effect' {
    $t=New-Token
    function Save-NfbVault { throw 'Injected consume persistence failure' }
    Rejects { Use-NfbAuthorization $t ApproveStartup (Get-NfbIdentity) ('C'*64) }
}
Check 'Authenticated approval publication uses the real one-use broker adapter' {
    $c=Get-NfbContract DisablePhoneLink
    $approval=Copy-Data @{ Schema='nfb-approval-v1'; Scope='CurrentUser'; Identity=(Get-NfbIdentity); Enabled=$true; Revision=1; ApprovalId=[Guid]::NewGuid().ToString('N'); Profiles=@(@{ Id='Main'; Entries=@(@{ Id=$c.Id; Version=1; ContractDigest=(Get-NfbContractDigest $c); Ownership='ApplicationManaged'; Intent='MaintainAbsent'; Baseline=@($c.Resources | ForEach-Object { @{ Resource=$_; Original=(Read-NfbRegistryState $_) } }) }) }) }
    $script:NfbBrokerAuthorization=New-Token -Digest (Get-NfbDataDigest $approval)
    $path=(Get-NfbInstalledPaths CurrentUser (Get-NfbIdentity)).Policy
    & $script:realSensitive ApproveStartup (Get-NfbIdentity) (Get-NfbDataDigest $approval)
    Rejects { & $script:realSensitive ApproveStartup (Get-NfbIdentity) (Get-NfbDataDigest $approval) }
    # Acquire a new one-use capability for publication itself.
    $script:NfbBrokerAuthorization=New-Token -Digest (Get-NfbDataDigest $approval)
    Set-Item function:Assert-NfbSensitiveAuthorization $script:realSensitive
    Save-NfbApproval $approval $path; Assert ([IO.File]::Exists($path)); Assert (@((Read-NfbVault (Get-NfbIdentity)).Pending).Count -eq 0)
}
Check 'Deployment copies only approved bytes into a versioned slot and commits a verified pointer' {
    $r=Invoke-NfbProtectedDeployment $script:source $script:manifest
    Assert ($r.Status -eq 'Committed'); Assert ((Get-NfbActiveDeployment).ReleaseId -ceq $script:manifest.ReleaseId)
    Assert ($script:aclCalls.Count -eq 26) # directory, 24 payload files, manifest
    $r=Invoke-NfbProtectedDeployment $script:source $script:manifest; Assert ($r.Status -eq 'Unchanged')
}
Check 'Upgrade retains the old immutable release and authenticated rollback can select it' {
    $null=Invoke-NfbProtectedDeployment $script:source $script:manifest
    $second=New-Source VersionTwo; $next=New-NfbDeploymentManifest $second
    $null=Invoke-NfbProtectedDeployment $second $next; Assert ((Get-NfbActiveDeployment).ReleaseId -ceq $next.ReleaseId)
    $r=Invoke-NfbDeploymentRollback; Assert ($r.ReleaseId -ceq $script:manifest.ReleaseId)
    Assert ([IO.Directory]::Exists((Join-Path $script:paths.Releases $next.ReleaseId)))
}
Check 'Unsafe or unauthorized payload paths and altered bytes never activate' {
    $bad=Copy-Data $script:manifest; $bad.Files[0].Path='..\evil.ps1'; Rejects { Invoke-NfbProtectedDeployment $script:source $bad }
    [IO.File]::AppendAllText((Join-Path $script:source 'Core.ps1'),'tampered')
    Rejects { Invoke-NfbProtectedDeployment $script:source $script:manifest }; Assert (-not [IO.File]::Exists($script:paths.Pointer))
}
Check 'Invalid permissions and missing authorization prevent deployment before activation' {
    $script:denyAcl=$true; Rejects { Invoke-NfbProtectedDeployment $script:source $script:manifest }
    $script:denyAcl=$false; $script:grant=$false; Rejects { Invoke-NfbProtectedDeployment $script:source $script:manifest }
    Assert (-not [IO.File]::Exists($script:paths.Pointer))
}
Check 'Provisioning failure leaves no executable active release' {
    $script:failProvision=$true; Rejects { Invoke-NfbProtectedDeployment $script:source $script:manifest }
    Assert (-not [IO.File]::Exists($script:paths.Pointer))
}
Check 'Deployment intent failure prevents pointer switching' {
    function Save-NfbDeploymentJournal { throw 'Injected journal persistence failure' }
    Rejects { Invoke-NfbProtectedDeployment $script:source $script:manifest }; Assert (-not [IO.File]::Exists($script:paths.Pointer))
}
Check 'Interrupted deployment blocks ordinary loading and is independently recoverable' {
    $null=Invoke-NfbProtectedDeployment $script:source $script:manifest
    $previous=Read-NfbDeploymentPointer $script:paths
    $j=@{ Schema='nfb-deployment-journal-v1'; State='Switching'; Transaction=[Guid]::NewGuid().ToString('N'); ReleaseId=$script:manifest.ReleaseId; Previous=$previous; ActorSid=(Get-NfbIdentity) }
    Save-NfbDeploymentJournal $script:paths $j; Rejects { Get-NfbActiveDeployment }
    Rejects { Repair-NfbInterruptedDeployment }
    $r=Repair-NfbInterruptedDeployment -Acknowledge; Assert ($r.Status -eq 'RolledBack' -and -not $r.OptimizationRestorationPerformed)
    Assert ((Get-NfbActiveDeployment).ReleaseId -ceq $script:manifest.ReleaseId)
}
Check 'Recovery uses a separate protected pointer while active deployment is interrupted' {
    $null=Invoke-NfbProtectedDeployment $script:source $script:manifest
    $null=Write-AtomicJson $script:paths.RecoveryPointer @{ Schema='nfb-recovery-payload-v1'; ReleaseId=$script:manifest.ReleaseId }
    $j=Read-NfbDeploymentJournal $script:paths; $j.State='Switching'; Save-NfbDeploymentJournal $script:paths $j
    Rejects { Get-NfbActiveDeployment }; Assert ((Get-NfbRecoveryDeployment).ReleaseId -ceq $script:manifest.ReleaseId)
}
Check 'Concurrent deployments cannot switch the active pointer' {
    $lock=Enter-NfbDeploymentLock $script:paths
    try { Rejects { Invoke-NfbProtectedDeployment $script:source $script:manifest }; Assert (-not [IO.File]::Exists($script:paths.Pointer)) } finally { $lock.Dispose() }
}
Check 'ACL descriptors protect machine secrets and keep user configuration read-only' {
    $machine=New-NfbFilesystemAcl MachineData -Directory
    Assert-NfbExactAcl $machine $machine
    $rules=@($machine.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier])); Assert ($rules.Count -eq 2)
    $approval=New-NfbFilesystemAcl Approval -Directory -Sid (Get-NfbIdentity)
    $user=@($approval.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier]) | Where-Object { $_.IdentityReference.Value -ceq (Get-NfbIdentity) })
    Assert ($user.Count -eq 1 -and -not ($user[0].FileSystemRights -band [Security.AccessControl.FileSystemRights]::Write))
    $bad=New-NfbFilesystemAcl MachineData -Directory; $bad.SetAccessRuleProtection($false,$true); Rejects { Assert-NfbExactAcl $bad $machine }
}
Check 'Destination validation rejects relative, UNC, alternate-stream and escaped roots' {
    foreach($path in @('relative.ps1','D:relative.ps1','\\server\share\code','C:\Windows\evil.ps1',($script:paths.Code+'\x.ps1:payload'),($script:paths.Code+'\..\escaped.ps1'))){ Rejects { Assert-NfbDeploymentDestination $path $script:paths } }
}
Check 'Protected provenance distinguishes complete unmanaged, managed and contradictory evidence' {
    $proof=New-Proof; $c=Get-NfbContract DisablePhoneLink
    Assert-NfbPolicyProof $proof $c (Get-NfbIdentity)
    Assert ((Resolve-NfbPolicyProof $proof $false).Status -eq 'Unmanaged')
    $proof.Observations[0].Status='Managed'; Assert ((Resolve-NfbPolicyProof $proof $false).Status -eq 'Contradictory')
    foreach($o in $proof.Observations){$o.Status='Managed'}; Assert ((Resolve-NfbPolicyProof $proof $false).Status -eq 'Managed')
}
Check 'Unavailable or incomplete authority never yields unmanaged ownership' {
    $proof=New-Proof; $proof.Observations[0].Complete=$false; Assert ((Resolve-NfbPolicyProof $proof $false).Status -eq 'Unavailable')
    $proof.Observations[0].Complete=$true; $proof.Observations[0].Status='Unavailable'; Assert ((Resolve-NfbPolicyProof $proof $false).Status -eq 'Unavailable')
    $proof.Observations=@($proof.Observations | Select-Object -First 4); Rejects { Assert-NfbPolicyProof $proof (Get-NfbContract DisablePhoneLink) (Get-NfbIdentity) }
}
Check 'Provenance rejects missing-policy claims, wrong resources, identity and expired evidence' {
    $proof=New-Proof; $proof.Observations[0].EvidenceKind='NoRegistryMarker'; Rejects { Assert-NfbPolicyProof $proof (Get-NfbContract DisablePhoneLink) (Get-NfbIdentity) }
    $proof=New-Proof; $proof.ResourceKeys[0]='wrong'; Rejects { Assert-NfbPolicyProof $proof (Get-NfbContract DisablePhoneLink) (Get-NfbIdentity) }
    $proof=New-Proof; $proof.Identity='S-1-5-21-0-0-0-1002'; Rejects { Assert-NfbPolicyProof $proof (Get-NfbContract DisablePhoneLink) (Get-NfbIdentity) }
    $proof=New-Proof; $script:now=$proof.ExpiresEpoch; Rejects { Assert-NfbPolicyProof $proof (Get-NfbContract DisablePhoneLink) (Get-NfbIdentity) }
}
Check 'Protected policy publication revalidates and live contradictory markers suspend ownership' {
    $proof=New-Proof; $c=Get-NfbContract DisablePhoneLink; Save-NfbPolicyProof $proof $c
    Assert ((Get-NfbVerifiedPolicyObservation $c).Status -eq 'Unmanaged')
    $script:markers='Managed'; Assert ((Get-NfbVerifiedPolicyObservation $c).Status -eq 'Contradictory')
    $script:denyAcl=$true; Assert ((Get-NfbVerifiedPolicyObservation $c).Status -eq 'Unavailable')
}
Check 'Manual apply and recovery respect contradictory policy ownership' {
    function Get-NfbPolicyObservation { return @{ Status='Contradictory'; Reason='Synthetic conflicting authority' } }
    $r=Invoke-TweakOperation DisablePhoneLink; Assert ($r.Status -eq 'Failed')
    $r=Restore-TweakCore DisablePhoneLink; Assert ($r.Status -eq 'Failed')
}
Check 'Bootstrap entry points keep rejection before imports and use identical validators' {
    $definitions=@{}
    foreach($name in @('Startup-Runner.ps1','Broker-Console.ps1')){
        $path=Join-Path $root $name; $text=Get-Content $path -Raw
        Assert ($text.IndexOf("throw 'Development") -lt $text.IndexOf('foreach ($module'))
        $t=$null; $e=$null; $ast=[Management.Automation.Language.Parser]::ParseFile($path,[ref]$t,[ref]$e); Assert ($e.Count -eq 0)
        $definitions[$name]=@($ast.FindAll({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -match 'NfbBootstrap'},$false) | ForEach-Object { $_.Extent.Text.Replace("`r`n","`n") }) -join "`n"
    }
    Assert ($definitions['Startup-Runner.ps1'] -ceq $definitions['Broker-Console.ps1'])
}
Check 'Actual checkout remains rejected as protected executable code' {
    Rejects { & $script:realProtected (Join-Path $root 'Startup-Runner.ps1') }
}
Check 'Public read permission on credential storage fails before authentication' {
    $script:publicCredentialRead=$true; Rejects { New-Token }
    $expected=New-NfbFilesystemAcl MachineData -Directory
    $bad=New-NfbFilesystemAcl MachineData -Directory
    $bad.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule((New-Object Security.Principal.SecurityIdentifier('S-1-5-11')),'Read','Allow')))
    Rejects { Assert-NfbExactAcl $bad $expected }
}
Check 'Interrupted password verification retains the charged attempt' {
    function Get-NfbPasswordKey { throw 'Injected interruption after credential intent' }
    Rejects { New-Token }; $v=Read-NfbVault (Get-NfbIdentity)
    Assert ($v.Attempts -eq 1 -and @($v.Pending).Count -eq 0)
}
Check 'Cross-user and invalid machine authorization targets are never issued' {
    Rejects { New-Token -Target 'S-1-5-21-0-0-0-1002' }
    Rejects { New-Token -Scope Machine -Target (Get-NfbIdentity) }
    Assert (@((Read-NfbVault (Get-NfbIdentity)).Pending).Count -eq 0)
}
Check 'A corrupted current payload cannot corrupt the pinned recovery version' {
    $null=Invoke-NfbProtectedDeployment $script:source $script:manifest
    $null=Write-AtomicJson $script:paths.RecoveryPointer @{ Schema='nfb-recovery-payload-v1'; ReleaseId=$script:manifest.ReleaseId }
    $second=New-Source VersionTwo; $next=New-NfbDeploymentManifest $second; $null=Invoke-NfbProtectedDeployment $second $next
    [IO.File]::AppendAllText((Join-Path (Join-Path $script:paths.Releases $next.ReleaseId) 'Core.ps1'),'corrupted')
    Rejects { Get-NfbActiveDeployment }; Assert ((Get-NfbRecoveryDeployment).ReleaseId -ceq $script:manifest.ReleaseId)
}
Check 'Package IDs survive JSON conversion, reordered entries and culture changes' {
    $round=Copy-Data $script:manifest
    Assert ((Get-NfbPackageId $round.Files) -ceq $script:manifest.ReleaseId)
    [Array]::Reverse($round.Files); Assert ((Get-NfbPackageId $round.Files) -ceq $script:manifest.ReleaseId)
    $culture=[Threading.Thread]::CurrentThread.CurrentCulture
    try { [Threading.Thread]::CurrentThread.CurrentCulture=[Globalization.CultureInfo]::GetCultureInfo('tr-TR'); Assert ((Get-NfbPackageId $round.Files) -ceq $script:manifest.ReleaseId) } finally { [Threading.Thread]::CurrentThread.CurrentCulture=$culture }
}
Check 'A valid manifest substituted into a different release slot is rejected' {
    $null=Invoke-NfbProtectedDeployment $script:source $script:manifest
    $second=New-Source VersionTwo; $next=New-NfbDeploymentManifest $second; Copy-NfbDeploymentSlot $second $next $script:paths
    $path=Join-Path (Join-Path $script:paths.Releases $script:manifest.ReleaseId) 'manifest.json'
    $null=Write-AtomicJson $path $next
    Rejects { Get-NfbActiveDeployment }; Rejects { Read-NfbReleaseManifest $script:paths $script:manifest.ReleaseId }
}
Check 'Administrator recovery can quarantine a credential whose file ACL requires repair' {
    $script:publicCredentialRead=$true; Rejects { New-Token }
    $r=Reset-NfbMasterPassword (Get-NfbIdentity) 'private parent verified; credential file permissions require repair' -Acknowledge
    Assert ($r.Status -eq 'Reset' -and -not [IO.File]::Exists((Get-NfbVaultPath (Get-NfbIdentity))))
    Assert ($script:aclCalls.Count -eq 1 -and $script:aclCalls[0].Role -eq 'MachineData')
}
$failed=@($results | Where-Object Result -eq FAIL)
$sources=@(Get-ChildItem $root -File -Filter '*.ps1' | Sort-Object Name | ForEach-Object { @{ Path=$_.Name; SHA256=(Get-FileHash $_.FullName -Algorithm SHA256).Hash } })
$sources+=@{ Path='Tests/Test-Security.ps1'; SHA256=(Get-FileHash $PSCommandPath -Algorithm SHA256).Hash }
$report=[ordered]@{ Schema='nfb-security-evidence-v1'; Host=$PSVersionTable.PSVersion.ToString(); GitRevision=(& git -C $root rev-parse HEAD | Out-String).Trim(); Passed=($results.Count-$failed.Count); Failed=$failed.Count; Scope='Actual .NET PBKDF2/HMAC/DPAPI and repository-local encrypted credential/deployment records; mocked Windows identity, permission provisioning, protected-path and selected authorization adapters. Inert payloads never execute; no live ACLs, registry settings or scheduled tasks changed.'; Tests=$results.ToArray(); SourceFingerprints=$sources }
$null = [IO.Directory]::CreateDirectory((Join-Path $root 'TestResults'))
$report | ConvertTo-Json -Depth 16 | Set-Content (Join-Path $root 'TestResults/security-latest.json') -Encoding UTF8
$script:password.Dispose(); $script:wrongPassword.Dispose()
Write-Host "Security results: $($report.Passed) passed, $($report.Failed) failed"
if($failed.Count){exit 1}
