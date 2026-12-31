#Requires -Version 5.1
# Data-only write-ahead journal. All OS access is isolated for failure-injection tests.
function Get-NfbIdentity { [Security.Principal.WindowsIdentity]::GetCurrent().User.Value }

function Get-NfbRecoveryRoot {
    if ($script:State.Runtime.ContainsKey('RecoveryRoot') -and $script:State.Runtime.RecoveryRoot) {
        return [IO.Path]::GetFullPath($script:State.Runtime.RecoveryRoot)
    }
    if (-not $env:LOCALAPPDATA) { throw 'Local application data is unavailable; no safe recovery location.' }
    return Join-Path $env:LOCALAPPDATA 'APEX-OPTIMIZER\Recovery'
}

function Assert-NfbRecoveryPath { param([string]$Path)
    $itemPath = [IO.Path]::GetFullPath($Path)
    while ($itemPath) {
        if (Test-Path -LiteralPath $itemPath) {
            if ((Get-Item -LiteralPath $itemPath -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Recovery paths must not traverse reparse points.' }
        }
        $parent = [IO.Path]::GetDirectoryName($itemPath)
        if ($parent -eq $itemPath) { break }
        $itemPath = $parent
    }
}

function Enter-NfbMutationLock {
    $dir = Get-NfbRecoveryRoot
    Assert-NfbRecoveryPath $dir
    [IO.Directory]::CreateDirectory($dir) | Out-Null
    $lockPath = Join-Path $dir 'execution.lock'
    Assert-NfbRecoveryPath $lockPath
    # Exclusive file handle also rejects same-process reentrancy and is released on process death.
    return New-Object IO.FileStream($lockPath, [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None)
}

function Get-NfbJournalPath { param([string]$Id)
    if (-not (Get-NfbContract $Id)) { throw 'Unknown recovery contract.' }
    return Join-Path (Get-NfbRecoveryRoot) ($Id + '.json')
}

function Read-NfbRegistryState { param($Resource)
    if ($Resource.Root -ne 'HKCU') { throw 'Only current-user resources are qualified.' }
    $key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($Resource.Sub, $false)
    try {
        if (-not $key -or $key.GetValueNames() -notcontains $Resource.Name) {
            return [ordered]@{ Exists=$false; Kind=$null; Value=$null }
        }
        return [ordered]@{
            Exists=$true; Kind=[string]$key.GetValueKind($Resource.Name)
            Value=$key.GetValue($Resource.Name, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames)
        }
    } finally { if ($key) { $key.Dispose() } }
}

function Write-NfbRegistryState { param($Resource, $State)
    if ($Resource.Root -ne 'HKCU') { throw 'Only current-user resources are qualified.' }
    $key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($Resource.Sub, $true)
    try {
        if (-not $State.Exists) {
            if ($key) { $key.DeleteValue($Resource.Name, $false) }
            return
        }
        if (-not $key) { $key = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($Resource.Sub) }
        $kind = [Microsoft.Win32.RegistryValueKind]$State.Kind
        $value = $State.Value
        switch ($State.Kind) {
            'Binary' { $value = [byte[]]@($value) }
            'None' { $value = [byte[]]@($value) }
            'MultiString' { $value = [string[]]@($value) }
            'DWord' { $value = [int]$value }
            'QWord' { $value = [long]$value }
            default { $value = [string]$value }
        }
        $key.SetValue($Resource.Name, $value, $kind)
    } finally { if ($key) { $key.Dispose() } }
}

function Test-NfbStateEqual { param($Left, $Right)
    if ([bool]$Left.Exists -ne [bool]$Right.Exists) { return $false }
    if (-not $Left.Exists) { return $true }
    if ([string]$Left.Kind -cne [string]$Right.Kind) { return $false }
    $a = @($Left.Value); $b = @($Right.Value)
    if ($a.Count -ne $b.Count) { return $false }
    for ($i=0; $i -lt $a.Count; $i++) { if ([string]$a[$i] -cne [string]$b[$i]) { return $false } }
    return $true
}

function Assert-NfbJournal { param($Journal, $Contract)
    if($Contract.Contains('Kind')) { Assert-NfbCandidateJournal $Journal $Contract; return }
    if ($Journal.Schema -ne 'nfb-journal-v2' -or $Journal.Id -cne $Contract.Id -or $Journal.Version -ne $Contract.Version) { throw 'Unsupported or mismatched recovery record.' }
    if ($Journal.Identity -cne (Get-NfbIdentity)) { throw 'Recovery record belongs to a different Windows identity.' }
    if ($Journal.State -notin @('Prepared','Applying','Applied','Restoring','Restored','RecoveryRequired')) { throw 'Invalid journal state.' }
    $entries = @($Journal.Entries); $resources = @($Contract.Resources)
    if ($entries.Count -ne $resources.Count) { throw 'Incomplete backup: resource count mismatch.' }
    for ($i=0; $i -lt $resources.Count; $i++) {
        $entry = $entries[$i]; $resource = $resources[$i]
        foreach ($field in @('Root','Sub','Name')) { if ($entry.Resource.$field -cne $resource.$field) { throw 'Backup resource is outside the contract allowlist.' } }
        if ($entry.Original.Exists -isnot [bool]) { throw 'Invalid original-state existence flag.' }
        if ($entry.Original.Exists) {
            if ($entry.Original.Kind -notin @('String','ExpandString','MultiString','Binary','None','DWord','QWord') -or $null -eq $entry.Original.Value) { throw 'Invalid original registry type or value.' }
            $value=$entry.Original.Value
            switch ($entry.Original.Kind) {
                { $_ -in @('String','ExpandString') } { if ($value -isnot [string]) { throw 'Expected a registry string.' } }
                'MultiString' { foreach ($part in @($value)) { if ($part -isnot [string]) { throw 'Invalid multi-string element.' } } }
                { $_ -in @('Binary','None') } { foreach ($part in @($value)) { if ($part -isnot [byte] -and $part -isnot [int] -and $part -isnot [long]) { throw 'Invalid binary element.' }; if ($part -lt 0 -or $part -gt 255) { throw 'Binary element out of range.' } } }
                'DWord' { if ($value -isnot [int] -and $value -isnot [long]) { throw 'Invalid DWORD.' }; $null=[int]$value }
                'QWord' { if ($value -isnot [int] -and $value -isnot [long]) { throw 'Invalid QWORD.' }; $null=[long]$value }
            }
        } elseif ($null -ne $entry.Original.Kind -or $null -ne $entry.Original.Value) { throw 'Absent originals must not contain values.' }
    }
}

function Read-NfbJournal { param([string]$Id)
    $path = Get-NfbJournalPath $Id
    Assert-NfbRecoveryPath $path
    if (-not [IO.File]::Exists($path)) { return $null }
    if ((Get-Item -LiteralPath $path).Length -gt 1MB) { throw 'Recovery record exceeds size limit.' }
    $data = Get-Content -LiteralPath $path -Raw | ConvertFrom-Json -ErrorAction Stop
    Assert-NfbJournal $data (Get-NfbContract $Id)
    return $data
}

function Save-NfbJournal { param($Journal)
    Assert-NfbJournal $Journal (Get-NfbContract $Journal.Id)
    $path = Get-NfbJournalPath $Journal.Id
    Assert-NfbRecoveryPath $path
    $Journal.UpdatedUtc = [DateTime]::UtcNow.ToString('o')
    if (-not (Write-AtomicJson -Path $path -Object $Journal)) { throw 'Recovery record could not be persisted.' }
    $roundTrip = Read-NfbJournal $Journal.Id
    if ($roundTrip.State -ne $Journal.State) { throw 'Recovery record read-back failed.' }
    if((Get-NfbContract $Journal.Id).Contains('Kind')) {
        # PowerShell 7 can deserialize ISO timestamps as DateTime and normalize
        # fractional digits. Compare all recovery-critical fields independently.
        foreach($field in @('Schema','Id','Version','Identity','Machine','Transaction','State')){if([string]$roundTrip.$field -cne [string]$Journal.$field){throw 'Native journal metadata read-back failed.'}}
        if((ConvertTo-Json $roundTrip.Original -Depth 10 -Compress) -cne (ConvertTo-Json $Journal.Original -Depth 10 -Compress)){throw 'Native original-state persistence read-back failed.'}
        return
    }
    for ($i=0; $i -lt @($Journal.Entries).Count; $i++) {
        if (-not (Test-NfbStateEqual $Journal.Entries[$i].Original $roundTrip.Entries[$i].Original)) { throw 'Original-state persistence read-back failed.' }
    }
}

function Restore-NfbJournal { param($Journal)
    $contract = Get-NfbContract $Journal.Id
    Assert-NfbJournal $Journal $contract
    if($contract.Contains('Kind')) { Restore-NfbCandidateJournal $Journal; return }
    $absent = Get-NfbDesiredState $contract
    # Preflight every resource before restoring anything; never overwrite deliberate drift.
    foreach ($entry in @($Journal.Entries)) {
        $current = Read-NfbRegistryState $entry.Resource
        if (-not (Test-NfbStateEqual $current $entry.Original) -and -not (Test-NfbStateEqual $current $absent)) {
            throw 'Configuration changed outside this transaction. Review is required before restoration.'
        }
    }
    $Journal.State = 'Restoring'; Save-NfbJournal $Journal
    for ($i=@($Journal.Entries).Count-1; $i -ge 0; $i--) {
        $entry = $Journal.Entries[$i]
        if (-not (Test-NfbStateEqual (Read-NfbRegistryState $entry.Resource) $entry.Original)) {
            Write-NfbRegistryState $entry.Resource $entry.Original
        }
        if (-not (Test-NfbStateEqual (Read-NfbRegistryState $entry.Resource) $entry.Original)) { throw 'Restoration read-back failed.' }
    }
    $Journal.State = 'Restored'; Save-NfbJournal $Journal
}

# Native qualification is intentionally closed. Tests substitute OS adapters in their
# own process; neither configuration nor an ordinary caller can enable these writes.
function Assert-NfbNativeQualification { throw 'Native power and animation execution is disabled pending disposable Windows qualification.' }

function Get-NfbCandidateContext {
    $identity=[Security.Principal.WindowsIdentity]::GetCurrent()
    $principal=New-Object Security.Principal.WindowsPrincipal($identity)
    return @{Identity=$identity.User.Value;Machine=[Environment]::MachineName;IsSystem=$identity.IsSystem;Elevated=$principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator);ProtectedMachineRecovery=$false;Policy='UNKNOWN';PowerSource='UNKNOWN';DeviceType='UNKNOWN';Thermal='UNKNOWN';WorkloadCompatible=$false;Interactive=[Environment]::UserInteractive}
}

function Assert-NfbCandidateContext { param($Contract,$Expected)
    $c=Get-NfbCandidateContext
    if($c.Identity -cne (Get-NfbIdentity) -or $c.IsSystem -or $c.Policy -cne 'Unmanaged'){throw 'Candidate identity or authoritative policy is unavailable or disallows execution.'}
    if($Expected -and ($c.Identity -cne $Expected.Identity -or $c.Machine -cne $Expected.Machine)){throw 'Candidate recovery belongs to another identity or machine.'}
    if($Contract.Scope -eq 'Machine'){
        if(-not $c.Elevated -or -not $c.ProtectedMachineRecovery){throw 'Machine changes require elevation and qualified protected recovery.'}
        if($c.PowerSource -notin @('AC','DC') -or $c.DeviceType -notin @('Desktop','Laptop') -or $c.Thermal -cne 'Qualified' -or -not $c.WorkloadCompatible){throw 'Power-source, chassis, thermal or workload compatibility is unknown.'}
        # No initial DC optimization until a separate battery qualification contract exists.
        if($c.PowerSource -eq 'DC'){throw 'Battery operation is not qualified for this power-plan candidate.'}
    }elseif(-not $c.Interactive){throw 'Animation preferences require the interactive current user.'}
    return $c
}

function Enter-NfbCandidateLock { param($Contract)
    if($Contract.Scope -ne 'Machine'){return Enter-NfbMutationLock}
    # Cross-user namespace and protected journal ACLs still require real token testing.
    $mutex=New-Object Threading.Mutex($false,'Global\ApexOptimizer.PowerMutation.v1')
    try {try{$owned=$mutex.WaitOne(0)}catch [Threading.AbandonedMutexException]{$owned=$true};if(-not $owned){throw 'Another machine power transaction is running.'};return $mutex}catch{$mutex.Dispose();throw}
}
function Exit-NfbCandidateLock { param($Lock)
    if($Lock -is [Threading.Mutex]){$Lock.ReleaseMutex()};$Lock.Dispose()
}

function Assert-NfbGuid { param($Value)
    if($Value -isnot [string] -or $Value -cnotmatch '^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$'){throw 'Expected a canonical power-scheme GUID.'}
}
function Assert-NfbFingerprint { param($Value)
    if($Value -isnot [string] -or $Value -cnotmatch '^[A-F0-9]{64}$'){throw 'Expected a complete scheme settings fingerprint.'}
}

function Invoke-NfbPowerQuery { param([ValidateSet('/list','/getactivescheme','/query')][string]$Verb,[string]$Guid)
    if($Verb -eq '/query'){Assert-NfbGuid $Guid}elseif($Guid){throw 'Unexpected power query argument.'}
    $p=New-Object Diagnostics.Process
    try {
        $p.StartInfo.FileName=Join-Path ([Environment]::GetFolderPath([Environment+SpecialFolder]::System)) 'powercfg.exe'
        $p.StartInfo.Arguments=$Verb+$(if($Guid){' '+$Guid}else{''});$p.StartInfo.UseShellExecute=$false;$p.StartInfo.CreateNoWindow=$true
        $p.StartInfo.RedirectStandardOutput=$true;$p.StartInfo.RedirectStandardError=$true
        $null=$p.Start();$stdout=$p.StandardOutput.ReadToEndAsync();$stderr=$p.StandardError.ReadToEndAsync()
        if(-not $p.WaitForExit(5000)){$p.Kill();throw 'Power query exceeded its bound.'}
        $p.WaitForExit();if($p.ExitCode -ne 0){throw 'Power query failed.'}
        $text=$stdout.GetAwaiter().GetResult();$null=$stderr.GetAwaiter().GetResult()
        if($text.Length -gt 1MB){throw 'Power query output exceeds its bound.'};return $text
    }finally{$p.Dispose()}
}

function Read-NfbPowerInventory {
    $pattern='(?i)[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}'
    $plans=@([regex]::Matches((Invoke-NfbPowerQuery /list),$pattern) | ForEach-Object {$_.Value.ToLowerInvariant()} | Select-Object -Unique)
    $active=@([regex]::Matches((Invoke-NfbPowerQuery /getactivescheme),$pattern))
    if($plans.Count -eq 0 -or $plans.Count -gt 128 -or $active.Count -ne 1){throw 'Power inventory is unavailable or ambiguous.'}
    $guid=$active[0].Value.ToLowerInvariant();if($plans -notcontains $guid){throw 'Active power scheme is missing from the inventory.'}
    return @{ActiveGuid=$guid;Schemes=$plans}
}
function Read-NfbPowerFingerprint { param([string]$Guid)
    Assert-NfbGuid $Guid
    return Get-NfbCanonicalPowerFingerprint (Read-NfbPowerSchemeData $Guid)
}
function Get-NfbCanonicalPowerFingerprint { param($Data)
    Assert-NfbGuid $Data.Guid
    if($Data.Schema -cne 'nfb-power-scheme-data-v1' -or $Data.Complete -isnot [bool] -or -not $Data.Complete -or $Data.Name -isnot [string] -or $Data.Description -isnot [string] -or $Data.Name.Length -gt 32768 -or $Data.Description.Length -gt 32768){throw 'Incomplete power-scheme metadata.'}
    $rows=@($Data.Settings);if($rows.Count -eq 0 -or $rows.Count -gt 1024){throw 'Power settings are empty or exceed capture bounds.'}
    $seen=@{};$canonical=New-Object 'Collections.Generic.List[string]'
    foreach($r in $rows){
        Assert-NfbGuid $r.Subgroup;Assert-NfbGuid $r.Setting
        foreach($index in @($r.AC,$r.DC)){if($index -isnot [uint32] -and $index -isnot [int] -and $index -isnot [long]){throw 'Power index must be an exact integer.'};if($index -lt 0 -or $index -gt [uint32]::MaxValue){throw 'Power index out of range.'}}
        $key=$r.Subgroup+':'+$r.Setting;if($seen.ContainsKey($key)){throw 'Duplicate power-setting capture.'};$seen[$key]=$true
        $canonical.Add($key+':'+([uint32]$r.AC).ToString([Globalization.CultureInfo]::InvariantCulture)+':'+([uint32]$r.DC).ToString([Globalization.CultureInfo]::InvariantCulture))
    }
    $lines=$canonical.ToArray();[Array]::Sort($lines,[StringComparer]::Ordinal)
    # Length-delimited metadata; GUID and enumeration order are excluded so a
    # duplicate can be compared with its template. Names and all AC/DC indices remain.
    $text='nfb-power-fingerprint-v1|'+$Data.Name.Length+':'+$Data.Name+'|'+$Data.Description.Length+':'+$Data.Description+'|'+($lines -join '|')
    $sha=[Security.Cryptography.SHA256]::Create()
    try {$hash=[BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($text))).Replace('-','')}finally{$sha.Dispose()}
    return @{Hash=$hash;Coverage='CompleteCanonicalSettings';SettingsCount=$rows.Count;NativeQualification='UNVERIFIED';Scope='Enumerated GUID settings, exact AC/DC indices, friendly name and description; no security-descriptor or actor-provenance qualification'}
}
function Initialize-NfbPowerReadApi {
    $existing='NfbPowerReadApi' -as [type];if($existing){return $existing}
    $name=New-Object Reflection.AssemblyName('Nfb.PowerRead')
    if($PSVersionTable.PSVersion.Major -le 5){$a=[AppDomain]::CurrentDomain.DefineDynamicAssembly($name,[Reflection.Emit.AssemblyBuilderAccess]::Run)}else{$a=[Reflection.Emit.AssemblyBuilder]::DefineDynamicAssembly($name,[Reflection.Emit.AssemblyBuilderAccess]::Run)}
    $t=$a.DefineDynamicModule('Nfb.PowerRead').DefineType('NfbPowerReadApi',[Reflection.TypeAttributes]'Public, Abstract, Sealed')
    $dll=Join-Path ([Environment]::GetFolderPath([Environment+SpecialFolder]::System)) 'powrprof.dll'
    $definitions=@(
        @{Name='PowerEnumerate';Parameters=[type[]]@([IntPtr],[IntPtr],[IntPtr],[uint32],[uint32],[IntPtr],[uint32].MakeByRefType())},
        @{Name='PowerReadACValueIndex';Parameters=[type[]]@([IntPtr],[IntPtr],[IntPtr],[IntPtr],[uint32].MakeByRefType())},
        @{Name='PowerReadDCValueIndex';Parameters=[type[]]@([IntPtr],[IntPtr],[IntPtr],[IntPtr],[uint32].MakeByRefType())},
        @{Name='PowerReadSettingAttributes';Parameters=[type[]]@([IntPtr],[IntPtr])},
        @{Name='PowerReadFriendlyName';Parameters=[type[]]@([IntPtr],[IntPtr],[IntPtr],[IntPtr],[IntPtr],[uint32].MakeByRefType())},
        @{Name='PowerReadDescription';Parameters=[type[]]@([IntPtr],[IntPtr],[IntPtr],[IntPtr],[IntPtr],[uint32].MakeByRefType())}
    )
    foreach($d in $definitions){$m=$t.DefinePInvokeMethod($d.Name,$dll,$d.Name,[Reflection.MethodAttributes]'Public, Static, PinvokeImpl',[Reflection.CallingConventions]::Standard,[uint32],$d.Parameters,[Runtime.InteropServices.CallingConvention]::Winapi,[Runtime.InteropServices.CharSet]::Unicode);$m.SetImplementationFlags([Reflection.MethodImplAttributes]::PreserveSig)}
    return $t.CreateType()
}
function New-NfbGuidPointer { param([string]$Guid)
    Assert-NfbGuid $Guid;$p=[Runtime.InteropServices.Marshal]::AllocHGlobal(16)
    try{$bytes=([Guid]$Guid).ToByteArray();[Runtime.InteropServices.Marshal]::Copy($bytes,0,$p,16);return $p}catch{[Runtime.InteropServices.Marshal]::FreeHGlobal($p);throw}
}
function Read-NfbPowerElements { param([IntPtr]$Scheme,[IntPtr]$Subgroup,[ValidateSet(17,18)][uint32]$Kind,[Diagnostics.Stopwatch]$Watch)
    $buffer=[Runtime.InteropServices.Marshal]::AllocHGlobal(16)
    try {
        for($i=0;$i -le 1024;$i++){
            if($Watch.Elapsed.TotalSeconds -gt 5){throw 'Power-scheme capture exceeded its cooperative budget.'}
            [uint32]$size=16;$code=[NfbPowerReadApi]::PowerEnumerate([IntPtr]::Zero,$Scheme,$Subgroup,$Kind,$i,$buffer,[ref]$size)
            if($code -eq 259){return}
            if($code -ne 0 -or $size -ne 16 -or $i -eq 1024){throw 'Power enumeration failed or exceeded its bound.'}
            $bytes=New-Object byte[] 16;[Runtime.InteropServices.Marshal]::Copy($buffer,$bytes,0,16);(New-Object Guid(,$bytes)).ToString()
        }
    }finally{[Runtime.InteropServices.Marshal]::FreeHGlobal($buffer)}
}
function Read-NfbPowerLabel { param([IntPtr]$Scheme,[ValidateSet('Name','Description')][string]$Label)
    [uint32]$size=0
    if($Label -eq 'Name'){$code=[NfbPowerReadApi]::PowerReadFriendlyName([IntPtr]::Zero,$Scheme,[IntPtr]::Zero,[IntPtr]::Zero,[IntPtr]::Zero,[ref]$size)}else{$code=[NfbPowerReadApi]::PowerReadDescription([IntPtr]::Zero,$Scheme,[IntPtr]::Zero,[IntPtr]::Zero,[IntPtr]::Zero,[ref]$size)}
    if($code -notin @(0,234) -or $size -lt 2 -or $size -gt 65536 -or $size%2 -ne 0){throw 'Power label is unavailable or exceeds bounds.'}
    $allocated=$size;$buffer=[Runtime.InteropServices.Marshal]::AllocHGlobal([int]$size)
    try {
        if($Label -eq 'Name'){$code=[NfbPowerReadApi]::PowerReadFriendlyName([IntPtr]::Zero,$Scheme,[IntPtr]::Zero,[IntPtr]::Zero,$buffer,[ref]$size)}else{$code=[NfbPowerReadApi]::PowerReadDescription([IntPtr]::Zero,$Scheme,[IntPtr]::Zero,[IntPtr]::Zero,$buffer,[ref]$size)}
        if($code -ne 0 -or $size -lt 2 -or $size -gt $allocated -or $size%2 -ne 0){throw 'Power label read-back failed.'}
        $bytes=New-Object byte[] ([int]$size);[Runtime.InteropServices.Marshal]::Copy($buffer,$bytes,0,[int]$size)
        if($bytes[$size-1] -ne 0 -or $bytes[$size-2] -ne 0){throw 'Power label is not terminated.'}
        return [Text.Encoding]::Unicode.GetString($bytes,0,[int]$size-2)
    }finally{[Runtime.InteropServices.Marshal]::FreeHGlobal($buffer)}
}
function Read-NfbPowerSchemeData { param([string]$Guid)
    Assert-NfbGuid $Guid;$null=Initialize-NfbPowerReadApi;$scheme=New-NfbGuidPointer $Guid;$watch=[Diagnostics.Stopwatch]::StartNew()
    try {
        $name=Read-NfbPowerLabel $scheme Name;$description=Read-NfbPowerLabel $scheme Description
        $groups=@(@(Read-NfbPowerElements $scheme ([IntPtr]::Zero) 17 $watch)+'fea3413e-7e05-4911-9a71-700331f1c294' | Select-Object -Unique)
        if($groups.Count -gt 64){throw 'Power subgroup count exceeds its bound.'};$rows=@()
        foreach($group in $groups){
            $subgroup=New-NfbGuidPointer $group
            try {foreach($setting in @(Read-NfbPowerElements $scheme $subgroup 18 $watch)){
                if($rows.Count -ge 1024 -or $watch.Elapsed.TotalSeconds -gt 5){throw 'Power setting capture exceeded its bound.'}
                $pointer=New-NfbGuidPointer $setting
                try {
                    [uint32]$ac=0;[uint32]$dc=0
                    $a=[NfbPowerReadApi]::PowerReadACValueIndex([IntPtr]::Zero,$scheme,$subgroup,$pointer,[ref]$ac);$d=[NfbPowerReadApi]::PowerReadDCValueIndex([IntPtr]::Zero,$scheme,$subgroup,$pointer,[ref]$dc)
                    if($a -ne 0 -or $d -ne 0){throw 'An enumerated AC/DC index is unavailable; capture is incomplete.'}
                    $rows+=@{Subgroup=$group;Setting=$setting;AC=$ac;DC=$dc}
                }finally{[Runtime.InteropServices.Marshal]::FreeHGlobal($pointer)}
            }}finally{[Runtime.InteropServices.Marshal]::FreeHGlobal($subgroup)}
        }
        return @{Schema='nfb-power-scheme-data-v1';Guid=$Guid;Name=$name;Description=$description;Settings=$rows;Complete=$true}
    }finally{[Runtime.InteropServices.Marshal]::FreeHGlobal($scheme)}
}
function Read-NfbProcessorSettingAttributes { param([string]$Subgroup,[string]$Setting)
    $null=Initialize-NfbPowerReadApi;$subgroupPointer=New-NfbGuidPointer $Subgroup;$settingPointer=New-NfbGuidPointer $Setting
    try{return [uint32][NfbPowerReadApi]::PowerReadSettingAttributes($subgroupPointer,$settingPointer)}finally{[Runtime.InteropServices.Marshal]::FreeHGlobal($subgroupPointer);[Runtime.InteropServices.Marshal]::FreeHGlobal($settingPointer)}
}
function Read-NfbProcessorControlSnapshot {
    # Read-only source allowlist. No setting is unhidden or written here.
    $inventory=Read-NfbPowerInventory
    Assert-NfbGuid $inventory.ActiveGuid
    if(@($inventory.Schemes | Where-Object {$_ -ceq $inventory.ActiveGuid}).Count -ne 1){throw 'The active processor power plan is absent or ambiguous.'}
    $data=Read-NfbPowerSchemeData $inventory.ActiveGuid
    $fingerprint=Get-NfbCanonicalPowerFingerprint $data
    $settings=@{}
    foreach($definition in $script:NfbProcessorSettings.Values){
        $matches=@($data.Settings | Where-Object {$_.Subgroup -ceq $definition.Subgroup -and $_.Setting -ceq $definition.Setting})
        if($matches.Count -gt 1){throw 'Processor setting enumeration contains duplicates.'}
        if($matches.Count -eq 0){
            $settings[$definition.Id]=@{Id=$definition.Id;Version=$definition.Version;Exists=$false;Visibility='UNKNOWN';Attributes=$null;AC=$null;DC=$null;SupportedValueRange=@($definition.Minimum,$definition.Maximum);Status='UNAVAILABLE'}
            continue
        }
        $attributes=Read-NfbProcessorSettingAttributes $definition.Subgroup $definition.Setting
        $hidden=(($attributes -band 1) -ne 0)
        $row=$matches[0]
        $outsideRange=([uint32]$row.AC -lt $definition.Minimum -or [uint32]$row.AC -gt $definition.Maximum -or [uint32]$row.DC -lt $definition.Minimum -or [uint32]$row.DC -gt $definition.Maximum)
        $status='READ_ONLY_OBSERVED';if($hidden){$status='UNAVAILABLE_HIDDEN'}elseif($outsideRange){$status='INVALID_OBSERVED_VALUE'}
        $settings[$definition.Id]=@{Id=$definition.Id;Version=$definition.Version;Exists=$true;Visibility=$(if($hidden){'Hidden'}else{'Exposed'});Attributes=$attributes;AC=[uint32]$row.AC;DC=[uint32]$row.DC;SupportedValueRange=@([uint32]$definition.Minimum,[uint32]$definition.Maximum);Status=$status}
    }
    return @{Schema='nfb-processor-control-snapshot-v1';ActiveGuid=$inventory.ActiveGuid;ActiveFingerprint=$fingerprint.Hash;Coverage=$fingerprint.Coverage;PowerSettings=$settings;NativeMutationStatus='UNVERIFIED_DISABLED';CollectedUtc=[DateTime]::UtcNow.ToString('o')}
}
function New-NfbProcessorOriginalRecord { param($Snapshot,[string]$Id)
    $definition=Get-NfbProcessorSetting $Id
    if(-not $definition -or $Snapshot.Schema -cne 'nfb-processor-control-snapshot-v1' -or $Snapshot.Coverage -cne 'CompleteCanonicalSettings'){throw 'Processor original requires a complete source allowlist snapshot.'}
    Assert-NfbGuid $Snapshot.ActiveGuid;Assert-NfbFingerprint $Snapshot.ActiveFingerprint
    if(-not $Snapshot.PowerSettings.ContainsKey($Id)){throw 'Processor setting is missing from the captured snapshot.'}
    $entry=$Snapshot.PowerSettings[$Id]
    if($entry.Exists -isnot [bool] -or -not $entry.Exists -or $entry.Visibility -cne 'Exposed' -or $entry.Status -cne 'READ_ONLY_OBSERVED' -or $entry.AC -isnot [uint32] -or $entry.DC -isnot [uint32] -or $entry.Attributes -isnot [uint32]){throw 'Processor setting is missing, hidden or does not have exact in-range AC/DC originals.'}
    return [ordered]@{Schema='nfb-processor-original-v1';Id=$definition.Id;Version=$definition.Version;Scope='Machine';ActiveGuid=$Snapshot.ActiveGuid;ActiveFingerprint=$Snapshot.ActiveFingerprint;Subgroup=$definition.Subgroup;Setting=$definition.Setting;Exists=$true;AC=[uint32]$entry.AC;DC=[uint32]$entry.DC;Attributes=[uint32]$entry.Attributes;Visibility=$entry.Visibility;CreatedUtc=[DateTime]::UtcNow.ToString('o')}
}
function Get-NfbCompletePowerFingerprint { param([string]$Guid)
    $f=Read-NfbPowerFingerprint $Guid
    if($f.Coverage -cne 'CompleteCanonicalSettings'){throw 'Complete canonical power-scheme fingerprint adapter is unqualified.'};Assert-NfbFingerprint $f.Hash;return $f.Hash
}
function Write-NfbPowerAction { param([ValidateSet('Duplicate','Activate','Delete')][string]$Action,[string]$Guid,[string]$Destination)
    Assert-NfbNativeQualification
    Assert-NfbGuid $Guid
    $args=@();switch($Action){'Duplicate'{Assert-NfbGuid $Destination;$args=@('/duplicatescheme',$Guid,$Destination)} 'Activate'{$args=@('/setactive',$Guid)} 'Delete'{$args=@('/delete',$Guid)}}
    # Only source-selected switches and validated GUIDs; never shell or JSON commands.
    $p=New-Object Diagnostics.Process
    try {
        $p.StartInfo.FileName=Join-Path ([Environment]::GetFolderPath([Environment+SpecialFolder]::System)) 'powercfg.exe'
        $p.StartInfo.Arguments=$args -join ' ';$p.StartInfo.UseShellExecute=$false;$p.StartInfo.CreateNoWindow=$true
        $p.StartInfo.RedirectStandardOutput=$true;$p.StartInfo.RedirectStandardError=$true
        $null=$p.Start();$stdout=$p.StandardOutput.ReadToEndAsync();$stderr=$p.StandardError.ReadToEndAsync()
        if(-not $p.WaitForExit(5000)){$p.Kill();throw 'Power action timed out; durable recovery must determine its actual effect.'}
        $p.WaitForExit();$null=$stdout.GetAwaiter().GetResult();$null=$stderr.GetAwaiter().GetResult()
        if($p.ExitCode -ne 0){throw 'Power action failed.'}
    }finally{$p.Dispose()}
}

function Initialize-NfbPreferenceApi {
    $existing='NfbPreferenceApi' -as [type];if($existing){return $existing}
    $name=New-Object Reflection.AssemblyName('Nfb.Preferences')
    if($PSVersionTable.PSVersion.Major -le 5){$a=[AppDomain]::CurrentDomain.DefineDynamicAssembly($name,[Reflection.Emit.AssemblyBuilderAccess]::Run)}else{$a=[Reflection.Emit.AssemblyBuilder]::DefineDynamicAssembly($name,[Reflection.Emit.AssemblyBuilderAccess]::Run)}
    $t=$a.DefineDynamicModule('Nfb.Preferences').DefineType('NfbPreferenceApi',[Reflection.TypeAttributes]'Public, Abstract, Sealed')
    $m=$t.DefinePInvokeMethod('SystemParametersInfo',(Join-Path ([Environment]::GetFolderPath([Environment+SpecialFolder]::System)) 'user32.dll'),'SystemParametersInfoW',[Reflection.MethodAttributes]'Public, Static, PinvokeImpl',[Reflection.CallingConventions]::Standard,[bool],[type[]]@([uint32],[uint32],[IntPtr],[uint32]),[Runtime.InteropServices.CallingConvention]::Winapi,[Runtime.InteropServices.CharSet]::Unicode)
    $m.SetImplementationFlags([Reflection.MethodImplAttributes]::PreserveSig);return $t.CreateType()
}
function Get-NfbPreferenceAction { param([ValidateSet('MenuAnimation','ClientAreaAnimation')][string]$Preference)
    if($Preference -eq 'MenuAnimation'){return @{Get=[uint32]0x1002;Set=[uint32]0x1003}}
    return @{Get=[uint32]0x1042;Set=[uint32]0x1043}
}
function Read-NfbAnimationPreference { param([ValidateSet('MenuAnimation','ClientAreaAnimation')][string]$Preference)
    $null=Initialize-NfbPreferenceApi;$action=Get-NfbPreferenceAction $Preference;$pointer=[Runtime.InteropServices.Marshal]::AllocHGlobal(4)
    try {[Runtime.InteropServices.Marshal]::WriteInt32($pointer,0);if(-not [NfbPreferenceApi]::SystemParametersInfo($action.Get,0,$pointer,0)){throw 'Animation preference query failed.'};return ([Runtime.InteropServices.Marshal]::ReadInt32($pointer) -ne 0)}finally{[Runtime.InteropServices.Marshal]::FreeHGlobal($pointer)}
}
function Write-NfbAnimationPreference { param([ValidateSet('MenuAnimation','ClientAreaAnimation')][string]$Preference,[bool]$Value)
    Assert-NfbNativeQualification
    $null=Initialize-NfbPreferenceApi;$action=Get-NfbPreferenceAction $Preference
    if(-not [NfbPreferenceApi]::SystemParametersInfo($action.Set,0,[IntPtr][int]$Value,3)){throw 'Animation preference write failed.'}
}

function Assert-NfbCandidateJournal { param($Journal,$Contract)
    if($Journal.Schema -cne 'nfb-native-journal-v1' -or $Journal.Id -cne $Contract.Id -or ($Journal.Version -isnot [int] -and $Journal.Version -isnot [long]) -or $Journal.Version -ne $Contract.Version -or $Journal.Identity -cne (Get-NfbIdentity) -or $Journal.Machine -cne [Environment]::MachineName){throw 'Native recovery identity, machine or contract mismatch.'}
    if($Journal.Transaction -cnotmatch '^[a-f0-9]{32}$' -or $Journal.State -notin @('Prepared','Creating','Created','Applying','Applied','Restoring','Restored','RecoveryRequired')){throw 'Invalid native transaction or phase.'}
    $o=$Journal.Original
    if($o.WriteIntentAcknowledged -isnot [bool] -or ($Journal.State -in @('Applying','Applied') -and -not $o.WriteIntentAcknowledged) -or ($Journal.State -in @('Prepared','Creating','Created') -and $o.WriteIntentAcknowledged)){throw 'Native write-intent phase is invalid.'}
    if($Contract.Kind -eq 'PowerScheme'){
        foreach($g in @($o.ActiveGuid,$o.TargetGuid)){Assert-NfbGuid $g};foreach($f in @($o.ActiveFingerprint,$o.TargetFingerprint)){Assert-NfbFingerprint $f}
        if($o.TargetExisted -isnot [bool] -or $o.CreationAcknowledged -isnot [bool]){throw 'Invalid scheme ownership flags.'}
        if($o.TargetExisted -and $o.CreationAcknowledged){throw 'Existing schemes cannot be application-created.'}
        if(-not $o.TargetExisted -and $Journal.State -in @('Created','Applying','Applied') -and -not $o.CreationAcknowledged){throw 'A created scheme requires durable ownership before activation.'}
        if(-not $o.TargetExisted){Assert-NfbGuid $o.TemplateGuid;if($o.TargetGuid -ceq $o.ActiveGuid -or $o.TargetGuid -ceq $o.TemplateGuid){throw 'Created scheme GUID collides with an original.'}}
    }elseif($Contract.Kind -eq 'AnimationPreference'){
        if($o.Preference -cnotin $Contract.Preferences -or $o.Value -isnot [bool] -or $o.Desired -isnot [bool]){throw 'Animation recovery is outside the fixed preference contract.'}
    }else{throw 'Unknown native recovery kind.'}
}

function Test-NfbCandidateState { param($Journal,[switch]$Restored)
    $o=$Journal.Original;$contract=Get-NfbContract $Journal.Id
    if($contract.Kind -eq 'AnimationPreference'){$expected=$o.Desired;if($Restored){$expected=$o.Value};return ((Read-NfbAnimationPreference $o.Preference) -eq $expected)}
    $inventory=Read-NfbPowerInventory;$active=$o.TargetGuid;if($Restored){$active=$o.ActiveGuid}
    if($inventory.ActiveGuid -cne $active -or $inventory.Schemes -notcontains $o.ActiveGuid -or (Get-NfbCompletePowerFingerprint $o.ActiveGuid) -cne $o.ActiveFingerprint){return $false}
    if($Restored -and -not $o.TargetExisted){return ($inventory.Schemes -notcontains $o.TargetGuid)}
    return ($inventory.Schemes -contains $o.TargetGuid -and (Get-NfbCompletePowerFingerprint $o.TargetGuid) -ceq $o.TargetFingerprint)
}

function Restore-NfbCandidateJournal { param($Journal)
    $contract=Get-NfbContract $Journal.Id;Assert-NfbCandidateJournal $Journal $contract
    $null=Assert-NfbCandidateContext $contract $Journal
    $o=$Journal.Original
    if($contract.Kind -eq 'AnimationPreference'){
        $current=Read-NfbAnimationPreference $o.Preference
        if(-not $o.WriteIntentAcknowledged -and $current -ne $o.Value){throw 'No durable animation write intent; externally changed preference cannot be restored.'}
        if($current -ne $o.Value -and $current -ne $o.Desired){throw 'Animation preference drift requires review.'}
        $Journal.State='Restoring';Save-NfbJournal $Journal
        if($current -ne $o.Value){$null=Assert-NfbCandidateContext $contract $Journal;Write-NfbAnimationPreference $o.Preference $o.Value}
    }else{
        $inventory=Read-NfbPowerInventory
        if(-not $o.WriteIntentAcknowledged -and $inventory.ActiveGuid -cne $o.ActiveGuid){throw 'No durable activation intent; externally selected scheme cannot be restored.'}
        if($inventory.ActiveGuid -cnotin @($o.ActiveGuid,$o.TargetGuid)){throw 'Active scheme changed outside the transaction; no recovery write.'}
        if($inventory.Schemes -notcontains $o.ActiveGuid -or (Get-NfbCompletePowerFingerprint $o.ActiveGuid) -cne $o.ActiveFingerprint){throw 'Original scheme is missing or externally modified.'}
        if($inventory.Schemes -contains $o.TargetGuid){
            if(-not $o.TargetExisted -and -not $o.CreationAcknowledged){throw 'Creation was interrupted before durable ownership; orphan requires independent administrator review.'}
            if((Get-NfbCompletePowerFingerprint $o.TargetGuid) -cne $o.TargetFingerprint){throw 'Target scheme settings changed; deletion or restoration is suspended.'}
        }elseif($o.TargetExisted){throw 'Existing target scheme is missing.'}
        $Journal.State='Restoring';Save-NfbJournal $Journal
        if($inventory.ActiveGuid -cne $o.ActiveGuid){$null=Assert-NfbCandidateContext $contract $Journal;Write-NfbPowerAction Activate $o.ActiveGuid}
        if((Read-NfbPowerInventory).ActiveGuid -cne $o.ActiveGuid){throw 'Original active scheme read-back failed.'}
        if(-not $o.TargetExisted -and (Read-NfbPowerInventory).Schemes -contains $o.TargetGuid){
            $null=Assert-NfbCandidateContext $contract $Journal
            if((Read-NfbPowerInventory).ActiveGuid -ceq $o.TargetGuid -or (Get-NfbCompletePowerFingerprint $o.TargetGuid) -cne $o.TargetFingerprint){throw 'Created scheme changed during restoration.'}
            Write-NfbPowerAction Delete $o.TargetGuid
        }
    }
    if(-not (Test-NfbCandidateState $Journal -Restored)){throw 'Native restoration read-back failed.'}
    $Journal.State='Restored';Save-NfbJournal $Journal
}
