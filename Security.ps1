#Requires -Version 5.1
# OS permissions are the boundary. Application authentication never grants OS rights.
function Get-NfbStartupQualification { return $false } # Release gate: disposable Windows qualification is outstanding.

function Assert-NfbStartupQualified {
    if (-not (Get-NfbStartupQualification)) { throw 'Startup deployment is blocked pending disposable Windows security qualification.' }
}

function Get-NfbExecutionIdentity {
    $identity=[Security.Principal.WindowsIdentity]::GetCurrent()
    $principal=New-Object Security.Principal.WindowsPrincipal($identity)
    return @{ Sid=$identity.User.Value; System=$identity.IsSystem; Elevated=$principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) }
}

function Assert-NfbExecutionIdentity { param([ValidateSet('Machine','CurrentUser')][string]$Scope,[string]$Sid)
    $identity=Get-NfbExecutionIdentity
    if ($Scope -eq 'Machine') {
        if ($Sid -cne 'S-1-5-18' -or -not $identity.System) { throw 'Machine execution requires SYSTEM and machine-only contracts.' }
    } elseif ($identity.System -or $identity.Elevated -or $identity.Sid -cne $Sid) {
        throw 'User reconciliation requires the exact unelevated interactive user.'
    }
}

function Assert-NfbSid { param([string]$Sid)
    if ($Sid -cne 'S-1-5-18' -and $Sid -notmatch '^S-1-5-21-\d+-\d+-\d+-\d+$') { throw 'Unsupported identity identifier.' }
    $null=New-Object Security.Principal.SecurityIdentifier($Sid)
}

function Get-NfbTrustedWriters {
    return @('S-1-5-18','S-1-5-32-544','S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464')
}

function Assert-NfbAclDescriptor { param($Acl,[string[]]$TrustedWriters)
    $owner=$Acl.GetOwner([Security.Principal.SecurityIdentifier]).Value
    if ($TrustedWriters -notcontains $owner) { throw 'Untrusted filesystem owner.' }
    $raw=New-Object Security.AccessControl.RawSecurityDescriptor($Acl.GetSecurityDescriptorBinaryForm(),0)
    if ($null -eq $raw.DiscretionaryAcl) { throw 'A null discretionary ACL is unsafe.' }
    $writeMask=[Security.AccessControl.FileSystemRights]::Write -bor [Security.AccessControl.FileSystemRights]::Delete -bor [Security.AccessControl.FileSystemRights]::DeleteSubdirectoriesAndFiles -bor [Security.AccessControl.FileSystemRights]::ChangePermissions -bor [Security.AccessControl.FileSystemRights]::TakeOwnership
    foreach ($rule in $Acl.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier])) {
        if ($rule.PropagationFlags -band [Security.AccessControl.PropagationFlags]::InheritOnly) { continue }
        if ($rule.AccessControlType -eq [Security.AccessControl.AccessControlType]::Allow -and ($rule.FileSystemRights -band $writeMask) -and $TrustedWriters -notcontains $rule.IdentityReference.Value) {
            throw 'An untrusted principal can modify or replace a protected path.'
        }
    }
}

function Assert-NfbProtectedPath { param([string]$Path,[string[]]$AdditionalWriters=@())
    if ($Path -notmatch '^[A-Za-z]:\\' -or $Path.StartsWith('\\') -or $Path.Substring(2).Contains(':')) { throw 'Only local absolute paths without alternate streams are allowed.' }
    $candidate=[IO.Path]::GetFullPath($Path)
    $trusted=@(Get-NfbTrustedWriters)+$AdditionalWriters
    while ($candidate) {
        $item=Get-Item -LiteralPath $candidate -Force -ErrorAction Stop
        if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Protected paths cannot traverse reparse points.' }
        Assert-NfbAclDescriptor (Get-Acl -LiteralPath $candidate -ErrorAction Stop) $trusted
        $parent=[IO.Path]::GetDirectoryName($candidate)
        if ($parent -eq $candidate) { break }; $candidate=$parent
    }
}

function Get-NfbInstalledPaths { param([ValidateSet('Machine','CurrentUser')][string]$Scope,[string]$Sid)
    Assert-NfbSid $Sid
    $code=Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'ApexOptimizer'
    $data=Join-Path ([Environment]::GetFolderPath('CommonApplicationData')) 'ApexOptimizer'
    $name=$Scope+'-'+$Sid
    $state=Join-Path $data ('State\'+$name)
    if ($Scope -eq 'CurrentUser') { $state=Get-NfbRecoveryRoot }
    $policyFolder=Join-Path $data ('Policies\'+$name)
    return @{ Code=$code; PolicyFolder=$policyFolder; Policy=(Join-Path $policyFolder 'approval.json'); State=$state; Host=(Join-Path ([Environment]::GetFolderPath('Windows')) 'System32\WindowsPowerShell\v1.0\powershell.exe') }
}

function Assert-NfbInstalledRuntime { param($Paths)
    Assert-NfbStartupQualified
    if (Get-Command Get-NfbActiveDeployment -ErrorAction SilentlyContinue) {
        $null=Assert-NfbDeploymentPayload (Get-NfbActiveDeployment) (Get-NfbDeploymentPaths)
        Assert-NfbProtectedPath (Join-Path $Paths.Code 'Startup-Runner.ps1')
        Assert-NfbProtectedPath $Paths.Host; Assert-NfbProtectedPath $Paths.Policy
        return
    }
    foreach ($name in @('Startup-Runner.ps1','Core.ps1','TweakCatalog.ps1','Contracts.ps1','Recovery.ps1','Planning.ps1','Governor.ps1','Security.ps1','Ownership.ps1','Startup.ps1','Scheduler.ps1')) {
        Assert-NfbProtectedPath (Join-Path $Paths.Code $name)
    }
    Assert-NfbProtectedPath $Paths.Host
    Assert-NfbProtectedPath $Paths.Policy
}

function Assert-NfbSensitiveAuthorization { param([string]$Action,[string]$Sid,[string]$Digest)
    # Future OS-authenticated broker/password provider must bind action, SID and digest,
    # enforce expiry and single use, and verify the calling Windows token. No JSON token
    # or caller-supplied scriptblock is accepted as authentication.
    if (-not (Get-Command Use-NfbAuthorization -ErrorAction SilentlyContinue) -or -not (Get-Variable NfbBrokerAuthorization -Scope Script -ErrorAction SilentlyContinue)) { throw "Authorization provider is not enrolled: $Action." }
    if (-not (Use-NfbAuthorization $script:NfbBrokerAuthorization $Action $Sid $Digest)) { throw 'Authorization was refused.' }
    $script:NfbBrokerAuthorization=$null # A capability is not reused even if the following operation fails.
}

function Get-NfbTextDigest { param([string]$Text)
    $hash=[Security.Cryptography.SHA256]::Create()
    try { return ([BitConverter]::ToString($hash.ComputeHash([Text.Encoding]::UTF8.GetBytes($Text)))).Replace('-','') }
    finally { $hash.Dispose() }
}

function Read-NfbBoundedJson { param([string]$Path,[int]$MaximumBytes=262144)
    # Read the same bounded file handle; a changing file cannot cause an unbounded read.
    $stream=New-Object IO.FileStream($Path,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
    try {
        if ($stream.Length -gt $MaximumBytes) { throw 'Data record exceeds its size limit.' }
        $reader=New-Object IO.StreamReader($stream,[Text.Encoding]::UTF8,$true)
        try {
            $json=$reader.ReadToEnd()
            if ((Get-Command ConvertFrom-Json).Parameters.ContainsKey('DateKind')) { return ConvertFrom-Json -InputObject $json -DateKind String -ErrorAction Stop }
            return ConvertFrom-Json -InputObject $json -ErrorAction Stop
        } finally { $reader.Dispose() }
    } finally { $stream.Dispose() }
}
