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
}
