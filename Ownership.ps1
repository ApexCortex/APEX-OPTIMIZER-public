#Requires -Version 5.1
# Policy observations may veto approval; absence of a known policy is never proof of ownership.
function Get-NfbPolicyMarkerObservation { param($Contract)
    try {
        foreach ($hive in @([Microsoft.Win32.Registry]::LocalMachine,[Microsoft.Win32.Registry]::CurrentUser)) {
            foreach ($path in @('Software\Microsoft\Windows\CurrentVersion\Policies\Explorer','Software\Policies\Microsoft\Windows\System','Software\Policies\Microsoft\OneDrive')) {
                $key=$hive.OpenSubKey($path,$false)
                try {
                    # Conservatively suspend even for a disabled or unrecognized policy
                    # value. No absence-based claim about MDM/GPO ownership is made.
                    if ($key -and $key.ValueCount -gt 0) { return @{ Status='Managed'; Reason='Potentially applicable organization policy exists; administrator review is required.' } }
                } finally { if ($key) { $key.Dispose() } }
            }
        }
        return @{ Status='NoKnownMarkers'; Reason='No known marker; this does not prove unmanaged state.' }
    } catch { return @{ Status='Unknown'; Reason='Policy observation failed.' } }
}

function Get-NfbPolicyObservation { param($Contract)
    if (Get-Command Get-NfbVerifiedPolicyObservation -ErrorAction SilentlyContinue) { return Get-NfbVerifiedPolicyObservation $Contract }
    $markers=Get-NfbPolicyMarkerObservation $Contract
    if ($markers.Status -eq 'Managed') { return $markers }
    return @{ Status='Unknown'; Reason='Complete policy provenance is unavailable.' }
}

function Get-NfbContractDigest { param($Contract)
    return Get-NfbTextDigest (ConvertTo-Json -InputObject $Contract -Depth 20 -Compress)
}

function Assert-NfbApproval { param($Approval,[string]$Scope,[string]$Sid)
    if ($Approval.Schema -cne 'nfb-approval-v1' -or $Approval.Scope -cne $Scope -or $Approval.Identity -cne $Sid) { throw 'Approval scope or identity mismatch.' }
    Assert-NfbSid $Sid
    if (($Scope -eq 'Machine') -ne ($Sid -ceq 'S-1-5-18')) { throw 'Approval principal does not match its execution scope.' }
    if ($Approval.Enabled -isnot [bool] -or -not $Approval.Enabled) { throw 'Autonomous reconciliation is not explicitly enabled.' }
    if (($Approval.Revision -isnot [int] -and $Approval.Revision -isnot [long]) -or $Approval.Revision -lt 1 -or $Approval.Revision -gt [int]::MaxValue -or $Approval.ApprovalId -notmatch '^[a-f0-9]{32}$') { throw 'Invalid approval revision or identifier.' }
    if (@($Approval.Profiles).Count -gt 16 -or @($Approval.Profiles).Count -eq 0) { throw 'Approval must contain between one and sixteen active profiles.' }
    $ids=@{}; $profiles=@{}; $count=0
    foreach ($profile in @($Approval.Profiles)) {
        if ($profile.Id -notmatch '^[A-Za-z0-9_-]{1,64}$' -or $profiles.ContainsKey($profile.Id)) { throw 'Invalid or duplicate profile.' }
        $profiles[$profile.Id]=$true
        foreach ($entry in @($profile.Entries)) {
            $count++
            if ($count -gt 64 -or $entry.Id -notmatch '^[A-Za-z0-9_]{1,64}$' -or $ids.ContainsKey($entry.Id)) { throw 'Duplicate optimization approval or approval bound exceeded.' }
            $ids[$entry.Id]=$true
            $contract=Get-NfbContract $entry.Id
            if (-not $contract -or $contract.Scope -cne $Scope -or ($entry.Version -isnot [int] -and $entry.Version -isnot [long]) -or $entry.Version -ne $contract.Version -or $entry.ContractDigest -cne (Get-NfbContractDigest $contract)) { throw 'Stale, unknown or wrong-scope approved contract.' }
            if ($entry.Ownership -cne 'ApplicationManaged' -or $entry.Intent -cne 'MaintainAbsent') { throw 'Approval does not explicitly delegate ownership of this supported operation.' }
            # Capture the exact approved baseline. It is only valid before the first
            # successful application; later drift is never inferred to be an updater.
            Assert-NfbJournal ([pscustomobject]@{ Schema='nfb-journal-v2'; Id=$entry.Id; Version=$entry.Version; Identity=$Sid; State='Prepared'; Entries=@($entry.Baseline) }) $contract
        }
    }
    if (-not $count) { throw 'An empty approval cannot activate startup.' }
}

function Read-NfbApproval { param([string]$Path,[string]$Scope,[string]$Sid)
    Assert-NfbProtectedPath $Path
    $record=Read-NfbBoundedJson $Path
    Assert-NfbApproval $record $Scope $Sid
    return $record
}

function Save-NfbApproval { param($Approval,[string]$Path)
    Assert-NfbApproval $Approval $Approval.Scope $Approval.Identity
    $expected=(Get-NfbInstalledPaths $Approval.Scope $Approval.Identity).Policy
    if ([IO.Path]::GetFullPath($Path) -cne $expected) { throw 'Approval destination is not the installed policy location.' }
    if (-not (Get-Command Initialize-NfbApprovalStorage -ErrorAction SilentlyContinue)) { Assert-NfbProtectedPath ([IO.Path]::GetDirectoryName($Path)) }
    if (Test-Path -LiteralPath $Path) { Assert-NfbProtectedPath $Path }
    $digest=Get-NfbTextDigest (ConvertTo-Json $Approval -Depth 24 -Compress)
    if (Get-Command Get-NfbDataDigest -ErrorAction SilentlyContinue) { $digest=Get-NfbDataDigest $Approval }
    Assert-NfbSensitiveAuthorization 'ApproveStartup' $Approval.Identity $digest
    if (Get-Command Initialize-NfbApprovalStorage -ErrorAction SilentlyContinue) { $null=Initialize-NfbApprovalStorage $Approval.Scope $Approval.Identity }
    Assert-NfbProtectedPath ([IO.Path]::GetDirectoryName($Path))
    if (-not (Write-AtomicJson $Path $Approval)) { throw 'Approval persistence failed.' }
    if (Get-Command Set-NfbProvisionedAcl -ErrorAction SilentlyContinue) {
        $role='MachineData'; if ($Approval.Scope -eq 'CurrentUser') { $role='Approval' }
        Set-NfbProvisionedAcl $Path $role $Approval.Identity
    }
    $roundTrip=Read-NfbApproval $Path $Approval.Scope $Approval.Identity
    $actualDigest=Get-NfbTextDigest (ConvertTo-Json $roundTrip -Depth 24 -Compress)
    if (Get-Command Get-NfbDataDigest -ErrorAction SilentlyContinue) { $actualDigest=Get-NfbDataDigest $roundTrip }
    if ($actualDigest -cne $digest) { throw 'Approval read-back mismatch.' }
}

function Resolve-NfbApprovedPlan { param($Approval)
    Assert-NfbApproval $Approval $Approval.Scope $Approval.Identity
    $definitions=@{}; $versions=@{}; $owners=@{}; $entries=@{}; $observations=@{}
    foreach ($profile in @($Approval.Profiles)) {
        foreach ($entry in @($profile.Entries)) {
            $contract=Get-NfbContract $entry.Id
            $definitions[$entry.Id]=$contract; $versions[$entry.Id]=$entry.Version; $entries[$entry.Id]=$entry
            $observation=Get-NfbPolicyObservation $contract
            $observations[$entry.Id]=$observation
            foreach ($resource in @($contract.Resources)) {
                $owner='Unknown'
                if ($observation.Status -ceq 'Unmanaged') { $owner='ApplicationManaged' }
                elseif ($observation.Status -ceq 'Managed') { $owner='OrganizationManaged' }
                $owners[(Get-NfbResourceKey $resource)]=$owner
            }
        }
    }
    # The union of ALL active profiles participates in conflict and dependency checks.
    $plan=Resolve-NfbExecutionPlan -Ids @($entries.Keys | Sort-Object) -Definitions $definitions -Mode Startup -ApprovedVersions $versions -ResourceOwners $owners
    return @{ Plan=$plan; Entries=$entries; Observations=$observations }
}

function Get-NfbOwnershipDecision { param($Entry,$Journal,[bool]$PreviouslyApplied)
    $absent=@{ Exists=$false; Kind=$null; Value=$null }; $correct=$true; $baseline=$true
    foreach ($item in @($Entry.Baseline)) {
        $current=Read-NfbRegistryState $item.Resource
        if (-not (Test-NfbStateEqual $current $absent)) { $correct=$false }
        if (-not (Test-NfbStateEqual $current $item.Original)) { $baseline=$false }
    }
    if ($Journal -and $Journal.State -notin @('Applied','Restored')) { return 'RecoveryRequired' }
    if ($Journal -and $Journal.State -eq 'Restored') { return 'Suspended' } # Explicit restore overrides automation.
    if ($correct) { return 'Correct' }
    if ($PreviouslyApplied -or ($Journal -and $Journal.State -eq 'Applied')) { return 'Suspended' }
    if ($baseline) { return 'ApplyApprovedBaseline' }
    return 'Suspended'
}
