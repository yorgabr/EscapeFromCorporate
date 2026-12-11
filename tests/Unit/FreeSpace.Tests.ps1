Describe 'Get-EfcFreeSpace' {

    BeforeAll {
        Import-Module (Join-Path $PSScriptRoot '..\..\src\EscapeFromCorporate\EscapeFromCorporate.psd1') -Force
    }

    It 'queries the nearest existing ancestor of a destination that does not exist yet' {
        InModuleScope EscapeFromCorporate -Parameters @{ Root = $TestDrive } {
            param($Root)
            $p = { param($d, $ms) [pscustomobject]@{ FreeBytes = [long]5000; TimedOut = $false; Error = 0 } }
            $r = Get-EfcFreeSpace -Path (Join-Path $Root 'not\there\yet') -Provider $p
            $r.Known       | Should -BeTrue
            $r.FreeBytes   | Should -Be 5000
            $r.QueriedPath | Should -Be $Root.TrimEnd('\')
        }
    }

    It 'reports unknown (never throws) on timeout, Win32 error or provider failure' {
        InModuleScope EscapeFromCorporate -Parameters @{ Root = $TestDrive } {
            param($Root)
            (Get-EfcFreeSpace -Path $Root -Provider { [pscustomobject]@{ FreeBytes = 0; TimedOut = $true; Error = 0 } }).Known  | Should -BeFalse
            (Get-EfcFreeSpace -Path $Root -Provider { [pscustomobject]@{ FreeBytes = 0; TimedOut = $false; Error = 5 } }).Known | Should -BeFalse
            (Get-EfcFreeSpace -Path $Root -Provider { throw 'boom' }).Known                                                      | Should -BeFalse
        }
    }

    It 'answers for a real local folder using the native call' {
        InModuleScope EscapeFromCorporate -Parameters @{ Root = $TestDrive } {
            param($Root)
            $r = Get-EfcFreeSpace -Path $Root
            $r.Known     | Should -BeTrue
            $r.FreeBytes | Should -BeGreaterThan 0
        }
    }
}

Describe 'Test-EfcPreflight (destination free space)' {

    BeforeAll {
        Import-Module (Join-Path $PSScriptRoot '..\..\src\EscapeFromCorporate\EscapeFromCorporate.psd1') -Force
    }

    BeforeEach {
        $script:Src = Join-Path $TestDrive 'src'
        New-Item -ItemType Directory -Path $script:Src -Force | Out-Null
    }

    It 'refuses when free space is below pending bytes plus 1%' {
        InModuleScope EscapeFromCorporate -Parameters @{ Src = $script:Src; Dst = (Join-Path $TestDrive 'dst') } {
            param($Src, $Dst)
            Mock ConvertFrom-RobocopyLine { [pscustomobject]@{ Type = 'File'; Size = [long]1000 } }
            $r = Test-EfcPreflight -SourcePath $Src -DestinationPath $Dst -Enumerate -AllowSameDrive `
                -RobocopyRunner { param($a, $b) , 'x' } `
                -FreeSpaceProvider { param($d, $ms) [pscustomobject]@{ FreeBytes = [long]1009; TimedOut = $false; Error = 0 } }
            $r.IsValid  | Should -BeFalse
            ($r.Messages -join ' ') | Should -Match 'Not enough free space'
        }
    }

    It 'accepts when it fits, and only warns when free space is unknown' {
        InModuleScope EscapeFromCorporate -Parameters @{ Src = $script:Src; Dst = (Join-Path $TestDrive 'dst') } {
            param($Src, $Dst)
            Mock ConvertFrom-RobocopyLine { [pscustomobject]@{ Type = 'File'; Size = [long]1000 } }
            $fits = Test-EfcPreflight -SourcePath $Src -DestinationPath $Dst -Enumerate -AllowSameDrive `
                -RobocopyRunner { param($a, $b) , 'x' } `
                -FreeSpaceProvider { param($d, $ms) [pscustomobject]@{ FreeBytes = [long]1010; TimedOut = $false; Error = 0 } }
            $fits.IsValid | Should -BeTrue

            $unk = Test-EfcPreflight -SourcePath $Src -DestinationPath $Dst -Enumerate -AllowSameDrive `
                -RobocopyRunner { param($a, $b) , 'x' } `
                -FreeSpaceProvider { param($d, $ms) [pscustomobject]@{ FreeBytes = 0; TimedOut = $true; Error = 0 } }
            $unk.IsValid        | Should -BeTrue
            @($unk.Warnings).Count | Should -Be 1
        }
    }

    It '-SkipFreeSpaceCheck disables the guard' {
        InModuleScope EscapeFromCorporate -Parameters @{ Src = $script:Src; Dst = (Join-Path $TestDrive 'dst') } {
            param($Src, $Dst)
            Mock ConvertFrom-RobocopyLine { [pscustomobject]@{ Type = 'File'; Size = [long]1000 } }
            $r = Test-EfcPreflight -SourcePath $Src -DestinationPath $Dst -Enumerate -AllowSameDrive -SkipFreeSpaceCheck `
                -RobocopyRunner { param($a, $b) , 'x' } `
                -FreeSpaceProvider { param($d, $ms) [pscustomobject]@{ FreeBytes = [long]1; TimedOut = $false; Error = 0 } }
            $r.IsValid | Should -BeTrue
        }
    }
}
