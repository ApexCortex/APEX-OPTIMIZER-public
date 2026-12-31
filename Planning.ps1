#Requires -Version 5.1
# Pure planning: no registry access, commands, implicit approvals or system writes.
function Resolve-NfbExecutionPlan {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][string[]]$Ids,
        [Parameter(Mandatory)][System.Collections.IDictionary]$Definitions,
        [ValidateSet('Manual','Startup')][string]$Mode='Manual',
        [System.Collections.IDictionary]$ApprovedVersions=@{},
        [System.Collections.IDictionary]$ResourceOwners=@{}
    )
    if (@($Ids).Count -gt 256) { throw 'An execution request may contain at most 256 IDs.' }
    $selected=@($Ids | Select-Object -Unique)
    $rejected=@{}; $dependencies=@{}; $claims=@{}; $definitionById=@{}
    foreach ($id in $selected) {
        if (-not $id -or -not $Definitions.Contains($id)) { $rejected[$id]='Unknown optimization ID.'; continue }
        $definition=$Definitions[$id]
        $definitionById[$id]=$definition
        foreach ($field in @('Id','Version','Classification','Dependencies','Conflicts','Resources','AutomaticEligible')) {
            if (-not $definition.Contains($field)) { $rejected[$id]="Invalid contract: missing $field." }
        }
        if ($rejected.ContainsKey($id)) { continue }
        if ($definition.Id -cne $id -or $definition.Version -isnot [int] -or $definition.Version -lt 1) {
            $rejected[$id]='Contract ID or version mismatch.'; continue
        }
        if ($definition.Classification -notin @('SAFE','CONDITIONAL')) { $rejected[$id]='Unsupported or experimental contract requires separate qualification and protected approval.' }
        if ($Mode -eq 'Startup') {
            if (-not $definition.AutomaticEligible) { $rejected[$id]='This contract is not eligible for automatic execution.' }
            if (-not $ApprovedVersions.Contains($id) -or $ApprovedVersions[$id] -ne $definition.Version) { $rejected[$id]='Missing or stale approval for this exact contract version.' }
        }
        $dependencies[$id]=@($definition.Dependencies)
        foreach ($dependency in @($definition.Dependencies)) {
            if ($selected -notcontains $dependency) { $rejected[$id]="Dependency was not included in the approved request: $dependency." }
        }
        foreach ($conflict in @($definition.Conflicts)) {
            if ($selected -contains $conflict) {
                $rejected[$id]="Conflicting approved selection: $conflict."
                $rejected[$conflict]="Conflicting approved selection: $id."
            }
        }
        foreach ($resource in @($definition.Resources)) {
            if (-not $resource.Contains('Root') -or -not $resource.Contains('Sub') -or -not $resource.Contains('Name')) { $rejected[$id]='Invalid resource descriptor.'; continue }
            # Length-prefix fields so embedded separators cannot alias a distinct resource.
            $resourceKey=Get-NfbResourceKey $resource
            if ($ResourceOwners.Contains($resourceKey)) {
                $owner=$ResourceOwners[$resourceKey]
                if ($owner -notin @('UserManaged','ApplicationManaged')) { $rejected[$id]="Resource ownership forbids mutation: $owner." }
                if ($Mode -eq 'Startup' -and $owner -ne 'ApplicationManaged') { $rejected[$id]='Startup may only reconcile explicitly application-managed resources.' }
            } elseif ($Mode -eq 'Startup') { $rejected[$id]='Startup resource ownership is unknown.' }
            if ($claims.ContainsKey($resourceKey) -and $claims[$resourceKey] -cne $id) {
                $other=$claims[$resourceKey]
                $rejected[$id]="Resource also claimed by $other."
                $rejected[$other]="Resource also claimed by $id."
            } else { $claims[$resourceKey]=$id }
        }
    }
    # Propagate preflight failures transitively before producing any executable order.
    do {
        $changed=$false
        foreach ($id in $selected) {
            if ($rejected.ContainsKey($id) -or -not $dependencies.ContainsKey($id)) { continue }
            foreach ($dependency in $dependencies[$id]) {
                if ($rejected.ContainsKey($dependency)) { $rejected[$id]="Dependency rejected: $dependency."; $changed=$true; break }
            }
        }
    } while ($changed)
    $ordered=New-Object 'Collections.Generic.List[string]'
    $pending=@($selected | Where-Object { -not $rejected.ContainsKey($_) })
    while ($pending.Count) {
        $ready=@($pending | Where-Object {
            $candidate=$_
            @($dependencies[$candidate] | Where-Object { -not $ordered.Contains($_) }).Count -eq 0
        } | Sort-Object)
        if (-not $ready.Count) {
            foreach ($id in $pending) { $rejected[$id]='Dependency cycle detected; no member or dependent may execute.' }
            break
        }
        foreach ($id in $ready) { $ordered.Add($id) }
        $pending=@($pending | Where-Object { -not $ordered.Contains($_) })
    }
    return [ordered]@{ Schema='nfb-plan-v1'; Mode=$Mode; Requested=$selected; OrderedIds=$ordered.ToArray(); Rejected=$rejected; Dependencies=$dependencies }
}

function Get-NfbResourceKey { param([System.Collections.IDictionary]$Resource)
    $parts=@($Resource.Root,$Resource.Sub,$Resource.Name)
    return (($parts | ForEach-Object { $s=([string]$_).ToLowerInvariant(); "$($s.Length):$s" }) -join '|')
}

function Test-NfbDependenciesSucceeded { param([string]$Id,$Plan,[System.Collections.IDictionary]$Results)
    if (-not $Plan.Dependencies.Contains($Id)) { return $false }
    foreach ($dependency in @($Plan.Dependencies[$Id])) {
        if (-not $Results.Contains($dependency)) { return $false }
        if ($Results[$dependency].Status -ne 'Applied' -and -not ($Results[$dependency].Contains('VerifiedDesiredState') -and $Results[$dependency].VerifiedDesiredState)) { return $false }
    }
    return $true
}
