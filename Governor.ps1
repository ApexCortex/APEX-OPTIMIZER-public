#Requires -Version 5.1
# The single supported mutation entry point; legacy handlers never execute here.
function Invoke-TweakOperation { param([string]$Id,[object[]]$ApprovedBaseline,[switch]$RequireUnmanagedPolicy,$ReviewedRequest)
    $tweak = Find-TweakById $Id
    if (-not $tweak) { return @{ Status='Skipped'; Message='Unknown catalog ID.' } }
    $eligible = Get-NfbEligibility $Id
    if (-not $eligible.Eligible) { return @{ Status='Skipped'; Message=$eligible.Reason } }
    $native=Get-NfbContract $Id
    if($native -and $native.Contains('Kind')){return Invoke-NfbCandidateOperation $native $ReviewedRequest}
    $lock = $null; $journal = $null; $started = $false
    try {
        $lock = Enter-NfbMutationLock
        $contract = Get-NfbContract $Id
        if(-not (Get-NfbEligibility $Id).Eligible){throw 'Compatibility changed before serialized execution.'}
        if (Get-Command Get-NfbPolicyObservation -ErrorAction SilentlyContinue) {
            $policy=Get-NfbPolicyObservation $contract
            if ($policy.Status -in @('Managed','Contradictory') -or (($RequireUnmanagedPolicy -or ($contract.Contains('RequiresUnmanagedPolicy') -and $contract.RequiresUnmanagedPolicy)) -and $policy.Status -cne 'Unmanaged')) { throw 'Policy ownership does not authorize this operation.' }
        } elseif ($RequireUnmanagedPolicy -or ($contract.Contains('RequiresUnmanagedPolicy') -and $contract.RequiresUnmanagedPolicy)) { throw 'Policy observation adapter is missing.' }
        $journal = Read-NfbJournal $Id
        $absent = Get-NfbDesiredState $contract
        if ($journal -and $journal.State -ne 'Restored') {
            if ($journal.State -ne 'Applied') { throw 'Incomplete operation requires recovery before another apply.' }
            foreach ($entry in @($journal.Entries)) {
                if (-not (Test-NfbStateEqual (Read-NfbRegistryState $entry.Resource) $absent)) { throw 'User or application override detected; no automatic reapplication.' }
            }
            $tweak.Status='Applied'; $tweak.Selected=$false
            return @{ Status='Skipped'; VerifiedDesiredState=$true; Message='Already in the approved state; original backup preserved.' }
        }
        # Keep completed history before a new transaction replaces the active slot.
        if ($journal) {
            $archive = Join-Path (Get-NfbRecoveryRoot) ($Id + '.' + [Guid]::NewGuid().ToString('N') + '.history.json')
            if (-not (Write-AtomicJson $archive $journal)) { throw 'Cannot preserve recovery history.' }
        }
        $entries = @($contract.Resources | ForEach-Object { [ordered]@{ Resource=$_; Original=(Read-NfbRegistryState $_) } })
        if ($RequireUnmanagedPolicy -or $PSBoundParameters.ContainsKey('ApprovedBaseline')) {
            if (@($ApprovedBaseline).Count -ne $entries.Count) { throw 'Approved baseline is incomplete.' }
            for ($i=0; $i -lt $entries.Count; $i++) {
                foreach ($field in @('Root','Sub','Name')) { if ($entries[$i].Resource.$field -cne $ApprovedBaseline[$i].Resource.$field) { throw 'Approved baseline resource mismatch.' } }
                if (-not (Test-NfbStateEqual $entries[$i].Original $ApprovedBaseline[$i].Original)) { throw 'External modification since approval; ownership is ambiguous.' }
            }
        }
        $journal = [ordered]@{
            Schema='nfb-journal-v2'; Id=$Id; Version=$contract.Version; Identity=(Get-NfbIdentity)
            Transaction=[Guid]::NewGuid().ToString('N'); State='Prepared'; UpdatedUtc=''; Entries=$entries
        }
        $started = $true
        Save-NfbJournal $journal
        $journal.State='Applying'; Save-NfbJournal $journal
        foreach ($entry in $entries) {
            if (($RequireUnmanagedPolicy -or ($contract.Contains('RequiresUnmanagedPolicy') -and $contract.RequiresUnmanagedPolicy)) -and (Get-NfbPolicyObservation $contract).Status -cne 'Unmanaged') { throw 'Policy changed during execution.' }
            # Detect a change between capture and execution rather than overwriting it.
            if (-not (Test-NfbStateEqual (Read-NfbRegistryState $entry.Resource) $entry.Original)) { throw 'Resource changed after original-state capture.' }
            if (-not (Test-NfbStateEqual $entry.Original $absent)) { Write-NfbRegistryState $entry.Resource $absent }
        }
        foreach ($entry in $entries) {
            if (-not (Test-NfbStateEqual (Read-NfbRegistryState $entry.Resource) $absent)) { throw 'Apply read-back failed.' }
        }
        $journal.State='Applied'; Save-NfbJournal $journal
        $tweak.Status='Applied'; $tweak.Selected=$false
        return @{ Status='Applied'; Message='Registry configuration verified. Performance benefit has not been measured.' }
    } catch {
        $message = $_.Exception.Message
        # Only transactions started here may be rolled back here. Never undo a previous approval on drift.
        if ($started -and $journal -and $journal.State -eq 'Applying') {
            try { Restore-NfbJournal $journal; $message += ' Original state restored and verified.' }
            catch {
                $message += ' Recovery required: ' + $_.Exception.Message
                $journal.State='RecoveryRequired'
                try { Save-NfbJournal $journal } catch { $message += ' Journal update also failed; retain the existing record.' }
            }
        }
        $tweak.Status='Failed'; $tweak.Selected=$false
        Write-Log $message 'ERROR' 'Governor'
        return @{ Status='Failed'; Message=$message }
    } finally { if ($lock) { $lock.Dispose() } }
}

function Invoke-ApplyCore { param([string[]]$Ids, $OnProgress=$null,[Collections.IDictionary]$ReviewedBaselines)
    $results=@{}; $applied=0; $failed=0; $skipped=0; $definitions=@{}
    $list=@($Ids | Select-Object -Unique)
    foreach ($id in $list) {
        $contract=Get-NfbContract $id
        if ($contract) { $definitions[$id]=$contract; continue }
        $item=Find-TweakById $id
        if ($item) {
            $conflicts=@(); if ($item.ContainsKey('Conflicts')) { $conflicts=@($item.Conflicts) }
            $definitions[$id]=@{ Id=$id; Version=1; Classification='UNSUPPORTED'; Dependencies=@($item.Dependencies); Conflicts=$conflicts; Resources=@(); AutomaticEligible=$false }
        }
    }
    $plan=Resolve-NfbExecutionPlan -Ids $list -Definitions $definitions
    $completed=0
    foreach ($id in $list) {
        if (-not $plan.Rejected.Contains($id)) { continue }
        $result=@{ Status='Skipped'; Message=$plan.Rejected[$id] }
        $results[$id]=$result; $skipped++
        if ($OnProgress) { & $OnProgress $completed $list.Count $id $result }
        $completed++
    }
    foreach ($id in @($plan.OrderedIds)) {
        if (-not (Test-NfbDependenciesSucceeded -Id $id -Plan $plan -Results $results)) {
            $result=@{ Status='Skipped'; Message='A dependency failed or did not verify its desired state.' }
        } elseif ($null -ne $ReviewedBaselines) {
            if (-not $ReviewedBaselines.Contains($id)) { $result=@{Status='Skipped';Message='This operation was not included in the reviewed preview.'} }
            else { $result=Invoke-TweakOperation $id -ApprovedBaseline $ReviewedBaselines[$id] }
        } else { $result=Invoke-TweakOperation $id }
        $results[$id]=$result
        switch ($result.Status) { 'Applied' { $applied++ } 'Failed' { $failed++ } default { $skipped++ } }
        if ($OnProgress) { & $OnProgress $completed $list.Count $id $result }
        $completed++
    }
    return @{ Applied=$applied; Failed=$failed; Skipped=$skipped; Results=$results }
}

function Restore-TweakCore { param([string]$Id)
    $lock=$null
    try {
        if (-not (Get-NfbContract $Id)) { throw 'Legacy recovery is unqualified. Inspect the original backup; executable recovery commands are never accepted.' }
        $eligible=Get-NfbEligibility $Id
        if (-not $eligible.Eligible) { throw $eligible.Reason }
        $native=Get-NfbContract $Id
        if($native.Contains('Kind')){return Invoke-NfbCandidateOperation $native $null -Restore}
        if (Get-Command Get-NfbPolicyObservation -ErrorAction SilentlyContinue) {
            $c=Get-NfbContract $Id;$p=Get-NfbPolicyObservation $c
            if ($p.Status -in @('Managed','Contradictory') -or ($c.Contains('RequiresUnmanagedPolicy') -and $c.RequiresUnmanagedPolicy -and $p.Status -cne 'Unmanaged')) { throw 'Applicable policy ownership blocks restoration until administrator review.' }
        } elseif ((Get-NfbContract $Id).Contains('RequiresUnmanagedPolicy') -and (Get-NfbContract $Id).RequiresUnmanagedPolicy) {throw 'Policy observation adapter is missing.'}
        $lock=Enter-NfbMutationLock
        $journal=Read-NfbJournal $Id
        if (-not $journal) { return @{ Status='NoBackup'; Message='No verified recovery record; no restoration performed.' } }
        if ($journal.State -eq 'Restored') { return @{ Status='NoBackup'; Message='This transaction was already restored; no changes made.' } }
        Restore-NfbJournal $journal
        $t=Find-TweakById $Id
        if ($t) { $t.Status='Restored'; $t.Selected=$false }
        return @{ Status='Restored'; Message='Original registry state restored and independently read back.' }
    } catch {
        return @{ Status='Failed'; Message=$_.Exception.Message }
    } finally { if ($lock) { $lock.Dispose() } }
}

function Invoke-CoreSection { param([string]$Key)
    return @{ Status='Skipped'; Message='Legacy bulk baseline is quarantined: it changes unrelated policies and includes operations without exact recovery.' }
}

function Get-NfbRecoverableIds {
    foreach ($id in @($script:NfbContracts.Keys | Sort-Object)) {
        try {
            $journal=Read-NfbJournal $id
            if ($journal -and $journal.State -ne 'Restored') { $id }
        } catch { Write-Log "Invalid recovery record for ${id}: $($_.Exception.Message)" 'WARN' 'Recovery' }
    }
}

function Get-DryRunItems { param([string[]]$Ids)
    foreach ($id in @($Ids)) {
        $t=Find-TweakById $id
        if (-not $t) { continue }
        $contract=Get-NfbContract $id
        $current='Unknown (not read)'; $proposed='Blocked: safety qualification pending';$baseline=@();$available=$false
        if ($contract -and -not $contract.Contains('Kind')) {
            try {
                $baseline=@($contract.Resources | ForEach-Object { @{Resource=$_;Original=(Read-NfbRegistryState $_)} })
                $states=@($baseline | ForEach-Object Original)
                $current="$( @($states | Where-Object { $_.Exists }).Count ) existing value(s)"
                $proposed='Remove listed startup entries for the current user'
                if($contract.Contains('DesiredState')){$proposed='Recommend Edge background activity off (user overrides preserved)'}
                $available=(Get-NfbEligibility $id).Eligible
                if(-not $available){$proposed=(Get-NfbEligibility $id).Reason}
                if(Get-Command Get-NfbPolicyObservation -ErrorAction SilentlyContinue){$p=Get-NfbPolicyObservation $contract;if($p.Status -in @('Managed','Contradictory') -or ($contract.Contains('RequiresUnmanagedPolicy') -and $contract.RequiresUnmanagedPolicy -and $p.Status -cne 'Unmanaged')){$available=$false;$proposed='Blocked: applicable or unknown policy ownership'}}
            } catch { $current='Read failed; applying will fail closed';$proposed='Blocked: current state unavailable' }
        }
        if($contract -and $contract.Contains('Kind')){$proposed=(Get-NfbEligibility $id).Reason;$current='Native candidate: explicit individual review and qualified OS adapters required'}
        @{ Title=$id; Risk=$t.Risk; RiskScore=$t.RiskScore; CurrentValue=$current; ProposedValue=$proposed; Reversible=($null -ne $contract); RequiresReboot=$false;Available=$available;Baseline=$baseline }
    }
}

function Test-NfbManualResult { param([string]$Id)
    try {
        $contract=Get-NfbContract $Id
        if(-not $contract){return @{Id=$Id;Status='Unavailable';Message='Legacy execution and recovery are unqualified.'}}
        $journal=Read-NfbJournal $Id
        if(-not $journal){return @{Id=$Id;Status='NoBackup';Message='No recorded transaction; current state is not proof of application ownership.'}}
        if($journal.State -notin @('Applied','Restored')){return @{Id=$Id;Status='RecoveryRequired';Message='Interrupted transaction requires reviewed recovery.'}}
        if($contract.Contains('Kind')){
            if(-not (Test-NfbCandidateState $journal -Restored:($journal.State -eq 'Restored'))){return @{Id=$Id;Status='Drift';Message='Native setting changed externally; no automatic reapplication.'}}
            return @{Id=$Id;Status='Verified';JournalState=$journal.State;Message='Native state read back; Windows and performance qualification remain separate.'}
        }
        foreach($entry in @($journal.Entries)){
            $expected=Get-NfbDesiredState (Get-NfbContract $Id)
            if($journal.State -eq 'Restored'){$expected=$entry.Original}
            if(-not (Test-NfbStateEqual (Read-NfbRegistryState $entry.Resource) $expected)){return @{Id=$Id;Status='Drift';Message='External change detected; original state preserved and no automatic reapplication.'}}
        }
        return @{Id=$Id;Status='Verified';JournalState=$journal.State;Message='Recorded transaction independently read back. This does not measure performance.'}
    } catch {return @{Id=$Id;Status='Failed';Message=$_.Exception.Message}}
}

function Invoke-NfbCandidateOperation { param($Contract,$Request,[switch]$Restore)
    $lock=$null;$journal=$null;$started=$false
    try {
        # The helper cannot accept caller-supplied scope, resources or privileges.
        $source=Get-NfbContract $Contract.Id
        if(-not $source -or -not $source.Contains('Kind')){throw 'Unknown source-controlled native contract.'}
        $Contract=$source
        # No alternate eligible route: callers of this helper also pass the same gate.
        if(-not (Get-NfbEligibility $Contract.Id).Eligible){throw 'Native candidate is not eligible.'}
        $context=Assert-NfbCandidateContext $Contract $null
        $lock=Enter-NfbCandidateLock $Contract
        $null=Assert-NfbCandidateContext $Contract $context
        if(-not (Get-NfbEligibility $Contract.Id).Eligible){throw 'Compatibility changed before execution.'}
        $journal=Read-NfbJournal $Contract.Id
        if($Restore){
            if(-not $journal -or $journal.State -eq 'Restored'){return @{Status='NoBackup';Message='No active native transaction.'}}
            try {Restore-NfbCandidateJournal $journal}catch{$journal.State='RecoveryRequired';try{Save-NfbJournal $journal}catch{};throw}
            return @{Status='Restored';Message='Exact original native state restored and read back.'}
        }
        if(-not $Request -or $Request.Approved -isnot [bool] -or -not $Request.Approved -or $Request.Identity -cne $context.Identity -or $Request.Machine -cne $context.Machine -or $Request.Scope -cne $Contract.Scope){throw 'Explicit reviewed request with matching identity, machine and scope is required.'}
        if($journal -and $journal.State -ne 'Restored'){
            if($journal.State -ne 'Applied'){throw 'Interrupted native operation requires recovery before another apply.'}
            # A different request cannot silently inherit an earlier approval.
            if($Contract.Kind -eq 'AnimationPreference'){
                if($Request.Preference -cne $journal.Original.Preference -or $Request.Desired -ne $journal.Original.Desired){throw 'Another native request is already active.'}
            }elseif($Request.Mode -cne 'Existing' -or $Request.TargetGuid -cne $journal.Original.TargetGuid){throw 'Another power request is already active; restore it first.'}
            if(-not (Test-NfbCandidateState $journal)){throw 'External modification detected; automatic reapplication suspended.'}
            return @{Status='Skipped';VerifiedDesiredState=$true;Message='Already verified; original state preserved.'}
        }
        if($journal){$archive=Join-Path (Get-NfbRecoveryRoot) ($Contract.Id+'.'+[Guid]::NewGuid().ToString('N')+'.history.json');if(-not (Write-AtomicJson $archive $journal)){throw 'Cannot preserve native recovery history.'}}
        if($Contract.Kind -eq 'PowerScheme'){
            if($Request.PowerSource -cne $context.PowerSource -or $Request.DeviceType -cne $context.DeviceType){throw 'AC/DC or device context changed since review.'}
            $inventory=Read-NfbPowerInventory;Assert-NfbGuid $Request.ActiveGuid;Assert-NfbFingerprint $Request.ActiveFingerprint
            if($inventory.ActiveGuid -cne $Request.ActiveGuid -or (Get-NfbCompletePowerFingerprint $inventory.ActiveGuid) -cne $Request.ActiveFingerprint){throw 'Active scheme changed since approval.'}
            if($Request.Mode -cnotin @('Existing','Duplicate')){throw 'Unsupported power-plan mode.'}
            $source=$Request.TargetGuid;if($Request.Mode -eq 'Duplicate'){$source=$Request.TemplateGuid;if([string]::IsNullOrWhiteSpace($Request.Justification) -or $Request.Justification.Length -gt 1024){throw 'Duplication requires a bounded technical justification.'}}
            Assert-NfbGuid $source;Assert-NfbFingerprint $Request.TargetFingerprint
            if($inventory.Schemes -notcontains $source -or (Get-NfbCompletePowerFingerprint $source) -cne $Request.TargetFingerprint){throw 'Reviewed target or template is missing or changed.'}
            $target=$source;if($Request.Mode -eq 'Duplicate'){$target=[Guid]::NewGuid().ToString();if($inventory.Schemes -contains $target){throw 'New scheme GUID collision.'}}
            $original=[ordered]@{ActiveGuid=$inventory.ActiveGuid;ActiveFingerprint=$Request.ActiveFingerprint;TargetGuid=$target;TargetFingerprint=$Request.TargetFingerprint;TargetExisted=($Request.Mode -eq 'Existing');TemplateGuid=$source;CreationAcknowledged=$false;WriteIntentAcknowledged=$false}
        }else{
            if($Request.Preference -cnotin $Contract.Preferences -or $Request.Baseline -isnot [bool] -or $Request.Desired -isnot [bool]){throw 'Review one source-allowed Boolean animation preference.'}
            $current=Read-NfbAnimationPreference $Request.Preference
            if($current -ne $Request.Baseline){throw 'Animation preference changed since approval.'}
            $original=[ordered]@{Preference=$Request.Preference;Value=$current;Desired=$Request.Desired;WriteIntentAcknowledged=$false}
        }
        $journal=[ordered]@{Schema='nfb-native-journal-v1';Id=$Contract.Id;Version=$Contract.Version;Identity=$context.Identity;Machine=$context.Machine;Transaction=[Guid]::NewGuid().ToString('N');State='Prepared';UpdatedUtc='';Original=$original}
        Save-NfbJournal $journal;$started=$true
        if($Contract.Kind -eq 'PowerScheme' -and -not $original.TargetExisted){
            $journal.State='Creating';Save-NfbJournal $journal
            $null=Assert-NfbCandidateContext $Contract $context
            if((Read-NfbPowerInventory).ActiveGuid -cne $original.ActiveGuid -or (Get-NfbCompletePowerFingerprint $original.TemplateGuid) -cne $original.TargetFingerprint){throw 'Power context or template changed before duplication.'}
            Write-NfbPowerAction Duplicate $original.TemplateGuid $original.TargetGuid
            if((Read-NfbPowerInventory).Schemes -notcontains $original.TargetGuid -or (Get-NfbCompletePowerFingerprint $original.TargetGuid) -cne $original.TargetFingerprint){throw 'Created scheme read-back failed.'}
            $original.CreationAcknowledged=$true;$journal.State='Created';Save-NfbJournal $journal
        }
        $original.WriteIntentAcknowledged=$true;$journal.State='Applying';Save-NfbJournal $journal
        $null=Assert-NfbCandidateContext $Contract $context
        if($Contract.Kind -eq 'PowerScheme'){
            if((Read-NfbPowerInventory).ActiveGuid -cne $original.ActiveGuid -or (Get-NfbCompletePowerFingerprint $original.ActiveGuid) -cne $original.ActiveFingerprint -or (Get-NfbCompletePowerFingerprint $original.TargetGuid) -cne $original.TargetFingerprint){throw 'Power scheme changed after capture.'}
            if($original.ActiveGuid -cne $original.TargetGuid){Write-NfbPowerAction Activate $original.TargetGuid}
        }else{
            if((Read-NfbAnimationPreference $original.Preference) -ne $original.Value){throw 'Preference changed after capture.'}
            if($original.Value -ne $original.Desired){Write-NfbAnimationPreference $original.Preference $original.Desired}
        }
        if(-not (Test-NfbCandidateState $journal)){throw 'Native apply read-back failed.'}
        $journal.State='Applied';Save-NfbJournal $journal
        return @{Status='Applied';Message='Native configuration read back; performance benefit unmeasured.'}
    }catch{
        $message=$_.Exception.Message
        if($started -and -not $Restore){
            # Recover from the durable record, never an in-memory ownership flag whose save failed.
            try{$durable=Read-NfbJournal $Contract.Id;Restore-NfbCandidateJournal $durable;$message+=' Exact original state recovered.'}catch{
                $message+=' Recovery required: '+$_.Exception.Message
                try{$durable=Read-NfbJournal $Contract.Id;$durable.State='RecoveryRequired';Save-NfbJournal $durable}catch{$message+=' Retain the last durable journal.'}
            }
        }
        return @{Status='Failed';Message=$message}
    }finally{if($lock){Exit-NfbCandidateLock $lock}}
}

function Sync-NfbManualCatalogState {
    foreach($id in @($script:NfbContracts.Keys)){
        $result=Test-NfbManualResult $id;$item=Find-TweakById $id
        if($result.Status -eq 'Verified'){$item.Status=$result.JournalState;$item.Selected=$false}
        elseif($result.Status -in @('Drift','RecoveryRequired','Failed')){$item.Status=$result.Status;$item.Selected=$false}
    }
}

function New-NfbSelectionProfile {
    $entries=@(foreach($id in @(Get-SelectedTweakIds | Sort-Object)){
        $c=Get-NfbContract $id
        if(-not $c -or -not (Get-NfbEligibility $id).Eligible){throw 'Selection contains an unavailable optimization.'}
        @{Id=$id;Version=$c.Version;ContractDigest=(Get-NfbContractDigest $c)}
    })
    $profileName=$script:State.Machine.Profile
    if($script:State.Gui.ContainsKey('SelectedProfile')){$profileName=$script:State.Gui.SelectedProfile}
    $intent='Everyday';if($script:State.Gui.ContainsKey('WorkloadIntent')){$intent=$script:State.Gui.WorkloadIntent}
    return @{Schema='nfb-selection-v2';OwnerSid=(Get-NfbIdentity);Profile=$profileName;WorkloadIntent=$intent;Entries=$entries}
}

function Import-NfbSelectionProfile { param($Profile)
    $ids=@()
    $intent='Everyday'
    if(($Profile -is [Collections.IDictionary] -and $Profile.Contains('WorkloadIntent')) -or $Profile.PSObject.Properties['WorkloadIntent']){
        if($Profile.WorkloadIntent -notin @('Everyday','Gaming','Sustainable','Latency')){throw 'Unknown workload intent.'};$intent=$Profile.WorkloadIntent
    }
    if($Profile.Schema -ceq 'nfb-export-v1'){
        if($Profile.App -cne $script:Const.AppName){throw 'Unknown legacy configuration application.'}
        $ids=@($Profile.Selected) # Historical Applied fields are descriptive and never establish ownership.
    } elseif($Profile.Schema -ceq 'nfb-selection-v2') {
        if($Profile.OwnerSid -cne (Get-NfbIdentity)){throw 'This profile belongs to another Windows identity.'}
        if(@($Profile.Entries).Count -gt 72){throw 'Selection profile exceeds catalog bounds.'}
        foreach($e in @($Profile.Entries)){
            $c=Get-NfbContract $e.Id
            if(-not $c -or ($e.Version -isnot [int] -and $e.Version -isnot [long]) -or $e.Version -ne $c.Version -or $e.ContractDigest -cne (Get-NfbContractDigest $c)){throw 'Profile contains a stale or unqualified contract.'}
            $ids+=$e.Id
        }
    } else {throw 'Unsupported selection profile schema.'}
    if($null -ne $Profile.Profile -and $Profile.Profile -notin @('Office','LowEnd','Gaming','Workstation')){throw 'Unknown workload profile.'}
    if($ids.Count -gt 72 -or @($ids | Select-Object -Unique).Count -ne $ids.Count){throw 'Invalid or duplicate profile selection.'}
    foreach($id in $ids){if($id -isnot [string] -or -not (Get-NfbEligibility $id).Eligible){throw 'Profile contains an unavailable optimization.'}}
    # Validate the complete document before changing any presentation state. No settings are applied.
    foreach($category in $script:TweakCatalog.Keys){foreach($item in $script:TweakCatalog[$category]){
        if($item.Status -eq 'Applied'){continue}
        $item.Selected=($ids -contains $item.Name);$item.Status='Idle';if($item.Selected){$item.Status='Selected'}
    }}
    $script:State.Gui['SelectedProfile']=$Profile.Profile
    $script:State.Gui['WorkloadIntent']=$intent
    return @{Selected=$ids.Count;Profile=$Profile.Profile;Applied=0;StartupApproved=$false}
}

function Get-NfbApplicationDiagnostics {
    $m=$script:State.Machine
    $lines=@('Development preview - performance and production qualification incomplete.',
        ('CPU: '+$m.CPU),('GPU: '+$m.GPU),('RAM GB: '+$m.RAM),('Storage: '+$m.StorageType),('Power plan: '+$m.PowerPlan),
        ('Supported manual preferences: '+@($script:NfbContracts.Keys | Where-Object {(Get-NfbEligibility $_).Eligible}).Count+' of 72 catalog entries'),
        'Startup automation: unavailable; installation, authorization and Windows qualification gates remain closed.',
        'Master-password broker: infrastructure implemented; interactive activation remains unavailable.',
        'Measurement framework: bounded paired samples, variability and regression detection; no workload improvement measured. Advanced tracing remains unavailable.',
        'Policy: unavailable observations never authorize automatic reapplication.',
        ('Settings: '+$script:State.Paths.SettingsPath),('Recovery: '+(Get-NfbRecoveryRoot)))
    if($script:State.Runtime.ContainsKey('HardwareSnapshot')){
        $s=$script:State.Runtime.HardwareSnapshot;$lines+=('Last scan: '+[Math]::Round($s.DurationMilliseconds)+' ms; '+$s.Completeness)
        $topology=@{EfficiencyClasses=@();HybridCoreLayout='UNKNOWN';NUMANodes='UNKNOWN'};if($s.Details.ContainsKey('Topology') -and $s.Details.Topology -is [Collections.IDictionary]){$topology=$s.Details.Topology}
        foreach($cpu in $s.Details.Processors){$lines+=('Processor: '+$cpu.Name+'; vendor '+$cpu.Vendor+'; physical cores '+$cpu.PhysicalCores+'; logical '+$cpu.LogicalProcessors+'; efficiency classes '+(@($topology.EfficiencyClasses) -join ',')+'; topology '+$topology.HybridCoreLayout+'; NUMA node count '+$topology.NUMANodes)}
        $processorStatus='UNAVAILABLE';if($s.Details.ContainsKey('ProcessorIndexContractStatus')){$processorStatus=$s.Details.ProcessorIndexContractStatus}
        $lines+=('Processor index contracts: '+@($script:NfbProcessorSettings.Keys).Count+' source-controlled controls; '+$processorStatus+'; no desired values or automatic selection; hidden controls unavailable; exact live AC/DC visibility not captured in this hardware scan.')
        foreach($d in $s.Details.Storage){$lines+=('Disk: '+$d.Name+'; '+$d.Type+'; interface '+$d.Interface)}
        if($s.Details.ContainsKey('MemoryDiagnostics')){$d=$s.Details.MemoryDiagnostics;$lines+=('Memory diagnostics: '+$d.Status+'; available bytes '+$d.AvailableBytes+'; commit '+$d.CommittedBytes+'/'+$d.CommitLimitBytes+'; compression '+$d.Compression+'; hard-fault disk reads/sec '+$d.HardFaultDiskReadsPerSecond)}
        if($s.Details.ContainsKey('StorageDiagnostics')){$d=$s.Details.StorageDiagnostics;$lines+=('Storage diagnostics: '+$d.Status+'; NTFS delete notifications '+$d.DeleteNotifications.NTFS+'; device TRIM support '+$d.DeleteNotifications.DeviceTrimSupport+'; scheduled maintenance '+($d.Maintenance | ConvertTo-Json -Compress));foreach($r in $d.Responses){$lines+=('Passive disk response: '+$r.Name+'; read ms '+$r.ReadMilliseconds+'; write ms '+$r.WriteMilliseconds)}}
        $graphics=@();if($s.Details.ContainsKey('Graphics')){$graphics=@($s.Details['Graphics'])};foreach($g in $graphics){$lines+=('Graphics: '+$g.Name+'; driver '+$g.DriverVersion+'; integrated/dedicated role and dedicated memory UNKNOWN')}
        $lines+='Effective organizational policy and advanced device/power capabilities: UNKNOWN'
    }
    foreach($id in @($script:NfbContracts.Keys | Sort-Object)){$r=Test-NfbManualResult $id;$lines+=($id+': '+$r.Status+' - '+$r.Message)}
    return $lines -join "`r`n"
}
