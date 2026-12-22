# PSScriptAnalyzer, the analyzer of the PowerShell code: tools/lint.py powershell
# runs it here and in the CI. See "Static analysis" in docs/development.md.
# Which findings stop a pull request is decided in tools/lint-powershell.ps1.
@{
    # Every default rule, but these. A rule that is wrong only in one place is
    # silenced there instead, with a SuppressMessageAttribute and its reason.
    ExcludeRules = @(
        # hikari.ps1 is an interactive installer and the others are test runs:
        # what they write is for the person in front, with colours, and must not
        # end up in the output of a function.
        'PSAvoidUsingWriteHost'
        # These two are for the cmdlets a module gives its users. The functions
        # here are internal: nobody calls them with -WhatIf (the installer asks
        # by itself), and Split-HikariLines does return several lines.
        'PSUseShouldProcessForStateChangingFunctions'
        'PSUseSingularNouns'
    )
    Rules        = @{
        # Off by default. hikari.ps1 has to run on the Windows PowerShell 5.1
        # every Windows has: syntax it lacks (?:, ??, &&...) stops the installer
        # before its first line.
        PSUseCompatibleSyntax = @{
            Enable         = $true
            TargetVersions = @('5.1', '7.0')
        }
        # Named parameters everywhere, except in the calls to these helpers of
        # the tests: hundreds, always with the same two or three values.
        PSAvoidUsingPositionalParameters = @{
            Enable           = $true
            CommandAllowList = @('Assert-Equal', 'Assert-Throws', 'Invoke-TestInstall', 'Test-Interface')
        }
    }
}
