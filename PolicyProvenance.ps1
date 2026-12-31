#Requires -Version 5.1
# Positive, complete provenance is required. Missing markers never prove unmanaged state.
function Get-NfbPolicyProvenanceQualification { return $false }

function Get-NfbMachineDigest {
    $key=[Microsoft.Win32.Registry]::LocalMachine.OpenSubKey('SOFTWARE\Microsoft\Cryptography',$false)
    try {
        if (-not $key) { throw 'Machine identity is unavailable.' }
        $guid=$key.GetValue('MachineGuid',$null,[Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
        if ($guid -isnot [string] -or -not $guid) { throw 'Machine identity is unavailable.' }
        return Get-NfbTextDigest $guid
    } finally { if ($key) { $key.Dispose() } }
}

function Get-NfbPolicyProofPath { param($Contract,[string]$Sid)
    Assert-NfbSid $Sid
    if (-not (Get-NfbContract $Contract.Id)) { throw 'Unknown policy contract.' }
    $folder=[IO.Path]::GetDirectoryName((Get-NfbInstalledPaths $Contract.Scope $Sid).Policy)
    return Join-Path $folder ('Provenance-'+$Contract.Id+'.json')
}

function Assert-NfbPolicyProof { param($Proof,$Contract,[string]$Sid)
    if ($Proof.Schema -cne 'nfb-policy-proof-v1' -or $Proof.ContractId -cne $Contract.Id -or $Proof.Identity -cne $Sid -or $Proof.ContractDigest -cne (Get-NfbContractDigest $Contract) -or $Proof.MachineDigest -cne (Get-NfbMachineDigest) -or $Proof.Authority -cne 'WindowsAdministratorInventory' -or $Proof.SurveyId -notmatch '^[a-f0-9]{32}$') { throw 'Policy provenance identity, contract or machine mismatch.' }
    foreach ($field in @('IssuedEpoch','ExpiresEpoch')) {
        if (($Proof.$field -isnot [int] -and $Proof.$field -isnot [long]) -or $Proof.$field -lt 0) { throw 'Invalid policy provenance timestamp.' }
    }
    $now=Get-NfbEpoch
    if ($now -lt $Proof.IssuedEpoch -or $now -ge $Proof.ExpiresEpoch -or $Proof.ExpiresEpoch-$Proof.IssuedEpoch -gt 900 -or $Proof.ExpiresEpoch -le $Proof.IssuedEpoch) { throw 'Policy provenance is expired, future-dated or outside its freshness bound.' }
    $resources=@($Contract.Resources | ForEach-Object { Get-NfbResourceKey $_ })
    if (@($Proof.ResourceKeys).Count -ne $resources.Count -or (@($Proof.ResourceKeys) -join "`n") -cne ($resources -join "`n")) { throw 'Policy evidence does not cover the exact approved resources.' }
    $required=@('GPO','MDM','LocalPolicy','ManagementAgents','UserOverride'); $seen=@{}
    if (@($Proof.Observations).Count -ne $required.Count) { throw 'Policy evidence coverage is incomplete.' }
    foreach ($observation in @($Proof.Observations)) {
        if ($required -cnotcontains $observation.Source -or $seen.ContainsKey($observation.Source) -or $observation.Complete -isnot [bool] -or $observation.Status -notin @('Managed','Unmanaged','Unavailable') -or $observation.EvidenceDigest -notmatch '^[A-F0-9]{64}$' -or $observation.EvidenceKind -cne 'AuthoritativeInventory') { throw 'Invalid policy observation or absence-only evidence.' }
        $seen[$observation.Source]=$true
    }
}

function Resolve-NfbPolicyProof { param($Proof,[bool]$LiveManaged)
    $managed=@($Proof.Observations | Where-Object Status -eq Managed).Count -gt 0
    $unmanaged=@($Proof.Observations | Where-Object Status -eq Unmanaged).Count -gt 0
    if (($managed -or $LiveManaged) -and $unmanaged) { return @{ Status='Contradictory'; Reason='Authoritative unmanaged claims conflict with managed observations.' } }
    if ($managed -or $LiveManaged) { return @{ Status='Managed'; Reason='Applicable management authority owns this configuration.' } }
    if (@($Proof.Observations | Where-Object { -not $_.Complete -or $_.Status -eq 'Unavailable' }).Count) { return @{ Status='Unavailable'; Reason='At least one policy authority is unavailable or incomplete.' } }
    return @{ Status='Unmanaged'; Reason='Fresh protected authoritative inventory positively covers all required authorities and resources.' }
}

function Get-NfbVerifiedPolicyObservation { param($Contract)
    $markers=Get-NfbPolicyMarkerObservation $Contract
    if (-not (Get-NfbPolicyProvenanceQualification)) {
        if ($markers.Status -eq 'Managed') { return $markers }
        return @{ Status='Unavailable'; Reason='Complete policy-provenance providers have not passed qualification.' }
    }
    try {
        $sid=Get-NfbIdentity; $path=Get-NfbPolicyProofPath $Contract $sid
        Assert-NfbProtectedPath $path
        $proof=Read-NfbBoundedJson $path 32768
        Assert-NfbPolicyProof $proof $Contract $sid
        if ($markers.Status -eq 'Unknown') { return @{ Status='Unavailable'; Reason='Live policy observation could not be verified.' } }
        return Resolve-NfbPolicyProof $proof ($markers.Status -eq 'Managed')
    } catch { return @{ Status='Unavailable'; Reason='Protected policy provenance is unavailable, corrupt or expired.' } }
}

function Save-NfbPolicyProof { param($Proof,$Contract)
    $actor=Assert-NfbBrokerHost
    Assert-NfbPolicyProof $Proof $Contract $actor.Sid
    Assert-NfbSensitiveAuthorization 'AttestPolicy' $actor.Sid (Get-NfbDataDigest $Proof)
    $null=Initialize-NfbApprovalStorage $Contract.Scope $actor.Sid
    $path=Get-NfbPolicyProofPath $Contract $actor.Sid
    Assert-NfbProtectedPath ([IO.Path]::GetDirectoryName($path))
    if ([IO.File]::Exists($path)) { Assert-NfbProtectedPath $path }
    if (-not (Write-AtomicJson $path $Proof)) { throw 'Policy provenance persistence failed.' }
    Set-NfbProvisionedAcl $path 'Approval' $actor.Sid
    $actual=Read-NfbBoundedJson $path 32768
    Assert-NfbPolicyProof $actual $Contract $actor.Sid
    if ((Get-NfbDataDigest $actual) -cne (Get-NfbDataDigest $Proof)) { throw 'Policy provenance read-back failed.' }
}
