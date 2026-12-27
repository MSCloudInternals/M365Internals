function Get-M365AdminMicrosoft365BackupSetting {
    <#
    .SYNOPSIS
        Retrieves Microsoft 365 Backup settings from the admin center.

    .DESCRIPTION
        By default, returns a typed bundle with billing and enhanced restore features,
        Azure subscriptions, subscription permissions and enhanced restore status.
        AvailableItems lists the sections. RawData holds their unwrapped data,
        including the complete Graph batch in RawData.EnhancedRestoreStatus.

        All and AzureSubscriptionPermissions read the subscription list once and
        look up permissions once per entry with a nonblank subscription ID.

    .PARAMETER Name
        Selects a section or All (the default). Request BackupRestoreSolution
        separately to read the service status and active consumer.

    .PARAMETER Force
        Bypasses the cache. Each forced All invocation requests one restore batch
        and uses it for both the summary and the raw data.

    .PARAMETER Raw
        Returns the unwrapped bundle or selected section. AzureSubscriptionPermissions
        emits one record per subscription with a nonblank ID. EnhancedRestoreStatus
        returns the complete Graph batch.

    .PARAMETER RawJson
        Returns the unwrapped data as formatted JSON, preserving the permissions
        array even when empty. Takes precedence over Raw.

    .EXAMPLE
        Get-M365AdminMicrosoft365BackupSetting

        Retrieves the five landing-page sections in one bundle.

    .EXAMPLE
        Get-M365AdminMicrosoft365BackupSetting -Name BackupRestoreSolution

        Retrieves the backup solution's service status and active consumer.

    .OUTPUTS
        M365Admin.Microsoft365BackupSetting
        All returns the bundle. Most sections return a typed wrapper with RawData
        (M365Admin.Microsoft365BackupSetting.<Name>). EnhancedRestoreStatus returns
        an M365Admin.EnhancedRestoreStatus summary with RawResponses.
        -Raw emits unwrapped data and -RawJson returns JSON as a System.String.
    #>
    [CmdletBinding()]
    [OutputType([pscustomobject])]
    [OutputType([object[]])]
    param (
        [Parameter()]
        [ValidateSet('All', 'AzureSubscriptionPermissions', 'AzureSubscriptions', 'BackupRestoreSolution', 'BillingFeature', 'EnhancedRestoreFeature', 'EnhancedRestoreStatus')]
        [string]$Name = 'All',

        [Parameter()]
        [switch]$Force,

        [Parameter()]
        [switch]$Raw,

        [Parameter()]
        [switch]$RawJson
    )

    process {
        $backupHeaders = Get-M365PortalContextHeaders -Context EnhancedRestore

        if ($Name -in @('All', 'AzureSubscriptionPermissions')) {
            $azureSubscriptions = Get-M365AdminPortalData -Path '/admin/api/syntexbilling/azureSubscriptions' -CacheKey 'M365AdminMicrosoft365BackupSetting:AzureSubscriptions' -Headers $backupHeaders -Force:$Force
            $permissions = foreach ($subscription in $azureSubscriptions.value) {
                if ([string]::IsNullOrWhiteSpace($subscription.subscriptionId)) { continue }
                [pscustomobject]@{
                    SubscriptionId = $subscription.subscriptionId
                    DisplayName    = $subscription.displayName
                    Permissions    = Get-M365AdminPortalData -Path ("/admin/api/syntexbilling/azureSubscriptions/{0}/permissions" -f $subscription.subscriptionId) -CacheKey ("M365AdminMicrosoft365BackupSetting:AzureSubscriptionPermissions:{0}" -f $subscription.subscriptionId) -Headers $backupHeaders -Force:$Force
                }
            }
        }

        if ($Name -eq 'All') {
            $rawResult = [ordered]@{
                BillingFeature               = Get-M365AdminPortalData -Path "/_api/v2.1/billingFeatures('M365Backup')" -CacheKey 'M365AdminMicrosoft365BackupSetting:BillingFeature' -Headers $backupHeaders -Force:$Force
                AzureSubscriptions           = $azureSubscriptions
                AzureSubscriptionPermissions = @($permissions)
                EnhancedRestoreFeature       = Get-M365AdminPortalData -Path '/fd/enhancedRestorev2/v1/featureSetting' -CacheKey 'M365AdminMicrosoft365BackupSetting:EnhancedRestoreFeature' -Headers $backupHeaders -Force:$Force
                EnhancedRestoreStatus        = Get-M365AdminEnhancedRestoreStatus -Force:$Force -Raw
            }

            $items = [ordered]@{
                BillingFeature = ConvertTo-M365AdminResult -InputObject $rawResult.BillingFeature -TypeName 'M365Admin.Microsoft365BackupSetting.BillingFeature' -Category 'Microsoft 365 Backup' -ItemName 'BillingFeature' -Endpoint "/_api/v2.1/billingFeatures('M365Backup')"
                AzureSubscriptions = ConvertTo-M365AdminResult -InputObject $rawResult.AzureSubscriptions -TypeName 'M365Admin.Microsoft365BackupSetting.AzureSubscriptions' -Category 'Microsoft 365 Backup' -ItemName 'AzureSubscriptions' -Endpoint '/admin/api/syntexbilling/azureSubscriptions'
                AzureSubscriptionPermissions = ConvertTo-M365AdminResult -InputObject $rawResult.AzureSubscriptionPermissions -TypeName 'M365Admin.Microsoft365BackupSetting.AzureSubscriptionPermissions' -Category 'Microsoft 365 Backup' -ItemName 'AzureSubscriptionPermissions' -Endpoint '/admin/api/syntexbilling/azureSubscriptions/{subscriptionId}/permissions'
                EnhancedRestoreFeature = ConvertTo-M365AdminResult -InputObject $rawResult.EnhancedRestoreFeature -TypeName 'M365Admin.Microsoft365BackupSetting.EnhancedRestoreFeature' -Category 'Microsoft 365 Backup' -ItemName 'EnhancedRestoreFeature' -Endpoint '/fd/enhancedRestorev2/v1/featureSetting'
                EnhancedRestoreStatus = ConvertTo-M365AdminEnhancedRestoreStatus -InputObject $rawResult.EnhancedRestoreStatus
            }

            $result = New-M365AdminResultBundle -TypeName 'M365Admin.Microsoft365BackupSetting' -Category 'Microsoft 365 Backup' -Items $items -RawData ([pscustomobject]$rawResult)
            return Resolve-M365AdminOutput -DefaultValue $result -RawValue ([pscustomobject]$rawResult) -Raw:$Raw -RawJson:$RawJson
        }

        if ($Name -eq 'AzureSubscriptionPermissions') {
            $result = ConvertTo-M365AdminResult -InputObject @($permissions) -TypeName 'M365Admin.Microsoft365BackupSetting.AzureSubscriptionPermissions' -Category 'Microsoft 365 Backup' -ItemName 'AzureSubscriptionPermissions' -Endpoint '/admin/api/syntexbilling/azureSubscriptions/{subscriptionId}/permissions'
            return Resolve-M365AdminOutput -DefaultValue $result -RawValue @($permissions) -Raw:$Raw -RawJson:$RawJson
        }

        if ($Name -eq 'EnhancedRestoreStatus') {
            return Get-M365AdminEnhancedRestoreStatus -Force:$Force -Raw:$Raw -RawJson:$RawJson
        }

        $path = switch ($Name) {
            'AzureSubscriptions' { '/admin/api/syntexbilling/azureSubscriptions' }
            'BackupRestoreSolution' { '/fd/msgraph/beta/solutions/backupRestore' }
            'BillingFeature' { "/_api/v2.1/billingFeatures('M365Backup')" }
            'EnhancedRestoreFeature' { '/fd/enhancedRestorev2/v1/featureSetting' }
        }

        $rawResult = Get-M365AdminPortalData -Path $path -CacheKey "M365AdminMicrosoft365BackupSetting:$Name" -Headers $backupHeaders -Force:$Force -PreserveJsonArray:($Name -eq 'BackupRestoreSolution')
        $result = ConvertTo-M365AdminResult -InputObject $rawResult -TypeName ("M365Admin.Microsoft365BackupSetting.{0}" -f $Name) -Category 'Microsoft 365 Backup' -ItemName $Name -Endpoint $path
        return Resolve-M365AdminOutput -DefaultValue $result -RawValue $rawResult -Raw:$Raw -RawJson:$RawJson
    }
}