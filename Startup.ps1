#Requires -Version 5.1
# Bounded headless orchestration; no hardware scans, GUI or imported command text.
function Get-NfbUtcNow { return [DateTime]::UtcNow }

function Enter-NfbControllerLock { param([string]$Root)
    Assert-NfbRecoveryPath $Root
    if (-not [IO.Directory]::Exists($Root)) { throw 'The state directory must be provisioned before enabling startup.' }
    $path=Join-Path $Root 'controller.lock'; Assert-NfbRecoveryPath $path
    return New-Object IO.FileStream($path,[IO.FileMode]::OpenOrCreate,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
}

function New-NfbControllerState { param($Approval)
    $records=@{}
    foreach ($profile in @($Approval.Profiles)) { foreach ($entry in @($profile.Entries)) {
        $records[$entry.Id]=@{ Status='Ready'; Attempts=0; Failures=0; PreviouslyApplied=$false; NextAttemptUtc=''; LastError=''; AttemptId='' }
    } }
    return @{ Schema='nfb-controller-v1'; ApprovalId=$Approval.ApprovalId; Revision=$Approval.Revision; Identity=$Approval.Identity; Scope=$Approval.Scope; Disabled=$false; Records=$records }
}

function Assert-NfbControllerState { param($State,$Approval)
    if ($State.Schema -cne 'nfb-controller-v1' -or $State.ApprovalId -cne $Approval.ApprovalId -or $State.Revision -ne $Approval.Revision -or $State.Identity -cne $Approval.Identity -or $State.Scope -cne $Approval.Scope -or $State.Disabled -isnot [bool]) { throw 'Controller state is invalid or belongs to a different approval. Explicit migration is required.' }
    $ids=@($Approval.Profiles | ForEach-Object { $_.Entries } | ForEach-Object { $_.Id })
    if ($State.Records.Count -ne $ids.Count) { throw 'Controller state has missing or extra records.' }
    foreach ($id in $ids) {
        if (-not $State.Records.Contains($id)) { throw 'Missing controller record.' }
        $r=$State.Records[$id]
        if ($r.Status -notin @('Ready','Attempting','Applied','Correct','Retry','Suspended','RecoveryRequired','Quarantined')) { throw 'Invalid controller status.' }
        foreach ($number in @($r.Attempts,$r.Failures)) { if (($number -isnot [int] -and $number -isnot [long]) -or $number -lt 0 -or $number -gt 3) { throw 'Invalid bounded failure counter.' } }
        if ($r.Failures -gt $r.Attempts -or $r.PreviouslyApplied -isnot [bool] -or $r.LastError -isnot [string] -or $r.LastError.Length -gt 512 -or $r.AttemptId -notmatch '^([a-f0-9]{32})?$') { throw 'Invalid failure record.' }
        if ($r.NextAttemptUtc) { $null=[DateTime]::ParseExact($r.NextAttemptUtc,'o',[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::RoundtripKind) }
    }
}

function Read-NfbControllerState { param([string]$Path,$Approval)
    if (-not [IO.File]::Exists($Path)) { return New-NfbControllerState $Approval }
    Assert-NfbRecoveryPath $Path
    $data=Read-NfbBoundedJson $Path
    # Convert only the known data container for PowerShell 5.1 dictionary parity.
    $records=@{}
    foreach ($property in $data.Records.PSObject.Properties) { $records[$property.Name]=$property.Value }
    $state=@{ Schema=$data.Schema; ApprovalId=$data.ApprovalId; Revision=$data.Revision; Identity=$data.Identity; Scope=$data.Scope; Disabled=$data.Disabled; Records=$records }
    Assert-NfbControllerState $state $Approval
    return $state
}

function Save-NfbControllerState { param([string]$Path,$State,$Approval)
    Assert-NfbControllerState $State $Approval; Assert-NfbRecoveryPath $Path
    if (-not (Write-AtomicJson $Path $State)) { throw 'Failure ledger could not be persisted; no further operations are allowed.' }
    $actual=Read-NfbControllerState $Path $Approval
    # Compare fields, not dictionary serialization order across PowerShell versions.
    if ($actual.Disabled -ne $State.Disabled) { throw 'Controller read-back failed.' }
    foreach ($id in $State.Records.Keys) {
        foreach ($field in @('Status','Attempts','Failures','PreviouslyApplied','NextAttemptUtc','LastError','AttemptId')) {
            if ([string]$actual.Records[$id].$field -cne [string]$State.Records[$id].$field) { throw 'Controller record read-back failed.' }
        }
    }
}

function Invoke-NfbReconciliation { param($Approval,[string]$StateRoot,[ValidateRange(1,64)][int]$MaximumOperations=16,[ValidateRange(1,30)][int]$MaximumSeconds=10)
    Assert-NfbStartupQualified
    Assert-NfbExecutionIdentity $Approval.Scope $Approval.Identity
    Assert-NfbApproval $Approval $Approval.Scope $Approval.Identity
    $extra=@(); if ($Approval.Scope -eq 'CurrentUser') { $extra=@($Approval.Identity) }
    Assert-NfbProtectedPath $StateRoot $extra
    if ([IO.Path]::GetFullPath($StateRoot) -cne [IO.Path]::GetFullPath((Get-NfbInstalledPaths $Approval.Scope $Approval.Identity).State)) { throw 'Unexpected controller state root.' }
    $lock=$null; $results=@{}; $clock=[Diagnostics.Stopwatch]::StartNew(); $operations=0
    try {
        try { $lock=Enter-NfbControllerLock $StateRoot } catch [IO.IOException] { return @{ Status='Busy'; Results=$results; Operations=0 } }
        $path=Join-Path $StateRoot 'controller-state.json'
        if ([IO.File]::Exists($path)) { Assert-NfbProtectedPath $path $extra }
        $state=Read-NfbControllerState $path $Approval
        if ($state.Disabled) { return @{ Status='Disabled'; Results=$results; Operations=0 } }
        $resolved=Resolve-NfbApprovedPlan $Approval; $plan=$resolved.Plan
        foreach ($id in $plan.Rejected.Keys) { $results[$id]=@{ Status='Suspended'; Message=$plan.Rejected[$id] } }
        foreach ($id in @($plan.Requested)) {
            $record=$state.Records[$id]
            if ($record.Status -eq 'Attempting') { $record.Status='RecoveryRequired'; $record.LastError='A previous attempt was interrupted; inspect recovery before any retry.' }
            if ($plan.Rejected.Contains($id) -and $record.Status -notin @('RecoveryRequired','Quarantined')) { $record.Status='Suspended'; $record.LastError=$plan.Rejected[$id] }
        }
        Save-NfbControllerState $path $state $Approval
        foreach ($id in @($plan.OrderedIds)) {
            $record=$state.Records[$id]
            if ($record.Status -in @('Suspended','RecoveryRequired','Quarantined')) { $results[$id]=@{ Status=$record.Status; Message=$record.LastError }; continue }
            if ($clock.Elapsed.TotalSeconds -ge $MaximumSeconds -or $operations -ge $MaximumOperations) { $results[$id]=@{ Status='Deferred'; Message='This run reached its bounded budget.' }; continue }
            if (-not (Test-NfbDependenciesSucceeded $id $plan $results)) { $results[$id]=@{ Status='Deferred'; Message='Approved prerequisite did not verify.' }; continue }
            if ($record.NextAttemptUtc -and (Get-NfbUtcNow) -lt [DateTime]::Parse($record.NextAttemptUtc).ToUniversalTime()) { $results[$id]=@{ Status='Backoff'; Message='Retry is not due.' }; continue }
            if ($record.Attempts -ge 3) { $record.Status='Quarantined'; $record.LastError='Maximum lifetime attempts for this approval reached.'; Save-NfbControllerState $path $state $Approval; $results[$id]=@{ Status='Quarantined'; Message=$record.LastError }; continue }
            try {
                $operations++
                $journal=Read-NfbJournal $id
                $decision=Get-NfbOwnershipDecision $resolved.Entries[$id] $journal $record.PreviouslyApplied
                if ($decision -eq 'Correct') {
                    $record.Status='Correct'; $record.PreviouslyApplied=$true
                    $results[$id]=@{ Status='Skipped'; VerifiedDesiredState=$true; Message='Approved resources already match.' }
                } elseif ($decision -ne 'ApplyApprovedBaseline') {
                    $record.Status=$decision; $record.LastError='Ownership changed or recovery is pending. Explicit review is required.'
                    $results[$id]=@{ Status=$decision; Message=$record.LastError }
                } else {
                    # Write intent before entering the governor. A killed process leaves
                    # Attempting behind, which never authorizes unattended recovery.
                    $record.Attempts++; $record.Status='Attempting'; $record.AttemptId=[Guid]::NewGuid().ToString('N')
                    Save-NfbControllerState $path $state $Approval
                    $result=Invoke-TweakOperation -Id $id -ApprovedBaseline @($resolved.Entries[$id].Baseline) -RequireUnmanagedPolicy
                    if ($result.Status -eq 'Applied' -or ($result.Contains('VerifiedDesiredState') -and $result.VerifiedDesiredState)) {
                        $record.Status='Applied'; $record.PreviouslyApplied=$true; $record.LastError=''; $record.NextAttemptUtc=''; $results[$id]=$result
                    } else { throw $result.Message }
                }
            } catch {
                # Read/eligibility failures also consume the bounded failure budget.
                if ($record.Status -ne 'Attempting') { $record.Attempts++ }
                $record.Failures++; $record.Status='Retry'
                $record.LastError=$_.Exception.Message.Substring(0,[Math]::Min(512,$_.Exception.Message.Length))
                if ($record.Attempts -ge 3) { $record.Status='Quarantined' }
                $record.NextAttemptUtc=(Get-NfbUtcNow).AddMinutes([Math]::Pow(2,$record.Failures)).ToString('o')
                $results[$id]=@{ Status=$record.Status; Message=$record.LastError }
            }
            Save-NfbControllerState $path $state $Approval
        }
        return @{ Status='Completed'; Results=$results; Operations=$operations }
    } finally { $clock.Stop(); if ($lock) { $lock.Dispose() } }
}

function Disable-NfbAutonomy { param($Approval,[string]$StateRoot)
    # Emergency stop does not restore anything and needs no application password.
    Assert-NfbExecutionIdentity $Approval.Scope $Approval.Identity
    Assert-NfbApproval $Approval $Approval.Scope $Approval.Identity
    $extra=@(); if ($Approval.Scope -eq 'CurrentUser') { $extra=@($Approval.Identity) }
    Assert-NfbProtectedPath $StateRoot $extra
    if ([IO.Path]::GetFullPath($StateRoot) -cne [IO.Path]::GetFullPath((Get-NfbInstalledPaths $Approval.Scope $Approval.Identity).State)) { throw 'Unexpected recovery scope.' }
    $lock=Enter-NfbControllerLock $StateRoot
    try {
        $path=Join-Path $StateRoot 'controller-state.json'
        $state=Read-NfbControllerState $path $Approval; $state.Disabled=$true
        Save-NfbControllerState $path $state $Approval
        return @{ Status='Disabled'; Restored=$false }
    } finally { $lock.Dispose() }
}
