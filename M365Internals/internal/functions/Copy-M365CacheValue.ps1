function Copy-M365CacheValue {
    <#
    .SYNOPSIS
        Copies a value for the module cache.

    .DESCRIPTION
        Recursively copies arrays, hashtables, ordered dictionaries and custom object note properties.
        Other values pass through unchanged.

    .PARAMETER Value
        Value to copy, which may be null.

    .EXAMPLE
        Copy-M365CacheValue -Value @{ Items = @('Sample') }
    #>
    param (
        [AllowNull()]
        [object]$Value
    )

    if ($Value -is [array]) {
        $copy = $Value.Clone()
        for ($index = 0; $index -lt $copy.Length; $index++) {
            $copy[$index] = Copy-M365CacheValue -Value $copy[$index]
        }
        return ,$copy
    }

    if ($Value -is [hashtable]) {
        $copy = $Value.Clone()
        foreach ($key in @($Value.PSBase.Keys)) {
            $copy[$key] = Copy-M365CacheValue -Value $Value[$key]
        }
        return $copy
    }

    if ($Value -is [System.Collections.Specialized.OrderedDictionary]) {
        # OrderedDictionary has no clone method or comparer property. Its serialization
        # metadata lets us preserve the comparer without serializing the response values.
        $info = [System.Runtime.Serialization.SerializationInfo]::new(
            $Value.GetType(), [System.Runtime.Serialization.FormatterConverter]::new()
        )
        $context = [System.Runtime.Serialization.StreamingContext]::new([System.Runtime.Serialization.StreamingContextStates]::Clone)
        $Value.GetObjectData($info, $context)
        $keyComparer = $info.GetValue('KeyComparer', [System.Collections.IEqualityComparer])
        $copy = [System.Collections.Specialized.OrderedDictionary]::new($Value.PSBase.Count, $keyComparer)
        foreach ($entry in $Value.GetEnumerator()) {
            $copy.Add($entry.Key, (Copy-M365CacheValue -Value $entry.Value))
        }
        if ($Value.PSBase.IsReadOnly) {
            return $copy.AsReadOnly()
        }
        return $copy
    }

    if ($null -ne $Value -and $Value.PSObject.BaseObject -is [System.Management.Automation.PSCustomObject]) {
        $copy = $Value.PSObject.Copy()
        foreach ($property in $copy.PSObject.Properties) {
            if ($property -is [System.Management.Automation.PSNoteProperty]) {
                $property.Value = Copy-M365CacheValue -Value $property.Value
            }
        }
        return $copy
    }

    return $Value
}
