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
