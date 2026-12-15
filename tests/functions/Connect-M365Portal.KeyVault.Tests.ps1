Describe 'Connect-M365Portal Key Vault passkey descriptor' {
    BeforeEach {
        Mock Get-Command -ModuleName M365Internals -ParameterFilter { $Name -in 'Get-AzAccessToken', 'az' } { }
        Mock Invoke-RestMethod -ModuleName M365Internals { throw 'Offline token boundary' }
        Mock Invoke-WebRequest -ModuleName M365Internals { throw 'Unexpected network operation' }

        $descriptorPath = Join-Path $TestDrive 'test-vault-passkey.json'
    }

    It 'rejects invalid Key Vault service identifiers before token acquisition' -ForEach @(
        @{ KeyVault = @{ keyId = 'https://fixtures.example.test/keys/passkey' } }
        @{ KeyVault = @{ keyId = 'https://test-vault.vault.azure.net.example.test/keys/passkey' } }
        @{ KeyVault = @{ keyId = 'http://test-vault.vault.azure.net/keys/passkey' } }
        @{ KeyVault = @{ keyId = 'https://test-vault.vault.azure.net:8443/keys/passkey' } }
        @{ KeyVault = @{ keyId = 'https://username@test-vault.vault.azure.net/keys/passkey' } }
        @{ KeyVault = @{ keyId = 'https://test-vault.vault.azure.net/keys/passkey?metadata=value' } }
        @{ KeyVault = @{ keyId = 'https://test-vault.vault.azure.net/keys/passkey#metadata' } }
        @{ KeyVault = @{ keyId = 'https://test-vault.vault.azure.net/secrets/passkey'; keyName = 'passkey' } }
        @{ KeyVault = @{ vaultName = 'test-vault.example.test'; keyName = 'passkey' } }
        @{ KeyVault = @{ vaultName = 'test-vault'; keyName = 'nested/passkey' } }
    ) {
        @{
            username     = 'fixture@example.test'
            userHandle   = 'ZmFrZQ'
            credentialId = 'c2VjdXJl'
            keyVault     = $KeyVault
        } | ConvertTo-Json | Set-Content -LiteralPath $descriptorPath

        { Connect-M365Portal -Passkey -KeyFilePath $descriptorPath } | Should -Throw '*Azure Key Vault key identifier*'
        Should -Invoke Get-Command -ModuleName M365Internals -Times 0 -Exactly -ParameterFilter { $Name -in 'Get-AzAccessToken', 'az' }
        Should -Invoke Invoke-RestMethod -ModuleName M365Internals -Times 0 -Exactly
        Should -Invoke Invoke-WebRequest -ModuleName M365Internals -Times 0 -Exactly
    }

    It 'recognizes the documented <Description> identifier' -ForEach @(
        @{ Description = 'versioned vault'; KeyVault = @{ keyId = 'https://test-vault.vault.azure.net/keys/passkey/1234567890abcdef1234567890abcdef' } }
        @{ Description = 'vault name and key'; KeyVault = @{ vaultName = 'test-vault'; keyName = 'passkey' } }
        @{ Description = 'Managed HSM'; KeyVault = @{ keyId = 'https://test-vault.managedhsm.azure.net/keys/passkey' } }
    ) {
        @{
            username     = 'fixture@example.test'
            userHandle   = 'ZmFrZQ'
            credentialId = 'c2VjdXJl'
            keyVault     = $KeyVault
        } | ConvertTo-Json | Set-Content -LiteralPath $descriptorPath

        { Connect-M365Portal -Passkey -KeyFilePath $descriptorPath } | Should -Throw '*Could not obtain an Azure Key Vault access token*'
        Should -Invoke Invoke-RestMethod -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter { ([uri]$Uri).Host -eq '169.254.169.254' }
        Should -Invoke Invoke-WebRequest -ModuleName M365Internals -Times 0 -Exactly
    }

    It 'uses the configured vault to sign the assertion on the normal portal connection path' {
        $keyId = 'https://test-vault.vault.azure.net/keys/passkey/1234567890abcdef1234567890abcdef'
        @{
            username     = 'fixture@example.test'
            userHandle   = 'ZmFrZQ'
            credentialId = 'c2VjdXJl'
            signCount    = 4
            keyVault     = @{ keyId = $keyId }
        } | ConvertTo-Json | Set-Content -LiteralPath $descriptorPath

        $sidecarPath = "$descriptorPath.browser-counter"
        [System.IO.File]::WriteAllText($sidecarPath, 'ignored synthetic sidecar')

        Mock Get-M365AdminLoginState -ModuleName M365Internals {
            [pscustomobject]@{
                LoginUrl = 'https://login.microsoftonline.com/common/authorize'
                Config   = [pscustomobject]@{
                    urlGetCredentialType = 'https://login.microsoftonline.com/common/GetCredentialType'
                    urlPost              = 'https://login.microsoftonline.com/common/login'
                    urlCancel            = 'https://login.microsoftonline.com/common/cancel'
                    sFT                  = 'fixture-flow'
                }
            }
        }
        Mock Get-M365LoginPageConfig -ModuleName M365Internals {
            [pscustomobject]@{
                sFidoChallenge   = 'fixture-challenge'
                arrFidoAllowList = @()
                urlPost          = 'https://login.microsoftonline.com/common/login'
            }
        }
        Mock Invoke-RestMethod -ModuleName M365Internals -ParameterFilter { ([uri]$Uri).Host -eq '169.254.169.254' } {
            @{ access_token = 'synthetic-vault-token' }
        }
        Mock Invoke-RestMethod -ModuleName M365Internals -ParameterFilter { ([uri]$Uri).AbsolutePath -like '*GetCredentialType' } { }
        Mock Invoke-RestMethod -ModuleName M365Internals -ParameterFilter { ([uri]$Uri).Host -eq 'test-vault.vault.azure.net' } {
            $bytes = [byte[]]::new(64)
            $bytes[31] = 1
            $bytes[63] = 1
            @{ value = [Convert]::ToBase64String($bytes).TrimEnd('=') }
        }
        Mock Invoke-WebRequest -ModuleName M365Internals -ParameterFilter { ([uri]$Uri).AbsolutePath -eq '/common/fido/get' } {
            @{ Content = 'fixture' }
        }
        Mock Invoke-WebRequest -ModuleName M365Internals -ParameterFilter { ([uri]$Uri).AbsolutePath -eq '/common/login' } {
            $wire = ($Body.assertion | ConvertFrom-Json).authenticatorData.Replace('-', '+').Replace('_', '/')
            $authenticatorData = [Convert]::FromBase64String($wire.PadRight(4 * [int][Math]::Ceiling($wire.Length / 4), '='))
            $authenticatorData[33..36] | Should -Be @(0, 0, 0, 4)
            $WebSession.Cookies.Add([System.Net.Cookie]::new('ESTSAUTHPERSISTENT', 'fixture', '/', 'login.microsoftonline.com'))
            @{ Content = '<form action="https://admin.cloud.microsoft/"></form>' }
        }
        Mock Complete-M365AdminPortalSignIn -ModuleName M365Internals {
            [Microsoft.PowerShell.Commands.WebRequestSession]::new()
        }
        Mock Connect-M365AuthArtifactSet -ModuleName M365Internals { 'synthetic portal connection' }

        Connect-M365Portal -Passkey -KeyFilePath $descriptorPath | Should -Be 'synthetic portal connection'
        [System.IO.File]::ReadAllText($sidecarPath) | Should -BeExactly 'ignored synthetic sidecar'
        "$sidecarPath.lock" | Should -Not -Exist
        Should -Invoke Invoke-RestMethod -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $Uri -eq "$keyId/sign?api-version=7.4" -and $Method -eq 'Post' -and $MaximumRedirection -eq 0 -and
            $Headers.Authorization -eq 'Bearer synthetic-vault-token' -and
            (ConvertFrom-Json -InputObject $Body).alg -eq 'ES256'
        }
        Should -Invoke Connect-M365AuthArtifactSet -ModuleName M365Internals -Times 1 -Exactly -ParameterFilter {
            $AuthFlow -eq 'SoftwarePasskey' -and $PortalWebSession -is [Microsoft.PowerShell.Commands.WebRequestSession]
        }
    }
}
