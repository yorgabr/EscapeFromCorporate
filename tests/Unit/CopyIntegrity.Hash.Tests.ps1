Describe 'Test-EfcCopyIntegrity (content hashing)' {

    BeforeAll {
        Import-Module (Join-Path $PSScriptRoot '..\..\src\EscapeFromCorporate\EscapeFromCorporate.psd1') -Force
    }

    BeforeEach {
        $script:Src = Join-Path $TestDrive 's'
        $script:Dst = Join-Path $TestDrive 'd'
        foreach ($root in $script:Src, $script:Dst) {
            New-Item -ItemType Directory -Path (Join-Path $root 'sub') -Force | Out-Null
            1..5 | ForEach-Object { [System.IO.File]::WriteAllText((Join-Path $root "f$_.txt"), "content $_") }
            [System.IO.File]::WriteAllText((Join-Path $root 'sub\g.txt'), 'abc')
        }
    }

    It 'FullHash checks every file and passes on identical trees' {
        InModuleScope EscapeFromCorporate -Parameters @{ S = $script:Src; D = $script:Dst } {
            param($S, $D)
            $ok = { param($a, $b) [pscustomobject]@{ ExitCode = 0; Lines = @() } }
            $r = Test-EfcCopyIntegrity -SourcePath $S -DestinationPath $D -FullHash -RobocopyRunner $ok
            $r.MismatchCount      | Should -Be 0
            $r.HashSamplesChecked | Should -Be 6
            $r.Method             | Should -Be 'RobocopyExitCode+FullSHA256'
        }
    }

    It 'FullHash detects silent corruption with the same size' {
        [System.IO.File]::WriteAllText((Join-Path $script:Dst 'f3.txt'), 'content X')
        InModuleScope EscapeFromCorporate -Parameters @{ S = $script:Src; D = $script:Dst } {
            param($S, $D)
            $ok = { param($a, $b) [pscustomobject]@{ ExitCode = 0; Lines = @() } }
            $r = Test-EfcCopyIntegrity -SourcePath $S -DestinationPath $D -FullHash -RobocopyRunner $ok
            $r.HashMismatches | Should -Be 1
            $r.MismatchCount  | Should -BeGreaterThan 0
        }
    }

    It 'counts a truncated or missing destination file as mismatch' {
        [System.IO.File]::WriteAllText((Join-Path $script:Dst 'f4.txt'), 'trunc')
        Remove-Item -LiteralPath (Join-Path $script:Dst 'sub\g.txt')
        InModuleScope EscapeFromCorporate -Parameters @{ S = $script:Src; D = $script:Dst } {
            param($S, $D)
            $ok = { param($a, $b) [pscustomobject]@{ ExitCode = 0; Lines = @() } }
            (Test-EfcCopyIntegrity -SourcePath $S -DestinationPath $D -FullHash -RobocopyRunner $ok).HashMismatches |
                Should -Be 2
        }
    }

    It 'Sample mode checks only the requested number of files' {
        InModuleScope EscapeFromCorporate -Parameters @{ S = $script:Src; D = $script:Dst } {
            param($S, $D)
            $ok = { param($a, $b) [pscustomobject]@{ ExitCode = 0; Lines = @() } }
            (Test-EfcCopyIntegrity -SourcePath $S -DestinationPath $D -SampleHashCount 3 -RobocopyRunner $ok).HashSamplesChecked |
                Should -Be 3
        }
    }

    It 'Quick mode does not hash anything' {
        InModuleScope EscapeFromCorporate -Parameters @{ S = $script:Src; D = $script:Dst } {
            param($S, $D)
            $ok = { param($a, $b) [pscustomobject]@{ ExitCode = 0; Lines = @() } }
            $r = Test-EfcCopyIntegrity -SourcePath $S -DestinationPath $D -RobocopyRunner $ok
            $r.HashSamplesChecked | Should -Be 0
            $r.Method             | Should -Be 'RobocopyExitCode'
        }
    }
}
