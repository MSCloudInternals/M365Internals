function Add-M365TypeName {
    <#
    .SYNOPSIS
        Adds a PowerShell type name to an object.

    .DESCRIPTION
        Inserts a custom type name at the top of the object's PSTypeNames collection so
        public cmdlets can opt into stable formatting and output contracts without wrapping
        the original payload in an additional envelope object.

    .PARAMETER InputObject
        The object to annotate with the provided type name.

    .PARAMETER TypeName
        The PowerShell type name to insert.

    .EXAMPLE
        Add-M365TypeName -InputObject $result -TypeName 'M365Admin.Sample'

        Adds the custom type name to the object and returns it.
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory, ValueFromPipeline)]
        $InputObject,

        [Parameter(Mandatory)]
        [string]$TypeName
    )

    process {
        if ($null -eq $InputObject) {
            return $null
        }

        if ($InputObject.PSObject.TypeNames[0] -ne $TypeName) {
            $InputObject.PSObject.TypeNames.Insert(0, $TypeName)
        }

        return $InputObject
    }
}

function ConvertTo-M365AdminResult {
    <#
    .SYNOPSIS
        Builds a stable default output object for admin-center leaf results.

    .DESCRIPTION
        Shapes raw admin-center payloads into a consistent object contract by adding stable
        metadata, preserving the original payload under RawData, and stamping both a generic
        and a specific PowerShell type name.

    .PARAMETER InputObject
        The raw admin-center payload to shape.

    .PARAMETER TypeName
        The specific PowerShell type name to add to the shaped result.

    .PARAMETER Category
        The functional category for the result, such as App settings or User settings.

    .PARAMETER ItemName
        The friendly leaf name represented by the payload.

    .PARAMETER Endpoint
        The backing admin-center endpoint path, when known.

    .PARAMETER AdditionalProperties
        Optional properties to add before the payload is merged into the shaped result.

    .EXAMPLE
        ConvertTo-M365AdminResult -InputObject $rawPayload -TypeName 'M365Admin.UserSetting.CurrentUser' -Category 'User settings' -ItemName 'CurrentUser' -Endpoint '/admin/api/users/currentUser'

        Wraps the raw payload in the standard typed result contract used by default output.
    #>
    [CmdletBinding()]
    param (
        [Parameter()]
        [AllowNull()]
        $InputObject,

        [Parameter(Mandatory)]
        [string]$TypeName,

        [Parameter(Mandatory)]
        [string]$Category,

        [Parameter(Mandatory)]
        [string]$ItemName,

        [Parameter()]
        [string]$Endpoint,

        [Parameter()]
        [hashtable]$AdditionalProperties
    )

    process {
        if ($null -ne $InputObject -and $InputObject.PSObject.TypeNames -contains 'M365Admin.UnavailableResult') {
            return $InputObject
        }

        $properties = [ordered]@{
            ItemName = $ItemName
            Category = $Category
        }

        if ($null -eq $InputObject -or -not [string]::IsNullOrWhiteSpace($Endpoint)) {
            $properties.Endpoint = $Endpoint
        }

        if ($PSBoundParameters.ContainsKey('AdditionalProperties') -and $null -ne $AdditionalProperties) {
            foreach ($entry in @($AdditionalProperties.GetEnumerator())) {
                if ($entry.Key -ne 'RawData' -and -not $properties.Contains($entry.Key)) {
                    $properties[$entry.Key] = $entry.Value
                }
            }
        }

        $payloadEntries = @()
        if ($InputObject -is [System.Collections.IDictionary]) {
            $payloadEntries = @($InputObject.GetEnumerator())
        }
        elseif ($null -ne $InputObject) {
            # JSON scalars and arrays can also satisfy -is [pscustomobject].
            $isScalar = $InputObject -is [string] -or $InputObject -is [ValueType]
            $isCollection = -not $isScalar -and $InputObject -is [System.Collections.IEnumerable]
            $noteProperties = @($InputObject.PSObject.Properties | Where-Object MemberType -eq 'NoteProperty')
            if (-not $isScalar -and -not $isCollection -and ($InputObject -is [pscustomobject] -or $noteProperties.Count -gt 0)) {
                $payloadEntries = @(foreach ($property in $InputObject.PSObject.Properties | Where-Object MemberType -in @('NoteProperty', 'Property')) {
                    [pscustomobject]@{ Key = $property.Name; Value = $property.Value }
                })
            }
            else {
                $payloadEntries = @(
                    foreach ($property in $noteProperties) {
                        [pscustomobject]@{ Key = $property.Name; Value = $property.Value }
                    }
                    if ($isCollection) {
                        [pscustomobject]@{ Key = 'Items'; Value = @($InputObject) }
                    }
                    else {
                        [pscustomobject]@{ Key = 'Value'; Value = $InputObject }
                    }
                )
            }
        }

        if ($payloadEntries.Count -gt 0) {
            $payloadNames = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            foreach ($entry in $payloadEntries) {
                $null = $payloadNames.Add([string]$entry.Key)
            }

            foreach ($entry in $payloadEntries) {
                $propertyName = $entry.Key
                if ($propertyName -eq 'RawData' -or $properties.Contains($propertyName)) {
                    # Reserve original payload names so a generated alias cannot replace a later field.
                    do {
                        $propertyName = '{0}Data' -f $propertyName
                    } while ($payloadNames.Contains($propertyName) -or $properties.Contains($propertyName))
                }

                $properties[$propertyName] = $entry.Value
            }
        }

        $properties.RawData = $InputObject

        $result = [pscustomobject]$properties
        $result = Add-M365TypeName -InputObject $result -TypeName 'M365Admin.GenericResult'
        return Add-M365TypeName -InputObject $result -TypeName $TypeName
    }
}

function New-M365AdminResultBundle {
    <#
    .SYNOPSIS
        Builds a stable grouped output object for admin-center bundle results.

    .DESCRIPTION
        Creates a typed bundle object that exposes grouped leaf results, the available item
        names, and an optional raw payload bundle for callers that need the unshaped data.

    .PARAMETER TypeName
        The specific PowerShell type name to add to the grouped result.

    .PARAMETER Category
        The functional category represented by the bundle.

    .PARAMETER Items
        The shaped child results keyed by item name.

    .PARAMETER RawData
        The raw child payload bundle keyed by item name.

    .EXAMPLE
        New-M365AdminResultBundle -TypeName 'M365Admin.AppSetting' -Category 'App settings' -Items $items -RawData $rawBundle

        Creates the grouped default result for a multi-item settings surface.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Creates in-memory bundle objects only and does not change external state.')]
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$TypeName,

        [Parameter(Mandatory)]
        [string]$Category,

        [Parameter(Mandatory)]
        [System.Collections.IDictionary]$Items,

        [Parameter()]
        [AllowNull()]
        $RawData
    )

    process {
        $properties = [ordered]@{
            Category       = $Category
            AvailableItems = @($Items.Keys)
        }

        foreach ($entry in @($Items.GetEnumerator())) {
            $properties[$entry.Key] = $entry.Value
        }

        if ($PSBoundParameters.ContainsKey('RawData')) {
            $properties.RawData = $RawData
        }

        $result = [pscustomobject]$properties
        $result = Add-M365TypeName -InputObject $result -TypeName 'M365Admin.BundleResult'
        return Add-M365TypeName -InputObject $result -TypeName $TypeName
    }
}

function Resolve-M365AdminOutput {
    <#
    .SYNOPSIS
        Selects the default, raw, or raw JSON view for an admin result.

    .DESCRIPTION
        Returns the caller's default shaped result, the underlying raw payload, or a JSON
        rendering of the raw payload. This keeps public cmdlet output contracts consistent while
        still allowing callers and internal setters to request the unmodified admin-center data.

    .PARAMETER DefaultValue
        The default shaped value to return when neither -Raw nor -RawJson is requested.

    .PARAMETER RawValue
        The underlying raw payload to return when -Raw or -RawJson is requested. When omitted,
        the DefaultValue is treated as the raw payload.

    .PARAMETER Raw
        Returns the raw payload.

    .PARAMETER RawJson
        Returns the raw payload serialized as formatted JSON.

    .PARAMETER JsonDepth
        The ConvertTo-Json depth to use when -RawJson is requested.

    .EXAMPLE
        Resolve-M365AdminOutput -DefaultValue $summary -RawValue $payload -Raw

        Returns the raw payload instead of the summary object.
    #>
    [CmdletBinding()]
    param (
        [Parameter()]
        [AllowNull()]
        $DefaultValue,

        [Parameter()]
        [AllowNull()]
        $RawValue,

        [Parameter()]
        [switch]$Raw,

        [Parameter()]
        [switch]$RawJson,

        [Parameter()]
        [ValidateRange(1, 100)]
        [int]$JsonDepth = 30
    )

    process {
        $resolvedRawValue = $DefaultValue
        if ($PSBoundParameters.ContainsKey('RawValue')) {
            $resolvedRawValue = $RawValue
        }

        if ($RawJson) {
            if ($null -eq $resolvedRawValue) {
                return $null
            }

            return ConvertTo-Json -InputObject $resolvedRawValue -Depth $JsonDepth
        }

        if ($Raw) {
            # Keep the existing pipeline enumeration for the plain raw view.
            return $($resolvedRawValue)
        }

        return $DefaultValue
    }
}

function New-M365AdminUnavailableResult {
    <#
    .SYNOPSIS
        Creates a standardized unavailable-result object for public admin cmdlets.

    .DESCRIPTION
        Returns a consistent object shape for tenant-specific, optional, or otherwise
        unavailable admin-center results so callers can inspect availability without
        parsing free-form error text.

    .PARAMETER Name
        The section or result name that was unavailable.

    .PARAMETER Description
        A user-friendly description of why the result is unavailable.

    .PARAMETER Status
        The high-level availability state. Defaults to Unavailable.

    .PARAMETER Reason
        A short reason code such as TenantSpecific, Optional, or Transient.

    .PARAMETER ErrorMessage
        Optional provider error to summarize without including its raw text.

    .PARAMETER HttpStatusCode
        Optional HTTP status code associated with the unavailable result.

    .PARAMETER SuggestedAction
        Optional user guidance describing the most likely next step.

    .EXAMPLE
        New-M365AdminUnavailableResult -Name Qnas -Description 'This tenant returns 404.'

        Creates a standardized unavailable result object.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Creates an in-memory result object only.')]
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$Name,

        [Parameter(Mandatory)]
        [string]$Description,

        [Parameter()]
        [string]$Status = 'Unavailable',

        [Parameter()]
        [string]$Reason = 'TenantSpecific',

        [Parameter()]
        [string]$ErrorMessage,

        [Parameter()]
        [nullable[int]]$HttpStatusCode,

        [Parameter()]
        [string]$SuggestedAction
    )

    process {
        $result = [pscustomobject]@{
            Name           = $Name
            DataBacked     = $false
            Status         = $Status
            Reason         = $Reason
            HttpStatusCode = $HttpStatusCode
            Description    = $Description
            SuggestedAction = $SuggestedAction
            Error          = if ($ErrorMessage) { Get-M365SafeFailureDetail -Message $ErrorMessage -HttpStatusCode $HttpStatusCode }
        }

        return Add-M365TypeName -InputObject $result -TypeName 'M365Admin.UnavailableResult'
    }
}

function New-M365AdminUnavailableResultFromError {
    <#
    .SYNOPSIS
        Creates a standardized unavailable result from a portal error.

    .DESCRIPTION
        Interprets common admin-center HTTP failures and returns a standardized unavailable
        result with more actionable licensing, provisioning, access, or retry guidance.

    .PARAMETER Name
        The section or result name that was unavailable.

    .PARAMETER Area
        A short description of the feature area for user-facing messaging.

    .PARAMETER ErrorMessage
        The raw portal error message.

    .PARAMETER DefaultDescription
        The fallback description when no specialized guidance applies.

    .PARAMETER DefaultReason
        The fallback reason when no specialized guidance applies.

    .EXAMPLE
        New-M365AdminUnavailableResultFromError -Name Sample -Area 'sample report' -ErrorMessage 'HTTP 429'

        Returns an unavailable result with the reason Throttled for a simulated HTTP 429 error.
    #>
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseShouldProcessForStateChangingFunctions', '', Justification = 'Creates an in-memory result object only.')]
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string]$Name,

        [Parameter(Mandatory)]
        [string]$Area,

        [Parameter()]
        [string]$ErrorMessage,

        [Parameter()]
        [string]$DefaultDescription = 'This admin-center section did not return a usable payload in the current tenant.',

        [Parameter()]
        [string]$DefaultReason = 'TenantSpecific'
    )

    process {
        $httpStatusCode = $null
        $description = $DefaultDescription
        $reason = $DefaultReason
        $suggestedAction = 'Retry later or inspect the Error field for the request failure summary.'

        if (-not [string]::IsNullOrWhiteSpace($ErrorMessage)) {
            $safeDetail = Get-M365SafeFailureDetail -Message $ErrorMessage
            if ($safeDetail -match '^HTTP (?<StatusCode>[45][0-9]{2}) \(') {
                $httpStatusCode = [int]$Matches.StatusCode
            }
        }

        switch ($httpStatusCode) {
            400 {
                $description = "This $Area is not currently available in the tenant. The backing workload may not be licensed, provisioned, or enabled yet."
                $reason = 'ProvisioningOrLicensing'
                $suggestedAction = 'Check the request parameters and the workload license or availability for this tenant before retrying.'
            }
            401 {
                $description = "This $Area is not currently available to the signed-in admin session. The session may need to be refreshed before this workload can be accessed."
                $reason = 'AccessDenied'
                $suggestedAction = 'Reconnect to the admin center, confirm the session is still valid, and retry.'
            }
            403 {
                $description = "This $Area is not currently available to the signed-in admin. The account may not have the required role, or the workload may be restricted in this tenant."
                $reason = 'AccessDenied'
                $suggestedAction = 'Verify the signed-in account has the required admin role and that the workload is enabled for this tenant, then retry.'
            }
            404 {
                $description = "This $Area is not currently exposed in the tenant. The backing workload may not be provisioned, licensed, or applicable to the current tenant configuration."
                $reason = 'ProvisioningOrLicensing'
                $suggestedAction = 'Verify the workload is licensed and initialized for the tenant, then retry after the service is fully provisioned.'
            }
            409 {
                $description = "This $Area request conflicts with the current state of the resource."
                $reason = 'Conflict'
                $suggestedAction = 'Refresh the resource state before deciding whether to retry.'
            }
            415 {
                $description = "This $Area request used a content type or body format that the endpoint did not accept."
                $reason = 'UnsupportedMediaType'
                $suggestedAction = 'Check the content type and body format required by this endpoint before retrying.'
            }
            429 {
                $description = "This $Area is temporarily unavailable because the admin center is throttling requests."
                $reason = 'Throttled'
                $suggestedAction = 'Wait a few minutes for the throttling window to clear, then retry.'
            }
            500 {
                $description = "This $Area is temporarily unavailable because the admin center returned an internal error."
                $reason = 'Transient'
                $suggestedAction = 'Retry later. If the issue persists, compare with the live portal experience to confirm whether the service is degraded.'
            }
            503 {
                $description = "This $Area is temporarily unavailable because the backing service is not responding successfully."
                $reason = 'Transient'
                $suggestedAction = 'Retry later. If the service remains unavailable, verify the same section in the live admin portal.'
            }
        }

        return New-M365AdminUnavailableResult -Name $Name -Description $description -Reason $reason -ErrorMessage $ErrorMessage -HttpStatusCode $httpStatusCode -SuggestedAction $suggestedAction
    }
}

function ConvertTo-M365AdminEnhancedRestoreStatus {
    <#
    .SYNOPSIS
        Projects an Enhanced Restore Graph batch into offboarding counts.

    .DESCRIPTION
        Parses integer counts from successful responses and preserves unfamiliar bodies.
        Missing or null response collections produce an empty RawResponses array.

    .PARAMETER InputObject
        The raw Graph batch returned for Enhanced Restore.

    .EXAMPLE
        ConvertTo-M365AdminEnhancedRestoreStatus -InputObject $batch

        Summarizes an existing batch without fetching it again.

    .OUTPUTS
        M365Admin.EnhancedRestoreStatus
    #>
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [AllowNull()]
        $InputObject
    )

    $summary = [pscustomobject]@{
        SiteOffboardingCount    = $null
        DriveOffboardingCount   = $null
        MailboxOffboardingCount = $null
        RawResponses            = @($InputObject.responses | Where-Object { $null -ne $_ })
    }

    foreach ($response in $summary.RawResponses) {
        $property = switch ($response.id) {
            'GetOffboardingSiteProtectionUnits'    { 'SiteOffboardingCount' }
            'GetOffboardingDriveProtectionUnits'   { 'DriveOffboardingCount' }
            'GetOffboardingMailboxProtectionUnits' { 'MailboxOffboardingCount' }
        }
        if (-not $property) { continue }
        if ($response.status -ne 200) {
            $summary.$property = $null
            continue
        }

        # Normalize integer text without coercing null, booleans or future response shapes.
        $body = $response.body
        $count = 0
        if (($body -is [string] -or $body -is [long]) -and [int]::TryParse($body, [ref]$count)) {
            $body = $count
        }
        $summary.$property = $body
    }

    return Add-M365TypeName -InputObject $summary -TypeName 'M365Admin.EnhancedRestoreStatus'
}
