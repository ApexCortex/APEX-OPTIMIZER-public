#region --- Engine.ps1 - read-only diagnostics and quarantined legacy implementations ---
$script:CpuCounter = $null
$script:RamCounter = $null
$script:TotalRamMB = 0
$ProgressPreference = 'SilentlyContinue'

function Get-NfbProcessObservation {
    $p=[Diagnostics.Process]::GetCurrentProcess()
    try {$p.Refresh();return @{TimestampUtc=[DateTime]::UtcNow.ToString('o');CpuMilliseconds=$p.TotalProcessorTime.TotalMilliseconds;WorkingSetBytes=$p.WorkingSet64;PrivateBytes=$p.PrivateMemorySize64;Threads=$p.Threads.Count;Handles=$p.HandleCount}} finally {$p.Dispose()}
}

function New-NfbMeasurement {
    param([ValidateSet('LogonMilliseconds','ApplicationLaunchMilliseconds','FrameMilliseconds','StorageMilliseconds','NetworkMilliseconds','ScanMilliseconds','UiDispatchMilliseconds','CpuMilliseconds','WorkingSetBytes','PowerWatts','TemperatureCelsius','BatteryDrainWatts','CommitBytes','HardFaultDiskReadsPerSecond','CpuWorkloadMilliseconds')][string]$Metric,
        [double[]]$Samples,[string]$Context,[ValidateSet('Observed','Simulated')][string]$Kind='Observed')
    if($Samples.Count -lt 5 -or $Samples.Count -gt 30 -or [string]::IsNullOrWhiteSpace($Context) -or $Context.Length -gt 4096){throw 'Measurements require 5-30 paired samples and a bounded, explicit environment/workload context.'}
    foreach($v in $Samples){if([double]::IsNaN($v) -or [double]::IsInfinity($v) -or $v -lt 0){throw 'Invalid measurement sample.'}}
    $mean=($Samples | Measure-Object -Average).Average
    $variance=0.0;foreach($v in $Samples){$variance+=[Math]::Pow($v-$mean,2)}
    $sd=[Math]::Sqrt($variance/($Samples.Count-1))
    return @{Schema='nfb-measurement-v1';Metric=$Metric;Samples=$Samples;Context=$Context;Kind=$Kind;Mean=$mean;StandardDeviation=$sd;Count=$Samples.Count;TimestampUtc=[DateTime]::UtcNow.ToString('o');Qualification='Measurements alone never qualify an optimization'}
}

function Compare-NfbMeasurement {
    param($Baseline,$After,[ValidateRange(1,50)][double]$MinimumPercent=5)
    if($Baseline.Schema -cne 'nfb-measurement-v1' -or $After.Schema -cne 'nfb-measurement-v1' -or $Baseline.Context -cne $After.Context -or $Baseline.Metric -cne $After.Metric -or $Baseline.Kind -cne $After.Kind -or @($Baseline.Samples).Count -ne @($After.Samples).Count){throw 'Non-comparable measurements: method, environment, metric, origin or pair counts changed.'}
    # Recompute from samples: imported summaries cannot determine the decision.
    $b=New-NfbMeasurement $Baseline.Metric $Baseline.Samples $Baseline.Context $Baseline.Kind
    $a=New-NfbMeasurement $After.Metric $After.Samples $After.Context $After.Kind
    $delta=@(for($i=0;$i -lt $b.Count;$i++){$a.Samples[$i]-$b.Samples[$i]})
    $mean=($delta | Measure-Object -Average).Average;$variance=0.0
    foreach($v in $delta){$variance+=[Math]::Pow($v-$mean,2)}
    $noise=3*[Math]::Sqrt($variance/($b.Count-1)/$b.Count)
    $threshold=$b.Mean*$MinimumPercent/100
    $decision='Inconclusive'
    if($b.Mean -gt 0){if($mean-$noise -gt $threshold){$decision='Regression'}elseif($mean+$noise -lt -$threshold){$decision='ImprovementCandidate'}}
    return @{Status=$decision;MeanDelta=$mean;NoiseBand=$noise;MinimumPercent=$MinimumPercent;Baseline=$b;After=$a;Rule='Lower is better; paired mean delta must exceed minimum effect and three standard errors. Heuristic, not a distribution-free significance test.';ProductionQualified=$false}
}

function Get-NfbWorkloadPlan {
    param([ValidateSet('Everyday','Gaming','Sustainable','Latency')][string]$Profile,$Hardware,[string[]]$SelectedIds=@())
    # Workload intent is explicit; hardware names never silently select system writes.
    $metrics=@{Everyday=@('ApplicationLaunchMilliseconds','WorkingSetBytes');Gaming=@('FrameMilliseconds','ApplicationLaunchMilliseconds');Sustainable=@('CpuMilliseconds','FrameMilliseconds');Latency=@('FrameMilliseconds','NetworkMilliseconds')}
    $definitions=@{};foreach($id in $SelectedIds){$c=Get-NfbContract $id;if($c){$definitions[$id]=$c}}
    $plan=Resolve-NfbExecutionPlan -Ids $SelectedIds -Definitions $definitions
    $blocked=@{};foreach($id in $SelectedIds){$e=Get-NfbEligibility $id;if(-not $e.Eligible){$blocked[$id]=$e.Reason}}
    foreach($id in $plan.Rejected.Keys){$blocked[$id]=$plan.Rejected[$id]}
    do {
        $changed=$false
        foreach($id in $plan.OrderedIds){if($blocked.ContainsKey($id)){continue};foreach($dep in $plan.Dependencies[$id]){if($blocked.ContainsKey($dep)){$blocked[$id]='Dependency is unavailable.';$changed=$true;break}}}
    } while($changed)
    return @{Profile=$Profile;SelectedIds=$SelectedIds;OrderedIds=@($plan.OrderedIds | Where-Object {-not $blocked.ContainsKey($_)});Blocked=$blocked;Metrics=$metrics[$Profile];HardwareObserved=($null -ne $Hardware -and $Hardware.Schema -ceq 'nfb-hardware-v1');AutomaticSelection=$false;PerformanceClaim='Unmeasured';ThermalAndBatteryQualification='UNKNOWN'}
}

function Invoke-Native {
    param([string]$FilePath, [string[]]$ArgumentList=@())
    if ($FilePath -ne $script:Const.ExePaths.PowerCfg -or $ArgumentList.Count -ne 1 -or $ArgumentList[0] -notin @('/getactivescheme','/l')) {
        throw 'Legacy native mutations are quarantined pending exact recovery contracts.'
    }
    $oldEap=$ErrorActionPreference
    try {
        $ErrorActionPreference='Continue'
        $output=& $FilePath @ArgumentList 2>&1
        $code=$LASTEXITCODE
        if ($code -ne 0) { throw "Native query failed with exit code $code" }
        return @{ ExitCode=$code; Output=@($output | ForEach-Object { "$_" }) }
    } finally { $ErrorActionPreference=$oldEap }
}
#region --- Live metrics ---

function Get-CpuUsage {
    try {
        if (-not $script:CpuCounter) {
            $script:CpuCounter = New-Object System.Diagnostics.PerformanceCounter('Processor', '% Processor Time', '_Total')
            $script:CpuCounter.NextValue() | Out-Null
            return 0
        }
        $v = $script:CpuCounter.NextValue()
        if ($v -lt 0) { $v = 0 }
        if ($v -gt 100) { $v = 100 }
        return [int][Math]::Round($v)
    } catch { return 0 }
}

function Get-RamUsage {
    try {
        if (-not $script:RamCounter) {
            $script:RamCounter = New-Object System.Diagnostics.PerformanceCounter('Memory', 'Available MBytes')
            $script:RamCounter.NextValue() | Out-Null
            return 0
        }
        $avail = $script:RamCounter.NextValue()
        # Metrics never initiate a hardware scan on the GUI thread.
        if ($script:TotalRamMB -le 0 -or $avail -le 0) { return 0 }
        $used = $script:TotalRamMB - $avail
        if ($used -lt 0) { $used = 0 }
        return [int][Math]::Round(($used / $script:TotalRamMB) * 100)
    } catch { return 0 }
}

#endregion

#region --- System scan ---

function Get-ActivePowerPlanGuid {
    $r = Invoke-Native $script:Const.ExePaths.PowerCfg @('/getactivescheme')
    $m = [regex]::Match(($r.Output -join ' '), '[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}')
    if ($m.Success) { return $m.Value }
    return $null
}

function Get-NfbObservedField { param($Row,[string]$Name,$Fallback=$null)
    if ($null -eq $Row) { return $Fallback }
    if ($Row -is [Collections.IDictionary]) { if ($Row.Contains($Name)) { return $Row[$Name] } }
    elseif ($Row.PSObject.Properties[$Name]) { return $Row.$Name }
    return $Fallback
}

function Invoke-NfbHardwareQuery { param([string]$Class,[Diagnostics.Stopwatch]$Watch,[string]$Namespace='root\cimv2',[string]$Filter,[ValidateRange(0,15)][int]$BudgetSeconds=15)
    if ($Watch.Elapsed.TotalSeconds -ge $BudgetSeconds) { return @() }
    try {
        $args=@{ClassName=$Class;Namespace=$Namespace;OperationTimeoutSec=2;ErrorAction='Stop'}
        if ($Filter) { $args.Filter=$Filter }
        return @(Get-CimInstance @args | Select-Object -First 128)
    } catch { return @() }
}

function New-NfbUnknownHardwareSnapshot {
    $m=@{CPU='';Cores=0;RAM=0;OS='';Build=0;GPU='';VRAM=0;StorageFree=0;StorageTotal=0;HasSSD=$null;StorageType='Unknown';DeviceType='Unknown';IsLaptop=$null;PowerPlan='Unknown';SecureBoot=$null;BitLockerEnabled=$null;NetworkAdapters=@()}
    $details=@{Processors=@();Memory=@();Storage=@();Graphics=@();Network=@();Drivers=@();PowerSchemes=@();SystemPowerStatus=@{Source='UNKNOWN';BatteryPercent=$null};TotalPhysicalMemoryBytes=$null;PowerCapabilities='UNKNOWN';Topology=@{Status='UNKNOWN';HybridCoreLayout='UNKNOWN';NUMANodes='UNKNOWN';EfficiencyClasses=@();ProcessorGroups=@()};ProcessorIndexContractStatus='UNVERIFIED_DISABLED';PolicyRestrictions='UNKNOWN';WindowsEdition='UNKNOWN';MemoryDiagnostics=@{Status='UNKNOWN';AvailableBytes=$null;PhysicalUsedPercent=$null;CommittedBytes=$null;CommitLimitBytes=$null;CommitUsedPercent=$null;PagesInputPerSecond=$null;PagesOutputPerSecond=$null;HardFaultDiskReadsPerSecond=$null;ExactHardFaultsPerSecond=$null;Compression='UNKNOWN';PageFiles=@()};StorageDiagnostics=@{Status='UNKNOWN';DeleteNotifications=@{NTFS='UNKNOWN';ReFS='UNKNOWN';DeviceTrimSupport='UNKNOWN'};Maintenance='UNKNOWN';Responses=@();Volumes=@()}}
    return @{Schema='nfb-hardware-v1';Machine=$m;Details=$details;DurationMilliseconds=0;CollectedUtc=[DateTime]::UtcNow.ToString('o');Completeness='UNKNOWN: no valid current hardware snapshot';ObservationStatus='Unavailable'}
}

function Clear-NfbHardwareObservations {
    $empty=New-NfbUnknownHardwareSnapshot
    foreach($key in $empty.Machine.Keys){$script:State.Machine[$key]=$empty.Machine[$key]}
    $script:State.Runtime['HardwareSnapshot']=$empty;$script:TotalRamMB=0;$script:State.Gui.SystemLoaded=$false
}

function Get-NfbHardwareSnapshot {
    # Detached data only: no controls, shared state, registry writes or optimization selection.
    $watch=[Diagnostics.Stopwatch]::StartNew()
    $empty=New-NfbUnknownHardwareSnapshot;$m=$empty.Machine;$details=$empty.Details
    $cs=@(Invoke-NfbHardwareQuery Win32_ComputerSystem $watch)
    if ($cs.Count) { $bytes=Get-NfbObservedField $cs[0] TotalPhysicalMemory 0; if ($bytes -gt 0) { $m.RAM=[int][Math]::Round($bytes/1GB);$details.TotalPhysicalMemoryBytes=$bytes } }
    $cpus=@(Invoke-NfbHardwareQuery Win32_Processor $watch)
    $details.Processors=@(foreach($cpu in $cpus) {
        $vendor=Get-NfbObservedField $cpu Manufacturer 'UNKNOWN'
        if ($vendor -notin @('GenuineIntel','AuthenticAMD')) { $vendor='UNKNOWN' }
        @{Name=(Get-NfbObservedField $cpu Name 'UNKNOWN');Vendor=$vendor;PhysicalCores=(Get-NfbObservedField $cpu NumberOfCores $null);LogicalProcessors=(Get-NfbObservedField $cpu NumberOfLogicalProcessors $null);Socket=(Get-NfbObservedField $cpu SocketDesignation 'UNKNOWN');PowerCapabilities=(Get-NfbObservedField $cpu PowerManagementCapabilities $null);HybridCoreLayout='UNKNOWN';NUMA='UNKNOWN'}
    })
    if ($cpus.Count) { $m.CPU=(@($cpus | ForEach-Object {Get-NfbObservedField $_ Name ''} | Select-Object -Unique) -join ' / '); foreach($cpu in $details.Processors){if($null -ne $cpu.LogicalProcessors){$m.Cores+=[int]$cpu.LogicalProcessors}} }
    if(@($details.Processors | Where-Object {$null -eq $_.LogicalProcessors -or $_.LogicalProcessors -le 0}).Count){$m.Cores=0}
    $details.Topology=Read-NfbProcessorTopology
    if($details.Topology.Status -eq 'Observed'){
        $details.Processors=@($details.Processors | ForEach-Object {$_.HybridCoreLayout=$details.Topology.HybridCoreLayout;$_.NUMA=$details.Topology.NUMANodes;$_})
    }
    $os=@(Invoke-NfbHardwareQuery Win32_OperatingSystem $watch)
    if ($os.Count) { $m.OS=Get-NfbObservedField $os[0] Caption ''; $m.Build=[int](Get-NfbObservedField $os[0] BuildNumber 0); $details.WindowsEdition=Get-NfbObservedField $os[0] OperatingSystemSKU 'UNKNOWN' }
    $details.Memory=@(foreach($row in @(Invoke-NfbHardwareQuery Win32_PhysicalMemory $watch)) { @{CapacityBytes=(Get-NfbObservedField $row Capacity $null);SpeedMHz=(Get-NfbObservedField $row Speed $null);ConfiguredClockMHz=(Get-NfbObservedField $row ConfiguredClockSpeed $null);DeviceLocator=(Get-NfbObservedField $row DeviceLocator 'UNKNOWN')} })
    $gpus=@(Invoke-NfbHardwareQuery Win32_VideoController $watch)
    $details.Graphics=@(foreach($g in $gpus) { @{Name=(Get-NfbObservedField $g Name 'UNKNOWN');DeviceId=(Get-NfbObservedField $g PNPDeviceID 'UNKNOWN');DriverVersion=(Get-NfbObservedField $g DriverVersion 'UNKNOWN');Role='UNKNOWN';DedicatedMemoryBytes=$null;HagsSupport='UNKNOWN'} })
    $m.GPU=(@($gpus | ForEach-Object {Get-NfbObservedField $_ Name ''} | Where-Object {$_ -and $_ -notmatch 'Basic Display|Hyper-V'} | Select-Object -Unique) -join ' / ')
    $details.Storage=@(foreach($d in @(Invoke-NfbHardwareQuery MSFT_PhysicalDisk $watch 'root\Microsoft\Windows\Storage')) {
        $bus=Get-NfbObservedField $d BusType 0; $media=Get-NfbObservedField $d MediaType 0; $type='Unknown';$interface='UNKNOWN'
        if ($bus -eq 17) {$type='NVMe';$interface='NVMe'} elseif($media -eq 4){$type='SSD'} elseif($media -eq 3){$type='HDD'}
        if($bus -eq 11){$interface='SATA'}
        @{Name=(Get-NfbObservedField $d FriendlyName 'UNKNOWN');DeviceId=(Get-NfbObservedField $d DeviceId 'UNKNOWN');Type=$type;Interface=$interface;CapacityBytes=(Get-NfbObservedField $d Size $null);Health=(Get-NfbObservedField $d HealthStatus $null)}
    })
    $types=@($details.Storage | ForEach-Object Type | Select-Object -Unique)
    if($types.Count -eq 1){$m.StorageType=$types[0]} elseif($types.Count -gt 1){$m.StorageType='Mixed'}
    if($types.Count -and $types -notcontains 'Unknown'){$m.HasSSD=($types -contains 'SSD' -or $types -contains 'NVMe')}
    $drive=$env:SystemDrive;if(-not $drive){$drive='C:'}
    $ld=@(Invoke-NfbHardwareQuery Win32_LogicalDisk $watch 'root\cimv2' "DeviceID='$drive'")
    if($ld.Count){$m.StorageFree=[int][Math]::Round((Get-NfbObservedField $ld[0] FreeSpace 0)/1GB);$m.StorageTotal=[int][Math]::Round((Get-NfbObservedField $ld[0] Size 0)/1GB)}
    $batteries=@(Invoke-NfbHardwareQuery Win32_Battery $watch)
    $chassis=@(foreach($e in @(Invoke-NfbHardwareQuery Win32_SystemEnclosure $watch)){Get-NfbObservedField $e ChassisTypes @()})
    $mobile=@($chassis | Where-Object {$_ -in @(8,9,10,14,30,31,32)}).Count -gt 0
    $desktop=@($chassis | Where-Object {$_ -in @(3,4,5,6,7,15,16)}).Count -gt 0
    if(($batteries.Count -or $mobile) -and -not $desktop){$m.DeviceType='Laptop';$m.IsLaptop=$true}
    elseif($desktop -and -not $mobile -and -not $batteries.Count){$m.DeviceType='Desktop';$m.IsLaptop=$false}
    $plans=@(Invoke-NfbHardwareQuery Win32_PowerPlan $watch 'root\cimv2\power')
    $details.PowerSchemes=@(foreach($p in $plans){@{Name=(Get-NfbObservedField $p ElementName 'UNKNOWN');Id=(Get-NfbObservedField $p InstanceID 'UNKNOWN');Active=(Get-NfbObservedField $p IsActive $null)}})
    $activePlans=@($details.PowerSchemes | Where-Object {$_.Active -eq $true})
    if($activePlans.Count -eq 1){$m.PowerPlan=$activePlans[0].Name;$details.ActivePowerPlanId=$activePlans[0].Id}
    if($watch.Elapsed.TotalSeconds -lt 15){$details.SystemPowerStatus=Read-NfbSystemPowerStatus}
    $details.Network=@(foreach($n in @(Invoke-NfbHardwareQuery Win32_NetworkAdapter $watch 'root\cimv2' 'PhysicalAdapter=True')) { @{Name=(Get-NfbObservedField $n Name 'UNKNOWN');DeviceId=(Get-NfbObservedField $n PNPDeviceID 'UNKNOWN');Connected=(Get-NfbObservedField $n NetConnectionStatus $null);SpeedBitsPerSecond=(Get-NfbObservedField $n Speed $null);DriverCapabilities='UNKNOWN'} })
    $m.NetworkAdapters=@($details.Network | Where-Object {$_.Connected -eq 2} | ForEach-Object Name)
    $details.Drivers=@(foreach($d in @(Invoke-NfbHardwareQuery Win32_PnPSignedDriver $watch 'root\cimv2' "DeviceClass='DISPLAY' OR DeviceClass='NET' OR DeviceClass='SCSIADAPTER'")){@{DeviceId=(Get-NfbObservedField $d DeviceID 'UNKNOWN');Version=(Get-NfbObservedField $d DriverVersion 'UNKNOWN');Provider=(Get-NfbObservedField $d DriverProviderName 'UNKNOWN');Signed=(Get-NfbObservedField $d IsSigned $null)}})
    $details.MemoryDiagnostics=Get-NfbMemoryDiagnostics $watch $details.TotalPhysicalMemoryBytes
    $details.StorageDiagnostics=Get-NfbStorageDiagnostics $watch
    $watch.Stop()
    return @{Schema='nfb-hardware-v1';Machine=$m;Details=$details;DurationMilliseconds=$watch.Elapsed.TotalMilliseconds;CollectedUtc=[DateTime]::UtcNow.ToString('o');Scope='Read-only CIM observations; unknown capabilities do not establish compatibility';BudgetExhausted=($watch.Elapsed.TotalSeconds -ge 15);MaximumRowsPerProvider=128;ProviderTimeoutSeconds=2;AggregateQueryBudgetSeconds=15;CancellationRequestSeconds=20;Completeness='Bounded observations, not an exhaustive device inventory'}
}

function ConvertFrom-NfbCpuSetBuffer { param([byte[]]$Bytes,[uint32]$ReturnedLength)
    if($null -eq $Bytes -or $ReturnedLength -gt 1048576 -or $ReturnedLength -gt $Bytes.Length){throw 'CPU-set buffer length is invalid or exceeds its bound.'}
    $offset=0;$rows=New-Object 'Collections.Generic.List[object]'
    while($offset -lt $ReturnedLength){
        if(($ReturnedLength-$offset) -lt 8){throw 'Truncated CPU-set record header.'}
        $size=[BitConverter]::ToUInt32($Bytes,$offset);$type=[BitConverter]::ToUInt32($Bytes,$offset+4)
        if($size -lt 8 -or $size -gt ($ReturnedLength-$offset)){throw 'Malformed CPU-set record size.'}
        if($type -eq 0){
            if($size -lt 32){throw 'CPU-set information record is truncated.'}
            $rows.Add(@{Group=[BitConverter]::ToUInt16($Bytes,$offset+12);LogicalProcessorIndex=$Bytes[$offset+14];CoreIndex=$Bytes[$offset+15];NumaNodeIndex=$Bytes[$offset+17];EfficiencyClass=$Bytes[$offset+18]})
            if($rows.Count -gt 4096){throw 'CPU-set count exceeds its bound.'}
        }
        $offset += [int]$size
    }
    if($offset -ne $ReturnedLength){throw 'CPU-set records do not cover the returned buffer.'}
    if($rows.Count -eq 0){return @{Status='UNKNOWN';Source='GetSystemCpuSetInformation';HybridCoreLayout='UNKNOWN';NUMANodes='UNKNOWN';EfficiencyClasses=@();ProcessorGroups=@()}}
    $classes=@($rows | ForEach-Object EfficiencyClass | Sort-Object -Unique)
    $nodes=@($rows | ForEach-Object {('{0}:{1}' -f $_.Group,$_.NumaNodeIndex)} | Sort-Object -Unique)
    $groups=@($rows | ForEach-Object Group | Sort-Object -Unique)
    $hybrid='NoEfficiencyClassVariationObserved';if($classes.Count -gt 1){$hybrid='HeterogeneousEfficiencyClassesObserved'}
    return @{Status='Observed';Source='GetSystemCpuSetInformation';HybridCoreLayout=$hybrid;NUMANodes=$nodes.Count;EfficiencyClasses=$classes;ProcessorGroups=$groups;LogicalCpuSetCount=$rows.Count;Evidence=$rows.ToArray()}
}

function Read-NfbProcessorTopology {
    try{
        if(-not ('NfbCpuSetApi' -as [type])){
            $name=New-Object Reflection.AssemblyName('Nfb.CpuSet')
            if($PSVersionTable.PSVersion.Major -le 5){$assembly=[AppDomain]::CurrentDomain.DefineDynamicAssembly($name,[Reflection.Emit.AssemblyBuilderAccess]::Run)}else{$assembly=[Reflection.Emit.AssemblyBuilder]::DefineDynamicAssembly($name,[Reflection.Emit.AssemblyBuilderAccess]::Run)}
            $type=$assembly.DefineDynamicModule('Nfb.CpuSet').DefineType('NfbCpuSetApi',[Reflection.TypeAttributes]'Public, Abstract, Sealed')
            $method=$type.DefinePInvokeMethod('GetSystemCpuSetInformation',(Join-Path ([Environment]::GetFolderPath([Environment+SpecialFolder]::System)) 'kernel32.dll'),'GetSystemCpuSetInformation',[Reflection.MethodAttributes]'Public, Static, PinvokeImpl',[Reflection.CallingConventions]::Standard,[bool],[type[]]@([IntPtr],[uint32],[uint32].MakeByRefType(),[IntPtr],[uint32]),[Runtime.InteropServices.CallingConvention]::Winapi,[Runtime.InteropServices.CharSet]::Unicode)
            $method.SetImplementationFlags([Reflection.MethodImplAttributes]::PreserveSig);$null=$type.CreateType()
        }
        [uint32]$required=0;$ok=[NfbCpuSetApi]::GetSystemCpuSetInformation([IntPtr]::Zero,0,[ref]$required,[IntPtr]::Zero,0)
        if($required -eq 0 -or $required -gt 1048576){return @{Status='UNKNOWN';Source='GetSystemCpuSetInformation';HybridCoreLayout='UNKNOWN';NUMANodes='UNKNOWN';EfficiencyClasses=@();ProcessorGroups=@()}}
        $pointer=[Runtime.InteropServices.Marshal]::AllocHGlobal([int]$required)
        try{
            [uint32]$returned=0
            if(-not [NfbCpuSetApi]::GetSystemCpuSetInformation($pointer,$required,[ref]$returned,[IntPtr]::Zero,0) -or $returned -eq 0 -or $returned -gt $required){throw 'CPU-set topology query failed or returned inconsistent bounds.'}
            $bytes=New-Object byte[] ([int]$returned);[Runtime.InteropServices.Marshal]::Copy($pointer,$bytes,0,[int]$returned)
            return ConvertFrom-NfbCpuSetBuffer $bytes $returned
        }finally{[Runtime.InteropServices.Marshal]::FreeHGlobal($pointer)}
    }catch{return @{Status='UNKNOWN';Source='GetSystemCpuSetInformation';HybridCoreLayout='UNKNOWN';NUMANodes='UNKNOWN';EfficiencyClasses=@();ProcessorGroups=@();Reason='CPU-set topology is unavailable or malformed.'}}
}

$script:NfbScanWorker=$null
function Start-NfbHardwareScan {
    if ($script:NfbScanWorker) { return $false }
    $iss=[Management.Automation.Runspaces.InitialSessionState]::CreateDefault()
    foreach($name in @('Get-NfbObservedField','Invoke-NfbHardwareQuery','New-NfbUnknownHardwareSnapshot','Get-NfbHardwareSnapshot','Get-NfbNonnegativeObservation','Get-NfbMemoryDiagnostics','Get-NfbStorageDiagnostics','Get-NfbDiskResponse','Read-NfbTrimNotifications','ConvertFrom-NfbTrimOutput','Read-NfbSystemPowerStatus','ConvertFrom-NfbSystemPowerStatus','Read-NfbProcessorTopology','ConvertFrom-NfbCpuSetBuffer')) {
        $iss.Commands.Add((New-Object Management.Automation.Runspaces.SessionStateFunctionEntry($name,(Get-Command $name -CommandType Function).Definition)))
    }
    $ps=[Management.Automation.PowerShell]::Create($iss)
    try {
        $null=$ps.AddCommand('Get-NfbHardwareSnapshot')
        $script:NfbScanWorker=@{PowerShell=$ps;Handle=$ps.BeginInvoke();Watch=[Diagnostics.Stopwatch]::StartNew();StopHandle=$null;Cancelled=$false}
        return $true
    } catch { $ps.Dispose();throw }
}

function Get-NfbNonnegativeObservation { param($Row,[string]$Field)
    $v=Get-NfbObservedField $Row $Field $null
    if($null -eq $v -or $v -is [string] -or $v -is [bool]){return $null}
    try{$n=[double]$v;if([double]::IsNaN($n) -or [double]::IsInfinity($n) -or $n -lt 0){return $null};return $n}catch{return $null}
}
function ConvertFrom-NfbSystemPowerStatus { param([byte[]]$Bytes)
    $result=@{Source='UNKNOWN';BatteryPercent=$null}
    if($Bytes.Count -ne 12){return $result}
    if($Bytes[0] -eq 1){$result.Source='AC'}elseif($Bytes[0] -eq 0){$result.Source='DC'}
    if($Bytes[1] -ne 255 -and -not ($Bytes[1] -band 128) -and $Bytes[2] -le 100){$result.BatteryPercent=[int]$Bytes[2]}
    return $result
}
function Read-NfbSystemPowerStatus {
    $pointer=[IntPtr]::Zero
    try{
        if(-not ('NfbPowerStatusApi' -as [type])){
            $name=New-Object Reflection.AssemblyName('Nfb.PowerStatus')
            if($PSVersionTable.PSVersion.Major -le 5){$a=[AppDomain]::CurrentDomain.DefineDynamicAssembly($name,[Reflection.Emit.AssemblyBuilderAccess]::Run)}else{$a=[Reflection.Emit.AssemblyBuilder]::DefineDynamicAssembly($name,[Reflection.Emit.AssemblyBuilderAccess]::Run)}
            $t=$a.DefineDynamicModule('Nfb.PowerStatus').DefineType('NfbPowerStatusApi',[Reflection.TypeAttributes]'Public, Abstract, Sealed')
            $method=$t.DefinePInvokeMethod('GetSystemPowerStatus',(Join-Path ([Environment]::GetFolderPath([Environment+SpecialFolder]::System)) 'kernel32.dll'),'GetSystemPowerStatus',[Reflection.MethodAttributes]'Public, Static, PinvokeImpl',[Reflection.CallingConventions]::Standard,[bool],[type[]]@([IntPtr]),[Runtime.InteropServices.CallingConvention]::Winapi,[Runtime.InteropServices.CharSet]::Unicode)
            $method.SetImplementationFlags([Reflection.MethodImplAttributes]::PreserveSig);$null=$t.CreateType()
        }
        $pointer=[Runtime.InteropServices.Marshal]::AllocHGlobal(12)
        if(-not [NfbPowerStatusApi]::GetSystemPowerStatus($pointer)){throw 'Power source unavailable.'}
        $bytes=New-Object byte[] 12;[Runtime.InteropServices.Marshal]::Copy($pointer,$bytes,0,12)
        return ConvertFrom-NfbSystemPowerStatus $bytes
    }catch{return @{Source='UNKNOWN';BatteryPercent=$null}}finally{if($pointer -ne [IntPtr]::Zero){[Runtime.InteropServices.Marshal]::FreeHGlobal($pointer)}}
}
function Get-NfbMemoryDiagnostics { param([Diagnostics.Stopwatch]$Watch,$PhysicalBytes)
    $d=(New-NfbUnknownHardwareSnapshot).Details.MemoryDiagnostics
    $rows=@(Invoke-NfbHardwareQuery Win32_PerfFormattedData_PerfOS_Memory $Watch)
    if($rows.Count -eq 1){
        $r=$rows[0];$mb=Get-NfbNonnegativeObservation $r AvailableMBytes
        if($null -ne $mb){$d.AvailableBytes=$mb*1MB}
        $d.CommittedBytes=Get-NfbNonnegativeObservation $r CommittedBytes;$d.CommitLimitBytes=Get-NfbNonnegativeObservation $r CommitLimit
        if($PhysicalBytes -gt 0 -and $null -ne $d.AvailableBytes -and $d.AvailableBytes -le $PhysicalBytes){$d.PhysicalUsedPercent=100*(1-$d.AvailableBytes/$PhysicalBytes)}
        if($d.CommitLimitBytes -gt 0 -and $null -ne $d.CommittedBytes -and $d.CommittedBytes -le $d.CommitLimitBytes){$d.CommitUsedPercent=100*$d.CommittedBytes/$d.CommitLimitBytes}
        $d.PagesInputPerSecond=Get-NfbNonnegativeObservation $r PagesInputPersec;$d.PagesOutputPerSecond=Get-NfbNonnegativeObservation $r PagesOutputPersec;$d.HardFaultDiskReadsPerSecond=Get-NfbNonnegativeObservation $r PageReadsPersec
        $d.Status='ObservedProviderFields';$d['Interpretation']='Page reads and pages input are hard-fault disk activity proxies, including mapped files; not exact hard-fault or pagefile-only counts. One snapshot does not establish sustained memory pressure.'
    }
    $d.PageFiles=@(foreach($p in @(Invoke-NfbHardwareQuery Win32_PageFileUsage $Watch)){@{Name=(Get-NfbObservedField $p Name 'UNKNOWN');AllocatedMegabytes=(Get-NfbNonnegativeObservation $p AllocatedBaseSize);CurrentMegabytes=(Get-NfbNonnegativeObservation $p CurrentUsage);PeakMegabytes=(Get-NfbNonnegativeObservation $p PeakUsage)}})
    if($Watch.Elapsed.TotalSeconds -lt 15){
        try{$agent=Invoke-CimMethod -Namespace 'root\Microsoft\Windows\PS_MMAgent' -ClassName PS_MMAgent -MethodName Get -OperationTimeoutSec 2 -ErrorAction Stop
            $v=Get-NfbObservedField $agent.CmdletOutput MemoryCompression $null
            if($agent.ReturnValue -eq 0 -and $v -is [bool]){$d.Compression=$v}
        }catch{}
    }
    return $d
}
function ConvertFrom-NfbTrimOutput { param([string]$Output)
    $d=@{NTFS='UNKNOWN';ReFS='UNKNOWN';DeviceTrimSupport='UNKNOWN'}
    foreach($fs in @('NTFS','ReFS')){
        $matches=@([regex]::Matches($Output,'(?im)^\s*'+$fs+'\s+DisableDeleteNotify\s*=\s*([01])\b'))
        if($matches.Count -eq 1){$d[$fs]=$(if($matches[0].Groups[1].Value -eq '0'){'Enabled'}else{'Disabled'})}
    };return $d
}
function Read-NfbTrimNotifications {
    $p=New-Object Diagnostics.Process
    try{
        $p.StartInfo.FileName=Join-Path ([Environment]::GetFolderPath([Environment+SpecialFolder]::System)) 'fsutil.exe';$p.StartInfo.Arguments='behavior query DisableDeleteNotify'
        $p.StartInfo.UseShellExecute=$false;$p.StartInfo.CreateNoWindow=$true;$p.StartInfo.RedirectStandardOutput=$true;$p.StartInfo.RedirectStandardError=$true
        $null=$p.Start();$text=$p.StandardOutput.ReadToEndAsync();$err=$p.StandardError.ReadToEndAsync()
        if(-not $p.WaitForExit(2000)){$p.Kill();throw 'TRIM notification query timed out.'};$p.WaitForExit()
        if($p.ExitCode -ne 0){throw 'TRIM notification query unavailable.'};$s=$text.GetAwaiter().GetResult();$null=$err.GetAwaiter().GetResult()
        if($s.Length -gt 8192){throw 'Unexpected TRIM notification output.'};return ConvertFrom-NfbTrimOutput $s
    }catch{return @{NTFS='UNKNOWN';ReFS='UNKNOWN';DeviceTrimSupport='UNKNOWN'}}finally{$p.Dispose()}
}
function Get-NfbDiskResponse { param($Before,$After,[ValidateSet('Read','Write')][string]$Operation)
    $name=Get-NfbObservedField $Before Name $null
    if([string]::IsNullOrWhiteSpace($name) -or $name -eq 'UNKNOWN' -or $name -cne (Get-NfbObservedField $After Name $null)){return $null}
    $f=Get-NfbNonnegativeObservation $After Frequency_PerfTime;$f0=Get-NfbNonnegativeObservation $Before Frequency_PerfTime
    $time0=Get-NfbNonnegativeObservation $Before Timestamp_PerfTime;$time1=Get-NfbNonnegativeObservation $After Timestamp_PerfTime
    $n0=Get-NfbNonnegativeObservation $Before ('AvgDisksecPer'+$Operation);$n1=Get-NfbNonnegativeObservation $After ('AvgDisksecPer'+$Operation)
    $b0=Get-NfbNonnegativeObservation $Before ('AvgDisksecPer'+$Operation+'_Base');$b1=Get-NfbNonnegativeObservation $After ('AvgDisksecPer'+$Operation+'_Base')
    if($null -eq $n0 -or $null -eq $n1 -or $null -eq $b0 -or $null -eq $b1 -or $null -eq $time0 -or $null -eq $time1 -or $time1 -le $time0 -or $f -le 0 -or $f -ne $f0 -or $n1 -lt $n0 -or $b1 -le $b0){return $null}
    return 1000*($n1-$n0)/$f/($b1-$b0)
}
function Get-NfbStorageDiagnostics { param([Diagnostics.Stopwatch]$Watch)
    $d=(New-NfbUnknownHardwareSnapshot).Details.StorageDiagnostics
    $d.Volumes=@(foreach($v in @(Invoke-NfbHardwareQuery Win32_LogicalDisk $Watch 'root\cimv2' 'DriveType=3')){@{Name=(Get-NfbObservedField $v DeviceID 'UNKNOWN');FileSystem=(Get-NfbObservedField $v FileSystem 'UNKNOWN');FreeBytes=(Get-NfbNonnegativeObservation $v FreeSpace);TotalBytes=(Get-NfbNonnegativeObservation $v Size);PhysicalDeviceMapping='UNKNOWN'}})
    $tasks=@(Invoke-NfbHardwareQuery MSFT_ScheduledTask $Watch 'root\Microsoft\Windows\TaskScheduler' "TaskName='ScheduledDefrag' AND TaskPath='\\Microsoft\\Windows\\Defrag\\'")
    if($tasks.Count -eq 1){$enabled=Get-NfbObservedField (Get-NfbObservedField $tasks[0] Settings $null) Enabled $null;if($enabled -is [bool]){$d.Maintenance=@{Enabled=$enabled;State=(Get-NfbObservedField $tasks[0] State $null);LastSuccessfulRetrim='UNKNOWN'}}}
    if($Watch.Elapsed.TotalSeconds -lt 13){$d.DeleteNotifications=Read-NfbTrimNotifications}
    $before=@(Invoke-NfbHardwareQuery Win32_PerfRawData_PerfDisk_PhysicalDisk $Watch)
    if($before.Count -and $Watch.Elapsed.TotalSeconds -lt 14){
        Start-Sleep -Milliseconds 250
        $after=@(Invoke-NfbHardwareQuery Win32_PerfRawData_PerfDisk_PhysicalDisk $Watch)
        $d.Responses=@(foreach($r in $after){$name=Get-NfbObservedField $r Name 'UNKNOWN';$old=@($before | Where-Object {(Get-NfbObservedField $_ Name 'UNKNOWN') -ceq $name});if($old.Count -eq 1){@{Name=$name;ReadMilliseconds=(Get-NfbDiskResponse $old[0] $r Read);WriteMilliseconds=(Get-NfbDiskResponse $old[0] $r Write);Scope='Two passive counter snapshots, no generated workload; reset/wrap/idle/invalid counters UNKNOWN'}}})
    }
    if($d.Volumes.Count -or $d.Responses.Count){$d.Status='PartialObservations'}
    $d['Interpretation']='Delete notifications do not prove per-device TRIM support or retrim success. Preserve maintenance, caching and NVMe power management.'
    return $d
}

function Compare-NfbQualificationMeasurements { param([ValidateSet('Power','Responsiveness','Memory','Storage')][string]$Class,[Collections.IDictionary]$Baseline,[Collections.IDictionary]$After,[bool]$FunctionalityPassed)
    $required=@{Power=@('CpuWorkloadMilliseconds','PowerWatts','TemperatureCelsius');Responsiveness=@('UiDispatchMilliseconds','ApplicationLaunchMilliseconds');Memory=@('ApplicationLaunchMilliseconds','CommitBytes','HardFaultDiskReadsPerSecond');Storage=@('StorageMilliseconds','CpuMilliseconds')}
    $results=@{};$status='Inconclusive'
    foreach($metric in $required[$Class]){
        if(-not $Baseline.Contains($metric) -or -not $After.Contains($metric)){return @{Status='Inconclusive';Reason='Required paired metric is missing.';PerformanceVerified=$false;ProductionQualified=$false}}
        if($Baseline[$metric].Metric -cne $metric -or $After[$metric].Metric -cne $metric){throw 'Qualification metric key does not match samples.'}
        $results[$metric]=Compare-NfbMeasurement $Baseline[$metric] $After[$metric]
    }
    if(-not $FunctionalityPassed -or @($results.Values | Where-Object Status -eq Regression).Count){$status='RejectedRegression'}
    elseif(-not @($results.Values | Where-Object Status -eq Inconclusive).Count -and @($results.Values | Where-Object Status -eq ImprovementCandidate).Count){$status='ReviewCandidate'}
    # Thermal/power safety ceilings, battery, soak, real restoration and independent
    # repeatability are separate mandatory qualification; samples alone cannot pass.
    return @{Status=$status;Comparisons=$results;PerformanceVerified=$false;ProductionQualified=$false;Reason='Review only: retain raw repeated paired samples; reject functionality/regressions and qualify safety ceilings, battery, restoration and independent repeatability separately.'}
}

function Stop-NfbHardwareScan {
    $w=$script:NfbScanWorker
    if($w -and -not $w.Cancelled){$w.Cancelled=$true;$w.StopHandle=$w.PowerShell.BeginStop($null,$null)}
}

function Receive-NfbHardwareScan {
    $w=$script:NfbScanWorker
    if(-not $w){return @{Status='Idle'}}
    if($w.Watch.Elapsed.TotalSeconds -ge 20){Stop-NfbHardwareScan}
    if(-not $w.Handle.IsCompleted -or ($w.StopHandle -and -not $w.StopHandle.IsCompleted)){return @{Status='Pending';Cancelling=$w.Cancelled}}
    try {
        if($w.Cancelled){if($w.StopHandle){$w.PowerShell.EndStop($w.StopHandle)};return @{Status='Cancelled';Message='Scan cancelled or exceeded its deadline; no partial snapshot adopted.'}}
        $data=@($w.PowerShell.EndInvoke($w.Handle))
        if($w.PowerShell.HadErrors -or $data.Count -ne 1 -or $data[0].Schema -cne 'nfb-hardware-v1'){throw 'Invalid or failed detached hardware result.'}
        return @{Status='Completed';Snapshot=$data[0]}
    } catch {return @{Status='Failed';Message=$_.Exception.Message}}
    finally {$w.PowerShell.Dispose();$script:NfbScanWorker=$null}
}

function Invoke-SystemScan { param($Snapshot)
    if(-not $Snapshot){$Snapshot=Get-NfbHardwareSnapshot}
    $m=$script:State.Machine
    foreach($key in $Snapshot.Machine.Keys){$m[$key]=$Snapshot.Machine[$key]}
    $script:State.Runtime['HardwareSnapshot']=$Snapshot
    $script:TotalRamMB=0

    # Workload profile heuristic
    $prof = 'Office'
    if ($m.RAM -gt 0 -and $m.RAM -le 8) { $prof = 'LowEnd' }
    if ($m.DeviceType -eq 'Desktop' -and $m.VRAM -ge 4) { $prof = 'Gaming' }
    if ($m.RAM -ge 32) { $prof = 'Workstation' }
    $m.Profile = $prof

    # Compatibility + recommendation pass
    foreach ($cat in $script:TweakCatalog.Keys) {
        foreach ($t in $script:TweakCatalog[$cat]) {
            $incomp = -not (Get-NfbEligibility $t.Name).Eligible
            if ($t.Contains('DeviceType') -and $t.DeviceType -and $t.DeviceType -ne $m.DeviceType) { $incomp = $true }
            if ($t.Contains('StorageType') -and $t.StorageType -and $m.StorageType -ne 'Unknown' -and $t.StorageType -ne $m.StorageType) { $incomp = $true }
            if ($t.Contains('MinimumRAM') -and $t.MinimumRAM -and $m.RAM -gt 0 -and $m.RAM -lt $t.MinimumRAM) { $incomp = $true }
            if ($t.Contains('SupportedWindowsBuilds') -and $t.SupportedWindowsBuilds) {
                $b = [int]$m.Build
                $lo = [int](($t.SupportedWindowsBuilds | Measure-Object -Minimum).Minimum)
                $hi = [int](($t.SupportedWindowsBuilds | Measure-Object -Maximum).Maximum)
                if ($b -lt $lo -or $b -gt $hi) { $incomp = $true }
            }
            $t['Incompatible'] = $incomp
            $isRec = ([bool]$t['Default'])
            if ($t.Contains('RecommendedFor') -and @($t.RecommendedFor) -contains $prof) { $isRec = $true }
            if ($incomp) { $isRec = $false }
            $t['Recommended'] = $isRec
        }
    }

    $script:State.Gui.SystemLoaded = $true
    $bytes=Get-NfbObservedField $Snapshot.Details TotalPhysicalMemoryBytes $null
    if($bytes -gt 0){$script:TotalRamMB=[int][Math]::Round($bytes/1MB)}
    Push-Activity 'Scan' "Scan complete - profile: $prof, $($m.RAM) GB RAM" ''
    Write-Log "Scan complete - profile: $prof, RAM: $($m.RAM) GB, Storage: $($m.StorageType)" 'OK' 'Scan'
    return @{ Profile = $prof; RAM = $m.RAM; Cores = $m.Cores; Storage = $m.StorageType; Device = $m.DeviceType }
}

#endregion

#region --- Tool downloads ---

function Invoke-ToolDownload {
    param([string]$Name, [string[]]$Urls, [string]$OutFile, [switch]$Run, [string]$Website)
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    $dir = $script:State.Paths.ToolsPath
    if (-not (Test-Path $dir)) { New-Item -Path $dir -ItemType Directory -Force | Out-Null }
    $out = Join-Path $dir $OutFile
    $ok = $false
    foreach ($u in @($Urls)) {
        try {
            Invoke-WebRequest -Uri $u -OutFile $out -UseBasicParsing -TimeoutSec 90 -ErrorAction Stop
            if ((Get-Item $out).Length -gt 10KB) { $ok = $true; break }
        } catch { Write-Log "Download source failed ($u): $($_.Exception.Message)" 'WARN' 'Download' }
    }
    if (-not $ok) {
        if ($Website) { try { Start-Process $Website | Out-Null } catch { } }
        throw "$Name download failed - official page opened in browser. Download manually to: $dir"
    }
    if ($Run) { Start-Process -FilePath $out | Out-Null }
    return $out
}

function Tweak-DownloadOoShutUp {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    $out = Invoke-ToolDownload -Name 'O&O ShutUp10++' -Urls @('https://dl5.oo-software.com/files/ooshutup10/OOSU10.exe') -OutFile 'OOSU10.exe' -Run -Website 'https://www.oo-software.com/en/shutup10'
    "O&O ShutUp10++ downloaded to $out and launched"
}

function Tweak-DownloadWpd {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    $dir = $script:State.Paths.ToolsPath
    $zip = Join-Path $dir 'WPD.zip'
    $out = Invoke-ToolDownload -Name 'WPD' -Urls @('https://wpd.app/get/latest', 'https://github.com/wpd-wpd/wpd/releases/latest/download/WPD.zip') -OutFile 'WPD.zip' -Website 'https://wpd.app'
    if ((Get-Item $out).Length -gt 10KB) {
        try {
            $dest = Join-Path $dir 'WPD'
            if (Test-Path $dest) { Remove-Item $dest -Recurse -Force -ErrorAction SilentlyContinue }
            Expand-Archive -Path $zip -DestinationPath $dest -Force -ErrorAction Stop
            $exe = Get-ChildItem $dest -Filter 'WPD.exe' -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($exe) { Start-Process -FilePath $exe.FullName | Out-Null; return "WPD extracted and launched: $($exe.FullName)" }
        } catch { Write-Log "WPD extract failed: $($_.Exception.Message)" 'WARN' 'Download' }
    }
    return "WPD downloaded to $out"
}

#endregion

#region --- Tweak handlers (Privacy & Telemetry) ---

function Tweak-DisableXbox {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    $n = 0
    foreach ($svc in @('XblGameSave', 'XboxNetApiSvc', 'XboxGipSvc')) { if (Set-ServiceStartupEx -Name $svc -StartupType 'Disabled') { $n++ } }
    "Disabled $n Xbox service(s)"
}

function Tweak-RemoveXbox {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    $removed = 0
    $patterns = @('Microsoft.XboxApp', 'Microsoft.XboxGameOverlay', 'Microsoft.XboxGamingOverlay', 'Microsoft.XboxIdentityProvider', 'Microsoft.XboxSpeechToTextOverlay', 'Microsoft.Xbox.TCUI')
    foreach ($p in $patterns) {
        $pkgs = @(Get-AppxPackage -AllUsers -Name $p -ErrorAction SilentlyContinue)
        foreach ($pkg in $pkgs) {
            try { Remove-AppxPackage -Package $pkg.PackageFullName -AllUsers -ErrorAction Stop; $removed++ }
            catch {
                try { Remove-AppxPackage -Package $pkg.PackageFullName -ErrorAction Stop; $removed++ }
                catch { Write-Log "Could not remove $($pkg.Name)" 'WARN' 'Tweak' }
            }
        }
    }
    try {
        $prov = @(Get-AppxProvisionedPackage -Online -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -like 'Microsoft.Xbox*' })
        foreach ($pp in $prov) { try { Remove-AppxProvisionedPackage -Online -PackageName $pp.PackageName -ErrorAction Stop | Out-Null; $removed++ } catch { } }
    } catch { }
    "Removed $removed Xbox package(s)"
}

function Tweak-DisableErrorReporting {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    Set-RegValueEx -Root 'HKLM' -Sub 'SOFTWARE\Microsoft\Windows\Windows Error Reporting' -Name 'Disabled' -Value 1 -Kind DWord
    'Windows Error Reporting disabled'
}

function Tweak-DisableEdgePrelaunch {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    Set-RegValueEx -Root 'HKLM' -Sub 'SOFTWARE\Policies\Microsoft\Edge' -Name 'StartupBoostEnabled' -Value 0 -Kind DWord
    Set-RegValueEx -Root 'HKLM' -Sub 'SOFTWARE\Policies\Microsoft\Edge' -Name 'BackgroundModeEnabled' -Value 0 -Kind DWord
    'Edge startup boost and background mode disabled'
}

function Tweak-DisableLockScreen {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    Set-RegValueEx -Root 'HKLM' -Sub 'SOFTWARE\Policies\Microsoft\Windows\Personalization' -Name 'NoLockScreen' -Value 1 -Kind DWord
    'Lock screen disabled (straight to login)'
}

function Tweak-DisableNotifications {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    Set-RegValueEx -Root 'HKCU' -Sub 'Software\Policies\Microsoft\Windows\Explorer' -Name 'DisableNotificationCenter' -Value 1 -Kind DWord
    Set-RegValueEx -Root 'HKCU' -Sub 'Software\Microsoft\Windows\CurrentVersion\PushNotifications' -Name 'ToastEnabled' -Value 0 -Kind DWord
    'Toast notifications and Action Center disabled'
}

function Tweak-DisableStoreAutoUpdate {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    Set-RegValueEx -Root 'HKLM' -Sub 'SOFTWARE\Policies\Microsoft\WindowsStore' -Name 'AutoDownload' -Value 2 -Kind DWord
    'Microsoft Store auto-update disabled'
}

function Tweak-DisableWin11ContextMenu {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    Set-RegValueEx -Root 'HKCU' -Sub 'Software\Classes\CLSID\{86ca1aa0-34aa-4e8b-a509-50c905bae2a2}\InprocServer32' -Name '' -Value '' -Kind String
    'Classic (Windows 10) context menu restored - restart Explorer to apply'
}

function Tweak-DisableStartMenuWebSearch {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    Set-RegValueEx -Root 'HKCU' -Sub 'Software\Policies\Microsoft\Windows\Explorer' -Name 'DisableSearchBoxSuggestions' -Value 1 -Kind DWord
    'Start Menu web search disabled'
}

function Tweak-DisableStoreBackgroundDownloads {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    Set-RegValueEx -Root 'HKLM' -Sub 'SOFTWARE\Policies\Microsoft\Windows\DeliveryOptimization' -Name 'DODownloadMode' -Value 0 -Kind DWord
    Set-RegValueEx -Root 'HKCU' -Sub 'Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager' -Name 'PreInstalledAppsEnabled' -Value 0 -Kind DWord
    Set-RegValueEx -Root 'HKCU' -Sub 'Software\Microsoft\Windows\CurrentVersion\ContentDeliveryManager' -Name 'SilentInstalledAppsEnabled' -Value 0 -Kind DWord
    'Store background downloads and silent app installs disabled'
}

function Tweak-DisableCortana {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    Set-RegValueEx -Root 'HKLM' -Sub 'SOFTWARE\Policies\Microsoft\Windows\Windows Search' -Name 'AllowCortana' -Value 0 -Kind DWord
    'Cortana disabled via policy'
}

function Tweak-DisableWidgets {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    Set-RegValueEx -Root 'HKLM' -Sub 'SOFTWARE\Policies\Microsoft\Dsh' -Name 'AllowNewsAndInterests' -Value 0 -Kind DWord
    'Windows Widgets (news and interests) disabled'
}

function Tweak-DisableCopilot {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    Set-RegValueEx -Root 'HKCU' -Sub 'Software\Policies\Microsoft\Windows\WindowsCopilot' -Name 'TurnOffWindowsCopilot' -Value 1 -Kind DWord
    Set-RegValueEx -Root 'HKLM' -Sub 'SOFTWARE\Policies\Microsoft\Windows\WindowsCopilot' -Name 'TurnOffWindowsCopilot' -Value 1 -Kind DWord
    'Windows Copilot disabled via policy'
}

function Tweak-DisablePhoneLink {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    Remove-RegValueEx -Root 'HKCU' -Sub 'Software\Microsoft\Windows\CurrentVersion\Run' -Name 'PhoneLink'
    Remove-RegValueEx -Root 'HKCU' -Sub 'Software\Microsoft\Windows\CurrentVersion\Run' -Name 'YourPhone'
    'Phone Link autostart entries removed'
}

function Tweak-DisableTeamsAutoStart {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    Remove-RegValueEx -Root 'HKCU' -Sub 'Software\Microsoft\Windows\CurrentVersion\Run' -Name 'com.squirrel.Teams.Teams'
    Remove-RegValueEx -Root 'HKCU' -Sub 'Software\Microsoft\Windows\CurrentVersion\Run' -Name 'MSTeams'
    'Microsoft Teams autostart entries removed'
}

function Tweak-DisableOEMTelemetry {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    $svcs = @('SupportAssistAgent', 'Dell SupportAssistAgent', 'DellClientManagementService', 'HPDiags', 'HPSupportSolutionsFrameworkService', 'LdvcSvc', 'LTTSvc', 'LenovoVantageService', 'ASUSService', 'ASUSUpdateService', 'AcerCareCenterService', 'MSICenterService')
    $n = 0
    foreach ($svc in $svcs) { if (Set-ServiceStartupEx -Name $svc -StartupType 'Disabled') { $n++ } }
    "Disabled $n OEM telemetry service(s)"
}

#endregion

#region --- Tweak handlers (Network) ---

function Tweak-SetDns {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    $adapters = @(Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object { $_.Status -eq 'Up' })
    if ($adapters.Count -eq 0) { throw 'No active network adapters found' }
    $idx = @()
    foreach ($a in $adapters) {
        try {
            Set-DnsClientServerAddress -InterfaceIndex $a.ifIndex -ServerAddresses @('1.1.1.1', '1.0.0.1') -ErrorAction Stop
            $idx += $a.ifIndex
        } catch { Write-Log "DNS set failed on $($a.Name): $($_.Exception.Message)" 'WARN' 'Tweak' }
    }
    if ($idx.Count -eq 0) { throw 'Failed to set DNS on any adapter' }
    Add-PendingBackup @{ Kind = 'Dns'; InterfaceIndexes = $idx }
    try { Clear-DnsClientCache -ErrorAction SilentlyContinue } catch { }
    "DNS set to 1.1.1.1 / 1.0.0.1 on $($idx.Count) adapter(s)"
}

function Tweak-NetworkLatency {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    Invoke-Native $script:Const.ExePaths.Netsh @('int','tcp','set','supplemental','Internet','congestionprovider=ctcp') | Out-Null
    Invoke-Native $script:Const.ExePaths.Netsh @('int','tcp','set','global','rss=enabled') | Out-Null
    Invoke-Native $script:Const.ExePaths.Netsh @('int','tcp','set','global','autotuninglevel=normal') | Out-Null
    Add-PendingBackup @{ Kind = 'Cmd'; Undo = @('netsh int tcp set supplemental Internet congestionprovider=cubic') }
    'Network latency tuning applied (CTCP congestion provider, RSS, normal autotuning)'
}

function Tweak-EnableTcpNoDelay {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    $base = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey('SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces', $false)
    if (-not $base) { throw 'Tcpip interfaces key not found' }
    $guids = @($base.GetSubKeyNames())
    $base.Close()
    $count = 0
    foreach ($g in $guids) {
        $sub = "SYSTEM\CurrentControlSet\Services\Tcpip\Parameters\Interfaces\$g"
        Set-RegValueEx -Root 'HKLM' -Sub $sub -Name 'TcpAckFrequency' -Value 1 -Kind DWord
        Set-RegValueEx -Root 'HKLM' -Sub $sub -Name 'TCPNoDelay' -Value 1 -Kind DWord
        $count++
    }
    "Nagle's algorithm disabled (TcpAckFrequency=1, TCPNoDelay=1) on $count interface(s)"
}

function Tweak-DnsCacheOptimize {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    Set-RegValueEx -Root 'HKLM' -Sub 'SYSTEM\CurrentControlSet\Services\Dnscache\Parameters' -Name 'MaxCacheTtl' -Value 300 -Kind DWord
    Set-RegValueEx -Root 'HKLM' -Sub 'SYSTEM\CurrentControlSet\Services\Dnscache\Parameters' -Name 'MaxNegativeCacheTtl' -Value 0 -Kind DWord
    'DNS cache TTL reduced to 300s'
}

function Tweak-FlushDns {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    try { Clear-DnsClientCache -ErrorAction SilentlyContinue } catch { }
    Invoke-Native $script:Const.ExePaths.Ipconfig @('/flushdns') | Out-Null
    'DNS resolver cache flushed'
}

function Tweak-OptimizeTCP {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    Set-RegValueEx -Root 'HKLM' -Sub 'SOFTWARE\Policies\Microsoft\Windows\Psched' -Name 'NonBestEffortLimit' -Value 0 -Kind DWord
    Set-RegValueEx -Root 'HKLM' -Sub 'SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile' -Name 'NetworkThrottlingIndex' -Value 4294967295 -Kind DWord
    Invoke-Native $script:Const.ExePaths.Netsh @('int','tcp','set','global','autotuninglevel=normal') | Out-Null
    'TCP parameters tuned (no throttling cap, normal autotuning)'
}

function Tweak-OptimizeMTU {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    $probe = 0
    foreach ($s in @(1472, 1464, 1452, 1440, 1420, 1400, 1380, 1360)) {
        $r = Invoke-Native $script:Const.ExePaths.Ping @('-n', '1', '-w', '1000', '-f', '-l', "$s", '1.1.1.1')
        if ($r.ExitCode -eq 0) { $probe = $s; break }
    }
    if ($probe -eq 0) { throw 'Could not detect MTU (ping blocked?)' }
    $mtu = $probe + 28
    $ips = @(Get-NetIPInterface -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object { $_.ConnectionState -eq 'Connected' })
    $changed = 0
    foreach ($if in $ips) {
        try {
            if ([int]$if.NlMtu -ne $mtu) {
                Add-PendingBackup @{ Kind = 'Mtu'; Interface = $if.InterfaceAlias; OldMtu = [int]$if.NlMtu }
                Invoke-Native $script:Const.ExePaths.Netsh @('interface','ipv4','set','subinterface',"$($if.InterfaceAlias)","mtu=$mtu",'store=persistent') | Out-Null
                $changed++
            }
        } catch { Write-Log "MTU set failed on $($if.InterfaceAlias): $($_.Exception.Message)" 'WARN' 'Tweak' }
    }
    "Optimal MTU: $mtu - applied to $changed interface(s)"
}

#endregion

#region --- Tweak handlers (Power & Devices) ---

function Tweak-UltimatePerformance {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    $r = Invoke-Native $script:Const.ExePaths.PowerCfg @('-duplicatescheme', 'e9a42b02-d5df-448d-aa00-03f14749eb61')
    if ($r.ExitCode -ne 0) { throw 'powercfg duplicatescheme failed' }
    $m = [regex]::Match(($r.Output -join ' '), '[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}')
    if (-not $m.Success) { throw 'Could not parse new plan GUID' }
    $guid = $m.Value
    $old = Get-ActivePowerPlanGuid
    Invoke-Native $script:Const.ExePaths.PowerCfg @('-setactive', $guid) | Out-Null
    Add-PendingBackup @{ Kind = 'PowerPlan'; NewGuid = $guid; OldGuid = $old }
    "Ultimate Performance plan enabled ($guid)"
}

function Tweak-DisableCoreParking {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    Invoke-Native $script:Const.ExePaths.PowerCfg @('-attributes','SUB_PROCESSOR','0cc5b647-c1df-4637-891a-dec35c318583','-ATTRIB_HIDE') | Out-Null
    Invoke-Native $script:Const.ExePaths.PowerCfg @('-setacvalueindex','scheme_current','sub_processor','0cc5b647-c1df-4637-891a-dec35c318583','100') | Out-Null
    Invoke-Native $script:Const.ExePaths.PowerCfg @('-setdcvalueindex','scheme_current','sub_processor','0cc5b647-c1df-4637-891a-dec35c318583','100') | Out-Null
    Invoke-Native $script:Const.ExePaths.PowerCfg @('-setactive','scheme_current') | Out-Null
    Add-PendingBackup @{ Kind = 'Cmd'; Undo = @(
        'powercfg -setacvalueindex scheme_current sub_processor 0cc5b647-c1df-4637-891a-dec35c318583 50',
        'powercfg -setdcvalueindex scheme_current sub_processor 0cc5b647-c1df-4637-891a-dec35c318583 50',
        'powercfg -setactive scheme_current'
    ) }
    'CPU core parking disabled (minimum cores 100%)'
}

function Tweak-HighPerformancePower {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    $old = Get-ActivePowerPlanGuid
    $list = Invoke-Native $script:Const.ExePaths.PowerCfg @('/l')
    $joined = $list.Output -join ' '
    if ($joined -notmatch '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c') {
        $dup = Invoke-Native $script:Const.ExePaths.PowerCfg @('-duplicatescheme', '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c')
        if ($dup.ExitCode -ne 0) { throw 'Could not create High Performance plan' }
    }
    $set = Invoke-Native $script:Const.ExePaths.PowerCfg @('-setactive', '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c')
    if ($set.ExitCode -ne 0) { throw 'Could not activate High Performance plan' }
    Add-PendingBackup @{ Kind = 'PowerPlan'; NewGuid = '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c'; OldGuid = $old }
    'High Performance power plan active'
}

function Tweak-UnlockPowerPlans {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    Invoke-Native $script:Const.ExePaths.PowerCfg @('-duplicatescheme', 'e9a42b02-d5df-448d-aa00-03f14749eb61') | Out-Null
    Invoke-Native $script:Const.ExePaths.PowerCfg @('-attributes','SUB_PROCESSOR','0cc5b647-c1df-4637-891a-dec35c318583','-ATTRIB_HIDE') | Out-Null
    Invoke-Native $script:Const.ExePaths.PowerCfg @('-attributes','SUB_PROCESSOR','be337238-0d82-4146-a960-4f3749d470c7','-ATTRIB_HIDE') | Out-Null
    Add-PendingBackup @{ Kind = 'Cmd'; Undo = @(
        'powercfg -attributes SUB_PROCESSOR 0cc5b647-c1df-4637-891a-dec35c318583 +ATTRIB_HIDE',
        'powercfg -attributes SUB_PROCESSOR be337238-0d82-4146-a960-4f3749d470c7 +ATTRIB_HIDE'
    ) }
    'Hidden power plans and processor settings unlocked'
}

function Tweak-DisableModernStandby {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    Set-RegValueEx -Root 'HKLM' -Sub 'SYSTEM\CurrentControlSet\Control\Power' -Name 'PlatformAoAcOverride' -Value 0 -Kind DWord
    'Modern Standby disabled (takes effect after restart)'
}

function Tweak-DisableHibernation {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    $r = Invoke-Native $script:Const.ExePaths.PowerCfg @('/hibernate', 'off')
    if ($r.ExitCode -ne 0) { throw 'powercfg /hibernate off failed' }
    Add-PendingBackup @{ Kind = 'Cmd'; Undo = @('powercfg -hibernate on') }
    'Hibernation disabled (hiberfil.sys removed)'
}

function Tweak-DisablePowerThrottling {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    Set-RegValueEx -Root 'HKLM' -Sub 'SYSTEM\CurrentControlSet\Control\Power\PowerThrottling' -Name 'PowerThrottlingOff' -Value 1 -Kind DWord
    'Power throttling disabled'
}

function Tweak-DisableUsbSuspend {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    Invoke-Native $script:Const.ExePaths.PowerCfg @('-setacvalueindex','scheme_current','2a737441-1930-4402-8d77-b2bebba308a3','48e6b7a6-50f5-4782-a5d4-53bb8f07e226','0') | Out-Null
    Invoke-Native $script:Const.ExePaths.PowerCfg @('-setdcvalueindex','scheme_current','2a737441-1930-4402-8d77-b2bebba308a3','48e6b7a6-50f5-4782-a5d4-53bb8f07e226','0') | Out-Null
    Invoke-Native $script:Const.ExePaths.PowerCfg @('-setactive','scheme_current') | Out-Null
    Add-PendingBackup @{ Kind = 'Cmd'; Undo = @(
        'powercfg -setacvalueindex scheme_current 2a737441-1930-4402-8d77-b2bebba308a3 48e6b7a6-50f5-4782-a5d4-53bb8f07e226 1',
        'powercfg -setdcvalueindex scheme_current 2a737441-1930-4402-8d77-b2bebba308a3 48e6b7a6-50f5-4782-a5d4-53bb8f07e226 1',
        'powercfg -setactive scheme_current'
    ) }
    'USB selective suspend disabled (AC and battery)'
}

function Tweak-DisablePciLinkStatePM {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    Invoke-Native $script:Const.ExePaths.PowerCfg @('-setacvalueindex','scheme_current','501a4d13-42af-4429-9fd1-a8218c268e20','ee12f906-d277-404b-b6da-e5fa1a576df5','0') | Out-Null
    Invoke-Native $script:Const.ExePaths.PowerCfg @('-setdcvalueindex','scheme_current','501a4d13-42af-4429-9fd1-a8218c268e20','ee12f906-d277-404b-b6da-e5fa1a576df5','0') | Out-Null
    Invoke-Native $script:Const.ExePaths.PowerCfg @('-setactive','scheme_current') | Out-Null
    Add-PendingBackup @{ Kind = 'Cmd'; Undo = @(
        'powercfg -setacvalueindex scheme_current 501a4d13-42af-4429-9fd1-a8218c268e20 ee12f906-d277-404b-b6da-e5fa1a576df5 1',
        'powercfg -setdcvalueindex scheme_current 501a4d13-42af-4429-9fd1-a8218c268e20 ee12f906-d277-404b-b6da-e5fa1a576df5 2',
        'powercfg -setactive scheme_current'
    ) }
    'PCI Express Link State Power Management disabled'
}

function Tweak-NvmePerformanceMode {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    Set-RegValueEx -Root 'HKLM' -Sub 'SYSTEM\CurrentControlSet\Services\stornvme\Parameters\Device' -Name 'NvmeIdleTimeout' -Value 0 -Kind DWord
    'NVMe idle timeout set to performance mode'
}

function Tweak-DisableSuperFetch {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    $n = 0
    if (Set-ServiceStartupEx -Name 'SysMain' -StartupType 'Disabled') { $n++ }
    Set-RegValueEx -Root 'HKLM' -Sub 'SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management\PrefetchParameters' -Name 'EnableSuperfetch' -Value 0 -Kind DWord
    "SysMain (SuperFetch) disabled ($n service change(s))"
}

function Tweak-EnableNumLock {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    Set-RegValueEx -Root 'HKU' -Sub '.DEFAULT\Control Panel\Keyboard' -Name 'InitialKeyboardIndicators' -Value '2' -Kind String
    Set-RegValueEx -Root 'HKCU' -Sub 'Control Panel\Keyboard' -Name 'InitialKeyboardIndicators' -Value '2' -Kind String
    'NumLock enabled at boot'
}

#endregion

#region --- Tweak handlers (Performance, Memory, Storage) ---

function Tweak-DisableMemoryCompression {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    try { Disable-MMAgent -MemoryCompression -ErrorAction Stop } catch { throw "Disable-MMAgent failed: $($_.Exception.Message)" }
    Add-PendingBackup @{ Kind = 'Cmd'; Undo = @('Enable-MMAgent -MemoryCompression') }
    'Memory compression disabled (takes effect after restart)'
}

function Tweak-ExtraVisualTrim {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    Set-RegValueEx -Root 'HKCU' -Sub 'Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' -Name 'DragFullWindows' -Value 0 -Kind DWord
    Set-RegValueEx -Root 'HKCU' -Sub 'Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' -Name 'ListviewAlphaSelect' -Value 0 -Kind DWord
    Set-RegValueEx -Root 'HKCU' -Sub 'Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' -Name 'ListviewShadow' -Value 0 -Kind DWord
    Set-RegValueEx -Root 'HKCU' -Sub 'Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' -Name 'TaskbarAnimations' -Value 0 -Kind DWord
    Set-RegValueEx -Root 'HKCU' -Sub 'Control Panel\Desktop' -Name 'MinAnimate' -Value '0' -Kind String
    Set-RegValueEx -Root 'HKCU' -Sub 'Control Panel\Desktop' -Name 'MenuShowDelay' -Value '0' -Kind String
    'Visual trim applied (drag contents, shadows, taskbar animations off)'
}

function Tweak-DisableFastStartup {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    Set-RegValueEx -Root 'HKLM' -Sub 'SYSTEM\CurrentControlSet\Control\Session Manager\Power' -Name 'HiberbootEnabled' -Value 0 -Kind DWord
    'Fast Startup disabled'
}

function Tweak-DisablePrefetch {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    Set-RegValueEx -Root 'HKLM' -Sub 'SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management\PrefetchParameters' -Name 'EnablePrefetcher' -Value 0 -Kind DWord
    'Prefetcher disabled'
}

function Tweak-Disable8Dot3 {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    Set-RegValueEx -Root 'HKLM' -Sub 'SYSTEM\CurrentControlSet\Control\FileSystem' -Name 'NtfsDisable8dot3NameCreation' -Value 1 -Kind DWord
    'NTFS 8.3 short name creation disabled'
}

function Tweak-LargeSystemCache {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    Set-RegValueEx -Root 'HKLM' -Sub 'SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management' -Name 'LargeSystemCache' -Value 1 -Kind DWord
    'Large System Cache enabled'
}

function Tweak-DisableBootTrace {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    Set-RegValueEx -Root 'HKLM' -Sub 'SYSTEM\CurrentControlSet\Control\WMI\Autologger\ReadyBoot' -Name 'Start' -Value 0 -Kind DWord
    'ReadyBoot boot tracing disabled'
}

function Tweak-EnableLargePages {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    Set-RegValueEx -Root 'HKLM' -Sub 'SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management' -Name 'LargePageMinimum' -Value 1 -Kind DWord
    'Large page support enabled'
}

function Tweak-IncreaseFontCache {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    $n = 0
    if (Set-ServiceStartupEx -Name 'FontCache' -StartupType 'Automatic') { $n++ }
    if (Set-ServiceStartupEx -Name 'FontCache3.0.0.0' -StartupType 'Automatic') { $n++ }
    "Font cache services set to automatic ($n change(s))"
}

function Tweak-NtfsMemoryUsage {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    Set-RegValueEx -Root 'HKLM' -Sub 'SYSTEM\CurrentControlSet\Control\FileSystem' -Name 'NtfsMemoryUsage' -Value 2 -Kind DWord
    'NTFS memory usage increased (level 2)'
}

function Tweak-NtfsMftZone {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    Set-RegValueEx -Root 'HKLM' -Sub 'SYSTEM\CurrentControlSet\Control\FileSystem' -Name 'NtfsMftZoneReservation' -Value 2 -Kind DWord
    'MFT zone reservation increased (level 2)'
}

function Tweak-IoPageLockLimit {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    Set-RegValueEx -Root 'HKLM' -Sub 'SYSTEM\CurrentControlSet\Control\Session Manager\Memory Management' -Name 'IoPageLockLimit' -Value 1048576 -Kind DWord
    'I/O page lock limit increased to 1 MB'
}

function Tweak-EnableHAGS {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    Set-RegValueEx -Root 'HKLM' -Sub 'SYSTEM\CurrentControlSet\Control\GraphicsDrivers' -Name 'HwSchMode' -Value 2 -Kind DWord
    'Hardware-accelerated GPU scheduling enabled (restart to apply)'
}

#endregion

#region --- Tweak handlers (GPU, Visual, Cleanup) ---

function Tweak-DisableVSync {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    Set-RegValueEx -Root 'HKCU' -Sub 'System\GameConfigStore' -Name 'GameDVR_FSEBehaviorMode' -Value 2 -Kind DWord
    Set-RegValueEx -Root 'HKCU' -Sub 'System\GameConfigStore' -Name 'GameDVR_HonorUserFSEBehaviorMode' -Value 1 -Kind DWord
    Set-RegValueEx -Root 'HKCU' -Sub 'System\GameConfigStore' -Name 'GameDVR_DXGIHonorFSEWindowsCompatible' -Value 1 -Kind DWord
    Set-RegValueEx -Root 'HKCU' -Sub 'System\GameConfigStore' -Name 'GameDVR_EFSEFeatureFlags' -Value 0 -Kind DWord
    'Exclusive fullscreen behavior tuned. Note: driver-level VSync should also be disabled in the NVIDIA/AMD control panel.'
}

function Tweak-ForceMaxRefreshRate {
    throw 'Legacy display change quarantined: no exact restoration contract. Original source is preserved at baseline ddbbf51.'
}

function Tweak-ReduceExplorerStartupDelay {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    Set-RegValueEx -Root 'HKCU' -Sub 'Software\Microsoft\Windows\CurrentVersion\Explorer\Serialize' -Name 'StartupDelayInMSec' -Value 0 -Kind DWord
    'Explorer startup delay set to 0 ms'
}

function Tweak-DisableStartupSound {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    Set-RegValueEx -Root 'HKCU' -Sub 'AppEvents\Schemes\Apps\.Default\WindowsStartup\.Current' -Name '' -Value '' -Kind String
    'Windows startup sound disabled'
}

function Tweak-RemoveBloatware {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    $removed = 0
    foreach ($pattern in $script:AppxBloatware) {
        $pkgs = @(Get-AppxPackage -AllUsers -Name $pattern -ErrorAction SilentlyContinue)
        foreach ($pkg in $pkgs) {
            if (Test-AppxWhitelisted $pkg.Name) { continue }
            try { Remove-AppxPackage -Package $pkg.PackageFullName -AllUsers -ErrorAction Stop; $removed++ }
            catch {
                try { Remove-AppxPackage -Package $pkg.PackageFullName -ErrorAction Stop; $removed++ }
                catch { Write-Log "Could not remove $($pkg.Name)" 'WARN' 'Tweak' }
            }
        }
        try {
            $prov = @(Get-AppxProvisionedPackage -Online -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName -like $pattern })
            foreach ($pp in $prov) { try { Remove-AppxProvisionedPackage -Online -PackageName $pp.PackageName -ErrorAction Stop | Out-Null; $removed++ } catch { } }
        } catch { }
    }
    "Removed $removed bloatware package(s)"
}

function Tweak-CleanSystemDrive {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    $items = 0
    foreach ($dir in @($env:TEMP, (Join-Path $env:SystemRoot 'Temp'))) {
        if (-not $dir -or -not (Test-Path $dir)) { continue }
        $kids = @(Get-ChildItem -Path $dir -Force -ErrorAction SilentlyContinue)
        foreach ($k in $kids) {
            try { Remove-Item -Path $k.FullName -Recurse -Force -ErrorAction Stop; $items++ } catch { }
        }
    }
    $old = Join-Path $env:SystemDrive 'Windows.old'
    if (Test-Path $old) {
        try {
            Invoke-Native $script:Const.ExePaths.Takeown @('/F', $old, '/R', '/A', '/D', 'Y') | Out-Null
            Invoke-Native $script:Const.ExePaths.Icacls @($old, '/grant', '*S-1-5-32-544:(OI)(CI)F', '/T', '/C') | Out-Null
            Remove-Item -Path $old -Recurse -Force -ErrorAction SilentlyContinue
            $items++
        } catch { Write-Log "Windows.old cleanup failed: $($_.Exception.Message)" 'WARN' 'Tweak' }
    }
    foreach ($log in @('Application', 'System', 'Setup')) {
        try { Invoke-Native $script:Const.ExePaths.Wevtutil @('cl', $log) | Out-Null; $items++ } catch { }
    }
    "Cleaned $items temp item(s) / location(s)"
}

function Tweak-ClearWUCache {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    $wudir = Join-Path $env:SystemRoot 'SoftwareDistribution\Download'
    foreach ($svc in @('wuauserv', 'bits')) {
        try {
            $s = Get-Service -Name $svc -ErrorAction SilentlyContinue
            if ($s -and $s.Status -eq 'Running') {
                Add-PendingBackup @{ Kind = 'SvcRun'; Name = $svc; WasRunning = $true }
                Stop-Service -Name $svc -Force -ErrorAction SilentlyContinue
            }
        } catch { }
    }
    $c = 0
    if (Test-Path $wudir) {
        $kids = @(Get-ChildItem $wudir -Force -ErrorAction SilentlyContinue)
        foreach ($k in $kids) { try { Remove-Item $k.FullName -Recurse -Force -ErrorAction Stop; $c++ } catch { } }
    }
    foreach ($svc in @('bits', 'wuauserv')) { try { Start-Service -Name $svc -ErrorAction SilentlyContinue } catch { } }
    "Cleared $c item(s) from the Windows Update cache"
}

#endregion

#region --- Tweak handlers (Services, Updates, Defender, Downloads) ---

function Tweak-DisableIndexingAll {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    $n = 0
    if (Set-ServiceStartupEx -Name 'WSearch' -StartupType 'Disabled') { $n++ }
    "Windows Search indexing disabled ($n service change(s))"
}

function Tweak-DisableSearchService {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    $n = 0
    if (Set-ServiceStartupEx -Name 'WSearch' -StartupType 'Disabled') { $n++ }
    "Windows Search service disabled ($n service change(s))"
}

function Tweak-DisableOneDriveAutostart {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    Remove-RegValueEx -Root 'HKCU' -Sub 'Software\Microsoft\Windows\CurrentVersion\Run' -Name 'OneDrive'
    try { Get-Process -Name 'OneDrive' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue } catch { }
    'OneDrive autostart disabled'
}

function Tweak-DisablePrintSpooler {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    $n = 0
    if (Set-ServiceStartupEx -Name 'Spooler' -StartupType 'Disabled') { $n++ }
    "Print Spooler disabled ($n service change(s))"
}

function Tweak-DisableOptionalServices {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    $n = 0
    foreach ($svc in $script:OptionalServices) { if (Set-ServiceStartupEx -Name $svc -StartupType 'Disabled') { $n++ } }
    "Disabled $n optional service(s)"
}

function Tweak-DisableExtraServices {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    $n = 0
    foreach ($pattern in $script:ExtraServicesToDisable) {
        $found = @(Get-Service -Name $pattern -ErrorAction SilentlyContinue)
        foreach ($svc in $found) { if (Set-ServiceStartupEx -Name $svc.Name -StartupType 'Disabled') { $n++ } }
    }
    "Disabled $n extra service(s)"
}

function Tweak-DisableSharedAccess {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    $n = 0
    if (Set-ServiceStartupEx -Name 'SharedAccess' -StartupType 'Disabled') { $n++ }
    "SharedAccess (ICS) disabled ($n service change(s))"
}

function Tweak-PauseUpdates {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    $now = Get-Date
    $end = $now.AddDays(35)
    $fmt = 'yyyy-MM-ddTHH:mm:ssZ'
    $sub = 'SOFTWARE\Microsoft\WindowsUpdate\UX\Settings'
    Set-RegValueEx -Root 'HKLM' -Sub $sub -Name 'PauseFeatureUpdatesStartTime' -Value ($now.ToString($fmt)) -Kind String
    Set-RegValueEx -Root 'HKLM' -Sub $sub -Name 'PauseFeatureUpdatesEndTime' -Value ($end.ToString($fmt)) -Kind String
    Set-RegValueEx -Root 'HKLM' -Sub $sub -Name 'PauseQualityUpdatesStartTime' -Value ($now.ToString($fmt)) -Kind String
    Set-RegValueEx -Root 'HKLM' -Sub $sub -Name 'PauseQualityUpdatesEndTime' -Value ($end.ToString($fmt)) -Kind String
    Set-RegValueEx -Root 'HKLM' -Sub $sub -Name 'PauseUpdatesExpiryTime' -Value ($end.ToString($fmt)) -Kind String
    "Updates paused until $($end.ToString('yyyy-MM-dd'))"
}

function Tweak-DisableWindowsUpdates {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    Set-RegValueEx -Root 'HKLM' -Sub 'SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU' -Name 'NoAutoUpdate' -Value 1 -Kind DWord
    Set-RegValueEx -Root 'HKLM' -Sub 'SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate\AU' -Name 'AUOptions' -Value 1 -Kind DWord
    'Automatic Windows Updates disabled via policy'
}

function Tweak-DisableDefenderArchiveScan {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    try { Set-MpPreference -DisableArchiveScanning $true -ErrorAction Stop } catch { throw "Set-MpPreference failed: $($_.Exception.Message)" }
    Add-PendingBackup @{ Kind = 'Cmd'; Undo = @('Set-MpPreference -DisableArchiveScanning $false') }
    'Defender archive scanning disabled'
}

function Tweak-DisableFaxService {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    $n = 0
    if (Set-ServiceStartupEx -Name 'Fax' -StartupType 'Disabled') { $n++ }
    "Fax service disabled ($n service change(s))"
}

function Tweak-DisableOfflineFiles {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    $n = 0
    if (Set-ServiceStartupEx -Name 'CscService' -StartupType 'Disabled') { $n++ }
    "Offline Files service disabled ($n service change(s))"
}

function Tweak-DisableSmartCard {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    $n = 0
    foreach ($svc in @('SCardSvr', 'ScDeviceEnum', 'ScPolicySvc')) { if (Set-ServiceStartupEx -Name $svc -StartupType 'Disabled') { $n++ } }
    "Smart Card services disabled ($n service change(s))"
}

function Tweak-DisableWindowsInsider {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    $n = 0
    if (Set-ServiceStartupEx -Name 'wisvc' -StartupType 'Disabled') { $n++ }
    "Windows Insider service disabled ($n service change(s))"
}

function Tweak-DisableSecondaryLogon {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    $n = 0
    if (Set-ServiceStartupEx -Name 'seclogon' -StartupType 'Disabled') { $n++ }
    "Secondary Logon service disabled ($n service change(s))"
}

#endregion

#region --- Core baseline sections ---

function Set-CpuMemoryOptimizations {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    $sp = 'SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile'
    Set-RegValueEx -Root 'HKLM' -Sub $sp -Name 'Win32PrioritySeparation' -Value 38 -Kind DWord
    Set-RegValueEx -Root 'HKLM' -Sub $sp -Name 'SystemResponsiveness' -Value 10 -Kind DWord
    Set-RegValueEx -Root 'HKLM' -Sub $sp -Name 'NetworkThrottlingIndex' -Value 4294967295 -Kind DWord
    Set-RegValueEx -Root 'HKLM' -Sub "$sp\Tasks\Games" -Name 'GPU Priority' -Value 8 -Kind DWord
    Set-RegValueEx -Root 'HKLM' -Sub "$sp\Tasks\Games" -Name 'Priority' -Value 6 -Kind DWord
    Set-RegValueEx -Root 'HKLM' -Sub "$sp\Tasks\Games" -Name 'Scheduling Category' -Value 'Medium' -Kind String
    Set-RegValueEx -Root 'HKLM' -Sub "$sp\Tasks\Games" -Name 'SFIO Priority' -Value 'Normal' -Kind String
    'CPU priority, MMCSS scheduling and system responsiveness optimized'
}

function Optimize-SSD {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    Set-RegValueEx -Root 'HKLM' -Sub 'SYSTEM\CurrentControlSet\Control\FileSystem' -Name 'DisableDeleteNotification' -Value 0 -Kind DWord
    Invoke-Native $script:Const.ExePaths.Schtasks @('/change', '/tn', '\Microsoft\Windows\Defrag\ScheduledDefrag', '/disable') | Out-Null
    Add-PendingBackup @{ Kind = 'Cmd'; Undo = @("schtasks /change /tn '\Microsoft\Windows\Defrag\ScheduledDefrag' /enable") }
    'TRIM enabled, scheduled defrag disabled'
}

function Set-NetworkOptimizations {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    Set-RegValueEx -Root 'HKLM' -Sub 'SOFTWARE\Policies\Microsoft\Windows\Psched' -Name 'NonBestEffortLimit' -Value 0 -Kind DWord
    Set-RegValueEx -Root 'HKLM' -Sub 'SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile' -Name 'NetworkThrottlingIndex' -Value 4294967295 -Kind DWord
    Invoke-Native $script:Const.ExePaths.Netsh @('int','tcp','set','global','rss=enabled') | Out-Null
    'Network baseline optimizations applied'
}

function Set-VisualEffects {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    Set-RegValueEx -Root 'HKCU' -Sub 'Software\Microsoft\Windows\CurrentVersion\Explorer\VisualEffects' -Name 'VisualFXSetting' -Value 2 -Kind DWord
    Set-RegValueEx -Root 'HKCU' -Sub 'Control Panel\Desktop' -Name 'UserPreferencesMask' -Value ([byte[]]@(0x90, 0x12, 0x03, 0x80, 0x10, 0x00, 0x00, 0x00)) -Kind Binary
    Set-RegValueEx -Root 'HKCU' -Sub 'Control Panel\Desktop' -Name 'MenuShowDelay' -Value '0' -Kind String
    Set-RegValueEx -Root 'HKCU' -Sub 'Control Panel\Desktop' -Name 'MinAnimate' -Value '0' -Kind String
    Set-RegValueEx -Root 'HKCU' -Sub 'Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' -Name 'DragFullWindows' -Value 0 -Kind DWord
    Set-RegValueEx -Root 'HKCU' -Sub 'Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced' -Name 'TaskbarAnimations' -Value 0 -Kind DWord
    'Visual effects tuned for best performance'
}

function Disable-Telemetry {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    Set-RegValueEx -Root 'HKLM' -Sub 'SOFTWARE\Policies\Microsoft\Windows\DataCollection' -Name 'AllowTelemetry' -Value 0 -Kind DWord
    Set-RegValueEx -Root 'HKLM' -Sub 'SOFTWARE\Microsoft\Windows\CurrentVersion\Policies\DataCollection' -Name 'AllowTelemetry' -Value 0 -Kind DWord
    Set-RegValueEx -Root 'HKLM' -Sub 'SYSTEM\CurrentControlSet\Control\WMI\Autologger\AutoLogger-Diagtrack-Listener' -Name 'Start' -Value 0 -Kind DWord
    Set-ServiceStartupEx -Name 'DiagTrack' -StartupType 'Disabled' | Out-Null
    Set-ServiceStartupEx -Name 'dmwappushservice' -StartupType 'Disabled' | Out-Null
    'Telemetry policies applied, DiagTrack and dmwappushservice disabled'
}

function Set-BackgroundStartupApps {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    Set-RegValueEx -Root 'HKCU' -Sub 'Software\Microsoft\Windows\CurrentVersion\BackgroundAccessApplications' -Name 'GlobalUserDisabled' -Value 1 -Kind DWord
    Set-RegValueEx -Root 'HKCU' -Sub 'System\GameConfigStore' -Name 'GameDVR_Enabled' -Value 0 -Kind DWord
    Set-RegValueEx -Root 'HKLM' -Sub 'SOFTWARE\Policies\Microsoft\Windows\GameDVR' -Name 'AllowGameDVR' -Value 0 -Kind DWord
    'Background apps and Game DVR disabled'
}

function Set-ServiceOptimizations {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    $n = 0
    foreach ($svc in $script:SafeToDisableServices) { if (Set-ServiceStartupEx -Name $svc -StartupType 'Disabled') { $n++ } }
    "Disabled $n safe-to-disable service(s)"
}

function Set-GameOptimizations {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    Set-RegValueEx -Root 'HKCU' -Sub 'Software\Microsoft\GameBar' -Name 'AutoGameModeEnabled' -Value 1 -Kind DWord
    Set-RegValueEx -Root 'HKCU' -Sub 'Software\Microsoft\GameBar' -Name 'AllowAutoGameMode' -Value 1 -Kind DWord
    Set-RegValueEx -Root 'HKCU' -Sub 'Control Panel\Mouse' -Name 'MouseSpeed' -Value '0' -Kind String
    Set-RegValueEx -Root 'HKCU' -Sub 'Control Panel\Mouse' -Name 'MouseThreshold1' -Value '0' -Kind String
    Set-RegValueEx -Root 'HKCU' -Sub 'Control Panel\Mouse' -Name 'MouseThreshold2' -Value '0' -Kind String
    $sp = 'SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile'
    Set-RegValueEx -Root 'HKLM' -Sub "$sp\Tasks\Games" -Name 'GPU Priority' -Value 8 -Kind DWord
    Set-RegValueEx -Root 'HKLM' -Sub "$sp\Tasks\Games" -Name 'Priority' -Value 6 -Kind DWord
    Set-RegValueEx -Root 'HKLM' -Sub "$sp\Tasks\Games" -Name 'Scheduling Category' -Value 'Medium' -Kind String
    'Game Mode on, mouse acceleration off, game task priority raised'
}

function Set-WindowsUpdate {
    throw 'Legacy handler quarantined. Use the governed contract entry point.'

    $wu = 'SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate'
    Set-RegValueEx -Root 'HKLM' -Sub $wu -Name 'ExcludeWUDriversInQualityUpdate' -Value 1 -Kind DWord
    Set-RegValueEx -Root 'HKLM' -Sub $wu -Name 'DeferFeatureUpdates' -Value 1 -Kind DWord
    Set-RegValueEx -Root 'HKLM' -Sub $wu -Name 'DeferFeatureUpdatesPeriodInDays' -Value 180 -Kind DWord
    Set-RegValueEx -Root 'HKLM' -Sub $wu -Name 'DeferQualityUpdates' -Value 1 -Kind DWord
    Set-RegValueEx -Root 'HKLM' -Sub $wu -Name 'DeferQualityUpdatesPeriodInDays' -Value 14 -Kind DWord
    Set-RegValueEx -Root 'HKLM' -Sub "$wu\AU" -Name 'NoAutoRebootWithLoggedOnUsers' -Value 1 -Kind DWord
    'Windows Update deferral policies applied (drivers excluded, no forced reboots)'
}

#endregion

#region --- Startup verification (self-test) ---

function Start-Verification {
    $checks = New-Object 'System.Collections.Generic.List[object]'

    $psVer = $PSVersionTable.PSVersion.ToString()
    $isAdmin = $false
    try { $isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) } catch { }

    if ($PSVersionTable.PSVersion.Major -ge 5) { $checks.Add(@{ Name = 'PowerShell version'; Severity = 'OK'; Detail = "PowerShell $psVer (Admin: $isAdmin)" }) }
    else { $checks.Add(@{ Name = 'PowerShell version'; Severity = 'FAIL'; Detail = "PowerShell $psVer - 5.1+ required" }) }

    $total = 0
    foreach ($cat in $script:TweakCatalog.Keys) { $total += @($script:TweakCatalog[$cat]).Count }
    if ($total -gt 0) { $checks.Add(@{ Name = 'Tweak catalog'; Severity = 'OK'; Detail = "$total tweaks in $($script:TweakCatalog.Count) categories" }) }
    else { $checks.Add(@{ Name = 'Tweak catalog'; Severity = 'FAIL'; Detail = 'Catalog is empty' }) }

    $themeLoaded = $false
    try { $themeLoaded = ($null -ne (Get-Variable -Name 'Theme' -Scope Script -ErrorAction SilentlyContinue)) } catch { }
    if ($themeLoaded) { $checks.Add(@{ Name = 'Theme'; Severity = 'OK'; Detail = 'Cyber palette loaded' }) }
    else { $checks.Add(@{ Name = 'Theme'; Severity = 'FAIL'; Detail = '$script:Theme missing' }) }

    # Font table integrity - the v24.1 GUI crash class: the font table MUST be a
    # hashtable with every key the GUI touches, or the first font access throws
    # PropertyNotFoundStrict and the window never opens. Validate it explicitly.
    $fontsOk = $false
    $fontDetail = ''
    try {
        $fontsVar = Get-Variable -Name 'Fonts' -Scope Script -ErrorAction SilentlyContinue
        if ($fontsVar) {
            $ft = $fontsVar.Value
            $need = @('Reg', 'Bold', 'Small', 'Tiny', 'Title', 'Hero', 'Mono', 'Big', 'Water')
            $missingFonts = @($need | Where-Object { -not $ft.ContainsKey($_) })
            if ($missingFonts.Count -eq 0) { $fontsOk = $true; $fontDetail = "All $($need.Count) font styles registered" }
            else { $fontDetail = "Missing: $($missingFonts -join ', ')" }
        } else { $fontDetail = '$script:Fonts table missing' }
    } catch { $fontDetail = "Font table check failed: $($_.Exception.Message)" }
    if ($fontsOk) { $checks.Add(@{ Name = 'Fonts'; Severity = 'OK'; Detail = $fontDetail }) }
    else { $checks.Add(@{ Name = 'Fonts'; Severity = 'FAIL'; Detail = $fontDetail }) }

    # Catalog schema - every tweak must carry every field the GUI/Engine read,
    # so a missing key can never surface as a StrictMode property error at runtime.
    $requiredKeys = @('Name','Desc','Risk','Default','Dependencies','Tabs','RiskScore','Status','Selected','Incompatible','Recommended','CanAutoRestore','SecurityImpact','RequiresReboot')
    $schemaBad = @()
    foreach ($cat in $script:TweakCatalog.Keys) {
        foreach ($tw in $script:TweakCatalog[$cat]) {
            $miss = @($requiredKeys | Where-Object { -not $tw.ContainsKey($_) })
            if ($miss.Count -gt 0) { $schemaBad += "$($tw.Name): $($miss -join '/')" }
        }
    }
    if ($schemaBad.Count -eq 0) { $checks.Add(@{ Name = 'Catalog schema'; Severity = 'OK'; Detail = "All $($requiredKeys.Count) required fields present on every tweak" }) }
    else { $checks.Add(@{ Name = 'Catalog schema'; Severity = 'FAIL'; Detail = ($schemaBad | Select-Object -First 3) -join '; ' }) }

    if (Get-Command -Name 'New-RingGauge' -ErrorAction SilentlyContinue) { $checks.Add(@{ Name = 'Widgets'; Severity = 'OK'; Detail = 'All custom controls registered' }) }
    else { $checks.Add(@{ Name = 'Widgets'; Severity = 'FAIL'; Detail = 'Widget functions missing' }) }

    $missing = @()
    foreach ($key in $script:TweakMap.Keys) {
        if (-not (Get-Command -Name "Tweak-$key" -ErrorAction SilentlyContinue)) { $missing += $key }
    }
    if ($missing.Count -eq 0) { $checks.Add(@{ Name = 'Tweak handlers'; Severity = 'OK'; Detail = "All $($script:TweakMap.Keys.Count) handlers registered" }) }
    else { $checks.Add(@{ Name = 'Tweak handlers'; Severity = 'FAIL'; Detail = "Missing: $($missing -join ', ')" }) }

    $noHandler = @()
    foreach ($cat in $script:TweakCatalog.Keys) {
        foreach ($t in $script:TweakCatalog[$cat]) { if (-not $script:TweakMap[$t.Name]) { $noHandler += $t.Name } }
    }
    if ($noHandler.Count -eq 0) { $checks.Add(@{ Name = 'Catalog completeness'; Severity = 'OK'; Detail = 'Every catalog tweak has a handler' }) }
    else { $checks.Add(@{ Name = 'Catalog completeness'; Severity = 'WARN'; Detail = "No handler: $($noHandler -join ', ')" }) }

    $missingCore = @()
    foreach ($key in $script:CoreSectionMap.Keys) {
        $fnName = ("$($script:CoreSectionMap[$key])").Trim()
        if (-not (Get-Command -Name $fnName -ErrorAction SilentlyContinue)) { $missingCore += $fnName }
    }
    if ($missingCore.Count -eq 0) { $checks.Add(@{ Name = 'Core sections'; Severity = 'OK'; Detail = "All $($script:CoreSectionMap.Keys.Count) baseline sections registered" }) }
    else { $checks.Add(@{ Name = 'Core sections'; Severity = 'FAIL'; Detail = "Missing: $($missingCore -join ', ')" }) }

    $noTip = @()
    foreach ($cat in $script:TweakCatalog.Keys) {
        foreach ($t in $script:TweakCatalog[$cat]) { if (-not $script:TweakTips[$t.Name]) { $noTip += $t.Name } }
    }
    if ($noTip.Count -eq 0) { $checks.Add(@{ Name = 'Tweak tips'; Severity = 'OK'; Detail = 'Documentation complete' }) }
    else { $checks.Add(@{ Name = 'Tweak tips'; Severity = 'WARN'; Detail = "No tip: $($noTip -join ', ')" }) }

    $tmpDir = $env:TEMP
    if ([string]::IsNullOrEmpty($tmpDir)) { $tmpDir = [System.IO.Path]::GetTempPath() }
    if (Test-PathWritable $tmpDir) { $checks.Add(@{ Name = 'Writable temp'; Severity = 'OK'; Detail = $tmpDir }) }
    else { $checks.Add(@{ Name = 'Writable temp'; Severity = 'WARN'; Detail = "$tmpDir is not writable" }) }

    $success = $true
    foreach ($c in $checks) { if ($c.Severity -eq 'FAIL') { $success = $false } }

    try {
        $checkArray = $checks.ToArray()
        $stateObj = [ordered]@{
            Schema = 'nfb-verification-v1'
            Timestamp = (Get-Date).ToString('o')
            PowerShell = $psVer
            Admin = $isAdmin
            Success = $success
            Checks = $checkArray
        }
        Write-AtomicJson -Path $script:State.Paths.VerificationStatePath -Object $stateObj | Out-Null
    } catch { }

    Write-Log "Startup verification finished (Success: $success)" 'HEADER' 'Verify'
    return @{ Success = $success; Checks = $checks }
}

#endregion

#endregion
