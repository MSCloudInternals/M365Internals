function Get-M365AdminCommandCatalog {
    <#
    .SYNOPSIS
        Lists M365Internals commands, valid -Name choices and preview support offline.

    .DESCRIPTION
        Lists exported functions by functional area, then alphabetically within each area.
        The Names column counts the values declared by the -Name parameter's ValidateSet.
        NameValues contains those choices in declaration order, including All where declared,
        or an empty array if there is no such set. A valid choice can still be unavailable
        in a particular tenant.

        Raw indicates support for both -Raw and -RawJson. Force and WhatIf indicate
        whether the command exposes those parameters. Discovery requires no connection.
        A command run with -WhatIf may still read tenant data.

    .PARAMETER Group
        Limits results to one functional group key. The default is All.

    .PARAMETER CmdletName
        Matches an exported command name. Pass wildcards explicitly with -CmdletName.
        Pipeline input matches one literal name per record, case-insensitively.

    .PARAMETER Raw
        Returns each matching group with its entries in Cmdlets.

    .PARAMETER RawJson
        Returns one JSON array of groups per input, including [] for no matches.
        Takes precedence over Raw.

    .EXAMPLE
        Get-M365AdminCommandCatalog

        Lists commands by functional area without signing in.

    .EXAMPLE
        (Get-M365AdminCommandCatalog -CmdletName Get-M365AdminCompanySetting).NameValues

        Shows the declared choices for Get-M365AdminCompanySetting -Name.

    .EXAMPLE
        Get-M365AdminCommandCatalog -Group WriteOperations -CmdletName '*Setting' |
            Where-Object SupportsWhatIf

        Lists matching settings commands that accept -WhatIf.

    .EXAMPLE
        Get-Command -Module M365Internals -Name '*CompanySetting' | Get-M365AdminCommandCatalog -Raw

        Returns a separate group for each matching command.

    .INPUTS
        System.String, System.Management.Automation.CommandInfo
        Pipe command names or objects with a CmdletName or Name property.

    .OUTPUTS
        M365Admin.CommandCatalog.Entry
        Returns one entry per matching cmdlet by default.

        M365Admin.CommandCatalog.Group
        Raw returns one section per matching functional group.

        System.String
        RawJson serializes the grouped sections and takes precedence over Raw.
    #>
    [CmdletBinding()]
    [OutputType('M365Admin.CommandCatalog.Entry', 'M365Admin.CommandCatalog.Group', [string])]
    param (
        [Parameter()]
        [ValidateSet('All', 'Authentication', 'AgentsAndCopilot', 'BillingAndLicenses', 'OrgSettingsAndWorkloads', 'SearchReportsAndInsights', 'TenantUsersAndRelationships', 'PlatformAndUtilities', 'WriteOperations', 'AdvancedAccess')]
        [string]$Group = 'All',

        [Parameter(ValueFromPipeline, ValueFromPipelineByPropertyName)]
        [Alias('Name')]
        [string]$CmdletName,

        [Parameter()]
        [switch]$Raw,

        [Parameter()]
        [switch]$RawJson
    )

    begin {
        $module = $ExecutionContext.SessionState.Module
        if ($null -eq $module) {
            throw 'The M365Internals module must be imported before the command catalog can be generated.'
        }

        $commands = $module.ExportedCommands
        $groupDefinitions = Get-M365AdminCommandCatalogGroupDefinitions |
            Where-Object { $Group -eq 'All' -or $_.Name -eq $Group } |
            Sort-Object Order
    }

    process {
        $candidates = if ($MyInvocation.ExpectingInput) {
            # A blank or wildcard property must never expand to a catalog search.
            $commands[$CmdletName]
        }
        elseif ([string]::IsNullOrWhiteSpace($CmdletName)) {
            $commands.Values
        }
        else {
            $commands.Values | Where-Object Name -like $CmdletName
        }

        $byGroup = $candidates | Where-Object CommandType -eq 'Function' |
            Sort-Object Name |
            Group-Object -AsHashTable -AsString -Property { Get-M365AdminCommandCatalogGroupName -CmdletName $_.Name }

        $rawGroups = @(foreach ($definition in $groupDefinitions) {
            if (-not $byGroup -or -not $byGroup.ContainsKey($definition.Name)) {
                continue
            }

            $groupEntries = @(foreach ($command in $byGroup[$definition.Name]) {
                $help = Get-Help -Name $command.Name -ErrorAction SilentlyContinue
                $parameters = $command.Parameters
                $entry = [pscustomobject]@{
                    Group = $definition.Title
                    GroupKey = $definition.Name
                    Cmdlet = $command.Name
                    Kind = ($command.Name -split '-', 2)[0]
                    Synopsis = if ($null -ne $help -and -not [string]::IsNullOrWhiteSpace($help.Synopsis)) { $help.Synopsis.Trim() } else { '' }
                    DefaultParameterSet = $command.DefaultParameterSet
                    SupportsForce = $parameters.ContainsKey('Force')
                    SupportsRawOutput = ($parameters.ContainsKey('Raw') -and $parameters.ContainsKey('RawJson'))
                    NameValues = [string[]]@($parameters['Name'].Attributes |
                        Where-Object { $_ -is [System.Management.Automation.ValidateSetAttribute] } |
                        Select-Object -ExpandProperty ValidValues)
                    SupportsWhatIf = $parameters.ContainsKey('WhatIf')
                }
                Add-M365TypeName -InputObject $entry -TypeName 'M365Admin.CommandCatalog.Entry'
            })

            $groupResult = [pscustomobject]@{
                Group = $definition.Title
                GroupKey = $definition.Name
                Description = $definition.Description
                CmdletCount = $groupEntries.Count
                Cmdlets = $groupEntries
            }
            Add-M365TypeName -InputObject $groupResult -TypeName 'M365Admin.CommandCatalog.Group'
        })

        Resolve-M365AdminOutput -DefaultValue ($rawGroups.Cmdlets ?? @()) -RawValue $rawGroups -Raw:$Raw -RawJson:$RawJson
    }
}
