function Copy-M365CacheValue {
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
