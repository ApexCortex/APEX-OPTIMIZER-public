#Requires -Version 5.1
# Source-controlled contracts, never executable text supplied by a configuration.
$script:NfbContracts = @{}
$nfbRunKey = 'Software\Microsoft\Windows\CurrentVersion\Run'
foreach ($nfbDefinition in @(
    @{ Id='DisablePhoneLink'; Names=@('PhoneLink','YourPhone') },
    @{ Id='DisableTeamsAutoStart'; Names=@('com.squirrel.Teams.Teams','MSTeams') },
    @{ Id='DisableOneDriveAutostart'; Names=@('OneDrive') }
)) {
    $script:NfbContracts[$nfbDefinition.Id] = [ordered]@{
        Id=$nfbDefinition.Id; Version=1; Scope='CurrentUser'; Classification='CONDITIONAL'
        Purpose='Remove only existing per-user Run entries after explicit selection; does not stop running applications.'
        Resources=@($nfbDefinition.Names | ForEach-Object { [ordered]@{ Root='HKCU'; Sub=$nfbRunKey; Name=$_ } })
        Dependencies=@(); Conflicts=@(); SupportedOS='Windows 10/11 desktop, build 10240 or later; runtime qualification pending'
        HardwareRequirements=@(); RequiredPrivileges='Current Windows user'; Ownership='UserManaged'
        ExpectedBenefit='May reduce next-logon startup activity; no measured performance claim'
        Capture='Exact raw registry type/value and absence for each named resource before any write'
        Verification='Read each resource independently; all named values must be absent'
        Restoration='Restore captured raw values in reverse order; refuse unrelated post-apply changes'
        Measurement='Repeated comparable logon measurements required before claiming a benefit'
        ImplementationStatus='IMPLEMENTED_UNVERIFIED'; AutomaticEligible=$false; RequiresReboot=$false
    }
}
Remove-Variable nfbDefinition,nfbRunKey -ErrorAction SilentlyContinue

# Recommended Edge settings permit browser user overrides. Native provenance and
# browser-version/effective-policy qualification are prerequisites, not inferred.
$script:NfbContracts['DisableEdgePrelaunch']=[ordered]@{
    Id='DisableEdgePrelaunch';Version=2;Scope='CurrentUser';Classification='CONDITIONAL'
    Purpose='Recommend disabling Edge startup boost and background mode; browser user settings can override the recommendation.'
    Resources=@(@{Root='HKCU';Sub='Software\Policies\Microsoft\Edge\Recommended';Name='StartupBoostEnabled'},@{Root='HKCU';Sub='Software\Policies\Microsoft\Edge\Recommended';Name='BackgroundModeEnabled'})
    DesiredState=@{Exists=$true;Kind='DWord';Value=0};Dependencies=@();Conflicts=@();HardwareRequirements=@()
    RequiredPrivileges='Current Windows user';Ownership='UserManaged';RequiresUnmanagedPolicy=$true
    SupportedOS='Windows desktop; Edge 88 or later and effective policy must be verified'
    ExpectedBenefit='May reduce background activity at the cost of slower Edge launch; unmeasured'
    Capture='Exact raw type/value or absence for both recommended policy values'
    Verification='Independent registry read-back plus separate browser effective-policy qualification'
    Restoration='Exact original values; refuse external drift; absent originals remove only named values'
    Measurement='Paired logon idle CPU/memory and Edge launch measurements; reject launch or functionality regressions'
    ImplementationStatus='IMPLEMENTED_UNVERIFIED';QualificationRequired=$true;AutomaticEligible=$false;RequiresReboot=$false
}

# Native candidates share the governor, but never the registry fallback or startup route.
$script:NfbContracts['HighPerformancePower']=[ordered]@{
    Id='HighPerformancePower';Version=2;Scope='Machine';Kind='PowerScheme';Classification='WorkloadSpecific'
    Purpose='Review an existing power scheme or explicitly duplicate an existing template, then switch with exact active-scheme recovery.'
    Resources=@();Dependencies=@();Conflicts=@('UltimatePerformance','UnlockPowerPlans')
    HardwareRequirements=@('Observed AC/DC, chassis, thermal and workload compatibility');RequiredPrivileges='Elevated administrator and protected machine recovery';Ownership='ExplicitReviewedRequest'
    RequiresUnmanagedPolicy=$true;QualificationRequired=$true;AutomaticEligible=$false;RequiresReboot=$false
    ExpectedBenefit='Workload dependent; energy, thermal and battery regressions must be measured. No universal speed claim.'
    ImplementationStatus='IMPLEMENTED_UNVERIFIED'
}
$script:NfbContracts['ExtraVisualTrim']=[ordered]@{
    Id='ExtraVisualTrim';Version=2;Scope='CurrentUser';Kind='AnimationPreference';Classification='SupportedCandidate'
    Purpose='Review one supported menu or client-area animation preference independently; legacy bundled visual changes remain blocked.'
    Resources=@();Preferences=@('MenuAnimation','ClientAreaAnimation');Dependencies=@();Conflicts=@()
    HardwareRequirements=@();RequiredPrivileges='Interactive current Windows user';Ownership='ExplicitReviewedRequest'
    RequiresUnmanagedPolicy=$true;QualificationRequired=$true;AutomaticEligible=$false;RequiresReboot=$false
    ExpectedBenefit='Cosmetic preference; no measured CPU, input-latency or application-launch improvement.'
    ImplementationStatus='IMPLEMENTED_UNVERIFIED'
}

# Processor index records are a separate, source-controlled inventory. They are
# not catalog entries and cannot be selected by the ordinary governor. Several
# controls are intentionally marked hidden because Windows/OEM policy owns them.
$script:NfbProcessorSettings=@{}
$nfbProcessorSubgroup='54533251-82be-4824-96c1-47b60b740d00'
foreach($nfbProcessorDefinition in @(
    @{Id='ProcessorMinPerformance';Setting='893dee8e-2bef-41e0-89c6-b55d0929964c';Minimum=0;Maximum=100;Unit='Percent';Profile='PerformanceState';Visibility='ExposedSetting';Source='Microsoft Windows MinPerformance option'},
    @{Id='ProcessorMaxPerformance';Setting='bc5038f7-23e0-4960-96da-33abaf5935ec';Minimum=0;Maximum=100;Unit='Percent';Profile='PerformanceState';Visibility='ExposedSetting';Source='Microsoft Windows MaxPerformance option'},
    @{Id='ProcessorBoostMode';Setting='be337238-0d82-4146-a960-4f3749d470c7';Minimum=0;Maximum=4;Unit='Enumeration';Profile='Boost';Visibility='ExposedSetting';Source='Microsoft Windows PerfBoostMode option'},
    @{Id='ProcessorEnergyPreference';Setting='36687f9e-e3a5-4dbf-b1dc-15eb381c6863';Minimum=0;Maximum=100;Unit='Percent';Profile='EnergyPreference';Visibility='MayBeHidden';Source='Microsoft Windows PerfEnergyPreference option'},
    @{Id='ProcessorMinUnparkedCores';Setting='0cc5b647-c1df-4637-891a-dec35c318583';Minimum=0;Maximum=100;Unit='Percent';Profile='CoreParking';Visibility='MayBeHidden';Source='Microsoft Windows CPMinCores option'},
    @{Id='ProcessorMaxUnparkedCores';Setting='ea062031-0e34-4ff1-9b6d-eb1059334028';Minimum=0;Maximum=100;Unit='Percent';Profile='CoreParking';Visibility='MayBeHidden';Source='Microsoft Windows CPMaxCores option'},
    @{Id='ProcessorIncreasePolicy';Setting='465e1f50-b610-473a-ab58-00d1077dc418';Minimum=0;Maximum=3;Unit='Enumeration';Profile='PerformanceState';Visibility='MayBeHidden';Source='Microsoft Windows PerfIncreasePolicy option'},
    @{Id='ProcessorDecreasePolicy';Setting='12bbebe6-58d6-4636-95bb-3217ef867c1a';Minimum=0;Maximum=2;Unit='Enumeration';Profile='PerformanceState';Visibility='MayBeHidden';Source='Microsoft Windows PerfDecreasePolicy option'}
)){
    $script:NfbProcessorSettings[$nfbProcessorDefinition.Id]=[ordered]@{
        Id=$nfbProcessorDefinition.Id;Version=1;Kind='ProcessorIndex';Scope='Machine'
        Subgroup=$nfbProcessorSubgroup;Setting=$nfbProcessorDefinition.Setting
        Minimum=[uint32]$nfbProcessorDefinition.Minimum;Maximum=[uint32]$nfbProcessorDefinition.Maximum
        Unit=$nfbProcessorDefinition.Unit;Profile=$nfbProcessorDefinition.Profile
        Visibility=$nfbProcessorDefinition.Visibility;DefinitionSource=$nfbProcessorDefinition.Source
        RequiresExplicitValue=$true;AutomaticEligible=$false;QualificationRequired=$true
        ImplementationStatus='READ_ONLY_OBSERVED';NativeMutationStatus='UNVERIFIED_DISABLED'
    }
}
Remove-Variable nfbProcessorSubgroup,nfbProcessorDefinition -ErrorAction SilentlyContinue

$script:NfbProcessorProfiles=[ordered]@{
    Everyday=@{AllowedSettings=@('ProcessorMinPerformance','ProcessorMaxPerformance','ProcessorBoostMode','ProcessorEnergyPreference');PowerSource='ACOrDC';AutomaticSelection=$false}
    MaximumSustainable=@{AllowedSettings=@('ProcessorMinPerformance','ProcessorMaxPerformance','ProcessorBoostMode','ProcessorEnergyPreference','ProcessorIncreasePolicy','ProcessorDecreasePolicy');PowerSource='AC';AutomaticSelection=$false}
    CompetitiveGaming=@{AllowedSettings=@('ProcessorMinPerformance','ProcessorMaxPerformance','ProcessorBoostMode','ProcessorEnergyPreference','ProcessorMinUnparkedCores','ProcessorMaxUnparkedCores');PowerSource='AC';AutomaticSelection=$false}
    LowLatencyWorkstation=@{AllowedSettings=@('ProcessorMinPerformance','ProcessorMaxPerformance','ProcessorBoostMode','ProcessorEnergyPreference','ProcessorIncreasePolicy','ProcessorDecreasePolicy');PowerSource='AC';AutomaticSelection=$false}
    LaptopAC=@{AllowedSettings=@('ProcessorMinPerformance','ProcessorMaxPerformance','ProcessorBoostMode','ProcessorEnergyPreference','ProcessorMinUnparkedCores','ProcessorMaxUnparkedCores');PowerSource='AC';AutomaticSelection=$false}
    BatteryConscious=@{AllowedSettings=@('ProcessorMaxPerformance','ProcessorBoostMode','ProcessorEnergyPreference','ProcessorMinUnparkedCores','ProcessorMaxUnparkedCores');PowerSource='DC';AutomaticSelection=$false}
}

function Get-NfbProcessorSetting { param([string]$Id)
    if($script:NfbProcessorSettings.ContainsKey($Id)){return $script:NfbProcessorSettings[$Id]};return $null
}
function Get-NfbProcessorProfile { param([ValidateSet('Everyday','MaximumSustainable','CompetitiveGaming','LowLatencyWorkstation','LaptopAC','BatteryConscious')][string]$Name)
    return $script:NfbProcessorProfiles[$Name]
}
function Test-NfbProcessorProfileRequest { param([ValidateSet('Everyday','MaximumSustainable','CompetitiveGaming','LowLatencyWorkstation','LaptopAC','BatteryConscious')][string]$Profile,$Snapshot,[Collections.IDictionary]$Values,$Context)
    $profileDefinition=Get-NfbProcessorProfile $Profile;$reasons=New-Object 'Collections.Generic.List[string]'
    if($Snapshot.Schema -cne 'nfb-processor-control-snapshot-v1' -or $Snapshot.Coverage -cne 'CompleteCanonicalSettings'){$reasons.Add('Exact active-plan snapshot is incomplete.')}
    if(-not $Snapshot.ActiveGuid -or -not $Snapshot.ActiveFingerprint){$reasons.Add('Active plan identity or fingerprint is missing.')}
    if($Values.Count -eq 0){$reasons.Add('No explicit per-setting values were selected.')}
    foreach($id in $Values.Keys){
        $definition=Get-NfbProcessorSetting $id
        if(-not $definition -or $id -notin $profileDefinition.AllowedSettings){$reasons.Add("Setting $id is outside this source-controlled profile.");continue}
        if(-not $Snapshot.PowerSettings.ContainsKey($id)){$reasons.Add("Setting $id has no captured original.");continue}
        $observed=$Snapshot.PowerSettings[$id]
        if($observed.Exists -isnot [bool] -or -not $observed.Exists -or $observed.Visibility -ne 'Exposed' -or $observed.Status -ne 'READ_ONLY_OBSERVED'){$reasons.Add("Setting $id is hidden, absent, out of range or unavailable.");continue}
        $requested=$Values[$id]
        foreach($source in @('AC','DC')){
            $value=$requested[$source]
            if($value -isnot [uint32] -or $value -lt $definition.Minimum -or $value -gt $definition.Maximum){$reasons.Add("Setting $id requires an explicit in-range UInt32 $source value.")}
        }
    }
    $minObserved=$Snapshot.PowerSettings['ProcessorMinPerformance'];$maxObserved=$Snapshot.PowerSettings['ProcessorMaxPerformance']
    if(-not $minObserved.Exists -or -not $maxObserved.Exists -or $minObserved.Status -cne 'READ_ONLY_OBSERVED' -or $maxObserved.Status -cne 'READ_ONLY_OBSERVED'){$reasons.Add('Both exposed minimum and maximum processor controls must have valid exact originals.')}
    foreach($source in @('AC','DC')){
        $minimum=[uint32]$minObserved[$source];$maximum=[uint32]$maxObserved[$source]
        if($Values.Contains('ProcessorMinPerformance')){$minimum=[uint32]$Values['ProcessorMinPerformance'][$source]}
        if($Values.Contains('ProcessorMaxPerformance')){$maximum=[uint32]$Values['ProcessorMaxPerformance'][$source]}
        if($minimum -gt $maximum){$reasons.Add("Requested $source minimum processor performance exceeds the maximum.")}
    }
    if(-not $Context -or $Context.ExplicitSelection -isnot [bool] -or -not $Context.ExplicitSelection){$reasons.Add('An explicit human-selected profile and value set is required.')}
    if(-not $Context -or $Context.Policy -cne 'Unmanaged' -or $Context.OrganizationManaged -ne $false){$reasons.Add('Organizational policy ownership is managed, contradictory or unknown.')}
    if(-not $Context -or $Context.PowerSource -notin @('AC','DC') -or $Context.DeviceType -notin @('Desktop','Laptop')){$reasons.Add('Power source or device type is unknown.')}
    if($profileDefinition.PowerSource -eq 'AC' -and $Context.PowerSource -ne 'AC'){$reasons.Add('This profile requires AC power.')}
    if($profileDefinition.PowerSource -eq 'DC' -and $Context.PowerSource -ne 'DC'){$reasons.Add('The battery profile requires observed DC power.')}
    if(-not $Context -or $Context.Thermal -cne 'Qualified' -or $Context.OEMControl -ne $false -or $Context.WorkloadCompatible -ne $true){$reasons.Add('Thermal, OEM-control or workload compatibility is unknown or disallows changes.')}
    if($Values.Contains('ProcessorEnergyPreference') -and $Context.CPPCv2Autonomous -ne $true){$reasons.Add('Energy preference requires observed CPPC v2 autonomous capability.')}
    if(($Values.Contains('ProcessorMinUnparkedCores') -or $Values.Contains('ProcessorMaxUnparkedCores')) -and $Context.TopologyQualified -ne $true){$reasons.Add('Core-parking changes require qualified processor topology evidence.')}
    if($Values.Contains('ProcessorBoostMode') -and $Context.BoostCapability -ne 'Qualified'){$reasons.Add('Boost behavior is not qualified for this processor platform.')}
    return @{Profile=$Profile;ProtocolValid=($reasons.Count -eq 0);Eligible=$false;AutomaticEligible=$false;Status='UNVERIFIED_DISABLED';Reasons=$reasons.ToArray();Message=$(if($reasons.Count){'Profile request is blocked by incomplete or incompatible evidence.'}else{'Request is structurally complete; mutation remains disabled pending durable recovery, authorization and real Windows qualification.'})}
}

function Get-NfbDesiredState { param($Contract)
    if($Contract.Contains('DesiredState')) {return $Contract.DesiredState}
    return @{Exists=$false;Kind=$null;Value=$null}
}

function Get-NfbContract { param([string]$Id)
    if ($script:NfbContracts.ContainsKey($Id)) { return $script:NfbContracts[$Id] }
    return $null
}

function Get-NfbEligibility { param([string]$Id)
    $contract = Get-NfbContract $Id
    if (-not $contract) { return @{ Eligible=$false; Reason='Quarantined: this legacy operation has no qualified capture, verification and restore contract.' } }
    if ($contract.Contains('QualificationRequired') -and $contract.QualificationRequired) {return @{Eligible=$false;Reason='Disabled pending independent real Windows apply/restore, compatibility and authoritative policy qualification.'}}
    if ([Environment]::OSVersion.Platform -ne [PlatformID]::Win32NT -or [Environment]::OSVersion.Version.Build -lt 10240) {
        return @{ Eligible=$false; Reason='Unsupported or unknown Windows platform.' }
    }
    if ([Security.Principal.WindowsIdentity]::GetCurrent().IsSystem) { return @{ Eligible=$false; Reason='Current-user operations cannot execute as SYSTEM.' } }
    if (@($contract.Dependencies).Count -or @($contract.Conflicts).Count) {
        return @{ Eligible=$false; Reason='Dependency-bearing contracts require graph qualification before activation.' }
    }
    return @{ Eligible=$true; Reason='Manual per-user preference only; hardware and performance qualification pending.' }
}

function Initialize-NfbCatalogSafety {
    foreach ($nfbCategory in $script:TweakCatalog.Keys) {
        foreach ($nfbItem in $script:TweakCatalog[$nfbCategory]) {
            $nfbContract = Get-NfbContract $nfbItem.Name
            $nfbItem['ContractVersion'] = 1
            $nfbItem['ImplementationStatus'] = 'IMPLEMENTED_UNVERIFIED'
            $nfbItem['AutomaticEligible'] = $false
            $nfbItem['Default'] = $false
            $nfbItem['Selected'] = $false
            $nfbItem['Recommended'] = $false
            $nfbItem['RecommendedFor'] = @()
            $nfbItem['PerformanceBenefit'] = 'Unmeasured'
            $nfbItem['LatencyBenefit'] = 'Unmeasured'
            $nfbItem['CanAutoRestore'] = ($null -ne $nfbContract)
            $nfbItem['Incompatible'] = -not (Get-NfbEligibility $nfbItem.Name).Eligible
            $nfbItem['SafetyClassification'] = 'UNSUPPORTED'
            if ($nfbContract) {
                $nfbItem['SafetyClassification'] = 'CONDITIONAL'
                $nfbItem['RequiresAdmin'] = ($nfbContract.Scope -eq 'Machine')
                $nfbItem['ContractVersion'] = $nfbContract.Version
                $script:TweakTips[$nfbItem.Name] = $nfbContract.Purpose + ' ' + $nfbContract.ExpectedBenefit
            } else {
                $script:TweakTips[$nfbItem.Name] = 'Unavailable pending safety qualification. Historical implementation is preserved for audit; recovery, applicability and performance are not established.'
            }
        }
    }
}
Initialize-NfbCatalogSafety
