#Requires -Version 5.1
# Versioned, data-only deployment transactions. System adapters remain gated in development.
function Get-NfbDeploymentQualification { return $false }

function Assert-NfbDeploymentQualified {
    if (-not (Get-NfbDeploymentQualification)) { throw 'Protected deployment is blocked pending independent review and disposable Windows qualification.' }
}

function Get-NfbDeploymentPaths {
    $code=Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'ApexOptimizer'
    $data=Join-Path ([Environment]::GetFolderPath('CommonApplicationData')) 'ApexOptimizer'
    $deployment=Join-Path $data 'Deployment'
    return @{ Code=$code; Releases=(Join-Path $code 'Releases'); Data=$data; Deployment=$deployment; Auth=(Join-Path $data 'Auth'); Policies=(Join-Path $data 'Policies'); State=(Join-Path $data 'State'); Pointer=(Join-Path $code 'active.json'); RecoveryPointer=(Join-Path $code 'recovery.json'); Journal=(Join-Path $deployment 'transaction.json'); Bootstrap=(Join-Path $code 'Startup-Runner.ps1') }
}

function Get-NfbPayloadNames {
    return @('APEX-OPTIMIZER.ps1','Core.ps1','Theme.ps1','Widgets.ps1','TweakCatalog.ps1','Contracts.ps1','Recovery.ps1','Engine.ps1','Planning.ps1','Governor.ps1','Security.ps1','Ownership.ps1','Startup.ps1','Scheduler.ps1','Startup-Runner.ps1','Authentication.ps1','Deployment.ps1','PolicyProvenance.ps1','Broker-Console.ps1','DashboardPanel.ps1','Dialogs.ps1','GUI.ps1','Recovery-Console.ps1','Run-APEX-OPTIMIZER.bat')
}

function Get-NfbPackageId { param($Files)
    [string[]]$lines=@($Files | ForEach-Object { $_.Path+':'+$_.SHA256 })
    [Array]::Sort($lines,[StringComparer]::Ordinal)
    return Get-NfbTextDigest ($lines -join "`n")
}

function Assert-NfbDeploymentManifest { param($Manifest)
    if ($Manifest.Schema -cne 'nfb-deployment-manifest-v1' -or $Manifest.ReleaseId -notmatch '^[A-F0-9]{64}$') { throw 'Invalid deployment manifest.' }
    $allowed=@(Get-NfbPayloadNames); $files=@($Manifest.Files); $seen=@{}
    if ($files.Count -ne $allowed.Count -or $files.Count -gt 64) { throw 'Deployment payload must match the complete runtime allowlist.' }
    foreach ($file in $files) {
        if ($file.Path -notmatch '^[A-Za-z0-9_-]+\.(ps1|bat)$' -or $allowed -cnotcontains $file.Path -or $seen.ContainsKey($file.Path) -or $file.SHA256 -notmatch '^[A-F0-9]{64}$') { throw 'Disallowed, duplicate or malformed deployment file.' }
        $seen[$file.Path]=$true
    }
    if ((Get-NfbPackageId $files) -cne $Manifest.ReleaseId) { throw 'Deployment manifest digest mismatch.' }
}

function New-NfbDeploymentManifest { param([string]$Source)
    $files=@(foreach ($name in @(Get-NfbPayloadNames | Sort-Object)) {
        $path=Join-Path $Source $name; Assert-NfbRecoveryPath $path
        $item=Get-Item -LiteralPath $path -Force -ErrorAction Stop
        if ($item.PSIsContainer -or $item.Length -gt 4MB) { throw 'Invalid deployment source size or kind.' }
        @{ Path=$name; SHA256=(Get-FileHash $path -Algorithm SHA256).Hash }
    })
    $manifest=@{ Schema='nfb-deployment-manifest-v1'; ReleaseId=(Get-NfbPackageId $files); Files=$files }
    Assert-NfbDeploymentManifest $manifest
    return $manifest # Source hashes need independent approval; a self-created manifest is not a signature.
}

function New-NfbFilesystemAcl { param([ValidateSet('Code','MachineData','Approval','UserState')][string]$Role,[switch]$Directory,[string]$Sid)
    if ($Role -in @('Approval','UserState')) { Assert-NfbSid $Sid; if ($Sid -eq 'S-1-5-18') { throw 'A per-user ACL requires a real user SID.' } }
    $acl=New-Object Security.AccessControl.FileSecurity
    if ($Directory) { $acl=New-Object Security.AccessControl.DirectorySecurity }
    $acl.SetAccessRuleProtection($true,$false)
    $acl.SetOwner((New-Object Security.Principal.SecurityIdentifier('S-1-5-32-544')))
    $inherit=[Security.AccessControl.InheritanceFlags]::None
    if ($Directory) { $inherit=[Security.AccessControl.InheritanceFlags]::ContainerInherit -bor [Security.AccessControl.InheritanceFlags]::ObjectInherit }
    $grants=@{ 'S-1-5-18'='FullControl'; 'S-1-5-32-544'='FullControl' }
    if ($Role -eq 'Code') { $grants['S-1-5-11']='ReadAndExecute' }
    if ($Role -eq 'Approval') { $grants[$Sid]='Read'; if ($Directory) { $grants[$Sid]='ReadAndExecute' } }
    if ($Role -eq 'UserState') { $grants[$Sid]='Modify' }
    foreach ($principal in $grants.Keys) {
        $rule=New-Object Security.AccessControl.FileSystemAccessRule((New-Object Security.Principal.SecurityIdentifier($principal)),[Security.AccessControl.FileSystemRights]$grants[$principal],$inherit,[Security.AccessControl.PropagationFlags]::None,[Security.AccessControl.AccessControlType]::Allow)
        $acl.AddAccessRule($rule)
    }
    return $acl
}

function Assert-NfbExactAcl { param($Actual,$Expected)
    $sections=[Security.AccessControl.AccessControlSections]::Owner -bor [Security.AccessControl.AccessControlSections]::Access
    if (-not $Actual.AreAccessRulesProtected -or $Actual.GetSecurityDescriptorSddlForm($sections) -cne $Expected.GetSecurityDescriptorSddlForm($sections)) { throw 'Provisioned ownership or permissions do not match the required ACL.' }
}

function Set-NfbProvisionedAcl { param([string]$Path,[string]$Role,[string]$Sid)
    Assert-NfbDeploymentQualified
    $paths=Get-NfbDeploymentPaths; Assert-NfbDeploymentDestination $Path $paths
    Assert-NfbRecoveryPath $Path
    $item=Get-Item -LiteralPath $Path -Force -ErrorAction Stop
    $acl=New-NfbFilesystemAcl -Role $Role -Directory:$item.PSIsContainer -Sid $Sid
    Set-Acl -LiteralPath $Path -AclObject $acl -ErrorAction Stop
    Assert-NfbExactAcl (Get-Acl -LiteralPath $Path -ErrorAction Stop) $acl
}

function Assert-NfbDeploymentDestination { param([string]$Path,$Paths)
    if ($Path -notmatch '^[A-Za-z]:\\' -or $Path.StartsWith('\\') -or $Path.Substring(2).Contains(':')) { throw 'Deployment destination must be an absolute local path without alternate streams.' }
    $full=[IO.Path]::GetFullPath($Path)
    foreach ($root in @($Paths.Code,$Paths.Data)) {
        $base=[IO.Path]::GetFullPath($root).TrimEnd('\')
        if ($full.Equals($base,[StringComparison]::OrdinalIgnoreCase) -or $full.StartsWith($base+'\',[StringComparison]::OrdinalIgnoreCase)) { return }
    }
    throw 'Deployment destination escaped the fixed installed roots.'
}

function Initialize-NfbDeploymentRoots {
    Assert-NfbDeploymentQualified
    $actor=Get-NfbExecutionIdentity; if (-not $actor.Elevated -or $actor.System) { throw 'Initial deployment requires an interactive Windows administrator.' }
    $paths=Get-NfbDeploymentPaths
    # Initial trusted installer must provision these roots before importing this
    # module. Do not run an elevated script copied from a writable user checkout.
    foreach ($root in @($paths.Code,$paths.Data)) { Assert-NfbProtectedPath $root }
    foreach ($entry in @(@{ Path=$paths.Releases; Role='Code' },@{ Path=$paths.Deployment; Role='MachineData' },@{ Path=$paths.Auth; Role='MachineData' },@{ Path=$paths.Policies; Role='Code' },@{ Path=$paths.State; Role='MachineData' })) {
        $null=[IO.Directory]::CreateDirectory($entry.Path); Set-NfbProvisionedAcl $entry.Path $entry.Role
    }
    return $paths
}

function Initialize-NfbApprovalStorage { param([ValidateSet('Machine','CurrentUser')][string]$Scope,[string]$Sid)
    Assert-NfbDeploymentQualified
    $actor=Assert-NfbBrokerHost
    if ($Scope -eq 'CurrentUser' -and $actor.Sid -cne $Sid) { throw 'Cross-user approval provisioning requires a separately qualified mediation contract.' }
    if ($Scope -eq 'Machine' -and $Sid -cne 'S-1-5-18') { throw 'Invalid machine approval identity.' }
    $paths=Get-NfbDeploymentPaths; $installed=Get-NfbInstalledPaths $Scope $Sid
    $folder=[IO.Path]::GetDirectoryName($installed.Policy)
    Assert-NfbDeploymentDestination $folder $paths; Assert-NfbProtectedPath $paths.Policies
    $null=[IO.Directory]::CreateDirectory($folder)
    $role='MachineData'; if ($Scope -eq 'CurrentUser') { $role='Approval' }
    Set-NfbProvisionedAcl $folder $role $Sid
    Assert-NfbProtectedPath $folder
    return $folder
}

function Enter-NfbDeploymentLock { param($Paths)
    Assert-NfbProtectedPath $Paths.Deployment
    $path=Join-Path $Paths.Deployment 'deployment.lock'; Assert-NfbRecoveryPath $path
    if ([IO.File]::Exists($path)) { Assert-NfbProtectedPath $path }
    return New-Object IO.FileStream($path,[IO.FileMode]::OpenOrCreate,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
}

function Assert-NfbDeploymentPayload { param($Manifest,$Paths)
    Assert-NfbDeploymentManifest $Manifest
    $slot=Join-Path $Paths.Releases $Manifest.ReleaseId; Assert-NfbProtectedPath $slot
    $actual=@(Get-ChildItem -LiteralPath $slot -Force)
    if ($actual.Count -ne @($Manifest.Files).Count+1) { throw 'Unexpected payload files or directories.' }
    Assert-NfbProtectedPath (Join-Path $slot 'manifest.json')
    $stored=Read-NfbBoundedJson (Join-Path $slot 'manifest.json') 65536
    Assert-NfbDeploymentManifest $stored
    if ((Get-NfbDataDigest $stored) -cne (Get-NfbDataDigest $Manifest)) { throw 'Stored release manifest mismatch.' }
    foreach ($file in @($Manifest.Files)) {
        $path=Join-Path $slot $file.Path; Assert-NfbProtectedPath $path
        $item=Get-Item -LiteralPath $path -Force
        if ($item.PSIsContainer -or $item.Length -gt 4MB -or (Get-FileHash $path -Algorithm SHA256).Hash -cne $file.SHA256) { throw 'Installed payload integrity check failed.' }
    }
    return $slot
}

function Read-NfbDeploymentPointer { param($Paths)
    if (-not [IO.File]::Exists($Paths.Pointer)) { return $null }
    Assert-NfbProtectedPath $Paths.Pointer
    $pointer=Read-NfbBoundedJson $Paths.Pointer 2048
    if ($pointer.Schema -cne 'nfb-active-v1' -or $pointer.ReleaseId -notmatch '^[A-F0-9]{64}$' -or $pointer.Transaction -notmatch '^[a-f0-9]{32}$') { throw 'Invalid active deployment pointer.' }
    return $pointer
}

function Read-NfbReleaseManifest { param($Paths,[string]$ReleaseId)
    if ($ReleaseId -notmatch '^[A-F0-9]{64}$') { throw 'Invalid release identity.' }
    $path=Join-Path (Join-Path $Paths.Releases $ReleaseId) 'manifest.json'; Assert-NfbProtectedPath $path
    $manifest=Read-NfbBoundedJson $path 65536
    Assert-NfbDeploymentManifest $manifest
    if ($manifest.ReleaseId -cne $ReleaseId) { throw 'Release manifest was substituted for a different slot.' }
    return $manifest
}

function Read-NfbDeploymentJournal { param($Paths)
    if (-not [IO.File]::Exists($Paths.Journal)) { return $null }
    Assert-NfbProtectedPath $Paths.Journal
    $journal=Read-NfbBoundedJson $Paths.Journal 16384
    if ($journal.Schema -cne 'nfb-deployment-journal-v1' -or $journal.Transaction -notmatch '^[a-f0-9]{32}$' -or $journal.ReleaseId -notmatch '^[A-F0-9]{64}$' -or $journal.State -notin @('Prepared','Switching','Committed','RolledBack','RecoveryRequired')) { throw 'Invalid deployment recovery journal.' }
    if ($journal.Previous) {
        if ($journal.Previous.Schema -cne 'nfb-active-v1' -or $journal.Previous.ReleaseId -notmatch '^[A-F0-9]{64}$' -or $journal.Previous.Transaction -notmatch '^[a-f0-9]{32}$') { throw 'Invalid prior deployment pointer.' }
    }
    return $journal
}

function Get-NfbActiveDeployment {
    $paths=Get-NfbDeploymentPaths; $pointer=Read-NfbDeploymentPointer $paths; $journal=Read-NfbDeploymentJournal $paths
    if (-not $pointer -or -not $journal -or $journal.State -notin @('Committed','RolledBack')) { throw 'Deployment is missing or interrupted; no module may load.' }
    $expected=$journal.Transaction; $expectedRelease=$journal.ReleaseId
    if ($journal.State -eq 'RolledBack') { if (-not $journal.Previous) { throw 'Initial deployment was rolled back.' }; $expected=$journal.Previous.Transaction; $expectedRelease=$journal.Previous.ReleaseId }
    if ($pointer.Transaction -cne $expected -or $pointer.ReleaseId -cne $expectedRelease) { throw 'Pointer and deployment journal do not agree.' }
    $manifest=Read-NfbReleaseManifest $paths $pointer.ReleaseId
    $null=Assert-NfbDeploymentPayload $manifest $paths
    return $manifest
}

function Get-NfbRecoveryDeployment {
    $paths=Get-NfbDeploymentPaths; Assert-NfbProtectedPath $paths.RecoveryPointer
    $pointer=Read-NfbBoundedJson $paths.RecoveryPointer 2048
    if ($pointer.Schema -cne 'nfb-recovery-payload-v1' -or $pointer.ReleaseId -notmatch '^[A-F0-9]{64}$') { throw 'Independent recovery payload is missing or invalid.' }
    $manifest=Read-NfbReleaseManifest $paths $pointer.ReleaseId
    $null=Assert-NfbDeploymentPayload $manifest $paths
    return $manifest
}

function Save-NfbDeploymentJournal { param($Paths,$Journal)
    Assert-NfbProtectedPath $Paths.Deployment
    if (-not (Write-AtomicJson $Paths.Journal $Journal)) { throw 'Deployment intent persistence failed.' }
    $readBack=Read-NfbDeploymentJournal $Paths
    if ((Get-NfbDataDigest $readBack) -cne (Get-NfbDataDigest $Journal)) { throw 'Deployment journal read-back failed.' }
}

function Set-NfbDeploymentPointer { param($Paths,$Pointer)
    Assert-NfbDeploymentQualified; Assert-NfbProtectedPath $Paths.Code
    if ([IO.File]::Exists($Paths.Pointer)) { Assert-NfbProtectedPath $Paths.Pointer }
    if (-not $Pointer) {
        if ([IO.File]::Exists($Paths.Pointer)) { [IO.File]::Move($Paths.Pointer,$Paths.Pointer+'.disabled-'+[Guid]::NewGuid().ToString('N')) }
        return
    }
    if (-not (Write-AtomicJson $Paths.Pointer $Pointer)) { throw 'Active deployment pointer could not be saved.' }
    if ((Get-NfbDataDigest (Read-NfbDeploymentPointer $Paths)) -cne (Get-NfbDataDigest $Pointer)) { throw 'Active pointer read-back failed.' }
}

function Copy-NfbDeploymentSlot { param([string]$Source,$Manifest,$Paths)
    Assert-NfbDeploymentQualified; Assert-NfbDeploymentManifest $Manifest; Assert-NfbProtectedPath $Paths.Releases
    $slot=Join-Path $Paths.Releases $Manifest.ReleaseId
    if ([IO.Directory]::Exists($slot)) { $null=Assert-NfbDeploymentPayload $Manifest $Paths; return }
    $stage=Join-Path $Paths.Releases ('.stage-'+[Guid]::NewGuid().ToString('N'))
    $null=[IO.Directory]::CreateDirectory($stage); Set-NfbProvisionedAcl $stage 'Code'
    foreach ($file in @($Manifest.Files)) {
        $sourcePath=Join-Path $Source $file.Path; Assert-NfbRecoveryPath $sourcePath
        $destination=Join-Path $stage $file.Path
        # Copy bytes while the source handle excludes writes/deletion. Never execute
        # source scripts. Compare the protected copy to the broker-approved digest.
        $input=New-Object IO.FileStream($sourcePath,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
        try {
            if ($input.Length -gt 4MB) { throw 'Deployment source size exceeded.' }
            $output=New-Object IO.FileStream($destination,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
            try { $input.CopyTo($output); $output.Flush($true) } finally { $output.Dispose() }
        } finally { $input.Dispose() }
        Set-NfbProvisionedAcl $destination 'Code'
        if ((Get-FileHash $destination -Algorithm SHA256).Hash -cne $file.SHA256) { throw 'Deployment copy differs from approved source.' }
    }
    if (-not (Write-AtomicJson (Join-Path $stage 'manifest.json') $Manifest)) { throw 'Release manifest could not be saved.' }
    Set-NfbProvisionedAcl (Join-Path $stage 'manifest.json') 'Code'
    [IO.Directory]::Move($stage,$slot) # Content-addressed slots are never overwritten.
    $null=Assert-NfbDeploymentPayload $Manifest $Paths
}

function Invoke-NfbProtectedDeployment { param([string]$Source,$Manifest)
    Assert-NfbDeploymentQualified
    $actor=Assert-NfbBrokerHost; Assert-NfbDeploymentManifest $Manifest
    Assert-NfbSensitiveAuthorization 'Deploy' 'S-1-5-18' (Get-NfbDataDigest $Manifest)
    $paths=Get-NfbDeploymentPaths; $lock=Enter-NfbDeploymentLock $paths
    try {
        $previous=Read-NfbDeploymentPointer $paths; $old=Read-NfbDeploymentJournal $paths
        if ($old -and $old.State -notin @('Committed','RolledBack')) { throw 'An interrupted deployment needs administrator recovery first.' }
        if ($previous) { $null=Get-NfbActiveDeployment }
        Copy-NfbDeploymentSlot $Source $Manifest $paths
        if ($previous -and $previous.ReleaseId -ceq $Manifest.ReleaseId) { return @{ Status='Unchanged'; ReleaseId=$Manifest.ReleaseId } }
        if ($old -and -not (Write-AtomicJson (Join-Path $paths.Deployment ($old.Transaction+'.history.json')) $old)) { throw 'Deployment history could not be preserved.' }
        $journal=@{ Schema='nfb-deployment-journal-v1'; Transaction=[Guid]::NewGuid().ToString('N'); ReleaseId=$Manifest.ReleaseId; State='Prepared'; Previous=$previous; ActorSid=$actor.Sid }
        Save-NfbDeploymentJournal $paths $journal
        $journal.State='Switching'; Save-NfbDeploymentJournal $paths $journal
        try {
            Set-NfbDeploymentPointer $paths @{ Schema='nfb-active-v1'; ReleaseId=$Manifest.ReleaseId; Transaction=$journal.Transaction }
            $journal.State='Committed'; Save-NfbDeploymentJournal $paths $journal
        } catch {
            try {
                if ($previous) { $oldManifest=Read-NfbReleaseManifest $paths $previous.ReleaseId; $null=Assert-NfbDeploymentPayload $oldManifest $paths }
                Set-NfbDeploymentPointer $paths $previous; $journal.State='RolledBack'; Save-NfbDeploymentJournal $paths $journal
            }
            catch { $journal.State='RecoveryRequired'; try { Save-NfbDeploymentJournal $paths $journal } catch { }; throw 'Deployment rollback failed; privileged execution must remain disabled.' }
            throw 'Deployment failed; the previous verified pointer was restored.'
        }
        return @{ Status='Committed'; ReleaseId=$Manifest.ReleaseId }
    } finally { $lock.Dispose() }
}

function Repair-NfbInterruptedDeployment { param([switch]$Acknowledge)
    Assert-NfbDeploymentQualified; $actor=Assert-NfbBrokerHost
    if (-not $Acknowledge) { throw 'Explicit administrator recovery acknowledgement is required.' }
    $paths=Get-NfbDeploymentPaths; $lock=Enter-NfbDeploymentLock $paths
    try {
        $journal=Read-NfbDeploymentJournal $paths
        if (-not $journal -or $journal.State -in @('Committed','RolledBack')) { return @{ Status='NoRecoveryRequired' } }
        if ($journal.Previous) {
            $manifest=Read-NfbReleaseManifest $paths $journal.Previous.ReleaseId
            $null=Assert-NfbDeploymentPayload $manifest $paths
        }
        $audit=@{ ActorSid=$actor.Sid; Epoch=(Get-NfbEpoch); Transaction=$journal.Transaction; Action='RollbackInterruptedDeployment' }
        if (-not (Write-AtomicJson (Join-Path $paths.Deployment ($journal.Transaction+'.recovery.json')) $audit)) { throw 'Administrator recovery audit persistence failed.' }
        Set-NfbDeploymentPointer $paths $journal.Previous; $journal.State='RolledBack'; Save-NfbDeploymentJournal $paths $journal
        return @{ Status='RolledBack'; OptimizationRestorationPerformed=$false }
    } finally { $lock.Dispose() }
}

function Invoke-NfbDeploymentRollback {
    Assert-NfbDeploymentQualified; $actor=Assert-NfbBrokerHost
    $paths=Get-NfbDeploymentPaths; $lock=Enter-NfbDeploymentLock $paths
    try {
        $old=Read-NfbDeploymentJournal $paths; $previous=Read-NfbDeploymentPointer $paths
        if (-not $old -or $old.State -ne 'Committed' -or -not $old.Previous -or -not $previous) { throw 'There is no committed previous release to roll back to.' }
        $null=Get-NfbActiveDeployment
        $manifest=Read-NfbReleaseManifest $paths $old.Previous.ReleaseId; $null=Assert-NfbDeploymentPayload $manifest $paths
        $request=@{ Transaction=$old.Transaction; ReleaseId=$old.Previous.ReleaseId }
        Assert-NfbSensitiveAuthorization 'RollbackDeployment' 'S-1-5-18' (Get-NfbDataDigest $request)
        if (-not (Write-AtomicJson (Join-Path $paths.Deployment ($old.Transaction+'.history.json')) $old)) { throw 'Rollback history could not be saved.' }
        $journal=@{ Schema='nfb-deployment-journal-v1'; Transaction=[Guid]::NewGuid().ToString('N'); ReleaseId=$manifest.ReleaseId; State='Prepared'; Previous=$previous; ActorSid=$actor.Sid }
        Save-NfbDeploymentJournal $paths $journal; $journal.State='Switching'; Save-NfbDeploymentJournal $paths $journal
        try {
            Set-NfbDeploymentPointer $paths @{ Schema='nfb-active-v1'; ReleaseId=$manifest.ReleaseId; Transaction=$journal.Transaction }
            $journal.State='Committed'; Save-NfbDeploymentJournal $paths $journal
        } catch { $journal.State='RecoveryRequired'; try { Save-NfbDeploymentJournal $paths $journal } catch { }; throw 'Rollback was interrupted; independent administrator recovery is required.' }
        return @{ Status='Committed'; ReleaseId=$manifest.ReleaseId; OptimizationRestorationPerformed=$false }
    } finally { $lock.Dispose() }
}
