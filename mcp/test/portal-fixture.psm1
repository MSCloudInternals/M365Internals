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
    @{ UserInfo=@{ObjectId='fixture-admin';UserPrincipalName='admin@example.test';DisplayName='Lab Admin';Raw='fixture-secret'} }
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
    if ($script:fixtureDomainReads -gt 1) {
        @{ Content = '[]' }
    } else {
        @{ Content = '[{"Name":"example.test","Raw":"fixture-secret"}]' }
    }
}
