function Set-M365AdminCopilotConnector {
    <#
    .SYNOPSIS
        Updates the Copilot connector visibility state for users.

    .DESCRIPTION
        Retrieves the current Copilot connector inventory and Search vertical gallery settings,
        resolves the requested connector, then updates the gallery settings exclusion list used
        by the Copilot Connectors portal to enable or disable that source for users.

    .PARAMETER ConnectionId
        The connector identifier to update. Matching uses ordinal comparison
        ignoring case, including when checking exclusions and selecting the refreshed record.

    .PARAMETER ConnectionName
        The connector name to update. This matches either the connector inventory name or the
        portal display name shown in the connectors experience.

    .PARAMETER Enabled
        Specifies whether the connector should be enabled for users.

    .PARAMETER Force
        Retained for compatibility. Both preflight reads always refresh their individual cache
        entries, even with -Force:$false or -WhatIf. Only a successful write clears the tenant cache.

    .PARAMETER PassThru
        Returns a freshly retrieved connector record after a successful update or when the
        requested state already matches. If the original connection cannot be verified,
        returns the confirmed write response, or nothing for an unchanged connector.
        A pending change under -WhatIf skips this read.

    .PARAMETER WhatIf
        Shows what would happen if the cmdlet runs without submitting the update.

    .PARAMETER Confirm
        Prompts for confirmation before submitting the update.

    .EXAMPLE
        Set-M365AdminCopilotConnector -ConnectionId 'LSEGMCP01' -Enabled $false -WhatIf

        Previews disabling the LSEG connector for users.

    .EXAMPLE
        Set-M365AdminCopilotConnector -ConnectionName 'Google Contacts' -Enabled $true -WhatIf

        Previews enabling the Google Contacts connector for users. To apply after confirmation and return the refreshed result, replace -WhatIf with -Confirm -PassThru.

    .OUTPUTS
        Object
        Returns the admin-center write response, or the refreshed connector inventory record when
        `-PassThru` is used. An unchanged connector produces no output by default.
    #>
    [CmdletBinding(SupportsShouldProcess)]
    param (
        [Parameter(Mandatory, ParameterSetName = 'ById')]
        [ValidateNotNullOrEmpty()]
        [string]$ConnectionId,

        [Parameter(Mandatory, ParameterSetName = 'ByName')]
        [ValidateNotNullOrEmpty()]
        [string]$ConnectionName,

        [Parameter(Mandatory)]
        [bool]$Enabled,

        [Parameter()]
        [switch]$Force,

        [Parameter()]
        [switch]$PassThru
    )

    process {
        $identifierComparer = [StringComparer]::OrdinalIgnoreCase

        function Resolve-TargetConnector {
            param(
                [Parameter(Mandatory)]
                $ConnectionsPayload,

                [Parameter(Mandatory)]
                [string]$LookupValue,

                [Parameter(Mandatory)]
                [string]$LookupMode
            )

            $connections = @($ConnectionsPayload.connections)
            if ($LookupMode -eq 'ById') {
                $connectorMatches = @($connections | Where-Object {
                    $_.connectionId -is [string] -and $identifierComparer.Equals($_.connectionId, $LookupValue)
                })
            }
            else {
                $connectorMatches = @(
                    $connections | Where-Object {
                        ($_.connectionName -is [string] -and $identifierComparer.Equals($_.connectionName, $LookupValue)) -or
                        ($_.contentSourceDisplayName -is [string] -and $identifierComparer.Equals($_.contentSourceDisplayName, $LookupValue))
                    }
                )
            }

            if ($connectorMatches.Count -eq 0) {
                throw "Copilot connector '$LookupValue' was not found."
            }

            if ($connectorMatches.Count -gt 1) {
                $resolvedIds = @($connectorMatches | ForEach-Object { [string]$_.connectionId }) -join ', '
                throw "Copilot connector '$LookupValue' matched multiple connectors: $resolvedIds"
            }

            $id = $connectorMatches[0].connectionId
            if ($id -isnot [string] -or [string]::IsNullOrWhiteSpace($id)) {
                throw 'The selected Copilot connector has no valid connection ID.'
            }
            if ($LookupMode -eq 'ByName' -and @($connections | Where-Object {
                $_.connectionId -is [string] -and $identifierComparer.Equals($_.connectionId, $id)
            }).Count -ne 1) {
                throw 'The selected Copilot connector ID matched multiple connectors.'
            }

            return $connectorMatches[0]
        }

        function Get-UpdatedConnectorGallerySettingsPayload {
            param(
                $SettingsRecord,
                [string]$TargetConnectionId,
                [bool]$DesiredEnabledState
            )

            if ($null -eq $SettingsRecord -or $SettingsRecord -is [array] -or
                $SettingsRecord.LogicalId -isnot [string] -or -not $identifierComparer.Equals($SettingsRecord.LogicalId, 'all') -or
                $SettingsRecord.Payload -isnot [string]) {
                throw 'Expected one Copilot connector gallery settings record for ALL with a JSON Payload.'
            }

            # Edit the JSON tree directly so unrelated dates, numbers and arrays retain their types.
            $options = [System.Text.Json.JsonDocumentOptions]::new()
            $options.AllowDuplicateProperties = $false
            $nodeOptions = [System.Text.Json.Nodes.JsonNodeOptions]::new()
            $nodeOptions.PropertyNameCaseInsensitive = $true
            try {
                $gallery = [System.Text.Json.Nodes.JsonNode]::Parse($SettingsRecord.Payload, $nodeOptions, $options)
            }
            catch {
                throw 'The Copilot connector gallery settings contain invalid JSON.'
            }
            if ($gallery -isnot [System.Text.Json.Nodes.JsonObject] -or $gallery['Entities'] -isnot [System.Text.Json.Nodes.JsonArray]) {
                throw 'The Copilot connector gallery settings require an Entities array.'
            }

            $entities = $gallery['Entities']
            $external = $null
            foreach ($entity in $entities) {
                if ($entity -isnot [System.Text.Json.Nodes.JsonObject] -or
                    $null -eq $entity['EntityType'] -or $entity['EntityType'].GetValueKind() -ne 'String' -or
                    [string]::IsNullOrWhiteSpace($entity['EntityType'].ToString())) {
                    throw 'The Copilot connector gallery contains an invalid entity.'
                }
                if ($identifierComparer.Equals($entity['EntityType'].ToString(), 'External')) {
                    if ($null -ne $external) {
                        throw 'The Copilot connector gallery contains multiple External entities.'
                    }
                    $external = $entity
                }
            }

            $targetIndex = -1
            if ($null -ne $external) {
                foreach ($key in 'ContentSources', 'ExcludedContentSources') {
                    if ($external.ContainsKey($key) -and $external[$key] -isnot [System.Text.Json.Nodes.JsonArray]) {
                        throw "The Copilot connector gallery requires an array for $key."
                    }
                }
                $excluded = $external['ExcludedContentSources']
                $ids = [System.Collections.Generic.HashSet[string]]::new($identifierComparer)
                for ($index = 0; $null -ne $excluded -and $index -lt $excluded.Count; $index++) {
                    $source = $excluded[$index]
                    if ($source -isnot [System.Text.Json.Nodes.JsonObject] -or
                        $null -eq $source['Id'] -or $source['Id'].GetValueKind() -ne 'String' -or
                        [string]::IsNullOrWhiteSpace($source['Id'].ToString())) {
                        throw 'The Copilot connector gallery contains an invalid exclusion ID.'
                    }
                    $id = $source['Id'].ToString()
                    if (-not $ids.Add($id)) {
                        throw 'The Copilot connector gallery contains duplicate exclusion IDs.'
                    }
                    if ($identifierComparer.Equals($id, $TargetConnectionId)) {
                        $targetIndex = $index
                    }
                }
            }

            # Never normalize the gallery as a side effect of an unchanged visibility request.
            if ($DesiredEnabledState -eq ($targetIndex -lt 0)) {
                return
            }

            if ($DesiredEnabledState) {
                $excluded.RemoveAt($targetIndex)
                # Keep even null or empty extension fields when removing the last exclusion.
                $hasSources = $external.ContainsKey('ContentSources')
                if ($excluded.Count -eq 0 -and $external.Count -eq (2 + [int]$hasSources) -and
                    (-not $hasSources -or $external['ContentSources'].Count -eq 0)) {
                    [void]$entities.Remove($external)
                }
            }
            else {
                if ($null -eq $external) {
                    $external = [System.Text.Json.Nodes.JsonNode]::Parse('{"EntityType":"External","ContentSources":[]}')
                    $entities.Add($external)
                }
                if (-not $external.ContainsKey('ExcludedContentSources')) {
                    $external['ExcludedContentSources'] = [System.Text.Json.Nodes.JsonArray]::new()
                }
                $entry = [System.Text.Json.Nodes.JsonObject]::new()
                $entry['Id'] = $TargetConnectionId
                $entry['Name'] = ''
                $external['ExcludedContentSources'].Add($entry)
            }
            return $gallery.ToJsonString()
        }

        if ($Force) {
            Write-Verbose 'Force is accepted for compatibility. Connector preflight reads always bypass the local cache.'
        }
        # Keep the generation check for preflight even if the tenant has not been resolved.
        $expectedConnection = if ($script:m365PortalConnection.TenantId) {
            Get-M365AdminSettingsWriteContext
        }
        else {
            @{ Generation = $script:m365PortalConnectionGeneration }
        }
        $connectionsPayload = Get-M365AdminCopilotConnector -Name Connections -Force -Raw -ErrorAction Stop
        Assert-M365PortalConnectionGeneration @expectedConnection
        $lookupValue = if ($PSCmdlet.ParameterSetName -eq 'ById') { $ConnectionId } else { $ConnectionName }
        $targetConnector = Resolve-TargetConnector -ConnectionsPayload $connectionsPayload -LookupValue $lookupValue -LookupMode $PSCmdlet.ParameterSetName
        $gallerySettings = Get-M365AdminCopilotConnector -Name GallerySettings -Force -Raw -ErrorAction Stop
        Assert-M365PortalConnectionGeneration @expectedConnection
        try {
            $updatedPayloadJson = Get-UpdatedConnectorGallerySettingsPayload -SettingsRecord $gallerySettings -TargetConnectionId $targetConnector.connectionId -DesiredEnabledState $Enabled
        }
        catch [System.ArgumentException] {
            # JsonNode materializes case-insensitive property dictionaries on first access.
            throw 'The Copilot connector gallery contains invalid or ambiguous JSON properties.'
        }
        $result = $null
        if ($null -ne $updatedPayloadJson) {
            $action = if ($Enabled) { 'Enable' } else { 'Disable' }
            $targetLabel = '{0} ({1})' -f ([string]$targetConnector.connectionName), $targetConnector.connectionId
            if (-not $PSCmdlet.ShouldProcess($targetLabel, "$action Copilot connector visibility")) {
                return
            }

            Assert-M365PortalConnectionGeneration @expectedConnection
            if (-not $expectedConnection.TenantId) {
                throw 'The Copilot connector preflight could not verify the original tenant. Run Connect-M365Portal first.'
            }
            $path = "/fd/ssms/api/v1.0/'MSS'/Collection('VT')/Settings"
            $writeBody = [ordered]@{
                LogicalId = 'ALL'
                Path      = ':'
                Payload   = $updatedPayloadJson
            }
            $result = Invoke-M365AdminRestMethod -Path $path -Method Post -Body $writeBody -ExpectedConnection $expectedConnection -ErrorAction Stop
            Clear-M365Cache -TenantId $expectedConnection.TenantId
        }

        if ($PassThru -and $expectedConnection.TenantId) {
            $readPaths = @(
                '/fd/mssearchconnectors/v1.0/admin/connections/v2?filterActive=false&useCachedRead=true&includeFederatedConnections=true'
                "/fd/ssms/api/v1.0/'MSS'/Collection('VT')/Settings(Path='',LogicalId='all')"
            )
            Invoke-M365AdminSettingsReadback -ExpectedConnection $expectedConnection -RequestPath $readPaths -WriteResult $result -Readback {
                $connectionsResult = Get-M365AdminCopilotConnector -Name Connections -Force
                Resolve-TargetConnector -ConnectionsPayload $connectionsResult -LookupValue $targetConnector.connectionId -LookupMode ById
            }
        }
        elseif ($null -ne $result) {
            return $result
        }
    }
}
