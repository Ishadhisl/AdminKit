function New-AkPassword {
    <#
    .SYNOPSIS
        Generates a cryptographically secure random password.
    .DESCRIPTION
        Uses System.Security.Cryptography.RandomNumberGenerator to build a password
        with at least 16 characters containing uppercase, lowercase, digits, and symbols.
    .PARAMETER Length
        Password length. Minimum 16.
    #>
    [CmdletBinding()]
    param(
        [Parameter()]
        [ValidateRange(16, 128)]
        [int]$Length = 16
    )

    $upper = 'ABCDEFGHJKLMNPQRSTUVWXYZ'
    $lower = 'abcdefghijkmnopqrstuvwxyz'
    $digits = '23456789'
    $symbols = '!@#$%^&*()-_=+'
    $allChars = $upper + $lower + $digits + $symbols

    $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    try {
        $bytes = New-Object byte[] ($Length * 4)
        $rng.GetBytes($bytes)

        $chars = New-Object System.Collections.Generic.List[char]
        # Guarantee at least one from each character class
        $chars.Add($upper[[BitConverter]::ToUInt32($bytes, 0) % $upper.Length])
        $chars.Add($lower[[BitConverter]::ToUInt32($bytes, 4) % $lower.Length])
        $chars.Add($digits[[BitConverter]::ToUInt32($bytes, 8) % $digits.Length])
        $chars.Add($symbols[[BitConverter]::ToUInt32($bytes, 12) % $symbols.Length])

        for ($i = 4; $i -lt $Length; $i++) {
            $idx = [BitConverter]::ToUInt32($bytes, ($i * 4) % $bytes.Length) % $allChars.Length
            $chars.Add($allChars[$idx])
        }

        # Fisher-Yates shuffle
        for ($i = $chars.Count - 1; $i -gt 0; $i--) {
            $swapBytes = New-Object byte[] 4
            $rng.GetBytes($swapBytes)
            $j = [BitConverter]::ToUInt32($swapBytes, 0) % ($i + 1)
            $tmp = $chars[$i]
            $chars[$i] = $chars[$j]
            $chars[$j] = $tmp
        }

        return -join $chars
    }
    finally {
        $rng.Dispose()
    }
}
