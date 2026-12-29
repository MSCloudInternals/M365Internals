$adapterRoot = Join-Path $PSScriptRoot '../../M365Internals/internal/functions'
. (Join-Path $adapterRoot 'M365McpBridge.ps1')

function New-FixtureSession([string]$Product) {
    $session = [Microsoft.PowerShell.Commands.WebRequestSession]::new()
    if ($Product -ceq 'purview') {
        $session.Cookies.Add([Net.Cookie]::new('sccauth','fixture-secret','/','purview.microsoft.com'))
    }
    else {
        foreach ($name in @('RootAuthToken','SPAAuthCookie','OIDCAuthCookie')) {
            $session.Cookies.Add([Net.Cookie]::new($name,'fixture-secret','/','admin.cloud.microsoft'))
        }
    }
    $session
}
function Connect-PurviewPortal {
    param($ProfilePath,$BrowserPath,$TimeoutSeconds,$TenantId)
    if ($TimeoutSeconds -ne 60) { throw 'unexpected Purview browser timeout' }
    Write-Host 'fixture diagnostic canary'
    if ($ProfilePath -and (Test-Path -LiteralPath $ProfilePath)) { throw 'fixture connection error canary' }
    $script:purviewPortalSession = New-FixtureSession purview
    $script:purviewConnectionRevision = [object]::new()
    $script:purviewPortalConnection = @{TenantId='aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'}
}
function Get-PurviewConnection {
    param([switch]$VerifyIdentity,[switch]$Status)
    @{ AccountVerification='Verified';ResourceTenantVerification='Verified' }
}
function Get-PurviewDeviceHealth {
    @{
        UpdatedLast1DayCount=1;Last1DayCount=2;Last3DayCount=3;Last7DayCount=4;Last30DayCount=5
        Raw = 'fixture-secret'
    }
}
$script:fixtureAuditContinuationReads = 0
function Get-PurviewAuditSearchResult {
    param($PageSize,$ContinuationToken)
    if ($ContinuationToken -and ($ContinuationToken -cne 'fixture-secret+/%=' -or $PageSize -ne 1)) { throw 'fixture request mismatch' }
    if ($ContinuationToken) {
        $script:fixtureAuditContinuationReads++
        switch ($script:fixtureAuditContinuationReads) {
            1 { return @{ Records=@();HasMorePages=$true;PageNumber=0 } }
            2 { return $null }
            3 { return @{ Records=@();HasMorePages='false' } }
            4 { return @{ HasMorePages=$false } }
            5 { return @{ Records=@(@{jobId='extra'}, @{jobId='unexpected'});HasMorePages=$false } }
            6 { return @{ Records=@('invalid record');HasMorePages=$false } }
            7 { return @{ Records=@();HasMorePages=$false;RecordCount=1 } }
            8 {
                throw [System.Management.Automation.ErrorRecord]::new(
                    [System.IO.InvalidDataException]::new('fixture invalid page canary'),
                    'PurviewAuditSearchResponseInvalid', 'InvalidData', $null
                )
            }
        }
        @{ Records=@(@{jobId='second';searchName='second';createdTimeUtc='2026-01-01';Raw='fixture-secret'});HasMorePages=$false;PageNumber=0;RecordCount=1;CurrentPageResultCount=0 }
    } else {
        @{ Records=@(@{jobId='first';searchName='first';createdTimeUtc='2026-01-02';Raw='fixture-secret'});HasMorePages=$true;ContinuationToken='fixture-secret+/%=';PageNumber=0 }
    }
}
function Get-PurviewEDiscoveryCase {
    param($Id)
    if ($Id -eq 'drift') {
        $script:purviewPortalSession = New-FixtureSession purview
    }
    @{id='case-one';displayName='Case One';status='Active';caseType='Standard';Raw='fixture-secret'}
}
function Connect-M365Portal {
    param($KeyFilePath,$TenantId,[switch]$Browser,[switch]$SSO,$BrowserPath,$ProfilePath,$TimeoutSeconds)
    if ($env:MSCI_WORKER_AUTH -eq 'passkey' -and -not $KeyFilePath) { throw 'missing fixture key' }
    if ($env:MSCI_WORKER_AUTH -eq 'browser' -and -not $Browser) { throw 'missing browser selector' }
    if ($env:MSCI_WORKER_AUTH -eq 'sso' -and -not $SSO) { throw 'missing SSO selector' }
    if ($Browser -or $SSO) {
        if ($TimeoutSeconds -ne 60) { throw 'unexpected M365 interactive timeout' }
    } elseif ($PSBoundParameters.ContainsKey('TimeoutSeconds')) {
        throw 'unexpected passkey timeout parameter'
    }
    Write-Host 'fixture connection canary'
    $script:m365PortalSession = New-FixtureSession m365
    $script:m365PortalConnection = @{TenantId='bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb'}
}
function Test-M365PortalIdentity {
    @{ AccountVerification='Verified';ResourceTenantVerification='Verified' }
}
function Get-M365AdminUserSetting {
    param($Name,[switch]$Force,[switch]$Raw)
    if (-not $Force) { throw 'expected fresh user setting' }
    if ($Name -ceq 'UnlicensedUserCount' -and -not $Raw) {
        $script:fixtureUnlicensedReads++
        switch ($script:fixtureUnlicensedReads) {
            1 { return [pscustomobject]@{ Value=5L; RawData=5L; Endpoint='fixture-secret' } }
            3 { return [pscustomobject]@{ Value=-1L; RawData=-1L; Endpoint='fixture-secret' } }
            4 { return [pscustomobject]@{ Value=-1; RawData=-1; Endpoint='fixture-secret' } }
            5 { return [pscustomobject]@{ Value=@(7L); RawData=@(7L); Endpoint='fixture-secret' } }
            6 { return [pscustomobject]@{ Value=-2; RawData=-2 } }
            7 { return [pscustomobject]@{ Value=-1; RawData=0 } }
            8 { return [pscustomobject]@{ Value=0; RawData=-1 } }
            9 { return [pscustomobject]@{ Value='-1'; RawData=-1 } }
            10 { return [pscustomobject]@{ Value=-1; RawData='-1' } }
            11 { return [pscustomobject]@{ Value=-1.0; RawData=-1 } }
            12 { return [pscustomobject]@{ Value=-1; RawData=-1.0 } }
            13 { return [pscustomobject]@{ Value=-1; RawData=@(-1) } }
            14 { return [pscustomobject]@{ Value=-1 } }
            15 { throw 'count_unavailable' }
        }
        return [pscustomobject]@{ Value=0L; RawData=0L; Endpoint='fixture-secret' }
    }
    if ($Name -cne 'CurrentUser' -or -not $Raw) { throw 'unexpected user setting' }
    # The actual M365 module republishes metadata during normal refresh.
    $script:m365PortalConnection = @{TenantId=$script:m365PortalConnection.TenantId}
    @{ UserInfo=@{ObjectId='fixture-admin';UserPrincipalName='admin@example.test';DisplayName=("A`u{20bb7}B`n" + ("x" * 194) + "`u{20bb7}");Raw='fixture-secret'} }
}
function Get-M365AdminReportSetting {
    [CmdletBinding()]
    param($Name,[switch]$Force)
    if (-not $Force) { throw 'expected fresh report' }
    if ($Name -ceq 'DeviceCount') {
        $script:fixtureDeviceReads++
        if ($script:fixtureDeviceReads -eq 2) { return [pscustomobject]@{ Value=-1; RawData=-1 } }
        if ($script:fixtureDeviceReads -eq 3) { $script:m365PortalSession = New-FixtureSession m365 }
        return [pscustomobject]@{ Value=0L; RawData=0L; Endpoint='fixture-secret' }
    }
    if ($Name -cne 'UserCount') { throw 'unexpected report' }
    $script:fixtureUserReads++
    switch ($script:fixtureUserReads) {
        1 { return [pscustomobject]@{ Value=4294967296L; RawData='004294967296'; Endpoint='fixture-secret' } }
        2 { return [pscustomobject]@{ Value=9007199254740991L; RawData=9007199254740991L } }
        3 { return $null }
        4 { return [pscustomobject]@{ Value=7 } }
        5 { return [pscustomobject]@{ RawData=7 } }
        6 { return [pscustomobject]@{ Value=7; RawData=[pscustomobject]@{ Value=7; Raw='fixture-secret' } } }
        7 { return [pscustomobject]@{ Value=7; RawData=@(7) } }
        8 { return [pscustomobject]@{ Value=7; RawData='7.0' } }
        9 { return [pscustomobject]@{ Value=7; RawData='8' } }
        10 { return [pscustomobject]@{ Value=-1; RawData=-1 } }
        11 { return [pscustomobject]@{ Value=$false; RawData=$false } }
        12 { return [pscustomobject]@{ Value=1.5; RawData=1.5 } }
        13 { return [pscustomobject]@{ Value=9007199254740992L; RawData=9007199254740992L } }
        14 { return [pscustomobject]@{ Value='7'; RawData='7' } }
        15 { return [pscustomobject]@{ Value=7; RawData='9223372036854775808' } }
    }
}
$script:fixtureFlagReads = @{}
function Get-M365AdminTenantSetting {
    [CmdletBinding()]
    [OutputType([pscustomobject], [object[]], [bool], [string], [int])]
    param([string]$Name,[switch]$Force,[switch]$Raw)
    if (-not $Force -or -not $Raw -or $PSBoundParameters.Count -ne 3) {
        throw 'expected one fresh raw tenant setting'
    }
    if ($Name -cin 'ReportsPrivacyEnabled', 'HasObjectsWithDirSyncErrors') {
        $script:fixtureFlagReads[$Name]++
        $first = $Name -ceq 'ReportsPrivacyEnabled'
        switch ($script:fixtureFlagReads[$Name]) {
            1 { return $first }
            2 { return -not $first }
            3 { return $null }
            4 { return 'false' }
            5 { return 1 }
            6 { return ,@($false) }
            7 { return $true, $false }
            8 { return [pscustomobject]@{ Value=$true; isEligible=$true; Raw='fixture-secret' } }
            9 { throw 'fixture tenant flag error canary' }
            10 { $script:m365PortalSession = New-FixtureSession m365; return $true }
        }
    }
    if ($Name -ceq 'UnifiedStorageQuotaEligibility') {
        $script:fixtureFlagReads[$Name]++
        $quota = [pscustomobject]@{ isEligible=$false; isOverQuota=$true; Details='fixture-secret' }
        switch ($script:fixtureFlagReads[$Name]) {
            2 { $quota.isEligible=$true; $quota.isOverQuota=$false }
            3 { return $null }
            4 { return $true }
            5 { return ,@($quota) }
            6 { return $quota, $quota }
            7 { return [pscustomobject]@{ isOverQuota=$true } }
            8 { return [pscustomobject]@{ IsEligible=$true } }
            9 { $quota.isEligible=$null }
            10 { $quota.isEligible='true' }
            11 { $quota.isEligible=0 }
            12 { $quota.isEligible=@($false) }
            13 { $quota.isEligible=[pscustomobject]@{ Value=$true } }
        }
        return $quota
    }
    if ($Name -cne 'DirectorySyncManagement') { throw 'unexpected tenant setting' }
    $sync = [pscustomobject]@{
        IsDirSyncEnabled=$true; IsSyncNormal=$false
        IsPasswordSyncEnabled=$true; IsPasswordSyncNormal=$false; IsDirSyncObjectErrors=$true
        MachineName='fixture-machine-canary'; AccountName='fixture-account-canary'
        SupportLink='https://fixture.invalid/canary'; Details=@{ id='fixture-secret' }
    }
    $script:fixtureSyncReads++
    switch ($script:fixtureSyncReads) {
        2 { $sync.IsDirSyncEnabled=$false; $sync.IsPasswordSyncEnabled=$false; $sync.IsDirSyncObjectErrors=$false }
        3 { return $null }
        4 { return ,@($sync) }
        5 { return $sync, $sync }
        6 { $sync.PSObject.Properties.Remove('IsSyncNormal') }
        7 {
            $sync.PSObject.Properties.Remove('IsDirSyncEnabled')
            $sync | Add-Member -NotePropertyName isDirSyncEnabled -NotePropertyValue $true
        }
        8 { $sync.IsDirSyncEnabled=$null }
        9 { $sync.IsSyncNormal='false' }
        10 { $sync.IsPasswordSyncEnabled=1 }
        11 { $sync.IsPasswordSyncNormal=@($false) }
        12 { $sync.IsDirSyncObjectErrors=@($true, $false) }
        13 { $sync.IsDirSyncObjectErrors=[pscustomobject]@{ Value=$true } }
        14 { throw 'fixture sync error canary' }
        15 { $script:m365PortalSession = New-FixtureSession m365 }
    }
    $sync
}
function Get-M365AdminHealth {
    [CmdletBinding()]
    [OutputType([pscustomobject], [object[]])]
    param($Name,$Top,[switch]$Force,[switch]$Raw)
    if (-not $Force -or -not $Raw) { throw 'expected fresh raw health data' }
    if ($Name -ceq 'ServiceHealthActiveCM' -and -not $PSBoundParameters.ContainsKey('Top')) {
        $service = [pscustomobject]@{ Incidents=@('fixture-secret') }
        $health = [pscustomobject]@{ StatusText='Service healthy'; ServiceStatus=@($service) * 31 }
        $script:fixtureHealthReads++
        switch ($script:fixtureHealthReads) {
            2 { $health.StatusText='x' * 500; $health.ServiceStatus=@() }
            3 { $health.ServiceStatus=@($service) }
            4 { return $null }
            5 { return ,@($health) }
            6 { return [pscustomobject]@{ ServiceStatus=@() } }
            7 { $health.StatusText=$null }
            8 { $health.StatusText=" `t" }
            9 { $health.StatusText='x' * 501 }
            10 { $health.StatusText=@('healthy') }
            11 { $health.StatusText=1 }
            12 { return [pscustomobject]@{ StatusText='healthy' } }
            13 { $health.ServiceStatus=$null }
            14 { $health.ServiceStatus=$service }
            15 { $health.ServiceStatus='fixture-secret' }
            16 { $health.StatusText="healthy`nfixture-secret" }
            17 { $health.StatusText="healthy`u{0085}" }
            18 { $health.StatusText="`u{FEFF}" }
            19 { $health.StatusText="`u{6b63}`u{5e38} `u{1f469}`u{200d}`u{1f4bb}" }
        }
        return $health
    }
    if ($Name -cne 'MessageCenterMessages' -or $Top -isnot [int] -or $Top -ne 1) { throw 'unexpected health query' }
    # The portal can ignore Top. No message content should reach the client.
    $summary = [pscustomobject]@{ UnreadMessageCount=4294967296L; Messages=@([pscustomobject]@{ Body='fixture-secret' }) * 721 }
    $script:fixtureMessageReads++
    switch ($script:fixtureMessageReads) {
        2 { $summary.UnreadMessageCount=0 }
        3 { $summary.UnreadMessageCount=9007199254740991L }
        4 { return $null }
        5 { return ,@($summary) }
        6 { return [pscustomobject]@{ Messages=@() } }
        7 { $summary.UnreadMessageCount=$null }
        8 { $summary.UnreadMessageCount=-1L }
        9 { $summary.UnreadMessageCount=9007199254740992L }
        10 { $summary.UnreadMessageCount=-1 }
        11 { $summary.UnreadMessageCount=1.0 }
        12 { $summary.UnreadMessageCount='1' }
        13 { $summary.UnreadMessageCount=$true }
        14 { $summary.UnreadMessageCount=@(1L) }
        15 { throw 'fixture message error canary' }
    }
    $summary
}
function Get-M365AdminMicrosoft365BackupSetting {
    [CmdletBinding()]
    [OutputType([pscustomobject], [object[]])]
    param($Name,[switch]$Force)
    if ($Name -cne 'BackupRestoreSolution' -or -not $Force) { throw 'unexpected backup query' }
    $state = [pscustomobject]@{ status='disabled'; disableReason='Policy'; lastModifiedBy=@{ id='fixture-secret' } }
    $backup = [pscustomobject]@{ serviceStatus=$state; activeConsumer='fixture-secret' }
    $report = [pscustomobject]@{ RawData=$backup; serviceStatus=$state }
    $script:fixtureBackupReads++
    switch ($script:fixtureBackupReads) {
        2 { $state.status='enabled'; $state.disableReason=$null }
        3 { $state.status='x' * 100; $state.disableReason='y' * 200 }
        4 { $state.disableReason='' }
        5 { return $null }
        6 { return ,@($report) }
        7 { $report.RawData=$state }
        8 { $backup.serviceStatus=$null }
        9 { $backup.serviceStatus=@($state) }
        10 { $backup.serviceStatus=[pscustomobject]@{ disableReason=$null } }
        11 { $state.status=$null }
        12 { $state.status=' ' }
        13 { $state.status='x' * 101 }
        14 { $state.status=@('enabled') }
        15 { $state.status=$false }
        16 { $backup.serviceStatus=[pscustomobject]@{ status='enabled' } }
        17 { $state.disableReason='y' * 201 }
        18 { $state.disableReason=@('Policy') }
        19 { $state.disableReason=0 }
        20 { $state.disableReason=[pscustomobject]@{ id='fixture-secret' } }
        21 { return $backup }
        22 { $report.RawData=$null }
        23 { $report.RawData=@($backup) }
        24 { $state.status="dis`0abled" }
        25 { $state.status="disabled`u{009f}" }
        26 { $state.disableReason="Policy`tcanary" }
        27 { $state.disableReason="Policy`u{007f}" }
        28 { $state.disableReason="Policy`u{0080}" }
        29 { $state.status="D`u{e9}sactiv`u{e9}"; $state.disableReason="`u{7b56}`u{7565} `u{1f512}" }
        30 { $script:m365PortalSession = New-FixtureSession m365 }
    }
    $report
}
function Get-M365AdminEnhancedRestoreStatus {
    [CmdletBinding()]
    param([switch]$Force)
    if (-not $Force) { throw 'expected fresh restore status' }
    $summary = [pscustomobject]@{
        SiteOffboardingCount=0; DriveOffboardingCount=$null; MailboxOffboardingCount=7
        RawResponses=@('fixture-secret')
    }
    $script:fixtureRestoreReads++
    switch ($script:fixtureRestoreReads) {
        2 { $summary.SiteOffboardingCount=$null; $summary.MailboxOffboardingCount=$null }
        3 { $summary.DriveOffboardingCount=2147483647L }
        4 { return $null }
        5 { return [pscustomobject]@{ SiteOffboardingCount=0; MailboxOffboardingCount=7 } }
        6 { return ,@($summary) }
        7 { $summary.SiteOffboardingCount=-1 }
        8 { $summary.DriveOffboardingCount=$false }
        9 { $summary.MailboxOffboardingCount=1.5 }
        10 { $summary.SiteOffboardingCount='7' }
        11 { $summary.DriveOffboardingCount=@(7) }
        12 { $summary.MailboxOffboardingCount=@{ Value=7 } }
        13 { $summary.SiteOffboardingCount=2147483648L }
    }
    $summary
}
function Invoke-M365PortalRequest {
    param($Path,$WebSession,[switch]$SkipConnectionRefresh,[switch]$SkipAutoHeal,[switch]$RawResponse)
    if ($Path -ne '/admin/api/Domains/List' -or -not $RawResponse -or -not $SkipAutoHeal -or -not $SkipConnectionRefresh) {
        throw 'unexpected fixture endpoint'
    }
    $script:fixtureDomainReads++
    switch ($script:fixtureDomainReads) {
        1 { @{ Content = '[{"Name":"example.test","Raw":"fixture-secret"}]' } }
        2 { @{ Content = '{"Domains":[]}' } }
        3 { @{ Content = '{"value":[{"Name":" ","DomainName":"alternate.test"},{"Name":12,"id":"fallback.test"}]}' } }
        4 { @{ Content = '[{"Name":"first.test"},{}]' } }
        5 { @{ Content = '[null]' } }
        6 { @{ Content = '[[{"Name":"nested.test"}]]' } }
        7 { @{ Content = '[{"Name":"\u0000"}]' } }
        8 { @{ Content = ('[{"Name":"' + ('x' * 254) + '"}]') } }
        9 { @{ Content = '[{"Name":42}]' } }
        10 { @{ Content = '[{"Name":"\u200e"}]' } }
        11 { @{ Content = '[{"DomainName":"one.test"},{"id":"two.test"}]' } }
        default { @{ Content = '[]' } }
    }
}
