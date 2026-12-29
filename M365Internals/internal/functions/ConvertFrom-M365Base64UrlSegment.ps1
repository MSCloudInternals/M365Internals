function ConvertFrom-M365Base64UrlSegment {
    <#
    .SYNOPSIS
        Decodes a Base64Url-encoded segment as text or bytes.

    .DESCRIPTION
        Normalizes URL-safe Base64 characters and padding before decoding the value.
        Returns UTF-8 text for JWT payloads or raw bytes for passkey data.

    .PARAMETER Value
        The Base64Url-encoded segment to decode.

    .PARAMETER AsByteStream
        Return the decoded byte array without interpreting it as text.

    .EXAMPLE
        ConvertFrom-M365Base64UrlSegment -Value 'eyJzdWIiOiIxMjMifQ'

        Decodes the supplied JWT segment into its UTF-8 JSON text.

    .OUTPUTS
        String or Byte[]
    #>
    [OutputType([string], [byte[]])]
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Value,

        [switch]$AsByteStream
    )

    $normalizedValue = $Value.Replace('-', '+').Replace('_', '/')
    switch ($normalizedValue.Length % 4) {
        1 { throw 'The supplied Base64Url value has an invalid length.' }
        2 { $normalizedValue += '==' }
        3 { $normalizedValue += '=' }
    }

    $bytes = [System.Convert]::FromBase64String($normalizedValue)
    if ($AsByteStream) {
        $PSCmdlet.WriteObject($bytes, $false)
        return
    }

    [System.Text.Encoding]::UTF8.GetString($bytes)
}
