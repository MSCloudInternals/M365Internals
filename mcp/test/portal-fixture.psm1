$adapterRoot = Join-Path $PSScriptRoot '../../M365Internals/internal/functions'
. (Join-Path $adapterRoot 'Get-M365McpPortalContext.ps1')
. (Join-Path $adapterRoot 'Get-M365McpDomainPayload.ps1')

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
    # The actual M365 module republishes metadata during normal refresh.
    $script:m365PortalConnection = @{TenantId=$script:m365PortalConnection.TenantId}
    @{ UserInfo=@{ObjectId='fixture-admin';UserPrincipalName='admin@example.test';DisplayName='Lab Admin';Raw='fixture-secret'} }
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
