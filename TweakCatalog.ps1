#region --- TweakCatalog.ps1 - Data Definitions (v24.1) ---

 $script:Analyzers = @(
    'Invoke-AnalyzerInterrupt',
    'Invoke-AnalyzerStorage',
    'Invoke-AnalyzerMemory',
    'Invoke-AnalyzerDriver',
    'Invoke-AnalyzerUSB'
 )

 $script:ProtectedServices = @(
    'WlanSvc','NativeWifiP','Dhcp','iphlpsvc','netman','nsi','NlaSvc','bthserv','BthAvctpSvc','BthHFSrv','BTAGService','BluetoothUserService*','InstallService','ClipSVC','LicenseManager','wlidsvc','wuauserv','WpnUserService*','CoreMessaging','AppXSvc','StateRepository','AppReadiness','DoSvc','UsoSvc','BITS','CryptSvc','MSIServer','TrustedInstaller','StorSvc','tiledatamodelsvc','ClickToRunSvc','osppsvc','sppsvc','sppuinotify','BrokerInfrastructure','Schedule','SystemEventsBroker','UserManager','ProfSvc','EventLog','Winmgmt','RpcSs','RpcEptMapper','LSM','SENS','WinDefend','Sense','WdNisSvc','SecurityHealthService','FontCache','FrameServer','camsvc','CertPropSvc','Power','DeviceInstall','DcomLaunch','BFE','MpsSvc','SamSs','Netlogon','TimeBrokerSvc','Themes','DesktopWindowManager','WinHttpAutoProxySvc','WerSvc','Audiosrv','AudioEndpointBuilder'
)
 $script:SafeToDisableServices = @('DiagTrack','dmwappushservice','RetailDemo','TrkWks','WMPNetworkSvc','WbioSrvc','ScDeviceEnum','SCardSvr','ScPolicySvc')
 $script:OptionalServices = @('lfsvc','MapsBroker','PcaSvc','WpnService','WalletService','wcncsvc','XblAuthManager','XblGameSave')
 $script:ExtraServicesToDisable = @('MicrosoftEdgeUpdate*','RemoteRegistry','RemoteAccess','SharedAccess','DevicePickerSvc','OneSyncSvc*')
 $script:AppxBloatware = @('*BingNews*','*BingWeather*','*BingFinance*','*BingSports*','*CandyCrush*','*BubbleWitch*','*Solitaire*','*Minecraft*','*DisneyMagicKingdoms*','*HiddenCity*','*DragonManiaLegends*','*MarchOfEmpires*','*Asphalt8Airborne*','*Office.OneNote*','*Microsoft.3DBuilder*','*Microsoft.549981C3F5F10*','*Microsoft.Windows.Cortana*','*Microsoft.Xbox*','*Microsoft.BingTranslator*','*Microsoft.FreshPaint*','*Microsoft.NetworkSpeedTest*','*Microsoft.Print3D*','*Microsoft.SkypeApp*','*Microsoft.Whiteboard*','*SpotifyAB.SpotifyMusic*','*Disney.37852FC22D2CE*','*Microsoft.ZuneMusic*','*Microsoft.ZuneVideo*')
 $script:AppxWhitelist = @('Microsoft.WindowsStore','Microsoft.StorePurchaseApp','Microsoft.AppInstaller','Microsoft.WindowsCalculator','Microsoft.WindowsCamera','Microsoft.Windows.Photos','Microsoft.WindowsScan','Microsoft.WindowsSoundRecorder','Microsoft.WindowsTerminal','Microsoft.MicrosoftStickyNotes','Microsoft.ScreenSketch','Microsoft.MicrosoftOfficeHub','Microsoft.OneConnect','Microsoft.People','Microsoft.WindowsMaps','Microsoft.WindowsCommunicationsApps','Microsoft.WindowsFeedbackHub','Microsoft.GetHelp','Microsoft.Getstarted','Microsoft.SecHealthUI','Microsoft.AccountsControl','Microsoft.LockApp','Microsoft.Windows.ShellExperienceHost','Microsoft.VCLibs*','Microsoft.UI.Xaml*')

 $script:TweakCatalog = [ordered]@{
    'Privacy & Telemetry' = @(
        @{ Name='DisableXbox'; Desc='Disable Xbox background services'; Risk='Low'; Default=$false; Dependencies=@(); Workload=@('Office','LowEnd'); RecommendedFor=@('Office','LowEnd') }
        @{ Name='RemoveXbox'; Desc='Remove Xbox AppX packages'; Risk='Medium'; Default=$false; Dependencies=@('DisableXbox'); Workload=@('Office','LowEnd'); RecommendedFor=@('Office','LowEnd') }
        @{ Name='DisableErrorReporting'; Desc='Disable Windows Error Reporting'; Risk='Low'; Default=$true; Dependencies=@() }
        @{ Name='DisableEdgePrelaunch'; Desc='Disable Edge prelaunch'; Risk='Low'; Default=$true; Dependencies=@() }
        @{ Name='DisableLockScreen'; Desc='Disable lock screen'; Risk='Low'; Default=$false; Dependencies=@() }
        @{ Name='DisableNotifications'; Desc='Disable toast notifications'; Risk='Low'; Default=$false; Dependencies=@() }
        @{ Name='DisableStoreAutoUpdate'; Desc='Disable Store auto-update'; Risk='Low'; Default=$true; Dependencies=@() }
        @{ Name='DisableWin11ContextMenu'; Desc='Restore classic context menu'; Risk='Low'; Default=$false; Dependencies=@(); SupportedWindowsBuilds=@(22000..99999) }
        @{ Name='DisableStartMenuWebSearch'; Desc='Disable Start web search'; Risk='Low'; Default=$true; Dependencies=@() }
        @{ Name='DisableStoreBackgroundDownloads'; Desc='Stop Store bg downloads'; Risk='Low'; Default=$false; Dependencies=@() }
        @{ Name='DisableCortana'; Desc='Disable Cortana'; Risk='Low'; Default=$true; Dependencies=@() }
        @{ Name='DisableWidgets'; Desc='Disable Windows Widgets taskbar icon and service'; Risk='Low'; Default=$false; Dependencies=@(); Experimental=$false; RequiresReboot=$false; SecurityImpact='Low' }
        @{ Name='DisableCopilot'; Desc='Disable Microsoft Copilot taskbar icon and policy'; Risk='Low'; Default=$false; Dependencies=@(); Experimental=$false; RequiresReboot=$false; SecurityImpact='Low' }
        @{ Name='DisablePhoneLink'; Desc='Disable Phone Link app background processes'; Risk='Low'; Default=$false; Dependencies=@(); Experimental=$false; RequiresReboot=$false; SecurityImpact='Low' }
        @{ Name='DisableTeamsAutoStart'; Desc='Disable Microsoft Teams auto-start'; Risk='Low'; Default=$false; Dependencies=@(); Experimental=$false; RequiresReboot=$false; SecurityImpact='Low' }
        @{ Name='DisableOEMTelemetry'; Desc='Disable known OEM telemetry services (Dell, HP, etc.)'; Risk='Low'; Default=$false; Dependencies=@(); Experimental=$false; RequiresReboot=$false; SecurityImpact='Low' }
    )
    'Network & DNS' = @(
        @{ Name='SetDns'; Desc='Set Cloudflare DNS'; Risk='Low'; Default=$false; Dependencies=@() }
        @{ Name='NetworkLatency'; Desc='Latency tuning (CTCP,RSS)'; Risk='Low'; Default=$true; Dependencies=@(); Workload=@('Gaming','Workstation'); RecommendedFor=@('Gaming') }
        @{ Name='EnableTcpNoDelay'; Desc='Enable TCP NoDelay'; Risk='Low'; Default=$true; Dependencies=@(); Workload=@('Gaming'); RecommendedFor=@('Gaming') }
        @{ Name='DnsCacheOptimize'; Desc='Reduce DNS cache TTL'; Risk='Low'; Default=$true; Dependencies=@() }
        @{ Name='FlushDns'; Desc='Flush DNS cache'; Risk='Low'; Default=$true; Dependencies=@() }
        @{ Name='OptimizeTCP'; Desc='Tune TCP parameters'; Risk='Low'; Default=$true; Dependencies=@(); Workload=@('Gaming','Workstation'); RecommendedFor=@('Gaming','Workstation') }
    )
    'Network MTU' = @(
        @{ Name='OptimizeMTU'; Desc='Find and set optimal MTU'; Risk='Low'; Default=$false; Dependencies=@(); Workload=@('Gaming'); RecommendedFor=@('Gaming') }
    )
    'Power & Devices' = @(
        @{ Name='UltimatePerformance'; Desc='Enable Ultimate Performance plan'; Risk='Low'; Default=$false; Dependencies=@(); DeviceType='Desktop'; Conflicts=@('HighPerformancePower'); Workload=@('Gaming','Workstation'); RecommendedFor=@('Gaming','Workstation') }
        @{ Name='DisableCoreParking'; Desc='Disable CPU core parking (min 100%)'; Risk='Low'; Default=$false; Dependencies=@(); DeviceType='Desktop'; Workload=@('Gaming','Workstation'); RecommendedFor=@('Gaming','Workstation') }
        @{ Name='HighPerformancePower'; Desc='Set High Performance plan'; Risk='Low'; Default=$false; Dependencies=@(); Conflicts=@('UltimatePerformance') }
        @{ Name='UnlockPowerPlans'; Desc='Unlock hidden power plans'; Risk='Low'; Default=$false; Dependencies=@() }
        @{ Name='DisableModernStandby'; Desc='Disable Modern Standby'; Risk='Medium'; Default=$false; Dependencies=@(); DeviceType='Laptop'; RecommendedFor=@('Gaming','Workstation','Office') }
        @{ Name='DisableHibernation'; Desc='Disable hibernation'; Risk='Medium'; Default=$false; Dependencies=@() }
        @{ Name='DisablePowerThrottling'; Desc='Disable power throttling'; Risk='Low'; Default=$true; Dependencies=@() }
        @{ Name='DisableUsbSuspend'; Desc='Disable USB Selective Suspend'; Risk='Low'; Default=$true; Dependencies=@() }
        @{ Name='DisablePciLinkStatePM'; Desc='Disable PCIe Link State PM'; Risk='Low'; Default=$true; Dependencies=@() }
        @{ Name='NvmePerformanceMode'; Desc='NVMe idle = performance'; Risk='Low'; Default=$true; Dependencies=@(); StorageType='NVMe'; RecommendedFor=@('Gaming','Workstation','Office','LowEnd') }
        @{ Name='DisableSuperFetch'; Desc='Disable SysMain (SSD)'; Risk='Low'; Default=$false; Dependencies=@(); StorageType='SSD'; RecommendedFor=@('Gaming','Workstation','Office','LowEnd') }
        @{ Name='EnableNumLock'; Desc='Enable NumLock at boot'; Risk='Low'; Default=$true; Dependencies=@() }
    )
    'Performance & CPU' = @(
        @{ Name='DisableMemoryCompression'; Desc='Disable memory compression'; Risk='Medium'; Default=$false; Dependencies=@(); MinimumRAM=16; Workload=@('Gaming','Workstation'); RecommendedFor=@('Gaming','Workstation') }
        @{ Name='ExtraVisualTrim'; Desc='Disable drag contents, smooth scroll'; Risk='Low'; Default=$true; Dependencies=@() }
        @{ Name='DisableFastStartup'; Desc='Disable Fast Startup'; Risk='Low'; Default=$false; Dependencies=@() }
        @{ Name='DisablePrefetch'; Desc='Disable Prefetch (SSD)'; Risk='Low'; Default=$false; Dependencies=@(); StorageType='SSD'; RecommendedFor=@('Gaming','Workstation','Office','LowEnd') }
        @{ Name='Disable8Dot3'; Desc='Disable NTFS 8.3 names'; Risk='Low'; Default=$true; Dependencies=@() }
        @{ Name='LargeSystemCache'; Desc='Large System Cache (8GB+)'; Risk='Low'; Default=$false; Dependencies=@(); MinimumRAM=8; Workload=@('Workstation'); RecommendedFor=@('Workstation') }
        @{ Name='DisableBootTrace'; Desc='Disable ReadyBoot trace'; Risk='Low'; Default=$true; Dependencies=@() }
        @{ Name='EnableLargePages'; Desc='Enable large page support'; Risk='Low'; Default=$false; Dependencies=@(); Workload=@('Gaming','Workstation'); RecommendedFor=@('Gaming','Workstation') }
        @{ Name='IncreaseFontCache'; Desc='Increase font cache size'; Risk='Low'; Default=$false; Dependencies=@() }
    )
    'Extra Performance' = @(
        @{ Name='NtfsMemoryUsage'; Desc='Increase NTFS Memory Usage (8GB+)'; Risk='Low'; Default=$false; Dependencies=@(); MinimumRAM=8; Workload=@('Workstation','Gaming'); RecommendedFor=@('Workstation','Gaming') }
        @{ Name='NtfsMftZone'; Desc='Increase MFT Zone Reservation'; Risk='Low'; Default=$true; Dependencies=@() }
        @{ Name='IoPageLockLimit'; Desc='Increase I/O Page Lock Limit (8GB+)'; Risk='Low'; Default=$false; Dependencies=@(); MinimumRAM=8; Workload=@('Workstation','Gaming'); RecommendedFor=@('Workstation','Gaming') }
        @{ Name='EnableHAGS'; Desc='Enable Hardware GPU Scheduling'; Risk='Low'; Default=$false; Dependencies=@(); DeviceType='Desktop'; Workload=@('Gaming'); RecommendedFor=@('Gaming') }
    )
    'GPU & Display' = @(
        @{ Name='DisableVSync'; Desc='Disable VSync globally'; Risk='Medium'; Default=$false; Dependencies=@(); Workload=@('Gaming'); RecommendedFor=@('Gaming') }
        @{ Name='ForceMaxRefreshRate'; Desc='Force max refresh rate'; Risk='Low'; Default=$true; Dependencies=@(); Workload=@('Gaming'); RecommendedFor=@('Gaming') }
    )
    'Visual Effects' = @(
        @{ Name='ReduceExplorerStartupDelay'; Desc='Explorer startup delay = 0'; Risk='Low'; Default=$true; Dependencies=@() }
        @{ Name='DisableStartupSound'; Desc='Disable Windows startup sound'; Risk='Low'; Default=$false; Dependencies=@() }
    )
    'Cleanup' = @(
        @{ Name='RemoveBloatware'; Desc='Remove UWP bloatware'; Risk='Medium'; Default=$false; Dependencies=@() }
        @{ Name='CleanSystemDrive'; Desc='Clean Temp, Windows.old, Logs'; Risk='High'; Default=$false; Dependencies=@() }
        @{ Name='ClearWUCache'; Desc='Clear WU cache'; Risk='Low'; Default=$true; Dependencies=@() }
        @{ Name='DisableIndexingAll'; Desc='Disable Search indexing'; Risk='High'; Default=$false; Dependencies=@(); Workload=@('LowEnd','Gaming'); RecommendedFor=@('LowEnd') }
        @{ Name='DisableSearchService'; Desc='Disable Windows Search svc'; Risk='Medium'; Default=$false; Dependencies=@(); Workload=@('LowEnd','Gaming'); RecommendedFor=@('LowEnd') }
    )
    'Services & Startup' = @(
        @{ Name='DisableOneDriveAutostart'; Desc='Disable OneDrive autostart'; Risk='Low'; Default=$true; Dependencies=@() }
        @{ Name='DisablePrintSpooler'; Desc='Disable Print Spooler'; Risk='Medium'; Default=$false; Dependencies=@() }
        @{ Name='DisableOptionalServices'; Desc='Disable optional services'; Risk='Medium'; Default=$false; Dependencies=@() }
        @{ Name='DisableExtraServices'; Desc='Disable extra services (Edge Upd)'; Risk='Medium'; Default=$true; Dependencies=@() }
        @{ Name='DisableSharedAccess'; Desc='Disable SharedAccess (ICS)'; Risk='Low'; Default=$true; Dependencies=@() }
        @{ Name='DisableFaxService'; Desc='Disable Fax service'; Risk='Low'; Default=$false; Dependencies=@(); Experimental=$false; RequiresReboot=$false; SecurityImpact='Low' }
        @{ Name='DisableOfflineFiles'; Desc='Disable Offline Files service'; Risk='Low'; Default=$false; Dependencies=@(); Experimental=$false; RequiresReboot=$false; SecurityImpact='Low' }
        @{ Name='DisableSmartCard'; Desc='Disable Smart Card service'; Risk='Low'; Default=$false; Dependencies=@(); Experimental=$false; RequiresReboot=$false; SecurityImpact='Medium' }
        @{ Name='DisableWindowsInsider'; Desc='Disable Windows Insider service'; Risk='Low'; Default=$false; Dependencies=@(); Experimental=$false; RequiresReboot=$false; SecurityImpact='Low' }
        @{ Name='DisableSecondaryLogon'; Desc='Disable Secondary Logon service'; Risk='Low'; Default=$false; Dependencies=@(); Experimental=$false; RequiresReboot=$false; SecurityImpact='Low' }
    )
    'Windows Update' = @(
        @{ Name='PauseUpdates'; Desc='Pause updates 35 days'; Risk='Low'; Default=$false; Dependencies=@() }
        @{ Name='DisableWindowsUpdates'; Desc='Disable auto updates'; Risk='High'; Default=$false; Dependencies=@() }
    )
    'Safety & Diagnostics' = @(
        @{ Name='DisableDefenderArchiveScan'; Desc='Disable Defender archive scan'; Risk='Medium'; Default=$false; Dependencies=@(); Workload=@('Gaming','Workstation'); RecommendedFor=@('Gaming','Workstation') }
    )
    'Advanced Installations' = @(
        @{ Name='DownloadWpd'; Desc='Download and run WPD app'; Risk='Low'; Default=$false; Dependencies=@() }
        @{ Name='DownloadOoShutUp'; Desc='Download and run O&O ShutUp10'; Risk='Low'; Default=$false; Dependencies=@() }
    )
}

# Apply default metadata safely using dictionary keys
# (Loop variables use an nfb* prefix and are script-qualified on purpose:
#  a plain top-level `$t` would clobber the $script:Fonts font table because
#  PowerShell variable names are case-insensitive - this was the v24.1 GUI crash.)
foreach ($nfbCat in $script:TweakCatalog.Keys) {
    for ($nfbI = 0; $nfbI -lt $script:TweakCatalog[$nfbCat].Count; $nfbI++) {
        $nfbTw = $script:TweakCatalog[$nfbCat][$nfbI]
        if (-not $nfbTw.Contains('Risk')) { $nfbTw['Risk'] = 'Low' }
        if (-not $nfbTw.Contains('RequiresReboot')) { $nfbTw['RequiresReboot'] = $false }
        if (-not $nfbTw.Contains('RequiresLogoff')) { $nfbTw['RequiresLogoff'] = $false }
        if (-not $nfbTw.Contains('RequiresAdmin')) { $nfbTw['RequiresAdmin'] = $true }
        if (-not $nfbTw.Contains('CanAutoRestore')) { $nfbTw['CanAutoRestore'] = $true }
        if (-not $nfbTw.Contains('Experimental')) { $nfbTw['Experimental'] = $false }
        if (-not $nfbTw.Contains('SecurityImpact')) { $nfbTw['SecurityImpact'] = 'Low' }
        if (-not $nfbTw.Contains('Default')) { $nfbTw['Default'] = $false }
        # Phase 2 - Metadata Expansion placeholders
        if (-not $nfbTw.Contains('Actions')) { $nfbTw['Actions'] = @() }
        if (-not $nfbTw.Contains('CapabilityRequirements')) { $nfbTw['CapabilityRequirements'] = @() }
        if (-not $nfbTw.Contains('PerformanceBenefit')) { $nfbTw['PerformanceBenefit'] = 'Low' }
        if (-not $nfbTw.Contains('LatencyBenefit')) { $nfbTw['LatencyBenefit'] = 'Low' }
        if (-not $nfbTw.Contains('BatteryImpact')) { $nfbTw['BatteryImpact'] = 'Low' }
        if (-not $nfbTw.Contains('Tags')) { $nfbTw['Tags'] = @() }
    }
}
 $script:TweakCatalog['Power & Devices'] | Where-Object { $_.Name -eq 'DisableModernStandby' } | ForEach-Object { $_['RequiresReboot'] = $true }
 $script:TweakCatalog['Power & Devices'] | Where-Object { $_.Name -eq 'DisableHibernation' } | ForEach-Object { $_['RequiresReboot'] = $true }
 $script:TweakCatalog['Performance & CPU'] | Where-Object { $_.Name -eq 'DisableMemoryCompression' } | ForEach-Object { $_['RequiresReboot'] = $true }
 $script:TweakCatalog['Cleanup'] | Where-Object { $_.Name -eq 'CleanSystemDrive' } | ForEach-Object { $_['CanAutoRestore'] = $false; $_['SecurityImpact'] = 'High' }
 $script:TweakCatalog['Windows Update'] | Where-Object { $_.Name -eq 'DisableWindowsUpdates' } | ForEach-Object { $_['SecurityImpact'] = 'High' }

 $script:TweakTips = @{
    'DisableXbox' = "Disables Xbox background services (XboxGipSvc, XboxNetApiSvc, XblGameSave) to free up resources if you don't use Xbox features."
    'RemoveXbox' = "Completely removes Xbox AppX packages from the system. Cannot be easily reversed without reinstalling from the Store. Depends on DisableXbox."
    'DisableErrorReporting' = "Prevents Windows Error Reporting from sending crash data to Microsoft. May hide some error dialogs."
    'DisableEdgePrelaunch' = "Stops Microsoft Edge from preloading in the background to save memory and CPU."
    'DisableLockScreen' = "Skips the lock screen when booting or locking the PC, going straight to the login screen."
    'DisableNotifications' = "Disables Windows toast notifications and the WpnService to reduce interruptions."
    'DisableStoreAutoUpdate' = "Prevents the Microsoft Store from automatically downloading updates for apps in the background."
    'DisableWin11ContextMenu' = "Restores the classic Windows 10 style context menu instead of the new Windows 11 simplified one."
    'DisableStartMenuWebSearch' = "Stops Windows Search from querying the internet when you search in the Start Menu."
    'DisableStoreBackgroundDownloads' = "Prevents Store apps from downloading content in the background."
    'DisableCortana' = "Fully disables the Cortana digital assistant service."
    'DisableWidgets' = "Hides the Windows Widgets icon from the taskbar and disables the underlying news and interests policy."
    'DisableCopilot' = "Removes the Microsoft Copilot taskbar icon and applies a group policy to turn off Windows Copilot."
    'DisablePhoneLink' = "Disables the Phone Link (Your Phone) app background processes and sync integration."
    'DisableTeamsAutoStart' = "Removes Microsoft Teams (personal) from the Windows startup sequence so it doesn't run in the background."
    'DisableOEMTelemetry' = "Disables known OEM telemetry and update services (Dell, HP, Lenovo, etc.) if they are present on the system."
    'SetDns' = "Sets your DNS servers to Cloudflare (1.1.1.1) for potentially faster and more private browsing."
    'NetworkLatency' = "Applies network latency tuning (CTCP, RSS) which can improve ping in online games."
    'EnableTcpNoDelay' = "Disables Nagle's Algorithm (TCP NoDelay) to reduce network buffering latency."
    'DnsCacheOptimize' = "Reduces the DNS cache TTL to 300 seconds for faster domain name resolution updates."
    'FlushDns' = "Flushes the current DNS resolver cache."
    'OptimizeTCP' = "Tunes TCP receive window and scaling parameters for potentially higher throughput."
    'OptimizeMTU' = "Pings to find and sets the optimal Maximum Transmission Unit (MTU) for your network adapters."
    'UltimatePerformance' = "Enables the hidden Ultimate Performance power plan for maximum performance at the cost of power usage."
    'DisableCoreParking' = "Disables CPU core parking, keeping all cores active to reduce latency."
    'HighPerformancePower' = "Sets the active power plan to High Performance."
    'UnlockPowerPlans' = "Unlocks hidden advanced power settings and plans in the Control Panel."
    'DisableModernStandby' = "Disables Modern Standby (S0 Low Power Idle), reverting to traditional S3 sleep. May cause issues on some laptops."
    'DisableHibernation' = "Disables hibernation and deletes hiberfil.sys to save disk space."
    'DisablePowerThrottling' = "Prevents Windows from throttling background processes, useful for VMs or high-load systems."
    'DisableUsbSuspend' = "Disables USB Selective Suspend to prevent USB devices from going to sleep."
    'DisablePciLinkStatePM' = "Disables PCI Express Link State Power Management to reduce latency with PCIe devices."
    'NvmePerformanceMode' = "Sets the NVMe idle power mode to performance (0) instead of power saving."
    'DisableSuperFetch' = "Disables SysMain (SuperFetch), recommended for SSDs as it can cause unnecessary wear."
    'EnableNumLock' = "Enables NumLock by default at system boot."
    'DisableMemoryCompression' = "Disables Windows memory compression. Only recommended for systems with 16GB+ RAM."
    'ExtraVisualTrim' = "Disables drag full windows and smooth scrolling for a more responsive UI feel."
    'DisableFastStartup' = "Disables Windows Fast Startup, which can cause dual-boot issues and hide system updates."
    'DisablePrefetch' = "Disables Prefetch, recommended for SSDs."
    'Disable8Dot3' = "Disables NTFS 8.3 short filename creation to improve file system performance."
    'LargeSystemCache' = "Enables Large System Cache. Server optimization for systems with 8GB+ RAM. Overrides core default."
    'DisableBootTrace' = "Disables ReadyBoot boot tracing to save a tiny amount of CPU on boot."
    'EnableLargePages' = "Enables large page memory allocation for applications that support it (e.g., SQL Server, some games). May require the 'Lock Pages in Memory' user right to take full effect."
    'IncreaseFontCache' = "Increases the system font cache size, which can reduce UI lag when displaying many fonts. Safe and low-risk."
    'NtfsMemoryUsage' = "Increases NTFS memory usage for better file system caching. Recommended for 8GB+ RAM."
    'NtfsMftZone' = "Increases MFT Zone Reservation to reduce Master File Table fragmentation over time."
    'IoPageLockLimit' = "Increases the I/O Page Lock Limit to 1MB for better disk read/write performance. Recommended for 8GB+ RAM."
    'EnableHAGS' = "Enables Hardware-Accelerated GPU Scheduling to reduce input latency. May cause driver issues on older GPUs."
    'DisableVSync' = "Disables VSync globally in the registry for NVIDIA/AMD GPUs."
    'ForceMaxRefreshRate' = "Forces the maximum supported refresh rate on all connected monitors."
    'ReduceExplorerStartupDelay' = "Reduces the Windows Explorer startup delay to 0ms."
    'DisableStartupSound' = "Disables the Windows startup sound."
    'RemoveBloatware' = "Removes pre-installed UWP bloatware (Bing, Candy Crush, etc.) for all users."
    'CleanSystemDrive' = "Cleans Temp, Windows.old, and Event Logs permanently. Cannot be reversed."
    'ClearWUCache' = "Clears the Windows Update cache to free up disk space."
    'DisableIndexingAll' = "Disables Windows Search indexing on all drives. Search will be slower but CPU usage will drop."
    'DisableSearchService' = "Disables the Windows Search service entirely. Cortana and Start Menu search will not work."
    'DisableOneDriveAutostart' = "Removes OneDrive from the Windows startup sequence."
    'DisablePrintSpooler' = "Disables the Print Spooler service. Only use if you have no printers."
    'DisableOptionalServices' = "Disables optional services like Maps, Wallet, etc."
    'DisableExtraServices' = "Disables extra services like Edge Update, RemoteRegistry, and SharedAccess."
    'DisableSharedAccess' = "Disables SharedAccess (Internet Connection Sharing)."
    'DisableFaxService' = "Disables the Fax service. Safe to disable if you don't use a fax modem."
    'DisableOfflineFiles' = "Disables the Offline Files service (CscService). Safe to disable if you don't use offline file sync."
    'DisableSmartCard' = "Disables the Smart Card service. Safe to disable if you don't use smart cards for authentication."
    'DisableWindowsInsider' = "Disables the Windows Insider Service. Safe to disable if you are not enrolled in the Insider Program."
    'DisableSecondaryLogon' = "Disables the Secondary Logon service. Safe to disable if you don't run processes as different users."
    'PauseUpdates' = "Pauses Windows Updates for 35 days using registry settings."
    'DisableWindowsUpdates' = "Completely disables automatic Windows Updates. Not recommended for average users."
    'DisableDefenderArchiveScan' = "Disables Windows Defender scanning of archive files to save CPU."
    'DownloadWpd' = "Downloads the latest portable version of WPD to '%ProgramData%\APEX-OPTIMIZER\Tools' and runs it. Portable version - no installation required."
    'DownloadOoShutUp' = "Downloads the latest portable version of O&O ShutUp10++ to '%ProgramData%\APEX-OPTIMIZER\Tools' and runs it. Portable version - no installation required."
}

 $script:CoreSections = [ordered]@{
    'CpuMemory'  = 'CPU & Memory (priority, scheduling, MMCSS)'
    'SSD'        = 'SSD Optimizations (TRIM, disable defrag)'
    'Network'    = 'Network (QoS, throttling, DNS cache)'
    'Visual'     = 'Visual Effects (disable animations, transparency)'
    'Telemetry'  = 'Privacy & Telemetry (disable tracking)'
    'Background' = 'Background & Startup (disable Game DVR)'
    'Services'   = 'Services (disable safe-to-disable)'
    'Game'       = 'Game Optimizations (Game Mode, mouse accel)'
    'WindowsUpdate' = 'Windows Update (defer, exclude drivers)'
}

 $script:CoreTips = @{
    'CpuMemory'  = "Optimizes CPU priority, system responsiveness, and multimedia scheduling for foreground tasks."
    'SSD'        = "Applies SSD-specific optimizations like enabling TRIM and disabling scheduled defrag."
    'Network'    = "Applies baseline network optimizations like reducing network throttling."
    'Visual'     = "Applies visual effect tweaks for best performance (disables animations, transparency)."
    'Telemetry'  = "Disables Windows tracking, telemetry, and Cortana."
    'Background' = "Disables background apps and Game DVR."
    'Services'   = "Disables safe-to-disable services like DiagTrack and RetailDemo."
    'Game'       = "Applies game mode settings and disables mouse acceleration."
    'WindowsUpdate' = "Defers feature updates for 365 days and quality updates for 35 days. Excludes driver updates."
}

 $script:TweakMap = @{
    'DisableXbox'={Tweak-DisableXbox}; 'RemoveXbox'={Tweak-RemoveXbox}; 'DisableErrorReporting'={Tweak-DisableErrorReporting}
    'DisableEdgePrelaunch'={Tweak-DisableEdgePrelaunch}; 'DisableLockScreen'={Tweak-DisableLockScreen}; 'DisableNotifications'={Tweak-DisableNotifications}
    'DisableStoreAutoUpdate'={Tweak-DisableStoreAutoUpdate}; 'DisableWin11ContextMenu'={Tweak-DisableWin11ContextMenu}; 'DisableStartMenuWebSearch'={Tweak-DisableStartMenuWebSearch}
    'DisableStoreBackgroundDownloads'={Tweak-DisableStoreBackgroundDownloads}; 'DisableCortana'={Tweak-DisableCortana}; 'SetDns'={Tweak-SetDns}
    'NetworkLatency'={Tweak-NetworkLatency}; 'EnableTcpNoDelay'={Tweak-EnableTcpNoDelay}; 'DnsCacheOptimize'={Tweak-DnsCacheOptimize}
    'FlushDns'={Tweak-FlushDns}; 'OptimizeTCP'={Tweak-OptimizeTCP}; 'OptimizeMTU'={Tweak-OptimizeMTU}
    'UltimatePerformance'={Tweak-UltimatePerformance}; 'DisableCoreParking'={Tweak-DisableCoreParking}; 'HighPerformancePower'={Tweak-HighPerformancePower}
    'UnlockPowerPlans'={Tweak-UnlockPowerPlans}; 'DisableModernStandby'={Tweak-DisableModernStandby}; 'DisableHibernation'={Tweak-DisableHibernation}
    'DisablePowerThrottling'={Tweak-DisablePowerThrottling}; 'DisableUsbSuspend'={Tweak-DisableUsbSuspend}; 'DisablePciLinkStatePM'={Tweak-DisablePciLinkStatePM}
    'NvmePerformanceMode'={Tweak-NvmePerformanceMode}; 'DisableSuperFetch'={Tweak-DisableSuperFetch}; 'EnableNumLock'={Tweak-EnableNumLock}
    'DisableMemoryCompression'={Tweak-DisableMemoryCompression}; 'ExtraVisualTrim'={Tweak-ExtraVisualTrim}; 'DisableFastStartup'={Tweak-DisableFastStartup}
    'DisablePrefetch'={Tweak-DisablePrefetch}; 'Disable8Dot3'={Tweak-Disable8Dot3}; 'LargeSystemCache'={Tweak-LargeSystemCache}
    'DisableBootTrace'={Tweak-DisableBootTrace}; 'EnableLargePages'={Tweak-EnableLargePages}; 'IncreaseFontCache'={Tweak-IncreaseFontCache}
    'NtfsMemoryUsage'={Tweak-NtfsMemoryUsage}; 'NtfsMftZone'={Tweak-NtfsMftZone}; 'IoPageLockLimit'={Tweak-IoPageLockLimit}
    'EnableHAGS'={Tweak-EnableHAGS}; 'DisableVSync'={Tweak-DisableVSync}; 'ForceMaxRefreshRate'={Tweak-ForceMaxRefreshRate}
    'ReduceExplorerStartupDelay'={Tweak-ReduceExplorerStartupDelay}; 'DisableStartupSound'={Tweak-DisableStartupSound}; 'RemoveBloatware'={Tweak-RemoveBloatware}
    'CleanSystemDrive'={Tweak-CleanSystemDrive}; 'ClearWUCache'={Tweak-ClearWUCache}; 'DisableIndexingAll'={Tweak-DisableIndexingAll}
    'DisableSearchService'={Tweak-DisableSearchService}; 'DisableOneDriveAutostart'={Tweak-DisableOneDriveAutostart}; 'DisablePrintSpooler'={Tweak-DisablePrintSpooler}
    'DisableOptionalServices'={Tweak-DisableOptionalServices}; 'DisableExtraServices'={Tweak-DisableExtraServices}; 'DisableSharedAccess'={Tweak-DisableSharedAccess}
    'PauseUpdates'={Tweak-PauseUpdates}; 'DisableWindowsUpdates'={Tweak-DisableWindowsUpdates}; 'DisableDefenderArchiveScan'={Tweak-DisableDefenderArchiveScan}
    'DownloadWpd'={Tweak-DownloadWpd}; 'DownloadOoShutUp'={Tweak-DownloadOoShutUp}
    'DisableWidgets'={Tweak-DisableWidgets}; 'DisableCopilot'={Tweak-DisableCopilot}; 'DisablePhoneLink'={Tweak-DisablePhoneLink}
    'DisableTeamsAutoStart'={Tweak-DisableTeamsAutoStart}; 'DisableOEMTelemetry'={Tweak-DisableOEMTelemetry}
    'DisableFaxService'={Tweak-DisableFaxService}; 'DisableOfflineFiles'={Tweak-DisableOfflineFiles}; 'DisableSmartCard'={Tweak-DisableSmartCard}
    'DisableWindowsInsider'={Tweak-DisableWindowsInsider}; 'DisableSecondaryLogon'={Tweak-DisableSecondaryLogon}
}

 $script:CoreSectionMap = @{
    'CpuMemory'={Set-CpuMemoryOptimizations}; 'SSD'={Optimize-SSD}; 'Network'={Set-NetworkOptimizations}
    'Visual'={Set-VisualEffects}; 'Telemetry'={Disable-Telemetry}; 'Background'={Set-BackgroundStartupApps}
    'Services'={Set-ServiceOptimizations}; 'Game'={Set-GameOptimizations}; 'WindowsUpdate'={Set-WindowsUpdate}
}

  $script:GuiTabCategoryMap = [ordered]@{
      'Performance' = @('Core','Performance & CPU','Extra Performance')
      'Stability'   = @('Core','System','Cleanup','Services & Startup','Visual Effects')
      'Gaming'      = @('Core','GPU & Display','Network MTU')
      'Memory'      = @('Core','Performance & CPU')
      'Storage'     = @('Core','SSD','Cleanup')
      'Network'     = @('Core','Network & DNS','Network MTU')
      'Advanced'    = @('Power & Devices','Advanced Installations','Safety & Diagnostics','Windows Update','Privacy & Telemetry')
      'Logs'        = @()
  }

  $script:GuiLatencyTweaks = @('NetworkLatency','EnableTcpNoDelay','OptimizeTCP','OptimizeMTU','DisableCoreParking','DisableUsbSuspend','DisablePciLinkStatePM','DisablePowerThrottling','DisableModernStandby','DisableHibernation','UltimatePerformance','HighPerformancePower','UnlockPowerPlans','NvmePerformanceMode','DisableSuperFetch','EnableNumLock')
  $script:GuiMemoryTweaks = @('DisableMemoryCompression','LargeSystemCache','EnableLargePages','IncreaseFontCache','NtfsMemoryUsage','IoPageLockLimit','DisablePrefetch','Disable8Dot3','DisableBootTrace','ExtraVisualTrim','DisableFastStartup')
  $script:GuiStorageTweaks = @('NvmePerformanceMode','DisableSuperFetch','DisablePrefetch','Disable8Dot3','NtfsMemoryUsage','NtfsMftZone','IoPageLockLimit','DisableIndexingAll','DisableSearchService','CleanSystemDrive','ClearWUCache','RemoveBloatware')
  $script:GuiPowerTweaks = @('UltimatePerformance','HighPerformancePower','UnlockPowerPlans','DisableModernStandby','DisableHibernation','DisablePowerThrottling','DisableUsbSuspend','DisablePciLinkStatePM','NvmePerformanceMode','DisableSuperFetch','EnableNumLock')

#endregion

# -- Cyber GUI Expansion: compute Tabs + RiskScore + runtime fields --

# Build reverse mapping: for each catalog category, which sidebar tabs include it?
# (All loop variables are nfb-prefixed - see the note above the default-metadata loop.)
$nfbCatToTabs = @{}
foreach ($nfbTab in $script:GuiTabCategoryMap.Keys) {
    foreach ($nfbCatName in $script:GuiTabCategoryMap[$nfbTab]) {
        if (-not $nfbCatToTabs.ContainsKey($nfbCatName)) { $nfbCatToTabs[$nfbCatName] = @() }
        $nfbCatToTabs[$nfbCatName] = @($nfbCatToTabs[$nfbCatName]) + $nfbTab
    }
}

# Assign Tabs, RiskScore, Status, Selected to every tweak
foreach ($nfbCat in $script:TweakCatalog.Keys) {
    for ($nfbI = 0; $nfbI -lt $script:TweakCatalog[$nfbCat].Count; $nfbI++) {
        $nfbTw = $script:TweakCatalog[$nfbCat][$nfbI]

        # Tabs - which sidebar categories this tweak belongs to
        $nfbTabs = @()
        if ($nfbCatToTabs.ContainsKey($nfbCat)) { $nfbTabs = @($nfbCatToTabs[$nfbCat]) | Sort-Object -Unique }
        if ($nfbCat -eq 'Core') {
            $nfbTabs = @('Performance','Stability','Gaming','Memory','Storage','Network') | Sort-Object -Unique
        }
        $nfbTw['Tabs'] = @($nfbTabs)

        # RiskScore - 0-100 numerical score
        $nfbScore = 12
        switch ($nfbTw.Risk) { 'Low' { $nfbScore = 12 } 'Medium' { $nfbScore = 42 } 'High' { $nfbScore = 72 } default { $nfbScore = 12 } }
        if (-not $nfbTw.CanAutoRestore) { $nfbScore += 18 }
        switch ($nfbTw.SecurityImpact) { 'Low' { $nfbScore += 0 } 'Medium' { $nfbScore += 10 } 'High' { $nfbScore += 22 } default { $nfbScore += 0 } }
        if ($nfbTw.RequiresReboot) { $nfbScore += 12 }
        if ($nfbTw.Experimental) { $nfbScore += 6 }
        if ($nfbScore -lt 0) { $nfbScore = 0 }
        if ($nfbScore -gt 100) { $nfbScore = 100 }
        $nfbTw['RiskScore'] = $nfbScore

        # Runtime fields
        if (-not $nfbTw.Contains('Status')) { $nfbTw['Status'] = 'Idle' }
        if (-not $nfbTw.Contains('Selected')) { $nfbTw['Selected'] = [bool]$nfbTw.Default }
        if (-not $nfbTw.Contains('Incompatible')) { $nfbTw['Incompatible'] = $false }
        if (-not $nfbTw.Contains('Recommended')) { $nfbTw['Recommended'] = [bool]$nfbTw.Default }
    }
}

#endregion
