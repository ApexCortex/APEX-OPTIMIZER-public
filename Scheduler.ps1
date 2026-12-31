#Requires -Version 5.1
# A protected installer/broker owns task registration. The GUI cannot supply actions.
function ConvertTo-NfbXmlText { param([string]$Text) return [Security.SecurityElement]::Escape($Text) }

function New-NfbTaskSpec { param($Approval,$Paths)
    Assert-NfbApproval $Approval $Approval.Scope $Approval.Identity
    $sid=$Approval.Identity
    $machine=$Approval.Scope -eq 'Machine'
    $name='Logon-'+$sid; $logon='InteractiveToken'; $level='LeastPrivilege'
    $trigger='<LogonTrigger><Enabled>true</Enabled><UserId>'+ $sid +'</UserId><Delay>PT10S</Delay></LogonTrigger>'
    if ($machine) { $name='Machine-Startup'; $logon='ServiceAccount'; $level='HighestAvailable'; $trigger='<BootTrigger><Enabled>true</Enabled><Delay>PT30S</Delay></BootTrigger>' }
    foreach ($path in @($Paths.Code,$Paths.Host)) {
        if (-not [IO.Path]::IsPathRooted($path) -or $path -match '["\r\n]' -or $path.StartsWith('\\')) { throw 'Invalid installed task action path.' }
    }
    $runner=Join-Path $Paths.Code 'Startup-Runner.ps1'
    $arguments='-NoLogo -NoProfile -NonInteractive -File "'+$runner+'" -Scope '+$Approval.Scope+' -Identity '+$sid
    $sddl='O:BAG:BAD:P(A;;GA;;;SY)(A;;GA;;;BA)'
    if (-not $machine) { $sddl+='(A;;GRGX;;;'+$sid+')' }
    $uri='urn:apexoptimizer:startup:v1:'+ (Get-NfbTextDigest ($Approval.ApprovalId+':'+$Approval.Revision+':'+$arguments))
    $command=ConvertTo-NfbXmlText $Paths.Host; $argsXml=ConvertTo-NfbXmlText $arguments; $working=ConvertTo-NfbXmlText $Paths.Code
    $xml=@"
<Task version="1.4" xmlns="http://schemas.microsoft.com/windows/2004/02/mit/task"><RegistrationInfo><URI>$uri</URI></RegistrationInfo><Triggers>$trigger</Triggers><Principals><Principal id="NfbPrincipal"><UserId>$sid</UserId><LogonType>$logon</LogonType><RunLevel>$level</RunLevel></Principal></Principals><Settings><MultipleInstancesPolicy>IgnoreNew</MultipleInstancesPolicy><DisallowStartIfOnBatteries>false</DisallowStartIfOnBatteries><StopIfGoingOnBatteries>false</StopIfGoingOnBatteries><AllowHardTerminate>true</AllowHardTerminate><StartWhenAvailable>false</StartWhenAvailable><RunOnlyIfNetworkAvailable>false</RunOnlyIfNetworkAvailable><AllowStartOnDemand>true</AllowStartOnDemand><Enabled>false</Enabled><Hidden>true</Hidden><RunOnlyIfIdle>false</RunOnlyIfIdle><WakeToRun>false</WakeToRun><ExecutionTimeLimit>PT30S</ExecutionTimeLimit><Priority>7</Priority></Settings><Actions Context="NfbPrincipal"><Exec><Command>$command</Command><Arguments>$argsXml</Arguments><WorkingDirectory>$working</WorkingDirectory></Exec></Actions></Task>
"@
    return @{ Name=$name; Folder='\ApexOptimizer'; Xml=$xml; Sddl=$sddl; Scope=$Approval.Scope; Identity=$sid; ApprovalId=$Approval.ApprovalId }
}

function ConvertTo-NfbTaskCanonicalXml { param([string]$Text,[bool]$Enabled)
    if ($Text.Length -gt 65536) { throw 'Task XML exceeds its bound.' }
    $settings=New-Object Xml.XmlReaderSettings; $settings.DtdProcessing=[Xml.DtdProcessing]::Prohibit; $settings.XmlResolver=$null
    $reader=[Xml.XmlReader]::Create((New-Object IO.StringReader($Text)),$settings)
    try { $doc=New-Object Xml.XmlDocument; $doc.XmlResolver=$null; $doc.Load($reader) } finally { $reader.Dispose() }
    $ns=New-Object Xml.XmlNamespaceManager($doc.NameTable); $ns.AddNamespace('t','http://schemas.microsoft.com/windows/2004/02/mit/task')
    $node=$doc.SelectSingleNode('/t:Task/t:Settings/t:Enabled',$ns)
    if (-not $node -or $node.InnerText -cne $Enabled.ToString().ToLowerInvariant()) { throw 'Unexpected task enablement.' }
    # Only Enabled is allowed to vary. Extra actions, triggers, credentials, settings
    # or scheduler normalization that is not yet qualified all fail closed.
    $node.InnerText='false'
    return $doc.DocumentElement.OuterXml
}

function Assert-NfbTaskMatches { param($Actual,$Spec,[bool]$Enabled)
    if (-not $Actual -or $Actual.Name -cne $Spec.Name -or $Actual.Enabled -ne $Enabled) { throw 'Scheduled task identity or state mismatch.' }
    $actualSd=New-Object Security.AccessControl.RawSecurityDescriptor($Actual.Sddl)
    $expectedSd=New-Object Security.AccessControl.RawSecurityDescriptor($Spec.Sddl)
    if ($actualSd.GetSddlForm([Security.AccessControl.AccessControlSections]::All) -cne $expectedSd.GetSddlForm([Security.AccessControl.AccessControlSections]::All)) { throw 'Scheduled task security descriptor mismatch.' }
    if ((ConvertTo-NfbTaskCanonicalXml $Actual.Xml $Enabled) -cne (ConvertTo-NfbTaskCanonicalXml $Spec.Xml $false)) { throw 'Scheduled task definition mismatch; foreign or changed tasks are never overwritten.' }
}

function Invoke-NfbSchedulerAdapter { param([ValidateSet('Read','Create','Enable','Disable','Remove')][string]$Operation,$Spec)
    Assert-NfbStartupQualified # No COM connection or registration in development builds.
    $service=New-Object -ComObject 'Schedule.Service'; $service.Connect()
    $folderSddl='O:BAG:BAD:P(A;;GA;;;SY)(A;;GA;;;BA)(A;;GRGX;;;AU)'
    $folder=$null
    try { $folder=$service.GetFolder($Spec.Folder) } catch {
        if ($_.Exception.HResult -ne -2147024894 -and (-not $_.Exception.InnerException -or $_.Exception.InnerException.HResult -ne -2147024894)) { throw }
        if ($Operation -eq 'Read') { return $null }
        if ($Operation -ne 'Create') { throw 'Task folder is missing.' }
        $folder=$service.GetFolder('\').CreateFolder('ApexOptimizer',$folderSddl)
    }
    $actualFolder=New-Object Security.AccessControl.RawSecurityDescriptor($folder.GetSecurityDescriptor(7))
    $expectedFolder=New-Object Security.AccessControl.RawSecurityDescriptor($folderSddl)
    if ($actualFolder.GetSddlForm('All') -cne $expectedFolder.GetSddlForm('All')) { throw 'Scheduler folder protection does not match the installation contract.' }
    switch ($Operation) {
        'Read' {
            try { $task=$folder.GetTask($Spec.Name) } catch {
                if ($_.Exception.HResult -eq -2147024894 -or ($_.Exception.InnerException -and $_.Exception.InnerException.HResult -eq -2147024894)) { return $null }; throw
            }
            return @{ Name=$task.Name; Xml=$task.Xml; Enabled=[bool]$task.Enabled; Sddl=$task.GetSecurityDescriptor(7) }
        }
        'Create' {
            $logon=3; if ($Spec.Scope -eq 'Machine') { $logon=5 }
            # TASK_CREATE (2), not CREATE_OR_UPDATE: a racing foreign task cannot be replaced.
            $null=$folder.RegisterTask($Spec.Name,$Spec.Xml,2,$Spec.Identity,$null,$logon,$Spec.Sddl)
        }
        'Enable' { $folder.GetTask($Spec.Name).Enabled=$true }
        'Disable' { $folder.GetTask($Spec.Name).Enabled=$false }
        'Remove' { $folder.DeleteTask($Spec.Name,0) }
    }
}

function Sync-NfbStartupTask { param([ValidateSet('Register','Verify','Remove')][string]$Action,[ValidateSet('Machine','CurrentUser')][string]$Scope,[string]$Sid)
    Assert-NfbStartupQualified
    $paths=Get-NfbInstalledPaths $Scope $Sid; Assert-NfbInstalledRuntime $paths
    $approval=Read-NfbApproval $paths.Policy $Scope $Sid
    $spec=New-NfbTaskSpec $approval $paths
    if ($Action -eq 'Register') {
        $resolved=Resolve-NfbApprovedPlan $approval
        if ($resolved.Plan.Rejected.Count) { throw 'Task activation requires every approved profile to pass ownership, dependency and compatibility planning.' }
    }
    if ($Action -ne 'Verify') {
        $identity=Get-NfbExecutionIdentity
        if (-not $identity.Elevated) { throw 'Task changes require the protected elevated broker.' }
        Assert-NfbSensitiveAuthorization ('Task'+$Action) $Sid (Get-NfbTextDigest $spec.Xml)
    }
    $actual=Invoke-NfbSchedulerAdapter Read $spec
    if ($actual) {
        Assert-NfbTaskMatches $actual $spec ([bool]$actual.Enabled)
        if ($Action -eq 'Remove') {
            Invoke-NfbSchedulerAdapter Disable $spec
            Assert-NfbTaskMatches (Invoke-NfbSchedulerAdapter Read $spec) $spec $false
            Invoke-NfbSchedulerAdapter Remove $spec
            if (Invoke-NfbSchedulerAdapter Read $spec) { throw 'Task removal read-back failed.' }
            return @{ Status='Removed' }
        }
        if ($Action -eq 'Verify') { return @{ Status='Verified'; Enabled=$actual.Enabled } }
        if (-not $actual.Enabled) { throw 'Existing disabled task requires explicit recovery review; registration will not reactivate it.' }
        return @{ Status='Unchanged'; Enabled=$true }
    }
    if ($Action -eq 'Remove') { return @{ Status='Absent' } }
    if ($Action -eq 'Verify') { throw 'Scheduled task is missing.' }
    # Create disabled, read back definition and ACL, then enable and verify again.
    Invoke-NfbSchedulerAdapter Create $spec
    try {
        Assert-NfbTaskMatches (Invoke-NfbSchedulerAdapter Read $spec) $spec $false
        Invoke-NfbSchedulerAdapter Enable $spec
        Assert-NfbTaskMatches (Invoke-NfbSchedulerAdapter Read $spec) $spec $true
    } catch {
        try { Invoke-NfbSchedulerAdapter Disable $spec } catch { throw 'Task verification and emergency disable both failed. Administrator recovery is required.' }
        throw
    }
    return @{ Status='Registered'; Enabled=$true }
}
