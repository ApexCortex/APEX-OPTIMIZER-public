#Requires -Version 5.1
# Cryptography uses .NET primitives. Windows ACLs and caller tokens remain the boundary.
function Get-NfbBrokerQualification { return $false } # Independent architecture and OS integration review required.

function Assert-NfbBrokerHost {
    if (-not (Get-NfbBrokerQualification)) { throw 'Authentication broker deployment is not qualified.' }
    $actor=Get-NfbExecutionIdentity
    if (-not $actor.Elevated -or $actor.System) { throw 'The interactive elevated administrator broker is required.' }
    $paths=Get-NfbDeploymentPaths
    Assert-NfbProtectedPath $paths.Code
    Assert-NfbProtectedPath $paths.Auth
    $manifest=Get-NfbRecoveryDeployment
    $slot=Assert-NfbDeploymentPayload $manifest $paths
    if ([IO.Path]::GetFullPath((Split-Path ${function:Assert-NfbBrokerHost}.File -Parent)) -cne [IO.Path]::GetFullPath($slot)) { throw 'The broker is not running from the verified independent recovery payload.' }
    return $actor
}

function Get-NfbEpoch { return [long][Math]::Floor(([DateTime]::UtcNow-[DateTime]::SpecifyKind([DateTime]'1970-01-01',[DateTimeKind]::Utc)).TotalSeconds) }

function New-NfbRandomBytes { param([ValidateRange(16,64)][int]$Count=32)
    $buffer=New-Object byte[] $Count; $rng=[Security.Cryptography.RandomNumberGenerator]::Create()
    try { $rng.GetBytes($buffer); return ,$buffer } finally { $rng.Dispose() }
}

function Test-NfbFixedWorkEqual { param([byte[]]$Left,[byte[]]$Right)
    if ($null -eq $Left -or $null -eq $Right -or $Left.Length -ne $Right.Length) { return $false }
    $different=0
    for ($i=0; $i -lt $Left.Length; $i++) { $different=$different -bor ($Left[$i] -bxor $Right[$i]) }
    return $different -eq 0 # Fixed work for equal lengths; no managed-runtime timing guarantee is claimed.
}

function ConvertTo-NfbCanonicalData { param($Value)
    if ($null -eq $Value) { return 'null' }
    if ($Value -is [string]) { return ConvertTo-Json -InputObject $Value -Compress }
    if ($Value -is [bool]) { return $Value.ToString().ToLowerInvariant() }
    if ($Value -is [byte] -or $Value -is [int] -or $Value -is [long]) { return $Value.ToString([Globalization.CultureInfo]::InvariantCulture) }
    if ($Value -is [Collections.IDictionary] -or $Value -is [pscustomobject]) {
        $names=@(); if ($Value -is [Collections.IDictionary]) { $names=@($Value.Keys) } else { $names=@($Value.PSObject.Properties.Name) }
        [Array]::Sort($names,[StringComparer]::Ordinal)
        $parts=@(foreach ($name in $names) {
            if ($name -isnot [string]) { throw 'Canonical data keys must be strings.' }
            $item=$null; if ($Value -is [Collections.IDictionary]) { $item=$Value[$name] } else { $item=$Value.$name }
            (ConvertTo-Json -InputObject $name -Compress)+':'+(ConvertTo-NfbCanonicalData $item)
        })
        return '{'+($parts -join ',')+'}'
    }
    if ($Value -is [Collections.IEnumerable]) { return '['+(@(foreach ($item in $Value) { ConvertTo-NfbCanonicalData $item }) -join ',')+']' }
    throw 'Unsupported type in security data.'
}

function Get-NfbDataDigest { param($Value) return Get-NfbTextDigest (ConvertTo-NfbCanonicalData $Value) }

function Get-NfbPasswordBytes { param([Security.SecureString]$Password,[switch]$Enrollment)
    if (-not $Password -or $Password.Length -gt 128 -or $Password.Length -lt 1 -or ($Enrollment -and $Password.Length -lt 15)) { throw 'Password must contain 15 to 128 characters at enrollment.' }
    $pointer=[IntPtr]::Zero; $chars=New-Object char[] $Password.Length
    try {
        $pointer=[Runtime.InteropServices.Marshal]::SecureStringToGlobalAllocUnicode($Password)
        [Runtime.InteropServices.Marshal]::Copy($pointer,$chars,0,$chars.Length)
        if ($chars -contains [char]0) { throw 'Embedded null characters are not allowed.' }
        return ,[Text.Encoding]::UTF8.GetBytes($chars)
    } finally {
        [Array]::Clear($chars,0,$chars.Length)
        if ($pointer -ne [IntPtr]::Zero) { [Runtime.InteropServices.Marshal]::ZeroFreeGlobalAllocUnicode($pointer) }
    }
}

function Get-NfbPasswordKey { param([byte[]]$Password,[byte[]]$Salt,[ValidateRange(1,2000000)][int]$Iterations=600000)
    if ($Salt.Length -lt 16 -or $Salt.Length -gt 64) { throw 'Invalid password salt.' }
    # The explicit SHA256 constructor is present on supported .NET Framework hosts.
    # Never fall back to the older SHA1/default-iteration constructor.
    $kdf=New-Object Security.Cryptography.Rfc2898DeriveBytes($Password,$Salt,$Iterations,[Security.Cryptography.HashAlgorithmName]::SHA256)
    try { return ,$kdf.GetBytes(32) } finally { $kdf.Dispose() }
}

function Protect-NfbVaultBytes { param([byte[]]$Bytes,[string]$OwnerSid)
    $null=Add-Type -AssemblyName System.Security -ErrorAction Stop
    $entropy=[Text.Encoding]::UTF8.GetBytes('ApexOptimizer:auth:v1:'+$OwnerSid)
    return ,[Security.Cryptography.ProtectedData]::Protect($Bytes,$entropy,[Security.Cryptography.DataProtectionScope]::LocalMachine)
}

function Unprotect-NfbVaultBytes { param([byte[]]$Bytes,[string]$OwnerSid)
    $null=Add-Type -AssemblyName System.Security -ErrorAction Stop
    $entropy=[Text.Encoding]::UTF8.GetBytes('ApexOptimizer:auth:v1:'+$OwnerSid)
    return ,[Security.Cryptography.ProtectedData]::Unprotect($Bytes,$entropy,[Security.Cryptography.DataProtectionScope]::LocalMachine)
}

function Get-NfbVaultPath { param([string]$OwnerSid)
    Assert-NfbSid $OwnerSid
    if ($OwnerSid -eq 'S-1-5-18') { throw 'Interactive credentials cannot belong to SYSTEM.' }
    return Join-Path (Get-NfbDeploymentPaths).Auth ($OwnerSid+'.json')
}

function Assert-NfbCredentialStorage { param([string]$Path,[switch]$ParentOnly)
    $parent=[IO.Path]::GetDirectoryName($Path); Assert-NfbProtectedPath $parent
    # LocalMachine DPAPI is not a per-user access boundary. Ordinary principals must
    # not be able to read the verifier or authorization key's encrypted envelope.
    Assert-NfbExactAcl (Get-Acl -LiteralPath $parent -ErrorAction Stop) (New-NfbFilesystemAcl MachineData -Directory)
    if (-not $ParentOnly -and [IO.File]::Exists($Path)) {
        Assert-NfbProtectedPath $Path
        Assert-NfbExactAcl (Get-Acl -LiteralPath $Path -ErrorAction Stop) (New-NfbFilesystemAcl MachineData)
    }
}

function Assert-NfbVault { param($Vault,[string]$OwnerSid)
    if ($Vault.Schema -cne 'nfb-vault-v1' -or $Vault.OwnerSid -cne $OwnerSid -or $Vault.Generation -notmatch '^[a-f0-9]{32}$' -or $Vault.Kdf -cne 'PBKDF2-HMAC-SHA256' -or ($Vault.Iterations -isnot [int] -and $Vault.Iterations -isnot [long]) -or $Vault.Iterations -ne 600000) { throw 'Invalid credential record.' }
    foreach ($field in @('Salt','Verifier','AuthorizationKey')) { if ([Convert]::FromBase64String($Vault.$field).Length -ne 32) { throw 'Invalid credential cryptographic field.' } }
    if (($Vault.Attempts -isnot [int] -and $Vault.Attempts -isnot [long]) -or $Vault.Attempts -lt 0 -or $Vault.Attempts -gt 5) { throw 'Invalid credential retry record.' }
    foreach ($field in @('NextAllowedEpoch','LastEpoch')) {
        if (($Vault.$field -isnot [int] -and $Vault.$field -isnot [long]) -or $Vault.$field -lt 0) { throw 'Invalid credential clock record.' }
    }
    if (@($Vault.Pending).Count -gt 8) { throw 'Authorization queue bound exceeded.' }
    $nonces=@{}
    foreach ($pending in @($Vault.Pending)) {
        if ($pending.Nonce -notmatch '^[a-f0-9]{64}$' -or $pending.Digest -notmatch '^[A-F0-9]{64}$' -or $nonces.ContainsKey($pending.Nonce)) { throw 'Invalid or duplicate authorization record.' }
        $nonces[$pending.Nonce]=$true
        Assert-NfbAuthorizationShape $pending $OwnerSid $Vault.Generation
        if ([Convert]::FromBase64String($pending.Mac).Length -ne 32) { throw 'Invalid pending authorization MAC.' }
    }
}

function Read-NfbVault { param([string]$OwnerSid)
    $path=Get-NfbVaultPath $OwnerSid; Assert-NfbCredentialStorage $path
    if (-not [IO.File]::Exists($path)) { return $null }
    Assert-NfbProtectedPath $path
    $outer=Read-NfbBoundedJson $path 65536
    if ($outer.Schema -cne 'nfb-protected-vault-v1' -or $outer.OwnerSid -cne $OwnerSid -or $outer.Cipher -isnot [string] -or $outer.Cipher.Length -gt 65536) { throw 'Invalid protected credential envelope.' }
    $plain=$null
    try {
        $plain=Unprotect-NfbVaultBytes ([Convert]::FromBase64String($outer.Cipher)) $OwnerSid
        $vault=[Text.Encoding]::UTF8.GetString($plain) | ConvertFrom-Json -ErrorAction Stop
        Assert-NfbVault $vault $OwnerSid
        return $vault
    } finally { if ($plain) { [Array]::Clear($plain,0,$plain.Length) } }
}

function Save-NfbVault { param($Vault)
    Assert-NfbVault $Vault $Vault.OwnerSid
    $path=Get-NfbVaultPath $Vault.OwnerSid; Assert-NfbCredentialStorage $path
    if ([IO.File]::Exists($path)) { Assert-NfbProtectedPath $path }
    $plain=[Text.Encoding]::UTF8.GetBytes((ConvertTo-NfbCanonicalData $Vault))
    try { $cipher=Protect-NfbVaultBytes $plain $Vault.OwnerSid } finally { [Array]::Clear($plain,0,$plain.Length) }
    $outer=@{ Schema='nfb-protected-vault-v1'; OwnerSid=$Vault.OwnerSid; Cipher=[Convert]::ToBase64String($cipher) }
    if (-not (Write-AtomicJson $path $outer)) { throw 'Credential persistence failed.' }
    Set-NfbProvisionedAcl $path 'MachineData'
    $roundTrip=Read-NfbVault $Vault.OwnerSid
    if ((Get-NfbDataDigest $roundTrip) -cne (Get-NfbDataDigest $Vault)) { throw 'Credential persistence read-back failed.' }
}

function Enter-NfbAuthLock { param([string]$OwnerSid,[switch]$Recovery)
    $path=Get-NfbVaultPath $OwnerSid; Assert-NfbCredentialStorage $path -ParentOnly:$Recovery
    $lock=$path+'.lock'; Assert-NfbRecoveryPath $lock
    if ([IO.File]::Exists($lock)) { Assert-NfbProtectedPath $lock }
    return New-Object IO.FileStream($lock,[IO.FileMode]::OpenOrCreate,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
}

function New-NfbVault { param([string]$OwnerSid,[Security.SecureString]$Password)
    $bytes=Get-NfbPasswordBytes $Password -Enrollment
    $salt=New-NfbRandomBytes; $key=New-NfbRandomBytes
    try { $verifier=Get-NfbPasswordKey $bytes $salt } finally { [Array]::Clear($bytes,0,$bytes.Length) }
    try {
        return @{ Schema='nfb-vault-v1'; OwnerSid=$OwnerSid; Generation=[Guid]::NewGuid().ToString('N'); Kdf='PBKDF2-HMAC-SHA256'; Iterations=600000; Salt=[Convert]::ToBase64String($salt); Verifier=[Convert]::ToBase64String($verifier); AuthorizationKey=[Convert]::ToBase64String($key); Attempts=0; NextAllowedEpoch=[long]0; LastEpoch=(Get-NfbEpoch); Pending=@() }
    } finally { [Array]::Clear($key,0,$key.Length); [Array]::Clear($verifier,0,$verifier.Length) }
}

function Register-NfbMasterPassword { param([Security.SecureString]$Password)
    $actor=Assert-NfbBrokerHost; $lock=Enter-NfbAuthLock $actor.Sid
    try {
        if (Read-NfbVault $actor.Sid) { throw 'Credentials already exist; use authenticated password change.' }
        $vault=New-NfbVault $actor.Sid $Password; Save-NfbVault $vault
        return @{ Status='Enrolled'; OwnerSid=$actor.Sid; Generation=$vault.Generation }
    } finally { $lock.Dispose() }
}

function Test-NfbPasswordAttempt { param($Vault,[Security.SecureString]$Password)
    $now=Get-NfbEpoch
    if ($now -lt $Vault.LastEpoch -or $now -lt $Vault.NextAllowedEpoch) { throw 'Authentication is blocked by retry policy or clock rollback.' }
    if ($Vault.Attempts -ge 5) { $Vault.Attempts=0 } # Only after the persisted fifteen-minute deadline.
    $Vault.Attempts++; $Vault.LastEpoch=$now
    $delay=[long][Math]::Pow(2,$Vault.Attempts)
    if ($Vault.Attempts -ge 5) { $delay=900 }
    $Vault.NextAllowedEpoch=$now+$delay
    Save-NfbVault $Vault # Charge the attempt before KDF; interruption cannot erase it.
    $bytes=$null; $actual=$null; $expected=$null
    try {
        $bytes=Get-NfbPasswordBytes $Password
        $actual=Get-NfbPasswordKey $bytes ([Convert]::FromBase64String($Vault.Salt)) ([int]$Vault.Iterations)
        $expected=[Convert]::FromBase64String($Vault.Verifier)
        if (-not (Test-NfbFixedWorkEqual $actual $expected)) { return $false }
        $Vault.Attempts=0; $Vault.NextAllowedEpoch=[long]0; Save-NfbVault $Vault
        return $true
    } finally { foreach ($buffer in @($bytes,$actual,$expected)) { if ($buffer) { [Array]::Clear($buffer,0,$buffer.Length) } } }
}

function Set-NfbMasterPassword { param([Security.SecureString]$CurrentPassword,[Security.SecureString]$NewPassword)
    $actor=Assert-NfbBrokerHost; $lock=Enter-NfbAuthLock $actor.Sid
    try {
        $vault=Read-NfbVault $actor.Sid; if (-not $vault) { throw 'Credentials are not enrolled.' }
        if (-not (Test-NfbPasswordAttempt $vault $CurrentPassword)) { throw 'Authentication failed.' }
        $replacement=New-NfbVault $actor.Sid $NewPassword
        Save-NfbVault $replacement # New generation/key invalidates every outstanding capability.
        return @{ Status='Changed'; Generation=$replacement.Generation }
    } finally { $lock.Dispose() }
}

function Reset-NfbMasterPassword { param([string]$OwnerSid,[string]$Reason,[switch]$Acknowledge)
    $actor=Assert-NfbBrokerHost; Assert-NfbSid $OwnerSid
    if (-not $Acknowledge -or -not $Reason -or $Reason.Length -gt 256) { throw 'Explicit administrator recovery reason and acknowledgement are required.' }
    $lock=Enter-NfbAuthLock $OwnerSid -Recovery
    try {
        $path=Get-NfbVaultPath $OwnerSid
        if (-not [IO.File]::Exists($path)) { return @{ Status='Absent'; RestorationPerformed=$false } }
        Assert-NfbProtectedPath $path
        if ((Get-Item -LiteralPath $path).Length -gt 65536) { throw 'Corrupt credential exceeds recovery size bound.' }
        # Audit must be durable before resetting even a corrupt credential. No master
        # password is required; actual elevated Windows administrator authority is.
        $audit=@{ Schema='nfb-auth-recovery-v1'; ActorSid=$actor.Sid; OwnerSid=$OwnerSid; Epoch=(Get-NfbEpoch); Reason=$Reason; CredentialSHA256=(Get-FileHash $path -Algorithm SHA256).Hash }
        $archive=$path+'.recovery-'+[Guid]::NewGuid().ToString('N')
        if (-not (Write-AtomicJson ($archive+'.audit.json') $audit)) { throw 'Administrator recovery audit could not be saved.' }
        [IO.File]::Move($path,$archive) # Preserve evidence; no credential decryption or settings restoration.
        Set-NfbProvisionedAcl $archive 'MachineData'
        return @{ Status='Reset'; RestorationPerformed=$false; EnrollmentRequired=$true }
    } finally { $lock.Dispose() }
}

function Assert-NfbAuthorizationShape { param($Token,[string]$OwnerSid,[string]$Generation)
    if (-not $Token) { throw 'Authorization is missing.' }
    if ($Token.Version -ne 1 -or $Token.ActorSid -cne $OwnerSid -or $Token.OwnerSid -cne $OwnerSid -or $Token.Generation -cne $Generation -or $Token.Nonce -notmatch '^[a-f0-9]{64}$' -or $Token.Digest -notmatch '^[A-F0-9]{64}$') { throw 'Invalid authorization identity or shape.' }
    if ($Token.Action -notin @('ApproveStartup','TaskRegister','TaskRemove','Deploy','RollbackDeployment','AttestPolicy')) { throw 'Unsupported authorization action.' }
    Assert-NfbSid $Token.TargetSid
    if ($Token.Scope -eq 'CurrentUser') { if ($Token.TargetSid -cne $OwnerSid) { throw 'Cross-user authorization is not supported.' } }
    elseif ($Token.Scope -eq 'Machine') { if ($Token.TargetSid -cne 'S-1-5-18') { throw 'Machine authorization target must be SYSTEM.' } }
    else { throw 'Invalid authorization scope.' }
    foreach ($field in @('IssuedEpoch','ExpiresEpoch')) { if (($Token.$field -isnot [int] -and $Token.$field -isnot [long]) -or $Token.$field -lt 0) { throw 'Invalid authorization timestamp.' } }
    if ($Token.ExpiresEpoch-$Token.IssuedEpoch -ne 60) { throw 'Authorization must expire after sixty seconds.' }
}

function Get-NfbAuthorizationMac { param($Token,[byte[]]$Key)
    $body=[ordered]@{}
    foreach ($field in @('Version','ActorSid','OwnerSid','Scope','TargetSid','Action','Digest','Generation','IssuedEpoch','ExpiresEpoch','Nonce')) { $body[$field]=$Token.$field }
    $mac=New-Object Security.Cryptography.HMACSHA256(,$Key)
    try { return ,[byte[]]$mac.ComputeHash([Text.Encoding]::UTF8.GetBytes((ConvertTo-NfbCanonicalData $body))) } finally { $mac.Dispose() }
}

function Request-NfbAuthorization { param([ValidateSet('ApproveStartup','TaskRegister','TaskRemove','Deploy','RollbackDeployment','AttestPolicy')][string]$Action,[ValidateSet('CurrentUser','Machine')][string]$Scope,[string]$TargetSid,[string]$Digest,[Security.SecureString]$Password)
    $actor=Assert-NfbBrokerHost; $lock=Enter-NfbAuthLock $actor.Sid
    try {
        $vault=Read-NfbVault $actor.Sid; if (-not $vault) { throw 'Credentials are not enrolled.' }
        $now=Get-NfbEpoch
        $nonceBytes=New-NfbRandomBytes
        $token=[ordered]@{ Version=1; ActorSid=$actor.Sid; OwnerSid=$actor.Sid; Scope=$Scope; TargetSid=$TargetSid; Action=$Action; Digest=$Digest; Generation=$vault.Generation; IssuedEpoch=$now; ExpiresEpoch=($now+60); Nonce=([BitConverter]::ToString($nonceBytes)).Replace('-','').ToLowerInvariant(); Mac='' }
        Assert-NfbAuthorizationShape $token $actor.Sid $vault.Generation
        if (-not (Test-NfbPasswordAttempt $vault $Password)) { throw 'Authentication failed.' }
        $vault.Pending=@($vault.Pending | Where-Object { $_.ExpiresEpoch -gt $now })
        if (@($vault.Pending).Count -ge 8) { throw 'Authorization queue is full.' }
        $key=[Convert]::FromBase64String($vault.AuthorizationKey)
        try { $token.Mac=[Convert]::ToBase64String((Get-NfbAuthorizationMac $token $key)) } finally { [Array]::Clear($key,0,$key.Length) }
        $vault.Pending+=@($token); Save-NfbVault $vault
        return $token
    } finally { $lock.Dispose() }
}

function Use-NfbAuthorization { param($Token,[string]$Action,[string]$TargetSid,[string]$Digest)
    $actor=Assert-NfbBrokerHost; $lock=Enter-NfbAuthLock $actor.Sid
    try {
        $vault=Read-NfbVault $actor.Sid; if (-not $vault) { throw 'Credentials are unavailable.' }
        Assert-NfbAuthorizationShape $Token $actor.Sid $vault.Generation
        $now=Get-NfbEpoch
        if ($now -lt $vault.LastEpoch -or $now -lt $Token.IssuedEpoch -or $now -ge $Token.ExpiresEpoch -or $Token.Action -cne $Action -or $Token.TargetSid -cne $TargetSid -or $Token.Digest -cne $Digest) { throw 'Expired, clock-invalid or mismatched authorization.' }
        $key=[Convert]::FromBase64String($vault.AuthorizationKey); $mac=$null
        try { $mac=Get-NfbAuthorizationMac $Token $key; if (-not (Test-NfbFixedWorkEqual $mac ([Convert]::FromBase64String($Token.Mac)))) { throw 'Tampered authorization.' } }
        finally { [Array]::Clear($key,0,$key.Length); if ($mac) { [Array]::Clear($mac,0,$mac.Length) } }
        $matches=@($vault.Pending | Where-Object { $_.Nonce -ceq $Token.Nonce -and $_.Mac -ceq $Token.Mac })
        if ($matches.Count -ne 1) { throw 'Authorization was consumed, revoked or never issued.' }
        $vault.Pending=@($vault.Pending | Where-Object { $_.Nonce -cne $Token.Nonce }); $vault.LastEpoch=$now
        Save-NfbVault $vault # Consume durably BEFORE the authorized side effect.
        return $true
    } finally { $lock.Dispose() }
}
