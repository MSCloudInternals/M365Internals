BeforeEach {
    InModuleScope M365Internals {
        $script:m365PortalSession = [Microsoft.PowerShell.Commands.WebRequestSession]::new()
        $script:m365PortalConnectionGeneration = [guid]::NewGuid()
        $script:m365PortalConnection = [pscustomobject]@{ TenantId = 'tenant-1234' }
        $script:m365PortalHeaders = @{ AjaxSessionKey = 'fixture'; 'x-portal-routekey' = 'fixture' }
    }
}

AfterEach {
    InModuleScope M365Internals {
        $script:m365PortalSession = $null
        $script:m365PortalConnectionGeneration = $null
        $script:m365PortalConnection = $null
        $script:m365PortalHeaders = $null
    }
}
