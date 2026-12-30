$script:m365CacheNextPruneAt = $null
$script:m365DefaultDataCacheMinutes = 15
$script:m365DataCacheMinutes = $script:m365DefaultDataCacheMinutes

function Copy-M365CacheValue {
    <#
    .SYNOPSIS
        Copies a value for the module cache.

    .DESCRIPTION
        Recursively copies arrays, hashtables, ordered dictionaries and custom object note properties.
        Other values pass through unchanged.

    .PARAMETER Value
        Value to copy, which may be null.

    .EXAMPLE
        Copy-M365CacheValue -Value @{ Items = @('Sample') }
    #>
    param (
        [AllowNull()]
        [object]$Value
    )

    if ($Value -is [array]) {
        $copy = $Value.Clone()
        for ($index = 0; $index -lt $copy.Length; $index++) {
            $copy[$index] = Copy-M365CacheValue -Value $copy[$index]
        }
        return ,$copy
    }

    if ($Value -is [hashtable]) {
        $copy = $Value.Clone()
        foreach ($key in @($Value.PSBase.Keys)) {
            $copy[$key] = Copy-M365CacheValue -Value $Value[$key]
        }
        return $copy
    }

    if ($Value -is [System.Collections.Specialized.OrderedDictionary]) {
        # OrderedDictionary has no clone method or comparer property. Its serialization
        # metadata lets us preserve the comparer without serializing the response values.
        $info = [System.Runtime.Serialization.SerializationInfo]::new(
            $Value.GetType(), [System.Runtime.Serialization.FormatterConverter]::new()
        )
        $context = [System.Runtime.Serialization.StreamingContext]::new([System.Runtime.Serialization.StreamingContextStates]::Clone)
        $Value.GetObjectData($info, $context)
        $keyComparer = $info.GetValue('KeyComparer', [System.Collections.IEqualityComparer])
        $copy = [System.Collections.Specialized.OrderedDictionary]::new($Value.PSBase.Count, $keyComparer)
        foreach ($entry in $Value.GetEnumerator()) {
            $copy.Add($entry.Key, (Copy-M365CacheValue -Value $entry.Value))
        }
        if ($Value.PSBase.IsReadOnly) {
            return $copy.AsReadOnly()
        }
        return $copy
    }

    if ($null -ne $Value -and $Value.PSObject.BaseObject -is [System.Management.Automation.PSCustomObject]) {
        $copy = $Value.PSObject.Copy()
        foreach ($property in $copy.PSObject.Properties) {
            if ($property -is [System.Management.Automation.PSNoteProperty]) {
                $property.Value = Copy-M365CacheValue -Value $property.Value
            }
        }
        return $copy
    }

    return $Value
}

function Get-M365CacheReadContext {
    <#
    .SYNOPSIS
        Captures the portal identity for a cached read.

    .DESCRIPTION
        Keeps the generation and optional tenant as values because normal refresh
        rebuilds the connection object without starting a new session.

    .EXAMPLE
        $readContext = Get-M365CacheReadContext
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param ()

    return @{
        Generation = $script:m365PortalConnectionGeneration
        TenantId   = if ($script:m365PortalConnection) { $script:m365PortalConnection.PSObject.Properties['TenantId']?.Value }
    }
}

function Initialize-M365CacheReadContext {
    <#
    .SYNOPSIS
        Refreshes a cached read's connection without crossing a reconnect.

    .DESCRIPTION
        A refresh can itself trigger a connection change. Check even on failure
        so optional sections cannot mistake a reconnect for missing data.

    .EXAMPLE
        $readContext = Initialize-M365CacheReadContext
    #>
    [CmdletBinding()]
    [OutputType([hashtable])]
    param ()

    $context = Get-M365CacheReadContext
    try {
        $null = Update-M365PortalConnectionSettings
    }
    finally {
        # The first refresh may resolve an unknown tenant on this generation.
        if (-not $context.TenantId) {
            $context.TenantId = (Get-M365CacheReadContext).TenantId
        }
        Assert-M365CacheReadConnection -Context $context
    }
    return $context
}

function Assert-M365CacheReadConnection {
    <#
    .SYNOPSIS
        Checks the connection before publishing a cached read.

    .DESCRIPTION
        Rejects a tenant change, disconnect or reconnect, including to the same tenant.

    .PARAMETER Context
        Portal identity captured before dispatch.

    .EXAMPLE
        Assert-M365CacheReadConnection -Context $readContext
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [hashtable]$Context
    )

    $current = Get-M365CacheReadContext
    if ($Context.Generation -ne $current.Generation -or $Context.TenantId -ne $current.TenantId) {
        throw [System.Management.Automation.ErrorRecord]::new(
            [System.InvalidOperationException]::new('The Microsoft 365 admin portal connection changed during the read. Verify the active connection or run Connect-M365Portal, then retry the command.'),
            'M365CacheReadConnectionChanged',
            [System.Management.Automation.ErrorCategory]::InvalidOperation,
            $null
        )
    }
}

function Get-M365Cache {
    <#
    .SYNOPSIS
        Gets a cached M365 portal value.

    .DESCRIPTION
        Retrieves an entry from the in-memory cache used by M365Internals. Expired entries are
        removed automatically and return no result.

    .PARAMETER CacheKey
        The cache key to retrieve.

    .PARAMETER TenantId
        The tenant ID scope for the cache key. When omitted, the current portal connection tenant
        is used when available.

    .EXAMPLE
        Get-M365Cache -CacheKey 'ShellInfo'

        Gets the cached shell info response for the current tenant if it is still valid.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$CacheKey,

        [string]$TenantId
    )

    if (-not $script:m365CacheStore) {
        return
    }

    $resolvedTenantId = if ($TenantId) {
        $TenantId
    }
    elseif ($script:m365PortalConnection -and $script:m365PortalConnection.TenantId) {
        $script:m365PortalConnection.TenantId
    }

    $resolvedCacheKey = if ($resolvedTenantId) {
        '{0}::{1}' -f $resolvedTenantId, $CacheKey
    }
    else {
        $CacheKey
    }

    if (-not $script:m365CacheStore.ContainsKey($resolvedCacheKey)) {
        return
    }

    $cacheEntry = $script:m365CacheStore[$resolvedCacheKey]
    if ($script:m365DataCacheMinutes -eq 0 -and !$cacheEntry.PSObject.Properties['IsBroker']?.Value) {
        return
    }
    if ($cacheEntry.NotValidAfter -le (Get-Date).ToUniversalTime()) {
        $null = $script:m365CacheStore.Remove($resolvedCacheKey)
        return
    }

    $result = $cacheEntry.PSObject.Copy()
    $result.Value = Copy-M365CacheValue -Value $cacheEntry.Value
    $result
}

function Set-M365Cache {
    <#
    .SYNOPSIS
        Stores a cached M365 portal value.

    .DESCRIPTION
        Adds or updates an entry in the in-memory cache used by M365Internals for short-lived
        portal metadata and response payloads.

    .PARAMETER CacheKey
        The cache key to create or update.

    .PARAMETER Value
        The value to store.

    .PARAMETER BrokerTTLMinutes
        Broker-supplied lifetime in minutes. Omit for data governed by the module policy.

    .PARAMETER TenantId
        The tenant ID scope for the cache key. When omitted, the current portal connection tenant
        is used when available.

    .EXAMPLE
        Set-M365Cache -CacheKey 'ShellInfo' -Value $response

        Stores a shell info response for the current tenant using the data cache policy.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Updates only the in-memory cache for the current PowerShell session')]
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$CacheKey,

        [Parameter(Mandatory)]
        $Value,

        [ValidateRange(1, 2147483647)]
        [int]$BrokerTTLMinutes,

        [string]$TenantId
    )

    $isBroker = $PSBoundParameters.ContainsKey('BrokerTTLMinutes')
    if (!$isBroker -and $script:m365DataCacheMinutes -eq 0) { return }

    $now = (Get-Date).ToUniversalTime()
    if (-not $script:m365CacheStore) {
        $script:m365CacheStore = @{}
        $script:m365CacheNextPruneAt = $now.AddMinutes(1)
    }
    elseif ($null -eq $script:m365CacheNextPruneAt -or $now -ge $script:m365CacheNextPruneAt) {
        # Caller-derived keys may never be read again. Limit expiry scans to once per minute.
        foreach ($key in @($script:m365CacheStore.Keys)) {
            if ($script:m365CacheStore[$key].NotValidAfter -le $now) {
                $script:m365CacheStore.Remove($key)
            }
        }
        $script:m365CacheNextPruneAt = $now.AddMinutes(1)
    }

    $resolvedTenantId = if ($TenantId) {
        $TenantId
    }
    elseif ($script:m365PortalConnection -and $script:m365PortalConnection.TenantId) {
        $script:m365PortalConnection.TenantId
    }

    $resolvedCacheKey = if ($resolvedTenantId) {
        '{0}::{1}' -f $resolvedTenantId, $CacheKey
    }
    else {
        $CacheKey
    }

    $copy = Copy-M365CacheValue -Value $Value
    # A policy change during copying applies to the pending publication.
    $lifetime = if ($isBroker) { $BrokerTTLMinutes } else { $script:m365DataCacheMinutes }
    if ($lifetime -eq 0) { return }

    $cacheEntry = [pscustomobject]@{
        IsBroker      = $isBroker
        CacheKey      = $CacheKey
        TenantId      = $resolvedTenantId
        Value         = $Value
        CachedAt      = $now
        NotValidAfter = $now.AddMinutes($lifetime)
    }
    $cacheEntry.PSObject.TypeNames.Insert(0, 'M365.CacheEntry')

    $storedEntry = $cacheEntry.PSObject.Copy()
    $storedEntry.Value = $copy
    $script:m365CacheStore[$resolvedCacheKey] = $storedEntry
    $cacheEntry
}

function Clear-M365Cache {
    <#
    .SYNOPSIS
        Clears cached M365 portal data.

    .DESCRIPTION
        Removes entries from the in-memory cache used by M365Internals for short-lived portal
        metadata and response payloads. You can clear a specific cache key, all entries for a
        tenant, or the entire cache store.

    .PARAMETER CacheKey
        The cache key to clear.

    .PARAMETER TenantId
        The tenant ID scope for the cache key. When omitted for tenant-scoped operations, the
        current portal connection tenant is used when available.

    .PARAMETER DataOnly
        Clears cached data for all tenants while preserving broker entries.

    .PARAMETER All
        Clears the entire cache store.

    .EXAMPLE
        Clear-M365Cache -All

        Clears all cached portal data.

    .EXAMPLE
        Clear-M365Cache -CacheKey 'ShellInfo' -TenantId 'contoso-tenant-id'

        Clears the cached shell info response for the specified tenant.
    #>
    [CmdletBinding(DefaultParameterSetName = 'All')]
    param (
        [Parameter(Mandatory, ParameterSetName = 'Key')]
        [string]$CacheKey,

        [Parameter(ParameterSetName = 'Key')]
        [Parameter(ParameterSetName = 'Tenant')]
        [string]$TenantId,

        [Parameter(Mandatory, ParameterSetName = 'Data')]
        [switch]$DataOnly,

        [Parameter(ParameterSetName = 'All')]
        [switch]$All
    )

    if (-not $script:m365CacheStore) {
        $script:m365CacheStore = @{}
    }

    $resolvedTenantId = if ($TenantId) {
        $TenantId
    }
    elseif ($script:m365PortalConnection -and $script:m365PortalConnection.TenantId) {
        $script:m365PortalConnection.TenantId
    }

    switch ($PSCmdlet.ParameterSetName) {
        'Key' {
            $resolvedCacheKey = if ($resolvedTenantId) {
                '{0}::{1}' -f $resolvedTenantId, $CacheKey
            }
            else {
                $CacheKey
            }
            $null = $script:m365CacheStore.Remove($resolvedCacheKey)
        }
        'Data' {
            if (!$DataOnly) { return }
            foreach ($key in @($script:m365CacheStore.Keys)) {
                if (!$script:m365CacheStore[$key].PSObject.Properties['IsBroker']?.Value) {
                    $script:m365CacheStore.Remove($key)
                }
            }
        }
        'Tenant' {
            if ([string]::IsNullOrWhiteSpace($resolvedTenantId)) {
                return
            }

            foreach ($cacheEntryKey in @($script:m365CacheStore.Keys)) {
                if ($cacheEntryKey -like "$resolvedTenantId::*") {
                    $null = $script:m365CacheStore.Remove($cacheEntryKey)
                }
            }
        }
        default {
            if ($All -or $PSCmdlet.ParameterSetName -eq 'All') {
                $script:m365CacheStore = @{}
            }
        }
    }
}