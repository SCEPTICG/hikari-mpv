# Tests for install/hikari.ps1, without Pester. Run from anywhere:
#   pwsh -NoProfile -File tests/install.Tests.ps1
# Exit code 0 when everything passes. Windows paths are simulated with temporary
# folders and an injected environment; nothing is downloaded. Runs on Windows
# and Linux. With Lua 5.1 or LuaJIT (lua, or the one HIKARI_TEST_LUA
# names) it also compares the installer's language rules with the ones of the
# mpv scripts; without it that part is skipped.

# For PSScriptAnalyzer (see docs/development.md).
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSReviewUnusedParameter', '', Justification = 'The fakes take the parameters of what they stand in for, used or not.')]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidOverwritingBuiltInCmdlets', '', Justification = 'Fake Read-Host, Write-Host and Copy-Item, on purpose and for one test.')]
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingEmptyCatchBlock', '', Justification = 'Attempts whose result is checked on the next lines.')]
param()

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version 2

$env:HIKARI_INSTALL_TEST = '1'
$env:HIKARI_LANG = 'en'
$RepoRoot = Split-Path -Path $PSScriptRoot -Parent
$InstallScript = [System.IO.Path]::Combine($RepoRoot, 'install', 'hikari.ps1')
$IexHarness = [System.IO.Path]::Combine($PSScriptRoot, 'iex-harness.ps1')

# The installer keeps everything inside one script block run in a scope of its
# own (so that iex leaves nothing behind). The tests need its functions and
# $script: variables here, so they take that script block from the file and
# dot-source it; with HIKARI_INSTALL_TEST set it stops before running anything.
function Get-InstallerBody {
    param([string]$Path)
    $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$null, [ref]$parseErrors)
    if (@($parseErrors).Count -gt 0) { throw ('parse errors in ' + $Path) }
    $found = $ast.Find({
            param($n)
            $n -is [System.Management.Automation.Language.ScriptBlockExpressionAst] -and
            $n.Parent -is [System.Management.Automation.Language.CommandAst] -and
            $n.Parent.CommandElements.Count -ge 2 -and
            $n.Parent.CommandElements[0] -is [System.Management.Automation.Language.ParenExpressionAst] -and
            [object]::ReferenceEquals($n.Parent.CommandElements[1], $n)
        }, $true)
    if ($null -eq $found) { throw ('installer body not found in ' + $Path) }
    return $found.ScriptBlock.GetScriptBlock()
}
. (Get-InstallerBody $InstallScript)
$script:HikariQuiet = $true
# The tests that drive the old number questions run as if there were no
# interactive console; the keyboard menu tests below switch it on themselves.
$script:HikariConsoleProbe = { $false }
# The details of every step (-Verbose) reach Write-HikariInfo, as many tests
# check them; the summary has tests of its own, which switch this off. No
# animations and ASCII glyphs unless a test asks for them.
$script:HikariVerbose = $true
$script:HikariFancyProbe = { $false }
$script:HikariUnicodeProbe = { $false }

$script:Passed = 0
$script:Failed = 0
# Run as administrator (the Windows runners of GitHub Actions always are), the
# installer on purpose takes with -Yes only folders under Program Files or
# ProgramData, and without -Yes it first asks whether to go on. The installer is
# not changed for the tests: in an elevated run the test folders go under
# ProgramData, so the runs with the real machine (-Yes, iex, -File, sosc 0.3.0)
# still install and uninstall, now through the elevated code; the interactive
# ones answer that question ($AdminAnswer); and 'administrator for real' checks
# that a folder in the user's TEMP is refused. Without administrator rights
# (Linux, a normal Windows user) nothing changes and that last case is skipped.
$RealAdmin = [bool](Test-HikariAdmin)
$UserTemp = [System.IO.Path]::GetTempPath()
$TestBase = $UserTemp
if ($RealAdmin) {
    if (-not $env:ProgramData) { throw 'running as administrator, but ProgramData is not set' }
    $TestBase = $env:ProgramData
}
$AdminAnswer = @()
if ($RealAdmin) { $AdminAnswer = @('y') }
$TestRoot = [System.IO.Path]::Combine($TestBase, 'hikari-tests-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $TestRoot | Out-Null
if ($RealAdmin) { Write-Host ('note running as administrator: test folders in ' + $TestRoot) }

function Test-Case {
    param([string]$Name, [scriptblock]$Body)
    $script:HikariWarnings.Clear()
    $script:NonInteractive = $true
    # Invoke-HikariMain sets it from the real machine; one case must not pass it on.
    $script:HikariElevated = $false
    try {
        & $Body
        $script:Passed++
        Write-Host ('ok   ' + $Name)
    }
    catch {
        $script:Failed++
        Write-Host ('FAIL ' + $Name) -ForegroundColor Red
        Write-Host ('     ' + $_.Exception.Message + ' (line ' + $_.InvocationInfo.ScriptLineNumber + ')') -ForegroundColor Red
    }
}

function Assert-Equal {
    param($Actual, $Expected, [string]$What = 'value')
    if (-not [object]::Equals($Actual, $Expected)) {
        throw ("{0}: expected [{1}], got [{2}]" -f $What, $Expected, $Actual)
    }
}

function Assert-True {
    param($Condition, [string]$What)
    if (-not $Condition) { throw ('expected true: ' + $What) }
}

function Assert-Throws {
    param([scriptblock]$Body, [string]$Like = '*', [string]$What = 'call')
    $threw = $false
    try { & $Body } catch {
        $threw = $true
        if ($_.Exception.Message -notlike $Like) { throw ("{0} threw [{1}], expected like [{2}]" -f $What, $_.Exception.Message, $Like) }
    }
    if (-not $threw) { throw ($What + ' did not throw') }
}

function P {
    param([string[]]$Parts)
    $r = $Parts[0]
    for ($i = 1; $i -lt $Parts.Count; $i++) { $r = [System.IO.Path]::Combine($r, $Parts[$i]) }
    return $r
}

function New-TestDir {
    param([string]$Name)
    $d = P @($TestRoot, $Name)
    New-Item -ItemType Directory -Path $d -Force | Out-Null
    return $d
}

# A link to the folder $Target at $Path: a junction, or a symbolic link where
# there are no junctions (on Linux, New-Item -ItemType Junction makes nothing
# and says nothing). False when neither can be made (Windows without the right
# to make symbolic links falls back on the junction).
function New-TestFolderLink {
    param([string]$Path, [string]$Target)
    foreach ($type in @('Junction', 'SymbolicLink')) {
        try { New-Item -ItemType $type -Path $Path -Target $Target -ErrorAction Stop | Out-Null } catch { }
        $item = Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
        if ($null -ne $item -and (Test-HikariLink $item)) { return $true }
    }
    return $false
}

function Set-TestFile {
    param([string]$Path, [string]$Content = 'x')
    $dir = Split-Path -Path $Path -Parent
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    [System.IO.File]::WriteAllText($Path, $Content, (New-Object System.Text.UTF8Encoding($false)))
}

function Get-TestText {
    param([string]$Path)
    return [System.IO.File]::ReadAllText($Path)
}

function Get-TestBytes {
    param([string]$Path)
    return [System.IO.File]::ReadAllBytes($Path)
}

function Test-HasBom {
    param([string]$Path)
    $b = Get-TestBytes $Path
    return ($b.Length -ge 3 -and $b[0] -eq 0xEF -and $b[1] -eq 0xBB -and $b[2] -eq 0xBF)
}

# Fake Windows environment rooted in a temp folder.
$script:FakeCommands = @{}
$script:FakeReadOnly = @()
function New-FakeEnv {
    param([string]$Base)
    return @{
        LocalAppData    = (P @($Base, 'Local'))
        AppData         = (P @($Base, 'Roaming'))
        UserProfile     = (P @($Base, 'User'))
        ProgramFiles    = (P @($Base, 'Program Files'))
        ProgramFilesX86 = $null
        ProgramData     = (P @($Base, 'ProgramData'))
        MpvHome         = $null
        IsAdmin         = $false
        FindCommand     = { param([string]$Name) if ($script:FakeCommands.ContainsKey($Name)) { return $script:FakeCommands[$Name] } return $null }
        TestWritable    = {
            param([string]$Path)
            foreach ($r in $script:FakeReadOnly) { if (Test-HikariSamePath $r $Path) { return $false } }
            return $true
        }
    }
}

function Reset-Fake {
    $script:FakeCommands = @{}
    $script:FakeReadOnly = @()
}

# Fake downloads: URL -> local file.
$script:FakeDownloads = @{}
$script:HikariDownloader = {
    param([string]$Url, [string]$OutFile)
    if (-not $script:FakeDownloads.ContainsKey($Url)) { throw ('unexpected download ' + $Url) }
    Copy-Item -LiteralPath $script:FakeDownloads[$Url] -Destination $OutFile -Force
}

function New-FakeUoscZip {
    param([string]$Dir)
    $src = P @($Dir, 'uosc-src')
    Set-TestFile (P @($src, 'scripts', 'uosc', 'main.lua')) '-- fake uosc main'
    Set-TestFile (P @($src, 'scripts', 'uosc', 'lib', 'utils.lua')) '-- fake uosc lib'
    Set-TestFile (P @($src, 'fonts', 'uosc_icons.otf')) 'icons'
    Set-TestFile (P @($src, 'fonts', 'uosc_textures.ttf')) 'textures'
    $zip = P @($Dir, 'uosc.zip')
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [System.IO.Compression.ZipFile]::CreateFromDirectory($src, $zip)
    return $zip
}

# A zip like Anime4K's release: flat, every shader hikari needs and a few more.
# -Hostile adds entries that must never be extracted (other names, folders,
# paths going up); -Missing leaves one required shader out.
function New-FakeAnime4KZip {
    param([string]$Dir, [switch]$Hostile, [string]$Missing = '')
    New-Item -ItemType Directory -Path $Dir -Force | Out-Null
    $zip = P @($Dir, 'Anime4K_v4.0.zip')
    if (Test-Path -LiteralPath $zip) { Remove-Item -LiteralPath $zip }
    Add-Type -AssemblyName System.IO.Compression
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $archive = [System.IO.Compression.ZipFile]::Open($zip, 'Create')
    try {
        $names = @($script:Anime4KRequired) + @('Anime4K_Thin_HQ.glsl', 'Anime4K_Darken_Fast.glsl')
        if ($Hostile) { $names += @('evil.lua', 'sub/Anime4K_Nested.glsl', '../Anime4K_Up.glsl', 'Anime4K_x.glsl.lua', 'README.md') }
        foreach ($n in $names) {
            if ($n -eq $Missing) { continue }
            $entry = $archive.CreateEntry($n)
            $w = New-Object System.IO.StreamWriter($entry.Open())
            try { $w.Write('// fake ' + $n) } finally { $w.Dispose() }
        }
    }
    finally { $archive.Dispose() }
    return $zip
}

# A zip like suji's release: LICENSE and suji\ at the root.
function New-FakeSujiZip {
    param([string]$Dir)
    $src = P @($Dir, 'suji-src')
    Set-TestFile (P @($src, 'LICENSE')) 'LGPL-2.1'
    Set-TestFile (P @($src, 'suji', 'main.lua')) '-- fake suji main'
    Set-TestFile (P @($src, 'suji', 'core', 'menu.lua')) '-- fake suji core'
    Set-TestFile (P @($src, 'suji', 'modules', 'time.lua')) '-- fake suji module'
    $zip = P @($Dir, 'suji.zip')
    if (Test-Path -LiteralPath $zip) { Remove-Item -LiteralPath $zip }
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [System.IO.Compression.ZipFile]::CreateFromDirectory($src, $zip)
    return $zip
}

# Prepares fake uosc/suji/thumbfast/Anime4K downloads with matching hashes;
# returns artifacts (without suji: see New-FakeSujiArtifacts).
function New-FakeArtifacts {
    param([string]$Dir)
    New-Item -ItemType Directory -Path $Dir -Force | Out-Null
    $zip = New-FakeUoscZip $Dir
    $thumb = P @($Dir, 'thumbfast-src.lua')
    Set-TestFile $thumb '-- fake thumbfast'
    $a4k = New-FakeAnime4KZip (P @($Dir, 'a4k'))
    $suji = New-FakeSujiZip $Dir
    $script:UoscSha256 = Get-HikariFileSha256 $zip
    $script:ThumbfastSha256 = Get-HikariFileSha256 $thumb
    $script:Anime4KSha256 = Get-HikariFileSha256 $a4k
    $script:SujiSha256 = Get-HikariFileSha256 $suji
    $script:FakeDownloads = @{}
    $script:FakeDownloads[$script:UoscUrl] = $zip
    $script:FakeDownloads[$script:ThumbfastUrl] = $thumb
    $script:FakeDownloads[$script:Anime4KUrl] = $a4k
    $script:FakeDownloads[$script:SujiUrl] = $suji
    $work = P @($Dir, 'work')
    New-Item -ItemType Directory -Path $work -Force | Out-Null
    return (Get-HikariArtifacts -TempDir $work)
}

# The same downloads, with suji in the artifacts too.
function New-FakeSujiArtifacts {
    param([string]$Dir)
    [void](New-FakeArtifacts $Dir)
    $work = P @($Dir, 'work-suji')
    New-Item -ItemType Directory -Path $work -Force | Out-Null
    return (Get-HikariArtifacts -TempDir $work -NeedSuji $true)
}

$OriginalUoscSha = $script:UoscSha256
$OriginalThumbSha = $script:ThumbfastSha256
$OriginalAnime4KSha = $script:Anime4KSha256
$OriginalSujiSha = $script:SujiSha256
# The graphics card the tests see unless they say otherwise.
$script:HikariGpuProbe = { @('Intel(R) UHD Graphics 620') }
# The Windows display language the tests see unless they say otherwise.
$script:HikariUiCultureProbe = { 'en-US' }
Remove-Item Env:\HIKARI_MPV_LANG -ErrorAction SilentlyContinue
$Source = Get-HikariSource -TempDir $TestRoot

# ---------------------------------------------------------------------------
# Script hygiene
# ---------------------------------------------------------------------------

Test-Case 'hikari.ps1 is pure ASCII (Windows PowerShell 5.1 reads it as ANSI)' {
    $bytes = Get-TestBytes $InstallScript
    $bad = @($bytes | Where-Object { $_ -gt 127 })
    Assert-Equal $bad.Count 0 'non-ASCII bytes'
}

Test-Case 'hikari.ps1 avoids PowerShell 7-only syntax' {
    $text = Get-TestText $InstallScript
    $tokens = $null; $errors = $null
    [void][System.Management.Automation.Language.Parser]::ParseInput($text, [ref]$tokens, [ref]$errors)
    Assert-Equal @($errors).Count 0 'parse errors'
    $kinds = @($tokens | ForEach-Object { $_.Kind.ToString() })
    foreach ($k in @('QuestionQuestion', 'QuestionQuestionEquals', 'QuestionDot', 'QuestionLBracket', 'AndAnd', 'OrOr')) {
        Assert-True (-not ($kinds -contains $k)) ('token ' + $k)
    }
    $ternary = @($tokens | Where-Object { $_.Kind.ToString() -eq 'QuestionMark' })
    Assert-Equal $ternary.Count 0 'ternary operator'
    Assert-True ($text -notmatch 'Invoke-Expression|\biex\b.*\(') 'no Invoke-Expression'
}

Test-Case 'repository hikari files have no BOM' {
    foreach ($f in @(Get-ChildItem -LiteralPath (P @($RepoRoot, 'portable_config')) -Recurse -File)) {
        Assert-True (-not (Test-HasBom $f.FullName)) ('BOM in ' + $f.Name)
    }
}

Test-Case 'Spanish messages decode their \u escapes' {
    Set-HikariLanguage 'es'
    try {
        Assert-Equal (T 'invalid') ('Opci' + [char]0x00F3 + 'n no v' + [char]0x00E1 + 'lida.') 'es invalid'
        Assert-True ((T 'menu').Contains("`n")) 'menu has line breaks'
        Assert-True ((T 'release_unpublished').Contains('install\hikari.ps1')) 'single backslash'
        foreach ($k in $script:HikariStringsEn.Keys) { Assert-True ($script:HikariStringsEs.ContainsKey($k)) ('es key ' + $k) }
        foreach ($k in $script:HikariStringsEs.Keys) { Assert-True ($script:HikariStringsEn.ContainsKey($k)) ('en key ' + $k) }
    }
    finally { Set-HikariLanguage 'en' }
    Assert-True ((T 'release_unpublished').Contains('install\hikari.ps1')) 'en single backslash'
}

# ---------------------------------------------------------------------------
# Detection
# ---------------------------------------------------------------------------

Test-Case 'detects AnimeJaNai with portable_config' {
    Reset-Fake
    $base = New-TestDir 'det-aj'
    $e = New-FakeEnv $base
    $exe = P @($base, 'Local', 'Programs', 'mpv-AnimeJaNai', 'mpvnet.exe')
    Set-TestFile $exe
    New-Item -ItemType Directory -Path (P @($base, 'Local', 'Programs', 'mpv-AnimeJaNai', 'portable_config')) | Out-Null
    $found = @(Find-HikariPlayers -Env $e)
    Assert-Equal $found.Count 1 'candidates'
    Assert-Equal $found[0].Kind 'AnimeJaNai' 'kind'
    Assert-Equal $found[0].Exe (Get-HikariFullPath $exe) 'exe'
    Assert-Equal $found[0].ConfigDir (Get-HikariFullPath (P @($base, 'Local', 'Programs', 'mpv-AnimeJaNai', 'portable_config'))) 'config'
    Assert-True $found[0].Portable 'portable'
    Assert-True $found[0].Writable 'writable'
    Assert-Equal $found[0].UserConfigDir (P @($base, 'Roaming', 'mpv.net')) 'fallback'
}

Test-Case 'mpv.net without portable_config uses %APPDATA%\mpv.net' {
    Reset-Fake
    $base = New-TestDir 'det-net'
    $e = New-FakeEnv $base
    $exe = P @($base, 'Local', 'Programs', 'mpv.net', 'mpvnet.exe')
    Set-TestFile $exe
    $found = @(Find-HikariPlayers -Env $e)
    Assert-Equal $found.Count 1 'candidates'
    Assert-Equal $found[0].Kind 'mpv.net' 'kind'
    Assert-Equal $found[0].ConfigDir (Get-HikariFullPath (P @($base, 'Roaming', 'mpv.net'))) 'config'
    Assert-True (-not $found[0].Portable) 'not portable'
    Assert-True (-not $found[0].Exists) 'folder not there yet'
}

Test-Case 'mpv.net with portable_config (Program Files) uses it' {
    Reset-Fake
    $base = New-TestDir 'det-net-portable'
    $e = New-FakeEnv $base
    $exe = P @($base, 'Program Files', 'mpv.net', 'mpvnet.exe')
    Set-TestFile $exe
    New-Item -ItemType Directory -Path (P @($base, 'Program Files', 'mpv.net', 'portable_config')) | Out-Null
    $found = @(Find-HikariPlayers -Env $e)
    Assert-Equal $found.Count 1 'candidates'
    Assert-Equal $found[0].ConfigDir (Get-HikariFullPath (P @($base, 'Program Files', 'mpv.net', 'portable_config'))) 'config'
}

Test-Case 'mpv in PATH, scoop shim and %APPDATA%\mpv' {
    Reset-Fake
    $base = New-TestDir 'det-mpv'
    $e = New-FakeEnv $base
    $real = P @($base, 'User', 'scoop', 'apps', 'mpv', '1.0', 'mpv.exe')
    Set-TestFile $real
    New-Item -ItemType Directory -Path (P @($base, 'User', 'scoop', 'apps', 'mpv', '1.0', 'portable_config')) | Out-Null
    $shim = P @($base, 'User', 'scoop', 'shims', 'mpv.exe')
    Set-TestFile $shim
    Set-TestFile (P @($base, 'User', 'scoop', 'shims', 'mpv.shim')) ('path = "' + $real + '"' + "`r`n")
    $script:FakeCommands['mpv.exe'] = $shim
    $plain = P @($base, 'Program Files', 'mpv', 'mpv.exe')
    Set-TestFile $plain
    $found = @(Find-HikariPlayers -Env $e)
    Assert-Equal $found.Count 2 'candidates'
    Assert-Equal $found[0].Exe (Get-HikariFullPath $real) 'shim resolved'
    Assert-Equal $found[0].ConfigDir (Get-HikariFullPath (P @($base, 'User', 'scoop', 'apps', 'mpv', '1.0', 'portable_config'))) 'scoop portable'
    Assert-Equal $found[1].Kind 'mpv' 'kind'
    Assert-Equal $found[1].ConfigDir (Get-HikariFullPath (P @($base, 'Roaming', 'mpv'))) 'user config'
}

Test-Case 'config folders without a player are listed' {
    Reset-Fake
    $base = New-TestDir 'det-folders'
    $e = New-FakeEnv $base
    New-Item -ItemType Directory -Path (P @($base, 'Roaming', 'mpv')) -Force | Out-Null
    New-Item -ItemType Directory -Path (P @($base, 'Roaming', 'mpv.net')) -Force | Out-Null
    $found = @(Find-HikariPlayers -Env $e)
    Assert-Equal $found.Count 2 'candidates'
    Assert-Equal $found[0].Kind 'folder' 'kind 0'
    Assert-Equal $found[1].Kind 'folder' 'kind 1'
    Assert-Equal $found[0].Exe '' 'no exe'
}

Test-Case 'deduplicates by config folder' {
    Reset-Fake
    $base = New-TestDir 'det-dedup'
    $e = New-FakeEnv $base
    $exe = P @($base, 'Program Files', 'mpv', 'mpv.exe')
    Set-TestFile $exe
    $other = P @($base, 'Tools', 'mpv', 'mpv.exe')
    Set-TestFile $other
    $script:FakeCommands['mpv.exe'] = $other
    New-Item -ItemType Directory -Path (P @($base, 'Roaming', 'mpv')) -Force | Out-Null
    $found = @(Find-HikariPlayers -Env $e)
    Assert-Equal $found.Count 1 'one entry for %APPDATA%\mpv'
    Assert-Equal $found[0].Kind 'mpv' 'player wins over bare folder'
    Assert-Equal $found[0].Exe (Get-HikariFullPath $other) 'first exe found (PATH) kept'
}

Test-Case 'marks folders without write permission and offers the user folder' {
    Reset-Fake
    $base = New-TestDir 'det-ro'
    $e = New-FakeEnv $base
    Set-TestFile (P @($base, 'Program Files', 'mpv', 'mpv.exe'))
    $portable = P @($base, 'Program Files', 'mpv', 'portable_config')
    New-Item -ItemType Directory -Path $portable | Out-Null
    $script:FakeReadOnly = @($portable)
    $found = @(Find-HikariPlayers -Env $e)
    Assert-Equal $found.Count 1 'candidates'
    Assert-True (-not $found[0].Writable) 'not writable'
    Assert-Equal $found[0].UserConfigDir (P @($base, 'Roaming', 'mpv')) 'fallback'
    $script:NonInteractive = $true
    $r = Resolve-HikariWritable -Env $e -Candidate $found[0]
    Assert-Equal $r $null 'skipped with -Yes'
    $script:NonInteractive = $false
    function Read-HikariLine { param([string]$Prompt) return 'y' }
    try {
        $r = Resolve-HikariWritable -Env $e -Candidate $found[0]
        Assert-Equal $r.ConfigDir (Get-HikariFullPath (P @($base, 'Roaming', 'mpv'))) 'fallback chosen'
        Assert-True ($script:HikariWarnings.Count -ge 2) 'warned (read-only + portable note)'
    }
    finally {
        Remove-Item Function:\Read-HikariLine
        $script:NonInteractive = $true
    }
}

Test-Case 'default write test really writes (and cleans up)' {
    $d = New-TestDir 'writable'
    Assert-True (Test-HikariDirWritable $d) 'writable dir'
    Assert-True (Test-HikariDirWritable (P @($d, 'not', 'yet'))) 'missing dir: tests nearest parent'
    Assert-Equal @(Get-ChildItem -LiteralPath $d -Force).Count 0 'probe removed'
}

Test-Case 'MPV_HOME replaces %APPDATA%\mpv for mpv' {
    Reset-Fake
    $base = New-TestDir 'det-home'
    $e = New-FakeEnv $base
    $e.MpvHome = P @($base, 'MyMpv')
    Set-TestFile (P @($base, 'Program Files', 'mpv', 'mpv.exe'))
    $found = @(Find-HikariPlayers -Env $e)
    Assert-Equal $found[0].ConfigDir (Get-HikariFullPath (P @($base, 'MyMpv'))) 'config'
}

Test-Case 'reports hikari already installed (record or by hand)' {
    Reset-Fake
    $base = New-TestDir 'det-installed'
    $e = New-FakeEnv $base
    $mpv = P @($base, 'Roaming', 'mpv')
    Set-TestFile (P @($mpv, 'hikari-installed.txt')) "# x`r`nhikari_version=1.2.3`r`n"
    $net = P @($base, 'Roaming', 'mpv.net')
    Set-TestFile (P @($net, 'scripts', 'hikari-palettes.lua')) '--'
    $found = @(Find-HikariPlayers -Env $e)
    Assert-True $found[0].Installed 'record'
    Assert-Equal $found[0].InstalledVersion '1.2.3' 'version'
    Assert-True (-not $found[0].Manual) 'not manual'
    Assert-True $found[1].Installed 'manual'
    Assert-True $found[1].Manual 'manual flag'
}

Test-Case 'a typed portable_config next to mpvnet.exe is recognised' {
    Reset-Fake
    $base = New-TestDir 'manual-target'
    $e = New-FakeEnv $base
    $exe = P @($base, 'Apps', 'Mi reproductor', 'mpvnet.exe')
    Set-TestFile $exe
    $cfg = P @($base, 'Apps', 'Mi reproductor', 'portable_config')
    $c = Resolve-HikariManualTarget -Env $e -Path ('"' + $cfg + '"') -Candidates @()
    Assert-Equal $c.Kind 'mpv.net' 'kind'
    Assert-Equal $c.Exe $exe 'exe'
    $c2 = Resolve-HikariManualTarget -Env $e -Path (P @($base, 'Elsewhere')) -Candidates @()
    Assert-Equal $c2.Kind 'folder' 'plain folder'
}

Test-Case 'selection parsing' {
    $s = ConvertFrom-HikariSelection -Text '1,3' -Count 3
    Assert-Equal ([string]::Join(',', $s.Indexes)) '0,2' 'indexes'
    $s = ConvertFrom-HikariSelection -Text ' 2 , o ' -Count 2
    Assert-True $s.Other 'other'
    Assert-Equal ([string]::Join(',', $s.Indexes)) '1' 'index with other'
    Assert-True (ConvertFrom-HikariSelection -Text '0' -Count 2).Quit 'quit'
    Assert-Equal (ConvertFrom-HikariSelection -Text '4' -Count 3) $null 'out of range'
    Assert-Equal (ConvertFrom-HikariSelection -Text 'abc' -Count 3) $null 'garbage'
    Assert-Equal (ConvertFrom-HikariSelection -Text '' -Count 3) $null 'empty'
}

# ---------------------------------------------------------------------------
# Managed blocks
# ---------------------------------------------------------------------------

$BlockB = $script:BlockBegin
$BlockE = $script:BlockEnd

Test-Case 'block appended to an LF file, idempotent, removable' {
    $orig = "a=1`nb=2`n"
    $t1 = Set-HikariBlockText -Text $orig -BlockLines @('x', 'y')
    Assert-Equal $t1 ("a=1`nb=2`n" + $BlockB + "`nx`ny`n" + $BlockE + "`n") 'appended'
    $t2 = Set-HikariBlockText -Text $t1 -BlockLines @('x', 'y')
    Assert-Equal $t2 $t1 'idempotent'
    Assert-Equal (Remove-HikariBlockText -Text $t1) $orig 'removed'
}

Test-Case 'block keeps CRLF and replaces in place' {
    $orig = "a=1`r`n" + $BlockB + "`r`nold`r`n" + $BlockE + "`r`nz=9`r`n"
    $t = Set-HikariBlockText -Text $orig -BlockLines @('new1', 'new2')
    Assert-Equal $t ("a=1`r`n" + $BlockB + "`r`nnew1`r`nnew2`r`n" + $BlockE + "`r`nz=9`r`n") 'replaced in place'
    Assert-Equal (Remove-HikariBlockText -Text $t) "a=1`r`nz=9`r`n" 'removed in place'
}

Test-Case 'block on a file without final newline and on an empty file' {
    $t = Set-HikariBlockText -Text 'a=1' -BlockLines @('x')
    Assert-Equal $t ("a=1`r`n" + $BlockB + "`r`nx`r`n" + $BlockE + "`r`n") 'no final newline (no line ending known: CRLF)'
    $t = Set-HikariBlockText -Text "a=1`nb" -BlockLines @('x')
    Assert-Equal $t ("a=1`nb`n" + $BlockB + "`nx`n" + $BlockE + "`n") 'LF detected'
    $t = Set-HikariBlockText -Text '' -BlockLines @('x')
    Assert-Equal $t ($BlockB + "`r`nx`r`n" + $BlockE + "`r`n") 'empty'
    Assert-Equal (Remove-HikariBlockText -Text $t) '' 'back to empty'
}

Test-Case 'incomplete or repeated block is refused' {
    Assert-Throws { Set-HikariBlockText -Text ($BlockB + "`nx`n") -BlockLines @('y') } '*incomplete*' 'begin only'
    Assert-Throws { Remove-HikariBlockText -Text ("x`n" + $BlockE + "`n") } '*incomplete*' 'end only'
    Assert-Throws { Remove-HikariBlockText -Text ($BlockB + "`n" + $BlockE + "`n" + $BlockB + "`n" + $BlockE + "`n") } '*incomplete*' 'twice'
}

Test-Case 'mpv.conf block: options, includes last, [default] after a profile' {
    $b = Get-HikariMpvConfBlock "sub-font=Arial`n"
    Assert-Equal ([string]::Join('|', $b.Lines)) 'osc=no|osd-bar=no|include="~~/hikari-video.conf"|include="~~/hikari-palette.conf"|include="~~/hikari-subs.conf"|include="~~/hikari-upscale.conf"|include="~~/hikari-language.conf"' 'lines'
    Assert-True (-not ($b.Lines -contains 'border=no')) 'no border=no'
    $b = Get-HikariMpvConfBlock "vo=gpu`n[anime]`nprofile-cond=1`n"
    Assert-Equal $b.Lines[0] '[default]' 'default section'
    $b = Get-HikariMpvConfBlock "[anime]`nx=1`n[default]`ny=2`n"
    Assert-True (-not ($b.Lines -contains '[default]')) 'already back at [default]'
    $b = Get-HikariMpvConfBlock ("a=1`n" + $BlockB + "`nosc=no`n" + $BlockE + "`n[after]`nz=1`n")
    Assert-Equal $b.Lines[0] '[default]' 'the block moves to the end, so a profile after the old block counts'
}

Test-Case 'mpv.conf profile headers follow mpv rules' {
    Assert-Equal (Get-HikariProfileHeader '[anime] # my profile') 'anime' 'comment after header'
    Assert-Equal (Get-HikariProfileHeader '  [anime]  ') 'anime' 'blanks around'
    Assert-Equal (Get-HikariProfileHeader '[ anime ]') ' anime ' 'name not trimmed (as mpv)'
    Assert-Equal (Get-HikariProfileHeader '[]') '' 'empty header'
    Assert-Equal (Get-HikariProfileHeader '[anime]x') $null 'extra characters: not a header'
    Assert-Equal (Get-HikariProfileHeader '[anime') $null 'no closing bracket'
    Assert-Equal (Get-HikariProfileHeader '# [anime]') $null 'commented out'
    Assert-Equal (Get-HikariProfileHeader 'sub-font=[x]') $null 'option line'
    Assert-True (Get-HikariMpvConfBlock "[anime] # c`nx=1`n").NeedsDefault 'header with comment needs [default]'
    Assert-True (Get-HikariMpvConfBlock "[anime]`n[DEFAULT]`n").NeedsDefault '[DEFAULT] is another profile'
    Assert-True (-not (Get-HikariMpvConfBlock "[anime]`n[]`nx=1`n").NeedsDefault) '[] is the default profile'
    Assert-True (-not (Get-HikariMpvConfBlock "[anime]`n  [default]  # back`n").NeedsDefault) '[default] with blanks and comment'
    Assert-True (Get-HikariMpvConfBlock "[anime]`n[ default ]`n").NeedsDefault '[ default ] is another profile'
    Assert-True (-not (Get-HikariMpvConfBlock "[anime]x`n").NeedsDefault) 'malformed header ignored'
}

Test-Case 'mpv.conf: on update the block moves to the end, after the user lines' {
    $d = New-TestDir 'block-move'
    $p = P @($d, 'mpv.conf')
    $old = "a=1`n" + $BlockB + "`nosc=no`n" + $BlockE + "`nsub-font-size=50`n"
    Set-TestFile $p $old
    [void](Update-HikariManagedFile -Path $p -Kind 'mpv')
    $t = Get-TestText $p
    Assert-True ($t.StartsWith("a=1`nsub-font-size=50`n" + $BlockB + "`n")) ('user lines first, block after: ' + $t)
    Assert-True ($t.EndsWith('include="~~/hikari-language.conf"' + "`n" + $BlockE + "`n")) 'block last, LF kept'
    Assert-Equal @([regex]::Matches($t, [regex]::Escape($BlockB))).Count 1 'one block'
    [void](Update-HikariManagedFile -Path $p -Kind 'mpv')
    Assert-Equal (Get-TestText $p) $t 'idempotent once at the end'
    Set-TestFile $p ($t + "[anime]`nprofile-cond=1`n")
    [void](Update-HikariManagedFile -Path $p -Kind 'mpv')
    $t2 = Get-TestText $p
    Assert-True ($t2.StartsWith("a=1`nsub-font-size=50`n[anime]`nprofile-cond=1`n" + $BlockB + "`n[default]`nosc=no`n")) ('moved after the profile with [default]: ' + $t2)
    Remove-HikariManagedFile -Path $p -Root $d -CreatedByHikari $false
    Assert-Equal (Get-TestText $p) "a=1`nsub-font-size=50`n[anime]`nprofile-cond=1`n" 'removal leaves the user lines'
    # A file holding only an LF block keeps LF when the block is rewritten.
    $q = P @($d, 'only.conf')
    Set-TestFile $q ($BlockB + "`nosc=no`n" + $BlockE + "`n")
    [void](Update-HikariManagedFile -Path $q -Kind 'mpv')
    Assert-True (-not (Get-TestText $q).Contains("`r")) 'LF kept'
    # input.conf: the block stays where it is.
    $i = P @($d, 'input.conf')
    Set-TestFile $i ("a cycle pause`n" + $BlockB + "`nold`n" + $BlockE + "`nb cycle mute`n")
    [void](Update-HikariManagedFile -Path $i -Kind 'input')
    Assert-True ((Get-TestText $i).EndsWith($BlockE + "`nb cycle mute`n")) 'input.conf block left in place'
}

Test-Case 'input.conf: taken keys are reported and left alone' {
    $text = "Alt+p cycle pause`nALT+s script-binding hikari_skip/skip  # mine`n# Alt+t commented`nctrl+right no-osd sub-seek 1`n"
    $b = Get-HikariInputBlock $text
    Assert-Equal ([string]::Join('|', $b.Lines)) 'Alt+S  script-binding hikari_skip/open-menu|Alt+t  script-binding hikari_subs/open-menu|Alt+f  script-binding hikari_sublines/open-menu|Alt+r  script-binding hikari_resume/open-menu|Alt+u  script-binding hikari_update/open-menu|Alt+l  script-binding hikari_language/open-menu|Ctrl+LEFT  seek -85 exact' 'only Alt+S, Alt+t, Alt+f, Alt+r, Alt+u, Alt+l and Ctrl+LEFT added'
    Assert-Equal @($b.Taken).Count 2 'taken'
    Assert-Equal $b.Taken[0].Key 'Alt+p' 'taken key'
    Assert-Equal $b.Taken[1].Key 'Ctrl+RIGHT' 'ctrl+right of the user: taken'
    Assert-Equal @($b.Same).Count 1 'same'
    $b = Get-HikariInputBlock "Alt+P cycle pause`n"
    Assert-Equal @($b.Taken).Count 0 'Alt+P (shift) is another key'
}

Test-Case 'Update-HikariManagedFile: new file, no BOM, CRLF; warning for taken key' {
    $d = New-TestDir 'managed'
    $p = P @($d, 'input.conf')
    [void](Update-HikariManagedFile -Path $p -Kind 'input')
    Assert-True (-not (Test-HasBom $p)) 'no BOM'
    Assert-True ((Get-TestText $p).Contains("`r`n")) 'CRLF'
    $q = P @($d, 'input2.conf')
    Set-TestFile $q "Alt+t cycle sub`n"
    [void](Update-HikariManagedFile -Path $q -Kind 'input')
    Assert-True (@($script:HikariWarnings | Where-Object { $_ -like '*Alt+t*' }).Count -eq 1) 'warned about Alt+t'
    Assert-True ((Get-TestText $q).StartsWith("Alt+t cycle sub`n")) 'user line untouched'
}

Test-Case 'Update-HikariManagedFile keeps an existing BOM and non-UTF-8 bytes' {
    $d = New-TestDir 'managed-enc'
    $p = P @($d, 'mpv.conf')
    $latin = [byte[]](0x23, 0x20, 0x63, 0x61, 0x6E, 0x63, 0x69, 0xF3, 0x6E, 0x0A)   # "# canci\xF3n\n" in Latin-1
    [System.IO.File]::WriteAllBytes($p, $latin)
    [void](Update-HikariManagedFile -Path $p -Kind 'mpv')
    $after = Get-TestBytes $p
    for ($i = 0; $i -lt $latin.Length; $i++) { Assert-Equal $after[$i] $latin[$i] ('byte ' + $i) }
    Remove-HikariManagedFile -Path $p -Root $d -CreatedByHikari $false
    Assert-Equal ([Convert]::ToBase64String((Get-TestBytes $p))) ([Convert]::ToBase64String($latin)) 'restored bytes'
    $q = P @($d, 'bom.conf')
    [System.IO.File]::WriteAllText($q, "x=1`n", (New-Object System.Text.UTF8Encoding($true)))
    [void](Update-HikariManagedFile -Path $q -Kind 'mpv')
    Assert-True (Test-HasBom $q) 'BOM kept'
    Assert-Equal @([System.Text.RegularExpressions.Regex]::Matches((Get-TestText $q), [char]0xFEFF)).Count 0 'BOM not duplicated'
}

Test-Case 'thumbfast.conf mpv_path is added once and updated' {
    $d = New-TestDir 'thumbconf'
    $p = P @($d, 'thumbfast.conf')
    Set-TestFile $p "network=yes`nhwdec=yes`n"
    Set-HikariConfOption -Path $p -Key 'mpv_path' -Value 'C:\Users\Jos\u00e9\mpv net\mpvnet.exe' -Comment 'c'
    Set-HikariConfOption -Path $p -Key 'mpv_path' -Value 'C:\Users\Ana\mpvnet.exe' -Comment 'c'
    $t = Get-TestText $p
    Assert-Equal @([regex]::Matches($t, 'mpv_path=')).Count 1 'one mpv_path'
    Assert-True ($t.Contains('mpv_path=C:\Users\Ana\mpvnet.exe')) 'updated value'
    Assert-True ($t.StartsWith("network=yes`nhwdec=yes`n")) 'rest kept'
}

# ---------------------------------------------------------------------------
# Safety helpers
# ---------------------------------------------------------------------------

Test-Case 'inside-target check before deleting' {
    $d = New-TestDir 'inside'
    $cfg = P @($d, 'portable_config')
    Set-TestFile (P @($cfg, 'scripts', 'a.lua'))
    Set-TestFile (P @($d, 'portable_config-other', 'keep.txt'))
    Assert-True (Test-HikariInside (P @($cfg, 'scripts')) $cfg) 'child'
    Assert-True (-not (Test-HikariInside $cfg $cfg)) 'root itself'
    Assert-True (-not (Test-HikariInside (P @($d, 'portable_config-other')) $cfg)) 'sibling with same prefix'
    Assert-True (-not (Test-HikariInside (P @($cfg, '..', 'portable_config-other')) $cfg)) 'dot-dot escape'
    Assert-Throws { Remove-HikariItem -Path (P @($d, 'portable_config-other')) -Root $cfg } '*outside*' 'sibling delete'
    Assert-Throws { Remove-HikariItem -Path $cfg -Root $cfg } '*outside*' 'root delete'
    Assert-True (Test-Path -LiteralPath (P @($d, 'portable_config-other', 'keep.txt'))) 'sibling kept'
    Remove-HikariItem -Path (P @($cfg, 'scripts')) -Root $cfg
    Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'scripts')))) 'inside deleted'
}

Test-Case 'deleting a linked folder removes the link, not its target' {
    $d = New-TestDir 'links'
    $cfg = P @($d, 'cfg')
    $outside = P @($d, 'outside')
    Set-TestFile (P @($outside, 'precious.txt'))
    New-Item -ItemType Directory -Path (P @($cfg, 'scripts')) -Force | Out-Null
    $link = P @($cfg, 'scripts', 'uosc')
    try { New-Item -ItemType SymbolicLink -Path $link -Target $outside | Out-Null } catch { Write-Host '     (symlinks not available, skipped)'; return }
    Remove-HikariItem -Path $link -Root $cfg
    Assert-True (-not (Test-Path -LiteralPath $link)) 'link gone'
    Assert-True (Test-Path -LiteralPath (P @($outside, 'precious.txt'))) 'target intact'
}

Test-Case 'backup copies only what the installer can change' {
    $d = New-TestDir 'backup'
    $cfg = P @($d, 'portable config')
    Set-TestFile (P @($cfg, 'mpv.conf')) 'x=1'
    Set-TestFile (P @($cfg, 'input.conf')) 'a b'
    Set-TestFile (P @($cfg, 'scripts', 'a.lua')) '--'
    Set-TestFile (P @($cfg, 'scripts', 'uosc', 'main.lua')) '--'
    Set-TestFile (P @($cfg, 'script-opts', 'a.conf')) 'k=v'
    Set-TestFile (P @($cfg, 'fonts', 'f.ttf')) 'f'
    Set-TestFile (P @($cfg, 'hikari-palette.conf')) 'p'
    Set-TestFile (P @($cfg, 'hikari-installed.txt')) 'hikari_version=dev'
    Set-TestFile (P @($cfg, 'scripts-desactivados', 'm.lua')) 'm'
    Set-TestFile (P @($cfg, 'hikari-originales', 'script-opts', 'uosc.conf')) 'u'
    Set-TestFile (P @($cfg, 'shaders', 'a.glsl')) 'shader'
    Set-TestFile (P @($cfg, 'cache', 'big.bin')) 'cache'
    Set-TestFile (P @($cfg, 'watch_later', 'ABC')) 'pos'
    Set-TestFile (P @($cfg, '.hidden')) 'h'
    Set-TestFile (P @($cfg, 'mpv-animejanai.conf')) 'aj'
    $script:InfoLog = New-Object System.Collections.Generic.List[string]
    function Write-HikariInfo { param([string]$Message) $script:InfoLog.Add($Message) }
    try { $b = New-HikariBackup -ConfigDir $cfg -Stamp '20260101-000000' }
    finally { Remove-Item Function:\Write-HikariInfo }
    Assert-Equal $b ((Get-HikariFullPath $cfg) + '-respaldo-hikari-20260101-000000') 'name'
    Assert-True (@($script:InfoLog | Where-Object { $_ -like '*MB*' }).Count -eq 1) 'size shown'
    Assert-True (@($script:InfoLog | Where-Object { $_ -like 'Backing up the files hikari touches (*MB)...' }).Count -eq 1) 'says only some files are copied'
    foreach ($rel in @(@('mpv.conf'), @('input.conf'), @('scripts', 'a.lua'), @('scripts', 'uosc', 'main.lua'), @('script-opts', 'a.conf'),
            @('fonts', 'f.ttf'), @('hikari-palette.conf'), @('hikari-installed.txt'), @('scripts-desactivados', 'm.lua'),
            @('hikari-originales', 'script-opts', 'uosc.conf'))) {
        Assert-True (Test-Path -LiteralPath (P (@($b) + $rel))) ('copied ' + [string]::Join('/', $rel))
    }
    Assert-Equal (Get-TestText (P @($b, 'mpv.conf'))) 'x=1' 'file content'
    foreach ($name in @('shaders', 'cache', 'watch_later', '.hidden', 'mpv-animejanai.conf')) {
        Assert-True (-not (Test-Path -LiteralPath (P @($b, $name)))) ('not copied ' + $name)
    }
    $b2 = New-HikariBackup -ConfigDir $cfg -Stamp '20260101-000000'
    Assert-Equal $b2 ($b + '-2') 'same second: new name'
    $empty = P @($d, 'only-shaders')
    Set-TestFile (P @($empty, 'shaders', 'a.glsl')) 's'
    Assert-Equal (New-HikariBackup -ConfigDir $empty -Stamp '20260101-000000') '' 'nothing to back up: no backup'
    Assert-True (-not (Test-Path -LiteralPath ($empty + '-respaldo-hikari-20260101-000000'))) 'no empty backup folder'
}

Test-Case 'a config folder that is a link (scoop persist): backups go next to where it points' {
    $d = New-TestDir 'backup-base'
    $real = P @($d, 'persist', 'mpv', 'portable_config')
    Set-TestFile (P @($real, 'mpv.conf')) 'x=1'
    New-Item -ItemType Directory -Path (P @($d, 'apps', 'mpv', 'current')) -Force | Out-Null
    $cfg = P @($d, 'apps', 'mpv', 'current', 'portable_config')
    $linked = New-TestFolderLink -Path $cfg -Target $real
    if (-not $linked) { Write-Host '     (links not available, skipped)' }
    if ($linked) {
        $b = New-HikariBackup -ConfigDir $cfg -Stamp '20261031-120000'
        Assert-Equal $b ((Get-HikariFullPath $real) + '-respaldo-hikari-20261031-120000') 'next to the persisted folder'
        Assert-True (Test-Path -LiteralPath (P @($b, 'mpv.conf'))) 'with what the folder holds'
        Assert-Equal @(Find-HikariOriginalBackups -ConfigDir $cfg).Count 0 'found from the link too (none marked)'
        $script:HikariElevated = $true
        try { Assert-Equal (Get-HikariBackupBase $cfg) (Get-HikariFullPath $cfg) 'as administrator the link is not followed' }
        finally { $script:HikariElevated = $false }
    }
}

Test-Case 'backup follows a linked top-level folder, skips links further in, and deletes a copy that fails half-way' {
    $d = New-TestDir 'backup-links'
    $cfg = P @($d, 'cfg')
    $outside = P @($d, 'outside')
    Set-TestFile (P @($outside, 'huge.bin')) 'big'
    Set-TestFile (P @($cfg, 'mpv.conf')) 'x=1'
    Set-TestFile (P @($cfg, 'scripts', 'a.lua')) '--'
    $linked = $true
    try {
        New-Item -ItemType SymbolicLink -Path (P @($cfg, 'scripts', 'loop')) -Target $cfg | Out-Null
        New-Item -ItemType SymbolicLink -Path (P @($cfg, 'fonts')) -Target $outside | Out-Null
    }
    catch { $linked = $false; Write-Host '     (symlinks not available, link part skipped)' }
    if ($linked) {
        $b = New-HikariBackup -ConfigDir $cfg -Stamp '20260101-000000'
        Assert-True (Test-Path -LiteralPath (P @($b, 'scripts', 'a.lua'))) 'real file copied'
        Assert-True (-not (Test-Path -LiteralPath (P @($b, 'scripts', 'loop')))) 'link inside scripts skipped'
        Assert-True (Test-Path -LiteralPath (P @($b, 'fonts', 'huge.bin'))) 'linked fonts folder copied with what it holds'
        Assert-True (-not (Test-HikariLink (Get-Item -LiteralPath (P @($b, 'fonts')) -Force))) 'the copy of fonts is a real folder'
        Assert-True (@($script:HikariWarnings | Where-Object { $_ -like '*link*' }).Count -eq 1) 'one warning, for the link inside scripts'
        $script:HikariElevated = $true
        try { $b3 = New-HikariBackup -ConfigDir $cfg -Stamp '20260101-000300' }
        finally { $script:HikariElevated = $false }
        Assert-True ($b3 -and (Test-Path -LiteralPath (P @($b3, 'mpv.conf')))) 'as administrator: a backup all the same'
        Assert-True (-not (Test-Path -LiteralPath (P @($b3, 'fonts')))) 'as administrator the linked fonts folder is skipped'
    }
    function Copy-HikariTree { param([string]$From, [string]$To) New-Item -ItemType Directory -Path $To -Force | Out-Null; throw 'disk full' }
    try { Assert-Throws { New-HikariBackup -ConfigDir $cfg -Stamp '20260202-000000' } '*disk full*' 'failing copy' }
    finally { Remove-Item Function:\Copy-HikariTree }
    Assert-True (-not (Test-Path -LiteralPath ((Get-HikariFullPath $cfg) + '-respaldo-hikari-20260202-000000'))) 'partial copy deleted'
    $cand = New-HikariCandidate -Env (New-FakeEnv $d) -Kind 'mpv' -Exe '' -ConfigDir $cfg -Portable $false
    function Copy-Item { throw 'disk full' }
    try { Assert-Throws { Install-HikariTarget -Candidate $cand -Source $Source -Artifacts ([pscustomobject]@{ UoscDir = ''; ThumbfastFile = '' }) -Stamp '20260303-000000' } '*Could not back up*' 'install stops' }
    finally { Remove-Item Function:\Copy-Item }
    Assert-True (-not (Test-Path -LiteralPath ((Get-HikariFullPath $cfg) + '-respaldo-hikari-20260303-000000'))) 'no partial backup left by install'
    Assert-Equal (Get-TestText (P @($cfg, 'mpv.conf'))) 'x=1' 'folder untouched'
}

Test-Case 'conflicting interfaces are found with their conf and fonts' {
    $d = New-TestDir 'conflicts'
    $cfg = P @($d, 'cfg')
    foreach ($n in @('modernz.lua', 'osc.lua', 'mpv-osc-tethys.lua', 'hikari-skip.lua', 'thumbfast.lua', 'autoload.lua', 'oscillator.lua')) {
        Set-TestFile (P @($cfg, 'scripts', $n))
    }
    Set-TestFile (P @($cfg, 'script-opts', 'modernz.conf'))
    Set-TestFile (P @($cfg, 'script-opts', 'uosc.conf'))
    Set-TestFile (P @($cfg, 'fonts', 'modernz-icons.ttf'))
    Set-TestFile (P @($cfg, 'fonts', 'other.ttf'))
    $found = @(Find-HikariConflicts $cfg | ForEach-Object { Get-HikariRelativePath -Path $_ -Root $cfg } | Sort-Object)
    Assert-Equal ([string]::Join(',', $found)) 'fonts/modernz-icons.ttf,script-opts/modernz.conf,scripts/modernz.lua,scripts/mpv-osc-tethys.lua,scripts/osc.lua' 'found'
}

# ---------------------------------------------------------------------------
# Downloads
# ---------------------------------------------------------------------------

Test-Case 'download URLs: HTTPS and GitHub only' {
    Assert-HikariDownloadUrl $script:UoscUrl
    Assert-HikariDownloadUrl $script:ThumbfastUrl
    Assert-Throws { Assert-HikariDownloadUrl 'http://github.com/x.zip' } '*HTTPS*' 'http'
    Assert-Throws { Assert-HikariDownloadUrl 'https://example.com/x.zip' } '*HTTPS*' 'other host'
    Assert-Throws { Assert-HikariDownloadUrl 'https://github.com.evil.example/x.zip' } '*HTTPS*' 'look-alike host'
}

Test-Case 'pinned versions and hashes' {
    Assert-Equal $OriginalUoscSha '4be9da3289285300fa374496c3f1bfd7bb20ac08e890d25bd5a06b28eebe4882' 'uosc sha'
    Assert-Equal $OriginalThumbSha 'ff7ce48f324044af84d3e351bdba3b26507260d0057368e532175db142b99d99' 'thumbfast sha'
    Assert-Equal $OriginalAnime4KSha '139cd282086457c5adc79caf7b75b8b825091d71c9b54958c18745fea62d7ed7' 'Anime4K sha'
    Assert-Equal $script:Anime4KUrl 'https://github.com/bloc97/Anime4K/releases/download/v4.0.1/Anime4K_v4.0.zip' 'Anime4K url'
    Assert-True ($script:Anime4KUrl.Contains('/v' + $script:Anime4KVersion + '/')) 'Anime4K url has version'
    Assert-HikariDownloadUrl $script:Anime4KUrl
    Assert-True ($script:UoscUrl.Contains('/' + $script:UoscVersion + '/')) 'uosc url has version'
    Assert-True ($script:ThumbfastUrl.Contains($script:ThumbfastCommit)) 'thumbfast url has commit'
}

Test-Case 'SHA256 verification accepts the right file and rejects a tampered one' {
    $d = New-TestDir 'sha'
    $good = P @($d, 'good.lua')
    Set-TestFile $good 'print(1)'
    $hash = Get-HikariFileSha256 $good
    $script:FakeDownloads = @{ 'https://github.com/a/b.lua' = $good }
    $out = P @($d, 'out.lua')
    Invoke-HikariVerifiedDownload -Url 'https://github.com/a/b.lua' -Sha256 $hash.ToUpperInvariant() -OutFile $out
    Assert-True (Test-Path -LiteralPath $out) 'accepted'
    $out2 = P @($d, 'out2.lua')
    Assert-Throws { Invoke-HikariVerifiedDownload -Url 'https://github.com/a/b.lua' -Sha256 ('0' * 64) -OutFile $out2 } '*SHA256*' 'rejected'
    Assert-True (-not (Test-Path -LiteralPath $out2)) 'rejected file deleted'
    Assert-Throws { Invoke-HikariVerifiedDownload -Url 'https://github.com/a/b.lua' -Sha256 '' -OutFile $out2 } '*SHA256*' 'empty hash'
}

Test-Case 'uosc zip with a wrong hash is never extracted' {
    $d = New-TestDir 'sha-uosc'
    [void](New-FakeArtifacts (P @($d, 'a')))
    $script:UoscSha256 = 'f' * 64
    $work = P @($d, 'work2')
    New-Item -ItemType Directory -Path $work | Out-Null
    Assert-Throws { Get-HikariArtifacts -TempDir $work } '*SHA256*' 'uosc'
    Assert-True (-not (Test-Path -LiteralPath (P @($work, 'uosc')))) 'not extracted'
}

Test-Case 'run on its own without a published release: clear message' {
    Assert-Throws { Get-HikariReleaseSource -TempDir $TestRoot } '*no published release*' 'release'
    $saved = $script:HikariScriptRoot
    try {
        $script:HikariScriptRoot = ''
        Assert-Throws { Get-HikariSource -TempDir $TestRoot } '*no published release*' 'iex mode'
        # A script root with no repository around it: same message.
        $script:HikariScriptRoot = New-TestDir 'lonely-script'
        Assert-Throws { Get-HikariSource -TempDir $TestRoot } '*no published release*' 'downloaded file'
    }
    finally { $script:HikariScriptRoot = $saved }
}

# A hikari.zip like the one tools/make-release.sh builds: portable_config, LICENSE
# and README.md at its root.
function New-TestReleaseZip {
    param([string]$Dir, [switch]$NoConfig)
    $src = P @($Dir, 'zip-src')
    New-Item -ItemType Directory -Path $src -Force | Out-Null
    if (-not $NoConfig) { Copy-Item -LiteralPath (P @($RepoRoot, 'portable_config')) -Destination (P @($src, 'portable_config')) -Recurse }
    Copy-Item -LiteralPath (P @($RepoRoot, 'LICENSE')) -Destination (P @($src, 'LICENSE'))
    Copy-Item -LiteralPath (P @($RepoRoot, 'README.md')) -Destination (P @($src, 'README.md'))
    $zip = P @($Dir, 'hikari.zip')
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [System.IO.Compression.ZipFile]::CreateFromDirectory($src, $zip)
    return $zip
}

$TestReleaseUrl = 'https://github.com/SCEPTICG/hikari-mpv/releases/download/v9.9.9/hikari.zip'

Test-Case 'release build: hikari files come from its zip, checked by SHA256, never from a copy next to it' {
    $d = New-TestDir 'release-src'
    $zip = New-TestReleaseZip $d
    $saved = @($script:HikariReleaseUrl, $script:HikariReleaseSha256, $script:HikariVersion)
    try {
        $script:HikariReleaseUrl = $TestReleaseUrl
        $script:HikariReleaseSha256 = (Get-HikariFileSha256 $zip).ToUpperInvariant()
        $script:HikariVersion = '9.9.9'
        $script:FakeDownloads = @{ $TestReleaseUrl = $zip }
        # The script root still points at this repository, which has a
        # portable_config: a release build must not use it.
        $work = New-TestDir 'release-src-work'
        $src = Get-HikariSource -TempDir $work
        Assert-True (Test-HikariInside -Path $src.ConfigDir -Root $work) ('from the zip: ' + $src.ConfigDir)
        Assert-Equal $src.Version '9.9.9' 'version'
        Assert-Equal $src.Commit '' 'no commit'
        foreach ($f in @(Get-ChildItem -LiteralPath (P @($RepoRoot, 'portable_config', 'scripts')) -File)) {
            Assert-Equal (Get-TestText (P @($src.ConfigDir, 'scripts', $f.Name))) (Get-TestText $f.FullName) $f.Name
        }

        $script:HikariReleaseSha256 = 'a' * 64
        $bad = New-TestDir 'release-src-bad'
        Assert-Throws { Get-HikariSource -TempDir $bad } '*SHA256*' 'wrong hash'
        Assert-True (-not (Test-Path -LiteralPath (P @($bad, 'hikari')))) 'not extracted'
        Assert-True (-not (Test-Path -LiteralPath (P @($bad, 'hikari.zip')))) 'download deleted'

        $script:HikariReleaseSha256 = ''
        Assert-Throws { Get-HikariSource -TempDir (New-TestDir 'release-src-nohash') } '*SHA256*' 'no hash, no use'

        $empty = New-TestReleaseZip (New-TestDir 'release-src-noconfig') -NoConfig
        $script:FakeDownloads = @{ $TestReleaseUrl = $empty }
        $script:HikariReleaseSha256 = Get-HikariFileSha256 $empty
        Assert-Throws { Get-HikariSource -TempDir (New-TestDir 'release-src-noconfig-work') } '*hikari files not found*' 'zip without portable_config'

        foreach ($u in @('http://github.com/SCEPTICG/hikari-mpv/releases/download/v9.9.9/hikari.zip', 'https://example.com/hikari.zip', 'https://github.com.evil.example/hikari.zip')) {
            $script:HikariReleaseUrl = $u
            Assert-Throws { Get-HikariSource -TempDir (New-TestDir 'release-src-url') } '*only HTTPS from GitHub*' $u
        }
    }
    finally {
        $script:HikariReleaseUrl = $saved[0]
        $script:HikariReleaseSha256 = $saved[1]
        $script:HikariVersion = $saved[2]
    }
}

Test-Case 'release markers: each line is there exactly once, empty in the repository' {
    $lines = [System.IO.File]::ReadAllLines($InstallScript)
    foreach ($m in @("`$script:HikariVersion = 'dev'", "`$script:HikariReleaseUrl = ''", "`$script:HikariReleaseSha256 = ''")) {
        Assert-Equal @($lines | Where-Object { $_ -ceq $m }).Count 1 $m
    }
    Assert-Equal $script:HikariReleaseUrl '' 'no URL in the repository'
}

Test-Case 'the installer does not need the repository mpv.conf or input.conf' {
    $d = New-TestDir 'no-repo-conf'
    $art = New-FakeArtifacts (P @($d, 'dl'))
    $srcDir = P @($d, 'src', 'portable_config')
    Copy-Item -LiteralPath (P @($RepoRoot, 'portable_config')) -Destination $srcDir -Recurse
    Remove-Item -LiteralPath (P @($srcDir, 'mpv.conf'))
    Remove-Item -LiteralPath (P @($srcDir, 'input.conf'))
    $src = [pscustomobject]@{ ConfigDir = $srcDir; Version = 'x'; Commit = '' }
    $cfg = P @($d, 'mpv')
    $cand = New-HikariCandidate -Env (New-FakeEnv $d) -Kind 'mpv' -Exe '' -ConfigDir $cfg -Portable $false
    [void](Install-HikariTarget -Candidate $cand -Source $src -Artifacts $art -Stamp '20261005-160000')
    $conf = Get-TestText (P @($cfg, 'mpv.conf'))
    Assert-Equal $conf ([string]::Join("`r`n", @($BlockB) + $script:MpvConfLines + @($BlockE)) + "`r`n") 'only the hikari block'
    Assert-True ((Get-TestText (P @($cfg, 'input.conf'))).Contains('Alt+t  script-binding hikari_subs/open-menu')) 'input.conf block'
}

Test-Case 'repository source is found next to the script' {
    Assert-Equal $Source.ConfigDir (P @($RepoRoot, 'portable_config')) 'source dir'
    Assert-True ($Source.Commit -match '^[0-9a-f]{40}$') ('commit ' + $Source.Commit)
}

# ---------------------------------------------------------------------------
# Language of hikari in mpv
# ---------------------------------------------------------------------------

$LangCodes = @('en', 'es-ES', 'es-419', 'de', 'fr', 'it', 'pl', 'pt-BR', 'pt-PT', 'ro', 'ru', 'tr', 'uk', 'zh-HK', 'zh-hans')
# The Lua of mpv is 5.1 (or LuaJIT): HIKARI_TEST_LUA names it when it is not
# called lua. Without it (e.g. on Windows) the comparisons are skipped.
$LuaBin = 'lua'
if ($env:HIKARI_TEST_LUA) { $LuaBin = $env:HIKARI_TEST_LUA }
$LangLua = $null
if (Get-Command $LuaBin -CommandType Application -ErrorAction SilentlyContinue) {
    $LangLua = P @($TestRoot, 'lang.lua')
    Set-TestFile $LangLua ("package.path = './tests/?.lua;' .. package.path`n" +
        "local mock = require('mock_mp')`nmock.install('hikari_language')`nHIKARI_LANGUAGE_TEST = true`n" +
        "local l = assert(loadfile('portable_config/scripts/hikari-language.lua'))()`n" +
        "if arg[1] == 'conf' then io.write(l.persist_content(arg[2])) else io.write(l.i18n.variant_of(arg[2]) or '-') end`n")
}
else { Write-Host ('skip language: no ' + $LuaBin + ' to compare with (set HIKARI_TEST_LUA)') }
function Invoke-LangLua {
    param([string]$What, [string]$Arg)
    Push-Location $RepoRoot
    try { return ((& $LuaBin $LangLua $What $Arg) -join "`n") }
    finally { Pop-Location }
}

Test-Case 'language: locale names to the 15 entries, the same rules as hikari-i18n.lua' {
    $cases = @{
        'es-ES' = 'es-ES'; 'es_ES.UTF-8' = 'es-ES'; 'es-419' = 'es-419'; 'es' = 'es-ES'; 'es-MX' = 'es-419'
        'es-AR' = 'es-419'; 'es-US' = 'es-419'; 'es-Latn-CO' = 'es-419'; 'es--MX' = 'es-ES'; 'es-' = 'es-ES'
        'pt' = 'pt-BR'; 'pt-PT' = 'pt-PT'; 'pt-AO' = 'pt-PT'; 'pt_PT.UTF-8' = 'pt-PT'
        'de-DE' = 'de'; 'de_DE@euro' = 'de'; 'pt-BR' = 'pt-BR'
        'fr-CA' = 'fr'; 'en-GB' = 'en'; 'ru-RU' = 'ru'; 'uk-UA' = 'uk'; 'tr-TR' = 'tr'; 'pl-PL' = 'pl'; 'ro-RO' = 'ro'
        'it-IT' = 'it'; 'zh-CN' = 'zh-hans'; 'zh-SG' = 'zh-hans'; 'zh-Hans' = 'zh-hans'; 'zh-Hans-HK' = 'zh-hans'
        'zh' = 'zh-hans'; 'zh-TW' = 'zh-HK'; 'zh-HK' = 'zh-HK'; 'zh-MO' = 'zh-HK'; 'zh-Hant' = 'zh-HK'
        'zh-Hant-TW' = 'zh-HK'
    }
    foreach ($k in $cases.Keys) { Assert-Equal (ConvertTo-HikariMpvLanguage $k) $cases[$k] $k }
    foreach ($k in @('C', 'POSIX', 'C.UTF-8', 'ja-JP', 'nl-NL', '', 'english')) { Assert-Equal (ConvertTo-HikariMpvLanguage $k) $null $k }
    if ($LangLua) {
        foreach ($k in @($cases.Keys) + @('C', 'POSIX', 'ja-JP', 'nl-NL', 'es419')) {
            $mine = ConvertTo-HikariMpvLanguage $k
            if ($null -eq $mine) { $mine = '-' }
            Assert-Equal $mine (Invoke-LangLua 'code' $k) ('as hikari-i18n.lua: ' + $k)
        }
    }
}

Test-Case 'language: hikari-language.conf byte for byte what hikari-language.lua writes' {
    Assert-Equal (Get-HikariLanguageConfText 'es-ES') ("# Generated by hikari-language.lua. Language: es-ES`n" +
        "script-opts-append=hikari-language=es-ES`nscript-opts-append=uosc-languages=es,en`n") 'es-ES'
    Assert-True ((Get-HikariLanguageConfText 'pt-PT').EndsWith("uosc-languages=pt,en`n")) 'uosc without the region'
    Assert-Equal (Get-HikariLanguageConfText 'es') (Get-HikariLanguageConfText 'en') 'a bare es is no entry: English'
    Assert-Equal (Get-HikariLanguageConfText 'es-es') (Get-HikariLanguageConfText 'en') 'variants are exact too'
    Assert-True ((Get-HikariLanguageConfText 'zh-HK').EndsWith("uosc-languages=~~/scripts/uosc/intl/zh-HK.json,zh-HK,en`n")) 'zh-HK by path too'
    Assert-Equal (Get-HikariLanguageConfText "es`nx") (Get-HikariLanguageConfText 'en') 'unknown: English'
    Assert-Equal (Get-HikariLanguageConfText 'ZH-hk') (Get-HikariLanguageConfText 'en') 'codes are exact'
    if ($LangLua) {
        foreach ($code in $LangCodes) {
            Assert-Equal (Get-HikariLanguageConfText $code) ((Invoke-LangLua 'conf' $code) + "`n") $code
        }
    }
}

Test-Case 'language: the Windows display language, HIKARI_MPV_LANG first, English otherwise' {
    $saved = $script:HikariUiCultureProbe
    try {
        $script:HikariUiCultureProbe = { 'pt-BR' }
        Assert-Equal (Get-HikariMpvLanguage) 'pt-BR' 'display language'
        $script:HikariUiCultureProbe = { 'es-MX' }
        Assert-Equal (Get-HikariMpvLanguage) 'es-419' 'Spanish of Mexico'
        $script:HikariUiCultureProbe = { 'es-ES' }
        Assert-Equal (Get-HikariMpvLanguage) 'es-ES' 'Spanish of Spain'
        $script:HikariUiCultureProbe = { 'ja-JP' }
        Assert-Equal (Get-HikariMpvLanguage) 'en' 'a language hikari does not have'
        $script:HikariUiCultureProbe = { '' }
        Assert-Equal (Get-HikariMpvLanguage) 'en' 'unknown'
        $env:HIKARI_MPV_LANG = 'zh_TW'
        Assert-Equal (Get-HikariMpvLanguage) 'zh-HK' 'HIKARI_MPV_LANG'
    }
    finally { $script:HikariUiCultureProbe = $saved; Remove-Item Env:\HIKARI_MPV_LANG -ErrorAction SilentlyContinue }
}

Test-Case 'language: install writes the system language once, keeps choices, and the module comes and goes' {
    $d = New-TestDir 'lang-e2e'
    $art = New-FakeArtifacts (P @($d, 'dl'))
    $cfg = P @($d, 'mpv')
    $cand = New-HikariCandidate -Env (New-FakeEnv $d) -Kind 'mpv.net' -Exe '' -ConfigDir $cfg -Portable $false
    $conf = P @($cfg, 'hikari-language.conf')
    $saved = $script:HikariUiCultureProbe
    $infos = New-Object System.Collections.Generic.List[string]
    function Write-HikariInfo { param([string]$Text) $infos.Add($Text) }
    try {
        $script:HikariUiCultureProbe = { 'zh-Hant-TW' }
        [void](Install-HikariTarget -Candidate $cand -Source $Source -Artifacts $art -Stamp '20261009-100000')
        Assert-Equal (Get-TestText $conf) (Get-HikariLanguageConfText 'zh-HK') 'display language written'
        Assert-True (@($infos | Where-Object { $_ -like 'hikari language in mpv: zh-HK*' }).Count -eq 1) 'said so'
        Assert-Equal (Get-TestText (P @($cfg, 'script-modules', 'hikari-i18n.lua'))) (Get-TestText (P @($RepoRoot, 'portable_config', 'script-modules', 'hikari-i18n.lua'))) 'module installed'
        Assert-True ((Get-TestText (P @($cfg, 'scripts', 'hikari-language.lua'))).Length -gt 0) 'language script installed'
        Assert-Equal (Get-TestText (P @($cfg, 'scripts', 'hikari-media-language.lua'))) (Get-TestText (P @($RepoRoot, 'portable_config', 'scripts', 'hikari-media-language.lua'))) 'audio and subtitle language script installed'
        Assert-True (@((Read-HikariRecord $cfg).Files) -contains 'scripts/hikari-media-language.lua') 'audio and subtitle language script recorded'
        Assert-True (@((Read-HikariRecord $cfg).Files) -contains 'script-modules/hikari-i18n.lua') 'module recorded'
        Assert-True ((Get-TestText (P @($cfg, 'input.conf'))).Contains('Alt+l  script-binding hikari_language/open-menu')) 'Alt+l'
        Assert-True ((Get-TestText (P @($cfg, 'mpv.conf'))).Contains('include="~~/hikari-language.conf"')) 'include'

        # A choice made in mpv is kept byte for byte on update.
        $mine = (Get-HikariLanguageConfText 'fr') + "# mine`n"
        Set-TestFile $conf $mine
        $script:HikariUiCultureProbe = { 'de-DE' }
        [void](Install-HikariTarget -Candidate $cand -Source $Source -Artifacts $art -Stamp '20261009-100100')
        Assert-Equal (Get-TestText $conf) $mine 'choice kept'
        Assert-True (@($infos | Where-Object { $_ -like 'hikari-language.conf already exists: kept*' }).Count -eq 1) 'kept, said so'

        # A choice of hikari 0.5 (es, without region) is kept as it is too.
        $old = "# Generated by hikari-language.lua. Language: es`nscript-opts-append=hikari-language=es`nscript-opts-append=uosc-languages=es,en`n"
        Set-TestFile $conf $old
        $script:HikariUiCultureProbe = { 'es-MX' }
        [void](Install-HikariTarget -Candidate $cand -Source $Source -Artifacts $art -Stamp '20261009-100150')
        Assert-Equal (Get-TestText $conf) $old 'hikari 0.5 choice kept'
        $script:HikariUiCultureProbe = { 'de-DE' }

        # The copy from the hikari files has no choice in it: replaced.
        Copy-Item -LiteralPath (P @($RepoRoot, 'portable_config', 'hikari-language.conf')) -Destination $conf -Force
        Set-TestFile (P @($cfg, 'script-modules', 'hikari-old.lua')) '-- old'
        Set-TestFile (P @($cfg, 'script-modules', 'mine.lua')) '-- mine'
        Add-Content -LiteralPath (P @($cfg, 'hikari-installed.txt')) -Value 'file=script-modules/hikari-old.lua'
        [void](Install-HikariTarget -Candidate $cand -Source $Source -Artifacts $art -Stamp '20261009-100200')
        Assert-Equal (Get-TestText $conf) (Get-HikariLanguageConfText 'de') 'no choice yet: the display language'
        Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'script-modules', 'hikari-old.lua')))) 'stale module removed'
        Assert-True (Test-Path -LiteralPath (P @($cfg, 'script-modules', 'mine.lua'))) 'the user''s file left'

        [void](Uninstall-HikariTarget -Candidate $cand -Stamp '20261009-100300')
        Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'script-modules', 'hikari-i18n.lua')))) 'module removed'
        Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'scripts', 'hikari-media-language.lua')))) 'audio and subtitle language script removed'
        Assert-True (Test-Path -LiteralPath (P @($cfg, 'script-modules', 'mine.lua'))) 'the user''s file still there'
        Assert-True (Test-Path -LiteralPath $conf) 'language choice kept by default'
        Remove-Item -LiteralPath (P @($cfg, 'script-modules', 'mine.lua'))
        [void](Install-HikariTarget -Candidate $cand -Source $Source -Artifacts $art -Stamp '20261009-100400')
        [void](Uninstall-HikariTarget -Candidate $cand -Stamp '20261009-100500')
        Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'script-modules')))) 'empty script-modules removed'
    }
    finally { $script:HikariUiCultureProbe = $saved; Remove-Item Function:\Write-HikariInfo }
}

# ---------------------------------------------------------------------------
# Preview builds (version preview-<commit>) and the stable version over them
# ---------------------------------------------------------------------------

Test-Case 'preview notice: English and Spanish, with the stable install line' {
    Assert-Equal $script:HikariStableInstall 'irm https://github.com/SCEPTICG/hikari-mpv/releases/latest/download/hikari.ps1 | iex' 'stable line'
    Assert-Equal (T 'preview_note' @('preview-abc1234', $script:HikariStableInstall)) ('Preview build (preview-abc1234). To go back to the stable version: ' + $script:HikariStableInstall) 'en'
    try {
        Set-HikariLanguage 'es'
        Assert-Equal (T 'preview_note' @('preview-abc1234', $script:HikariStableInstall)) ('Versi' + [char]0xF3 + 'n de prueba (preview-abc1234). Para volver a la estable: ' + $script:HikariStableInstall) 'es'
    }
    finally { Set-HikariLanguage 'en' }
}

# The stable version, older and without a script the preview had (here
# hikari-media-language.lua, which v0.5.0 did not have), installed over a
# preview build: no version check stops it, the extra script goes, the record
# follows and the user's choices stay.
Test-Case 'stable over a preview build: extra script removed, record updated, choices kept' {
    $d = New-TestDir 'over-preview'
    $art = New-FakeArtifacts (P @($d, 'dl'))
    $previewDir = P @($d, 'preview', 'portable_config')
    $stableDir = P @($d, 'stable', 'portable_config')
    Copy-Item -LiteralPath (P @($RepoRoot, 'portable_config')) -Destination $previewDir -Recurse
    Copy-Item -LiteralPath (P @($RepoRoot, 'portable_config')) -Destination $stableDir -Recurse
    Remove-Item -LiteralPath (P @($stableDir, 'scripts', 'hikari-media-language.lua'))
    $preview = [pscustomobject]@{ ConfigDir = $previewDir; Version = 'preview-abc1234'; Commit = '' }
    $stable = [pscustomobject]@{ ConfigDir = $stableDir; Version = '0.5.0'; Commit = '' }
    $cfg = P @($d, 'mpv')
    $cand = New-HikariCandidate -Env (New-FakeEnv $d) -Kind 'mpv' -Exe '' -ConfigDir $cfg -Portable $false
    $extra = P @($cfg, 'scripts', 'hikari-media-language.lua')
    $infos = New-Object System.Collections.Generic.List[string]
    function Write-HikariInfo { param([string]$Text) $infos.Add($Text) }
    try {
        [void](Install-HikariTarget -Candidate $cand -Source $preview -Artifacts $art -Stamp '20261009-110000')
        $rec = Read-HikariRecord $cfg
        Assert-Equal $rec.Values['hikari_version'] 'preview-abc1234' 'preview recorded'
        Assert-True (Test-Path -LiteralPath $extra) 'preview: extra script installed'
        Assert-True (@($rec.Files) -contains 'scripts/hikari-media-language.lua') 'preview: extra script recorded'

        # The user's choices, made in mpv after installing the preview.
        $choices = [ordered]@{
            'hikari-palette.conf'  = "# Generated by hikari-palettes.lua. Palette: mine`nscript-opts-append=hikari_palettes-palette=mine`n"
            'hikari-subs.conf'     = "# Generated by hikari-subs.lua. Style: mine`nscript-opts-append=hikari_subs-style=mine`n"
            'hikari-upscale.conf'  = "# Generated by hikari-upscale.lua. Mode: mine`nscript-opts-append=hikari_upscale-mode=mine`n"
            'hikari-language.conf' = (Get-HikariLanguageConfText 'fr')
        }
        foreach ($name in $choices.Keys) { Set-TestFile (P @($cfg, $name)) $choices[$name] }

        $infos.Clear()
        [void](Install-HikariTarget -Candidate $cand -Source $stable -Artifacts $art -Stamp '20261009-110100')
        Assert-True (-not (Test-Path -LiteralPath $extra)) 'the script the stable version lacks is removed'
        Assert-True (@($infos | Where-Object { $_ -eq 'Removed old hikari file scripts/hikari-media-language.lua.' }).Count -eq 1) 'said so'
        $rec = Read-HikariRecord $cfg
        Assert-Equal $rec.Values['hikari_version'] '0.5.0' 'stable recorded'
        Assert-True (-not (@($rec.Files) -contains 'scripts/hikari-media-language.lua')) 'removed script no longer recorded'
        Assert-True (@($rec.Files) -contains 'scripts/hikari-palettes.lua') 'stable scripts recorded'
        foreach ($f in @(Get-ChildItem -LiteralPath (P @($stableDir, 'scripts')) -Filter 'hikari-*.lua')) {
            Assert-Equal (Get-TestText (P @($cfg, 'scripts', $f.Name))) (Get-TestText $f.FullName) ('stable ' + $f.Name)
        }
        foreach ($name in $choices.Keys) { Assert-Equal (Get-TestText (P @($cfg, $name))) $choices[$name] ($name + ' kept') }
        Assert-Equal @([regex]::Matches((Get-TestText (P @($cfg, 'mpv.conf'))), [regex]::Escape($BlockB))).Count 1 'one hikari block'
    }
    finally { Remove-Item Function:\Write-HikariInfo }
}

# Preview builds as tools/make-release.sh names them now (X.Y.Z+dev.<commit>):
# the same notice, and the record says the build.
Test-Case 'preview build X.Y.Z+dev.<commit>: the notice in both languages, the build recorded' {
    Assert-Equal (T 'preview_note' @('0.5.0+dev.abc1234', $script:HikariStableInstall)) ('Preview build (0.5.0+dev.abc1234). To go back to the stable version: ' + $script:HikariStableInstall) 'en'
    try {
        Set-HikariLanguage 'es'
        Assert-Equal (T 'preview_note' @('0.5.0+dev.abc1234', $script:HikariStableInstall)) ('Versi' + [char]0xF3 + 'n de prueba (0.5.0+dev.abc1234). Para volver a la estable: ' + $script:HikariStableInstall) 'es'
    }
    finally { Set-HikariLanguage 'en' }
    $d = New-TestDir 'over-preview-dev'
    $art = New-FakeArtifacts (P @($d, 'dl'))
    $previewDir = P @($d, 'preview', 'portable_config')
    Copy-Item -LiteralPath (P @($RepoRoot, 'portable_config')) -Destination $previewDir -Recurse
    $preview = [pscustomobject]@{ ConfigDir = $previewDir; Version = '0.5.0+dev.abc1234'; Commit = '' }
    $stable = [pscustomobject]@{ ConfigDir = $previewDir; Version = '0.5.0'; Commit = '' }
    $cfg = P @($d, 'mpv')
    $cand = New-HikariCandidate -Env (New-FakeEnv $d) -Kind 'mpv' -Exe '' -ConfigDir $cfg -Portable $false
    function Write-HikariInfo { param([string]$Text) }
    try {
        [void](Install-HikariTarget -Candidate $cand -Source $preview -Artifacts $art -Stamp '20261024-110000')
        Assert-Equal (Read-HikariRecord $cfg).Values['hikari_version'] '0.5.0+dev.abc1234' 'preview recorded'
        [void](Install-HikariTarget -Candidate $cand -Source $stable -Artifacts $art -Stamp '20261024-110100')
        Assert-Equal (Read-HikariRecord $cfg).Values['hikari_version'] '0.5.0' 'stable recorded over it'
    }
    finally { Remove-Item Function:\Write-HikariInfo }
}

# ---------------------------------------------------------------------------
# Install / update / uninstall end to end
# ---------------------------------------------------------------------------

Test-Case 'install, update and uninstall on an AnimeJaNai-like folder' {
    $d = New-TestDir 'e2e'
    $art = New-FakeArtifacts (P @($d, 'dl'))
    $player = P @($d, 'Programs', 'mpv-AnimeJaNai')
    $exe = P @($player, 'mpvnet.exe')
    Set-TestFile $exe
    $cfg = P @($player, 'portable_config')
    $mpvConf = "# mine`r`nprofile=gpu-hq`r`nsub-font-size=40`r`ninclude=`"~~/mpv-animejanai.conf`"`r`n"
    $inputConf = "Alt+p cycle pause`nCtrl+1 script-binding animejanai/x`n"
    Set-TestFile (P @($cfg, 'mpv.conf')) $mpvConf
    Set-TestFile (P @($cfg, 'input.conf')) $inputConf
    Set-TestFile (P @($cfg, 'hikari-palette.conf')) "# my palette`n"
    Set-TestFile (P @($cfg, 'scripts', 'modernz.lua')) '-- modernz'
    Set-TestFile (P @($cfg, 'scripts', 'animejanai_v2.lua')) '-- aj'
    Set-TestFile (P @($cfg, 'script-opts', 'modernz.conf')) 'x=1'
    Set-TestFile (P @($cfg, 'fonts', 'modernz-icons.ttf')) 'font'
    Set-TestFile (P @($cfg, 'cache', 'c.bin')) 'c'
    Set-TestFile (P @($cfg, 'watch_later', 'W')) 'w'

    $cand = New-HikariCandidate -Env (New-FakeEnv $d) -Kind 'AnimeJaNai' -Exe $exe -ConfigDir $cfg -Portable $true
    $backup = Install-HikariTarget -Candidate $cand -Source $Source -Artifacts $art -Stamp '20261005-120000'

    Assert-True (Test-Path -LiteralPath (P @($backup, 'scripts', 'modernz.lua'))) 'backup holds the old state'
    Assert-True (-not (Test-Path -LiteralPath (P @($backup, 'cache')))) 'backup without cache'
    Assert-True (Test-Path -LiteralPath (P @($cfg, 'scripts-desactivados', 'modernz.lua'))) 'modernz set aside'
    Assert-True (Test-Path -LiteralPath (P @($cfg, 'scripts-desactivados', 'script-opts', 'modernz.conf'))) 'modernz.conf set aside'
    Assert-True (Test-Path -LiteralPath (P @($cfg, 'scripts-desactivados', 'fonts', 'modernz-icons.ttf'))) 'modernz font set aside'
    Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'scripts', 'modernz.lua')))) 'modernz gone from scripts'
    Assert-True (Test-Path -LiteralPath (P @($cfg, 'scripts', 'animejanai_v2.lua'))) 'other scripts untouched'
    Assert-True (Test-Path -LiteralPath (P @($cfg, 'scripts', 'uosc', 'main.lua'))) 'uosc'
    Assert-True (Test-Path -LiteralPath (P @($cfg, 'scripts', 'uosc', 'lib', 'utils.lua'))) 'uosc lib'
    Assert-True (Test-Path -LiteralPath (P @($cfg, 'fonts', 'uosc_icons.otf'))) 'uosc font'
    Assert-Equal (Get-TestText (P @($cfg, 'scripts', 'thumbfast.lua'))) '-- fake thumbfast' 'thumbfast'
    foreach ($f in @(Get-ChildItem -LiteralPath (P @($RepoRoot, 'portable_config', 'scripts')) -Filter 'hikari-*.lua')) {
        Assert-True (Test-Path -LiteralPath (P @($cfg, 'scripts', $f.Name))) $f.Name
    }
    Assert-Equal (Get-TestText (P @($cfg, 'script-opts', 'uosc.conf'))) (Get-TestText (P @($RepoRoot, 'portable_config', 'script-opts', 'uosc.conf'))) 'uosc.conf from hikari'
    Assert-Equal (Get-TestText (P @($cfg, 'hikari-palette.conf'))) "# my palette`n" 'palette choice kept'
    Assert-Equal (Get-TestText (P @($cfg, 'hikari-subs.conf'))) (Get-TestText (P @($RepoRoot, 'portable_config', 'hikari-subs.conf'))) 'subs default copied'
    Assert-Equal (Get-TestText (P @($cfg, 'hikari-video.conf'))) (Get-TestText (P @($RepoRoot, 'portable_config', 'hikari-video.conf'))) 'video settings copied whole (the user''s mpv.conf sets none of them)'
    $thumbConf = Get-TestText (P @($cfg, 'script-opts', 'thumbfast.conf'))
    Assert-True ($thumbConf.Contains('network=yes')) 'thumbfast.conf from hikari'
    Assert-True ($thumbConf.Contains('mpv_path=' + $exe)) 'mpv_path'
    $mpvAfter = Get-TestText (P @($cfg, 'mpv.conf'))
    Assert-True ($mpvAfter.StartsWith($mpvConf)) 'user mpv.conf lines untouched'
    Assert-True ($mpvAfter.EndsWith('include="~~/hikari-language.conf"' + "`r`n" + $BlockE + "`r`n")) 'block at the end, CRLF'
    Assert-True (-not $mpvAfter.Contains('border=no')) 'no border=no'
    Assert-True (-not $mpvAfter.Contains('alang')) 'no personal language lines'
    $inputAfter = Get-TestText (P @($cfg, 'input.conf'))
    Assert-True ($inputAfter.StartsWith($inputConf)) 'user input.conf untouched'
    Assert-True (-not $inputAfter.Contains('Alt+p  script-binding')) 'Alt+p left to the user'
    Assert-True ($inputAfter.Contains("Alt+s  script-binding hikari_skip/skip`n")) 'Alt+s, LF kept'
    Assert-True ($inputAfter.Contains("Alt+u  script-binding hikari_update/open-menu`n")) 'Alt+u for the update menu'
    Assert-True ($inputAfter.Contains("Alt+r  script-binding hikari_resume/open-menu`n")) 'Alt+r for continue watching'
    Assert-True ($inputAfter.Contains("Ctrl+RIGHT  seek 85 exact`nCtrl+LEFT  seek -85 exact`n")) 'Ctrl+RIGHT and Ctrl+LEFT jump 1:25'
    Assert-True (Test-Path -LiteralPath (P @($cfg, 'scripts', 'hikari-screenshots.lua')) -PathType Leaf) 'screenshots script'
    Assert-True (Test-Path -LiteralPath (P @($cfg, 'script-opts', 'hikari-screenshots.conf')) -PathType Leaf) 'screenshots options'
    Assert-True ($inputAfter.Contains("Alt+f  script-binding hikari_sublines/open-menu`n")) 'Alt+f for the subtitle lines'
    Assert-True (Test-Path -LiteralPath (P @($cfg, 'scripts', 'hikari-resume.lua')) -PathType Leaf) 'continue watching script'
    Assert-True (Test-Path -LiteralPath (P @($cfg, 'script-opts', 'hikari-resume.conf')) -PathType Leaf) 'continue watching options'
    Assert-True (Test-Path -LiteralPath (P @($cfg, 'script-modules', 'hikari-chapters.lua')) -PathType Leaf) 'chapters module'
    Assert-True (Test-Path -LiteralPath (P @($cfg, 'script-modules', 'hikari-release.lua')) -PathType Leaf) 'release names module'
    Assert-True (Test-Path -LiteralPath (P @($cfg, 'script-modules', 'hikari-menu.lua')) -PathType Leaf) 'menus module'
    Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'hikari-resume.json')))) 'continue watching list not created by the installer'
    Assert-True (Test-Path -LiteralPath (P @($cfg, 'scripts', 'hikari-update.lua')) -PathType Leaf) 'update check script'
    Assert-True (Test-Path -LiteralPath (P @($cfg, 'script-opts', 'hikari-update.conf')) -PathType Leaf) 'update check options'
    Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'hikari-update.txt')))) 'update check state not created by the installer'
    Assert-True (-not (Test-HasBom (P @($cfg, 'mpv.conf')))) 'no BOM mpv.conf'
    Assert-True (-not (Test-HasBom (P @($cfg, 'script-opts', 'thumbfast.conf')))) 'no BOM thumbfast.conf'
    $rec = Read-HikariRecord $cfg
    Assert-Equal $rec.Values['uosc_version'] $script:UoscVersion 'record uosc'
    Assert-Equal $rec.Values['uosc_preexisting'] 'no' 'record uosc before'
    Assert-Equal $rec.Values['player_exe'] $exe 'record exe'
    Assert-Equal $rec.Values['hikari_commit'] $Source.Commit 'record commit'
    Assert-True (@($rec.Files) -contains 'scripts/hikari-skip.lua') 'record files'
    foreach ($f in @('scripts/hikari-resume.lua', 'script-opts/hikari-resume.conf', 'script-modules/hikari-chapters.lua', 'script-modules/hikari-release.lua', 'script-modules/hikari-menu.lua', 'scripts/hikari-screenshots.lua', 'script-opts/hikari-screenshots.conf', 'scripts/hikari-sublines.lua', 'script-opts/hikari-sublines.conf')) {
        Assert-True (@($rec.Files) -contains $f) ('record has ' + $f)
    }
    Assert-Equal @($rec.Disabled).Count 3 'record disabled'
    Assert-True ((Get-HikariInstallState $cfg).Installed) 'detected as installed'

    # Update: same result, record keeps what existed before the first install.
    Set-TestFile (P @($cfg, 'scripts', 'hikari-removed-feature.lua')) '--'
    $rec2Text = (Get-TestText (P @($cfg, 'hikari-installed.txt'))) + "file=scripts/hikari-removed-feature.lua`r`n"
    Set-TestFile (P @($cfg, 'hikari-installed.txt')) $rec2Text
    Set-TestFile (P @($cfg, 'scripts', 'uosc', 'stale.lua')) '--'
    $updateState = "last_check=1800000000`nlatest=9.9.9`ndismissed=9.9.9`n"
    Set-TestFile (P @($cfg, 'hikari-update.txt')) $updateState
    $aniskipCache = '{"version":1,"titles":{},"episodes":{}}' + "`n"
    Set-TestFile (P @($cfg, 'hikari-aniskip.json')) $aniskipCache
    $skipState = "auto_skip=openings`n"
    Set-TestFile (P @($cfg, 'hikari-skip.txt')) $skipState
    $resumeList = '{"version":1,"entries":[{"path":"C:\\x\\ep.mkv","title":"ep","position":100,"duration":1420,"updated":1}]}' + "`n"
    Set-TestFile (P @($cfg, 'hikari-resume.json')) $resumeList
    $tracksList = '{"version":1,"series":[{"key":"show","updated":1,"subs":{"kind":"none"}}]}' + "`n"
    Set-TestFile (P @($cfg, 'hikari-tracks.json')) $tracksList
    $resumeConf = "enabled=yes`nask=no`nhistory_size=5`n"
    Set-TestFile (P @($cfg, 'script-opts', 'hikari-resume.conf')) $resumeConf
    $screenshotsConf = "enabled=yes`nfolder=~/Capturas`n"
    Set-TestFile (P @($cfg, 'script-opts', 'hikari-screenshots.conf')) $screenshotsConf
    Set-TestFile (P @($cfg, 'script-opts', 'hikari-sublines.conf')) "enabled=no`n"
    # Modules turned off by hand, and a module conf missing (an install from before it existed).
    $moduleConfs = @{ 'hikari-title.conf' = "enabled=no`n"; 'hikari-skip.conf' = "enabled=yes`naniskip=no`n" }
    foreach ($n in @('subs', 'upscale', 'palettes', 'media-language', 'update')) { $moduleConfs['hikari-' + $n + '.conf'] = "enabled=no`n# mine`n" }
    foreach ($name in $moduleConfs.Keys) { Set-TestFile (P @($cfg, 'script-opts', $name)) $moduleConfs[$name] }
    Remove-Item -LiteralPath (P @($cfg, 'script-opts', 'hikari-speed.conf'))
    Set-TestFile (P @($cfg, 'script-opts', 'uosc.conf')) "controls=mine`n"
    $backup2 = Install-HikariTarget -Candidate $cand -Source $Source -Artifacts $art -Stamp '20261005-120100'
    Assert-Equal (Get-TestText (P @($cfg, 'hikari-resume.json'))) $resumeList 'continue watching list kept on update'
    Assert-Equal (Get-TestText (P @($cfg, 'script-opts', 'hikari-resume.conf'))) $resumeConf 'your hikari-resume.conf kept on update'
    Assert-True (@((Read-HikariRecord $cfg).Files) -contains 'script-opts/hikari-resume.conf') 'kept hikari-resume.conf still in the record'
    Assert-Equal (Get-TestText (P @($cfg, 'script-opts', 'hikari-screenshots.conf'))) $screenshotsConf 'your hikari-screenshots.conf kept on update'
    Assert-True (@((Read-HikariRecord $cfg).Files) -contains 'script-opts/hikari-screenshots.conf') 'kept hikari-screenshots.conf still in the record'
    Assert-Equal (Get-TestText (P @($cfg, 'script-opts', 'hikari-sublines.conf'))) "enabled=no`n" 'your hikari-sublines.conf kept on update'
    foreach ($name in $moduleConfs.Keys) {
        Assert-Equal (Get-TestText (P @($cfg, 'script-opts', $name))) $moduleConfs[$name] ('your ' + $name + ' kept on update')
    }
    Assert-Equal (Get-TestText (P @($cfg, 'script-opts', 'hikari-speed.conf'))) (Get-TestText (P @($Source.ConfigDir, 'script-opts', 'hikari-speed.conf'))) 'a module conf that was missing is copied'
    foreach ($n in @('resume', 'title', 'skip', 'speed', 'subs', 'upscale', 'palettes', 'media-language', 'update')) {
        Assert-True (@((Read-HikariRecord $cfg).Files) -contains ('script-opts/hikari-' + $n + '.conf')) ('hikari-' + $n + '.conf in the record')
    }
    Assert-Equal (Get-TestText (P @($cfg, 'script-opts', 'uosc.conf'))) (Get-TestText (P @($Source.ConfigDir, 'script-opts', 'uosc.conf'))) 'uosc.conf is still hikari''s'
    Assert-True (Test-Path -LiteralPath (P @($backup2, 'script-opts', 'hikari-resume.conf'))) 'the backup has the options'
    Assert-True (-not (Test-Path -LiteralPath (P @($backup2, 'hikari-resume.json')))) 'the continue watching list is not in the backup'
    Assert-Equal (Get-TestText (P @($cfg, 'hikari-tracks.json'))) $tracksList 'tracks per series kept on update'
    Assert-True (-not (Test-Path -LiteralPath (P @($backup2, 'hikari-tracks.json')))) 'the tracks per series are not in the backup'
    Assert-Equal (Get-TestText (P @($cfg, 'hikari-update.txt'))) $updateState 'update check state kept on update'
    Assert-Equal (Get-TestText (P @($cfg, 'hikari-aniskip.json'))) $aniskipCache 'AniSkip cache kept on update'
    Assert-Equal (Get-TestText (P @($cfg, 'hikari-skip.txt'))) $skipState 'automatic skip pick kept on update'
    Assert-Equal (Get-TestText (P @($cfg, 'mpv.conf'))) $mpvAfter 'mpv.conf idempotent'
    Assert-Equal (Get-TestText (P @($cfg, 'input.conf'))) $inputAfter 'input.conf idempotent'
    Assert-Equal @([regex]::Matches((Get-TestText (P @($cfg, 'script-opts', 'thumbfast.conf'))), 'mpv_path=')).Count 1 'one mpv_path'
    Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'scripts', 'uosc', 'stale.lua')))) 'uosc replaced clean'
    Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'scripts', 'hikari-removed-feature.lua')))) 'stale hikari file removed'
    $rec = Read-HikariRecord $cfg
    Assert-Equal $rec.Values['uosc_preexisting'] 'no' 'still not preexisting'
    Assert-Equal $rec.Values['first_backup'] $backup 'first backup kept'
    Assert-Equal @($rec.Disabled).Count 3 'disabled list kept'

    # Uninstall with default answers.
    Set-TestFile (P @($cfg, 'hikari-update.txt.tmp')) 'x'
    Set-TestFile (P @($cfg, 'hikari-aniskip.json.tmp')) 'x'
    Set-TestFile (P @($cfg, 'hikari-skip.txt.tmp')) 'x'
    Set-TestFile (P @($cfg, 'hikari-resume.json.4242-1.tmp')) 'x'
    Set-TestFile (P @($cfg, 'hikari-resume.json.bak')) 'mine'
    Set-TestFile (P @($cfg, 'hikari-tracks.json.4242-1.tmp')) 'x'
    Set-TestFile (P @($cfg, 'hikari-tracks.json.bak')) 'mine'
    [void](Uninstall-HikariTarget -Candidate $cand -Stamp '20261005-120200')
    Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'hikari-resume.json')))) 'continue watching list gone'
    Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'hikari-resume.json.4242-1.tmp')))) 'continue watching temporary file gone'
    Assert-Equal (Get-TestText (P @($cfg, 'hikari-resume.json.bak'))) 'mine' 'a file of the user named like the list stays'
    Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'hikari-tracks.json')))) 'tracks per series gone'
    Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'hikari-tracks.json.4242-1.tmp')))) 'tracks per series temporary file gone'
    Assert-Equal (Get-TestText (P @($cfg, 'hikari-tracks.json.bak'))) 'mine' 'a file of the user named like the tracks list stays'
    Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'script-opts', 'hikari-resume.conf')))) 'continue watching options gone'
    Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'scripts', 'hikari-screenshots.lua')))) 'screenshots script gone'
    Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'script-opts', 'hikari-screenshots.conf')))) 'screenshots options gone'
    Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'scripts', 'hikari-sublines.lua')))) 'subtitle lines script gone'
    Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'script-opts', 'hikari-sublines.conf')))) 'subtitle lines options gone'
    Assert-Equal @(Get-ChildItem -LiteralPath (P @($cfg, 'script-opts')) -Filter 'hikari-*.conf' -ErrorAction SilentlyContinue).Count 0 'every module conf gone'
    Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'script-modules', 'hikari-chapters.lua')))) 'chapters module gone'
    Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'script-modules', 'hikari-release.lua')))) 'release names module gone'
    Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'script-modules', 'hikari-menu.lua')))) 'menus module gone'
    Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'hikari-update.txt')))) 'update check state gone'
    Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'hikari-update.txt.tmp')))) 'update check temporary file gone'
    Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'hikari-aniskip.json')))) 'AniSkip cache gone'
    Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'hikari-aniskip.json.tmp')))) 'AniSkip cache temporary file gone'
    Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'hikari-skip.txt')))) 'automatic skip pick gone'
    Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'hikari-skip.txt.tmp')))) 'automatic skip temporary file gone'
    Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'script-modules', 'hikari-aniskip.lua')))) 'AniSkip module gone'
    Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'script-opts', 'hikari-update.conf')))) 'update check options gone'
    Assert-Equal (Get-TestText (P @($cfg, 'mpv.conf'))) $mpvConf 'mpv.conf as before'
    Assert-Equal (Get-TestText (P @($cfg, 'input.conf'))) $inputConf 'input.conf as before'
    Assert-Equal @(Get-ChildItem -LiteralPath (P @($cfg, 'scripts')) -Filter 'hikari-*').Count 0 'hikari scripts gone'
    Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'script-opts', 'hikari-skip.conf')))) 'hikari conf gone'
    Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'script-opts', 'uosc.conf')))) 'uosc.conf gone (hikari put it)'
    Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'scripts', 'uosc')))) 'uosc removed (was not there before)'
    Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'fonts', 'uosc_icons.otf')))) 'uosc font removed'
    Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'scripts', 'thumbfast.lua')))) 'thumbfast removed'
    Assert-True (Test-Path -LiteralPath (P @($cfg, 'scripts', 'modernz.lua'))) 'modernz back'
    Assert-True (Test-Path -LiteralPath (P @($cfg, 'script-opts', 'modernz.conf'))) 'modernz.conf back'
    Assert-True (Test-Path -LiteralPath (P @($cfg, 'fonts', 'modernz-icons.ttf'))) 'modernz font back'
    Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'scripts-desactivados')))) 'empty scripts-desactivados removed'
    Assert-True (Test-Path -LiteralPath (P @($cfg, 'hikari-palette.conf'))) 'choices kept by default'
    Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'hikari-installed.txt')))) 'record gone'
    Assert-True (Test-Path -LiteralPath (P @($cfg, 'cache', 'c.bin'))) 'cache untouched'
    Assert-True (Test-Path -LiteralPath (P @($cfg, 'scripts', 'animejanai_v2.lua'))) 'other scripts untouched'
}

Test-Case 'update from before 0.14.0: hikari-skip, hikari-title and hikari-update.conf replaced once' {
    $d = New-TestDir 'confs-kept-since'
    $art = New-FakeArtifacts (P @($d, 'dl'))
    $cfg = P @($d, 'mpv')
    $cand = New-HikariCandidate -Env (New-FakeEnv $d) -Kind 'mpv.net' -Exe '' -ConfigDir $cfg -Portable $false
    $opts = P @($cfg, 'script-opts')
    $once = @('hikari-skip.conf', 'hikari-title.conf', 'hikari-update.conf')
    $old = @{
        'hikari-skip.conf' = "openings=yes`naniskip=yes`n"
        'hikari-title.conf' = "enabled=yes`npretty=yes`n"
        'hikari-update.conf' = "# Updating hikari replaces this file`nenabled=yes`ninterval_hours=24`n"
        'hikari-resume.conf' = "enabled=yes`nask=no`n"
        'hikari-screenshots.conf' = "enabled=yes`nfolder=~/Capturas`n"
    }
    $setVersion = {
        param([string]$Version)
        $recPath = P @($cfg, 'hikari-installed.txt')
        $text = [regex]::Replace((Get-TestText $recPath), '(?m)^hikari_version=[^\r\n]*', ('hikari_version=' + $Version))
        Set-TestFile $recPath $text
        foreach ($name in $old.Keys) { Set-TestFile (P @($opts, $name)) $old[$name] }
    }
    $infos = New-Object System.Collections.Generic.List[string]
    function Write-HikariInfo { param([string]$Text) $infos.Add($Text) }
    try {
        [void](Install-HikariTarget -Candidate $cand -Source $Source -Artifacts $art -Stamp '20261209-100000')
        foreach ($pair in @(@('0.13.0', '20261209-100100'), @('0.13.0+dev.abc1234', '20261209-100200'), @('v0.9.1', '20261209-100300'),
                @('preview-abc1234', '20261209-100400'))) {
            & $setVersion $pair[0]
            $infos.Clear()
            $backup = Install-HikariTarget -Candidate $cand -Source $Source -Artifacts $art -Stamp $pair[1]
            foreach ($name in $once) {
                Assert-Equal (Get-TestText (P @($opts, $name))) (Get-TestText (P @($Source.ConfigDir, 'script-opts', $name))) ($pair[0] + ': ' + $name + ' replaced')
                Assert-Equal (Get-TestText (P @($backup, 'script-opts', $name))) $old[$name] ($pair[0] + ': the backup holds the old ' + $name)
                Assert-True (@($infos | Where-Object { $_ -ceq ('script-opts/' + $name + ' replaced: hikari ' + $pair[0] + ' wrote it and replaced it on every update. From now on it is kept.') }).Count -eq 1) ($pair[0] + ': said ' + $name + ' was replaced')
                Assert-True (@((Read-HikariRecord $cfg).Files) -contains ('script-opts/' + $name)) ($pair[0] + ': ' + $name + ' in the record')
            }
            Assert-True (@($infos | Where-Object { $_ -ceq ('Replaced this once, coming from hikari ' + $pair[0] + ': hikari-skip.conf, hikari-title.conf, hikari-update.conf. From now on updates keep them. Your old ones are in ' + $backup) }).Count -eq 1) ($pair[0] + ': said once which and where the old ones are')
            foreach ($name in @('hikari-resume.conf', 'hikari-screenshots.conf')) {
                Assert-Equal (Get-TestText (P @($opts, $name))) $old[$name] ($pair[0] + ': your ' + $name + ' kept')
            }
        }
        # Released on or after 0.14.0, a repository copy (dev), no version or an odd one: every conf kept.
        foreach ($pair in @(@('0.14.0', '20261209-100500'), @('0.14.0+dev.abc1234', '20261209-100600'), @('1.0.0', '20261209-100700'),
                @('dev', '20261209-100800'), @('0.13', '20261209-100900'))) {
            & $setVersion $pair[0]
            $infos.Clear()
            [void](Install-HikariTarget -Candidate $cand -Source $Source -Artifacts $art -Stamp $pair[1])
            foreach ($name in $old.Keys) {
                Assert-Equal (Get-TestText (P @($opts, $name))) $old[$name] ($pair[0] + ': your ' + $name + ' kept')
            }
            Assert-True (@($infos | Where-Object { $_ -like '*replaced: hikari*' }).Count -eq 0) ($pair[0] + ': nothing said replaced')
            Assert-True (@($infos | Where-Object { $_ -like 'Replaced this once*' }).Count -eq 0) ($pair[0] + ': no notice of replaced files')
        }
        # A record cut short (no hikari_version): kept too.
        $recPath = P @($cfg, 'hikari-installed.txt')
        Set-TestFile $recPath ([regex]::Replace((Get-TestText $recPath), '(?m)^hikari_version=[^\r\n]*\r?\n', ''))
        foreach ($name in $old.Keys) { Set-TestFile (P @($opts, $name)) $old[$name] }
        [void](Install-HikariTarget -Candidate $cand -Source $Source -Artifacts $art -Stamp '20261209-101000')
        foreach ($name in $old.Keys) {
            Assert-Equal (Get-TestText (P @($opts, $name))) $old[$name] ('no version: your ' + $name + ' kept')
        }
        # In Spanish.
        & $setVersion '0.13.0'
        $infos.Clear()
        Set-HikariLanguage 'es'
        try { [void](Install-HikariTarget -Candidate $cand -Source $Source -Artifacts $art -Stamp '20261209-101100') }
        finally { Set-HikariLanguage 'en' }
        Assert-True (@($infos | Where-Object { $_ -ceq ('script-opts/hikari-skip.conf sustituido: lo escribi' + [char]0xF3 + ' hikari 0.13.0, que lo sustitu' + [char]0xED + 'a en cada actualizaci' + [char]0xF3 + 'n. A partir de ahora se conserva.') }).Count -eq 1) 'said in Spanish'
        # Without -Verbose the notice shows too, and no line per file.
        & $setVersion '0.13.0'
        $infos.Clear()
        $verbose = $script:HikariVerbose
        $script:HikariVerbose = $false
        function Write-HikariUi { param([object[]]$Pieces) $infos.Add([string]($Pieces -join '')) }
        try { $backup = Install-HikariTarget -Candidate $cand -Source $Source -Artifacts $art -Stamp '20261209-101200' }
        finally { $script:HikariVerbose = $verbose; Remove-Item Function:\Write-HikariUi }
        Assert-True (@($infos | Where-Object { $_ -like ('*Replaced this once, coming from hikari 0.13.0: hikari-skip.conf, hikari-title.conf, hikari-update.conf.*' + $backup) }).Count -eq 1) 'the notice shows without -Verbose'
        Assert-True (@($infos | Where-Object { $_ -like '*replaced: hikari*' }).Count -eq 0) 'the line per file only with -Verbose'
        # A conf that is a link: the link goes, the file it points at stays, and
        # the notice does not say that the backup holds it.
        & $setVersion '0.13.0'
        $infos.Clear()
        $real = P @($d, 'dotfiles-skip.conf')
        Set-TestFile $real "openings=no`n"
        $linked = P @($opts, 'hikari-skip.conf')
        Remove-Item -LiteralPath $linked
        $links = $true
        try { New-Item -ItemType SymbolicLink -Path $linked -Target $real | Out-Null } catch { $links = $false; Write-Host '     (symlinks not available, skipped)' }
        if ($links) {
            [void](Install-HikariTarget -Candidate $cand -Source $Source -Artifacts $art -Stamp '20261209-101300')
            Assert-Equal (Get-TestText $real) "openings=no`n" 'the linked file is as it was'
            Assert-True (-not (Test-HikariLink (Get-Item -LiteralPath $linked -Force))) 'the link is replaced by a file'
            Assert-Equal (Get-TestText $linked) (Get-TestText (P @($Source.ConfigDir, 'script-opts', 'hikari-skip.conf'))) 'with hikari''s'
            Assert-True (@($infos | Where-Object { $_ -like 'Replaced this once, coming from hikari 0.13.0: hikari-title.conf, hikari-update.conf.*' }).Count -eq 1) 'the notice leaves the linked one out'
            # As administrator, never through a script-opts that is itself a link.
            $outside = P @($d, 'linked-script-opts')
            Move-Item -LiteralPath $opts -Destination $outside
            New-Item -ItemType SymbolicLink -Path $opts -Target $outside | Out-Null
            & $setVersion '0.13.0'
            Remove-Item -LiteralPath $linked
            New-Item -ItemType SymbolicLink -Path $linked -Target $real | Out-Null
            $elevated = $script:HikariElevated
            $script:HikariElevated = $true
            $skipLua = P @($cfg, 'scripts', 'hikari-skip.lua')
            $title = P @($outside, 'hikari-title.conf')
            Set-TestFile $skipLua 'old'
            Set-TestFile $title "enabled=no`n"
            $message = ''
            try { [void](Install-HikariTarget -Candidate $cand -Source $Source -Artifacts $art -Stamp '20261209-101400') }
            catch { $message = $_.Exception.Message }
            finally { $script:HikariElevated = $elevated }
            Assert-True ($message -like ('*' + $opts + ' is a link*')) 'as administrator it stops at a linked script-opts'
            Assert-Equal (Get-TestText $title) "enabled=no`n" 'a plain conf in it is as it was'
            Assert-Equal (Get-TestText $skipLua) 'old' 'and it stopped before anything changed'
            Assert-True (Test-HikariLink (Get-Item -LiteralPath (P @($outside, 'hikari-skip.conf')) -Force)) 'and the link in it is still there'
            Assert-Equal (Get-TestText $real) "openings=no`n" 'and so is the linked file'
        }
    }
    finally { Remove-Item Function:\Write-HikariInfo }
}

Test-Case 'Test-HikariVersionBefore' {
    foreach ($v in @('0.13.0', '0.13.9', '0.9.10', 'v0.13.0', '0.13.0+dev.abc1234', 'v0.13.5+dev.abc1234', 'preview-abc1234', '00.013.000')) {
        Assert-True (Test-HikariVersionBefore $v '0.14.0') ($v + ' is older')
    }
    foreach ($v in @('0.14.0', '0.14.0+dev.abc1234', '0.14.1', '0.20.0', '1.0.0', 'v0.14.0', 'dev', '', '0.13', '0.13.0-rc1',
            '0.13.0+dev.ABC1234', '0.13.0+foo', 'vpreview-abc1234', 'preview-xyz', '1234567890.0.0')) {
        Assert-True (-not (Test-HikariVersionBefore $v '0.14.0')) ($v + ' is not known to be older')
    }
}

Test-Case 'existing uosc, thumbfast and uosc.conf survive uninstall' {
    $d = New-TestDir 'e2e-pre'
    $art = New-FakeArtifacts (P @($d, 'dl'))
    $cfg = P @($d, 'mpv')
    Set-TestFile (P @($cfg, 'scripts', 'uosc', 'main.lua')) '-- old uosc'
    Set-TestFile (P @($cfg, 'scripts', 'thumbfast.lua')) '-- old thumbfast'
    Set-TestFile (P @($cfg, 'script-opts', 'uosc.conf')) "timeline_style=line`n"
    $cand = New-HikariCandidate -Env (New-FakeEnv $d) -Kind 'mpv' -Exe '' -ConfigDir $cfg -Portable $false
    [void](Install-HikariTarget -Candidate $cand -Source $Source -Artifacts $art -Stamp '20261005-130000')
    Assert-True (-not (Get-TestText (P @($cfg, 'script-opts', 'thumbfast.conf'))).Contains('mpv_path')) 'no mpv_path for plain mpv'
    Assert-True (Test-Path -LiteralPath (P @($cfg, 'mpv.conf'))) 'mpv.conf created'
    [void](Uninstall-HikariTarget -Candidate $cand -Stamp '20261005-130100')
    Assert-True (Test-Path -LiteralPath (P @($cfg, 'scripts', 'uosc', 'main.lua'))) 'uosc kept'
    Assert-True (Test-Path -LiteralPath (P @($cfg, 'scripts', 'thumbfast.lua'))) 'thumbfast kept'
    Assert-Equal (Get-TestText (P @($cfg, 'script-opts', 'uosc.conf'))) "timeline_style=line`n" 'user uosc.conf restored'
    Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'script-opts', 'thumbfast.conf')))) 'thumbfast.conf (from hikari) removed'
    Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'mpv.conf')))) 'mpv.conf created by hikari removed'
    Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'input.conf')))) 'input.conf created by hikari removed'
    Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'hikari-originales')))) 'originals cleaned'
}

Test-Case 'uninstall answers can remove the saved choices and warn about includes' {
    $d = New-TestDir 'e2e-choices'
    $art = New-FakeArtifacts (P @($d, 'dl'))
    $cfg = P @($d, 'mpv')
    Set-TestFile (P @($cfg, 'mpv.conf')) "include=`"~~/hikari-palette.conf`"`n"
    $cand = New-HikariCandidate -Env (New-FakeEnv $d) -Kind 'folder' -Exe '' -ConfigDir $cfg -Portable $false
    [void](Install-HikariTarget -Candidate $cand -Source $Source -Artifacts $art -Stamp '20261005-140000')
    $script:NonInteractive = $false
    function Read-HikariLine { param([string]$Prompt) if ($Prompt -like '*palette, subtitle, upscaling and language*') { return 'y' } return '' }
    try { [void](Uninstall-HikariTarget -Candidate $cand -Stamp '20261005-140100') }
    finally { Remove-Item Function:\Read-HikariLine; $script:NonInteractive = $true }
    Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'hikari-palette.conf')))) 'palette deleted'
    Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'hikari-language.conf')))) 'language deleted'
    Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'hikari-video.conf')))) 'video settings deleted'
    Assert-True (@($script:HikariWarnings | Where-Object { $_ -like '*hikari-palette.conf*' }).Count -ge 1) 'include warning'
    Assert-Equal (Get-TestText (P @($cfg, 'mpv.conf'))) "include=`"~~/hikari-palette.conf`"`n" 'user line untouched'
}

Test-Case 'a failing target keeps its backup and reports it' {
    $d = New-TestDir 'e2e-fail'
    $art = New-FakeArtifacts (P @($d, 'dl'))
    $cfg = P @($d, 'mpv')
    Set-TestFile (P @($cfg, 'mpv.conf')) ($BlockB + "`nosc=no`n")
    $cand = New-HikariCandidate -Env (New-FakeEnv $d) -Kind 'mpv' -Exe '' -ConfigDir $cfg -Portable $false
    Assert-Throws { Install-HikariTarget -Candidate $cand -Source $Source -Artifacts $art -Stamp '20261005-150000' } '*incomplete*respaldo-hikari*' 'malformed mpv.conf'
    Assert-True (Test-Path -LiteralPath ((Get-HikariFullPath $cfg) + '-respaldo-hikari-20261005-150000')) 'backup there'
}

Test-Case 'Invoke-HikariMain: usage errors and a non-interactive install' {
    Assert-Equal (Invoke-HikariMain -Action '' -Target @() -Yes $true) 2 '-Yes without -Action'
    $d = New-TestDir 'main'
    [void](New-FakeArtifacts (P @($d, 'dl')))
    $cfg = P @($d, 'Configuraci' + [char]0x00F3 + 'n de Jos' + [char]0x00E9, 'mpv')
    $code = Invoke-HikariMain -Action 'install' -Target @($cfg) -Yes $true
    Assert-Equal $code 0 'install exit code'
    Assert-True (Test-Path -LiteralPath (P @($cfg, 'scripts', 'hikari-palettes.lua'))) 'installed into a non-ASCII path'
    $cfg2 = P @($d, 'second')
    $code = Invoke-HikariMain -Action 'install' -Target @($cfg2 + ';') -Yes $true
    Assert-Equal $code 0 'second folder'
    $code = Invoke-HikariMain -Action 'uninstall' -Target @($cfg + ';' + $cfg2) -Yes $true
    Assert-Equal $code 0 'uninstall exit code'
    Assert-True (-not (Test-Path -LiteralPath (P @($cfg2, 'scripts', 'hikari-palettes.lua')))) 'both folders uninstalled'
    Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'scripts', 'hikari-palettes.lua')))) 'uninstalled'
    $script:UoscSha256 = '0' * 64
    $code = Invoke-HikariMain -Action 'install' -Target @($cfg) -Yes $true
    Assert-Equal $code 1 'bad hash: exit 1'
    Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'scripts', 'uosc')))) 'nothing installed on bad hash'
}

Test-Case '-Action blocks: only the blocks of mpv.conf and input.conf (put back on failure) and the language' {
    Assert-Equal (Invoke-HikariMain -Action 'blocks' -Target @() -Yes $false) 2 'no -Target'
    $d = New-TestDir 'blocks'
    $cfg = P @($d, 'portable_config')
    Assert-Equal (Invoke-HikariMain -Action 'blocks' -Target @($cfg, (P @($d, 'other'))) -Yes $false) 2 'two folders'
    Assert-Equal (Invoke-HikariMain -Action 'blocks' -Target @($cfg) -Yes $false) 1 'hikari not installed there'
    # A ';' is part of the folder name here, not a separator.
    $semi = P @($d, 'mpv;old', 'portable_config')
    Set-TestFile (P @($semi, $script:RecordName)) "hikari_version=0.14.0`r`nanime4k=none`r`n"
    Assert-Equal (Invoke-HikariMain -Action 'blocks' -Target @($semi) -Yes $false) 0 'folder with ; in its name'
    Assert-True ((Get-TestText (P @($semi, 'input.conf'))).Contains('Alt+l  script-binding hikari_language/open-menu')) 'blocks written in the folder with ;'
    Remove-Item -LiteralPath (P @($d, 'mpv;old')) -Recurse -Force
    Assert-True (-not (Test-Path -LiteralPath $cfg)) 'nothing created'
    # What an earlier version left: its blocks, without the newer lines, and
    # the user's own lines around them.
    Set-TestFile (P @($cfg, $script:RecordName)) "hikari_version=0.14.0`r`nhikari_install=bundle`r`nanime4k=hikari`r`n"
    $record = Get-TestBytes (P @($cfg, $script:RecordName))
    Set-TestFile (P @($cfg, 'mpv.conf')) ("volume=80`r`n" + $BlockB + "`r`nosc=no`r`n" + $BlockE + "`r`n")
    Set-TestFile (P @($cfg, 'input.conf')) ("q quit-watch-later`r`n" + $BlockB + "`r`nAlt+p  script-binding hikari_palettes/open-menu`r`n" + $BlockE + "`r`n")
    Assert-Equal (Invoke-HikariMain -Action 'blocks' -Target @($cfg) -Yes $false) 0 'blocks written'
    $mpv = Get-TestText (P @($cfg, 'mpv.conf'))
    Assert-True ($mpv.StartsWith("volume=80`r`n" + $BlockB + "`r`n")) ('user line kept first: ' + $mpv)
    Assert-True ($mpv.Contains('include="~~/hikari-language.conf"' + "`r`n" + $BlockE)) ('new line in the mpv.conf block, CRLF kept: ' + $mpv)
    $inputText = Get-TestText (P @($cfg, 'input.conf'))
    Assert-True ($inputText.StartsWith("q quit-watch-later`r`n" + $BlockB + "`r`n")) ('user binding kept: ' + $inputText)
    Assert-True ($inputText.Contains("Alt+l  script-binding hikari_language/open-menu`r`n")) 'new key reaches input.conf'
    Assert-True ($inputText.Contains("Ctrl+1  script-message-to hikari_upscale set-mode a`r`n")) 'Anime4K keys, as the record says hikari installed it'
    Assert-Equal @([regex]::Matches($inputText, [regex]::Escape($BlockB))).Count 1 'one block'
    Assert-Equal ([Convert]::ToBase64String((Get-TestBytes (P @($cfg, $script:RecordName))))) ([Convert]::ToBase64String($record)) 'record untouched'
    Assert-Equal ([string]::Join(',', @(Get-ChildItem -LiteralPath $cfg -Force | ForEach-Object { $_.Name } | Sort-Object))) `
        ('hikari-installed.txt,hikari-language.conf,input.conf,mpv.conf') 'no other file, no backup'
    Assert-Equal @(Get-ChildItem -LiteralPath $d -Force).Count 1 'no backup folder next to it'
    $lang = P @($cfg, 'hikari-language.conf')
    Assert-Equal (Get-TestText $lang) (Get-HikariLanguageConfText 'en') 'language: the display language (no file yet)'
    # The copy of the hikari files (no choice in it), as the Windows installer ships it.
    Copy-Item -LiteralPath (P @($RepoRoot, 'portable_config', 'hikari-language.conf')) -Destination $lang -Force
    $savedProbe = $script:HikariUiCultureProbe
    try {
        $script:HikariUiCultureProbe = { 'es-ES' }
        Assert-Equal (Invoke-HikariMain -Action 'blocks' -Target @($cfg) -Yes $false) 0 'again'
        Assert-Equal (Get-TestText (P @($cfg, 'input.conf'))) $inputText 'idempotent'
        Assert-Equal (Get-TestText $lang) (Get-HikariLanguageConfText 'es-ES') 'language: no choice yet, the display language'
        # A choice of the user's is kept.
        $mine = (Get-HikariLanguageConfText 'fr') + "# mine`n"
        Set-TestFile $lang $mine
        Assert-Equal (Invoke-HikariMain -Action 'blocks' -Target @($cfg) -Yes $false) 0 'with a language chosen'
        Assert-Equal (Get-TestText $lang) $mine 'language: the user''s choice kept'
    }
    finally { $script:HikariUiCultureProbe = $savedProbe }
    # Without Anime4K installed by hikari, no Anime4K keys.
    Set-TestFile (P @($cfg, $script:RecordName)) "hikari_version=0.14.0`r`nanime4k=none`r`n"
    Set-TestFile (P @($cfg, 'input.conf')) "q quit-watch-later`r`n"
    Assert-Equal (Invoke-HikariMain -Action 'blocks' -Target @($cfg) -Yes $false) 0 'no Anime4K'
    Assert-True (-not (Get-TestText (P @($cfg, 'input.conf'))).Contains('Ctrl+1')) 'no Anime4K keys'
    # input.conf with a broken block: mpv.conf, already rewritten, is put back.
    Set-TestFile (P @($cfg, 'mpv.conf')) ("volume=80`r`n" + $BlockB + "`r`nosc=no`r`n" + $BlockE + "`r`n")
    $mpvBefore = Get-TestBytes (P @($cfg, 'mpv.conf'))
    Set-TestFile (P @($cfg, 'input.conf')) ($BlockB + "`r`nAlt+p x`r`n")
    $inputBefore = Get-TestBytes (P @($cfg, 'input.conf'))
    Remove-Item -LiteralPath $lang
    Assert-Equal (Invoke-HikariMain -Action 'blocks' -Target @($cfg) -Yes $false) 1 'broken input.conf'
    Assert-Equal ([Convert]::ToBase64String((Get-TestBytes (P @($cfg, 'mpv.conf'))))) ([Convert]::ToBase64String($mpvBefore)) 'mpv.conf put back'
    Assert-Equal ([Convert]::ToBase64String((Get-TestBytes (P @($cfg, 'input.conf'))))) ([Convert]::ToBase64String($inputBefore)) 'input.conf as it was'
    Assert-Equal (Get-TestText $lang) (Get-HikariLanguageConfText 'en') 'language written even so'
    # A file that was not there and got created is removed again.
    Remove-Item -LiteralPath (P @($cfg, 'mpv.conf'))
    Assert-Equal (Invoke-HikariMain -Action 'blocks' -Target @($cfg) -Yes $false) 1 'broken input.conf, no mpv.conf'
    Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'mpv.conf')))) 'mpv.conf not left behind'
}

Test-Case 'hikari-video.conf: copied when missing, kept, and what the user''s mpv.conf sets is turned off' {
    Assert-Equal (Get-HikariConfOption 'hwdec=no') 'hwdec' 'plain'
    Assert-Equal (Get-HikariConfOption "  --HWDEC = vaapi # mine") 'hwdec' 'dashes, case, blanks, comment'
    Assert-Equal (Get-HikariConfOption 'no-deband') 'deband' 'no- flag'
    Assert-Equal (Get-HikariConfOption 'deband') 'deband' 'flag alone'
    Assert-Equal (Get-HikariConfOption 'sub-file-paths-append=subs') 'sub-file-paths' 'list suffix'
    Assert-Equal (Get-HikariConfOption 'sub-file-paths-clr') 'sub-file-paths' 'list action alone'
    Assert-Equal (Get-HikariConfOption 'hwdec-append=vaapi') 'hwdec' 'append of a list option'
    Assert-Equal (Get-HikariConfOption 'deband-threshold=20') 'deband-threshold' 'not deband'
    Assert-Equal (Get-HikariConfOption '# hwdec=no') $null 'comment'
    Assert-Equal (Get-HikariConfOption '[anime]') $null 'profile header'
    Assert-Equal (Get-HikariConfOption '   ') $null 'blank'
    $prefix = $script:VideoOffPrefix
    $repoVideo = Get-TestText (P @($RepoRoot, 'portable_config', 'hikari-video.conf'))
    Assert-True (-not $repoVideo.Contains($prefix)) 'the shipped copy has nothing turned off'

    # Install: the copy, with what the user's mpv.conf sets at the top level turned off.
    $d = New-TestDir 'videoconf'
    $art = New-FakeArtifacts (P @($d, 'dl'))
    $cfg = P @($d, 'mpv')
    $video = P @($cfg, 'hikari-video.conf')
    $userConf = "hwdec=no`r`n--sub-file-paths=mine`r`n[anime]`r`ndeband=no`r`ndemuxer-mkv-subtitle-preroll=no`r`n[default]`r`nsub-auto=exact`r`n"
    Set-TestFile (P @($cfg, 'mpv.conf')) $userConf
    $cand = New-HikariCandidate -Env (New-FakeEnv $d) -Kind 'folder' -Exe '' -ConfigDir $cfg -Portable $false
    [void](Install-HikariTarget -Candidate $cand -Source $Source -Artifacts $art -Stamp '20261221-120000')
    $t = Get-TestText $video
    foreach ($line in @('hwdec=auto-safe', 'sub-auto=fuzzy')) {
        Assert-True ($t.Contains("`n" + $prefix + $line + "`n")) ('turned off: ' + $line)
    }
    foreach ($line in @('deband=yes', 'deband-threshold=32', 'deband-grain=16', 'demuxer-mkv-subtitle-preroll=yes', 'demuxer-mkv-subtitle-preroll-secs=2')) {
        Assert-True ($t.Contains("`n" + $line + "`n")) ('kept on (only set in a profile, or not at all): ' + $line)
    }
    # An append adds to the user's sub-file-paths: never turned off.
    foreach ($line in @('sub-file-paths-append=subs', 'sub-file-paths-append=subtitles')) {
        Assert-True ($t.Contains("`n" + $line + "`n")) ('append kept on: ' + $line)
    }
    Assert-Equal $t.Replace($prefix, '') $repoVideo 'only the prefix added, line breaks kept'
    $mpvAfter = Get-TestText (P @($cfg, 'mpv.conf'))
    Assert-True ($mpvAfter.StartsWith($userConf)) 'the user''s mpv.conf lines untouched'
    Assert-True ($mpvAfter.Contains('include="~~/hikari-video.conf"')) 'include in the block'
    Assert-True ($mpvAfter.IndexOf('include="~~/hikari-video.conf"') -gt $mpvAfter.IndexOf('sub-auto=exact')) 'the include comes after the user''s lines'

    # Update: the user's own changes kept; a line added to mpv.conf since is turned off too.
    $mine = $t.Replace("`ndeband-threshold=32`n", "`ndeband-threshold=20`n# mine`n")
    Set-TestFile $video $mine
    Set-TestFile (P @($cfg, 'mpv.conf')) ("deband-threshold=40`r`n" + $mpvAfter)
    [void](Install-HikariTarget -Candidate $cand -Source $Source -Artifacts $art -Stamp '20261221-120100')
    $t2 = Get-TestText $video
    Assert-Equal $t2 $mine.Replace("`ndeband-threshold=20`n", "`n" + $prefix + "deband-threshold=20`n") 'kept, with the new line of mpv.conf turned off'
    Update-HikariVideoConf -ConfigDir $cfg
    Assert-Equal (Get-TestText $video) $t2 'nothing turned off twice'

    # -Action blocks (the Windows installer, which copies the file when missing).
    Copy-Item -LiteralPath (P @($RepoRoot, 'portable_config', 'hikari-video.conf')) -Destination $video -Force
    Assert-Equal (Invoke-HikariMain -Action 'blocks' -Target @($cfg) -Yes $false) 0 'blocks'
    Assert-True ((Get-TestText $video).Contains("`n" + $prefix + "hwdec=auto-safe`n")) 'blocks: hwdec turned off'
    # Invoke-HikariMain took -Yes $false for the rest of the run: without
    # questions again, as Test-Case starts (the uninstall below would ask).
    $script:NonInteractive = $true

    # The user no longer sets hwdec: on again (only hikari's prefix goes).
    Set-TestFile (P @($cfg, 'mpv.conf')) ("volume=50`r`n" + $BlockB + "`r`n" + $BlockE + "`r`n")
    $before = Get-TestText $video
    Set-TestFile $video ($before + "# hwdec=no`n")
    Update-HikariVideoConf -ConfigDir $cfg
    $t3 = Get-TestText $video
    Assert-True ($t3.Contains("`nhwdec=auto-safe`n")) 'turned back on'
    Assert-True (-not $t3.Contains($prefix)) 'no prefix left'
    Assert-True ($t3.EndsWith("`n# hwdec=no`n")) 'a # of the user''s stays'
    Assert-Equal @(Get-ChildItem -LiteralPath $cfg -Force -Filter '*.hikari-tmp.*').Count 0 'no temporary file left'
    # mpv.conf with a BOM: its first line counts, as mpv reads it.
    [System.IO.File]::WriteAllBytes((P @($cfg, 'mpv.conf')), ([byte[]](0xEF, 0xBB, 0xBF) + [System.Text.Encoding]::UTF8.GetBytes("hwdec=no`r`n")))
    Update-HikariVideoConf -ConfigDir $cfg
    Assert-True ((Get-TestText $video).Contains("`n" + $prefix + "hwdec=auto-safe`n")) 'BOM line of mpv.conf counts'

    # CRLF and a BOM kept; a missing file is not created.
    [System.IO.File]::WriteAllBytes($video, ([byte[]](0xEF, 0xBB, 0xBF) + [System.Text.Encoding]::UTF8.GetBytes("# x`r`nhwdec=auto-safe`r`ndeband=yes")))
    Update-HikariVideoConf -ConfigDir $cfg
    Assert-True (Test-HasBom $video) 'BOM kept'
    Assert-Equal (Get-TestText $video) ("# x`r`n" + $prefix + "hwdec=auto-safe`r`ndeband=yes") 'CRLF and no final line break kept'
    Remove-Item -LiteralPath $video
    Update-HikariVideoConf -ConfigDir $cfg
    Assert-True (-not (Test-Path -LiteralPath $video)) 'not created by Update-HikariVideoConf'

    # Uninstall with the default answers keeps it, like the other choices.
    [void](Install-HikariTarget -Candidate $cand -Source $Source -Artifacts $art -Stamp '20261221-120200')
    Assert-True (Test-Path -LiteralPath $video -PathType Leaf) 'copied again when missing'
    [void](Uninstall-HikariTarget -Candidate $cand -Stamp '20261221-120300')
    Assert-True (Test-Path -LiteralPath $video -PathType Leaf) 'kept on uninstall by default'
    Assert-True (-not (Get-TestText (P @($cfg, 'mpv.conf'))).Contains('hikari-video.conf')) 'include gone with the block'
}

Test-Case 'interactive: menu, no player found, typed folder, then uninstall from the list' {
    Reset-Fake
    $d = New-TestDir 'interactive'
    [void](New-FakeArtifacts (P @($d, 'dl')))
    $script:FakeEnvBase = P @($d, 'machine')
    $cfg = P @($d, 'Mis cosas', 'mpv config')
    New-Item -ItemType Directory -Path (P @($d, 'Mis cosas')) | Out-Null
    $script:Answers = New-Object System.Collections.Generic.Queue[string]
    # The last two answers take the defaults for the interface (uosc) and for
    # Anime4K (install it).
    foreach ($a in @('9', '1', '2', $cfg, '', '')) { $script:Answers.Enqueue($a) }
    function New-HikariEnvironment { return (New-FakeEnv $script:FakeEnvBase) }
    function Read-HikariLine { param([string]$Prompt) return $script:Answers.Dequeue() }
    $script:NonInteractive = $false
    try {
        $code = Invoke-HikariMain -Action '' -Target @() -Yes $false
        Assert-Equal $code 0 'install exit code'
        Assert-True (Test-Path -LiteralPath (P @($cfg, 'scripts', 'hikari-skip.lua'))) 'installed in typed folder'
        Assert-Equal $script:Answers.Count 0 'all answers used'
        # Uninstall: the folder is not detected (no player), so pick "other folder".
        foreach ($a in @('2', 'o', $cfg, '', '', '')) { $script:Answers.Enqueue($a) }
        $code = Invoke-HikariMain -Action '' -Target @() -Yes $false
        Assert-Equal $code 0 'uninstall exit code'
        Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'scripts', 'hikari-skip.lua')))) 'uninstalled'
        Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'scripts', 'uosc')))) 'uosc removed by default'
        # Detected player: pick it by number, then exit from the menu.
        Set-TestFile (P @($script:FakeEnvBase, 'Local', 'Programs', 'mpv.net', 'mpvnet.exe'))
        foreach ($a in @('1', '1', '', '')) { $script:Answers.Enqueue($a) }
        $code = Invoke-HikariMain -Action '' -Target @() -Yes $false
        Assert-Equal $code 0 'install by number'
        $net = P @($script:FakeEnvBase, 'Roaming', 'mpv.net')
        Assert-True ((Get-TestText (P @($net, 'script-opts', 'thumbfast.conf'))).Contains('mpv_path=')) 'mpv.net gets mpv_path'
        foreach ($a in @('0')) { $script:Answers.Enqueue($a) }
        Assert-Equal (Invoke-HikariMain -Action '' -Target @() -Yes $false) 0 'exit from menu'
    }
    finally {
        Remove-Item Function:\New-HikariEnvironment
        Remove-Item Function:\Read-HikariLine
        $script:NonInteractive = $true
    }
}

# ---------------------------------------------------------------------------
# Review fixes
# ---------------------------------------------------------------------------

$IsWin = ([System.IO.Path]::DirectorySeparatorChar -eq '\')

# Fake winget: prints to stdout like the real one, records its arguments and,
# when $Install, drops a mpvnet.exe where mpv.net would be.
function New-FakeWinget {
    param([string]$Dir, [string]$ExeDir, [int]$Code, [bool]$Install)
    New-Item -ItemType Directory -Path $Dir -Force | Out-Null
    $argsFile = P @($Dir, 'args.txt')
    if ($IsWin) {
        $path = P @($Dir, 'winget.cmd')
        $body = "@echo off`r`necho Found mpv.net [mpv.net]`r`necho Successfully installed`r`necho %* > `"$argsFile`"`r`n"
        if ($Install) { $body += "mkdir `"$ExeDir`" 2>nul`r`ntype nul > `"$ExeDir\mpvnet.exe`"`r`n" }
        $body += "exit /b $Code`r`n"
    }
    else {
        $path = P @($Dir, 'winget')
        $body = "#!/bin/sh`necho 'Found mpv.net [mpv.net]'`necho 'Successfully installed'`necho `"`$*`" > '$argsFile'`n"
        if ($Install) { $body += "mkdir -p '$ExeDir'`n: > '$ExeDir/mpvnet.exe'`n" }
        $body += "exit $Code`n"
    }
    [System.IO.File]::WriteAllText($path, $body)
    if (-not $IsWin) { & chmod +x $path }
    return $path
}

Test-Case 'winget output never ends up as a target (it used to crash with StrictMode)' {
    Reset-Fake
    $d = New-TestDir 'winget'
    $base = P @($d, 'machine')
    $e = New-FakeEnv $base
    $exeDir = P @($base, 'Local', 'Programs', 'mpv.net')
    $script:FakeCommands['winget'] = New-FakeWinget -Dir (P @($d, 'bin')) -ExeDir $exeDir -Code 0 -Install $true
    $script:Answers = New-Object System.Collections.Generic.Queue[string]
    foreach ($a in @('1', '')) { $script:Answers.Enqueue($a) }
    function Read-HikariLine { param([string]$Prompt) return $script:Answers.Dequeue() }
    $script:FakeEnvBase = $base
    function New-HikariEnvironment { return (New-FakeEnv $script:FakeEnvBase) }
    $script:NonInteractive = $false
    try {
        $r = @(Invoke-HikariNoPlayerMenu -Env $e)
        Assert-Equal $r.Count 1 'only the detected player comes back'
        Assert-Equal $r[0].Kind 'mpv.net' 'kind'
        Assert-True ($null -ne $r[0].PSObject.Properties['Writable']) 'a real candidate'
        $argsSeen = (Get-TestText (P @($d, 'bin', 'args.txt'))).Trim()
        Assert-True ($argsSeen.Contains('--id mpv.net -e --accept-source-agreements --accept-package-agreements')) ('winget args: ' + $argsSeen)
        # Whole flow: menu -> install -> winget -> install into %APPDATA%\mpv.net.
        Remove-Item -LiteralPath $exeDir -Recurse -Force
        [void](New-FakeArtifacts (P @($d, 'dl')))
        foreach ($a in @('1', '1', '', '', '')) { $script:Answers.Enqueue($a) }
        $code = Invoke-HikariMain -Action '' -Target @() -Yes $false
        Assert-Equal $code 0 'exit code'
        Assert-True (Test-Path -LiteralPath (P @($base, 'Roaming', 'mpv.net', 'scripts', 'hikari-skip.lua'))) 'installed for mpv.net'
        # winget failing: reported, then back to the menu.
        Remove-Item -LiteralPath $exeDir -Recurse -Force
        Remove-Item -LiteralPath (P @($base, 'Roaming')) -Recurse -Force
        $script:FakeCommands['winget'] = New-FakeWinget -Dir (P @($d, 'bin2')) -ExeDir $exeDir -Code 3 -Install $false
        $script:HikariWarnings.Clear()
        foreach ($a in @('1', '', '0')) { $script:Answers.Enqueue($a) }
        $r = @(Invoke-HikariNoPlayerMenu -Env $e)
        Assert-Equal $r.Count 0 'nothing chosen'
        Assert-True (@($script:HikariWarnings | Where-Object { $_ -like '*code 3*' }).Count -eq 1) 'exit code reported'
        Assert-Equal $script:Answers.Count 0 'all answers used'
    }
    finally {
        Remove-Item Function:\Read-HikariLine
        Remove-Item Function:\New-HikariEnvironment
        $script:NonInteractive = $true
        Reset-Fake
    }
}

Test-Case 'uninstall finishes when hikari-originales was deleted by hand' {
    $d = New-TestDir 'no-originals'
    [void](New-FakeArtifacts (P @($d, 'dl')))
    $cfg = P @($d, 'mpv')
    Set-TestFile (P @($cfg, 'script-opts', 'uosc.conf')) "timeline_style=line`n"
    Set-TestFile (P @($cfg, 'mpv.conf')) "volume=50`n"
    Assert-Equal (Invoke-HikariMain -Action 'install' -Target @($cfg) -Yes $true) 0 'install'
    Assert-True (Test-Path -LiteralPath (P @($cfg, 'hikari-originales', 'script-opts', 'uosc.conf'))) 'original kept on install'
    Remove-Item -LiteralPath (P @($cfg, 'hikari-originales')) -Recurse -Force
    Assert-Equal (Invoke-HikariMain -Action 'uninstall' -Target @($cfg) -Yes $true) 0 'uninstall exit code'
    Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'hikari-installed.txt')))) 'record gone'
    Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'scripts')))) 'scripts (created by hikari, now empty) gone'
    Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'fonts')))) 'fonts (created by hikari, now empty) gone'
    Assert-Equal @(Get-ChildItem -LiteralPath (P @($cfg, 'script-opts')) -Filter 'hikari-*').Count 0 'hikari options gone'
    Assert-True (Test-Path -LiteralPath (P @($cfg, 'script-opts', 'uosc.conf'))) 'uosc.conf left (the earlier one is in the backup)'
    $left = @(Get-ChildItem -LiteralPath $cfg -Recurse -Force -File | ForEach-Object { Get-HikariRelativePath -Path $_.FullName -Root $cfg } | Sort-Object)
    Assert-Equal ([string]::Join(',', $left)) 'hikari-language.conf,hikari-palette.conf,hikari-subs.conf,hikari-upscale.conf,hikari-video.conf,mpv.conf,script-opts/uosc.conf' 'only the user files and the saved choices are left'
    Assert-Equal (Get-TestText (P @($cfg, 'mpv.conf'))) "volume=50`n" 'mpv.conf as before'
    Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'input.conf')))) 'input.conf created by hikari removed'
}

Test-Case 'end of input (stdin closed) is taken as Exit, never as a loop' {
    Reset-Fake
    $d = New-TestDir 'eof'
    $script:FakeEnvBase = P @($d, 'machine')
    Set-TestFile (P @($script:FakeEnvBase, 'Local', 'Programs', 'mpv.net', 'mpvnet.exe'))
    $script:ReadCalls = 0
    function New-HikariEnvironment { return (New-FakeEnv $script:FakeEnvBase) }
    function Read-HikariLine { param([string]$Prompt) $script:ReadCalls++; if ($script:ReadCalls -gt 20) { throw 'endless loop' } return $null }
    $script:NonInteractive = $false
    try {
        Assert-Equal (Invoke-HikariMain -Action '' -Target @() -Yes $false) 0 'main menu'
        Assert-Equal (Invoke-HikariMain -Action 'install' -Target @() -Yes $false) 0 'target list'
        Assert-Equal (Invoke-HikariMain -Action 'uninstall' -Target @() -Yes $false) 0 'uninstall list (nothing installed)'
        Remove-Item -LiteralPath (P @($script:FakeEnvBase, 'Local')) -Recurse -Force
        Assert-Equal (Invoke-HikariMain -Action 'install' -Target @() -Yes $false) 0 'no-player menu'
        Assert-True ($script:ReadCalls -le 4) ('reads: ' + $script:ReadCalls)
        Assert-True (-not (Test-Path -LiteralPath (P @($script:FakeEnvBase, 'Roaming', 'mpv.net')))) 'nothing installed'
    }
    finally {
        Remove-Item Function:\New-HikariEnvironment
        Remove-Item Function:\Read-HikariLine
        $script:NonInteractive = $true
    }
}

Test-Case 'typed paths: %VARS%, quotes and relative paths from the PowerShell location' {
    $d = New-TestDir 'typed'
    $env:HIKARI_TEST_DIR = $d
    $sep = [string][System.IO.Path]::DirectorySeparatorChar
    try {
        Assert-Equal (ConvertTo-HikariTypedPath ('%HIKARI_TEST_DIR%' + $sep + 'mpv')) (P @($d, 'mpv')) 'env var expanded'
        Assert-Equal (ConvertTo-HikariTypedPath ('  "' + $d + $sep + 'a b' + $sep + '"  ')) (P @($d, 'a b')) 'quotes and trailing separator'
        $sub = New-TestDir (P @('typed', 'here'))
        Push-Location -LiteralPath $sub
        try {
            Assert-Equal (ConvertTo-HikariTypedPath 'mpv') (P @($sub, 'mpv')) 'relative to the PowerShell location'
            Assert-Equal (ConvertTo-HikariTypedPath ('..' + $sep + 'other')) (P @($d, 'other')) 'dot-dot'
            Assert-True ([System.IO.Directory]::GetCurrentDirectory() -ne $sub) 'process folder differs (the case that matters)'
        }
        finally { Pop-Location }
        Assert-Throws { ConvertTo-HikariTypedPath '   ' } '*not a valid*' 'empty'
        Assert-Throws { ConvertTo-HikariTypedPath 'Env:\PATH' } '*not a valid*' 'other provider'
    }
    finally { Remove-Item Env:\HIKARI_TEST_DIR }
}

Test-Case 'typed folder holding the player: its portable_config, or the user folder it reads' {
    Reset-Fake
    $base = New-TestDir 'typed-exe'
    $e = New-FakeEnv $base
    $aj = P @($base, 'Apps', 'mpv-AnimeJaNai')
    Set-TestFile (P @($aj, 'mpvnet.exe'))
    New-Item -ItemType Directory -Path (P @($aj, 'portable_config')) | Out-Null
    $c = Resolve-HikariManualTarget -Env $e -Path $aj -Candidates @()
    Assert-Equal $c.ConfigDir (P @($aj, 'portable_config')) 'portable_config used'
    Assert-Equal $c.Kind 'AnimeJaNai' 'kind'
    Assert-Equal $c.Exe (P @($aj, 'mpvnet.exe')) 'exe kept for mpv_path'
    Assert-True (@($script:HikariWarnings | Where-Object { $_ -like '*not its config folder*' }).Count -eq 1) 'warned'
    $mpvDir = P @($base, 'Apps', 'mpv')
    Set-TestFile (P @($mpvDir, 'mpv.exe'))
    $c = Resolve-HikariManualTarget -Env $e -Path $mpvDir -Candidates @()
    Assert-Equal $c.ConfigDir (Get-HikariFullPath (P @($base, 'Roaming', 'mpv'))) 'user folder offered (yes by default)'
    Assert-Equal $c.Kind 'mpv' 'mpv kind'
    $script:NonInteractive = $false
    function Read-HikariLine { param([string]$Prompt) return 'n' }
    try { Assert-Equal (Resolve-HikariManualTarget -Env $e -Path $mpvDir -Candidates @()) $null 'declined: nothing' }
    finally { Remove-Item Function:\Read-HikariLine; $script:NonInteractive = $true }
}

Test-Case 'MPV_HOME wins over portable_config for mpv, not for mpv.net' {
    Reset-Fake
    $base = New-TestDir 'mpv-home'
    $e = New-FakeEnv $base
    $e.MpvHome = P @($base, 'Home')
    Set-TestFile (P @($base, 'Program Files', 'mpv', 'mpv.exe'))
    New-Item -ItemType Directory -Path (P @($base, 'Program Files', 'mpv', 'portable_config')) | Out-Null
    Set-TestFile (P @($base, 'Local', 'Programs', 'mpv.net', 'mpvnet.exe'))
    New-Item -ItemType Directory -Path (P @($base, 'Local', 'Programs', 'mpv.net', 'portable_config')) | Out-Null
    $found = @(Find-HikariPlayers -Env $e)
    $mpv = @($found | Where-Object { $_.Kind -eq 'mpv' })[0]
    $net = @($found | Where-Object { $_.Kind -eq 'mpv.net' })[0]
    Assert-Equal $mpv.ConfigDir (Get-HikariFullPath $e.MpvHome) 'mpv reads MPV_HOME'
    Assert-True (-not $mpv.Portable) 'not portable'
    Assert-Equal $net.ConfigDir (Get-HikariFullPath (P @($base, 'Local', 'Programs', 'mpv.net', 'portable_config'))) 'mpv.net keeps portable_config'
    [void](Resolve-HikariManualTarget -Env $e -Path (P @($base, 'Program Files', 'mpv', 'portable_config')) -Candidates @())
    Assert-True (@($script:HikariWarnings | Where-Object { $_ -like '*MPV_HOME*' }).Count -eq 1) 'typed portable_config: MPV_HOME note'
}

Test-Case 'refused targets: drive root, user profile, and folders that are not mpv' {
    Reset-Fake
    $d = New-TestDir 'refused'
    $e = New-FakeEnv $d
    $root = [System.IO.Path]::GetPathRoot($d)
    Assert-True (Test-HikariForbiddenTarget -Env $e -Path $root) 'drive root'
    Assert-True (Test-HikariForbiddenTarget -Env $e -Path ($e.UserProfile + [System.IO.Path]::DirectorySeparatorChar)) 'user profile'
    Assert-True (-not (Test-HikariForbiddenTarget -Env $e -Path (P @($e.UserProfile, 'mpv')))) 'folder inside the profile'
    $docs = P @($d, 'Documents')
    Set-TestFile (P @($docs, 'tax.pdf')) 'pdf'
    $cand = New-HikariCandidate -Env $e -Kind 'folder' -Exe '' -ConfigDir $docs -Portable $false
    Assert-True (-not (Test-HikariLooksLikeMpvConfig -Env $e -Candidate $cand)) 'no sign of mpv'
    $c2 = New-HikariCandidate -Env $e -Kind 'folder' -Exe '' -ConfigDir (P @($d, 'new')) -Portable $false
    Assert-True (Test-HikariLooksLikeMpvConfig -Env $e -Candidate $c2) 'missing folder is fine'
    $withConf = P @($d, 'withconf')
    Set-TestFile (P @($withConf, 'mpv.conf')) 'x'
    Assert-True (Test-HikariLooksLikeMpvConfig -Env $e -Candidate (New-HikariCandidate -Env $e -Kind 'folder' -Exe '' -ConfigDir $withConf -Portable $false)) 'mpv.conf'
    $langOnly = P @($d, 'langonly')
    Set-TestFile (P @($langOnly, 'hikari-language.conf')) 'x'
    Assert-True (Test-HikariLooksLikeMpvConfig -Env $e -Candidate (New-HikariCandidate -Env $e -Kind 'folder' -Exe '' -ConfigDir $langOnly -Portable $false)) 'hikari-language.conf'
    $beside = P @($d, 'player', 'cfg')
    Set-TestFile (P @($beside, 'notes.txt'))
    Set-TestFile (P @($d, 'player', 'mpv.exe'))
    Assert-True (Test-HikariLooksLikeMpvConfig -Env $e -Candidate (New-HikariCandidate -Env $e -Kind 'folder' -Exe '' -ConfigDir $beside -Portable $false)) 'mpv.exe next to it'

    [void](New-FakeArtifacts (P @($d, 'dl')))
    $script:FakeEnvBase = $d
    function New-HikariEnvironment { return (New-FakeEnv $script:FakeEnvBase) }
    # Enter (the default, uosc) for the Interface question, $script:Reply to the rest.
    function Read-HikariLine { param([string]$Prompt) if ($Prompt -like 'Choose an option (Enter: *') { return '' } return $script:Reply }
    try {
        Assert-Equal (Invoke-HikariMain -Action 'install' -Target @($docs) -Yes $true) 2 '-Yes refuses a non-mpv folder'
        Assert-Equal (Invoke-HikariMain -Action 'install' -Target @($e.UserProfile) -Yes $true) 2 '-Yes refuses the profile'
        Assert-Equal (Invoke-HikariMain -Action 'uninstall' -Target @($root) -Yes $true) 2 '-Yes refuses a drive root'
        Assert-Equal @(Get-ChildItem -LiteralPath $docs -Force).Count 1 'nothing written'
        Assert-Equal @(Get-ChildItem -LiteralPath $d -Filter 'Documents-respaldo*').Count 0 'no backup made'
        $script:NonInteractive = $false
        $script:Reply = 'n'
        Assert-Equal (Invoke-HikariMain -Action 'install' -Target @($docs) -Yes $false) 0 'interactive no: cancelled'
        Assert-True (-not (Test-Path -LiteralPath (P @($docs, 'scripts')))) 'still nothing written'
        $script:Reply = 'y'
        Assert-Equal (Invoke-HikariMain -Action 'install' -Target @($docs) -Yes $false) 0 'interactive yes: installed'
        Assert-True (Test-Path -LiteralPath (P @($docs, 'scripts', 'hikari-skip.lua'))) 'installed after confirming'
    }
    finally {
        Remove-Item Function:\New-HikariEnvironment
        Remove-Item Function:\Read-HikariLine
        $script:NonInteractive = $true
    }
}

Test-Case 'administrator: warned and asked; with -Yes only Program Files or ProgramData' {
    $d = New-TestDir 'admin'
    $e = New-FakeEnv $d
    $user = [pscustomobject]@{ ConfigDir = (P @($d, 'Roaming', 'mpv')) }
    $pf = [pscustomobject]@{ ConfigDir = (P @($d, 'Program Files', 'mpv', 'portable_config')) }
    Assert-True (Confirm-HikariElevation -Env $e -Targets @($user)) 'not admin: go on'
    Assert-Equal $script:HikariWarnings.Count 0 'no warning'
    $e.IsAdmin = $true
    Assert-True (-not (Confirm-HikariElevation -Env $e -Targets @($user))) '-Yes refuses a user folder'
    Assert-True (-not (Confirm-HikariElevation -Env $e -Targets @($pf, $user))) '-Yes refuses a mix'
    Assert-True (Confirm-HikariElevation -Env $e -Targets @($pf)) '-Yes allows Program Files'
    $script:NonInteractive = $false
    $script:Reply = ''
    function Read-HikariLine { param([string]$Prompt) return $script:Reply }
    try {
        Assert-True (-not (Confirm-HikariElevation -Env $e -Targets @($user))) 'interactive: no by default'
        $script:Reply = 's'
        Assert-True (Confirm-HikariElevation -Env $e -Targets @($user)) 'interactive: yes'
    }
    finally { Remove-Item Function:\Read-HikariLine; $script:NonInteractive = $true }
    [void](New-FakeArtifacts (P @($d, 'dl')))
    $script:FakeEnvBase = $d
    function New-HikariEnvironment { $x = New-FakeEnv $script:FakeEnvBase; $x.IsAdmin = $true; return $x }
    try {
        Assert-Equal (Invoke-HikariMain -Action 'install' -Target @($user.ConfigDir) -Yes $true) 2 'main: refused'
        Assert-True (-not (Test-Path -LiteralPath $user.ConfigDir)) 'nothing created'
    }
    finally { Remove-Item Function:\New-HikariEnvironment; $script:HikariElevated = $false }
}

Test-Case 'administrator: no delete or move through a link inside the config folder' {
    $d = New-TestDir 'admin-links'
    $cfg = P @($d, 'cfg')
    $outside = P @($d, 'outside')
    Set-TestFile (P @($outside, 'uosc', 'main.lua')) 'precious'
    Set-TestFile (P @($outside, 'modernz.lua')) 'precious'
    New-Item -ItemType Directory -Path $cfg | Out-Null
    try { New-Item -ItemType SymbolicLink -Path (P @($cfg, 'scripts')) -Target $outside | Out-Null }
    catch { Write-Host '     (symlinks not available, skipped)'; return }
    $script:HikariElevated = $true
    try {
        Assert-Throws { Remove-HikariItem -Path (P @($cfg, 'scripts', 'uosc')) -Root $cfg } '*is a link*' 'delete through link'
        Assert-Throws { Move-HikariToDisabled -Path (P @($cfg, 'scripts', 'modernz.lua')) -ConfigDir $cfg -Stamp 's' } '*is a link*' 'move through link'
        Assert-True (Test-Path -LiteralPath (P @($outside, 'uosc', 'main.lua'))) 'target intact'
        Assert-True (Test-Path -LiteralPath (P @($outside, 'modernz.lua'))) 'file not moved'
        Remove-HikariItem -Path (P @($cfg, 'scripts')) -Root $cfg
        Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'scripts')))) 'the link itself can go'
        Assert-True (Test-Path -LiteralPath (P @($outside, 'uosc', 'main.lua'))) 'its target stays'
    }
    finally { $script:HikariElevated = $false }
}

Test-Case 'record paths: only clean relative paths are accepted' {
    foreach ($ok in @('scripts/modernz.lua', 'scripts-desactivados/script-opts/modernz.conf', 'fonts/modernz-icons.ttf', 'scripts/hikari-skip.lua')) {
        Assert-True (Test-HikariRecordPath $ok) ('accepted ' + $ok)
    }
    foreach ($bad in @('', '../x', '../../x', 'scripts/../../x', 'C:/Windows/x', 'C:\Windows\x', 'scripts/hikari-..\..\..\x.lua',
            '/etc/passwd', '//server/share/x', 'scripts//x', './x', 'scripts/./x', '...', 'scripts/.../x', 'scripts/x.', 'scripts/x ',
            'a|b', 'scripts/x:stream', "scripts/x`ty")) {
        Assert-True (-not (Test-HikariRecordPath $bad)) ('rejected ' + $bad)
    }
}

Test-Case 'hostile hikari-installed.txt never touches anything outside the folder' {
    $d = New-TestDir 'hostile'
    $art = New-FakeArtifacts (P @($d, 'dl'))
    $top = P @($d, 'top')
    $cfg = P @($top, 'mid', 'cfg')
    New-Item -ItemType Directory -Path $cfg -Force | Out-Null
    $sentinels = @((P @($top, 'x')), (P @($top, 'evil')), (P @($top, 'x.lua')), (P @($top, 'mid', 'x')), (P @($top, 'mid', 'x.lua')), (P @($top, 'mid', 'outside.lua')))
    foreach ($s in $sentinels) { Set-TestFile $s 'keep' }
    $cand = New-HikariCandidate -Env (New-FakeEnv $d) -Kind 'mpv' -Exe '' -ConfigDir $cfg -Portable $false
    [void](Install-HikariTarget -Candidate $cand -Source $Source -Artifacts $art -Stamp '20261005-160000')
    Set-TestFile (P @($cfg, 'scripts-desactivados', 'a.lua')) '-- set aside'
    $hostile = @(
        'disabled=../../x|scripts/a.lua',
        'disabled=scripts-desactivados/a.lua|../../evil',
        'disabled=scripts-desactivados/a.lua|../../../dropped.lua',
        'disabled=C:/Windows/x|scripts/b.lua',
        'disabled=C:\Windows\x|scripts/b.lua',
        'disabled=/etc/hostname|scripts/c.lua',
        'disabled=scripts-desactivados/a.lua|..\..\evil2',
        'disabled=.../x|scripts/d.lua',
        'disabled=scripts-desactivados/a.lua',
        'disabled=a|b|c',
        'file=scripts/hikari-..\..\..\x.lua',
        'file=scripts/hikari-../../../x.lua',
        'file=../outside.lua',
        'file=script-opts/hikari-..\..\x.conf'
    )
    $recPath = P @($cfg, 'hikari-installed.txt')
    Set-TestFile $recPath ((Get-TestText $recPath) + [string]::Join("`r`n", $hostile) + "`r`n")
    $rec = Read-HikariRecord $cfg
    Assert-Equal @($rec.Disabled).Count 0 'no hostile disabled entry kept'
    foreach ($f in $rec.Files) { Assert-True (Test-HikariRecordPath $f) ('file entry ' + $f) }
    Assert-Equal @($script:HikariWarnings | Where-Object { $_ -like '*invalid entry*' }).Count $hostile.Count 'each one reported'
    $before = @(Get-ChildItem -LiteralPath $top -Recurse -Force | Where-Object { $_.FullName -notlike ((Get-HikariFullPath $cfg) + '*') } | ForEach-Object { $_.FullName } | Sort-Object)

    # Update and uninstall with that record.
    [void](Install-HikariTarget -Candidate $cand -Source $Source -Artifacts $art -Stamp '20261005-160100')
    Set-TestFile $recPath ((Get-TestText $recPath) + [string]::Join("`r`n", $hostile) + "`r`n")
    [void](Uninstall-HikariTarget -Candidate $cand -Stamp '20261005-160200')

    foreach ($s in $sentinels) { Assert-Equal (Get-TestText $s) 'keep' ('sentinel ' + $s) }
    $after = @(Get-ChildItem -LiteralPath $top -Recurse -Force | Where-Object { $_.FullName -notlike ((Get-HikariFullPath $cfg) + '*') } | ForEach-Object { $_.FullName } | Sort-Object)
    Assert-Equal ([string]::Join('|', $after)) ([string]::Join('|', $before)) 'nothing created or removed outside the folder (backups aside)'
    Assert-True (Test-Path -LiteralPath (P @($cfg, 'scripts-desactivados', 'a.lua'))) 'set-aside file stays inside'
    Assert-True (-not (Test-Path -LiteralPath $recPath)) 'uninstall finished'

    # The same entries through the restore loop directly (as if the reader had
    # let them through): every one is refused.
    $script:HikariWarnings.Clear()
    $pairs = @('../../x|scripts/a.lua', 'scripts-desactivados/a.lua|../../evil', 'C:/Windows/x|scripts/b.lua', 'scripts-desactivados/a.lua|..\..\evil2')
    foreach ($entry in $pairs) {
        $pair = $entry -split '\|'
        Assert-True (-not ((Test-HikariRecordPath $pair[0]) -and (Test-HikariRecordPath $pair[1]))) ('refused ' + $entry)
    }
}

# ---------------------------------------------------------------------------
# Keyboard menus
# ---------------------------------------------------------------------------

$Ptr = [string][char]0x203A
$script:Keys = New-Object System.Collections.Generic.Queue[string]
$script:Frames = New-Object System.Collections.Generic.List[string]
$script:ConsoleLog = New-Object System.Collections.Generic.List[string]
# Keys pressed before a menu opened: read first, unless the menu throws them away.
$script:Pending = New-Object System.Collections.Generic.Queue[string]
$RealKeyFlush = $script:HikariKeyFlush
$RealKeyReader = $script:HikariKeyReader
$RealRenderer = $script:HikariMenuRenderer
$RealConsoleEnter = $script:HikariConsoleEnter
$RealConsoleExit = $script:HikariConsoleExit

function ConvertTo-FrameText {
    param([object[]]$Lines)
    $out = @()
    foreach ($line in $Lines) { $out += [string]::Join('', @(@($line) | ForEach-Object { $_.Text })) }
    return [string]::Join("`n", $out)
}

# Keys come from a queue, frames are kept as text, the console is not touched.
function Use-FakeConsole {
    param([string[]]$Keys = @())
    $script:Keys.Clear()
    foreach ($k in $Keys) { $script:Keys.Enqueue($k) }
    $script:Frames.Clear()
    $script:ConsoleLog.Clear()
    $script:Pending.Clear()
    $script:HikariKeyReader = {
        if ($script:Pending.Count -gt 0) { return $script:Pending.Dequeue() }
        if ($script:Keys.Count -eq 0) { throw 'no more keys' }
        return $script:Keys.Dequeue()
    }
    $script:HikariKeyFlush = { $script:Pending.Clear() }
    $script:HikariMenuRenderer = { param([object[]]$Lines, [int]$Previous) $script:Frames.Add((ConvertTo-FrameText $Lines)); return @($Lines).Count }
    $script:HikariConsoleEnter = { $script:ConsoleLog.Add('enter'); return @{ Fake = $true } }
    $script:HikariConsoleExit = { param($State) $script:ConsoleLog.Add('exit') }
    $script:HikariMenu = $true
    $script:HikariMenuWidth = 80
    $script:HikariMenuHeight = 50
    $script:NonInteractive = $false
}

function Reset-FakeConsole {
    $script:HikariKeyReader = $RealKeyReader
    $script:HikariKeyFlush = $RealKeyFlush
    $script:HikariMenuRenderer = $RealRenderer
    $script:HikariConsoleEnter = $RealConsoleEnter
    $script:HikariConsoleExit = $RealConsoleExit
    $script:HikariConsoleProbe = { $false }
    $script:HikariMenu = $false
    $script:HikariMenuWidth = 0
    $script:HikariMenuHeight = 0
    $script:NonInteractive = $true
}

function Get-LastFrame { return $script:Frames[$script:Frames.Count - 1] }

function New-TestItems {
    param([string[]]$Labels)
    return @($Labels | ForEach-Object { New-HikariMenuItem -Label $_ })
}

Test-Case 'menu: single choice moves, wraps around at both ends and chooses with Enter' {
    Use-FakeConsole @('DownArrow', 'DownArrow', 'DownArrow', 'UpArrow', 'Enter')
    try {
        $m = Invoke-HikariListMenu -Items (New-TestItems @('Alpha', 'Beta', 'Gamma'))
        Assert-True (-not $m.Cancelled) 'not cancelled'
        Assert-Equal $m.Index 2 'Down x3 wraps to Alpha, Up wraps to Gamma'
        Assert-True ($script:Frames[0].StartsWith($Ptr + ' Alpha' + "`n" + '  Beta')) ('first frame: ' + $script:Frames[0])
        Assert-True ($script:Frames[0].Contains('Enter to choose')) 'help line'
        Assert-True ($script:Frames[3].Contains($Ptr + ' Alpha')) 'wrapped to the first entry'
        Assert-Equal (Get-LastFrame) ($Ptr + ' Gamma') 'only the choice is left on screen'
        Assert-Equal ([string]::Join(',', $script:ConsoleLog)) 'enter,exit' 'console set up and restored'
        Assert-Equal $script:Keys.Count 0 'all keys used'
    }
    finally { Reset-FakeConsole }
}

Test-Case 'menu: disabled entries are skipped, Home/End, Esc and Ctrl+C cancel and clear the menu' {
    $items = @((New-HikariMenuItem -Label 'Alpha' -Disabled $true), (New-HikariMenuItem -Label 'Beta'), (New-HikariMenuItem -Label 'Gamma' -Disabled $true), (New-HikariMenuItem -Label 'Delta'))
    Use-FakeConsole @('DownArrow', 'Enter')
    try {
        Assert-Equal (Invoke-HikariListMenu -Items $items).Index 3 'starts on Beta, Gamma skipped'
        Use-FakeConsole @('End', 'Home', 'UpArrow', 'Enter')
        Assert-Equal (Invoke-HikariListMenu -Items $items).Index 3 'End, Home, Up wraps to Delta'
        Use-FakeConsole @('DownArrow', 'Escape')
        $m = Invoke-HikariListMenu -Items $items
        Assert-True $m.Cancelled 'Esc cancels'
        Assert-Equal (Get-LastFrame) '' 'nothing left on screen'
        Assert-Equal ([string]::Join(',', $script:ConsoleLog)) 'enter,exit' 'console restored'
        Use-FakeConsole @('Ctrl+C')
        Assert-True (Invoke-HikariListMenu -Items $items).Cancelled 'Ctrl+C cancels like Esc'
    }
    finally { Reset-FakeConsole }
}

Test-Case 'menu: multiple choice ticks, unticks and confirms; actions are not ticked' {
    $items = @((New-TestItems @('One', 'Two', 'Three')) + @((New-HikariMenuItem -Label 'Other' -Action $true), (New-HikariMenuItem -Label 'Exit' -Action $true -Quit $true)))
    Use-FakeConsole @('Spacebar', 'DownArrow', 'Spacebar', 'DownArrow', 'Spacebar', 'Spacebar', 'Enter')
    try {
        $m = Invoke-HikariListMenu -Items $items -Multi
        Assert-Equal ([string]::Join(',', $m.Checked)) '0,1' 'One and Two ticked, Three ticked and unticked'
        Assert-Equal $m.Index (-1) 'Enter on a tickable entry'
        Assert-True ($script:Frames[1].Contains('[x] One')) ('ticked box drawn: ' + $script:Frames[1])
        Assert-True ($script:Frames[1].Contains('[ ] Two')) 'empty box drawn'
        Assert-True ($script:Frames[1].Contains("`n  Other")) 'action drawn without a box'
        Assert-True ($script:Frames[1].Contains('Space to tick')) 'help line'
        Assert-Equal (Get-LastFrame) ($Ptr + ' One, Two') 'choice left on screen'
        # Nothing ticked: Enter takes the highlighted entry. Space on an action does nothing.
        Use-FakeConsole @('DownArrow', 'Enter')
        Assert-Equal ([string]::Join(',', (Invoke-HikariListMenu -Items $items -Multi).Checked)) '1' 'highlighted one'
        Use-FakeConsole @('UpArrow', 'UpArrow', 'Spacebar', 'Enter')
        $m = Invoke-HikariListMenu -Items $items -Multi
        Assert-Equal $m.Index 3 'Enter on Other'
        Assert-Equal @($m.Checked).Count 0 'Space on an action ticks nothing'
        # Ticked entries plus "Other": both come back.
        Use-FakeConsole @('Spacebar', 'DownArrow', 'DownArrow', 'DownArrow', 'Enter')
        $m = Invoke-HikariListMenu -Items $items -Multi
        Assert-Equal $m.Index 3 'Other'
        Assert-Equal ([string]::Join(',', $m.Checked)) '0' 'with One'
        Assert-Equal (Get-LastFrame) ($Ptr + ' One, Other') 'summary'
        # Exit drops the ticks.
        Use-FakeConsole @('Spacebar', 'UpArrow', 'Enter')
        $m = Invoke-HikariListMenu -Items $items -Multi
        Assert-True $items[$m.Index].Quit 'Exit chosen'
        Assert-Equal (Get-LastFrame) ($Ptr + ' Exit') 'summary only says Exit'
    }
    finally { Reset-FakeConsole }
}

Test-Case 'menu: target list maps ticks, Other and Esc; long paths are shortened' {
    $base = New-TestDir 'menu-targets'
    $e = New-FakeEnv $base
    $long = P @($base, ('very long folder name ' * 4).Trim(), 'mpv-AnimeJaNai', 'portable_config')
    $list = @(
        (New-HikariCandidate -Env $e -Kind 'AnimeJaNai' -Exe '' -ConfigDir $long -Portable $true),
        (New-HikariCandidate -Env $e -Kind 'mpv' -Exe '' -ConfigDir (P @($base, 'Roaming', 'mpv')) -Portable $false)
    )
    function Read-HikariLine { param([string]$Prompt) throw 'a number question was asked' }
    try {
        Use-FakeConsole @('DownArrow', 'Spacebar', 'UpArrow', 'Spacebar', 'Enter')
        $sel = Read-HikariTargetChoice -List $list -Mode 'install'
        Assert-Equal ([string]::Join(',', $sel.Indexes)) '0,1' 'both'
        Assert-True (-not $sel.Other -and -not $sel.Quit) 'nothing else'
        $first = $script:Frames[0] -split "`n"
        Assert-True ($first[0] -like ($Ptr + ' `[ `] AnimeJaNai*')) ('player line: ' + $first[0])
        Assert-True ($first[1].Contains([char]0x2026)) ('long path shortened: ' + $first[1])
        Assert-True ($first[1].EndsWith('portable_config')) 'the end of the path is kept'
        Assert-True ($first[1].Length -le 79) ('fits the width: ' + $first[1].Length)
        Assert-True ($script:Frames[0].Contains('Other folder' + [char]0x2026)) 'Other folder entry'
        Use-FakeConsole @('UpArrow', 'UpArrow', 'Enter')
        $sel = Read-HikariTargetChoice -List $list -Mode 'install'
        Assert-True $sel.Other 'Other folder'
        Assert-Equal @($sel.Indexes).Count 0 'no folder ticked'
        Use-FakeConsole @('Spacebar', 'Escape')
        Assert-True (Read-HikariTargetChoice -List $list -Mode 'install').Quit 'Esc leaves'
        Use-FakeConsole @('Enter')
        Assert-True (Read-HikariTargetChoice -List @() -Mode 'uninstall').Other 'empty list: Other folder first'
    }
    finally { Remove-Item Function:\Read-HikariLine; Reset-FakeConsole }
}

Test-Case 'yes/no: starts on the default, arrows change it, S/Y/N answer, Esc is always No' {
    function Read-HikariLine { param([string]$Prompt) throw 'a number question was asked' }
    try {
        $cases = @(
            @(@('Enter'), $true, $true, 'Enter keeps the default (yes)'),
            @(@('Enter'), $false, $false, 'Enter keeps the default (no)'),
            @(@('LeftArrow', 'Enter'), $false, $true, 'Left is Yes'),
            @(@('RightArrow', 'Enter'), $true, $false, 'Right is No'),
            @(@('DownArrow', 'Enter'), $false, $true, 'Down toggles'),
            @(@('UpArrow', 'UpArrow', 'Enter'), $true, $true, 'Up twice: back'),
            @(@('S'), $false, $true, 'S answers yes at once'),
            @(@('y'), $false, $true, 'Y answers yes at once'),
            @(@('N'), $true, $false, 'N answers no at once'),
            @(@('X', 'Enter'), $true, $true, 'other keys are ignored'),
            @(@('Escape'), $true, $false, 'Esc is No even when the default is yes'),
            @(@('LeftArrow', 'Escape'), $false, $false, 'Esc is No even when Yes is highlighted'),
            @(@('Ctrl+C'), $true, $false, 'Ctrl+C is No')
        )
        foreach ($c in $cases) {
            Use-FakeConsole $c[0]
            Assert-Equal (Confirm-Hikari -Question 'Q?' -Default $c[1]) $c[2] $c[3]
            Assert-Equal $script:Keys.Count 0 ('keys used: ' + $c[3])
            Assert-Equal ([string]::Join(',', $script:ConsoleLog)) 'enter,exit' ('console restored: ' + $c[3])
        }
        Use-FakeConsole @('RightArrow', 'Enter')
        [void](Confirm-Hikari -Question 'Q?' -Default $true)
        Assert-True ($script:Frames[0].StartsWith('  ' + $Ptr + ' Yes      No')) ('first frame: ' + $script:Frames[0])
        Assert-True ($script:Frames[1].StartsWith('    Yes    ' + $Ptr + ' No')) ('second frame: ' + $script:Frames[1])
        Assert-True ($script:Frames[0].Contains('Esc = No')) 'help line'
        Assert-Equal (Get-LastFrame) ('  ' + $Ptr + ' No') 'answer left on screen'
        # With -Yes nothing is read, menus or not.
        Use-FakeConsole @()
        $script:NonInteractive = $true
        Assert-True (Confirm-Hikari -Question 'Q?' -Default $true) 'default with -Yes'
        Assert-Equal $script:ConsoleLog.Count 0 'no menu with -Yes'
    }
    finally { Remove-Item Function:\Read-HikariLine; Reset-FakeConsole }
}

Test-Case 'Spanish menus: S answers yes, labels and help decoded' {
    Set-HikariLanguage 'es'
    try {
        Use-FakeConsole @('S')
        Assert-True (Confirm-Hikari -Question 'P?' -Default $false) 'S = Si'
        Assert-True ($script:Frames[0].Contains('S' + [char]0x00ED)) ('Si drawn: ' + $script:Frames[0])
        Use-FakeConsole @('Escape')
        [void](Read-HikariMainChoice)
        Assert-True ($script:Frames[0].Contains('Instalar o actualizar')) 'label without its number'
        Assert-True ($script:Frames[0].Contains([char]0x2191 + '/' + [char]0x2193 + ' para moverte')) 'arrows in the help'
    }
    finally { Set-HikariLanguage 'en'; Reset-FakeConsole }
    Assert-True ((T 'menu_help').StartsWith([string][char]0x2191)) 'English help decodes \u too'
}

Test-Case 'plan B: a console that cannot read keys falls back to numbers and is restored' {
    $script:Lines = New-Object System.Collections.Generic.Queue[string]
    function Read-HikariLine { param([string]$Prompt) return $script:Lines.Dequeue() }
    try {
        Use-FakeConsole @()
        $script:HikariKeyReader = { throw (New-Object System.InvalidOperationException 'Cannot read keys when either application does not have a console or when console input has been redirected.') }
        $script:Lines.Enqueue('y')
        Assert-True (Confirm-Hikari -Question 'Q?' -Default $false) 'answered with a typed y'
        Assert-True (-not $script:HikariMenu) 'menus off for the rest of the run'
        Assert-Equal ([string]::Join(',', $script:ConsoleLog)) 'enter,exit' 'console restored'
        Assert-Equal (Get-LastFrame) '' 'menu cleared'
        $script:Lines.Enqueue('2')
        Assert-Equal (Read-HikariMainChoice) '2' 'main menu with numbers'
        Assert-Equal $script:ConsoleLog.Count 2 'no other menu tried'
        # A renderer that fails mid-menu: same.
        Use-FakeConsole @('DownArrow', 'Enter')
        $script:HikariMenuRenderer = { param([object[]]$Lines, [int]$Previous) if ($script:Frames.Count -ge 1) { throw 'cannot move the cursor' } $script:Frames.Add('x'); return 1 }
        $script:Lines.Enqueue('0')
        Assert-Equal (Read-HikariMainChoice) '0' 'numbers after the renderer failed'
        Assert-Equal ([string]::Join(',', $script:ConsoleLog)) 'enter,exit' 'console restored'
        Assert-Equal $script:Lines.Count 0 'all typed answers used'
    }
    finally { Remove-Item Function:\Read-HikariLine; Reset-FakeConsole }
}

Test-Case 'plan B: detection decides; -NoMenu and -Yes never open a menu' {
    Reset-Fake
    $d = New-TestDir 'menu-detect'
    $script:FakeEnvBase = P @($d, 'machine')
    function New-HikariEnvironment { return (New-FakeEnv $script:FakeEnvBase) }
    $script:Lines = New-Object System.Collections.Generic.Queue[string]
    function Read-HikariLine { param([string]$Prompt) if ($script:Lines.Count -eq 0) { return $null } return $script:Lines.Dequeue() }
    try {
        # Not an interactive console: numbers, the keys are never read.
        Use-FakeConsole @('Enter')
        $script:HikariConsoleProbe = { $false }
        $script:Lines.Enqueue('0')
        Assert-Equal (Invoke-HikariMain -Action '' -Target @() -Yes $false) 0 'exit by number'
        Assert-Equal $script:Keys.Count 1 'no key read'
        Assert-Equal $script:Lines.Count 0 'typed answer used'
        # Interactive console: the menu.
        $script:HikariConsoleProbe = { $true }
        Use-FakeConsole @('Escape')
        Assert-Equal (Invoke-HikariMain -Action '' -Target @() -Yes $false) 0 'Esc in the main menu'
        Assert-Equal $script:Keys.Count 0 'key read'
        Assert-True ($script:Frames[0].Contains('Install or update')) 'main menu drawn'
        # -NoMenu: numbers even on an interactive console.
        Use-FakeConsole @('Enter')
        $script:HikariConsoleProbe = { $true }
        $script:Lines.Enqueue('0')
        Assert-Equal (Invoke-HikariMain -Action '' -Target @() -Yes $false -NoMenu $true) 0 'exit by number'
        Assert-Equal $script:Keys.Count 1 'no key read with -NoMenu'
        # -Yes: the probe is not even asked.
        Use-FakeConsole @()
        $script:HikariConsoleProbe = { throw 'probe called' }
        Assert-Equal (Invoke-HikariMain -Action '' -Target @() -Yes $true) 2 '-Yes without -Action'
        Assert-Equal $script:ConsoleLog.Count 0 'no menu with -Yes'
    }
    finally {
        Remove-Item Function:\New-HikariEnvironment
        Remove-Item Function:\Read-HikariLine
        Reset-FakeConsole
    }
    # A real process with its output redirected is not an interactive console.
    $exe = (Get-Process -Id $PID).Path
    $cmd = 'function Get-InstallerBody {' + ${function:Get-InstallerBody}.ToString() + '}; . (Get-InstallerBody ''' + $InstallScript.Replace("'", "''") + '''); Test-HikariInteractiveConsole'
    $out = & $exe -NoProfile -NonInteractive -Command $cmd
    Assert-Equal ([string]::Join('', @($out)).Trim()) 'False' 'redirected child process'
}

Test-Case 'menus end to end: install from the list, then uninstall answering with keys' {
    Reset-Fake
    $d = New-TestDir 'menu-e2e'
    [void](New-FakeArtifacts (P @($d, 'dl')))
    $script:FakeEnvBase = P @($d, 'machine')
    $aj = P @($script:FakeEnvBase, 'Local', 'Programs', 'mpv-AnimeJaNai')
    Set-TestFile (P @($aj, 'mpvnet.exe'))
    $cfg = P @($aj, 'portable_config')
    Set-TestFile (P @($cfg, 'scripts', 'modernz.lua')) '-- modernz'
    function New-HikariEnvironment { return (New-FakeEnv $script:FakeEnvBase) }
    function Read-HikariLine { param([string]$Prompt) throw 'a number question was asked' }
    try {
        # Install (first entry), the only player (Enter with nothing ticked), the
        # interface (uosc), then "move the clashing interface?" with its default (yes).
        Use-FakeConsole @('Enter', 'Enter', 'Enter', 'Enter')
        $script:HikariConsoleProbe = { $true }
        Assert-Equal (Invoke-HikariMain -Action '' -Target @() -Yes $false) 0 'install exit code'
        Assert-Equal $script:Keys.Count 0 'all keys used'
        Assert-True (Test-Path -LiteralPath (P @($cfg, 'scripts', 'hikari-skip.lua'))) 'installed'
        Assert-True (Test-Path -LiteralPath (P @($cfg, 'scripts-desactivados', 'modernz.lua'))) 'modernz set aside (default yes)'
        # Uninstall: keep uosc (Right = No), remove thumbfast (Enter, yes by
        # default), bring modernz back (S), keep the choices (Esc = No).
        Use-FakeConsole @('DownArrow', 'Enter', 'Enter', 'RightArrow', 'Enter', 'Enter', 'S', 'Escape')
        $script:HikariConsoleProbe = { $true }
        Assert-Equal (Invoke-HikariMain -Action '' -Target @() -Yes $false) 0 'uninstall exit code'
        Assert-Equal $script:Keys.Count 0 'all keys used'
        Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'scripts', 'hikari-skip.lua')))) 'uninstalled'
        Assert-True (Test-Path -LiteralPath (P @($cfg, 'scripts', 'uosc', 'main.lua'))) 'uosc kept (No)'
        Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'scripts', 'thumbfast.lua')))) 'thumbfast removed (Yes)'
        Assert-True (Test-Path -LiteralPath (P @($cfg, 'scripts', 'modernz.lua'))) 'modernz back (S)'
        Assert-True (Test-Path -LiteralPath (P @($cfg, 'hikari-palette.conf'))) 'choices kept (Esc)'
        # No player at all: winget missing is skipped, so Enter is "type a folder".
        Remove-Item -LiteralPath (P @($script:FakeEnvBase, 'Local')) -Recurse -Force
        Use-FakeConsole @('Enter')
        Assert-Equal (Read-HikariNoPlayerChoice -HasWinget $false -AppMpv 'C:\x') '2' 'winget entry skipped'
        Assert-True ($script:Frames[0].Contains('winget is not available')) 'and says why'
        Use-FakeConsole @('UpArrow', 'UpArrow', 'Enter')
        Assert-Equal (Read-HikariNoPlayerChoice -HasWinget $true -AppMpv 'C:\x') '3' 'wraps from winget to Exit, then prepare'
    }
    finally {
        Remove-Item Function:\New-HikariEnvironment
        Remove-Item Function:\Read-HikariLine
        Reset-FakeConsole
    }
}

# Two detected folders, as in the low-window report (tmux 61x6).
function New-TwoFolderList {
    param([string]$Name)
    $base = New-TestDir $Name
    $e = New-FakeEnv $base
    return @(
        (New-HikariCandidate -Env $e -Kind 'mpv' -Exe '' -ConfigDir (P @($base, 'one', 'mpv')) -Portable $false),
        (New-HikariCandidate -Env $e -Kind 'mpv.net' -Exe '' -ConfigDir (P @($base, 'two', 'mpv.net')) -Portable $false)
    )
}

Test-Case 'low window: compact menu first, then numbers; never taller than the window' {
    $list = New-TwoFolderList 'menu-low'
    $script:Lines = New-Object System.Collections.Generic.Queue[string]
    function Read-HikariLine { param([string]$Prompt) return $script:Lines.Dequeue() }
    $script:Headers = New-Object System.Collections.Generic.List[string]
    function Write-HikariInfo { param([string]$Message) $script:Headers.Add($Message) }
    try {
        # Tall enough: the full menu, with the folder lines.
        Use-FakeConsole @('Enter')
        $script:HikariMenuWidth = 61
        [void](Read-HikariTargetChoice -List $list -Mode 'install')
        $full = @($script:Frames[0] -split "`n")
        Assert-True ($script:Frames[0].Contains((P @('one', 'mpv')))) 'full frame shows the folders'
        Assert-True ($full.Count -lt 49) ('fits in 50 lines: ' + $full.Count)
        # Lower: the compact menu (entries and one short help line), every frame
        # of the same height, so redrawing never leaves copies behind.
        Use-FakeConsole @('DownArrow', 'Spacebar', 'Enter')
        $script:HikariMenuWidth = 61
        $script:HikariMenuHeight = $full.Count
        $sel = Read-HikariTargetChoice -List $list -Mode 'install'
        Assert-Equal ([string]::Join(',', $sel.Indexes)) '1' 'compact menu still works'
        foreach ($f in @($script:Frames | Select-Object -First 3)) {
            $rows = @($f -split "`n")
            Assert-Equal $rows.Count 5 ('compact frame: ' + $f)
            Assert-True ($rows.Count -lt $script:HikariMenuHeight - 1) 'leaves a free line'
            Assert-True ($rows[0].EndsWith((P @('one', 'mpv')))) ('folder on the entry line, shortened: ' + $rows[0])
            Assert-True ($rows[0].Contains([char]0x2026) -and $rows[0].Length -le 60) 'shortened to the width'
            Assert-True ($rows[1].EndsWith((P @('two', 'mpv.net')))) 'second folder told apart'
            Assert-True ($rows[4].Contains('Space') -and -not $rows[4].Contains('tick')) ('short help: ' + $rows[4])
        }
        Assert-Equal ([string]::Join(',', $script:ConsoleLog)) 'enter,exit' 'console restored'
        # 61x6 (the report): not even compact fits, so numbers, with nothing drawn
        # and the header written once (by the numbered question).
        Use-FakeConsole @('Enter')
        $script:HikariMenuWidth = 61
        $script:HikariMenuHeight = 6
        $script:Headers.Clear()
        $script:Lines.Enqueue('2')
        $sel = Read-HikariTargetChoice -List $list -Mode 'install'
        Assert-Equal ([string]::Join(',', $sel.Indexes)) '1' 'answered with a number'
        Assert-Equal $script:Frames.Count 0 'no menu drawn'
        Assert-Equal $script:ConsoleLog.Count 0 'console never switched to menu mode'
        Assert-Equal $script:Keys.Count 1 'no key read'
        Assert-True (-not $script:HikariMenu) 'numbers from now on'
        Assert-Equal @($script:Headers | Where-Object { $_ -eq (T 'found_header') }).Count 1 'header written once'
        # Yes/No: two lines, one (no help) in a very low window, numbers below that.
        Use-FakeConsole @('Enter')
        $script:HikariMenuHeight = 3
        Assert-True (Confirm-Hikari -Question 'Q?' -Default $true) 'compact yes/no'
        Assert-Equal $script:Frames[0] ('  ' + $Ptr + ' Yes      No    ') 'answers only'
        Use-FakeConsole @('Enter')
        $script:HikariMenuHeight = 2
        $script:Lines.Enqueue('n')
        Assert-True (-not (Confirm-Hikari -Question 'Q?' -Default $true)) 'typed answer'
        Assert-Equal $script:Frames.Count 0 'no yes/no drawn'
    }
    finally { Remove-Item Function:\Read-HikariLine; Remove-Item Function:\Write-HikariInfo; Reset-FakeConsole }
    # The real renderer refuses a frame taller than the window before writing,
    # and Invoke-HikariRender turns that into the switch to numbers.
    $script:HikariMenuHeight = 4
    try {
        $tall = @(1..3 | ForEach-Object { , [object[]]@(New-HikariSeg ('line ' + $_)) })
        Assert-Throws { Write-HikariMenuFrame -Lines $tall -Previous 0 } '*does not fit*' 'renderer'
        $script:HikariMenuRenderer = $RealRenderer
        Assert-Throws { Invoke-HikariRender -Lines $tall -Previous 0 } $script:HikariNoConsole 'render'
        Assert-True (Test-HikariFrameFits 2) 'two lines fit in four'
        Assert-True (Test-HikariFrameFits 0) 'clearing always fits'
    }
    finally { $script:HikariMenuHeight = 0 }
}

Test-Case 'narrow window: help texts are wrapped, not cut' {
    Set-HikariLanguage 'es'
    try {
        $list = New-TwoFolderList 'menu-narrow'
        Use-FakeConsole @('Enter')
        $script:HikariMenuWidth = 61
        [void](Read-HikariTargetChoice -List $list -Mode 'install')
        $f = $script:Frames[0]
        Assert-True (($f -replace "`n\s*", ' ').Contains('se elige la resaltada)')) ('multi_help2 complete: ' + $f)
        Assert-True ($f.Contains('Esc para salir')) 'multi_help complete'
        $help = $false
        foreach ($row in @($f -split "`n")) {
            Assert-True ($row.Length -le 60) ('fits in 61 columns: ' + $row)
            if ($row -eq '') { $help = $true }
            if ($help) { Assert-True (-not $row.Contains([char]0x2026)) ('help not cut: ' + $row) }
        }
        Assert-True $help 'help lines found'
        $wrapped = Split-HikariHelp -Text 'aaa bbb ccc' -Max 7
        Assert-Equal ([string]::Join('|', $wrapped)) 'aaa bbb|ccc' 'words'
        $dot = ' ' + [char]0x00B7 + ' '
        $wrapped = Split-HikariHelp -Text ('one two' + $dot + 'three' + $dot + 'four') -Max 15
        Assert-Equal ([string]::Join('|', $wrapped)) ('one two' + $dot + 'three|four') 'breaks between parts, without the dot'
    }
    finally { Set-HikariLanguage 'en'; Reset-FakeConsole }
}

Test-Case 'shortcuts: Ctrl/Alt letters do not answer, digits choose in single menus' {
    function Read-HikariLine { param([string]$Prompt) throw 'a number question was asked' }
    try {
        Use-FakeConsole @('Ctrl+S', 'Ctrl+Y', 'Alt+S', 'Enter')
        Assert-True (-not (Confirm-Hikari -Question 'Q?' -Default $false)) 'Ctrl+S, Ctrl+Y and Alt+S ignored'
        Assert-Equal $script:Keys.Count 0 'keys used'
        Use-FakeConsole @('Alt+N', 'Ctrl+N', 'Enter')
        Assert-True (Confirm-Hikari -Question 'Q?' -Default $true) 'Alt+N, Ctrl+N ignored'
        Use-FakeConsole @('Ctrl+C')
        Assert-True (-not (Confirm-Hikari -Question 'Q?' -Default $true)) 'Ctrl+C is still No'
        # Digits, as in the numbered menus.
        Use-FakeConsole @('2')
        Assert-Equal (Read-HikariMainChoice) '2' 'main menu: 2'
        Assert-Equal (Get-LastFrame) ($Ptr + ' Uninstall') 'choice left on screen'
        Use-FakeConsole @('0')
        Assert-Equal (Read-HikariMainChoice) '0' 'main menu: 0 exits'
        Use-FakeConsole @('7', 'Ctrl+2', 'Alt+1', '1')
        Assert-Equal (Read-HikariMainChoice) '1' 'unknown digit and Ctrl/Alt digits ignored'
        Use-FakeConsole @('1', '3', '2')
        Assert-Equal (Read-HikariNoPlayerChoice -HasWinget $false -AppMpv '') '2' 'disabled entries (1, 3) do not answer'
        Use-FakeConsole @('3')
        Assert-Equal (Read-HikariNoPlayerChoice -HasWinget $true -AppMpv 'C:\x') '3' 'no player: 3'
        # Multiple choice: digits do nothing (Enter takes the highlighted one).
        $list = New-TwoFolderList 'menu-digits'
        Use-FakeConsole @('2', 'Enter')
        Assert-Equal ([string]::Join(',', (Read-HikariTargetChoice -List $list -Mode 'install').Indexes)) '0' 'digits ignored in the folder list'
    }
    finally { Remove-Item Function:\Read-HikariLine; Reset-FakeConsole }
}

Test-Case 'keys pressed before a menu opens are thrown away' {
    function Read-HikariLine { param([string]$Prompt) throw 'a number question was asked' }
    try {
        Use-FakeConsole @('Enter')
        $script:Pending.Enqueue('S')
        Assert-True (-not (Confirm-Hikari -Question 'Q?' -Default $false)) 'an S typed during a download does not answer Yes'
        Assert-Equal $script:Pending.Count 0 'flushed'
        Use-FakeConsole @('Enter')
        foreach ($k in @('DownArrow', 'Enter')) { $script:Pending.Enqueue($k) }
        Assert-Equal (Read-HikariMainChoice) '1' 'list menu: earlier keys do not move or choose'
        # The real flush never fails, with or without a console.
        $script:HikariKeyFlush = $RealKeyFlush
        & $script:HikariKeyFlush
    }
    finally { Remove-Item Function:\Read-HikariLine; Reset-FakeConsole }
}

Test-Case 'keys pressed before a question asked in writing are thrown away' {
    function Read-Host { param([string]$Prompt) $script:PendingAtRead = $script:Pending.Count; return '2' }
    try {
        Use-FakeConsole
        $script:Pending.Enqueue('1')
        $script:Pending.Enqueue('Enter')
        $script:PendingAtRead = -1
        Assert-Equal (Read-HikariLine 'Choose an option') '2' 'the line typed after the question is the answer'
        Assert-Equal $script:PendingAtRead 0 'flushed before Read-Host'
    }
    finally { Remove-Item Function:\Read-Host; Reset-FakeConsole }
}

Test-Case 'text fitting: middle ellipsis for paths, end ellipsis otherwise' {
    $e = [string][char]0x2026
    Assert-Equal (Format-HikariFit -Text 'short' -Max 10) 'short' 'fits'
    Assert-Equal (Format-HikariFit -Text 'abcdefghij' -Max 5) ('abcd' + $e) 'end'
    Assert-Equal (Format-HikariFit -Text 'C:\Users\Ana\portable_config' -Max 16 -Middle) ('C:\Us' + $e + 'ble_config') 'middle'
    Assert-Equal (Format-HikariFit -Text 'abc' -Max 1) $e 'one column'
    Assert-Equal (Format-HikariFit -Text 'abc' -Max 0) '' 'no room'
    Assert-Equal (Get-HikariPlainLabel ' O) Other folder') 'Other folder' 'prefix removed'
}

# ---------------------------------------------------------------------------
# v0.1.1: Anime4K, graphics card, backup rotation, osc=no left behind
# ---------------------------------------------------------------------------

# Installs into $Cfg with -Yes semantics and the given -Anime4K choice.
function Invoke-TestInstall {
    param($Cand, $Art, [string]$Stamp, [string]$Choice = '')
    $saved = $script:HikariAnime4KChoice
    $script:HikariAnime4KChoice = $Choice
    try { return (Install-HikariTarget -Candidate $Cand -Source $Source -Artifacts $Art -Stamp $Stamp) }
    finally { $script:HikariAnime4KChoice = $saved }
}

function Get-TestShaders {
    param([string]$Dir)
    if (-not (Test-Path -LiteralPath $Dir)) { return '' }
    return [string]::Join(',', @(Get-ChildItem -LiteralPath $Dir -File -Force | ForEach-Object { $_.Name } | Sort-Object))
}

$OfficialA4kKeys = "CTRL+1 no-osd change-list glsl-shaders set `"~~/shaders/Anime4K_Clamp_Highlights.glsl;~~/shaders/Anime4K_Restore_CNN_M.glsl`"; show-text `"Anime4K: Mode A (Fast)`"`r`n" +
    "CTRL+2 no-osd change-list glsl-shaders set `"~~/shaders/Anime4K_Restore_CNN_Soft_M.glsl`"; show-text `"Anime4K: Mode B (Fast)`"`r`n" +
    "CTRL+0 no-osd change-list glsl-shaders clr `"`"; show-text `"GLSL shaders cleared`"`r`n"

Test-Case 'repository input.conf and mpv.conf carry the same keys and includes as the installer' {
    $in = Get-TestText (P @($RepoRoot, 'portable_config', 'input.conf'))
    foreach ($b in @($script:InputBindings) + @($script:Anime4KBindings)) {
        Assert-True ($in -match ('(?m)^' + [regex]::Escape($b.Key) + '\s+' + [regex]::Escape($b.Command) + '\s*$')) ($b.Key + ' in input.conf')
    }
    $conf = Get-TestText (P @($RepoRoot, 'portable_config', 'mpv.conf'))
    foreach ($l in $script:MpvConfLines) { Assert-True ($conf -match ('(?m)^' + [regex]::Escape($l) + '\s*$')) ($l + ' in mpv.conf') }
}

Test-Case 'graphics card: Alta from GTX 1080 / RTX 2070 / RX 590 up (Anime4K guide), Rapida for the rest' {
    $hq = @('NVIDIA GeForce GTX 1080', 'NVIDIA GeForce GTX 1080 Ti', 'NVIDIA TITAN Xp', 'NVIDIA TITAN RTX',
        'NVIDIA GeForce RTX 2070', 'NVIDIA GeForce RTX 2070 SUPER', 'NVIDIA GeForce RTX 2080 Ti', 'NVIDIA GeForce RTX 3060',
        'NVIDIA GeForce RTX 3060 Laptop GPU', 'NVIDIA GeForce RTX 3070', 'NVIDIA GeForce RTX 4060', 'NVIDIA GeForce RTX 4070 Laptop GPU',
        'NVIDIA GeForce RTX 4090', 'NVIDIA GeForce RTX 5060 Ti', 'NVIDIA GeForce RTX 5090', 'Quadro RTX 4000', 'NVIDIA RTX A4000',
        'NVIDIA RTX 4000 Ada Generation', 'NVIDIA RTX PRO 6000 Blackwell Workstation Edition',
        'Radeon RX 590 Series', 'AMD Radeon RX 590 GME', 'AMD Radeon RX 5600 XT', 'AMD Radeon RX 5700 XT', 'AMD Radeon RX 6600',
        'AMD Radeon RX 6600M', 'AMD Radeon RX 6650 XT', 'AMD Radeon RX 7600', 'AMD Radeon RX 7900 XTX', 'AMD Radeon RX 9060 XT',
        'AMD Radeon RX 9070 XT', 'Radeon RX Vega', 'Radeon RX Vega 56', 'AMD Radeon VII',
        'Intel(R) Arc(TM) A580 Graphics', 'Intel(R) Arc(TM) A750 Graphics', 'Intel(R) Arc(TM) A770 Graphics',
        'Intel(R) Arc(TM) A770M Graphics', 'Intel(R) Arc(TM) B570 Graphics', 'Intel(R) Arc(TM) B580 Graphics',
        'Apple M1 Pro', 'Apple M2 Max', 'Apple M3 Ultra', 'Apple M4 Pro')
    $fast = @('NVIDIA GeForce GTX 1070', 'NVIDIA GeForce GTX 1070 Ti', 'NVIDIA GeForce GTX 1060 6GB', 'NVIDIA GeForce GTX 1660 SUPER',
        'NVIDIA GeForce GTX 1650', 'NVIDIA GeForce GTX 1050 Ti', 'NVIDIA GeForce GTX 980', 'NVIDIA GeForce GTX 960M',
        'NVIDIA GeForce GTX TITAN X', 'NVIDIA GeForce RTX 2050', 'NVIDIA GeForce RTX 2060', 'NVIDIA GeForce RTX 2060 SUPER',
        'NVIDIA GeForce RTX 3050', 'NVIDIA GeForce RTX 3050 Ti Laptop GPU', 'NVIDIA GeForce RTX 4050 Laptop GPU',
        'NVIDIA GeForce RTX 5050', 'NVIDIA RTX A2000 12GB', 'NVIDIA RTX A500 Laptop GPU', 'NVIDIA RTX 2000 Ada Generation',
        'NVIDIA Quadro P4000', 'NVIDIA GeForce MX450', 'NVIDIA GeForce GT 1030',
        'AMD Radeon RX 580 Series', 'AMD Radeon RX 570', 'AMD Radeon RX 550X', 'AMD Radeon RX 460', 'AMD Radeon RX 5500 XT',
        'AMD Radeon RX 6400', 'AMD Radeon RX 6500 XT', 'AMD Radeon RX 7400', 'AMD Radeon(TM) Graphics',
        'AMD Radeon(TM) RX Vega 10 Graphics', 'AMD Radeon 780M Graphics', 'AMD Radeon Pro 5500M',
        'Intel(R) Arc(TM) Graphics', 'Intel(R) Arc(TM) 140V GPU (16GB)', 'Intel(R) Arc(TM) A380 Graphics',
        'Intel(R) Arc(TM) A370M Graphics', 'Intel(R) Arc(TM) A730M Graphics', 'Intel(R) Iris(R) Xe Graphics',
        'Intel(R) UHD Graphics 630', 'Intel(R) UHD Graphics 620', 'Intel(R) HD Graphics 4600', 'Intel Iris Plus Graphics 655',
        'Apple M1', 'Apple M3', 'Apple M4', 'Microsoft Basic Display Adapter', 'Some Unknown GPU', '')
    foreach ($n in $hq) { Assert-Equal (Get-HikariGpuQuality $n) 'hq' $n }
    foreach ($n in $fast) { Assert-Equal (Get-HikariGpuQuality $n) 'fast' $n }
}

Test-Case 'graphics card: the most capable one decides; virtual adapters only as a last resort' {
    $t = Get-HikariGpuTier @('Intel(R) UHD Graphics 630', 'NVIDIA GeForce RTX 4070 Laptop GPU')
    Assert-Equal $t.Name 'NVIDIA GeForce RTX 4070 Laptop GPU' 'dedicated wins'
    Assert-Equal $t.Quality 'hq' 'quality'
    $t = Get-HikariGpuTier @('Intel(R) Arc(TM) Graphics', 'NVIDIA GeForce GTX 1060 6GB', 'AMD Radeon RX 6600')
    Assert-Equal $t.Name 'AMD Radeon RX 6600' 'the capable one decides, whatever the order'
    Assert-Equal $t.Quality 'hq' 'quality of the best'
    $t = Get-HikariGpuTier @('Intel(R) UHD Graphics 630', 'NVIDIA GeForce RTX 3050 Laptop GPU')
    Assert-Equal $t.Quality 'fast' 'no capable card: fast'
    $t = Get-HikariGpuTier @('Parsec Virtual Display Adapter', 'Intel(R) UHD Graphics 630')
    Assert-Equal $t.Name 'Intel(R) UHD Graphics 630' 'real card named'
    Assert-Equal $t.Quality 'fast' 'fast'
    $t = Get-HikariGpuTier @()
    Assert-Equal $t.Name '' 'no name'
    Assert-Equal $t.Quality 'fast' 'unknown is fast'
    Assert-Equal @(Get-HikariGpuNames).Count @(Get-HikariGpuNames).Count 'reading the cards never throws'
}

Test-Case 'hikari-upscale.conf: same bytes as the script, quality from the card, never overwritten' {
    Assert-Equal (Get-HikariUpscaleConfText 'fast') (Get-TestText (P @($RepoRoot, 'portable_config', 'hikari-upscale.conf'))) 'fast = shipped default'
    Assert-Equal (Get-HikariUpscaleConfText 'hq') ((Get-TestText (P @($RepoRoot, 'portable_config', 'hikari-upscale.conf'))) -replace 'fast', 'hq') 'hq'
    Assert-Equal (Get-HikariUpscaleConfText 'x;rm') (Get-HikariUpscaleConfText 'fast') 'unknown quality'
    $d = New-TestDir 'upscale-conf'
    $saved = $script:HikariGpuProbe
    $script:InfoLog = New-Object System.Collections.Generic.List[string]
    function Write-HikariInfo { param([string]$Message) $script:InfoLog.Add($Message) }
    try {
        $script:HikariGpuProbe = { @('Intel(R) UHD Graphics 620', 'NVIDIA GeForce RTX 3070') }
        Initialize-HikariUpscaleConf -ConfigDir $d -Announce $true
        Assert-Equal (Get-TestText (P @($d, 'hikari-upscale.conf'))) (Get-HikariUpscaleConfText 'hq') 'hq written'
        Assert-Equal @($script:InfoLog | Where-Object { $_ -eq ('Graphics card: NVIDIA GeForce RTX 3070 ' + [char]0x2192 + ' quality High') }).Count 1 'one line about the card'
        Set-TestFile (P @($d, 'hikari-upscale.conf')) "# mine`n"
        $script:HikariGpuProbe = { @('Intel(R) UHD Graphics 620') }
        Initialize-HikariUpscaleConf -ConfigDir $d -Announce $true
        Assert-Equal (Get-TestText (P @($d, 'hikari-upscale.conf'))) "# mine`n" 'user choice kept'
        $e = New-TestDir 'upscale-conf-quiet'
        $script:InfoLog.Clear()
        Initialize-HikariUpscaleConf -ConfigDir $e -Announce $false
        Assert-Equal (Get-TestText (P @($e, 'hikari-upscale.conf'))) (Get-HikariUpscaleConfText 'fast') 'fast written'
        Assert-Equal @($script:InfoLog | Where-Object { $_ -like 'Graphics card*' }).Count 0 'no card line without Anime4K'
    }
    finally { $script:HikariGpuProbe = $saved; Remove-Item Function:\Write-HikariInfo }
    Set-HikariLanguage 'es'
    try { Assert-Equal (T 'gpu_line' @('X', (T 'quality_fast'))) ('Gr' + [char]0x00E1 + 'fica: X ' + [char]0x2192 + ' calidad R' + [char]0x00E1 + 'pida') 'Spanish line' }
    finally { Set-HikariLanguage 'en' }
}

Test-Case 'Anime4K: installed with -Yes, update only reinstalls it when a shader is missing, uninstall removes only its shaders' {
    $d = New-TestDir 'a4k-e2e'
    $art = New-FakeArtifacts (P @($d, 'dl'))
    $cfg = P @($d, 'mpv')
    Set-TestFile (P @($cfg, 'shaders', 'FSRCNNX_x2_8-0-4-1.glsl')) '// user shader'
    Set-TestFile (P @($cfg, 'mpv.conf')) "glsl-shaders=`"~~/shaders/FSRCNNX_x2_8-0-4-1.glsl`"`n"
    $cand = New-HikariCandidate -Env (New-FakeEnv $d) -Kind 'mpv' -Exe '' -ConfigDir $cfg -Portable $false
    $script:FakeLog = New-Object System.Collections.Generic.List[string]
    $savedDl = $script:HikariDownloader
    $script:HikariDownloader = { param([string]$Url, [string]$OutFile) $script:FakeLog.Add($Url); & $savedDl $Url $OutFile }
    try {
        [void](Invoke-TestInstall $cand $art '20261006-100000')
        $expected = [string]::Join(',', @(@($script:Anime4KRequired) + @('Anime4K_Darken_Fast.glsl', 'Anime4K_Thin_HQ.glsl', 'FSRCNNX_x2_8-0-4-1.glsl') | Sort-Object))
        Assert-Equal (Get-TestShaders (P @($cfg, 'shaders'))) $expected 'Anime4K next to the user shader'
        $rec = Read-HikariRecord $cfg
        Assert-Equal $rec.Values['anime4k'] 'hikari' 'state'
        Assert-Equal $rec.Values['anime4k_version'] '4.0.1' 'version'
        Assert-Equal $rec.Values['shaders_preexisting'] 'yes' 'shaders existed'
        Assert-Equal @($rec.Files | Where-Object { $_ -like 'shaders/*' }).Count 16 'shaders in the record'
        Assert-True (-not (@($rec.Files) -contains 'shaders/FSRCNNX_x2_8-0-4-1.glsl')) 'user shader not recorded'
        $inputConf = Get-TestText (P @($cfg, 'input.conf'))
        Assert-True ($inputConf.Contains('Ctrl+1  script-message-to hikari_upscale set-mode a')) 'Ctrl+1'
        Assert-True ($inputConf.Contains('Ctrl+0  script-message-to hikari_upscale set-mode off')) 'Ctrl+0'
        Assert-True ((Get-TestText (P @($cfg, 'mpv.conf'))).Contains('include="~~/hikari-upscale.conf"')) 'include'
        Assert-Equal (Get-TestText (P @($cfg, 'hikari-upscale.conf'))) (Get-HikariUpscaleConfText 'fast' 'auto') 'conf for an Intel UHD, Automatico'
        Assert-True ($inputConf.Contains('Ctrl+7  script-message-to hikari_upscale set-mode auto')) 'Ctrl+7'
        Assert-Equal @($script:FakeLog | Where-Object { $_ -eq $script:Anime4KUrl }).Count 1 'downloaded once'

        # Update of the same version with every shader there, unchanged:
        # nothing is downloaded or copied (a new run, so nothing cached).
        $art2 = [pscustomobject]@{ UoscDir = $art.UoscDir; ThumbfastFile = $art.ThumbfastFile; TempDir = (New-TestDir 'a4k-e2e-run2'); Anime4KDir = '' }
        $thinPath = P @($cfg, 'shaders', 'Anime4K_Thin_HQ.glsl')
        $thinTime = (Get-Item -LiteralPath $thinPath).LastWriteTimeUtc
        Start-Sleep -Milliseconds 50
        Set-TestFile (P @($cfg, 'hikari-upscale.conf')) "# my choice`n"
        [void](Invoke-TestInstall $cand $art2 '20261006-100100')
        Assert-Equal @($script:FakeLog | Where-Object { $_ -eq $script:Anime4KUrl }).Count 1 'not downloaded again'
        Assert-Equal (Get-Item -LiteralPath $thinPath).LastWriteTimeUtc $thinTime 'not copied again'
        Assert-Equal (Get-TestText (P @($cfg, 'hikari-upscale.conf'))) "# my choice`n" 'choice kept on update'
        Assert-Equal @([regex]::Matches((Get-TestText (P @($cfg, 'input.conf'))), 'Ctrl\+1')).Count 1 'one Ctrl+1'
        Assert-Equal @((Read-HikariRecord $cfg).Files | Where-Object { $_ -like 'shaders/*' }).Count 16 'shaders still recorded'
        Assert-Equal @((Read-HikariRecord $cfg).Sums | Where-Object { $_ -like 'shaders/*' }).Count 16 'their hashes still recorded'
        # A shader changed: not the pinned Anime4K any more, downloaded and put back.
        Set-TestFile $thinPath 'changed'
        [void](Invoke-TestInstall $cand $art2 '20261006-100105')
        Assert-Equal @($script:FakeLog | Where-Object { $_ -eq $script:Anime4KUrl }).Count 2 'downloaded for the changed shader'
        Assert-Equal (Get-TestText $thinPath) '// fake Anime4K_Thin_HQ.glsl' 'refreshed'
        # A required shader missing: installed again (the same run reuses the download).
        Remove-Item -LiteralPath (P @($cfg, 'shaders', 'Anime4K_Restore_CNN_S.glsl'))
        [void](Invoke-TestInstall $cand $art2 '20261006-100110')
        Assert-Equal @($script:FakeLog | Where-Object { $_ -eq $script:Anime4KUrl }).Count 2 'cached in the same run'
        Assert-True (Test-Path -LiteralPath (P @($cfg, 'shaders', 'Anime4K_Restore_CNN_S.glsl'))) 'missing shader back'
        # Another version in the record: installed again too.
        $recPath = P @($cfg, 'hikari-installed.txt')
        Set-TestFile $recPath ((Get-TestText $recPath) -replace 'anime4k_version=4\.0\.1', 'anime4k_version=4.0.0')
        [void](Invoke-TestInstall $cand $art2 '20261006-100120')
        Assert-Equal (Read-HikariRecord $cfg).Values['anime4k_version'] '4.0.1' 'version updated'
        Assert-Equal @($script:FakeLog | Where-Object { $_ -eq $script:Anime4KUrl }).Count 2 'cached in the same run'
        Assert-Equal @($script:HikariWarnings | Where-Object { $_ -like '*mpv.conf turns Anime4K on*' }).Count 0 'FSRCNNX line is not Anime4K'

        # -Anime4K no on an update: left as it is, still recorded.
        [void](Invoke-TestInstall $cand $art '20261006-100200' 'no')
        Assert-Equal (Read-HikariRecord $cfg).Values['anime4k'] 'hikari' 'still managed'
        Assert-True (Test-Path -LiteralPath (P @($cfg, 'shaders', 'Anime4K_Clamp_Highlights.glsl'))) 'still there'

        [void](Uninstall-HikariTarget -Candidate $cand -Stamp '20261006-100300')
        Assert-Equal (Get-TestShaders (P @($cfg, 'shaders'))) 'FSRCNNX_x2_8-0-4-1.glsl' 'only the user shader is left'
        Assert-Equal (Get-TestText (P @($cfg, 'mpv.conf'))) "glsl-shaders=`"~~/shaders/FSRCNNX_x2_8-0-4-1.glsl`"`n" 'mpv.conf as before'
        Assert-True (Test-Path -LiteralPath (P @($cfg, 'hikari-upscale.conf'))) 'choice kept by default'
    }
    finally { $script:HikariDownloader = $savedDl }

    # A folder without shaders: hikari creates it and removes it again.
    $cfg2 = P @($d, 'mpv2')
    $cand2 = New-HikariCandidate -Env (New-FakeEnv $d) -Kind 'mpv' -Exe '' -ConfigDir $cfg2 -Portable $false
    [void](Invoke-TestInstall $cand2 $art '20261006-100400')
    Assert-Equal (Read-HikariRecord $cfg2).Values['shaders_preexisting'] 'no' 'shaders created by hikari'
    [void](Uninstall-HikariTarget -Candidate $cand2 -Stamp '20261006-100500')
    Assert-True (-not (Test-Path -LiteralPath (P @($cfg2, 'shaders')))) 'empty shaders folder removed'
}

Test-Case 'Anime4K: -Anime4K no, declined answers, -Anime4K yes and AnimeJaNai' {
    $d = New-TestDir 'a4k-choice'
    $art = New-FakeArtifacts (P @($d, 'dl'))
    $script:FakeDownloads.Remove($script:Anime4KUrl)
    $cfg = P @($d, 'mpv')
    $cand = New-HikariCandidate -Env (New-FakeEnv $d) -Kind 'mpv' -Exe '' -ConfigDir $cfg -Portable $false
    [void](Invoke-TestInstall $cand $art '20261006-110000' 'no')
    Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'shaders')))) 'nothing installed, nothing downloaded'
    Assert-Equal (Read-HikariRecord $cfg).Values['anime4k'] 'declined' 'declined'
    Assert-True (-not (Get-TestText (P @($cfg, 'input.conf'))).Contains('Ctrl+1')) 'no Anime4K keys'
    Assert-Equal (Get-TestText (P @($cfg, 'hikari-upscale.conf'))) (Get-HikariUpscaleConfText 'fast') 'conf still written (mpv.conf includes it)'
    # -Yes after a "no": the default is now no.
    [void](Invoke-TestInstall $cand $art '20261006-110100')
    Assert-Equal (Read-HikariRecord $cfg).Values['anime4k'] 'declined' 'still declined with -Yes'
    # Interactive: asked again (default no); answering yes installs it.
    $script:FakeDownloads[$script:Anime4KUrl] = (New-FakeAnime4KZip (P @($d, 'a4k2')))
    $script:Anime4KSha256 = Get-HikariFileSha256 $script:FakeDownloads[$script:Anime4KUrl]
    $script:Prompts = New-Object System.Collections.Generic.List[string]
    function Read-HikariLine { param([string]$Prompt) $script:Prompts.Add($Prompt); if ($Prompt -like 'Install Anime4K*') { return 'y' } return '' }
    $script:NonInteractive = $false
    try { [void](Invoke-TestInstall $cand $art '20261006-110200') }
    finally { Remove-Item Function:\Read-HikariLine; $script:NonInteractive = $true }
    Assert-True (@($script:Prompts | Where-Object { $_ -like 'Install Anime4K*`[y/N`]*' }).Count -eq 1) ('asked with default no: ' + [string]::Join(' | ', $script:Prompts))
    Assert-Equal (Read-HikariRecord $cfg).Values['anime4k'] 'hikari' 'installed after yes'
    # -Anime4K yes on a fresh folder, no question.
    $cfg3 = P @($d, 'mpv3')
    $cand3 = New-HikariCandidate -Env (New-FakeEnv $d) -Kind 'folder' -Exe '' -ConfigDir $cfg3 -Portable $false
    [void](Invoke-TestInstall $cand3 $art '20261006-110300' 'yes')
    Assert-Equal (Read-HikariRecord $cfg3).Values['anime4k'] 'hikari' 'forced yes'
    # AnimeJaNai: never, not even with -Anime4K yes; also recognised by its scripts.
    $script:FakeDownloads.Remove($script:Anime4KUrl)
    $art2 = [pscustomobject]@{ UoscDir = $art.UoscDir; ThumbfastFile = $art.ThumbfastFile; TempDir = (New-TestDir 'a4k-choice-tmp'); Anime4KDir = '' }
    $aj = P @($d, 'aj', 'portable_config')
    $candAj = New-HikariCandidate -Env (New-FakeEnv $d) -Kind 'AnimeJaNai' -Exe '' -ConfigDir $aj -Portable $true
    [void](Invoke-TestInstall $candAj $art2 '20261006-110400' 'yes')
    Assert-Equal (Read-HikariRecord $aj).Values['anime4k'] 'animejanai' 'AnimeJaNai skipped'
    Assert-True (-not (Test-Path -LiteralPath (P @($aj, 'shaders')))) 'no shaders for AnimeJaNai'
    Assert-True (-not (Get-TestText (P @($aj, 'input.conf'))).Contains('Ctrl+1')) 'Ctrl+1 left to AnimeJaNai'
    $ajLike = P @($d, 'aj-like')
    Set-TestFile (P @($ajLike, 'scripts', 'animejanai_v2.lua')) '--'
    $candLike = New-HikariCandidate -Env (New-FakeEnv $d) -Kind 'folder' -Exe '' -ConfigDir $ajLike -Portable $false
    [void](Invoke-TestInstall $candLike $art2 '20261006-110500')
    Assert-Equal (Read-HikariRecord $ajLike).Values['anime4k'] 'animejanai' 'AnimeJaNai scripts recognised'
}

Test-Case 'Anime4K installed by hand: left alone with -Yes, taken over with -Anime4K yes and given back on uninstall' {
    $d = New-TestDir 'a4k-manual'
    $art = New-FakeArtifacts (P @($d, 'dl'))
    $cfg = P @($d, 'mpv')
    Set-TestFile (P @($cfg, 'shaders', 'Anime4K_Restore_CNN_M.glsl')) '// mine'
    Set-TestFile (P @($cfg, 'shaders', 'Anime4K_Upscale_CNN_x2_M.glsl')) '// mine too'
    Set-TestFile (P @($cfg, 'shaders', 'other.glsl')) '// other'
    $inputConf = "# my keys`r`n" + $OfficialA4kKeys + "Ctrl+3 cycle sub`r`n"
    Set-TestFile (P @($cfg, 'input.conf')) $inputConf
    $cand = New-HikariCandidate -Env (New-FakeEnv $d) -Kind 'mpv' -Exe '' -ConfigDir $cfg -Portable $false

    [void](Invoke-TestInstall $cand $art '20261006-120000')
    Assert-Equal (Get-TestShaders (P @($cfg, 'shaders'))) 'Anime4K_Restore_CNN_M.glsl,Anime4K_Upscale_CNN_x2_M.glsl,other.glsl' 'nothing added or moved'
    Assert-Equal (Read-HikariRecord $cfg).Values['anime4k'] 'manual' 'state manual'
    Assert-True (@($script:HikariWarnings | Where-Object { $_ -like '*installed by hand*' }).Count -ge 1) 'warned'
    Assert-True (@($script:HikariWarnings | Where-Object { $_ -like '*does not know what those keys*' }).Count -eq 1) 'key clash explained'
    Assert-True ((Get-TestText (P @($cfg, 'input.conf'))).StartsWith($inputConf)) 'input.conf untouched'
    Assert-True (-not (Get-TestText (P @($cfg, 'input.conf'))).Contains('set-mode')) 'no hikari Anime4K keys'
    Assert-Equal (Get-TestText (P @($cfg, 'hikari-upscale.conf'))) (Get-HikariUpscaleConfText 'fast') 'conf written'

    # Interactive update: not asked again (the user already said no).
    $script:Prompts = New-Object System.Collections.Generic.List[string]
    function Read-HikariLine { param([string]$Prompt) $script:Prompts.Add($Prompt); return 'y' }
    $script:NonInteractive = $false
    try { [void](Invoke-TestInstall $cand $art '20261006-120100') }
    finally { Remove-Item Function:\Read-HikariLine; $script:NonInteractive = $true }
    Assert-Equal @($script:Prompts | Where-Object { $_ -like '*take care of it*' }).Count 0 'not asked again'

    [void](Invoke-TestInstall $cand $art '20261006-120200' 'yes')
    $shaders = Get-TestShaders (P @($cfg, 'shaders'))
    Assert-True ($shaders.Contains('other.glsl') -and $shaders.Contains('Anime4K_Clamp_Highlights.glsl')) 'hikari copy installed, other shader kept'
    Assert-Equal (Get-TestText (P @($cfg, 'shaders', 'Anime4K_Restore_CNN_M.glsl'))) '// fake Anime4K_Restore_CNN_M.glsl' 'hikari copy in place'
    Assert-Equal (Get-TestText (P @($cfg, 'shaders-desactivados', 'Anime4K_Restore_CNN_M.glsl'))) '// mine' 'user copy set aside'
    Assert-Equal (Get-TestText (P @($cfg, 'shaders-desactivados', 'Anime4K_Upscale_CNN_x2_M.glsl'))) '// mine too' 'both set aside'
    $rec = Read-HikariRecord $cfg
    Assert-Equal $rec.Values['anime4k'] 'hikari' 'managed now'
    Assert-Equal @($rec.Moved).Count 2 'moves recorded'
    Assert-Equal @($rec.Commented).Count 3 'commented lines recorded'
    $in = Get-TestText (P @($cfg, 'input.conf'))
    Assert-True ($in.Contains("`r`n# hikari: CTRL+1 no-osd change-list glsl-shaders set")) 'Ctrl+1 line turned off'
    Assert-True ($in.Contains("`r`n# hikari: CTRL+0 no-osd change-list glsl-shaders clr")) 'Ctrl+0 line turned off'
    Assert-True ($in.Contains("`r`nCtrl+3 cycle sub`r`n")) 'other Ctrl+3 binding untouched'
    Assert-True ($in.Contains('Ctrl+1  script-message-to hikari_upscale set-mode a')) 'hikari Ctrl+1'
    Assert-True ($in -notmatch 'set-mode c\r?\n') 'Ctrl+3 is the user''s: left alone'
    Assert-True (@($script:HikariWarnings | Where-Object { $_ -like 'Ctrl+3 is already bound*' }).Count -eq 1) 'Ctrl+3 reported'

    # Backup has the set-aside copies; update keeps the record.
    [void](Invoke-TestInstall $cand $art '20261006-120300')
    $rec = Read-HikariRecord $cfg
    Assert-Equal @($rec.Moved).Count 2 'moves kept on update'
    Assert-Equal @($rec.Commented).Count 3 'comments kept on update'
    Assert-Equal @([regex]::Matches((Get-TestText (P @($cfg, 'input.conf'))), '# hikari: ')).Count 3 'not commented twice'

    [void](Uninstall-HikariTarget -Candidate $cand -Stamp '20261006-120400')
    Assert-Equal (Get-TestShaders (P @($cfg, 'shaders'))) 'Anime4K_Restore_CNN_M.glsl,Anime4K_Upscale_CNN_x2_M.glsl,other.glsl' 'user shaders back, hikari ones gone'
    Assert-Equal (Get-TestText (P @($cfg, 'shaders', 'Anime4K_Restore_CNN_M.glsl'))) '// mine' 'the user''s own copy'
    Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'shaders-desactivados')))) 'empty shaders-desactivados removed'
    Assert-Equal (Get-TestText (P @($cfg, 'input.conf'))) $inputConf 'input.conf exactly as before'
}

Test-Case 'Anime4K installed by hand, interactive: take it over, keep the keys commented choice' {
    $d = New-TestDir 'a4k-manual-int'
    $art = New-FakeArtifacts (P @($d, 'dl'))
    $cfg = P @($d, 'mpv')
    Set-TestFile (P @($cfg, 'shaders', 'Anime4K_Clamp_Highlights.glsl')) '// mine'
    Set-TestFile (P @($cfg, 'input.conf')) $OfficialA4kKeys
    $cand = New-HikariCandidate -Env (New-FakeEnv $d) -Kind 'mpv' -Exe '' -ConfigDir $cfg -Portable $false
    $script:Prompts = New-Object System.Collections.Generic.List[string]
    function Read-HikariLine {
        param([string]$Prompt)
        $script:Prompts.Add($Prompt)
        if ($Prompt -like '*take care of it*') { return 'y' }
        if ($Prompt -like 'Turn those lines off*') { return 'n' }
        return ''
    }
    $script:NonInteractive = $false
    try { [void](Invoke-TestInstall $cand $art '20261006-130000') }
    finally { Remove-Item Function:\Read-HikariLine; $script:NonInteractive = $true }
    Assert-True (@($script:Prompts | Where-Object { $_ -like '*take care of it*`[y/N`]*' }).Count -eq 1) 'asked, default no'
    Assert-True (@($script:Prompts | Where-Object { $_ -like 'Turn those lines off*`[Y/n`]*' }).Count -eq 1) 'asked about the keys, default yes'
    Assert-Equal (Get-TestText (P @($cfg, 'shaders-desactivados', 'Anime4K_Clamp_Highlights.glsl'))) '// mine' 'set aside'
    $in = Get-TestText (P @($cfg, 'input.conf'))
    Assert-True ($in.StartsWith($OfficialA4kKeys)) 'keys left on (answered no)'
    Assert-True (-not $in.Contains('Ctrl+1  script-message-to')) 'so hikari does not bind them'
    Assert-True ($in.Contains('Ctrl+4  script-message-to hikari_upscale set-mode aa')) 'free keys are bound'
    Assert-Equal @((Read-HikariRecord $cfg).Commented).Count 0 'nothing recorded as commented'
}

# Anime4K's official Windows template (md/Template/GLSL_Windows_High-end): its
# mpv.conf has no final line break and turns mode A (HQ) on at start-up.
$TemplateMpvConf = "# Optimized shaders for higher-end GPU: Mode A (HQ)`r`nglsl-shaders=`"~~/shaders/Anime4K_Clamp_Highlights.glsl;~~/shaders/Anime4K_Restore_CNN_VL.glsl;~~/shaders/Anime4K_Upscale_CNN_x2_VL.glsl;~~/shaders/Anime4K_AutoDownscalePre_x2.glsl;~~/shaders/Anime4K_AutoDownscalePre_x4.glsl;~~/shaders/Anime4K_Upscale_CNN_x2_M.glsl`""

function New-ManualAnime4K {
    param([string]$Cfg)
    foreach ($n in $script:Anime4KRequired) { Set-TestFile (P @($Cfg, 'shaders', $n)) ('// mine ' + $n) }
    Set-TestFile (P @($Cfg, 'mpv.conf')) $TemplateMpvConf
    Set-TestFile (P @($Cfg, 'input.conf')) ("# Optimized shaders for higher-end GPU`r`n" + $OfficialA4kKeys)
}

Test-Case 'Anime4K by hand from the official template: its mpv.conf line is turned off and given back byte for byte' {
    $d = New-TestDir 'a4k-template'
    $art = New-FakeArtifacts (P @($d, 'dl'))
    $cfg = P @($d, 'mpv')
    New-ManualAnime4K $cfg
    $mpvBefore = Get-TestBytes (P @($cfg, 'mpv.conf'))
    $inputBefore = Get-TestBytes (P @($cfg, 'input.conf'))
    $cand = New-HikariCandidate -Env (New-FakeEnv $d) -Kind 'mpv' -Exe '' -ConfigDir $cfg -Portable $false
    [void](Invoke-TestInstall $cand $art '20261006-190000' 'yes')
    $mpv = Get-TestText (P @($cfg, 'mpv.conf'))
    Assert-True ($mpv.StartsWith("# Optimized shaders for higher-end GPU: Mode A (HQ)`r`n# hikari: glsl-shaders=`"~~/shaders/Anime4K_Clamp_Highlights.glsl;")) 'template line turned off'
    Assert-Equal @(Find-HikariAnime4KConfLines $mpv).Count 0 'no Anime4K line left on'
    $rec = Read-HikariRecord $cfg
    Assert-Equal @($rec.CommentedMpv).Count 1 'recorded'
    Assert-Equal $rec.CommentedMpv[0] ($TemplateMpvConf -split "`r`n")[1] 'the line itself'
    Assert-Equal @($rec.Commented).Count 3 'input.conf keys recorded'
    Assert-True (@($script:HikariWarnings | Where-Object { $_ -like 'mpv.conf turns Anime4K on*' }).Count -eq 1) 'reported'

    # Update: not turned off twice, record kept.
    [void](Invoke-TestInstall $cand $art '20261006-190100' 'yes')
    $mpv2 = Get-TestText (P @($cfg, 'mpv.conf'))
    Assert-Equal @([regex]::Matches($mpv2, '# hikari: ')).Count 1 'one prefix'
    Assert-True (-not $mpv2.Contains('# hikari: # hikari:')) 'never twice'
    Assert-Equal @((Read-HikariRecord $cfg).CommentedMpv).Count 1 'still recorded once'

    [void](Uninstall-HikariTarget -Candidate $cand -Stamp '20261006-190200')
    Assert-Equal ([Convert]::ToBase64String((Get-TestBytes (P @($cfg, 'mpv.conf'))))) ([Convert]::ToBase64String($mpvBefore)) 'mpv.conf byte for byte'
    Assert-Equal ([Convert]::ToBase64String((Get-TestBytes (P @($cfg, 'input.conf'))))) ([Convert]::ToBase64String($inputBefore)) 'input.conf byte for byte'
    Assert-Equal (Get-TestText (P @($cfg, 'shaders', 'Anime4K_Restore_CNN_VL.glsl'))) '// mine Anime4K_Restore_CNN_VL.glsl' 'own shaders back'

    # Interactive, "no" to the mpv.conf question: left on, not recorded.
    $cfg2 = P @($d, 'mpv2')
    New-ManualAnime4K $cfg2
    $cand2 = New-HikariCandidate -Env (New-FakeEnv $d) -Kind 'mpv' -Exe '' -ConfigDir $cfg2 -Portable $false
    $script:Prompts = New-Object System.Collections.Generic.List[string]
    function Read-HikariLine {
        param([string]$Prompt)
        $script:Prompts.Add($Prompt)
        if ($Prompt -like '*take care of it*') { return 'y' }
        if ($Prompt -like '*even with Apagado*') { return 'n' }
        return ''
    }
    $script:NonInteractive = $false
    try { [void](Invoke-TestInstall $cand2 $art '20261006-190300') }
    finally { Remove-Item Function:\Read-HikariLine; $script:NonInteractive = $true }
    Assert-True (@($script:Prompts | Where-Object { $_ -like '*even with Apagado*`[Y/n`]*' }).Count -eq 1) 'asked, yes by default'
    Assert-True ((Get-TestText (P @($cfg2, 'mpv.conf'))).StartsWith($TemplateMpvConf)) 'left on'
    Assert-Equal @((Read-HikariRecord $cfg2).CommentedMpv).Count 0 'nothing recorded'
}

Test-Case 'hikari-upscale.conf for Automatico: same bytes as hikari-upscale.lua writes' {
    $expected = "# Generated by hikari-upscale.lua. Mode: auto, quality: hq`nscript-opts-append=hikari_upscale-mode=auto`nscript-opts-append=hikari_upscale-quality=hq`n"
    Assert-Equal (Get-HikariUpscaleConfText 'hq' 'auto') $expected 'auto hq'
    Assert-Equal (Get-HikariUpscaleConfText 'fast' 'a;rm') (Get-HikariUpscaleConfText 'fast') 'unknown mode is off'
    $lua = Get-TestText (P @($RepoRoot, 'tests', 'test_upscale.lua'))
    Assert-True ($lua.Contains("'# Generated by hikari-upscale.lua. Mode: auto, quality: ' .. quality ..")) 'the Lua test checks the same text'
}

Test-Case 'Anime4K starts in Automatico when hikari installs it; the mode is kept on updates' {
    $d = New-TestDir 'a4k-auto'
    $art = New-FakeArtifacts (P @($d, 'dl'))
    $saved = $script:HikariGpuProbe
    try {
        $script:HikariGpuProbe = { @('NVIDIA GeForce RTX 3070') }
        # Fresh install: auto, quality from the card.
        $cfg = P @($d, 'mpv')
        $cand = New-HikariCandidate -Env (New-FakeEnv $d) -Kind 'mpv' -Exe '' -ConfigDir $cfg -Portable $false
        [void](Invoke-TestInstall $cand $art '20261007-100000')
        Assert-Equal (Get-TestText (P @($cfg, 'hikari-upscale.conf'))) (Get-HikariUpscaleConfText 'hq' 'auto') 'fresh: auto hq'
        # Update: the user's choice stays.
        $mine = "# Generated by hikari-upscale.lua. Mode: b, quality: fast`nglsl-shaders-clr`n"
        Set-TestFile (P @($cfg, 'hikari-upscale.conf')) $mine
        [void](Invoke-TestInstall $cand $art '20261007-100100')
        Assert-Equal (Get-TestText (P @($cfg, 'hikari-upscale.conf'))) $mine 'update: kept'
        # Missing on an update of an Anime4K of hikari's: written as auto.
        Remove-Item -LiteralPath (P @($cfg, 'hikari-upscale.conf'))
        [void](Invoke-TestInstall $cand $art '20261007-100200')
        Assert-Equal (Get-TestText (P @($cfg, 'hikari-upscale.conf'))) (Get-HikariUpscaleConfText 'hq' 'auto') 'missing: auto'

        # Declined first (conf off), then installed: the off conf is replaced by auto.
        $cfg2 = P @($d, 'mpv2')
        $cand2 = New-HikariCandidate -Env (New-FakeEnv $d) -Kind 'mpv' -Exe '' -ConfigDir $cfg2 -Portable $false
        [void](Invoke-TestInstall $cand2 $art '20261007-100300' 'no')
        Assert-Equal (Get-TestText (P @($cfg2, 'hikari-upscale.conf'))) (Get-HikariUpscaleConfText 'hq') 'declined: off'
        [void](Invoke-TestInstall $cand2 $art '20261007-100400' 'yes')
        Assert-Equal (Get-TestText (P @($cfg2, 'hikari-upscale.conf'))) (Get-HikariUpscaleConfText 'hq' 'auto') 'installed later: auto'

        # Installed by hand, left alone (off), then taken over: auto.
        $cfg3 = P @($d, 'mpv3')
        New-ManualAnime4K $cfg3
        $cand3 = New-HikariCandidate -Env (New-FakeEnv $d) -Kind 'mpv' -Exe '' -ConfigDir $cfg3 -Portable $false
        [void](Invoke-TestInstall $cand3 $art '20261007-100500')
        Assert-Equal (Read-HikariRecord $cfg3).Values['anime4k'] 'manual' 'left alone'
        Assert-Equal (Get-TestText (P @($cfg3, 'hikari-upscale.conf'))) (Get-HikariUpscaleConfText 'hq') 'manual: off'
        [void](Invoke-TestInstall $cand3 $art '20261007-100600' 'yes')
        Assert-Equal (Get-TestText (P @($cfg3, 'hikari-upscale.conf'))) (Get-HikariUpscaleConfText 'hq' 'auto') 'taken over: auto'
    }
    finally { $script:HikariGpuProbe = $saved }
}

Test-Case 'broken scripts (the error page of a failed download) are set aside and come back on uninstall' {
    $d = New-TestDir 'broken-scripts'
    $f = P @($d, 'probe')
    $cases = @(
        @("404: Not Found", $true), @("404: Not Found`n", $true), @("Not Found", $true), @("404 Not Found`r`n", $true),
        @("<!DOCTYPE html>`n<html>", $true), @("<html><body>", $true), @("<!doctype html>", $true),
        @("-- a script`n404: Not Found", $false), @("local x = 1", $false), @("", $false), @("Not Found here", $false))
    foreach ($c in $cases) {
        Set-TestFile $f $c[0]
        Assert-Equal (Test-HikariBrokenScript $f) $c[1] ('first line: ' + $c[0])
    }
    $art = New-FakeArtifacts (P @($d, 'dl'))
    $cfg = P @($d, 'mpv')
    Set-TestFile (P @($cfg, 'scripts', 'aniskip.lua')) "404: Not Found"
    Set-TestFile (P @($cfg, 'scripts', 'page.lua')) "<!DOCTYPE html>`n<html></html>`n"
    Set-TestFile (P @($cfg, 'scripts', 'good.lua')) "-- fine`n"
    Set-TestFile (P @($cfg, 'scripts', 'notes.txt')) "404: Not Found"
    $cand = New-HikariCandidate -Env (New-FakeEnv $d) -Kind 'mpv' -Exe '' -ConfigDir $cfg -Portable $false
    [void](Invoke-TestInstall $cand $art '20261007-110000' 'no')
    Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'scripts', 'aniskip.lua')))) 'aniskip set aside'
    Assert-Equal (Get-TestText (P @($cfg, 'scripts-desactivados', 'aniskip.lua'))) '404: Not Found' 'moved, not deleted'
    Assert-True (Test-Path -LiteralPath (P @($cfg, 'scripts-desactivados', 'page.lua'))) 'html page set aside'
    Assert-True (Test-Path -LiteralPath (P @($cfg, 'scripts', 'good.lua'))) 'good script kept'
    Assert-True (Test-Path -LiteralPath (P @($cfg, 'scripts', 'notes.txt'))) 'not a .lua: kept'
    Assert-Equal @((Read-HikariRecord $cfg).Broken).Count 2 'recorded'
    Assert-True (@($script:HikariWarnings | Where-Object { $_ -like '*error page of a failed download*' }).Count -eq 1) 'reported'
    # Update: nothing new, record kept.
    [void](Invoke-TestInstall $cand $art '20261007-110100' 'no')
    Assert-Equal @((Read-HikariRecord $cfg).Broken).Count 2 'kept on update'
    [void](Uninstall-HikariTarget -Candidate $cand -Stamp '20261007-110200')
    Assert-Equal (Get-TestText (P @($cfg, 'scripts', 'aniskip.lua'))) '404: Not Found' 'aniskip back'
    Assert-True (Test-Path -LiteralPath (P @($cfg, 'scripts', 'page.lua'))) 'page back'
    Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'scripts-desactivados')))) 'empty scripts-desactivados removed'
}

Test-Case 'Anime4K: an Anime4K line in mpv.conf is turned off on a fresh install too (-Yes)' {
    $d = New-TestDir 'a4k-confline'
    $art = New-FakeArtifacts (P @($d, 'dl'))
    $cfg = P @($d, 'mpv')
    $conf = "volume=50`n  glsl-shaders-append = `"~~/shaders/Anime4K_Clamp_Highlights.glsl`" # mine`n# glsl-shaders=`"~~/shaders/Anime4K_Thin_HQ.glsl`"`nglsl-shaders=`"~~/shaders/FSRCNNX.glsl`"`n"
    Set-TestFile (P @($cfg, 'mpv.conf')) $conf
    $cand = New-HikariCandidate -Env (New-FakeEnv $d) -Kind 'mpv' -Exe '' -ConfigDir $cfg -Portable $false
    [void](Invoke-TestInstall $cand $art '20261006-191000')
    $mpv = Get-TestText (P @($cfg, 'mpv.conf'))
    Assert-True ($mpv.StartsWith("volume=50`n# hikari:   glsl-shaders-append = `"~~/shaders/Anime4K_Clamp_Highlights.glsl`" # mine`n# glsl-shaders=`"~~/shaders/Anime4K_Thin_HQ.glsl`"`nglsl-shaders=`"~~/shaders/FSRCNNX.glsl`"`n")) ('only the Anime4K line: ' + $mpv)
    [void](Uninstall-HikariTarget -Candidate $cand -Stamp '20261006-191100')
    Assert-Equal (Get-TestText (P @($cfg, 'mpv.conf'))) $conf 'given back'
}

Test-Case 'Anime4K by hand: a failed download moves and changes nothing, the rest is installed' {
    $d = New-TestDir 'a4k-dlfail'
    $art = New-FakeArtifacts (P @($d, 'dl'))
    $script:FakeDownloads.Remove($script:Anime4KUrl)
    $script:DlCount = 0
    $savedDl = $script:HikariDownloader
    $script:HikariDownloader = { param([string]$Url, [string]$OutFile) if ($Url -eq $script:Anime4KUrl) { $script:DlCount++ }; & $savedDl $Url $OutFile }
    try {
        $cfgs = @((P @($d, 'mpv')), (P @($d, 'mpv2')))
        $i = 0
        foreach ($cfg in $cfgs) {
            New-ManualAnime4K $cfg
            $mpvBefore = Get-TestText (P @($cfg, 'mpv.conf'))
            $inputBefore = Get-TestText (P @($cfg, 'input.conf'))
            $cand = New-HikariCandidate -Env (New-FakeEnv $d) -Kind 'mpv' -Exe '' -ConfigDir $cfg -Portable $false
            $i++
            [void](Invoke-TestInstall $cand $art ('20261006-19200' + $i) 'yes')
            Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'shaders-desactivados')))) 'nothing moved'
            Assert-Equal (Get-TestText (P @($cfg, 'shaders', 'Anime4K_Clamp_Highlights.glsl'))) '// mine Anime4K_Clamp_Highlights.glsl' 'own shaders in place'
            Assert-True ((Get-TestText (P @($cfg, 'mpv.conf'))).StartsWith($mpvBefore)) 'mpv.conf line not turned off'
            Assert-True ((Get-TestText (P @($cfg, 'input.conf'))).StartsWith($inputBefore)) 'input.conf keys not turned off'
            Assert-True (Test-Path -LiteralPath (P @($cfg, 'scripts', 'hikari-palettes.lua'))) 'hikari installed'
            $rec = Read-HikariRecord $cfg
            Assert-Equal $rec.Values['anime4k'] 'failed' 'state failed'
            Assert-Equal (@($rec.Moved).Count + @($rec.Commented).Count + @($rec.CommentedMpv).Count) 0 'nothing recorded'
        }
        Assert-Equal $script:DlCount 1 'tried once per run, not once per folder'
    }
    finally { $script:HikariDownloader = $savedDl }
}

Test-Case 'Anime4K by hand: what was moved or turned off is in the record even if the install fails later' {
    $d = New-TestDir 'a4k-latefail'
    $art = New-FakeArtifacts (P @($d, 'dl'))
    $cfg = P @($d, 'mpv')
    New-ManualAnime4K $cfg
    $mpvBefore = Get-TestBytes (P @($cfg, 'mpv.conf'))
    $inputBefore = Get-TestBytes (P @($cfg, 'input.conf'))
    $cand = New-HikariCandidate -Env (New-FakeEnv $d) -Kind 'mpv' -Exe '' -ConfigDir $cfg -Portable $false
    function Update-HikariManagedFile { throw 'disk full' }
    try { Assert-Throws { Invoke-TestInstall $cand $art '20261006-193000' 'yes' } '*disk full*' 'later failure' }
    finally { Remove-Item Function:\Update-HikariManagedFile }
    $rec = Read-HikariRecord $cfg
    Assert-Equal @($rec.Moved).Count $script:Anime4KRequired.Count 'moves recorded'
    Assert-Equal @($rec.Commented).Count 3 'keys recorded'
    Assert-Equal @($rec.CommentedMpv).Count 1 'mpv.conf line recorded'
    Assert-Equal @($rec.Files | Where-Object { $_ -like 'shaders/*' }).Count 16 'hikari shaders recorded'
    [void](Uninstall-HikariTarget -Candidate $cand -Stamp '20261006-193100')
    Assert-Equal ([Convert]::ToBase64String((Get-TestBytes (P @($cfg, 'mpv.conf'))))) ([Convert]::ToBase64String($mpvBefore)) 'mpv.conf back'
    Assert-Equal ([Convert]::ToBase64String((Get-TestBytes (P @($cfg, 'input.conf'))))) ([Convert]::ToBase64String($inputBefore)) 'input.conf back'
    Assert-Equal (Get-TestText (P @($cfg, 'shaders', 'Anime4K_Upscale_CNN_x2_M.glsl'))) '// mine Anime4K_Upscale_CNN_x2_M.glsl' 'own shaders back'
    Assert-Equal (Get-TestShaders (P @($cfg, 'shaders'))) ([string]::Join(',', @($script:Anime4KRequired | Sort-Object))) 'hikari shaders gone'
}

Test-Case 'a first install that fails late: the retry still knows uosc, thumbfast and the user uosc.conf from before' {
    $d = New-TestDir 'first-latefail'
    $art = New-FakeArtifacts (P @($d, 'dl'))
    $cfg = P @($d, 'mpv')
    Set-TestFile (P @($cfg, 'script-opts', 'uosc.conf')) 'timeline_style=bar'
    $cand = New-HikariCandidate -Env (New-FakeEnv $d) -Kind 'mpv' -Exe '' -ConfigDir $cfg -Portable $false
    function Update-HikariManagedFile { throw 'disk full' }
    try { Assert-Throws { Invoke-TestInstall $cand $art '20261031-100000' 'yes' } '*disk full*' 'later failure' }
    finally { Remove-Item Function:\Update-HikariManagedFile }
    $rec = Read-HikariRecord $cfg
    Assert-Equal ($rec.Values['uosc_preexisting'] + '|' + $rec.Values['uosc_conf_preexisting']) 'no|yes' 'what was there before, recorded before the failure'
    [void](Invoke-TestInstall $cand $art '20261031-100100' 'yes')
    [void](Uninstall-HikariTarget -Candidate $cand -Stamp '20261031-100200')
    Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'scripts', 'uosc')))) 'no uosc left'
    Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'scripts', 'thumbfast.lua')))) 'no thumbfast left'
    Assert-Equal (Get-TestText (P @($cfg, 'script-opts', 'uosc.conf'))) 'timeline_style=bar' 'the user uosc.conf back'
}

Test-Case 'uninstall keeps scripts-desactivados when it holds only a link' {
    $d = New-TestDir 'aside-link'
    $art = New-FakeArtifacts (P @($d, 'dl'))
    $cfg = P @($d, 'mpv')
    $cand = New-HikariCandidate -Env (New-FakeEnv $d) -Kind 'mpv' -Exe '' -ConfigDir $cfg -Portable $false
    [void](Invoke-TestInstall $cand $art '20261031-110000' 'yes')
    $aside = P @($cfg, 'scripts-desactivados')
    Set-TestFile (P @($d, 'mine', 'a.lua')) '--'
    New-Item -ItemType Directory -Path $aside -Force | Out-Null
    if (-not (New-TestFolderLink -Path (P @($aside, 'mine')) -Target (P @($d, 'mine')))) { Write-Host '     (links not available, skipped)'; return }
    [void](Uninstall-HikariTarget -Candidate $cand -Stamp '20261031-110100')
    Assert-True (Test-Path -LiteralPath (P @($aside, 'mine', 'a.lua'))) 'the folder and its link are kept'
}

Test-Case 'uninstall from a folder that does not exist (a typo in -Target): a warning, nothing done' {
    $d = New-TestDir 'uninstall-missing'
    $cfg = P @($d, 'mvp')
    $cand = New-HikariCandidate -Env (New-FakeEnv $d) -Kind 'folder' -Exe '' -ConfigDir $cfg -Portable $false
    Assert-Equal (Uninstall-HikariTarget -Candidate $cand -Stamp '20261031-130000') '' 'no backup'
    Assert-True (@($script:HikariWarnings | Where-Object { $_ -like '*does not exist*' }).Count -eq 1) 'said so'
    Assert-True (-not (Test-Path -LiteralPath $cfg)) 'nothing created'
}

Test-Case 'record entries added on the way: a record is started when there is none and kept valid' {
    $d = New-TestDir 'rec-add'
    Add-HikariRecordEntries -ConfigDir $d -Entries @('a4k_commented_mpv=glsl-shaders="~~/shaders/Anime4K_A.glsl"', 'file=shaders/Anime4K_A.glsl')
    $rec = Read-HikariRecord $d
    Assert-Equal @($rec.CommentedMpv).Count 1 'commented'
    Assert-Equal @($rec.Files).Count 1 'file'
    Set-TestFile (P @($d, 'hikari-installed.txt')) "anime4k=hikari"
    Add-HikariRecordEntries -ConfigDir $d -Entries @("a4k_commented=Ctrl+1`tcycle pause")
    $rec = Read-HikariRecord $d
    Assert-Equal $rec.Values['anime4k'] 'hikari' 'value kept, line break added'
    Assert-Equal $rec.Commented[0] "Ctrl+1`tcycle pause" 'a tab is allowed'
    Assert-True (-not (Test-HikariRecordableLine ('x' * 4001))) 'too long'
    Assert-True (-not (Test-HikariRecordableLine "a`rb")) 'control character'
}

Test-Case 'block removal gives back a missing final line break, only when the block is still last' {
    $text = Set-HikariBlockText -Text "a=1`r`nb=2" -BlockLines @('x') -Name 'mpv.conf'
    Assert-Equal (Remove-HikariBlockText -Text $text -Name 'mpv.conf' -NoFinalEol) "a=1`r`nb=2" 'as before'
    Assert-Equal (Remove-HikariBlockText -Text $text -Name 'mpv.conf') "a=1`r`nb=2`r`n" 'without the flag the line break stays'
    Assert-Equal (Remove-HikariBlockText -Text ($text + "c=3") -Name 'mpv.conf' -NoFinalEol) "a=1`r`nb=2`r`nc=3" 'lines after the block: untouched'
    $d = New-TestDir 'final-eol'
    Set-TestFile (P @($d, 'f.conf')) 'a=1'
    Assert-Equal (Get-HikariFinalEolState (P @($d, 'f.conf'))) 'no' 'no line break'
    Set-TestFile (P @($d, 'f.conf')) "a=1`n"
    Assert-Equal (Get-HikariFinalEolState (P @($d, 'f.conf'))) 'yes' 'line break'
    Assert-Equal (Get-HikariFinalEolState (P @($d, 'none.conf'))) 'yes' 'missing file'
}

Test-Case 'name patterns end at the end of the name (\z)' {
    Assert-True (Test-HikariOwnShaderPath 'shaders/Anime4K_Clamp_Highlights.glsl') 'plain name'
    Assert-True (-not (Test-HikariOwnShaderPath "shaders/Anime4K_Clamp_Highlights.glsl`n")) 'no final line break'
    Assert-True (-not ("Anime4K_A.glsl`n" -cmatch $script:Anime4KPattern)) 'pattern'
    Assert-True (-not (Test-HikariRecordPath "a/..`n")) 'record path'
    Assert-True (Test-HikariAnime4KConfLine 'glsl-shaders-set="~~/shaders/Anime4K_A.glsl"') 'set'
    Assert-True (-not (Test-HikariAnime4KConfLine '# glsl-shaders="~~/shaders/Anime4K_A.glsl"')) 'commented'
    Assert-True (-not (Test-HikariAnime4KConfLine 'glsl-shaders="~~/shaders/FSRCNNX.glsl"')) 'other shaders'
}

Test-Case 'Anime4K zip: only Anime4K_*.glsl at its root is taken; a zip without the needed shaders is refused' {
    $d = New-TestDir 'a4k-zip'
    $zip = New-FakeAnime4KZip (P @($d, 'z')) -Hostile
    $dest = P @($d, 'out', 'anime4k')
    Expand-HikariAnime4K -Zip $zip -Destination $dest
    $names = @(Get-ChildItem -LiteralPath (P @($d, 'out')) -Recurse -Force | ForEach-Object { $_.Name })
    Assert-True (-not ($names -contains 'evil.lua')) 'no other files'
    Assert-True (-not ($names -contains 'Anime4K_Nested.glsl')) 'nothing from folders'
    Assert-True (-not ($names -contains 'Anime4K_Up.glsl')) 'nothing from ../'
    Assert-True (-not ($names -contains 'Anime4K_x.glsl.lua')) 'exact extension'
    Assert-True (-not (Test-Path -LiteralPath (P @($d, 'out', 'sub')))) 'no folder created'
    Assert-Equal @(Get-ChildItem -LiteralPath $dest -File).Count ($script:Anime4KRequired.Count + 2) 'only the shaders'
    $bad = New-FakeAnime4KZip (P @($d, 'z2')) -Missing 'Anime4K_Restore_CNN_VL.glsl'
    Assert-Throws { Expand-HikariAnime4K -Zip $bad -Destination (P @($d, 'out2')) } '*Anime4K_Restore_CNN_VL.glsl*' 'missing shader'
    # A wrong hash: never extracted, nothing installed.
    $art = New-FakeArtifacts (P @($d, 'dl'))
    $script:Anime4KSha256 = 'c' * 64
    $cfg = P @($d, 'mpv')
    $cand = New-HikariCandidate -Env (New-FakeEnv $d) -Kind 'mpv' -Exe '' -ConfigDir $cfg -Portable $false
    [void](Invoke-TestInstall $cand $art '20261006-140000')
    Assert-True (@($script:HikariWarnings | Where-Object { $_ -like 'Could not get Anime4K*SHA256*run the installer again*' }).Count -eq 1) ('warned: ' + [string]::Join(' | ', $script:HikariWarnings))
    Assert-True (-not (Test-Path -LiteralPath (P @($art.TempDir, 'anime4k')))) 'not extracted'
    Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'shaders')))) 'no shaders'
    Assert-True (Test-Path -LiteralPath (P @($cfg, 'scripts', 'hikari-upscale.lua'))) 'the rest of hikari installed'
    $rec = Read-HikariRecord $cfg
    Assert-Equal $rec.Values['anime4k'] 'failed' 'state failed'
    Assert-Equal $rec.Values['anime4k_version'] '' 'no version'
    Assert-True (-not (Get-TestText (P @($cfg, 'input.conf'))).Contains('set-mode')) 'no Anime4K keys'
    # Next time it is offered again, yes by default.
    $script:Anime4KSha256 = Get-HikariFileSha256 $script:FakeDownloads[$script:Anime4KUrl]
    $script:Prompts = New-Object System.Collections.Generic.List[string]
    function Read-HikariLine { param([string]$Prompt) $script:Prompts.Add($Prompt); return '' }
    $script:NonInteractive = $false
    $art2 = [pscustomobject]@{ UoscDir = $art.UoscDir; ThumbfastFile = $art.ThumbfastFile; TempDir = (New-TestDir 'a4k-zip-run2'); Anime4KDir = '' }
    try { [void](Invoke-TestInstall $cand $art2 '20261006-140100') }
    finally { Remove-Item Function:\Read-HikariLine; $script:NonInteractive = $true }
    Assert-True (@($script:Prompts | Where-Object { $_ -like 'Install Anime4K*`[Y/n`]*' }).Count -eq 1) ('asked, default yes: ' + [string]::Join(' | ', $script:Prompts))
    Assert-Equal (Read-HikariRecord $cfg).Values['anime4k'] 'hikari' 'installed now'
}

Test-Case 'hostile record entries for Anime4K are ignored' {
    $d = New-TestDir 'a4k-hostile'
    $art = New-FakeArtifacts (P @($d, 'dl'))
    $top = P @($d, 'top')
    $cfg = P @($top, 'cfg')
    Set-TestFile (P @($top, 'Anime4K_Evil.glsl')) 'keep'
    Set-TestFile (P @($cfg, 'shaders', 'mine.glsl')) 'keep'
    Set-TestFile (P @($cfg, 'shaders-desactivados', 'Anime4K_X.glsl')) 'aside'
    Set-TestFile (P @($cfg, 'input.conf')) "# hikari: Ctrl+9 cycle pause`n# hikari: Ctrl+1 cycle pause`n"
    Set-TestFile (P @($cfg, 'mpv.conf')) "# hikari: volume=50`n# hikari: glsl-shaders=`"~~/shaders/Anime4K_A.glsl`"`n"
    $cand = New-HikariCandidate -Env (New-FakeEnv $d) -Kind 'mpv' -Exe '' -ConfigDir $cfg -Portable $false
    [void](Invoke-TestInstall $cand $art '20261006-150000' 'no')
    $hostile = @(
        'file=shaders/../../Anime4K_Evil.glsl', 'file=shaders/mine.glsl', 'file=../Anime4K_Evil.glsl',
        'a4k_moved=shaders-desactivados/Anime4K_X.glsl|scripts/x.lua', 'a4k_moved=shaders-desactivados/Anime4K_X.glsl|../Anime4K_X.glsl',
        'a4k_moved=scripts/a.lua|shaders/a.glsl', 'a4k_moved=a|b|c'
    )
    $recPath = P @($cfg, 'hikari-installed.txt')
    Set-TestFile $recPath ((Get-TestText $recPath) + [string]::Join("`r`n", $hostile) + "`r`na4k_commented=Ctrl+9 cycle pause`r`na4k_commented=Ctrl+1 cycle pause`r`na4k_commented_mpv=volume=50`r`n")
    $rec = Read-HikariRecord $cfg
    Assert-Equal @($rec.Moved).Count 0 'no hostile move kept'
    Assert-Equal @($rec.Commented).Count 2 'comment entries read (checked again before use)'
    [void](Uninstall-HikariTarget -Candidate $cand -Stamp '20261006-150100')
    Assert-Equal (Get-TestText (P @($top, 'Anime4K_Evil.glsl'))) 'keep' 'outside file kept'
    Assert-Equal (Get-TestText (P @($cfg, 'shaders', 'mine.glsl'))) 'keep' 'user shader kept'
    Assert-Equal (Get-TestText (P @($cfg, 'shaders-desactivados', 'Anime4K_X.glsl'))) 'aside' 'nothing moved'
    Assert-Equal (Get-TestText (P @($cfg, 'input.conf'))) "# hikari: Ctrl+9 cycle pause`n# hikari: Ctrl+1 cycle pause`n" 'lines that are not Anime4K keys stay commented'
    Assert-Equal (Get-TestText (P @($cfg, 'mpv.conf'))) "# hikari: volume=50`n# hikari: glsl-shaders=`"~~/shaders/Anime4K_A.glsl`"`n" 'mpv.conf: only recorded Anime4K lines come back'
}

Test-Case 'backups: only the 3 newest of this folder are kept, plus the first one; nothing else is touched' {
    $d = New-TestDir 'rotate'
    $cfg = P @($d, 'mpv')
    Set-TestFile (P @($cfg, 'mpv.conf')) 'x=1'
    $mk = { param([string]$Name) Set-TestFile (P @($d, $Name, 'mpv.conf')) 'old' }
    foreach ($n in @('mpv-respaldo-hikari-20250101-000000', 'mpv-respaldo-hikari-20250201-000000', 'mpv-respaldo-hikari-20250301-000000',
            'mpv-respaldo-hikari-20250301-000000-2', 'mpv-respaldo-hikari-20250301-000000-10',
            'mpvnet-respaldo-hikari-20240101-000000', 'mpv-respaldo-hikari-2025', 'mpv-respaldo-hikari-20240101-000000-copia', 'otra')) { & $mk $n }
    Set-TestFile (P @($d, 'mpv-respaldo-hikari-20230101-000000')) 'a file, not a folder'
    [void](New-HikariBackup -ConfigDir $cfg -Stamp '20261006-160000')
    Remove-HikariOldBackups -ConfigDir $cfg -Protect @((P @($d, 'mpv-respaldo-hikari-20250101-000000')), '::bad path::')
    $left = @(Get-ChildItem -LiteralPath $d -Force | ForEach-Object { $_.Name } | Sort-Object)
    $want = @('mpv', 'mpv-respaldo-hikari-20230101-000000', 'mpv-respaldo-hikari-20250101-000000', 'mpv-respaldo-hikari-20250301-000000-10',
        'mpv-respaldo-hikari-20250301-000000-2', 'mpv-respaldo-hikari-2025', 'mpv-respaldo-hikari-20240101-000000-copia',
        'mpv-respaldo-hikari-20261006-160000', 'mpvnet-respaldo-hikari-20240101-000000', 'otra') | Sort-Object
    Assert-Equal ([string]::Join(',', $left)) ([string]::Join(',', $want)) 'kept'
    Assert-True (@($script:HikariWarnings).Count -eq 0) 'no warnings'
    # Through an install: the record's first backup survives every update.
    $d2 = New-TestDir 'rotate-install'
    $art = New-FakeArtifacts (P @($d2, 'dl'))
    $cfg2 = P @($d2, 'mpv')
    Set-TestFile (P @($cfg2, 'mpv.conf')) "volume=50`n"
    $cand = New-HikariCandidate -Env (New-FakeEnv $d2) -Kind 'mpv' -Exe '' -ConfigDir $cfg2 -Portable $false
    $first = Invoke-TestInstall $cand $art '20261006-170000' 'no'
    foreach ($i in 1..5) { [void](Invoke-TestInstall $cand $art ('20261006-17000' + $i) 'no') }
    $backups = @(Get-ChildItem -LiteralPath $d2 -Directory | Where-Object { $_.Name -like 'mpv-respaldo-hikari-*' } | ForEach-Object { $_.Name } | Sort-Object)
    Assert-Equal ([string]::Join(',', $backups)) 'mpv-respaldo-hikari-20261006-170000,mpv-respaldo-hikari-20261006-170003,mpv-respaldo-hikari-20261006-170004,mpv-respaldo-hikari-20261006-170005' 'first + 3 newest'
    Assert-Equal (Get-TestText (P @($first, 'mpv.conf'))) "volume=50`n" 'first backup has the config from before hikari'
    $linked = $true
    try { New-Item -ItemType SymbolicLink -Path (P @($d2, 'mpv-respaldo-hikari-20000101-000000')) -Target (P @($d2, 'dl')) | Out-Null }
    catch { $linked = $false }
    if ($linked) {
        Remove-HikariOldBackups -ConfigDir $cfg2 -Keep 1
        Assert-True (Test-Path -LiteralPath (P @($d2, 'dl', 'thumbfast-src.lua'))) 'a link is never followed or removed'
        Assert-True (Test-Path -LiteralPath (P @($d2, 'mpv-respaldo-hikari-20000101-000000'))) 'link left'
    }
}

Test-Case 'backups: the one from before the first install is marked and kept for good, also after uninstalling' {
    $d = New-TestDir 'rotate-mark'
    $art = New-FakeArtifacts (P @($d, 'dl'))
    $cfg = P @($d, 'mpv')
    Set-TestFile (P @($cfg, 'mpv.conf')) "volume=50`n"
    $cand = New-HikariCandidate -Env (New-FakeEnv $d) -Kind 'mpv' -Exe '' -ConfigDir $cfg -Portable $false
    $first = Invoke-TestInstall $cand $art '20261006-200000' 'no'
    Assert-True (Test-Path -LiteralPath (P @($first, 'hikari-backup-original.txt'))) 'marked'
    [void](Invoke-TestInstall $cand $art '20261006-200001' 'no')
    [void](Uninstall-HikariTarget -Candidate $cand -Stamp '20261006-200002')
    # Installed again without a record: an original already exists, so no new mark.
    $again = Invoke-TestInstall $cand $art '20261006-200003' 'no'
    Assert-True (-not (Test-Path -LiteralPath (P @($again, 'hikari-backup-original.txt')))) 'only one original'
    Assert-True ((Read-HikariRecord $cfg).Values['first_backup'] -ne $first) 'the record no longer names it'
    foreach ($i in 4..9) { [void](Invoke-TestInstall $cand $art ('20261006-20000' + $i) 'no') }
    Assert-True (Test-Path -LiteralPath $first) 'original kept by its mark'
    Assert-Equal (Get-TestText (P @($first, 'mpv.conf'))) "volume=50`n" 'with the config from before hikari'
    $backups = @(Get-ChildItem -LiteralPath $d -Directory | Where-Object { $_.Name -like 'mpv-respaldo-hikari-*' } | ForEach-Object { $_.Name } | Sort-Object)
    Assert-Equal ([string]::Join(',', $backups)) 'mpv-respaldo-hikari-20261006-200000,mpv-respaldo-hikari-20261006-200003,mpv-respaldo-hikari-20261006-200007,mpv-respaldo-hikari-20261006-200008,mpv-respaldo-hikari-20261006-200009' 'original, first of the second install (record) and the 3 newest'
    # Updates never mark (there is a record).
    foreach ($b in $backups) {
        if ($b -ne 'mpv-respaldo-hikari-20261006-200000') { Assert-True (-not (Test-Path -LiteralPath (P @($d, $b, 'hikari-backup-original.txt')))) ($b + ' not marked') }
    }
}

Test-Case 'uninstall without uosc: an osc=no of the user is reported; -Yes only warns' {
    $d = New-TestDir 'osc-orphan'
    $art = New-FakeArtifacts (P @($d, 'dl'))
    $cfg = P @($d, 'mpv')
    $conf = "osc=no # mine`nvolume=50`n"
    Set-TestFile (P @($cfg, 'mpv.conf')) $conf
    $cand = New-HikariCandidate -Env (New-FakeEnv $d) -Kind 'mpv' -Exe '' -ConfigDir $cfg -Portable $false
    [void](Invoke-TestInstall $cand $art '20261006-180000' 'no')
    [void](Uninstall-HikariTarget -Candidate $cand -Stamp '20261006-180100')
    Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'scripts', 'uosc')))) 'uosc removed (default)'
    Assert-True (@($script:HikariWarnings | Where-Object { $_ -like '*"osc=no # mine"*no on-screen controls*' }).Count -eq 1) 'warned'
    Assert-True (@($script:HikariWarnings | Where-Object { $_ -like 'Left as it is*' }).Count -eq 1) 'and left as it is'
    Assert-Equal (Get-TestText (P @($cfg, 'mpv.conf'))) $conf 'line untouched with -Yes'

    # Interactive: turn it off.
    [void](Invoke-TestInstall $cand $art '20261006-180200' 'no')
    function Read-HikariLine { param([string]$Prompt) if ($Prompt -like 'Turn that line off*`[Y/n`]*') { return '' } return '' }
    $script:NonInteractive = $false
    try { [void](Uninstall-HikariTarget -Candidate $cand -Stamp '20261006-180300') }
    finally { Remove-Item Function:\Read-HikariLine; $script:NonInteractive = $true }
    Assert-Equal (Get-TestText (P @($cfg, 'mpv.conf'))) "# hikari: osc=no # mine`nvolume=50`n" 'turned off'

    # An interface set aside and not given back: offered again first.
    Set-TestFile (P @($cfg, 'mpv.conf')) "osc=false`n"
    Set-TestFile (P @($cfg, 'scripts', 'modernz.lua')) '-- modernz'
    [void](Invoke-TestInstall $cand $art '20261006-180400' 'no')
    $script:Prompts = New-Object System.Collections.Generic.List[string]
    function Read-HikariLine {
        param([string]$Prompt)
        $script:Prompts.Add($Prompt)
        if ($Prompt -like 'Move back the interfaces*so there are controls*') { return 'y' }
        if ($Prompt -like 'Move back the interfaces*') { return 'n' }
        return ''
    }
    $script:NonInteractive = $false
    try { [void](Uninstall-HikariTarget -Candidate $cand -Stamp '20261006-180500') }
    finally { Remove-Item Function:\Read-HikariLine; $script:NonInteractive = $true }
    Assert-True (Test-Path -LiteralPath (P @($cfg, 'scripts', 'modernz.lua'))) 'interface back'
    Assert-Equal @($script:Prompts | Where-Object { $_ -like 'Turn that line off*' }).Count 0 'no need to turn osc=no off'
    Assert-Equal (Get-TestText (P @($cfg, 'mpv.conf'))) "osc=false`n" 'osc=false kept for modernz'

    # uosc kept: nothing to say.
    Set-TestFile (P @($cfg, 'mpv.conf')) "no-osc`n"
    Remove-Item -LiteralPath (P @($cfg, 'scripts', 'modernz.lua'))
    Set-TestFile (P @($cfg, 'scripts', 'uosc', 'main.lua')) '-- mine'
    [void](Invoke-TestInstall $cand $art '20261006-180600' 'no')
    $script:HikariWarnings.Clear()
    [void](Uninstall-HikariTarget -Candidate $cand -Stamp '20261006-180700')
    Assert-Equal @($script:HikariWarnings | Where-Object { $_ -like '*on-screen controls*' }).Count 0 'uosc there before: kept, no warning'
}

# ---------------------------------------------------------------------------
# Installed version (-Version, menu option 3)
# ---------------------------------------------------------------------------

# Every file under $Dir with its hash, to show that a run changed nothing.
function Get-TreeState {
    param([string]$Dir)
    if (-not (Test-Path -LiteralPath $Dir)) { return '' }
    $items = @(Get-ChildItem -LiteralPath $Dir -Recurse -Force | ForEach-Object {
            $rel = Get-HikariRelativePath -Path $_.FullName -Root $Dir
            if ($_.PSIsContainer) { $rel } else { $rel + ' ' + (Get-HikariFileSha256 $_.FullName) }
        } | Sort-Object)
    return [string]::Join("`n", $items)
}

# Runs $Body with Write-HikariInfo collecting its lines; returns them.
function Get-InfoLines {
    param([scriptblock]$Body)
    $script:InfoLines = New-Object System.Collections.Generic.List[string]
    function Write-HikariInfo { param([string]$Message) $script:InfoLines.Add($Message) }
    try { & $Body } finally { Remove-Item Function:\Write-HikariInfo }
    return $script:InfoLines.ToArray()
}

Test-Case 'version: only X.Y.Z, dev and preview-<commit> are shown; versions compare as numbers' {
    foreach ($v in @('0.6.0', '10.20.300', 'dev', 'preview-abc1234', ('preview-' + ('f' * 40)))) {
        Assert-True (Test-HikariVersionText $v) $v
    }
    foreach ($v in @('', '0.6', '0.6.0.1', "0.6.0`n", '0.6.0 ', 'v0.6.0', 'DEV', 'dev2', 'preview-ABC1234', 'preview-abc',
            ('0.6.' + [char]0x0663), '1234567890.0.0', '0.6.0$(calc)', ('0.6.0' + [char]27 + '[2J'))) {
        Assert-True (-not (Test-HikariVersionText $v)) ('refused: ' + $v)
    }
    Assert-Equal (Compare-HikariVersion '0.10.0' '0.9.9') 1 '0.10.0 > 0.9.9'
    Assert-Equal (Compare-HikariVersion '0.6.0' '0.7.0') (-1) 'older'
    Assert-Equal (Compare-HikariVersion '0.07.0' '0.7.0') 0 'leading zero'
}

Test-Case 'version: each folder found and each -Target, compared with this installer; nothing changed' {
    Reset-Fake
    $d = New-TestDir 'version-show'
    $base = P @($d, 'machine')
    $env1 = New-FakeEnv $base
    # mpv.net installed with hikari 0.6.0, %APPDATA%\mpv with sosc, a -Target with
    # hikari files but no record, another one empty.
    Set-TestFile (P @($base, 'Local', 'Programs', 'mpv.net', 'mpvnet.exe'))
    $net = P @($base, 'Roaming', 'mpv.net')
    Set-TestFile (P @($net, 'hikari-installed.txt')) "# record`r`nhikari_version=0.6.0`r`n"
    $mpv = P @($base, 'Roaming', 'mpv')
    Set-TestFile (P @($mpv, 'sosc-installed.txt')) "sosc_version=0.3.0`n"
    $manual = P @($d, 'manual')
    Set-TestFile (P @($manual, 'scripts', 'hikari-skip.lua')) '--'
    $empty = P @($d, 'empty')
    # sosc and hikari files without a record: sosc, as hikari.sh says.
    $both = P @($d, 'both')
    Set-TestFile (P @($both, 'scripts', 'hikari-skip.lua')) '--'
    Set-TestFile (P @($both, 'sosc-installed.txt')) "sosc_version=0.3.0`n"
    $before = Get-TreeState $d
    $saved = $script:HikariVersion
    try {
        $script:HikariVersion = '0.7.0'
        $lines = Get-InfoLines { Show-HikariVersions -Env $env1 -Paths @($manual, $empty, $net, $both) }
        Assert-Equal $lines[0] 'This installer: hikari 0.7.0' 'installer'
        Assert-True ($lines -contains ('mpv.net (' + $net + '): hikari 0.6.0 (older than this installer)')) ('mpv.net: ' + [string]::Join(' | ', $lines))
        Assert-True ($lines -contains ('config folder (' + $mpv + '): sosc (the name of hikari until v0.3.0)')) 'sosc'
        Assert-True ($lines -contains ('config folder (' + $manual + '): hikari files without an installer record')) 'manual'
        Assert-True ($lines -contains ('config folder (' + $empty + '): not installed')) 'empty -Target'
        Assert-True ($lines -contains ('config folder (' + $both + '): sosc (the name of hikari until v0.3.0)')) 'sosc and hikari files'
        Assert-Equal $lines.Count 6 'a -Target already found is listed once'
        foreach ($pair in @(@('0.7.0', 'hikari 0.7.0 (the same as this installer)'), @('0.10.0', 'hikari 0.10.0 (newer than this installer)'),
                @('preview-abc1234', 'hikari preview-abc1234'), @('dev', 'hikari dev'), @('0.6.0$(calc)', 'hikari, unknown version'))) {
            Set-TestFile (P @($net, 'hikari-installed.txt')) ("hikari_version=" + $pair[0] + "`n")
            $lines = Get-InfoLines { Show-HikariVersions -Env (New-FakeEnv $base) }
            Assert-Equal $lines[1] ('mpv.net (' + $net + '): ' + $pair[1]) $pair[0]
        }
        Set-TestFile (P @($net, 'hikari-installed.txt')) "# record`r`nhikari_version=0.6.0`r`n"
        $script:HikariVersion = 'dev'
        $lines = Get-InfoLines { Show-HikariVersions -Env (New-FakeEnv $base) }
        Assert-Equal $lines[0] 'This installer: hikari dev' 'repository copy'
        Assert-Equal $lines[1] ('mpv.net (' + $net + '): hikari 0.6.0') 'no comparison with dev'
        Set-HikariLanguage 'es'
        try { $lines = Get-InfoLines { Show-HikariVersions -Env (New-FakeEnv $base) } }
        finally { Set-HikariLanguage 'en' }
        Assert-Equal $lines[0] 'Este instalador: hikari dev' 'Spanish'
        Assert-True ($lines -contains ('carpeta de configuraci' + [char]0xF3 + 'n (' + $mpv + '): sosc (el nombre de hikari hasta la v0.3.0)')) 'Spanish, decoded'
    }
    finally { $script:HikariVersion = $saved }
    Assert-Equal (Get-TreeState $d) $before 'nothing written, not even a write test'
    $lines = Get-InfoLines { Show-HikariVersions -Env (New-FakeEnv (P @($d, 'nothing'))) }
    Assert-Equal $lines[1] 'No mpv config folder found.' 'nothing found'
}

Test-Case 'version: X.Y.Z+dev.<commit> is shown, and compared by the release it is made on' {
    foreach ($v in @('0.10.0+dev.abc1234', ('0.10.0+dev.' + ('f' * 40)), '10.20.300+dev.0123456')) {
        Assert-True (Test-HikariVersionText $v) $v
    }
    foreach ($v in @('0.10.0+dev.', '0.10.0+dev.XYZ', '0.10.0+dev.ABC1234', '0.10+dev.abc1234', '0.10.0+foo.abc1234',
            '0.10.0+dev.abc123', ('0.10.0+dev.' + ('f' * 41)), '0.10.0-dev.abc1234', '1234567890.0.0+dev.abc1234',
            '0.10.0+dev.abc1234+dev.abc1234', '0.10.0+dev.abc1234 ', "0.10.0+dev.abc1234`n", ('0.10.0+dev.abc123' + [char]0x0663))) {
        Assert-True (-not (Test-HikariVersionText $v)) ('refused: ' + $v)
    }
    Reset-Fake
    $d = New-TestDir 'version-dev'
    $base = P @($d, 'machine')
    Set-TestFile (P @($base, 'Local', 'Programs', 'mpv.net', 'mpvnet.exe'))
    $net = P @($base, 'Roaming', 'mpv.net')
    $saved = $script:HikariVersion
    try {
        $script:HikariVersion = '0.7.0'
        foreach ($pair in @(@('0.6.9+dev.abc1234', 'hikari 0.6.9+dev.abc1234 (a test build of 0.6.9, older than this installer)'),
                @('0.7.0+dev.abc1234', 'hikari 0.7.0+dev.abc1234 (a test build of 0.7.0, the same version as this installer)'),
                @('0.10.0+dev.abc1234', 'hikari 0.10.0+dev.abc1234 (a test build of 0.10.0, newer than this installer)'),
                @('0.10.0+dev.ABC1234', 'hikari, unknown version'), @('0.10+dev.abc1234', 'hikari, unknown version'))) {
            Set-TestFile (P @($net, 'hikari-installed.txt')) ("hikari_version=" + $pair[0] + "`n")
            $lines = Get-InfoLines { Show-HikariVersions -Env (New-FakeEnv $base) }
            Assert-Equal $lines[1] ('mpv.net (' + $net + '): ' + $pair[1]) $pair[0]
        }
        Set-TestFile (P @($net, 'hikari-installed.txt')) "hikari_version=0.7.0+dev.abc1234`n"
        Set-HikariLanguage 'es'
        try { $lines = Get-InfoLines { Show-HikariVersions -Env (New-FakeEnv $base) } }
        finally { Set-HikariLanguage 'en' }
        Assert-Equal $lines[1] ('mpv.net (' + $net + '): hikari 0.7.0+dev.abc1234 (versi' + [char]0xF3 + 'n de prueba de la 0.7.0, la misma versi' + [char]0xF3 + 'n que este instalador)') 'Spanish'
        # This installer a preview build: nothing compared, as for preview-<commit> and dev.
        $script:HikariVersion = '0.7.0+dev.def5678'
        $lines = Get-InfoLines { Show-HikariVersions -Env (New-FakeEnv $base) }
        Assert-Equal $lines[0] 'This installer: hikari 0.7.0+dev.def5678' 'preview installer'
        Assert-Equal $lines[1] ('mpv.net (' + $net + '): hikari 0.7.0+dev.abc1234') 'no comparison with a preview installer'
    }
    finally { $script:HikariVersion = $saved }
}

Test-Case 'version: -Version wins over -Action, exit 0, nothing installed; menu option 3 comes back to the menu' {
    Reset-Fake
    $d = New-TestDir 'version-main'
    $script:FakeEnvBase = P @($d, 'machine')
    $cfg = P @($d, 'mpv')
    function New-HikariEnvironment { return (New-FakeEnv $script:FakeEnvBase) }
    $script:Lines = New-Object System.Collections.Generic.Queue[string]
    function Read-HikariLine { param([string]$Prompt) if ($script:Lines.Count -eq 0) { return $null } return $script:Lines.Dequeue() }
    try {
        $lines = Get-InfoLines { Assert-Equal (Invoke-HikariMain -Action 'install' -Target @($cfg) -Yes $true -ShowVersion $true) 0 'exit code' }
        Assert-Equal $lines[0] 'This installer: hikari dev' 'no title, the version first'
        Assert-True ($lines -contains ('config folder (' + $cfg + '): not installed')) ('-Target listed: ' + [string]::Join(' | ', $lines))
        Assert-True (-not (Test-Path -LiteralPath $cfg)) 'nothing installed'
        # Numbers: 3, then 0.
        $script:NonInteractive = $false
        foreach ($a in @('3', '0')) { $script:Lines.Enqueue($a) }
        $lines = Get-InfoLines { Assert-Equal (Invoke-HikariMain -Action '' -Target @() -Yes $false) 0 'menu exit code' }
        Assert-Equal $script:Lines.Count 0 'both answers used: the menu came back'
        Assert-True ($lines -contains 'This installer: hikari dev') 'versions shown'
        Assert-True (@($lines | Where-Object { $_ -like '*3) Show installed version*' }).Count -ge 1) 'option in the numbered menu'
        # Option 3 lists the -Target folders too, as -Version does.
        foreach ($a in @('3', '0')) { $script:Lines.Enqueue($a) }
        $lines = Get-InfoLines { Assert-Equal (Invoke-HikariMain -Action '' -Target @($cfg) -Yes $false) 0 'menu with -Target' }
        Assert-True ($lines -contains ('config folder (' + $cfg + '): not installed')) ('menu -Target listed: ' + [string]::Join(' | ', $lines))
        Assert-True (-not (Test-Path -LiteralPath $cfg)) 'nothing installed from the menu'
    }
    finally {
        Remove-Item Function:\New-HikariEnvironment
        Remove-Item Function:\Read-HikariLine
        $script:NonInteractive = $true
    }
}

Test-Case 'version: the keyboard menu has the entry, with arrows and with 3' {
    function Read-HikariLine { param([string]$Prompt) throw 'a number question was asked' }
    try {
        Use-FakeConsole @('DownArrow', 'DownArrow', 'Enter')
        Assert-Equal (Read-HikariMainChoice) '3' 'arrows'
        Assert-True ($script:Frames[0].Contains('Show installed version')) 'drawn'
        Assert-Equal (Get-LastFrame) ($Ptr + ' Show installed version') 'choice left on screen'
        Use-FakeConsole @('3')
        Assert-Equal (Read-HikariMainChoice) '3' 'hotkey 3'
        Set-HikariLanguage 'es'
        try {
            Use-FakeConsole @('Escape')
            [void](Read-HikariMainChoice)
            Assert-True ($script:Frames[0].Contains('Ver versi' + [char]0xF3 + 'n instalada')) 'Spanish label'
        }
        finally { Set-HikariLanguage 'en' }
    }
    finally { Remove-Item Function:\Read-HikariLine; Reset-FakeConsole }
}

# ---------------------------------------------------------------------------
# The summary (no -Verbose), up to date, progress bars and spinners
# ---------------------------------------------------------------------------

# Runs $Body with Write-Host collecting what the installer writes (text only;
# the colours asked for in $script:ShownColors) and returns the text.
function Get-ShownText {
    param([scriptblock]$Body)
    $script:Shown = New-Object System.Text.StringBuilder
    $script:ShownColors = New-Object System.Collections.Generic.List[string]
    function Write-Host {
        param([object]$Object = '', [switch]$NoNewline, $ForegroundColor = $null)
        [void]$script:Shown.Append([string]$Object)
        if (-not $NoNewline) { [void]$script:Shown.Append("`n") }
        if ($ForegroundColor) { $script:ShownColors.Add([string]$ForegroundColor) }
    }
    $savedQuiet = $script:HikariQuiet
    $savedVerbose = $script:HikariVerbose
    $script:HikariQuiet = $false
    try { & $Body }
    finally {
        $script:HikariQuiet = $savedQuiet
        $script:HikariVerbose = $savedVerbose
        # Back to what the other tests expect (no animations, ASCII).
        Initialize-HikariUi
    }
    return $script:Shown.ToString()
}

# What a console shows once that text is drawn: a carriage return goes back to
# the start of the line and the next characters write over it.
function Get-ScreenLines {
    param([string]$Text)
    $lines = New-Object System.Collections.Generic.List[string]
    foreach ($raw in ($Text -split "`n")) {
        $line = New-Object System.Text.StringBuilder
        $col = 0
        foreach ($c in $raw.ToCharArray()) {
            if ($c -eq "`r") { $col = 0; continue }
            if ($col -lt $line.Length) { $line[$col] = $c } else { [void]$line.Append($c) }
            $col++
        }
        $lines.Add($line.ToString().TrimEnd())
    }
    return , $lines.ToArray()
}

# The lines of the summary that matter: without the administrator warning of
# an elevated run (the Windows runners), which is not what is tested here.
function Get-SummaryLines {
    param([string]$Text)
    # Get-ScreenLines returns its array as one object (`, $array`): unroll it
    # before filtering, or the filter sees the whole array at once.
    $all = Get-ScreenLines $Text
    return @($all | Where-Object { $_ -notmatch 'administrator' })
}

$script:FakeLog = New-Object System.Collections.Generic.List[string]
function Invoke-LoggedMain {
    param([string]$Action, [string[]]$Target, [bool]$Detail = $false)
    $script:FakeLog.Clear()
    $savedDl = $script:HikariDownloader
    $script:HikariDownloader = { param([string]$Url, [string]$OutFile) $script:FakeLog.Add($Url); & $savedDl $Url $OutFile }
    try { return (Invoke-HikariMain -Action $Action -Target $Target -Yes $true -Detail $Detail) }
    finally { $script:HikariDownloader = $savedDl }
}

Test-Case 'summary: a first install, an update with everything up to date, then changes' {
    $d = New-TestDir 'summary'
    [void](New-FakeArtifacts (P @($d, 'dl')))
    $cfg = Get-HikariFullPath (P @($d, 'mpv'))
    $text = Get-ShownText { $script:SummaryCode = Invoke-LoggedMain -Action 'install' -Target @($cfg) }
    Assert-Equal $script:SummaryCode 0 'exit code'
    $want = @('', '  hikari dev', '', ('  > ' + $cfg), '', '  uosc        + downloaded', '  thumbfast   + downloaded', '',
        '  Anime4K     + downloaded', '  + Installing', '', ('  + hikari dev installed in ' + $cfg), '    Restart the player to see the changes.', '', '')
    Assert-Equal ([string]::Join('|', (Get-SummaryLines $text))) ([string]::Join('|', $want)) 'first install, line by line'
    Assert-True (-not $text.Contains([string][char]27)) 'no escape sequence'
    Assert-True (-not $text.Contains("`r")) 'no carriage return without a console'
    Assert-Equal $script:ShownColors.Count 0 'no colour without a console'
    $rec = Read-HikariRecord $cfg
    Assert-Equal @($rec.Sums | Where-Object { $_ -like 'scripts/uosc/*' }).Count 2 'hashes of the uosc files'
    Assert-Equal @($rec.Sums | Where-Object { $_ -like 'fonts/uosc_*' }).Count 2 'and its fonts'
    Assert-Equal @($rec.Sums | Where-Object { $_ -like 'shaders/*' }).Count 16 'and the shaders'
    Assert-Equal $rec.Values['uosc_sha256'] $script:UoscSha256 'uosc zip'
    Assert-Equal $rec.Values['anime4k_sha256'] $script:Anime4KSha256 'Anime4K zip'

    # Everything exactly as pinned: nothing downloaded or copied again.
    $uoscTime = (Get-Item -LiteralPath (P @($cfg, 'scripts', 'uosc', 'main.lua'))).LastWriteTimeUtc
    $thumbTime = (Get-Item -LiteralPath (P @($cfg, 'scripts', 'thumbfast.lua'))).LastWriteTimeUtc
    Start-Sleep -Milliseconds 50
    $text = Get-ShownText { $script:SummaryCode = Invoke-LoggedMain -Action 'install' -Target @($cfg) }
    Assert-Equal $script:SummaryCode 0 'update: exit code'
    Assert-Equal $script:FakeLog.Count 0 'update: nothing downloaded'
    $lines = Get-SummaryLines $text
    foreach ($row in @('  uosc        + up to date', '  thumbfast   + up to date', '  Anime4K     + up to date', '  + Backup', '  + Installing')) {
        Assert-True ($lines -contains $row) ('update: ' + $row + '; output: ' + $text)
    }
    Assert-Equal (Get-Item -LiteralPath (P @($cfg, 'scripts', 'uosc', 'main.lua'))).LastWriteTimeUtc $uoscTime 'uosc not copied again'
    Assert-Equal (Get-Item -LiteralPath (P @($cfg, 'scripts', 'thumbfast.lua'))).LastWriteTimeUtc $thumbTime 'thumbfast not copied again'
    Assert-Equal @((Read-HikariRecord $cfg).Sums).Count 20 'the hashes stay in the record'

    # A changed uosc file, a file of someone else in scripts\uosc, a changed
    # font: uosc (and only uosc) comes again.
    foreach ($change in @('lib', 'extra', 'font')) {
        switch ($change) {
            'lib' { Set-TestFile (P @($cfg, 'scripts', 'uosc', 'lib', 'utils.lua')) '-- changed' }
            'extra' { Set-TestFile (P @($cfg, 'scripts', 'uosc', 'mine.lua')) '-- mine' }
            'font' { Set-TestFile (P @($cfg, 'fonts', 'uosc_icons.otf')) 'other' }
        }
        $text = Get-ShownText { [void](Invoke-LoggedMain -Action 'install' -Target @($cfg)) }
        Assert-Equal ([string]::Join(' ', $script:FakeLog)) $script:UoscUrl ($change + ': only uosc downloaded')
        Assert-True ((Get-SummaryLines $text) -contains '  uosc        + downloaded') ($change + ': said so')
        Assert-Equal (Get-TestText (P @($cfg, 'scripts', 'uosc', 'lib', 'utils.lua'))) '-- fake uosc lib' ($change + ': uosc as pinned')
        Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'scripts', 'uosc', 'mine.lua')))) ($change + ': nothing else in scripts\uosc')
        Assert-Equal (Get-TestText (P @($cfg, 'fonts', 'uosc_icons.otf'))) 'icons' ($change + ': font as pinned')
    }
    # thumbfast changed: only thumbfast.
    Set-TestFile (P @($cfg, 'scripts', 'thumbfast.lua')) '-- mine'
    [void](Get-ShownText { [void](Invoke-LoggedMain -Action 'install' -Target @($cfg)) })
    Assert-Equal ([string]::Join(' ', $script:FakeLog)) $script:ThumbfastUrl 'thumbfast changed: only thumbfast downloaded'
    Assert-Equal (Get-TestText (P @($cfg, 'scripts', 'thumbfast.lua'))) '-- fake thumbfast' 'thumbfast as pinned'
    # Another uosc version in the record, and a record of hikari 0.7.0 (no hashes).
    $recPath = P @($cfg, 'hikari-installed.txt')
    Set-TestFile $recPath ((Get-TestText $recPath) -replace 'uosc_version=5\.13\.0', 'uosc_version=5.12.0')
    [void](Get-ShownText { [void](Invoke-LoggedMain -Action 'install' -Target @($cfg)) })
    Assert-Equal ([string]::Join(' ', $script:FakeLog)) $script:UoscUrl 'another uosc version: downloaded'
    Set-TestFile $recPath ((Get-TestText $recPath) -replace '(?m)^(sha256|uosc_sha256|anime4k_sha256)=.*\r?\n', '')
    [void](Get-ShownText { [void](Invoke-LoggedMain -Action 'install' -Target @($cfg)) })
    Assert-Equal ([string]::Join(' ', @($script:FakeLog | Sort-Object))) ([string]::Join(' ', @(@($script:Anime4KUrl, $script:UoscUrl) | Sort-Object))) `
        'a record of hikari 0.7.0: uosc and Anime4K once more, thumbfast checked by its own hash'
    [void](Get-ShownText { [void](Invoke-LoggedMain -Action 'install' -Target @($cfg)) })
    Assert-Equal $script:FakeLog.Count 0 'then up to date again'
    # A record that names the same uosc file twice cannot hide another one.
    $text = Get-TestText $recPath
    $main = [regex]::Match($text, '(?m)^sha256=scripts/uosc/main\.lua\|[0-9a-f]{64}').Value
    Set-TestFile $recPath (($text -replace '(?m)^sha256=scripts/uosc/lib/utils\.lua\|[0-9a-f]{64}', $main))
    Set-TestFile (P @($cfg, 'scripts', 'uosc', 'lib', 'utils.lua')) '-- changed'
    [void](Get-ShownText { [void](Invoke-LoggedMain -Action 'install' -Target @($cfg)) })
    Assert-Equal ([string]::Join(' ', $script:FakeLog)) $script:UoscUrl 'a uosc file named twice: not up to date'

    # Uninstall: the same kind of summary.
    $text = Get-ShownText { $script:SummaryCode = Invoke-LoggedMain -Action 'uninstall' -Target @($cfg) }
    Assert-Equal $script:SummaryCode 0 'uninstall exit code'
    $lines = Get-SummaryLines $text
    Assert-True ($lines -contains '  + Removing' -and $lines -contains ('  + hikari removed from ' + $cfg)) ('uninstall summary; output: ' + $text)
    Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'scripts', 'uosc')))) 'uninstalled'
}

Test-Case 'summary: -Verbose gives every step, as before, and no summary rows' {
    $d = New-TestDir 'summary-verbose'
    [void](New-FakeArtifacts (P @($d, 'dl')))
    $cfg = Get-HikariFullPath (P @($d, 'mpv'))
    $text = Get-ShownText { $script:SummaryCode = Invoke-LoggedMain -Action 'install' -Target @($cfg) -Detail $true }
    Assert-Equal $script:SummaryCode 0 'exit code'
    $lines = Get-ScreenLines $text
    Assert-Equal $lines[0] 'hikari installer' 'the title as before'
    foreach ($l in @(('Downloading ' + $script:UoscUrl + '...'), ('Installing hikari into ' + $cfg), 'uosc 5.13.0 installed.', 'thumbfast installed.',
            'Done: 1 of 1 folders.')) {
        Assert-True ($lines -contains $l) ($l + '; output: ' + $text)
    }
    Assert-Equal @($lines | Where-Object { $_ -match '^  (uosc|thumbfast|\+) ' }).Count 0 'no summary rows'
    $text = Get-ShownText { [void](Invoke-LoggedMain -Action 'install' -Target @($cfg) -Detail $true) }
    Assert-True ($text.Contains('uosc 5.13.0 is already installed, unchanged: not downloaded or copied again.')) ('up to date, said why; output: ' + $text)
    Assert-True ($text.Contains('thumbfast is already installed, unchanged')) 'thumbfast too'
}

Test-Case 'summary: two folders, one block each, uosc downloaded once, the total at the end' {
    $d = New-TestDir 'summary-two'
    [void](New-FakeArtifacts (P @($d, 'dl')))
    $a = Get-HikariFullPath (P @($d, 'a'))
    $b = Get-HikariFullPath (P @($d, 'b'))
    [void](Get-ShownText { [void](Invoke-LoggedMain -Action 'install' -Target @($a)) })
    $text = Get-ShownText { $script:SummaryCode = Invoke-LoggedMain -Action 'install' -Target @($a, $b) }
    Assert-Equal $script:SummaryCode 0 'exit code'
    Assert-Equal ([string]::Join(' ', @($script:FakeLog | Sort-Object))) ([string]::Join(' ', @(@($script:UoscUrl, $script:ThumbfastUrl, $script:Anime4KUrl) | Sort-Object))) `
        'once each, for the folder that needs them'
    $lines = Get-SummaryLines $text
    Assert-True ($lines -contains ('  > ' + $a) -and $lines -contains ('  > ' + $b)) ('a block each; output: ' + $text)
    Assert-True ($lines -contains '  Done: 2 of 2 folders.') ('the total; output: ' + $text)
}

Test-Case 'summary: a failure shows the step failing, what failed, the backup and how to undo it' {
    $d = New-TestDir 'summary-error'
    [void](New-FakeArtifacts (P @($d, 'dl')))
    $cfg = Get-HikariFullPath (P @($d, 'mpv'))
    Set-TestFile (P @($cfg, 'mpv.conf')) "a=1`n# >>> hikari (managed block, do not edit) >>>`nosc=no`n"
    $text = Get-ShownText { $script:SummaryCode = Invoke-LoggedMain -Action 'install' -Target @($cfg) }
    Assert-Equal $script:SummaryCode 1 'exit code'
    $lines = Get-SummaryLines $text
    Assert-True ($lines -contains '  x Installing') ('the step fails; output: ' + $text)
    Assert-True ($text.Contains('incomplete or repeated hikari block') -and $text.Contains('Your previous config is in') -and
        $text.Contains('To undo the changes, copy what is in that backup back into ' + $cfg + '.')) ('the whole message; output: ' + $text)
    Assert-True (-not $text.Contains('installed in')) 'not said to be installed'
    # A download that fails: its row fails, the error says which URL and why.
    $script:FakeDownloads.Remove($script:ThumbfastUrl)
    $text = Get-ShownText { $script:SummaryCode = Invoke-LoggedMain -Action 'install' -Target @((Get-HikariFullPath (P @($d, 'other')))) }
    Assert-Equal $script:SummaryCode 1 'download failed: exit code'
    Assert-True ((Get-SummaryLines $text) -contains '  thumbfast   x') ('the row fails; output: ' + $text)
    Assert-True ($text.Contains('Error: unexpected download ' + $script:ThumbfastUrl)) ('the error; output: ' + $text)
}

Test-Case 'summary on a console: progress bars, a spinner that ends in a tick, colours, Unicode or ASCII' {
    $d = New-TestDir 'summary-fancy'
    [void](New-FakeArtifacts (P @($d, 'dl')))
    $cfg = Get-HikariFullPath (P @($d, 'mpv'))
    $savedFancy = $script:HikariFancyProbe
    $savedUni = $script:HikariUnicodeProbe
    $savedDl = $script:HikariDownloader
    # A downloader that reports progress as the real one does.
    $script:HikariDownloader = {
        param([string]$Url, [string]$OutFile, [scriptblock]$Progress)
        foreach ($p in @(25, 50)) { Start-Sleep -Milliseconds 120; if ($Progress) { & $Progress $p 100 } }
        & $savedDl $Url $OutFile
    }
    try {
        $script:HikariFancyProbe = { $true }
        $script:HikariUnicodeProbe = { $true }
        $text = Get-ShownText { $script:SummaryCode = Invoke-HikariMain -Action 'install' -Target @($cfg) -Yes $true -Detail $false }
        Assert-Equal $script:SummaryCode 0 'exit code'
        $ok = [string][char]0x2713
        $bar = ([string][char]0x2501) * 20
        $lines = Get-SummaryLines $text
        foreach ($l in @(('  uosc        ' + $bar + '  100 %'), ('  thumbfast   ' + $bar + '  100 %'), ('  Anime4K     ' + $bar + '  100 %'),
                ('  ' + $ok + ' Installing'), ('  ' + $ok + ' hikari dev installed in ' + $cfg), ('  ' + [char]0x203A + ' ' + $cfg))) {
            Assert-True ($lines -contains $l) ($l + '; screen: ' + [string]::Join('|', $lines))
        }
        Assert-True ($text.Contains(' 25 %') -and $text.Contains(' 50 %')) 'the bars moved'
        Assert-True ($text.Contains([string][char]0x280B + ' Installing' + [string][char]0x2026)) 'the spinner turned'
        Assert-Equal @($lines | Where-Object { $_ -match ('[' + [char]0x280B + '-' + [char]0x28FF + ']') }).Count 0 'no spinner left on screen'
        Assert-True ($script:ShownColors.Contains('Cyan') -and $script:ShownColors.Contains('Green')) 'colours'
        # ASCII when the console cannot show those characters.
        $script:HikariUnicodeProbe = { $false }
        $text = Get-ShownText { [void](Invoke-HikariMain -Action 'install' -Target @($cfg) -Yes $true -Detail $false) }
        $lines = Get-SummaryLines $text
        Assert-True ($lines -contains '  + Installing' -and $lines -contains '  uosc        + up to date') ('ASCII; screen: ' + [string]::Join('|', $lines))
        Assert-Equal @($text.ToCharArray() | Where-Object { [int]$_ -gt 127 }).Count 0 'nothing but ASCII'
    }
    finally {
        $script:HikariFancyProbe = $savedFancy
        $script:HikariUnicodeProbe = $savedUni
        $script:HikariDownloader = $savedDl
    }
}

Test-Case 'summary on a console: Ctrl+C half-way through a download takes the bar off its line' {
    $d = New-TestDir 'summary-ctrlc'
    $savedFancy = $script:HikariFancyProbe
    $savedDl = $script:HikariDownloader
    # What Ctrl+C does to a download: the pipeline stops half-way.
    $script:HikariDownloader = {
        param([string]$Url, [string]$OutFile, [scriptblock]$Progress)
        Start-Sleep -Milliseconds 150
        if ($Progress) { & $Progress 25 100 }
        throw (New-Object System.Management.Automation.PipelineStoppedException)
    }
    try {
        $script:HikariFancyProbe = { $true }
        $text = Get-ShownText {
            $script:HikariVerbose = $false
            Initialize-HikariUi
            # Run as a pipeline of its own, so that stopping it does not stop the tests.
            $script:CtrlCArgs = @{ Url = $script:ThumbfastUrl; Sha256 = ('0' * 64); OutFile = (P @($d, 'thumbfast.lua')); Label = 'thumbfast' }
            $ps = [powershell]::Create([System.Management.Automation.RunspaceMode]::CurrentRunspace)
            try {
                [void]$ps.AddScript('$a = $script:CtrlCArgs; Invoke-HikariVerifiedDownload @a')
                try { [void]$ps.Invoke() } catch { }
            }
            finally { $ps.Dispose() }
        }
        Assert-True ($text.Contains(' 25 %')) ('the bar was drawn; output: ' + $text)
        Assert-True ($text.EndsWith("`r" + (' ' * 50) + "`r")) ('then taken away; output: ' + $text)
        Assert-Equal @(Get-SummaryLines $text | Where-Object { $_.Trim() }).Count 0 ('nothing left on screen: ' + [string]::Join('|', @(Get-SummaryLines $text)))
        Assert-True (-not $script:HikariBarOpen) 'no bar open'
    }
    finally {
        $script:HikariFancyProbe = $savedFancy
        $script:HikariDownloader = $savedDl
    }
}

Test-Case 'summary on a console: the menus and their title go once answered, the notices stay' {
    Reset-Fake
    $d = New-TestDir 'summary-menus'
    [void](New-FakeArtifacts (P @($d, 'dl')))
    $script:FakeEnvBase = P @($d, 'machine')
    Set-TestFile (P @($script:FakeEnvBase, 'Local', 'Programs', 'mpv.net', 'mpvnet.exe'))
    $net = P @($script:FakeEnvBase, 'Roaming', 'mpv.net')
    function New-HikariEnvironment { return (New-FakeEnv $script:FakeEnvBase) }
    function Read-HikariLine { param([string]$Prompt) throw 'a number question was asked' }
    $savedFancy = $script:HikariFancyProbe
    $savedVersion = $script:HikariVersion
    $preview = 'Preview build (preview-abc1234). To go back to the stable version: ' + $script:HikariStableInstall
    try {
        $script:HikariFancyProbe = { $true }
        $script:HikariVersion = 'preview-abc1234'
        # Install (Enter), the highlighted folder (Enter), the interface (Enter: uosc).
        Use-FakeConsole @('Enter', 'Enter', 'Enter')
        $script:HikariConsoleProbe = { $true }
        $text = Get-ShownText { $script:SummaryCode = Invoke-HikariMain -Action '' -Target @() -Yes $false -Anime4K 'no' -Detail $false }
        Assert-Equal $script:SummaryCode 0 'exit code'
        Assert-True (Test-Path -LiteralPath (P @($net, 'hikari-installed.txt'))) 'installed'
        $lines = Get-SummaryLines $text
        $want = @('', '  hikari preview-abc1234', '', ('  ' + $preview), '', ('  > mpv.net  ' + $net), '')
        Assert-Equal ([string]::Join('|', @($lines[0..6]))) ([string]::Join('|', $want)) ('the top of the summary; screen: ' + [string]::Join('|', $lines))
        Assert-True (-not $text.Contains('Install or update') -and -not $text.Contains('folders found')) ('nothing of the menus written; output: ' + $text)
        Assert-True ($script:Frames[2].StartsWith('  Players and config folders found:' + "`n")) ('the title is part of the menu: ' + $script:Frames[2])
        $empty = @($script:Frames | Where-Object { $_ -eq '' }).Count
        Assert-Equal $empty 3 ('the three menus taken off the screen; frames: ' + [string]::Join(' || ', $script:Frames))
        # Esc in the folders menu: only "Cancelled." after the notices.
        Use-FakeConsole @('Enter', 'Escape')
        $script:HikariConsoleProbe = { $true }
        $text = Get-ShownText { $script:SummaryCode = Invoke-HikariMain -Action '' -Target @() -Yes $false -Anime4K 'no' -Detail $false }
        Assert-Equal $script:SummaryCode 0 'Esc: exit code'
        $want = @('', '  hikari preview-abc1234', '', ('  ' + $preview), '  Cancelled.', '')
        Assert-Equal ([string]::Join('|', (Get-SummaryLines $text))) ([string]::Join('|', $want)) 'Esc: the title, the notice and "Cancelled."'
        Assert-Equal (Get-LastFrame) '' 'Esc: the menu taken off the screen'
        # -Verbose: the title written above the menu, the choice left in its place.
        Use-FakeConsole @('Enter', 'Enter', 'Enter')
        $script:HikariConsoleProbe = { $true }
        $text = Get-ShownText { [void](Invoke-HikariMain -Action '' -Target @() -Yes $false -Anime4K 'no' -Detail $true) }
        Assert-True ((Get-ScreenLines $text) -contains 'Players and config folders found:') ('-Verbose: the title stays; output: ' + $text)
        $chosen = @($script:Frames | Where-Object { $_.StartsWith($Ptr + ' mpv.net (') })
        Assert-True ($script:Frames[0] -ne '' -and $chosen.Count -eq 1) ('-Verbose: the choice stays: ' + [string]::Join(' || ', $script:Frames))
        Assert-Equal (Get-LastFrame) ($Ptr + ' uosc') '-Verbose: the interface chosen stays too'
    }
    finally {
        $script:HikariFancyProbe = $savedFancy
        $script:HikariVersion = $savedVersion
        Remove-Item Function:\New-HikariEnvironment
        Remove-Item Function:\Read-HikariLine
        Reset-FakeConsole
    }
}

Test-Case 'summary on a console: with no player, the link to get mpv stays once the menu goes' {
    $link = 'Ways to get mpv: https://mpv.io/installation/'
    $script:ReadPrompts = New-Object System.Collections.Generic.List[string]
    function Read-Host { param([string]$Prompt) $script:ReadPrompts.Add($Prompt); return '' }
    try {
        foreach ($keys in @(@('Escape'), @('Ctrl+C'), @('UpArrow', 'Enter'))) {
            Use-FakeConsole $keys
            $text = Get-ShownText {
                $script:HikariFancy = $true
                $script:NoPlayerAnswer = Read-HikariNoPlayerChoice -HasWinget $true -AppMpv 'C:\x'
            }
            Assert-Equal $script:NoPlayerAnswer '0' ('exit with ' + [string]::Join(' ', $keys))
            Assert-True ((Get-ScreenLines $text) -contains ('  ' + $link)) ('the link stays, indented (' + [string]::Join(' ', $keys) + '); output: ' + $text)
            Assert-True (-not $script:Frames[0].Contains('mpv.io')) ('the link is not part of the menu: ' + $script:Frames[0])
            Assert-Equal (Get-LastFrame) '' 'the menu taken off the screen'
        }
        # A narrow window does not cut it: it is not drawn by the menu.
        Use-FakeConsole @('Escape')
        $script:HikariMenuWidth = 50
        $text = Get-ShownText { $script:HikariFancy = $true; [void](Read-HikariNoPlayerChoice -HasWinget $true -AppMpv 'C:\x') }
        Assert-True ((Get-ScreenLines $text) -contains ('  ' + $link)) ('50 columns: the whole link; output: ' + $text)
        # -Verbose (no summary): the link stays as it was, without the indent.
        Use-FakeConsole @('Escape')
        $text = Get-ShownText { $script:HikariFancy = $false; [void](Read-HikariNoPlayerChoice -HasWinget $true -AppMpv 'C:\x') }
        Assert-True ((Get-ScreenLines $text) -contains $link) ('-Verbose: the link; output: ' + $text)
        # Typed answers in the summary (a folder, a yes/no in numbers) are indented as it is.
        $script:HikariFancy = $true
        [void](Read-HikariLine 'Folder')
        $script:HikariMenu = $false
        [void](Confirm-HikariAsk -Question 'Go on?' -Default $true)
        $script:HikariFancy = $false
        [void](Read-HikariLine 'Folder')
        Assert-Equal ([string]::Join('|', $script:ReadPrompts)) ('  Folder|  Go on? [Y/n] |Folder') 'prompts'
    }
    finally {
        $script:HikariFancy = $false
        Remove-Item Function:\Read-Host
        Reset-FakeConsole
    }
}

Test-Case 'folders with control characters: every message, list and menu entry shows them without' {
    $d = New-TestDir 'ctlpath'
    $e = New-FakeEnv $d
    [void](New-FakeArtifacts (P @($d, 'dl')))
    # A C1 CSI is allowed in a Windows folder name; ESC (CSI and OSC) only
    # elsewhere. The OSC without its ';': -Target splits folders at ';'.
    $seqs = @([string][char]0x9B)
    if ([System.IO.Path]::DirectorySeparatorChar -ne '\') { $seqs += @(([string][char]27 + '['), ([string][char]27 + ']0PWNED' + [char]7)) }
    $script:FakeEnvBase = $d
    function New-HikariEnvironment { return (New-FakeEnv $script:FakeEnvBase) }
    try {
        $n = 0
        foreach ($seq in $seqs) {
            $n++
            $ro = P @($d, ('ro' + $n + $seq + '31mZQ'))
            $nm = P @($d, ('nm' + $n + $seq + '31mZQ'))
            $roShown = [regex]::Replace($ro, '\p{Cc}', '')
            $nmShown = [regex]::Replace($nm, '\p{Cc}', '')
            Set-TestFile (P @($ro, 'mpv.conf')) 'x'
            Set-TestFile (P @($nm, 'letter.txt')) 'x'
            $script:FakeReadOnly = @($ro)
            # Without questions: read-only, not mpv's (refused), --version.
            $script:HikariWarnings.Clear()
            $text = Get-ShownText { [void](Invoke-HikariMain -Action 'install' -Target @($ro) -Yes $true) }
            Assert-True (-not $text.Contains($seq)) ('-Yes, read-only: nothing with the sequence (' + $n + '): ' + $text)
            Assert-True ($text.Contains('Cannot write to ' + $roShown + '.')) ('read-only, said without it (' + $n + '): ' + $text)
            $text = Get-ShownText { $script:CtlCode = Invoke-HikariMain -Action 'install' -Target @($nm) -Yes $true }
            Assert-Equal $script:CtlCode 2 ('refused (' + $n + ')')
            Assert-True (-not $text.Contains($seq)) ('-Yes, not mpv''s: nothing with the sequence (' + $n + '): ' + $text)
            Assert-True ($text.Contains($nmShown + ' does not look like')) ('not mpv''s, said without it (' + $n + '): ' + $text)
            foreach ($w in $script:HikariWarnings) { Assert-True (-not $w.Contains($seq)) ('warning without it: ' + $w) }
            Assert-Equal @(Get-ChildItem -LiteralPath $nm -Force).Count 1 ('nothing written (' + $n + ')')
            $text = Get-ShownText { [void](Invoke-HikariMain -Action 'install' -Target @($ro) -Yes $true -ShowVersion $true) }
            Assert-True (-not $text.Contains($seq) -and $text.Contains($roShown)) ('-ShowVersion without it (' + $n + '): ' + $text)
            # The numbered list, the menu entry and the folder above its steps.
            $cand = New-HikariCandidate -Env $e -Kind 'folder' -Exe '' -ConfigDir $ro -Portable $false
            $text = Get-ShownText { Show-HikariCandidates @($cand); $script:HikariVerbose = $false; Write-HikariFolderHeader $cand }
            Assert-True (-not $text.Contains($seq)) ('list and header: nothing with the sequence (' + $n + '): ' + $text)
            Assert-True ($text.Contains('Config: ' + $roShown) -and $text.Contains(' ' + $roShown)) ('list and header without it (' + $n + '): ' + $text)
            $item = New-HikariCandidateItem $cand
            Assert-True (-not ([string]::Join('|', @($item.Details)) + $item.Summary).Contains($seq)) ('menu entry without it (' + $n + ')')
            Assert-Equal $cand.ConfigDir $ro ('the folder itself is kept as it is (' + $n + ')')
        }
    }
    finally {
        Remove-Item Function:\New-HikariEnvironment
        $script:FakeReadOnly = @()
    }
}

Test-Case 'download: redirects only to HTTPS on GitHub; progress and size limit while copying' {
    $from = [System.Uri]'https://github.com/tomasklaen/uosc/releases/download/5.13.0/uosc.zip'
    Assert-Equal (Get-HikariRedirectUri -From $from -Location 'https://release-assets.githubusercontent.com/a?b=1').AbsoluteUri 'https://release-assets.githubusercontent.com/a?b=1' 'release assets'
    Assert-Equal (Get-HikariRedirectUri -From $from -Location '/x/y').AbsoluteUri 'https://github.com/x/y' 'relative'
    Assert-Equal (Get-HikariRedirectUri -From $from -Location 'https://objects.githubusercontent.com/z').Host 'objects.githubusercontent.com' 'objects'
    foreach ($bad in @('http://release-assets.githubusercontent.com/a', 'https://evil.example/a', 'https://githubusercontent.com.evil.example/a',
            'https://evilgithubusercontent.com/a', 'https://githubusercontent.com/a', 'https://release-assets.githubusercontent.com:8443/a', 'ftp://github.com/a', '',
            'https://a.b.githubusercontent.com/x', 'https://user@release-assets.githubusercontent.com/x')) {
        Assert-Throws { Get-HikariRedirectUri -From $from -Location $bad } '*only HTTPS from GitHub*' ('refused: ' + $bad)
    }
    # GitHub's signed addresses (~900 characters) are used whole.
    $long = 'https://release-assets.githubusercontent.com/uosc.zip?sp=r&sv=2018-11-09&sr=b&spr=https&se=2026-10-11T12%3A00%3A00Z&skoid=96c2d410&sig=' + ('AbCdEfGhIjKlMnOp' * 60) + '%3D'
    Assert-True ($long.Length -gt 900) 'a long address'
    Assert-Equal (Get-HikariRedirectUri -From $from -Location $long).AbsoluteUri $long 'a signed address of ~1000 characters, whole'
    # What a server sent is shown without control characters (C0, DEL, C1) and cut short.
    $evil = 'https://evil.example/' + [char]0x9B + '31m' + [char]27 + '[0m' + [char]0x7F + ('x' * 500)
    $msg = ''
    try { [void](Get-HikariRedirectUri -From $from -Location $evil) } catch { $msg = $_.Exception.Message }
    Assert-True ($msg -like 'Refusing to download https://evil.example/*only HTTPS from GitHub*') ('refused; message: ' + $msg)
    Assert-Equal @($msg.ToCharArray() | Where-Object { [char]::IsControl($_) }).Count 0 'no control character in the message'
    Assert-True ($msg.Length -lt 300) ('cut short: ' + $msg.Length)
    Assert-Equal (Get-HikariCleanText ('a' + [char]7 + 'b' + [char]0x85 + 'c' + [char]10 + 'd') 0) 'abcd' 'C0 and C1 taken out'
    $bytes = New-Object byte[] 300000
    (New-Object System.Random 7).NextBytes($bytes)
    $in = New-Object System.IO.MemoryStream (, $bytes)
    $out = New-Object System.IO.MemoryStream
    $script:Seen = New-Object System.Collections.Generic.List[long]
    Copy-HikariStream -In $in -Out $out -Total $bytes.Length -Progress { param([long]$Done, [long]$Total) $script:Seen.Add($Done) }
    Assert-Equal ([Convert]::ToBase64String($out.ToArray())) ([Convert]::ToBase64String($bytes)) 'copied as it is'
    Assert-Equal $script:Seen[$script:Seen.Count - 1] ([long]$bytes.Length) 'progress ends at the total'
    $saved = $script:MaxDownloadBytes
    try {
        $script:MaxDownloadBytes = 1000
        $in = New-Object System.IO.MemoryStream (, $bytes)
        Assert-Throws { Copy-HikariStream -In $in -Out (New-Object System.IO.MemoryStream) -Total -1 -Url 'https://github.com/x' } '*Could not download https://github.com/x: larger than*' 'size limit'
    }
    finally { $script:MaxDownloadBytes = $saved }
    Assert-True ($null -ne (Get-Command Invoke-HikariHttpDownload -ErrorAction SilentlyContinue)) 'the real downloader'
    Assert-True ((Get-TestText $InstallScript) -notmatch 'Invoke-WebRequest\s+-Uri') 'Invoke-WebRequest is no longer used for downloads'
}

# ---------------------------------------------------------------------------
# Run without a file: irm | iex, and [scriptblock]::Create for options. Each of
# these starts a real pwsh and dot-sources tests/iex-harness.ps1 from -Command,
# so the installer runs in the global scope of a fresh session, as at a prompt.
# ---------------------------------------------------------------------------

$script:Pwsh = (Get-Process -Id $PID).Path

# A copy of the installer with some marker lines replaced, the way
# tools/make-release.sh does it: whole lines, each exactly once.
function New-ReleaseScript {
    param([string]$Path, [System.Collections.Specialized.OrderedDictionary]$Replace)
    $lines = [System.Collections.Generic.List[string]]([System.IO.File]::ReadAllText($InstallScript) -split "`n")
    foreach ($old in $Replace.Keys) {
        $at = @(for ($i = 0; $i -lt $lines.Count; $i++) { if ($lines[$i] -ceq $old) { $i } })
        if ($at.Count -ne 1) { throw ('marker found ' + $at.Count + ' times: ' + $old) }
        $lines[$at[0]] = $Replace[$old]
    }
    [System.IO.File]::WriteAllText($Path, [string]::Join("`n", $lines), (New-Object System.Text.UTF8Encoding($false)))
}

# Release copy pointing at $Zip, plus fake uosc and thumbfast with their hashes.
# Returns the script path and the URL -> file map for the fake downloader.
function New-TestRelease {
    param([string]$Dir, [string]$Zip, [string]$ZipSha256 = '', [string]$Version = '9.9.9')
    if (-not $ZipSha256) { $ZipSha256 = Get-HikariFileSha256 $Zip }
    $uosc = New-FakeUoscZip $Dir
    $thumb = P @($Dir, 'thumbfast-src.lua')
    Set-TestFile $thumb '-- fake thumbfast'
    $a4k = New-FakeAnime4KZip (P @($Dir, 'a4k'))
    $scriptPath = P @($Dir, 'hikari.ps1')
    $replace = [ordered]@{}
    $replace["`$script:HikariVersion = 'dev'"] = "`$script:HikariVersion = '" + $Version + "'"
    $replace["`$script:HikariReleaseUrl = ''"] = "`$script:HikariReleaseUrl = '" + $TestReleaseUrl + "'"
    $replace["`$script:HikariReleaseSha256 = ''"] = "`$script:HikariReleaseSha256 = '" + $ZipSha256 + "'"
    $replace["`$script:UoscSha256 = '" + $OriginalUoscSha + "'"] = "`$script:UoscSha256 = '" + (Get-HikariFileSha256 $uosc) + "'"
    $replace["`$script:ThumbfastSha256 = '" + $OriginalThumbSha + "'"] = "`$script:ThumbfastSha256 = '" + (Get-HikariFileSha256 $thumb) + "'"
    $replace["`$script:Anime4KSha256 = '" + $OriginalAnime4KSha + "'"] = "`$script:Anime4KSha256 = '" + (Get-HikariFileSha256 $a4k) + "'"
    New-ReleaseScript -Path $scriptPath -Replace $replace
    $map = @{}
    $map[$TestReleaseUrl] = $Zip
    $map[$script:UoscUrl] = $uosc
    $map[$script:ThumbfastUrl] = $thumb
    $map[$script:Anime4KUrl] = $a4k
    return [pscustomobject]@{ Script = $scriptPath; Downloads = $map }
}

# Runs the harness in a new pwsh. $Stdin: the typed answers. $TempDir: the
# temporary folder of that process (TMPDIR, TEMP, TMP), to check it is left
# clean. Returns the report (null when the process ended without writing it,
# e.g. because the installer called exit) and everything the process printed.
function Invoke-IexHarness {
    param([string]$Script, [hashtable]$Downloads = @{}, [string]$Mode = 'iex', [string[]]$Stdin = @(),
        [string]$Action = '', [string]$Target = '', [string]$YesValue = '', [switch]$StrictLatest, [string]$TempDir = '',
        [switch]$ShowVersion, [switch]$Detail)
    $id = [guid]::NewGuid().ToString('N')
    $report = P @($TestRoot, ('harness-' + $id + '.json'))
    $dl = P @($TestRoot, ('harness-' + $id + '-downloads.json'))
    [System.IO.File]::WriteAllText($dl, ($Downloads | ConvertTo-Json))
    $q = { param([string]$v) "'" + $v.Replace("'", "''") + "'" }
    $cmd = '. ' + (& $q $IexHarness) + ' -Script ' + (& $q $Script) + ' -Report ' + (& $q $report) + ' -Downloads ' + (& $q $dl) + ' -Mode ' + $Mode
    if ($Action) { $cmd += ' -Action ' + (& $q $Action) }
    if ($Target) { $cmd += ' -Target ' + (& $q $Target) }
    if ($YesValue) { $cmd += ' -YesValue ' + $YesValue }
    if ($StrictLatest) { $cmd += ' -StrictLatest' }
    if ($ShowVersion) { $cmd += ' -ShowVersion' }
    if ($Detail) { $cmd += ' -Detail' }
    # Windows PowerShell 5.1 turns a native command's stderr under 2>&1 into an
    # error that 'Stop' would throw; the exit code and the text are checked instead.
    $ErrorActionPreference = 'Continue'
    $saved = @($env:TMPDIR, $env:TEMP, $env:TMP)
    if ($TempDir) { $env:TMPDIR = $TempDir; $env:TEMP = $TempDir; $env:TMP = $TempDir }
    try {
        $stdinLines = @($Stdin) + @('')
        $out = @($stdinLines | & $script:Pwsh -NoProfile -Command $cmd 2>&1 | ForEach-Object { [string]$_ })
    }
    finally { $env:TMPDIR = $saved[0]; $env:TEMP = $saved[1]; $env:TMP = $saved[2] }
    $r = $null
    if (Test-Path -LiteralPath $report) { $r = Get-Content -Raw -LiteralPath $report | ConvertFrom-Json }
    return [pscustomobject]@{ Report = $r; Text = [string]::Join("`n", $out) }
}

function Assert-SessionClean {
    param($Run, [int]$ExitCode)
    $r = $Run.Report
    Assert-True ($null -ne $r) ('the session survived (no exit); output: ' + $Run.Text)
    Assert-True $r.Alive 'alive'
    Assert-Equal ([int]$r.ExitCode) $ExitCode ('$LASTEXITCODE; output: ' + $Run.Text)
    Assert-Equal @($r.NewVariables).Count 0 ('variables left: ' + [string]::Join(',', @($r.NewVariables)))
    Assert-Equal @($r.NewFunctions).Count 0 ('functions left: ' + [string]::Join(',', @($r.NewFunctions)))
    Assert-Equal @($r.NewModules).Count 0 ('modules left: ' + [string]::Join(',', @($r.NewModules)))
    Assert-Equal @($r.Output).Count 0 ('pipeline output: ' + [string]::Join(',', @($r.Output)))
    Assert-True $r.TlsSame 'SecurityProtocol put back'
    Assert-True $r.CtrlCSame 'TreatControlCAsInput untouched'
}

# Elevated, the installer says so (and asks, without -Yes); otherwise it must not.
function Assert-AdminWarning {
    param($Run)
    Assert-Equal ($Run.Text.Contains('running as administrator')) $RealAdmin ('administrator warning; output: ' + $Run.Text)
}

function Get-HikariTempLeftovers {
    param([string]$Dir)
    return @(Get-ChildItem -LiteralPath $Dir -Force -Filter 'hikari-install-*')
}

Test-Case 'iex at a prompt, no options: no exit, nothing left in the session' {
    $run = Invoke-IexHarness -Script $InstallScript -Stdin @('0')
    Assert-SessionClean $run 0
    Assert-Equal $run.Report.Eap 'Continue' 'ErrorActionPreference kept'
    Assert-Equal $run.Report.Strict 'off' 'StrictMode stays off'
    Assert-True ($run.Text.Contains('Cancelled.')) 'menu answered'
}

Test-Case 'iex in a session with StrictMode Latest and ErrorActionPreference Stop: runs, both kept' {
    $run = Invoke-IexHarness -Script $InstallScript -Stdin @('0') -StrictLatest
    Assert-SessionClean $run 0
    Assert-Equal $run.Report.Eap 'Stop' 'ErrorActionPreference kept'
    Assert-Equal $run.Report.Strict 'on' 'StrictMode Latest kept'
}

Test-Case 'iex of the repository version: no release yet, nothing downloaded' {
    $d = New-TestDir 'iex-dev'
    $tmp = New-TestDir 'iex-dev-tmp'
    # Install, "type the folder myself" (no player on this machine), the folder.
    $run = Invoke-IexHarness -Script $InstallScript -Stdin (@('1', '2', (P @($d, 'mpv'))) + $AdminAnswer) -TempDir $tmp
    Assert-SessionClean $run 1
    Assert-AdminWarning $run
    Assert-True ($run.Text.Contains('no published release')) ('message; output: ' + $run.Text)
    Assert-Equal @($run.Report.Downloads).Count 0 'no download'
    Assert-Equal @(Get-HikariTempLeftovers $tmp).Count 0 'temp folder removed'
    Assert-True (-not (Test-Path -LiteralPath (P @($d, 'mpv', 'scripts')))) 'nothing installed'
}

Test-Case 'release through iex: its zip comes from the downloader, is checked and installed; temp removed' {
    $d = New-TestDir 'iex-release'
    $tmp = New-TestDir 'iex-release-tmp'
    $rel = New-TestRelease -Dir $d -Zip (New-TestReleaseZip $d)
    $cfg = P @($d, 'mpv')
    $run = Invoke-IexHarness -Script $rel.Script -Downloads $rel.Downloads -Stdin (@('1', '2', $cfg) + $AdminAnswer) -TempDir $tmp
    Assert-SessionClean $run 0
    Assert-AdminWarning $run
    Assert-True $run.Report.TlsTouched ('the downloader changed SecurityProtocol, so putting it back was tested; downloads: ' + [string]::Join(' ', @($run.Report.Downloads)) + '; output: ' + $run.Text)
    Assert-Equal ([string]::Join(' ', @($run.Report.Downloads))) ([string]::Join(' ', @($TestReleaseUrl, $script:UoscUrl, $script:ThumbfastUrl, $script:Anime4KUrl))) 'downloads, release zip first, Anime4K when the folder needs it'
    Assert-True (-not $run.Text.Contains([string][char]27) -and -not $run.Text.Contains("`r")) ('redirected output: no escape sequence or carriage return; output: ' + $run.Text)
    foreach ($row in @('  hikari      ', '  uosc        ', '  thumbfast   ', '  Anime4K     ')) {
        Assert-True ($run.Text.Contains($row)) ('summary row ' + $row.Trim() + '; output: ' + $run.Text)
    }
    Assert-True (-not $run.Text.Contains('Downloading ')) 'no detail without -Verbose'
    Assert-True (Test-Path -LiteralPath (P @($cfg, 'shaders', 'Anime4K_Clamp_Highlights.glsl'))) 'Anime4K installed (default answer)'
    foreach ($f in @(Get-ChildItem -LiteralPath (P @($RepoRoot, 'portable_config', 'scripts')) -File)) {
        Assert-Equal (Get-TestText (P @($cfg, 'scripts', $f.Name))) (Get-TestText $f.FullName) $f.Name
    }
    Assert-True (Test-Path -LiteralPath (P @($cfg, 'scripts', 'uosc', 'main.lua'))) 'uosc'
    $rec = Read-HikariRecord $cfg
    Assert-Equal $rec.Values['hikari_version'] '9.9.9' 'record version'
    Assert-Equal @(Get-HikariTempLeftovers $tmp).Count 0 'temp folder removed'

    # -Verbose through [scriptblock]::Create: the detail of every step, and
    # none of the cmdlets' own VERBOSE lines.
    $run = Invoke-IexHarness -Script $rel.Script -Downloads $rel.Downloads -Mode create -Action 'install' -Target $cfg -YesValue 'true' -TempDir $tmp -Detail
    Assert-SessionClean $run 0
    Assert-True ($run.Text.Contains('Installing hikari into ' + $cfg) -and $run.Text.Contains('uosc 5.13.0 is already installed, unchanged')) ('-Verbose; output: ' + $run.Text)
    Assert-True (-not ($run.Text -match '(?m)^VERBOSE:')) ('no VERBOSE lines; output: ' + $run.Text)
    Assert-Equal ([string]::Join(' ', @($run.Report.Downloads))) $TestReleaseUrl 'up to date: only the release zip'

    # Options through [scriptblock]::Create: uninstall without questions.
    $run = Invoke-IexHarness -Script $rel.Script -Downloads $rel.Downloads -Mode create -Action 'uninstall' -Target $cfg -YesValue 'true' -TempDir $tmp
    Assert-SessionClean $run 0
    Assert-Equal @($run.Report.Downloads).Count 0 'uninstall downloads nothing'
    Assert-Equal @(Get-ChildItem -LiteralPath $cfg -Recurse -Filter 'hikari-*.lua').Count 0 'uninstalled'
}

Test-Case 'preview build through iex: says so right after the title, in both languages; a release does not' {
    $d = New-TestDir 'iex-preview'
    $zip = New-TestReleaseZip $d
    $rel = New-TestRelease -Dir $d -Zip $zip -Version 'preview-abc1234'
    $note = 'Preview build (preview-abc1234). To go back to the stable version: irm https://github.com/SCEPTICG/hikari-mpv/releases/latest/download/hikari.ps1 | iex'
    $run = Invoke-IexHarness -Script $rel.Script -Downloads $rel.Downloads -Stdin @('0')
    Assert-SessionClean $run 0
    $lines = @($run.Text -split "`n")
    $at = [array]::IndexOf($lines, '  hikari preview-abc1234')
    Assert-True ($at -ge 0) ('title; output: ' + $run.Text)
    Assert-Equal $lines[$at + 1] '' 'a blank line under the title'
    Assert-Equal $lines[$at + 2] ('  ' + $note) 'notice right after the title'
    $saved = $env:HIKARI_LANG
    try {
        $env:HIKARI_LANG = 'es'
        $run = Invoke-IexHarness -Script $rel.Script -Downloads $rel.Downloads -Stdin @('0')
    }
    finally { $env:HIKARI_LANG = $saved }
    Assert-SessionClean $run 0
    Assert-True ($run.Text.Contains('Versi' + [char]0xF3 + 'n de prueba (preview-abc1234). Para volver a la estable: irm https://github.com/SCEPTICG/hikari-mpv/releases/latest/download/hikari.ps1 | iex')) ('Spanish; output: ' + $run.Text)

    $rel = New-TestRelease -Dir (New-TestDir 'iex-preview-release') -Zip $zip
    $run = Invoke-IexHarness -Script $rel.Script -Downloads $rel.Downloads -Stdin @('0')
    Assert-SessionClean $run 0
    Assert-True (-not $run.Text.Contains('Preview build')) ('a release: no notice; output: ' + $run.Text)
    $run = Invoke-IexHarness -Script $InstallScript -Stdin @('0')
    Assert-True (-not $run.Text.Contains('Preview build')) ('the repository version (dev): no notice; output: ' + $run.Text)
}

Test-Case 'preview build X.Y.Z+dev.<commit> through iex: says so right after the title' {
    $d = New-TestDir 'iex-preview-dev'
    $zip = New-TestReleaseZip $d
    $rel = New-TestRelease -Dir $d -Zip $zip -Version '0.5.0+dev.abc1234'
    $note = 'Preview build (0.5.0+dev.abc1234). To go back to the stable version: irm https://github.com/SCEPTICG/hikari-mpv/releases/latest/download/hikari.ps1 | iex'
    $run = Invoke-IexHarness -Script $rel.Script -Downloads $rel.Downloads -Stdin @('0')
    Assert-SessionClean $run 0
    $lines = @($run.Text -split "`n")
    $at = [array]::IndexOf($lines, '  hikari 0.5.0+dev.abc1234')
    Assert-True ($at -ge 0) ('title; output: ' + $run.Text)
    Assert-Equal $lines[$at + 2] ('  ' + $note) 'notice right after the title'
}

Test-Case 'release with a wrong hash: zip refused, nothing installed, temp removed' {
    $d = New-TestDir 'iex-badhash'
    $tmp = New-TestDir 'iex-badhash-tmp'
    $rel = New-TestRelease -Dir $d -Zip (New-TestReleaseZip $d) -ZipSha256 ('b' * 64)
    $cfg = P @($d, 'mpv')
    $run = Invoke-IexHarness -Script $rel.Script -Downloads $rel.Downloads -Mode create -Action 'install' -Target $cfg -YesValue 'true' -TempDir $tmp
    Assert-SessionClean $run 1
    Assert-AdminWarning $run
    Assert-True $run.Report.TlsTouched ('the downloader changed SecurityProtocol, so putting it back was tested; downloads: ' + [string]::Join(' ', @($run.Report.Downloads)) + '; output: ' + $run.Text)
    Assert-True ($run.Text.Contains('does not match its expected SHA256')) ('message; output: ' + $run.Text)
    Assert-Equal ([string]::Join(' ', @($run.Report.Downloads))) $TestReleaseUrl 'only the zip was fetched'
    Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'scripts')))) 'nothing installed'
    Assert-Equal @(Get-HikariTempLeftovers $tmp).Count 0 'temp folder removed'
}

Test-Case 'options through [scriptblock]::Create: -Yes:$false is not -Yes' {
    # -Yes without -Action is a usage error (2); -Yes:$false shows the menu (0 on Exit).
    $run = Invoke-IexHarness -Script $InstallScript -Mode create -YesValue 'true'
    Assert-SessionClean $run 2
    $run = Invoke-IexHarness -Script $InstallScript -Mode create -YesValue 'false' -Stdin @('0')
    Assert-SessionClean $run 0
}

Test-Case '-Version through [scriptblock]::Create: versions shown, exit 0, nothing left in the session' {
    $d = New-TestDir 'iex-version'
    $rel = New-TestRelease -Dir $d -Zip (New-TestReleaseZip $d)
    $cfg = P @($d, 'mpv')
    $run = Invoke-IexHarness -Script $rel.Script -Downloads $rel.Downloads -Mode create -ShowVersion -Target $cfg
    Assert-SessionClean $run 0
    Assert-True ($run.Text.Contains('This installer: hikari 9.9.9')) ('installer version; output: ' + $run.Text)
    Assert-True ($run.Text.Contains('config folder (' + $cfg + '): not installed')) ('-Target; output: ' + $run.Text)
    Assert-Equal @($run.Report.Downloads).Count 0 'nothing downloaded'
    Assert-True (-not $run.Text.Contains('running as administrator')) 'no administrator question: it only reads'
    Assert-True (-not (Test-Path -LiteralPath $cfg)) 'nothing created'
}

Test-Case '-File: the exit code reaches the caller' {
    # An invalid -Action is reported on stderr; Windows PowerShell 5.1 would throw
    # on it here (2>&1 with 'Stop') instead of letting the exit code be checked.
    $ErrorActionPreference = 'Continue'
    $saved = $env:HIKARI_INSTALL_TEST
    $env:HIKARI_INSTALL_TEST = ''
    try {
        $out = & $script:Pwsh -NoProfile -NonInteractive -File $InstallScript -Yes 2>&1
        Assert-Equal $LASTEXITCODE 2 ('-Yes without -Action: ' + [string]::Join(' ', @($out)))
        $out = & $script:Pwsh -NoProfile -NonInteractive -File $InstallScript -Action nonsense 2>&1
        Assert-True ($LASTEXITCODE -ne 0) 'invalid -Action fails'
        $out = '0' | & $script:Pwsh -NoProfile -File $InstallScript -NoMenu 2>&1
        Assert-Equal $LASTEXITCODE 0 ('exit from the menu: ' + [string]::Join(' ', @($out)))
        $out = @(& $script:Pwsh -NoProfile -NonInteractive -File $InstallScript -Version 2>&1 | ForEach-Object { [string]$_ })
        Assert-Equal $LASTEXITCODE 0 ('-Version: ' + [string]::Join(' ', $out))
        Assert-Equal $out[0] 'This installer: hikari dev' '-Version output'
        # -Action blocks as the Windows installer runs it: -File, no -Yes, no console.
        $cfg = P @((New-TestDir 'blocks-file'), 'portable_config')
        Set-TestFile (P @($cfg, $script:RecordName)) "hikari_version=0.14.0`r`nanime4k=hikari`r`n"
        Set-TestFile (P @($cfg, 'input.conf')) "q quit-watch-later`r`n"
        Copy-Item -LiteralPath (P @($RepoRoot, 'portable_config', 'hikari-language.conf')) -Destination (P @($cfg, 'hikari-language.conf'))
        $env:HIKARI_MPV_LANG = 'pt-BR'
        try { $out = @(& $script:Pwsh -NoProfile -NonInteractive -ExecutionPolicy Bypass -File $InstallScript -Action blocks -Target $cfg 2>&1 | ForEach-Object { [string]$_ }) }
        finally { Remove-Item Env:\HIKARI_MPV_LANG -ErrorAction SilentlyContinue }
        Assert-Equal $LASTEXITCODE 0 ('-Action blocks: ' + [string]::Join(' ', $out))
        Assert-Equal (Get-TestText (P @($cfg, 'hikari-language.conf'))) (Get-HikariLanguageConfText 'pt-BR') '-Action blocks wrote the language'
        $inputText = Get-TestText (P @($cfg, 'input.conf'))
        Assert-True ($inputText.StartsWith("q quit-watch-later`r`n") -and $inputText.Contains('Alt+l  script-binding hikari_language/open-menu')) ('-Action blocks wrote input.conf: ' + $inputText)
        Assert-True (Test-Path -LiteralPath (P @($cfg, 'mpv.conf'))) '-Action blocks wrote mpv.conf'
        $out = @(& $script:Pwsh -NoProfile -NonInteractive -File $InstallScript -Action blocks -Target (P @($cfg, 'nope')) 2>&1 | ForEach-Object { [string]$_ })
        Assert-Equal $LASTEXITCODE 1 ('-Action blocks, not installed: ' + [string]::Join(' ', $out))
    }
    finally { $env:HIKARI_INSTALL_TEST = $saved }
}

# Only in an elevated run (the Windows runners of GitHub Actions): the real
# machine, no fake environment. The rule itself is also tested with a fake
# administrator above ('administrator: warned and asked ...').
if ($RealAdmin) {
    Test-Case 'administrator for real: -Yes refuses a folder in the user''s TEMP, in the session and with -File' {
        $base = P @($UserTemp, ('hikari-admin-' + [guid]::NewGuid().ToString('N')))
        $cfg = P @($base, 'mpv')
        try {
            Assert-True (-not (Test-HikariUnderSystemDirs -Env (New-HikariEnvironment) -Path $cfg)) ('the user TEMP is not under Program Files or ProgramData: ' + $cfg)
            Assert-Equal (Invoke-HikariMain -Action 'install' -Target @($cfg) -Yes $true) 2 'install refused'
            Assert-True $script:HikariElevated 'seen as administrator'
            Assert-True (@($script:HikariWarnings | Where-Object { $_ -like '*running as administrator*' }).Count -eq 1) 'warned once'
            Assert-True (-not (Test-Path -LiteralPath $cfg)) 'nothing created'
            # The same through a real run of the file, as a user would start it.
            $ErrorActionPreference = 'Continue'
            $saved = $env:HIKARI_INSTALL_TEST
            $env:HIKARI_INSTALL_TEST = ''
            try { $out = @(& $script:Pwsh -NoProfile -NonInteractive -File $InstallScript -Action install -Target $cfg -Yes 2>&1 | ForEach-Object { [string]$_ }) }
            finally { $env:HIKARI_INSTALL_TEST = $saved }
            $text = [string]::Join("`n", $out)
            Assert-Equal $LASTEXITCODE 2 ('-File exit code; output: ' + $text)
            Assert-True ($text.Contains('only folders under Program Files or ProgramData are allowed')) ('-File message; output: ' + $text)
            Assert-True (-not (Test-Path -LiteralPath $cfg)) 'nothing created by -File'
        }
        finally { Remove-Item -LiteralPath $base -Recurse -Force -ErrorAction SilentlyContinue }
    }
}
else { Write-Host 'skip administrator for real: this run is not elevated (the rule is tested with a fake administrator)' }

# ---------------------------------------------------------------------------
# Migration from sosc (the name of hikari until v0.3.0)
# ---------------------------------------------------------------------------

# The real installer of sosc 0.3.0 and its files, taken from the v0.3.0 tag. It
# runs in a separate pwsh (its $script: names would clash with hikari's here),
# with the fake downloads of New-FakeArtifacts. Skipped without git or the tag.
$SoscRepo = $null
$gitOk = $false
try { & git -C $RepoRoot cat-file -e 'v0.3.0:install/sosc.ps1' 2>$null; $gitOk = ($LASTEXITCODE -eq 0) } catch { $gitOk = $false }
if ($gitOk) {
    $SoscRepo = P @($TestRoot, 'sosc-repo')
    New-Item -ItemType Directory -Path (P @($SoscRepo, 'install')) -Force | Out-Null
    $tar = P @($TestRoot, 'sosc-0.3.0.tar')
    & git -C $RepoRoot archive --format=tar -o $tar v0.3.0 portable_config
    & tar -xf $tar -C $SoscRepo
    $SoscOriginal = [string]::Join("`n", @(& git -C $RepoRoot show 'v0.3.0:install/sosc.ps1')) + "`n"
}
else { Write-Host 'skip migration from sosc 0.3.0: no git or no v0.3.0 tag in this copy' }

# Runs sosc 0.3.0 with -Yes on a folder (artifacts from New-FakeArtifacts in
# $Dl): exit code, and its output in $script:SoscOut.
function Invoke-Sosc030 {
    param([string]$Cfg, [string]$Dl, [string]$Action, [string]$Anime4K = '')
    # As in Invoke-IexHarness: stderr of the child must not throw under 5.1.
    $ErrorActionPreference = 'Continue'
    $text = $SoscOriginal
    # Today's pins, so the fake downloads serve it after Renovate moves them.
    $text = $text -replace "(?m)^\`$script:UoscUrl = '[^']*'", ("`$script:UoscUrl = '" + $script:UoscUrl + "'")
    $text = $text -replace "(?m)^\`$script:ThumbfastUrl = '[^']*'", ("`$script:ThumbfastUrl = '" + $script:ThumbfastUrl + "'")
    $text = $text -replace "(?m)^\`$script:UoscSha256 = '[0-9a-f]{64}'", ("`$script:UoscSha256 = '" + $script:UoscSha256 + "'")
    $text = $text -replace "(?m)^\`$script:ThumbfastSha256 = '[0-9a-f]{64}'", ("`$script:ThumbfastSha256 = '" + $script:ThumbfastSha256 + "'")
    $text = $text -replace "(?m)^\`$script:Anime4KSha256 = '[0-9a-f]{64}'", ("`$script:Anime4KSha256 = '" + $script:Anime4KSha256 + "'")
    $ps1 = P @($SoscRepo, 'install', 'sosc.ps1')
    [System.IO.File]::WriteAllText($ps1, $text)
    $map = P @($Dl, 'downloads.json')
    ($script:FakeDownloads | ConvertTo-Json) | Set-Content -LiteralPath $map
    $runner = P @($Dl, 'run-sosc.ps1')
    Set-Content -LiteralPath $runner -Value @'
param([string]$Ps1, [string]$Map, [string]$Action, [string]$Target, [string]$Anime4K)
$global:SoscMap = @{}
foreach ($p in (Get-Content -Raw -LiteralPath $Map | ConvertFrom-Json).PSObject.Properties) { $global:SoscMap[$p.Name] = [string]$p.Value }
function global:Invoke-WebRequest { param([string]$Uri, [string]$OutFile, [switch]$UseBasicParsing) Copy-Item -LiteralPath $global:SoscMap[$Uri] -Destination $OutFile -Force }
$env:SOSC_LANG = 'en'
Remove-Item Env:HIKARI_INSTALL_TEST -ErrorAction SilentlyContinue
& $Ps1 -Action $Action -Target $Target -Anime4K $Anime4K -Yes
exit $LASTEXITCODE
'@
    $out = & $script:Pwsh -NoProfile -NonInteractive -File $runner -Ps1 $ps1 -Map $map -Action $Action -Target $Cfg -Anime4K $Anime4K 2>&1
    $script:SoscOut = [string]::Join("`n", @($out | ForEach-Object { [string]$_ }))
    return $LASTEXITCODE
}

# The Mac of SCEPTICG (see install.test.sh) as it would look on Windows: CRLF,
# Anime4K installed by hand with keys and a profile line, a broken aniskip.lua,
# an old uosc with its own uosc.conf.
function New-MacLikeConfig {
    param([string]$Cfg)
    foreach ($n in @('Anime4K_Clamp_Highlights.glsl', 'Anime4K_Restore_CNN_M.glsl', 'Anime4K_Upscale_CNN_x2_M.glsl', 'Anime4K_Thin_HQ.glsl')) {
        Set-TestFile (P @($Cfg, 'shaders', $n)) ('// mine ' + $n)
    }
    Set-TestFile (P @($Cfg, 'scripts', 'aniskip.lua')) '404: Not Found'
    Set-TestFile (P @($Cfg, 'scripts', 'uosc', 'main.lua')) '-- old uosc'
    Set-TestFile (P @($Cfg, 'script-opts', 'uosc.conf')) "timeline_style=line`r`nautohide=no`r`n"
    Set-TestFile (P @($Cfg, 'watch_later', 'ABCDEF')) 'start=123'
    Set-TestFile (P @($Cfg, 'mpv.conf')) ("profile=high-quality`r`nosc=no`r`ntarget-trc=gamma2.2`r`n`r`n[anime4k-720]`r`n" +
        "profile-cond=get(`"height`", 0) <= 810`r`nglsl-shaders=`"~~/shaders/Anime4K_Clamp_Highlights.glsl;~~/shaders/Anime4K_Restore_CNN_M.glsl`"`r`n")
    Set-TestFile (P @($Cfg, 'input.conf')) ($OfficialA4kKeys +
        "CTRL+3 no-osd change-list glsl-shaders set `"~~/shaders/Anime4K_Upscale_CNN_x2_M.glsl`"; show-text `"C`"`r`n" +
        "CTRL+t cycle-values target-trc auto gamma2.2`r`nWHEEL_UP add volume -2`r`n")
}

# Names and contents under the folder that still say sosc ('' when none).
function Get-SoscLeft {
    param([string]$Cfg)
    $hits = @(Get-ChildItem -LiteralPath $Cfg -Recurse -Force | Where-Object {
            $_.Name -like '*sosc*' -or (-not $_.PSIsContainer -and [System.IO.File]::ReadAllText($_.FullName) -match '(?i)sosc') } |
        ForEach-Object { Get-HikariRelativePath -Path $_.FullName -Root $Cfg } | Sort-Object)
    return [string]::Join(',', $hits)
}

if ($null -ne $SoscRepo) {
    Test-Case 'sosc 0.3.0 -> hikari: the Mac-like folder, Anime4K taken over; uninstall gives back the folder from before sosc' {
        $d = New-TestDir 'mig-mac'
        $dl = P @($d, 'dl')
        $art = New-FakeArtifacts $dl
        $cfg = P @($d, 'mpv')
        New-MacLikeConfig $cfg
        $pre = @{}
        foreach ($f in @('mpv.conf', 'input.conf', 'script-opts/uosc.conf', 'scripts/aniskip.lua', 'shaders/Anime4K_Thin_HQ.glsl')) {
            $pre[$f] = Get-TestText (P (@($cfg) + ($f -split '/')))
        }
        Assert-Equal (Invoke-Sosc030 -Cfg $cfg -Dl $dl -Action 'install' -Anime4K 'yes') 0 ('sosc 0.3.0 install: ' + $script:SoscOut)
        $soscRecord = Get-TestText (P @($cfg, 'sosc-installed.txt'))
        Assert-True ($soscRecord.Contains("anime4k=sosc`r`n")) 'sosc took Anime4K over'
        Assert-Equal @([regex]::Matches((Get-TestText (P @($cfg, 'input.conf'))), '(?m)^# sosc: CTRL\+')).Count 4 'sosc turned 4 keys off'
        Assert-Equal @([regex]::Matches((Get-TestText (P @($cfg, 'mpv.conf'))), '(?m)^# sosc: glsl-shaders')).Count 1 'and the profile line'
        $soscFirst = ([regex]::Match($soscRecord, '(?m)^first_backup=(.*?)\r?$')).Groups[1].Value
        $soscBlockAt = @((Get-TestText (P @($cfg, 'input.conf'))) -split "`r?`n").IndexOf('# >>> sosc (managed block, do not edit) >>>')
        $soscBackups = @(Get-ChildItem -LiteralPath $d -Directory | Where-Object { $_.Name -like 'mpv-respaldo-sosc-*' }).Count
        Assert-True ($soscBackups -ge 1) 'sosc made its backup'
        # What SCEPTICG did afterwards, outside the blocks, and his choices.
        [System.IO.File]::AppendAllText((P @($cfg, 'input.conf')), "p script-binding sosc_palettes/open-menu`r`n")
        [System.IO.File]::AppendAllText((P @($cfg, 'mpv.conf')), "script-opts-append=sosc-update-enabled=no`r`n")
        Set-TestFile (P @($cfg, 'sosc-palette.conf')) "# Generated by sosc-palettes.lua. Palette: sceptic`nscript-opts-append=sosc_palettes-palette=sceptic`n"
        Set-TestFile (P @($cfg, 'sosc-update.txt')) "last_check=1800000000`n"

        $cand = New-HikariCandidate -Env (New-FakeEnv $d) -Kind 'mpv' -Exe '' -ConfigDir $cfg -Portable $false
        Assert-True ($cand.Sosc -and $cand.Installed) 'the folder is seen as sosc'
        Assert-Equal (Get-HikariCandidateTags $cand) '[sosc installed: it becomes hikari]' 'tag'
        $backup = Invoke-TestInstall $cand $art '20261009-120000'
        Assert-Equal (Get-SoscLeft $cfg) 'hikari-installed.txt' 'nothing of sosc left (only the first backup in the record)'
        $rec = Read-HikariRecord $cfg
        Assert-Equal $rec.Values['first_backup'] $soscFirst 'first backup inherited'
        Assert-True (Test-Path -LiteralPath (P @($soscFirst, 'sosc-backup-original.txt'))) 'it is the one from before sosc'
        Assert-Equal $rec.Values['anime4k'] 'hikari' 'Anime4K is hikari''s now'
        Assert-Equal $rec.Values['uosc_preexisting'] 'yes' 'uosc was there before sosc'
        Assert-Equal @($rec.Values.Keys | Where-Object { $_ -like 'sosc*' }).Count 0 'no sosc keys'
        Assert-Equal @($rec.Moved).Count 4 'moved shaders inherited'
        Assert-Equal @($rec.Commented).Count 4 'turned-off keys inherited'
        Assert-Equal @($rec.CommentedMpv).Count 1 'turned-off mpv.conf line inherited'
        Assert-Equal @($rec.Broken).Count 1 'aniskip inherited'
        $in = Get-TestText (P @($cfg, 'input.conf'))
        Assert-Equal @([regex]::Matches($in, '(?m)^# hikari: CTRL\+')).Count 4 'keys still off, with the hikari prefix'
        Assert-Equal @(($in -split "`r?`n")).IndexOf('# >>> hikari (managed block, do not edit) >>>') $soscBlockAt 'block in the same place'
        Assert-True ($in.Contains("`r`np script-binding hikari_palettes/open-menu`r`n")) 'p of the user points to hikari'
        Assert-True ($in.Contains('Ctrl+1  script-message-to hikari_upscale set-mode a')) 'hikari keys'
        $mpv = Get-TestText (P @($cfg, 'mpv.conf'))
        Assert-True ($mpv.Contains("`r`n# hikari: glsl-shaders=")) 'profile line still off, hikari prefix'
        Assert-True ($mpv.Contains("`r`nscript-opts-append=hikari-update-enabled=no`r`n")) 'mpv.conf line of the user changed'
        Assert-True ($mpv.EndsWith("# <<< hikari <<<`r`n")) 'block at the end, CRLF kept'
        Assert-Equal @($script:HikariWarnings | Where-Object { $_ -like '*line of yours changed from sosc to hikari*' }).Count 2 'one warning per changed line'
        Assert-Equal (Get-TestText (P @($cfg, 'hikari-palette.conf'))) "# Generated by hikari-palettes.lua. Palette: sceptic`nscript-opts-append=hikari_palettes-palette=sceptic`n" 'palette choice kept'
        Assert-Equal (Get-TestText (P @($cfg, 'hikari-originales', 'script-opts', 'uosc.conf'))) $pre['script-opts/uosc.conf'] 'uosc.conf from before sosc kept aside'
        Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'hikari-update.txt')))) 'update state not carried over'
        Assert-Equal @(Get-ChildItem -LiteralPath $d -Directory | Where-Object { $_.Name -like 'mpv-respaldo-sosc-*' }).Count $soscBackups 'old sosc backups left alone'
        Assert-True (Test-Path -LiteralPath (P @($backup, 'sosc-installed.txt'))) 'the backup has the files of sosc'
        Assert-True (Test-Path -LiteralPath (P @($backup, 'sosc-originales', 'script-opts', 'uosc.conf'))) 'and sosc-originales'
        Assert-True (-not (Test-Path -LiteralPath (P @($backup, 'hikari-backup-original.txt')))) 'not marked as the original'

        $script:HikariWarnings.Clear()
        [void](Invoke-TestInstall $cand $art '20261009-120100')
        Assert-Equal @([regex]::Matches((Get-TestText (P @($cfg, 'input.conf'))), '# hikari: # hikari:')).Count 0 'update: not turned off twice'
        Assert-Equal @($script:HikariWarnings | Where-Object { $_ -like '*sosc*' }).Count 0 'update: nothing more to migrate'

        [void](Uninstall-HikariTarget -Candidate $cand -Stamp '20261009-120200')
        Assert-Equal (Get-TestText (P @($cfg, 'mpv.conf'))) ($pre['mpv.conf'] + "script-opts-append=hikari-update-enabled=no`r`n") 'mpv.conf as before sosc (plus the line of the user)'
        Assert-Equal (Get-TestText (P @($cfg, 'input.conf'))) ($pre['input.conf'] + "p script-binding hikari_palettes/open-menu`r`n") 'input.conf as before sosc (plus the line of the user)'
        Assert-Equal (Get-TestText (P @($cfg, 'script-opts', 'uosc.conf'))) $pre['script-opts/uosc.conf'] 'uosc.conf as before sosc'
        Assert-Equal (Get-TestText (P @($cfg, 'scripts', 'aniskip.lua'))) $pre['scripts/aniskip.lua'] 'aniskip.lua back'
        Assert-Equal (Get-TestText (P @($cfg, 'shaders', 'Anime4K_Thin_HQ.glsl'))) $pre['shaders/Anime4K_Thin_HQ.glsl'] 'own shaders back'
        Assert-Equal (Get-TestShaders (P @($cfg, 'shaders'))) 'Anime4K_Clamp_Highlights.glsl,Anime4K_Restore_CNN_M.glsl,Anime4K_Thin_HQ.glsl,Anime4K_Upscale_CNN_x2_M.glsl' 'only the own shaders'
        Assert-Equal (Get-SoscLeft $cfg) '' 'sosc is not put back'
        Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'hikari-installed.txt'))) -and -not (Test-Path -LiteralPath (P @($cfg, 'scripts-desactivados')))) 'record and set-aside folders gone'
    }

    Test-Case 'sosc 0.3.0 -> uninstall with hikari straight away: the folder from before sosc' {
        $d = New-TestDir 'mig-uninst'
        $dl = P @($d, 'dl')
        [void](New-FakeArtifacts $dl)
        $cfg = P @($d, 'mpv')
        New-MacLikeConfig $cfg
        $pre = @{}
        foreach ($f in @('mpv.conf', 'input.conf', 'script-opts/uosc.conf')) { $pre[$f] = Get-TestText (P (@($cfg) + ($f -split '/'))) }
        Assert-Equal (Invoke-Sosc030 -Cfg $cfg -Dl $dl -Action 'install' -Anime4K 'yes') 0 ('sosc 0.3.0 install: ' + $script:SoscOut)
        Assert-Equal (Invoke-HikariMain -Action 'uninstall' -Target @($cfg) -Yes $true) 0 'uninstall'
        foreach ($f in $pre.Keys) { Assert-Equal (Get-TestText (P (@($cfg) + ($f -split '/')))) $pre[$f] ($f + ' as before sosc') }
        Assert-Equal (Get-SoscLeft $cfg) '' 'nothing of sosc left'
        $hikariLeft = @(Get-ChildItem -LiteralPath $cfg -Recurse -Force | Where-Object { $_.Name -like 'hikari*' } | ForEach-Object { $_.Name } | Sort-Object)
        Assert-Equal ([string]::Join(',', $hikariLeft)) 'hikari-palette.conf,hikari-subs.conf,hikari-upscale.conf' 'of hikari only the saved choices (kept by default)'
    }

    Test-Case 'sosc 0.3.0 -> hikari cut short (choices moved, sosc record still there): the next run finishes it' {
        $d = New-TestDir 'mig-cut'
        $dl = P @($d, 'dl')
        $art = New-FakeArtifacts $dl
        $cfg = P @($d, 'mpv')
        New-MacLikeConfig $cfg
        $pre = @{}
        foreach ($f in @('mpv.conf', 'input.conf', 'script-opts/uosc.conf', 'scripts/aniskip.lua')) { $pre[$f] = Get-TestText (P (@($cfg) + ($f -split '/'))) }
        Assert-Equal (Invoke-Sosc030 -Cfg $cfg -Dl $dl -Action 'install' -Anime4K 'yes') 0 ('sosc 0.3.0 install: ' + $script:SoscOut)
        $soscFirst = ([regex]::Match((Get-TestText (P @($cfg, 'sosc-installed.txt'))), '(?m)^first_backup=(.*?)\r?$')).Groups[1].Value
        # What a migration cut short leaves: blocks, lines turned off, choices and
        # sosc-originales carried over; the record and scripts of sosc still there.
        foreach ($name in @('mpv.conf', 'input.conf')) {
            $t = (Get-TestText (P @($cfg, $name))).Replace($script:SoscBlockBegin, $script:BlockBegin).Replace($script:SoscBlockEnd, $script:BlockEnd)
            [System.IO.File]::WriteAllText((P @($cfg, $name)), ($t -replace '(?m)^# sosc: ', '# hikari: '))
        }
        foreach ($n in $script:SoscChoices) {
            $from = P @($cfg, ('sosc-' + $n + '.conf'))
            if (-not (Test-Path -LiteralPath $from)) { continue }
            [System.IO.File]::WriteAllText((P @($cfg, ('hikari-' + $n + '.conf'))), (Get-TestText $from).Replace('sosc', 'hikari'))
            Remove-Item -LiteralPath $from
        }
        Move-Item -LiteralPath (P @($cfg, 'sosc-originales')) -Destination (P @($cfg, 'hikari-originales'))
        Assert-True (Test-Path -LiteralPath (P @($cfg, 'sosc-installed.txt'))) 'sosc record still there'

        $cand = New-HikariCandidate -Env (New-FakeEnv $d) -Kind 'mpv' -Exe '' -ConfigDir $cfg -Portable $false
        Assert-True $cand.Sosc 'still seen as sosc'
        [void](Invoke-TestInstall $cand $art '20261009-150000')
        Assert-Equal (Get-SoscLeft $cfg) 'hikari-installed.txt' 'nothing of sosc left'
        $rec = Read-HikariRecord $cfg
        Assert-Equal $rec.Values['first_backup'] $soscFirst 'first backup inherited'
        Assert-Equal $rec.Values['anime4k'] 'hikari' 'Anime4K is hikari''s'
        Assert-Equal @([regex]::Matches((Get-TestText (P @($cfg, 'input.conf'))), '# hikari: # hikari:')).Count 0 'not turned off twice'
        [void](Uninstall-HikariTarget -Candidate $cand -Stamp '20261009-150100')
        foreach ($f in $pre.Keys) { Assert-Equal (Get-TestText (P (@($cfg) + ($f -split '/')))) $pre[$f] ($f + ' as before sosc') }
    }
}
else {
    Write-Host 'skip migration from sosc 0.3.0: the v0.3.0 tag is not in this copy'
}

Test-Case 'sosc copied by hand (no record): its files go, choices and user lines change to hikari' {
    $d = New-TestDir 'mig-manual'
    $art = New-FakeArtifacts (P @($d, 'dl'))
    $cfg = P @($d, 'mpv')
    Set-TestFile (P @($cfg, 'scripts', 'sosc-palettes.lua')) '-- sosc palettes'
    Set-TestFile (P @($cfg, 'script-opts', 'sosc-title.conf')) "enabled=yes`n"
    Set-TestFile (P @($cfg, 'sosc-palette.conf')) "script-opts-append=sosc_palettes-palette=nord`n"
    Set-TestFile (P @($cfg, 'mpv.conf')) "volume=50`ninclude=`"~~/sosc-palette.conf`"`n# include=`"~~/sosc-subs.conf`" (a comment of mine)`n"
    Set-TestFile (P @($cfg, 'input.conf')) "Alt+p script-binding sosc_palettes/open-menu`nCtrl+9 script-message-to sosc_upscale set-mode auto`n"
    $cand = New-HikariCandidate -Env (New-FakeEnv $d) -Kind 'mpv' -Exe '' -ConfigDir $cfg -Portable $false
    Assert-True $cand.Sosc 'seen as sosc'
    $backup = Invoke-TestInstall $cand $art '20261009-130000' 'no'
    Assert-Equal (Get-SoscLeft $cfg) 'mpv.conf' 'only the comment of the user says sosc'
    Assert-Equal (Get-TestText (P @($cfg, 'hikari-palette.conf'))) "script-opts-append=hikari_palettes-palette=nord`n" 'choice kept'
    Assert-True ((Get-TestText (P @($cfg, 'mpv.conf'))).StartsWith("volume=50`ninclude=`"~~/hikari-palette.conf`"`n# include=`"~~/sosc-subs.conf`" (a comment of mine)`n")) 'user lines changed, comment left'
    $in = Get-TestText (P @($cfg, 'input.conf'))
    Assert-True ($in.StartsWith("Alt+p script-binding hikari_palettes/open-menu`nCtrl+9 script-message-to hikari_upscale set-mode auto`n")) 'bindings changed'
    Assert-Equal @([regex]::Matches($in, '(?m)^Alt\+p')).Count 1 'Alt+p not repeated in the block'
    Assert-True (Test-Path -LiteralPath (P @($backup, 'hikari-backup-original.txt'))) 'no sosc record: the backup is the original'
}

Test-Case 'a broken sosc block: refused, nothing changed' {
    $d = New-TestDir 'mig-broken'
    $art = New-FakeArtifacts (P @($d, 'dl'))
    $cfg = P @($d, 'mpv')
    $text = "volume=50`n# >>> sosc (managed block, do not edit) >>>`nosc=no`n"
    Set-TestFile (P @($cfg, 'mpv.conf')) $text
    Set-TestFile (P @($cfg, 'sosc-installed.txt')) "sosc_version=0.3.0`n"
    $cand = New-HikariCandidate -Env (New-FakeEnv $d) -Kind 'mpv' -Exe '' -ConfigDir $cfg -Portable $false
    Assert-Throws { [void](Invoke-TestInstall $cand $art '20261009-140000' 'no') } -Like '*mpv.conf (sosc) has an incomplete*' -What 'install'
    Assert-Equal (Get-TestText (P @($cfg, 'mpv.conf'))) $text 'mpv.conf untouched'
    Assert-True ((Test-Path -LiteralPath (P @($cfg, 'sosc-installed.txt'))) -and -not (Test-Path -LiteralPath (P @($cfg, 'hikari-installed.txt'))) -and
        -not (Test-Path -LiteralPath (P @($cfg, 'scripts')))) 'nothing installed or removed'
}

Test-Case 'only the files sosc installed count as sosc: a sosc-otro.lua of someone else stays' {
    $d = New-TestDir 'mig-foreign'
    $cfg = P @($d, 'mpv')
    Set-TestFile (P @($cfg, 'scripts', 'sosc-otro.lua')) '-- not sosc'
    Set-TestFile (P @($cfg, 'script-opts', 'sosc-otro.conf')) "x=1`n"
    Assert-True (-not (Test-HikariSoscPresent $cfg)) 'not seen as sosc'
    Set-TestFile (P @($cfg, 'scripts', 'sosc-skip.lua')) '-- sosc skip'
    Set-TestFile (P @($cfg, 'script-opts', 'sosc-skip.conf')) "x=1`n"
    Assert-True (Test-HikariSoscPresent $cfg) 'sosc-skip.lua is sosc'
    Invoke-HikariSoscMigration $cfg
    Assert-True ((Test-Path -LiteralPath (P @($cfg, 'scripts', 'sosc-otro.lua'))) -and (Test-Path -LiteralPath (P @($cfg, 'script-opts', 'sosc-otro.conf')))) 'the others stay'
    Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'scripts', 'sosc-skip.lua'))) -and -not (Test-Path -LiteralPath (P @($cfg, 'script-opts', 'sosc-skip.conf')))) 'sosc''s go'
}

Test-Case 'sosc names in lines of the user: only whole names change' {
    Assert-Equal (ConvertFrom-HikariSoscText 'p script-binding sosc_palettes/open-menu') 'p script-binding hikari_palettes/open-menu' 'binding'
    Assert-Equal (ConvertFrom-HikariSoscText 'include="~~/sosc-subs.conf"') 'include="~~/hikari-subs.conf"' 'include'
    Assert-Equal (ConvertFrom-HikariSoscText 'script-opts-append=sosc-update-enabled=no') 'script-opts-append=hikari-update-enabled=no' 'option'
    Assert-Equal (ConvertFrom-HikariSoscText 'sosc_skip-x=1') 'hikari_skip-x=1' 'at the start'
    Assert-Equal (ConvertFrom-HikariSoscText 'x script-binding mysosc_skipper/x') 'x script-binding mysosc_skipper/x' 'mysosc_skipper'
    Assert-Equal (ConvertFrom-HikariSoscText 'a-sosc-skip=2,b_sosc_skip=3,Xsosc-skip,9sosc-skip') 'a-sosc-skip=2,b_sosc_skip=3,Xsosc-skip,9sosc-skip' 'after a letter, digit, _ or -'
    Assert-Equal (ConvertFrom-HikariSoscText 'sosc-otro sosc_palette sosc-palettes') 'sosc-otro hikari_palette hikari-palettes' 'only its names'
}

Test-Case 'a changed line with control characters: not sent to the terminal' {
    $d = New-TestDir 'mig-cntrl'
    $cfg = P @($d, 'mpv')
    Set-TestFile (P @($cfg, 'scripts', 'sosc-skip.lua')) '-- sosc skip'
    $esc = [string][char]27
    $bel = [string][char]7
    Set-TestFile (P @($cfg, 'input.conf')) ("k script-binding sosc_skip/x " + $esc + "[31mred" + $bel + "`n")
    Invoke-HikariSoscMigration $cfg
    Assert-Equal (Get-TestText (P @($cfg, 'input.conf'))) ("k script-binding hikari_skip/x " + $esc + "[31mred" + $bel + "`n") 'changed in the file as it was'
    $w = @($script:HikariWarnings | Where-Object { $_ -like '*line of yours changed*' })
    Assert-Equal $w.Count 1 'one warning'
    Assert-Equal $w[0] 'input.conf: line of yours changed from sosc to hikari: k script-binding hikari_skip/x [31mred' 'without control characters'
}

Test-Case 'links where sosc''s choices and record go: nothing written through them' {
    $d = New-TestDir 'mig-links'
    $cfg = P @($d, 'mpv')
    $outside = P @($d, 'outside')
    New-Item -ItemType Directory -Path $outside -Force | Out-Null
    Set-TestFile (P @($cfg, 'sosc-palette.conf')) "script-opts-append=sosc_palettes-palette=nord`n"
    Set-TestFile (P @($cfg, 'sosc-subs.conf')) "script-opts-append=sosc_subs-style=box`n"
    Set-TestFile (P @($cfg, 'sosc-installed.txt')) "sosc_version=0.3.0`n"
    # Links to files that are not there. Windows PowerShell 5.1 only makes a link
    # to something that exists, so the targets are made first and removed after.
    $targets = @((P @($outside, 'palette.conf')), (P @($outside, 'record.txt')))
    foreach ($t in $targets) { Set-TestFile $t 'x' }
    try {
        New-Item -ItemType SymbolicLink -Path (P @($cfg, 'hikari-palette.conf')) -Target $targets[0] | Out-Null
        New-Item -ItemType SymbolicLink -Path (P @($cfg, 'hikari-installed.txt')) -Target $targets[1] | Out-Null
    }
    catch { Write-Host '     (symlinks not available, skipped)'; return }
    foreach ($t in $targets) { Remove-Item -LiteralPath $t -Force }
    Invoke-HikariSoscMigration $cfg
    Assert-Equal @(Get-ChildItem -LiteralPath $outside -Force).Count 0 'nothing written outside'
    Assert-Equal @($script:HikariWarnings | Where-Object { $_ -like '*is a link (junction or symbolic link), nothing is written*' }).Count 2 'said so, twice'
    Assert-Equal (Get-TestText (P @($cfg, 'hikari-subs.conf'))) "script-opts-append=hikari_subs-style=box`n" 'the other choice moved'
}

Test-Case 'as administrator, a linked hikari-originales: refused before any folder is made through it' {
    $d = New-TestDir 'mig-orig-link'
    $cfg = P @($d, 'mpv')
    $outside = P @($d, 'outside')
    New-Item -ItemType Directory -Path $outside -Force | Out-Null
    Set-TestFile (P @($cfg, 'scripts', 'sosc-skip.lua')) '-- sosc skip'
    Set-TestFile (P @($cfg, 'sosc-originales', 'script-opts', 'uosc.conf')) "# my uosc.conf`n"
    try { New-Item -ItemType SymbolicLink -Path (P @($cfg, 'hikari-originales')) -Target $outside | Out-Null }
    catch { Write-Host '     (symlinks not available, skipped)'; return }
    $script:HikariElevated = $true
    try { Assert-Throws { Invoke-HikariSoscMigration $cfg } -Like '*is a link*' -What 'migration' }
    finally { $script:HikariElevated = $false }
    Assert-Equal @(Get-ChildItem -LiteralPath $outside -Force).Count 0 'no folder made outside'
    Assert-True (Test-Path -LiteralPath (P @($cfg, 'sosc-originales', 'script-opts', 'uosc.conf'))) 'uosc.conf not moved'
}

# ---------------------------------------------------------------------------
# The interface: uosc or suji
# ---------------------------------------------------------------------------

Test-Case 'suji: pinned release, and suji.conf in the hikari files' {
    Assert-Equal $script:SujiUrl 'https://github.com/SCEPTICG/suji/releases/download/v0.10.0/suji.zip' 'URL'
    Assert-True ($OriginalSujiSha -cmatch '\A[0-9a-f]{64}\z') 'SHA256'
    Assert-True (Test-Path -LiteralPath (P @($RepoRoot, 'portable_config', 'script-opts', 'suji.conf')) -PathType Leaf) 'suji.conf in portable_config'
}

Test-Case 'suji: install, update, switch to uosc and back (nothing deleted), uninstall' {
    $d = New-TestDir 'suji-e2e'
    $art = New-FakeSujiArtifacts (P @($d, 'dl'))
    $cfg = P @($d, 'mpv')
    Set-TestFile (P @($cfg, 'mpv.conf')) "volume=50`n"
    $cand = New-HikariCandidate -Env (New-FakeEnv $d) -Kind 'mpv' -Exe '' -ConfigDir $cfg -Portable $false
    [void](Install-HikariTarget -Candidate $cand -Source $Source -Artifacts $art -Stamp '20261021-100000' -Interface 'suji')
    Assert-Equal (Get-TestText (P @($cfg, 'scripts', 'suji', 'main.lua'))) '-- fake suji main' 'suji installed'
    Assert-True (Test-Path -LiteralPath (P @($cfg, 'scripts', 'suji', 'core', 'menu.lua'))) 'suji core'
    Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'scripts', 'suji', 'LICENSE')))) 'only suji\ copied'
    Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'scripts', 'uosc')))) 'no uosc'
    Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'fonts', 'uosc_icons.otf')))) 'no uosc fonts'
    Assert-Equal (Get-TestText (P @($cfg, 'scripts', 'thumbfast.lua'))) '-- fake thumbfast' 'thumbfast too'
    Assert-Equal (Get-TestText (P @($cfg, 'script-opts', 'suji.conf'))) (Get-TestText (P @($RepoRoot, 'portable_config', 'script-opts', 'suji.conf'))) 'suji.conf'
    $rec = Read-HikariRecord $cfg
    Assert-Equal $rec.Values['interface'] 'suji' 'record interface'
    Assert-Equal $rec.Values['suji_version'] '0.10.0' 'record suji version'
    Assert-Equal $rec.Values['suji_sha256'] $script:SujiSha256 'record suji zip'
    Assert-Equal $rec.Values['suji_preexisting'] 'no' 'record suji before'
    Assert-Equal $rec.Values['suji_conf_preexisting'] 'no' 'record suji.conf before'
    Assert-Equal $rec.Values['uosc_version'] '' 'no uosc in the record'
    Assert-Equal @($rec.Sums | Where-Object { $_.StartsWith('scripts/suji/') }).Count 3 'suji hashes'
    Assert-True (Test-HikariSujiUpToDate -ConfigDir $cfg -Record $rec) 'up to date'

    # An update without -Interface keeps suji; a changed file is put back.
    Set-TestFile (P @($cfg, 'scripts', 'suji', 'core', 'menu.lua')) '-- changed'
    [void](Install-HikariTarget -Candidate $cand -Source $Source -Artifacts $art -Stamp '20261021-100100')
    Assert-Equal (Read-HikariRecord $cfg).Values['interface'] 'suji' 'suji remembered'
    Assert-Equal (Get-TestText (P @($cfg, 'scripts', 'suji', 'core', 'menu.lua'))) '-- fake suji core' 'changed file put back'

    # To uosc: suji set aside, not deleted.
    [void](Install-HikariTarget -Candidate $cand -Source $Source -Artifacts $art -Stamp '20261021-100200' -Interface 'uosc')
    Assert-True (Test-Path -LiteralPath (P @($cfg, 'scripts', 'uosc', 'main.lua'))) 'uosc installed'
    Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'scripts', 'suji')))) 'suji not in scripts'
    Assert-Equal (Get-TestText (P @($cfg, 'scripts-desactivados', 'suji', 'main.lua'))) '-- fake suji main' 'suji set aside'
    $rec = Read-HikariRecord $cfg
    Assert-Equal $rec.Values['interface'] 'uosc' 'record uosc'
    Assert-Equal ([string]::Join(',', $rec.Aside)) 'scripts-desactivados/suji|scripts/suji' 'aside recorded'
    Assert-Equal $rec.Values['suji_version'] '0.10.0' 'suji kept in the record'
    Assert-True (Test-Path -LiteralPath (P @($cfg, 'script-opts', 'suji.conf'))) 'suji.conf left'

    # Back to suji: suji back in place, uosc and its fonts set aside.
    [void](Install-HikariTarget -Candidate $cand -Source $Source -Artifacts $art -Stamp '20261021-100300' -Interface 'suji')
    Assert-Equal (Get-TestText (P @($cfg, 'scripts', 'suji', 'main.lua'))) '-- fake suji main' 'suji back'
    Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'scripts-desactivados', 'suji')))) 'nothing of suji left aside'
    Assert-True (Test-Path -LiteralPath (P @($cfg, 'scripts-desactivados', 'uosc', 'main.lua'))) 'uosc set aside'
    Assert-True (Test-Path -LiteralPath (P @($cfg, 'scripts-desactivados', 'fonts', 'uosc_icons.otf'))) 'uosc font set aside'
    Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'fonts', 'uosc_icons.otf')))) 'uosc font not in fonts'
    $rec = Read-HikariRecord $cfg
    Assert-Equal @($rec.Aside).Count 3 'uosc and its two fonts recorded as set aside'
    Assert-Equal $rec.Values['uosc_version'] $script:UoscVersion 'uosc kept in the record'

    # Uninstall with the default answers: everything of hikari goes.
    [void](Uninstall-HikariTarget -Candidate $cand -Stamp '20261021-100400')
    foreach ($rel in @(@('scripts'), @('fonts'), @('scripts-desactivados'), @('script-opts', 'suji.conf'), @('hikari-installed.txt'))) {
        Assert-True (-not (Test-Path -LiteralPath (P (@($cfg) + $rel)))) ('gone: ' + [string]::Join('/', $rel))
    }
    Assert-Equal (Get-TestText (P @($cfg, 'mpv.conf'))) "volume=50`n" 'mpv.conf as before'
}

Test-Case 'suji over a uosc and a suji.conf of the user: set aside, and back on uninstall' {
    $d = New-TestDir 'suji-user'
    $art = New-FakeSujiArtifacts (P @($d, 'dl'))
    $cfg = P @($d, 'mpv')
    Set-TestFile (P @($cfg, 'scripts', 'uosc', 'main.lua')) '-- my uosc'
    Set-TestFile (P @($cfg, 'fonts', 'uosc_icons.otf')) 'my icons'
    Set-TestFile (P @($cfg, 'script-opts', 'suji.conf')) "controls=mine`n"
    $cand = New-HikariCandidate -Env (New-FakeEnv $d) -Kind 'mpv' -Exe '' -ConfigDir $cfg -Portable $false
    [void](Install-HikariTarget -Candidate $cand -Source $Source -Artifacts $art -Stamp '20261021-110000' -Interface 'suji')
    Assert-Equal (Get-TestText (P @($cfg, 'scripts-desactivados', 'uosc', 'main.lua'))) '-- my uosc' 'the user uosc set aside'
    Assert-Equal (Get-TestText (P @($cfg, 'scripts-desactivados', 'fonts', 'uosc_icons.otf'))) 'my icons' 'its font too'
    Assert-True (@($script:HikariWarnings | Where-Object { $_ -like '*clash with suji*' }).Count -eq 1) 'said it clashes with suji'
    $rec = Read-HikariRecord $cfg
    Assert-True (@($rec.Disabled) -contains 'scripts-desactivados/uosc|scripts/uosc') 'recorded as set aside'
    Assert-Equal $rec.Values['uosc_preexisting'] 'no' 'what goes to scripts\uosc from now on is hikari''s'
    Assert-Equal (Get-TestText (P @($cfg, 'hikari-originales', 'script-opts', 'suji.conf'))) "controls=mine`n" 'the user suji.conf kept aside'
    Assert-Equal $rec.Values['suji_conf_preexisting'] 'yes' 'suji.conf was there'
    [void](Uninstall-HikariTarget -Candidate $cand -Stamp '20261021-110100')
    Assert-Equal (Get-TestText (P @($cfg, 'scripts', 'uosc', 'main.lua'))) '-- my uosc' 'the user uosc back'
    Assert-Equal (Get-TestText (P @($cfg, 'fonts', 'uosc_icons.otf'))) 'my icons' 'its font back'
    Assert-Equal (Get-TestText (P @($cfg, 'script-opts', 'suji.conf'))) "controls=mine`n" 'the user suji.conf back'
    Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'scripts', 'suji')))) 'hikari''s suji gone'
}

Test-Case 'a suji of the user: with uosc it clashes, with suji it is set aside; back on uninstall' {
    $d = New-TestDir 'suji-own'
    $art = New-FakeSujiArtifacts (P @($d, 'dl'))
    $cfg = P @($d, 'mpv')
    Set-TestFile (P @($cfg, 'scripts', 'suji', 'main.lua')) '-- my suji'
    $cand = New-HikariCandidate -Env (New-FakeEnv $d) -Kind 'mpv' -Exe '' -ConfigDir $cfg -Portable $false
    [void](Install-HikariTarget -Candidate $cand -Source $Source -Artifacts $art -Stamp '20261021-120000')
    Assert-Equal (Read-HikariRecord $cfg).Values['interface'] 'uosc' 'uosc on a first install'
    Assert-Equal (Get-TestText (P @($cfg, 'scripts-desactivados', 'suji', 'main.lua'))) '-- my suji' 'set aside as a clashing interface'
    Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'script-opts', 'suji.conf')))) 'no suji.conf with uosc'
    [void](Uninstall-HikariTarget -Candidate $cand -Stamp '20261021-120100')
    Assert-Equal (Get-TestText (P @($cfg, 'scripts', 'suji', 'main.lua'))) '-- my suji' 'back on uninstall'
    [void](Install-HikariTarget -Candidate $cand -Source $Source -Artifacts $art -Stamp '20261021-120200' -Interface 'suji')
    Assert-Equal (Get-TestText (P @($cfg, 'scripts', 'suji', 'main.lua'))) '-- fake suji main' 'hikari''s suji installed'
    Assert-Equal (Get-TestText (P @($cfg, 'scripts-desactivados', 'suji', 'main.lua'))) '-- my suji' 'the user suji set aside'
    [void](Uninstall-HikariTarget -Candidate $cand -Stamp '20261021-120300')
    Assert-Equal (Get-TestText (P @($cfg, 'scripts', 'suji', 'main.lua'))) '-- my suji' 'the user suji back'
    Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'scripts-desactivados')))) 'nothing left aside'
}

Test-Case 'uninstall takes only hikari''s own suji by default (not someone else''s, not a changed one); uosc as ever' {
    $d = New-TestDir 'suji-notours'
    $art = New-FakeSujiArtifacts (P @($d, 'dl'))
    $env1 = New-FakeEnv $d
    # A suji of someone else where hikari's (set aside) was.
    $cfg = P @($d, 'a')
    $cand = New-HikariCandidate -Env $env1 -Kind 'mpv' -Exe '' -ConfigDir $cfg -Portable $false
    [void](Install-HikariTarget -Candidate $cand -Source $Source -Artifacts $art -Stamp '20261021-130000' -Interface 'suji')
    [void](Install-HikariTarget -Candidate $cand -Source $Source -Artifacts $art -Stamp '20261021-130100' -Interface 'uosc')
    Set-TestFile (P @($cfg, 'scripts', 'suji', 'main.lua')) '-- mine'
    [void](Uninstall-HikariTarget -Candidate $cand -Stamp '20261021-130200')
    Assert-Equal (Get-TestText (P @($cfg, 'scripts', 'suji', 'main.lua'))) '-- mine' 'the other suji kept'
    Assert-Equal (Get-TestText (P @($cfg, 'scripts-desactivados', 'suji', 'main.lua'))) '-- fake suji main' 'hikari''s left aside'
    # hikari's suji with a changed file.
    $cfg = P @($d, 'b')
    $cand = New-HikariCandidate -Env $env1 -Kind 'mpv' -Exe '' -ConfigDir $cfg -Portable $false
    [void](Install-HikariTarget -Candidate $cand -Source $Source -Artifacts $art -Stamp '20261021-130300' -Interface 'suji')
    Set-TestFile (P @($cfg, 'scripts', 'suji', 'core', 'menu.lua')) '-- my change'
    [void](Uninstall-HikariTarget -Candidate $cand -Stamp '20261021-130400')
    Assert-Equal (Get-TestText (P @($cfg, 'scripts', 'suji', 'core', 'menu.lua'))) '-- my change' 'a changed suji kept'
    # uosc goes by the record alone, as ever (it may have updated itself): one
    # hikari installed, with main.lua changed, is removed and ModernX comes back.
    $cfg = P @($d, 'c')
    Set-TestFile (P @($cfg, 'scripts', 'ModernX.lua')) '-- modernx'
    $cand = New-HikariCandidate -Env $env1 -Kind 'mpv' -Exe '' -ConfigDir $cfg -Portable $false
    [void](Install-HikariTarget -Candidate $cand -Source $Source -Artifacts $art -Stamp '20261021-130500')
    Set-TestFile (P @($cfg, 'scripts', 'uosc', 'main.lua')) '-- uosc, updated'
    [void](Uninstall-HikariTarget -Candidate $cand -Stamp '20261021-130600')
    Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'scripts', 'uosc')))) 'a changed uosc removed'
    Assert-Equal (Get-TestText (P @($cfg, 'scripts', 'ModernX.lua'))) '-- modernx' 'ModernX back'
}

Test-Case 'a suji of the user set aside is recorded at once, and -Interface SUJI is suji' {
    $d = New-TestDir 'suji-early'
    $art = New-FakeSujiArtifacts (P @($d, 'dl'))
    $cfg = P @($d, 'mpv')
    Set-TestFile (P @($cfg, 'scripts', 'suji', 'main.lua')) '-- my suji'
    Set-TestFile (P @($cfg, 'mpv.conf')) ($BlockB + "`nosc=no`n")
    $cand = New-HikariCandidate -Env (New-FakeEnv $d) -Kind 'mpv' -Exe '' -ConfigDir $cfg -Portable $false
    Assert-Throws { Install-HikariTarget -Candidate $cand -Source $Source -Artifacts $art -Stamp '20261021-140000' -Interface 'suji' } '*incomplete*' 'malformed mpv.conf'
    Assert-True (@((Read-HikariRecord $cfg).Disabled) -contains 'scripts-desactivados/suji|scripts/suji') 'recorded before the failure'
    $cfg2 = P @($d, 'upper')
    Set-TestFile (P @($cfg2, 'mpv.conf')) "volume=50`n"
    Assert-Equal (Invoke-HikariMain -Action 'install' -Target @($cfg2) -Yes $true -Interface 'SUJI') 0 'install'
    Assert-Equal (Read-HikariRecord $cfg2).Values['interface'] 'suji' 'recorded in lower case'
    Assert-Equal (Invoke-HikariMain -Action 'install' -Target @($cfg2) -Yes $true) 0 'update'
    Assert-Equal (Read-HikariRecord $cfg2).Values['interface'] 'suji' 'still suji on the next update'
    Assert-True (-not (Test-Path -LiteralPath (P @($cfg2, 'scripts', 'uosc')))) 'no uosc'
}

Test-Case 'Invoke-HikariMain -Interface: only suji downloaded, remembered with -Yes, bad hash refused' {
    $d = New-TestDir 'suji-main'
    [void](New-FakeArtifacts (P @($d, 'dl')))
    $cfg = P @($d, 'mpv')
    Set-TestFile (P @($cfg, 'mpv.conf')) "volume=50`n"
    $script:Fetched = New-Object System.Collections.Generic.List[string]
    $realDownloader = $script:HikariDownloader
    $script:HikariDownloader = {
        param([string]$Url, [string]$OutFile)
        $script:Fetched.Add($Url)
        Copy-Item -LiteralPath $script:FakeDownloads[$Url] -Destination $OutFile -Force
    }
    try {
        Assert-Equal (Invoke-HikariMain -Action 'install' -Target @($cfg) -Yes $true -Interface 'suji') 0 'install'
        Assert-True ($script:Fetched -contains $script:SujiUrl) 'suji downloaded'
        Assert-True (-not ($script:Fetched -contains $script:UoscUrl)) 'uosc not downloaded'
        Assert-True (Test-Path -LiteralPath (P @($cfg, 'scripts', 'suji', 'main.lua'))) 'suji installed'
        $script:Fetched.Clear()
        Assert-Equal (Invoke-HikariMain -Action 'install' -Target @($cfg) -Yes $true) 0 'update'
        Assert-Equal $script:Fetched.Count 0 'nothing downloaded: suji up to date'
        Assert-Equal (Read-HikariRecord $cfg).Values['interface'] 'suji' 'suji remembered'
        Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'scripts', 'uosc')))) 'still no uosc'
        Assert-Equal (Invoke-HikariMain -Action 'uninstall' -Target @($cfg) -Yes $true) 0 'uninstall'
        $script:SujiSha256 = '0' * 64
        Assert-Equal (Invoke-HikariMain -Action 'install' -Target @($cfg) -Yes $true -Interface 'suji') 1 'bad suji hash: exit 1'
        Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'scripts')))) 'nothing installed'
        Assert-True (-not (Test-Path -LiteralPath (P @($cfg, 'hikari-installed.txt')))) 'no record'
    }
    finally { $script:HikariDownloader = $realDownloader }
}

Test-Case 'the Interface question: numbers, Enter takes the one installed, uosc on a first install' {
    $d = New-TestDir 'suji-ask'
    [void](New-FakeArtifacts (P @($d, 'dl')))
    $cfg = P @($d, 'mpv')
    Set-TestFile (P @($cfg, 'mpv.conf')) "volume=50`n"
    $script:Lines = New-Object System.Collections.Generic.Queue[string]
    $script:Prompts = New-Object System.Collections.Generic.List[string]
    function Read-HikariLine { param([string]$Prompt) $script:Prompts.Add($Prompt); if ($script:Lines.Count -eq 0) { return $null } return $script:Lines.Dequeue() }
    try {
        # As administrator (the Windows runners), the installer first asks whether to go on.
        foreach ($a in (@($AdminAnswer) + @('x', '2'))) { $script:Lines.Enqueue($a) }
        Assert-Equal (Invoke-HikariMain -Action 'install' -Target @($cfg) -Yes $false -Anime4K 'no' -NoMenu $true) 0 'install'
        Assert-Equal (Read-HikariRecord $cfg).Values['interface'] 'suji' '2 = suji'
        Assert-True ($script:Prompts -contains 'Choose an option (Enter: uosc)') 'Enter = uosc on a first install'
        Assert-True (@($script:HikariWarnings | Where-Object { $_ -eq 'Invalid option.' }).Count -eq 1) 'invalid answer asked again'
        $script:Prompts.Clear()
        foreach ($a in $AdminAnswer) { $script:Lines.Enqueue($a) }
        Assert-Equal (Invoke-HikariMain -Action 'install' -Target @($cfg) -Yes $false -Anime4K 'no' -NoMenu $true) 0 'update, end of input'
        Assert-True ($script:Prompts -contains 'Choose an option (Enter: suji)') 'Enter = suji, the one installed'
        Assert-Equal (Read-HikariRecord $cfg).Values['interface'] 'suji' 'kept'
        foreach ($a in (@($AdminAnswer) + @('1'))) { $script:Lines.Enqueue($a) }
        Assert-Equal (Invoke-HikariMain -Action 'install' -Target @($cfg) -Yes $false -Anime4K 'no' -NoMenu $true) 0 'to uosc'
        Assert-Equal (Read-HikariRecord $cfg).Values['interface'] 'uosc' '1 = uosc'
        $script:Prompts.Clear()
        foreach ($a in $AdminAnswer) { $script:Lines.Enqueue($a) }
        Assert-Equal (Invoke-HikariMain -Action 'install' -Target @($cfg) -Yes $false -Anime4K 'no' -Interface 'suji' -NoMenu $true) 0 '-Interface'
        Assert-Equal @($script:Prompts | Where-Object { $_ -like 'Choose an option*' }).Count 0 'no question with -Interface'
        Set-HikariLanguage 'es'
        try { Assert-Equal (T 'interface_uosc') 'uosc (recomendada)' 'in Spanish' }
        finally { Set-HikariLanguage 'en' }
    }
    finally { Remove-Item Function:\Read-HikariLine }
}

Test-Case 'the Interface menu: Down and Enter = suji, starts on the one installed, Esc leaves' {
    $d = New-TestDir 'suji-menu'
    $cfg = P @($d, 'mpv')
    New-Item -ItemType Directory -Path $cfg -Force | Out-Null
    $cand = New-HikariCandidate -Env (New-FakeEnv $d) -Kind 'mpv' -Exe '' -ConfigDir $cfg -Portable $false
    # No -Interface (Invoke-HikariMain sets it on every run).
    $script:HikariInterfaceChoice = ''
    try {
        Use-FakeConsole @('DownArrow', 'Enter')
        Assert-Equal (Read-HikariInterfaceChoice -Targets @($cand)) 'suji' 'Down, Enter'
        Assert-True ($script:Frames[0].StartsWith('  Interface' + "`n" + $Ptr + ' uosc (recommended)') -or $script:Frames[0].Contains($Ptr + ' uosc (recommended)')) ('starts on uosc: ' + $script:Frames[0])
        Assert-True ($script:Frames[0].Contains("hikari's own interface")) 'suji note'
        Use-FakeConsole @('Escape')
        Assert-Equal (Read-HikariInterfaceChoice -Targets @($cand)) $null 'Esc'
        Set-TestFile (P @($cfg, 'hikari-installed.txt')) "interface=suji`r`n"
        Use-FakeConsole @('Enter')
        Assert-Equal (Read-HikariInterfaceChoice -Targets @($cand)) 'suji' 'starts on suji when installed'
        Use-FakeConsole @('1')
        Assert-Equal (Read-HikariInterfaceChoice -Targets @($cand)) 'uosc' 'hotkey 1'
    }
    finally { Reset-FakeConsole }
}

# ---------------------------------------------------------------------------

Remove-Item -LiteralPath $TestRoot -Recurse -Force -ErrorAction SilentlyContinue
Write-Host ''
Write-Host ('{0} passed, {1} failed' -f $script:Passed, $script:Failed)
if ($script:Failed -gt 0) { exit 1 }
exit 0
