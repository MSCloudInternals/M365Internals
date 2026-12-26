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
