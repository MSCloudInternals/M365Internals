function Get-M365AdminTenantRelationship {
    <#
    .SYNOPSIS
        Retrieves Microsoft 365 admin center tenant relationship data.

    .DESCRIPTION
        Reads one tenant relationship view. MultiTenantCollaboration combines
        MultiTenantOrganization, Tenants, RemovedTenants and UserSyncAppOutboundDetails
        using the same cache entries as individual reads.

    .PARAMETER Name
        Selects the view to retrieve. The default is MultiTenantOrganization.

    .PARAMETER Force
        Refreshes the selected view, including all four sections for MultiTenantCollaboration.

    .PARAMETER Raw
        Returns the same payload or grouped object as the default view.

    .PARAMETER RawJson
        Returns the raw tenant relationship payload serialized as formatted JSON.

    .EXAMPLE
        Get-M365AdminTenantRelationship -Name Tenants

        Retrieves the multi-tenant organization tenant list.

    .EXAMPLE
        Get-M365AdminTenantRelationship -Name MultiTenantCollaboration

        Retrieves the grouped collaboration view. Tenant-disabled sub-sections are returned as
        standardized unavailable result objects instead of failing the full result.

    .OUTPUTS
        System.Object
        Individual views return the portal payload directly. The grouped view returns
        M365Admin.TenantRelationship.MultiTenantCollaboration. A failed request returns
        M365Admin.UnavailableResult for the affected view or section.

        System.String
        RawJson serializes the selected result and takes precedence over Raw.
    #>
    [CmdletBinding()]
    [OutputType([object], [string])]
    param (
        [Parameter()]
        [ValidateSet('MultiTenantCollaboration', 'MultiTenantOrganization', 'OrganizationRelationships', 'RemovedTenants', 'Tenants', 'UserSyncAppOutboundDetails')]
        [string]$Name = 'MultiTenantOrganization',

        [Parameter()]
        [switch]$Force,

        [Parameter()]
        [switch]$Raw,

        [Parameter()]
        [switch]$RawJson
    )

    process {
        $bypassCache = $Force.IsPresent

        function Get-TenantRelationshipResult {
            param (
                [Parameter(Mandatory)]
                [string]$ResultName,

                [Parameter(Mandatory)]
                [string]$Path
            )

            try {
                Get-M365AdminPortalData -Path $Path -CacheKey "M365AdminTenantRelationship:$ResultName" -Force:$bypassCache
            }
            catch {
                if ($_.FullyQualifiedErrorId -eq 'M365CacheReadConnectionChanged') { throw }
                return New-M365AdminUnavailableResult -Name $ResultName -Description 'The tenant relationship endpoint did not return data for this tenant configuration.' -Reason 'TenantSpecific' -ErrorMessage $_.Exception.Message
            }
        }

        if ($Name -eq 'MultiTenantCollaboration') {
            $multiTenantOrganization = Get-TenantRelationshipResult -ResultName 'MultiTenantOrganization' -Path '/admin/api/tenantRelationships/multiTenantOrganization'
            $tenants = Get-TenantRelationshipResult -ResultName 'Tenants' -Path '/admin/api/tenantRelationships/multiTenantOrganization/tenants'
            $removedTenants = Get-TenantRelationshipResult -ResultName 'RemovedTenants' -Path '/admin/api/tenantRelationships/multiTenantOrganization/removedTenants'
            $userSyncAppOutboundDetails = Get-TenantRelationshipResult -ResultName 'UserSyncAppOutboundDetails' -Path '/admin/api/tenantRelationships/userSyncApps/outboundDetails'

            $result = [pscustomobject]@{
                MultiTenantOrganization   = $multiTenantOrganization
                Tenants                   = $tenants
                RemovedTenants            = $removedTenants
                UserSyncAppOutboundDetails = $userSyncAppOutboundDetails
            }

            $result = Add-M365TypeName -InputObject $result -TypeName 'M365Admin.TenantRelationship.MultiTenantCollaboration'
            return Resolve-M365AdminOutput -DefaultValue $result -Raw:$Raw -RawJson:$RawJson
        }

        $path = switch ($Name) {
            'MultiTenantOrganization' { '/admin/api/tenantRelationships/multiTenantOrganization' }
            'OrganizationRelationships' { '/admin/api/tenantRelationships/orgRelationships' }
            'RemovedTenants' { '/admin/api/tenantRelationships/multiTenantOrganization/removedTenants' }
            'Tenants' { '/admin/api/tenantRelationships/multiTenantOrganization/tenants' }
            'UserSyncAppOutboundDetails' { '/admin/api/tenantRelationships/userSyncApps/outboundDetails' }
        }

        $result = Get-TenantRelationshipResult -ResultName $Name -Path $path
        return Resolve-M365AdminOutput -DefaultValue $result -Raw:$Raw -RawJson:$RawJson
    }
}