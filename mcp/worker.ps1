# The worker accepts a fixed local protocol over its private stdin.
$ErrorActionPreference = 'Stop'
$ProgressPreference = $WarningPreference = $VerbosePreference = $DebugPreference = 'SilentlyContinue'
[Console]::InputEncoding = [Text.UTF8Encoding]::new($false)
[Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)

$service = $env:MSCI_WORKER_SERVICE
$modulePath = $env:MSCI_WORKER_MODULE
$binding = $null
$portalModule = $null
$cursors = @{}
$allowedReads = if ($service -ceq 'purview') {
    @('device_health', 'audit_history', 'ediscovery_cases')
}
elseif ($service -ceq 'm365') {
    @('domains', 'current_user', 'directory_count', 'tenant_flag', 'enhanced_restore_status',
        'directory_sync_status', 'service_health', 'message_center_summary', 'backup_service_status')
}
else { exit 1 }

function Get-PortalContext {
    & $portalModule {
        param($Product)
        if ($Product -ceq 'm365' -and (Get-Command Get-M365McpPortalContext -CommandType Function -ErrorAction Ignore)) {
            return Get-M365McpPortalContext
        }

        if ($Product -ceq 'purview') {
            $session = $script:purviewPortalSession
            $connection = $script:purviewPortalConnection
            $revision = $script:purviewConnectionRevision
            $cookieUris = @(
                'https://purview.microsoft.com/api/Auth/getToken'
                'https://purview.microsoft.com/apiproxy/cpm/v1.0/ApplicationUserContext'
                'https://purview.microsoft.com/apiproxy/mtp/ndr/dlpmachines/count'
                'https://purview.microsoft.com/apiproxy/adtsch/AuditLogSearch'
                'https://purview.microsoft.com/apiproxy/aedmcc/ediscovery/v1/purviewcases'
            )
            $cookieNames = @('sccauth')
        }
        else {
            # The optional module path can still point to a checkout predating the adapter.
            $session = $script:m365PortalSession
            $connection = $script:m365PortalConnection
            $revision = $null
            $cookieUris = @(
                'https://admin.cloud.microsoft/adminportal'
                'https://admin.cloud.microsoft/admin/api/users/currentUser'
                'https://admin.cloud.microsoft/admin/api/coordinatedbootstrap/shellinfo'
                'https://admin.cloud.microsoft/admin/api/Domains/List'
            )
            $cookieNames = @('RootAuthToken', 'SPAAuthCookie', 'OIDCAuthCookie')
        }
        if ($null -eq $session -or $null -eq $connection) { return $null }
        $authValues = foreach ($cookieUri in $cookieUris) {
            $cookies = $session.Cookies.GetCookies([uri]$cookieUri)
            foreach ($name in $cookieNames) {
                if ([string]::IsNullOrWhiteSpace($cookies[$name].Value)) { return $null }
                $cookies[$name].Value
            }
        }
        $fingerprint = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData(
                [Text.Encoding]::UTF8.GetBytes(($authValues -join [char]0))
            ))
        @{
            Session = $session
            Revision = $revision
            Tenant = [string]$connection.TenantId
            Fingerprint = $fingerprint
        }
    } $service
}

function Test-SamePortal($Expected, $Actual) {
    $null -ne $Expected -and $null -ne $Actual -and
        [object]::ReferenceEquals($Expected.Session, $Actual.Session) -and
        [object]::ReferenceEquals($Expected.Revision, $Actual.Revision) -and
        $Expected.Tenant -eq $Actual.Tenant -and $Expected.Fingerprint -ceq $Actual.Fingerprint
}

function Test-PortalIdentity {
    if ($service -ceq 'purview') {
        Get-PurviewConnection -VerifyIdentity 3>$null 4>$null 5>$null 6>$null
    }
    else {
        Test-M365PortalIdentity 3>$null 4>$null 5>$null 6>$null
    }
}

function Get-Status {
    $connected = $null -ne $binding -and (Test-SamePortal $binding (Get-PortalContext))
    @{
        connected = $connected
        accountVerification = if ($connected) { 'Verified' } else { 'Unknown' }
        resourceTenantVerification = if ($connected) { 'Verified' } else { 'Unknown' }
    }
}

function Connect-Portal {
    if ($null -ne $portalModule) { throw 'invalid_request' }
    if (-not [IO.Path]::IsPathFullyQualified($modulePath)) { throw 'configuration_error' }
    $script:portalModule = Import-Module -Name $modulePath -PassThru 3>$null 4>$null 5>$null 6>$null
    $params = @{}
    $tenant = $env:MSCI_WORKER_TENANT
    if ($tenant) {
        $id = [guid]::Empty
        if (-not [guid]::TryParse($tenant, [ref]$id) -or $id -eq [guid]::Empty) { throw 'configuration_error' }
        $params.TenantId = $id.ToString()
    }
    $mode = $env:MSCI_WORKER_AUTH
    try {
        if ($service -ceq 'm365' -and $mode -ceq 'passkey') {
            $key = $env:MSCI_WORKER_PASSKEY
            if (-not [IO.Path]::IsPathFullyQualified($key)) { throw 'configuration_error' }
            # KeyFilePath also selects passkey mode on older operator-supplied modules.
            $null = Connect-M365Portal -KeyFilePath $key @params 3>$null 4>$null 5>$null 6>$null
        }
        else {
            if ($env:MSCI_WORKER_PROFILE) { $params.ProfilePath = $env:MSCI_WORKER_PROFILE }
            if ($env:MSCI_WORKER_BROWSER) { $params.BrowserPath = $env:MSCI_WORKER_BROWSER }
            # The MCP server separately bounds the full connect, including identity verification.
            $params.TimeoutSeconds = 60
            if ($service -ceq 'purview' -and $mode -ceq 'browser') {
                $null = Connect-PurviewPortal @params 3>$null 4>$null 5>$null 6>$null
            }
            elseif ($service -ceq 'm365' -and $mode -ceq 'sso') {
                $null = Connect-M365Portal -SSO @params 3>$null 4>$null 5>$null 6>$null
            }
            elseif ($service -ceq 'm365' -and $mode -ceq 'browser') {
                $null = Connect-M365Portal -Browser @params 3>$null 4>$null 5>$null 6>$null
            }
            else { throw 'configuration_error' }
        }
    }
    catch {
        if ($_.Exception.Message -ceq 'configuration_error') { throw }
        throw 'connection_failed'
    }
    $context = Get-PortalContext
    $identity = Test-PortalIdentity
    if ($identity.AccountVerification -cne 'Verified' -or $identity.ResourceTenantVerification -cne 'Verified' -or
        -not (Test-SamePortal $context (Get-PortalContext)) -or ($tenant -and $context.Tenant -ne $params.TenantId)) {
        throw 'identity_unverified'
    }
    $script:binding = $context
    Get-Status
}

function Get-Text($Value, [int]$Limit = 200) {
    if ($Value -isnot [string] -or [string]::IsNullOrWhiteSpace($Value)) { return $null }
    if ($Value -notmatch '[\uD800-\uDFFF]') {
        return $Value.Substring(0, [Math]::Min($Value.Length, $Limit)) -replace '\p{C}', ' '
    }
    # Bound output in UTF-16 code units without splitting supplementary characters.
    $plain = [Text.StringBuilder]::new()
    for ($i = 0; $i -lt $Value.Length -and $plain.Length -lt $Limit; $i += $width) {
        $width = if ([char]::IsSurrogatePair($Value, $i)) { 2 } else { 1 }
        $category = [Globalization.CharUnicodeInfo]::GetUnicodeCategory($Value, $i)
        if ($category -in 'Control', 'Format', 'Surrogate', 'PrivateUse', 'OtherNotAssigned') {
            [void]$plain.Append(' ')
        }
        elseif ($plain.Length + $width -le $Limit) {
            [void]$plain.Append($Value, $i, $width)
        }
        else { break }
    }
    $plain.ToString()
}

function Get-Number($Value) {
    if ($Value -is [int] -or $Value -is [long]) {
        if ($Value -ge 0 -and $Value -le [int]::MaxValue) { return [int]$Value }
    }
    throw 'response_invalid'
}

class UnlicensedCountUnavailableException : System.Exception {}

function Get-DirectoryCount($Report, [string]$Resource) {
    if ($null -eq $Report -or $Report.GetType() -ne [System.Management.Automation.PSCustomObject]) {
        throw 'response_invalid'
    }
    # Object payloads can also supply a Value property. Require the original scalar
    # to agree with the getter's typed count and fit exactly in a JavaScript number.
    $value = $Report.Value
    if (($value -isnot [int] -and $value -isnot [long]) -or $value -gt 9007199254740991L) {
        throw 'response_invalid'
    }
    $raw = $Report.RawData
    if ($value -lt 0) {
        # Only the admin center's matching integer pair signals an unavailable count.
        if ($Resource -ceq 'unlicensedUsers' -and $value -eq -1 -and
            ($raw -is [int] -or $raw -is [long]) -and $raw -eq -1) {
            throw [UnlicensedCountUnavailableException]::new()
        }
        throw 'response_invalid'
    }
    if ($raw -is [string]) {
        $parsed = 0L
        if ($raw -notmatch '\A\s*[0-9]+\s*\z' -or -not [long]::TryParse($raw, [ref]$parsed)) { throw 'response_invalid' }
        $raw = $parsed
    }
    if (($raw -isnot [int] -and $raw -isnot [long]) -or $raw -ne $value) { throw 'response_invalid' }
    return $value
}

function Assert-PortalObject($Value, [string[]]$Required) {
    # Check the envelope before member access can project fields across an array.
    if ($null -eq $Value -or $Value.GetType() -ne [System.Management.Automation.PSCustomObject]) {
        throw 'response_invalid'
    }
    foreach ($name in $Required) {
        if ($Value.PSObject.Properties[$name].Name -cne $name) { throw 'response_invalid' }
    }
}

function Assert-StatusText($Value, [int]$Limit, [switch]$AllowBlank) {
    # JavaScript also treats U+FEFF as whitespace in the nonblank check.
    if ($Value -isnot [string] -or $Value.Length -gt $Limit -or $Value -match '\p{Cc}' -or
        (-not $AllowBlank -and $Value -notmatch '[^\s\uFEFF]')) {
        throw 'response_invalid'
    }
}

function Get-Limit($Arguments, [int]$Maximum) {
    if (-not $Arguments.Contains('limit')) { return $Maximum }
    $value = $Arguments.limit
    if (($value -isnot [int] -and $value -isnot [long]) -or $value -lt 1 -or $value -gt $Maximum) { throw 'invalid_request' }
    return [int]$value
}

function Assert-Keys($Arguments, [string[]]$Allowed = @()) {
    foreach ($key in $Arguments.Keys) {
        if ($key -cnotin $Allowed) { throw 'invalid_request' }
    }
}

function Get-AuditHistory($Arguments) {
    Assert-Keys $Arguments @('limit', 'cursor')
    $now = [datetime]::UtcNow
    foreach ($key in @($cursors.Keys)) {
        if ($cursors[$key].Expires -le $now) { $cursors.Remove($key) }
    }
    $incoming = $Arguments.cursor
    if ($Arguments.Contains('cursor')) {
        if ($incoming -isnot [string] -or $incoming -cnotmatch '\A[a-f0-9]{32}\z' -or $Arguments.Contains('limit')) {
            throw 'invalid_request'
        }
        if (-not $cursors.ContainsKey($incoming)) { throw 'cursor_expired' }
        $entry = $cursors[$incoming]
        $page = Get-PurviewAuditSearchResult -PageSize $entry.Size -ContinuationToken $entry.Token
        $size = $entry.Size
    }
    else {
        $size = Get-Limit $Arguments 25
        $page = Get-PurviewAuditSearchResult -PageSize $size
    }
    if ($page.HasMorePages -isnot [bool] -or $page.Records -isnot [array] -or $page.Records.Count -gt $size) {
        throw 'response_invalid'
    }
    # The provider derives RecordCount from Records. The service's advisory
    # CurrentPageResultCount can be zero on a nonempty page.
    $reportedCount = $page.RecordCount
    if ($null -ne $reportedCount -and
        (($reportedCount -isnot [int] -and $reportedCount -isnot [long]) -or $reportedCount -ne $page.Records.Count)) {
        throw 'response_invalid'
    }
    $hasMore = $page.HasMorePages
    if ($hasMore -and ($page.ContinuationToken -isnot [string] -or [string]::IsNullOrWhiteSpace($page.ContinuationToken))) {
        throw 'response_invalid'
    }
    $items = @($page.Records | ForEach-Object {
            if ($null -eq $_ -or ($_ -isnot [System.Collections.IDictionary] -and
                    $_.GetType() -ne [System.Management.Automation.PSCustomObject])) {
                throw 'response_invalid'
            }
            @{
                id = Get-Text ($_.jobId ?? $_.requestId ?? $_.id ?? $_.searchId) 128
                name = Get-Text ($_.searchName ?? $_.name)
                status = Get-Text ($_.status ?? $_.searchStatus) 80
                created = if ($_.createdTimeUtc -is [datetime]) { $_.createdTimeUtc.ToString('o') } else { Get-Text $_.createdTimeUtc 64 }
            }
        })

    if ($incoming) { $cursors.Remove($incoming) }
    $next = $null
    if ($hasMore) {
        if ($cursors.Count -ge 64) {
            $oldest = $cursors.GetEnumerator() | Sort-Object { $_.Value.Expires } | Select-Object -First 1
            $cursors.Remove($oldest.Key)
        }
        $next = [guid]::NewGuid().ToString('N')
        $cursors[$next] = @{ Token = $page.ContinuationToken; Size = $size; Expires = $now.AddMinutes(10) }
    }
    @{
        items = $items
        nextCursor = $next
    }
}

function Invoke-PortalRead([string]$Operation, $Arguments) {
    if (-not $binding) { throw 'not_connected' }
    if (-not (Test-SamePortal $binding (Get-PortalContext))) {
        $script:binding = $null
        $cursors.Clear()
        throw 'identity_unverified'
    }
    $result = switch -CaseSensitive ($Operation) {
        'device_health' {
            Assert-Keys $Arguments
            $report = Get-PurviewDeviceHealth
            @{
                updatedLastDay = Get-Number $report.UpdatedLast1DayCount
                lastDay = Get-Number $report.Last1DayCount
                last3Days = Get-Number $report.Last3DayCount
                last7Days = Get-Number $report.Last7DayCount
                last30Days = Get-Number $report.Last30DayCount
            }
        }
        'audit_history' { Get-AuditHistory $Arguments }
        'ediscovery_cases' {
            Assert-Keys $Arguments @('limit', 'caseId')
            $limit = Get-Limit $Arguments 25
            $caseParams = @{}
            if ($Arguments.Contains('caseId')) {
                if ($Arguments.caseId -isnot [string] -or $Arguments.caseId -cnotmatch '\A[A-Za-z0-9_.-]{1,128}\z') { throw 'invalid_request' }
                $caseParams.Id = $Arguments.caseId
            }
            $rows = @(Get-PurviewEDiscoveryCase @caseParams)
            @{
                items = @($rows | Select-Object -First $limit | ForEach-Object {
                        @{ id = Get-Text $_.id 128; name = Get-Text $_.displayName; status = Get-Text $_.status 80; type = Get-Text $_.caseType 80 }
                    })
                truncated = $rows.Count -gt $limit
            }
        }
        'domains' {
            Assert-Keys $Arguments @('limit')
            $limit = Get-Limit $Arguments 50
            # Preserve empty and single-element JSON arrays before PowerShell can unwrap them.
            $payload = & $portalModule {
                if (Get-Command Get-M365McpDomainPayload -CommandType Function -ErrorAction Ignore) {
                    return Get-M365McpDomainPayload
                }
                $response = Invoke-M365PortalRequest -Path '/admin/api/Domains/List' -WebSession $script:m365PortalSession -SkipConnectionRefresh -SkipAutoHeal -RawResponse
                $legacyPayload = ConvertFrom-Json -InputObject $response.Content -NoEnumerate -Depth 20
                return ,$legacyPayload
            }
            $rows = if ($payload -is [array]) { ,$payload } elseif ($payload.Domains -is [array]) { ,$payload.Domains } elseif ($payload.value -is [array]) { ,$payload.value } else { throw 'response_invalid' }
            $items = @(foreach ($row in $rows) {
                if ($row -isnot [pscustomobject] -and $row -isnot [System.Collections.IDictionary]) {
                    throw 'response_invalid'
                }
                $name = $null
                foreach ($candidate in @($row.Name, $row.DomainName, $row.id)) {
                    if ($candidate -is [string] -and $candidate.Length -le 253 -and
                        -not [string]::IsNullOrWhiteSpace($candidate) -and
                        (Get-Text $candidate 253) -ceq $candidate) {
                        $name = $candidate
                        break
                    }
                }
                if ($null -eq $name) { throw 'response_invalid' }
                @{ name = $name }
            })
            @{
                items = @($items | Select-Object -First $limit)
                truncated = $items.Count -gt $limit
            }
        }
        'current_user' {
            Assert-Keys $Arguments
            $user = (Get-M365AdminUserSetting -Name CurrentUser -Force -Raw).UserInfo
            if (-not $user) { throw 'response_invalid' }
            @{
                id = Get-Text $user.ObjectId 64
                displayName = Get-Text $user.DisplayName
                principalName = Get-Text $user.UserPrincipalName
            }
        }
        'directory_count' {
            if ($Arguments.psbase.Count -ne 1 -or -not $Arguments.Contains('resource')) { throw 'invalid_request' }
            $resource = $Arguments.resource
            if ($resource -isnot [string]) { throw 'invalid_request' }
            if ($resource.Equals('users')) {
                $report = Get-M365AdminReportSetting -Name UserCount -Force
            }
            elseif ($resource.Equals('devices')) {
                $report = Get-M365AdminReportSetting -Name DeviceCount -Force
            }
            elseif ($resource.Equals('unlicensedUsers')) {
                $report = Get-M365AdminUserSetting -Name UnlicensedUserCount -Force
            }
            else { throw 'invalid_request' }
            @{ resource = $resource; count = Get-DirectoryCount $report $resource }
        }
        'tenant_flag' {
            if ($Arguments.psbase.Count -ne 1 -or -not $Arguments.Contains('name')) { throw 'invalid_request' }
            $name = $Arguments.name
            if ($name -isnot [string]) { throw 'invalid_request' }
            if ($name.Equals('reportsPrivacyEnabled')) {
                $value = Get-M365AdminTenantSetting -Name ReportsPrivacyEnabled -Force -Raw
            }
            elseif ($name.Equals('unifiedStorageQuotaEligible')) {
                $quota = Get-M365AdminTenantSetting -Name UnifiedStorageQuotaEligibility -Force -Raw
                Assert-PortalObject $quota @('isEligible')
                $value = $quota.isEligible
            }
            elseif ($name.Equals('hasObjectsWithDirSyncErrors')) {
                $value = Get-M365AdminTenantSetting -Name HasObjectsWithDirSyncErrors -Force -Raw
            }
            else { throw 'invalid_request' }
            if ($value -isnot [bool]) { throw 'response_invalid' }
            @{ name = $name; value = $value }
        }
        'directory_sync_status' {
            if ($Arguments.psbase.Count -ne 0) { throw 'invalid_request' }
            $sync = Get-M365AdminTenantSetting -Name DirectorySyncManagement -Force -Raw
            $flags = @('IsDirSyncEnabled', 'IsSyncNormal', 'IsPasswordSyncEnabled', 'IsPasswordSyncNormal', 'IsDirSyncObjectErrors')
            Assert-PortalObject $sync $flags
            $status = @{}
            foreach ($name in $flags) {
                $value = $sync.$name
                if ($value -isnot [bool]) { throw 'response_invalid' }
                $status['i' + $name.Substring(1)] = $value
            }
            $status
        }
        'service_health' {
            if ($Arguments.psbase.Count -ne 0) { throw 'invalid_request' }
            $health = Get-M365AdminHealth -Name ServiceHealthActiveCM -Force -Raw
            Assert-PortalObject $health @('StatusText', 'ServiceStatus')
            Assert-StatusText $health.StatusText 500
            if ($health.ServiceStatus -isnot [array]) { throw 'response_invalid' }
            @{ statusText = $health.StatusText; serviceCount = $health.ServiceStatus.Length }
        }
        'message_center_summary' {
            if ($Arguments.psbase.Count -ne 0) { throw 'invalid_request' }
            $summary = Get-M365AdminHealth -Name MessageCenterMessages -Top 1 -Force -Raw
            Assert-PortalObject $summary @('UnreadMessageCount')
            $unread = $summary.UnreadMessageCount
            if (($unread -isnot [int] -and $unread -isnot [long]) -or $unread -lt 0 -or $unread -gt 9007199254740991L) {
                throw 'response_invalid'
            }
            @{ unreadMessageCount = $unread }
        }
        'backup_service_status' {
            if ($Arguments.psbase.Count -ne 0) { throw 'invalid_request' }
            # The plain -Raw pipeline can unwrap a singleton array.
            $backup = Get-M365AdminMicrosoft365BackupSetting -Name BackupRestoreSolution -Force
            Assert-PortalObject $backup @('RawData')
            Assert-PortalObject $backup.RawData @('serviceStatus')
            $state = $backup.RawData.serviceStatus
            Assert-PortalObject $state @('status', 'disableReason')
            Assert-StatusText $state.status 100
            $reason = $state.disableReason
            if ($null -ne $reason) { Assert-StatusText $reason 200 -AllowBlank }
            @{ status = $state.status; disableReason = $reason }
        }
        'enhanced_restore_status' {
            if ($Arguments.psbase.Count -ne 0) { throw 'invalid_request' }
            $summary = Get-M365AdminEnhancedRestoreStatus -Force
            if ($null -eq $summary -or $summary.GetType() -ne [System.Management.Automation.PSCustomObject]) {
                throw 'response_invalid'
            }
            $counts = @{}
            foreach ($key in 'siteOffboardingCount', 'driveOffboardingCount', 'mailboxOffboardingCount') {
                $property = $summary.PSObject.Properties[$key]
                if ($null -eq $property) { throw 'response_invalid' }
                $counts[$key] = if ($null -eq $property.Value) { $null } else { Get-Number $property.Value }
            }
            $counts
        }
    }
    if (-not (Test-SamePortal $binding (Get-PortalContext))) {
        $script:binding = $null
        $cursors.Clear()
        throw 'identity_unverified'
    }
    if ($service -ceq 'purview') {
        $identity = Get-PurviewConnection -Status
        if ($identity.AccountVerification -cne 'Verified' -or $identity.ResourceTenantVerification -cne 'Verified') {
            $identity = Test-PortalIdentity
            if ($identity.AccountVerification -cne 'Verified' -or $identity.ResourceTenantVerification -cne 'Verified' -or
                -not (Test-SamePortal $binding (Get-PortalContext))) {
                $script:binding = $null
                $cursors.Clear()
                throw 'identity_unverified'
            }
        }
    }
    return $result
}

$errors = @('invalid_request', 'configuration_error', 'connection_failed', 'identity_unverified', 'not_connected', 'cursor_expired', 'response_invalid')
$jsonOptions = [Text.Json.JsonDocumentOptions]@{ MaxDepth = 8; AllowDuplicateProperties = $false }
while ($null -ne ($line = [Console]::ReadLine())) {
    $id = $null
    try {
        if ($line.Length -gt 16384) { throw 'invalid_request' }
        try {
            # Require an object and exact, case-sensitive property names before PowerShell can enumerate arrays.
            $request = [Text.Json.JsonElement]::Parse($line, $jsonOptions)
            if ($request.GetPropertyCount() -ne 3) { throw 'invalid_request' }
            $requestId = $request.GetProperty('id').GetString()
            $operation = $request.GetProperty('operation').GetString()
            $arguments = ConvertFrom-Json -InputObject $request.GetProperty('arguments').GetRawText() -AsHashtable -Depth 8 -NoEnumerate -DateKind String
        }
        catch { throw 'invalid_request' }
        if ($requestId -cnotmatch '\A[a-f0-9]{32}\z' -or $operation -isnot [string] -or
            $arguments -isnot [System.Collections.IDictionary]) {
            throw 'invalid_request'
        }
        $id = $requestId
        $result = if ($operation.Equals('status')) {
            Assert-Keys $arguments
            Get-Status
        }
        elseif ($operation.Equals('connect')) {
            Assert-Keys $arguments
            Connect-Portal
        }
        elseif ([array]::IndexOf($allowedReads, $operation) -ge 0) {
            Invoke-PortalRead $operation $arguments 3>$null 4>$null 5>$null 6>$null
        }
        else { throw 'invalid_request' }
        $response = @{ id = $id; ok = $true; data = $result }
    }
    catch [UnlicensedCountUnavailableException] {
        $response = @{ id = $id; ok = $false; error = 'count_unavailable' }
    }
    catch {
        $code = if ($_.FullyQualifiedErrorId -like 'PurviewAuditSearchResponseInvalid*') {
            'response_invalid'
        }
        else {
            $_.Exception.Message
        }
        if ($code -cnotin $errors) { $code = 'request_failed' }
        $response = @{ id = $id; ok = $false; error = $code }
    }
    $json = ConvertTo-Json -InputObject $response -Depth 12 -Compress
    [Console]::WriteLine($json)
    [Console]::Out.Flush()
}
