# Runs PSScriptAnalyzer for tools/lint.py, which prints what it finds:
#   pwsh -File tools/lint-powershell.ps1 -FileList <json array of files> -Report <json to write>
# With PSSCRIPTANALYZER_VERSION set (the CI does) it uses exactly that version;
# without it, the newest one installed. Any problem ends it with an error.
param(
    [Parameter(Mandatory = $true)][string]$FileList,
    [Parameter(Mandatory = $true)][string]$Report
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2
# No colour codes in what it says when it fails.
$PSStyle.OutputRendering = 'PlainText'

# Which findings stop a pull request (an error, the CI turns red). This is the
# only place that says it for PowerShell: a rule that is not here is a warning,
# shown on the line with the CI green. A file that cannot be parsed is always an
# error. Rules that are not checked at all: PSScriptAnalyzerSettings.psd1.
$StopRules = @(
    # The installer would not run, or would show garbled text, on Windows PowerShell 5.1.
    'PSUseCompatibleSyntax'
    'PSUseBOMForUnicodeEncodedFile'
    # Names PowerShell keeps for itself: they fail when the function is called.
    'PSReservedParams'
    'PSReservedCmdletChar'
    'PSAvoidReservedWordsAsFunctionNames'
    # Passwords in sight.
    'PSAvoidUsingConvertToSecureStringWithPlainText'
    'PSAvoidUsingUsernameAndPasswordParams'
    'PSAvoidUsingPlainTextForPassword'
)

if ($env:PSSCRIPTANALYZER_VERSION) { Import-Module PSScriptAnalyzer -RequiredVersion $env:PSSCRIPTANALYZER_VERSION }
else { Import-Module PSScriptAnalyzer }
Write-Host ('PSScriptAnalyzer ' + (Get-Module PSScriptAnalyzer).Version + ', PowerShell ' + $PSVersionTable.PSVersion)

# A name that is no longer a rule would leave the list without effect.
$known = @(Get-ScriptAnalyzerRule | ForEach-Object { $_.RuleName })
foreach ($rule in $StopRules) { if ($known -notcontains $rule) { throw ('$StopRules: no rule is called ' + $rule) } }

$root = Split-Path -Path $PSScriptRoot -Parent
# Read here: given the path, PSScriptAnalyzer goes on without the settings, in
# silence, when the file is broken.
$settings = Import-PowerShellDataFile -LiteralPath (Join-Path $root 'PSScriptAnalyzerSettings.psd1')
$analyzed = 0
$findings = @(
    foreach ($file in @(Get-Content -Raw -LiteralPath $FileList | ConvertFrom-Json)) {
        # -Path takes wildcards and provider names (x::y): a file name with [ ] or
        # :: is neither.
        $path = 'Microsoft.PowerShell.Core\FileSystem::' + [System.Management.Automation.WildcardPattern]::Escape($root + '/' + $file)
        foreach ($record in @(Invoke-ScriptAnalyzer -Path $path -Settings $settings)) {
            $level = 'warning'
            if ([string]$record.Severity -eq 'ParseError' -or $StopRules -contains $record.RuleName) { $level = 'error' }
            # A finding about the whole file has no line.
            $line = 1
            if ($record.Line -ge 1) { $line = [int]$record.Line }
            [ordered]@{ level = $level; path = $file; line = $line; rule = $record.RuleName; message = $record.Message }
        }
        $analyzed++
    }
)
ConvertTo-Json -Depth 3 -InputObject @{ analyzed = $analyzed; findings = $findings } | Set-Content -LiteralPath $Report -Encoding utf8
