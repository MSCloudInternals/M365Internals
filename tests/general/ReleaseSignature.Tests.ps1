Describe 'M365Internals release signature verification' -Skip:(-not $IsWindows) {
    BeforeAll {
        $verifier = Join-Path $PSScriptRoot '../../build/Confirm-M365ReleaseSignature.ps1'
        $subject = 'CN=Offline test publisher'
        $profileEku = '1.3.6.1.4.1.311.97.1.2.3.4'

        function Save-SimulatedSignature($ModulePath, $Signature) {
            Get-ChildItem -LiteralPath $ModulePath -Recurse -File |
                Where-Object Extension -in '.psd1', '.psm1', '.ps1xml' |
                ForEach-Object { Export-Clixml -LiteralPath "$($_.FullName).signature" -InputObject $Signature }
        }
    }

    BeforeEach {
        $modulePath = Join-Path $TestDrive ([guid]::NewGuid().ToString())
        $null = New-Item -Path (Join-Path $modulePath 'nested') -ItemType Directory -Force
        Set-Content -LiteralPath (Join-Path $modulePath 'M365Internals.psd1') -Value '@{}'
        Set-Content -LiteralPath (Join-Path $modulePath 'M365Internals.psm1') -Value '# Module'
        Set-Content -LiteralPath (Join-Path $modulePath 'nested/Formats.ps1xml') -Value '<Configuration />'
        Set-Content -LiteralPath (Join-Path $modulePath 'README.md') -Value '# Documentation'
    }

    It 'rejects an unsigned module using Windows Authenticode' {
        { & $verifier -ModulePath $modulePath -ExpectedSubject $subject -ExpectedProfileEku $profileEku } |
            Should -Throw '*Status: NotSigned*'
    }

    It 'rejects a missing <entryPoint>' -ForEach @(
        @{ entryPoint = 'M365Internals.psd1' }
        @{ entryPoint = 'M365Internals.psm1' }
    ) {
        Remove-Item -LiteralPath (Join-Path $modulePath $entryPoint)
        { & $verifier -ModulePath $modulePath -ExpectedSubject $subject -ExpectedProfileEku $profileEku } |
            Should -Throw "*missing $entryPoint*"
    }

    Context 'with simulated Authenticode verification results' {
        BeforeEach {
            $signature = @{
                Status = 'Valid'
                SignatureType = 'Authenticode'
                TimeStamperCertificate = @{ Subject = 'CN=Offline test timestamper' }
                SignerCertificate = @{
                    Subject = $subject
                    Extensions = @{
                        '2.5.29.37' = @{ EnhancedKeyUsages = @(@{ Value = $profileEku }) }
                    }
                }
            }
            Mock Get-AuthenticodeSignature { Import-Clixml -LiteralPath "$LiteralPath.signature" }
        }

        It 'verifies the manifest, module and nested format file' {
            Save-SimulatedSignature -ModulePath $modulePath -Signature $signature
            & $verifier -ModulePath $modulePath -ExpectedSubject $subject -ExpectedProfileEku $profileEku
            Should -Invoke Get-AuthenticodeSignature -Exactly 3
            Should -Invoke Get-AuthenticodeSignature -Exactly 1 -ParameterFilter { $LiteralPath -like '*Formats.ps1xml' }
        }

        It 'rejects <reason>' -ForEach @(
            @{ reason = 'a hash mismatch'; field = 'Status'; value = 'HashMismatch'; message = '*Status: HashMismatch*' }
            @{ reason = 'a catalog signature'; field = 'SignatureType'; value = 'Catalog'; message = '*valid embedded Authenticode signature*' }
            @{ reason = 'a missing timestamp'; field = 'TimeStamperCertificate'; value = $null; message = '*Missing Authenticode timestamp*' }
        ) {
            $signature[$field] = $value
            Save-SimulatedSignature -ModulePath $modulePath -Signature $signature
            { & $verifier -ModulePath $modulePath -ExpectedSubject $subject -ExpectedProfileEku $profileEku } |
                Should -Throw $message
        }

        It 'rejects the wrong publisher' {
            $signature.SignerCertificate.Subject = 'CN=Another publisher'
            Save-SimulatedSignature -ModulePath $modulePath -Signature $signature
            { & $verifier -ModulePath $modulePath -ExpectedSubject $subject -ExpectedProfileEku $profileEku } |
                Should -Throw '*Unexpected Authenticode signer*'
        }

        It 'rejects the wrong profile EKU' {
            $signature.SignerCertificate.Extensions['2.5.29.37'].EnhancedKeyUsages[0].Value = '1.3.6.1.4.1.311.97.4.3.2.1'
            Save-SimulatedSignature -ModulePath $modulePath -Signature $signature
            { & $verifier -ModulePath $modulePath -ExpectedSubject $subject -ExpectedProfileEku $profileEku } |
                Should -Throw '*Unexpected Artifact Signing certificate profile*'
        }
    }
}
