# Tests the Windows installer built by tools/build-installer.sh, on Windows
# (the "Windows installer" workflow runs it on a GitHub runner):
#   pwsh -File tests/installer.windows.ps1 -Setup <hikari-setup-*.exe> -Folder <empty folder to install to>
# It installs silently into -Folder, checks the files and the HKCU keys,
# plays a one-second test clip (lavfi, no file) in that mpv with hikari's
# scripts and checks the log, installs again over it (an update: the user's
# files stay, the leftovers of an older version go), uninstalls silently and
# checks that only the user's files are left. It changes the HKCU keys of the
# user that runs it (only hikari's) and its Start menu: run it on a throw-away
# machine or account, not on your own. Exit code 0 when everything passes.
param(
    [Parameter(Mandatory = $true)][string]$Setup,
    [Parameter(Mandatory = $true)][string]$Folder
)
Set-StrictMode -Version 2
$ErrorActionPreference = 'Stop'

$script:Passed = 0
$script:Failed = 0
function Check {
    param([string]$Name, [bool]$Condition)
    if ($Condition) { $script:Passed++; Write-Host ('ok   ' + $Name) }
    else { $script:Failed++; Write-Host ('FAIL ' + $Name) }
}

# The installer and the uninstaller, silent. The uninstaller copies itself to
# %TEMP% and runs from there, so the first process ends at once: wait until
# its uninstall.exe is gone.
function Invoke-Setup {
    param([string[]]$Arguments)
    $p = Start-Process -FilePath $Setup -ArgumentList $Arguments -PassThru -Wait
    return $p.ExitCode
}
function Invoke-Uninstall {
    $exe = Join-Path $Folder 'uninstall.exe'
    $p = Start-Process -FilePath $exe -ArgumentList '/S' -PassThru -Wait
    for ($i = 0; $i -lt 120 -and (Test-Path -LiteralPath $exe); $i++) { Start-Sleep -Milliseconds 500 }
    return $p.ExitCode
}
function Get-RegValue {
    param([string]$Key, [string]$Name)
    $item = Get-ItemProperty -LiteralPath $Key -Name $Name -ErrorAction SilentlyContinue
    if ($null -eq $item) { return $null }
    return $item.$Name
}

$uninstallKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\hikari'
$hikariKey = 'HKCU:\Software\hikari'
$progId = 'HKCU:\Software\Classes\hikari.video'
$mkvKey = 'HKCU:\Software\Classes\.mkv\OpenWithProgids'
$registered = 'HKCU:\Software\RegisteredApplications'
$startLink = Join-Path ([Environment]::GetFolderPath('Programs')) 'hikari.lnk'
$desktopLink = Join-Path ([Environment]::GetFolderPath('Desktop')) 'hikari.lnk'
$config = Join-Path $Folder 'portable_config'
$mkvBefore = Test-Path -LiteralPath 'HKCU:\Software\Classes\.mkv'

if (Test-Path -LiteralPath $Folder) { throw "$Folder must not exist yet" }
if (Test-Path -LiteralPath $uninstallKey) { throw 'hikari is already installed for this user' }

# --- Install ----------------------------------------------------------------
# /D= is the last argument, without quotes (NSIS reads the rest of the line).
Check 'install: exit code 0' ((Invoke-Setup @('/S', "/D=$Folder")) -eq 0)
foreach ($rel in @('mpv.exe', 'mpv.com', 'uninstall.exe', 'minisign\minisign.exe', 'THIRD-PARTY-NOTICES.txt',
        'licenses\GPL-3.0.txt', 'licenses\hikari-LICENSE.txt', 'portable_config\mpv.conf', 'portable_config\input.conf',
        'portable_config\scripts\hikari-update.lua', 'portable_config\scripts\uosc\main.lua',
        'portable_config\scripts\thumbfast.lua', 'portable_config\script-modules\hikari-i18n.lua',
        'portable_config\script-opts\hikari-update.conf', 'portable_config\fonts\uosc_icons.otf',
        'portable_config\shaders\Anime4K_Clamp_Highlights.glsl', 'portable_config\hikari-installed.txt')) {
    Check "install: $rel" (Test-Path -LiteralPath (Join-Path $Folder $rel) -PathType Leaf)
}
Check 'install: no mpv installer or updater of the build' (-not (Test-Path -LiteralPath (Join-Path $Folder 'updater.bat')) -and
    -not (Test-Path -LiteralPath (Join-Path $Folder 'installer')))
$record = [System.IO.File]::ReadAllText((Join-Path $config 'hikari-installed.txt'))
Check 'record: hikari_install=bundle' ($record -match '(?m)^hikari_install=bundle\r?$')
Check 'record: a release version' ($record -match '(?m)^hikari_version=[0-9]+\.[0-9]+\.[0-9]+(\+dev\.[0-9a-f]{7,40})?\r?$')
Check 'record: no path of the build machine' ($record -notmatch '(?m)^(player_exe|first_backup|last_backup)=[^\r\n]')
Check 'language: none chosen (follows Windows)' (([System.IO.File]::ReadAllText((Join-Path $config 'hikari-language.conf'))) -notmatch 'hikari-language=')

Check 'registry: uninstall entry' ((Get-RegValue $uninstallKey 'DisplayName') -eq 'hikari')
Check 'registry: quiet uninstall' ((Get-RegValue $uninstallKey 'QuietUninstallString') -eq ('"' + (Join-Path $Folder 'uninstall.exe') + '" /S'))
Check 'registry: install folder' ((Get-RegValue $hikariKey 'InstallDir') -eq $Folder)
Check 'registry: open command' ((Get-RegValue "$progId\shell\open\command" '(default)') -eq ('"' + (Join-Path $Folder 'mpv.exe') + '" "%1"'))
Check 'registry: .mkv open with hikari' ($null -ne (Get-RegValue $mkvKey 'hikari.video'))
Check 'registry: registered application' ((Get-RegValue $registered 'hikari') -eq 'Software\hikari\Capabilities')
Check 'registry: no default changed' ($null -eq (Get-RegValue 'HKCU:\Software\Classes\.mkv' '(default)') -or
    (Get-RegValue 'HKCU:\Software\Classes\.mkv' '(default)') -ne 'hikari.video')
Check 'Start menu shortcut' (Test-Path -LiteralPath $startLink)
Check 'no desktop shortcut by default' (-not (Test-Path -LiteralPath $desktopLink))

# minisign.exe runs (it checks the installers of "Update now").
$minisignOut = & (Join-Path $Folder 'minisign\minisign.exe') -v 2>&1 | Out-String
Check 'minisign.exe runs' ($LASTEXITCODE -eq 0 -and $minisignOut -match 'minisign')

# --- Play a one-second clip with hikari -------------------------------------
$log = Join-Path $env:TEMP ('hikari-test-' + [guid]::NewGuid().ToString('N') + '.log')
$mpv = Start-Process -FilePath (Join-Path $Folder 'mpv.com') -PassThru -NoNewWindow -ArgumentList (
    # One string: Start-Process mangles an array element that holds quotes, and the whole argument goes in quotes.
    '--vo=null --ao=null --idle=no --script-opts=hikari-update-enabled=no "--log-file=' + $log + '" ' +
    'av://lavfi:testsrc=duration=1:size=320x240:rate=10')
if (-not $mpv.WaitForExit(120000)) { $mpv.Kill(); Check 'mpv ends on its own' $false }
else { Check 'mpv: exit code 0' ($mpv.ExitCode -eq 0) }
$text = ''
if (Test-Path -LiteralPath $log) { $text = [System.IO.File]::ReadAllText($log) }
Check 'mpv: log written' ($text -ne '')
# mpv joins its paths with / on Windows too.
Check 'mpv: reads the portable_config next to it' ($text -match ('Reading config file .*' + [regex]::Escape((Split-Path -Path $Folder -Leaf)) + '[\\/]portable_config[\\/]mpv\.conf'))
foreach ($s in @(Get-ChildItem -LiteralPath (Join-Path $config 'scripts') -Filter 'hikari-*.lua')) {
    Check ('mpv: loads ' + $s.Name) ($text -match ('Loading lua script .*' + [regex]::Escape($s.Name)))
}
Check 'mpv: loads uosc' ($text -match 'Loading lua script .*uosc')
$errors = @($text -split "`r?`n" | Where-Object { $_ -match '^\[\s*[0-9.]+\]\[[ef]\]\[(hikari|uosc|thumbfast)' })
foreach ($e in $errors) { Write-Host ('     ' + $e) }
Check 'mpv: no error from hikari, uosc or thumbfast' ($errors.Count -eq 0)
Check 'mpv: played the clip' ($text -match '\[cplayer\] (EOF code|Exiting)')
Remove-Item -LiteralPath $log -Force -ErrorAction SilentlyContinue

# --- Update over it -----------------------------------------------------------
# A setting the user changed, a choice, a line in mpv.conf, and what an older
# version could have left.
$updateConf = Join-Path $config 'script-opts\hikari-update.conf'
[System.IO.File]::AppendAllText($updateConf, "interval_hours=48`n")
[System.IO.File]::WriteAllText((Join-Path $config 'hikari-palette.conf'), "# my palette`n")
[System.IO.File]::AppendAllText((Join-Path $config 'mpv.conf'), "`nvolume=50`n")
# input.conf as an older version left it: a binding of the user's own, and a
# hikari block without a key that came later (Alt+l). The update keeps the
# file and brings the key (hikari.ps1 -Action blocks).
$inputConf = Join-Path $config 'input.conf'
$oldInput = [System.IO.File]::ReadAllText($inputConf)
Check 'update: Alt+l in the installed input.conf' ($oldInput -match '(?m)^Alt\+l\s+script-binding hikari_language/open-menu')
$oldInput = "q quit-watch-later # mine`r`n" + [regex]::Replace($oldInput, '(?m)^Alt\+l\s.*\r?\n', '')
[System.IO.File]::WriteAllText($inputConf, $oldInput)
[System.IO.File]::WriteAllText((Join-Path $config 'scripts\hikari-gone.lua'), "-- old`n")
[System.IO.File]::WriteAllText((Join-Path $config 'script-opts\hikari-gone.conf'), "enabled=yes`n")
[System.IO.File]::WriteAllText((Join-Path $config 'scripts\uosc\gone.lua'), "-- old`n")
[System.IO.File]::WriteAllText((Join-Path $config 'scripts\my-own.lua'), "-- mine`n")
New-Item -ItemType Directory -Path (Join-Path $config 'watch_later') | Out-Null
[System.IO.File]::WriteAllText((Join-Path $config 'watch_later\ABC'), "start=12`n")
# The choices of the first install are kept: with videos unticked now, a
# silent update must leave them off.
Set-ItemProperty -LiteralPath $hikariKey -Name 'Videos' -Value 0 -Type DWord

Check 'update: exit code 0' ((Invoke-Setup @('/S', "/D=$Folder")) -eq 0)
Check 'update: changed setting kept' (([System.IO.File]::ReadAllText($updateConf)) -match 'interval_hours=48')
Check 'update: palette choice kept' (([System.IO.File]::ReadAllText((Join-Path $config 'hikari-palette.conf'))) -eq "# my palette`n")
Check 'update: mpv.conf kept' (([System.IO.File]::ReadAllText((Join-Path $config 'mpv.conf'))) -match 'volume=50')
$newInput = [System.IO.File]::ReadAllText($inputConf)
Check 'update: own binding kept in input.conf' ($newInput.StartsWith("q quit-watch-later # mine`r`n"))
Check 'update: new key reached input.conf' ($newInput -match '(?m)^Alt\+l\s+script-binding hikari_language/open-menu')
Check 'update: one hikari block in input.conf' ([regex]::Matches($newInput, [regex]::Escape('# >>> hikari (managed block, do not edit) >>>')).Count -eq 1)
Check 'update: old hikari script removed' (-not (Test-Path -LiteralPath (Join-Path $config 'scripts\hikari-gone.lua')))
Check 'update: old hikari settings removed' (-not (Test-Path -LiteralPath (Join-Path $config 'script-opts\hikari-gone.conf')))
Check 'update: old uosc file removed' (-not (Test-Path -LiteralPath (Join-Path $config 'scripts\uosc\gone.lua')))
Check 'update: uosc there again' (Test-Path -LiteralPath (Join-Path $config 'scripts\uosc\main.lua'))
Check 'update: own script kept' (Test-Path -LiteralPath (Join-Path $config 'scripts\my-own.lua'))
Check 'update: saved positions kept' (Test-Path -LiteralPath (Join-Path $config 'watch_later\ABC'))
Check 'update: videos left off' ($null -eq (Get-RegValue $mkvKey 'hikari.video') -and -not (Test-Path -LiteralPath $progId))
Set-ItemProperty -LiteralPath $hikariKey -Name 'Videos' -Value 1 -Type DWord
# As "Update now" starts it: /D= in quotes (mpv quotes an argument with a
# space), which NSIS itself does not read. With InstallDir pointing elsewhere,
# only that /D= can bring it to this folder.
$elsewhere = Join-Path $env:TEMP ('hikari-elsewhere-' + [guid]::NewGuid().ToString('N'))
Set-ItemProperty -LiteralPath $hikariKey -Name 'InstallDir' -Value $elsewhere
# Only the installer is waited for: Start-Process -Wait would also wait for
# the mpv it opens again (/RELAUNCH), which never ends on its own.
$setupProcess = Start-Process -FilePath $Setup -ArgumentList @('/S', '/RELAUNCH', ('"/D=' + $Folder + '"')) -PassThru
$setupProcess.WaitForExit()
Check 'update again: exit code 0' ($setupProcess.ExitCode -eq 0)
$relaunched = @(Get-Process -Name mpv -ErrorAction SilentlyContinue | Where-Object { $_.Path -and $_.Path.StartsWith($Folder) })
Check 'update again: hikari opened again (/RELAUNCH)' ($relaunched.Count -ge 1)
$relaunched | Stop-Process -Force
$relaunched | Wait-Process -Timeout 60 -ErrorAction SilentlyContinue
Check 'update again: the reopened mpv is closed' (@(Get-Process -Name mpv -ErrorAction SilentlyContinue | Where-Object { $_.Path -and $_.Path.StartsWith($Folder) }).Count -eq 0)
Check 'update again: quoted /D= used' (((Get-RegValue $hikariKey 'InstallDir') -eq $Folder) -and -not (Test-Path -LiteralPath $elsewhere))
Check 'update again: videos back on' ($null -ne (Get-RegValue $mkvKey 'hikari.video'))

# A folder with an mpv that this installer did not put there is refused, and
# left as it was.
$foreign = Join-Path $env:TEMP ('hikari-foreign-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path (Join-Path $foreign 'portable_config\scripts') | Out-Null
[System.IO.File]::WriteAllText((Join-Path $foreign 'mpv.exe'), 'not mpv')
[System.IO.File]::WriteAllText((Join-Path $foreign 'uninstall.exe'), 'not ours')
[System.IO.File]::WriteAllText((Join-Path $foreign 'portable_config\scripts\hikari-mine.lua'), '-- mine')
Check 'other mpv: refused (exit code 2)' ((Invoke-Setup @('/S', "/D=$foreign")) -eq 2)
Check 'other mpv: left as it was' ((@(Get-ChildItem -LiteralPath $foreign -Recurse -Force -File).Count -eq 3) -and
    (Test-Path -LiteralPath (Join-Path $foreign 'portable_config\scripts\hikari-mine.lua')))
Remove-Item -LiteralPath $foreign -Recurse -Force

# --- Uninstall ----------------------------------------------------------------
Check 'uninstall: exit code 0' ((Invoke-Uninstall) -eq 0)
foreach ($rel in @('mpv.exe', 'mpv.com', 'uninstall.exe', 'minisign', 'licenses', 'doc', 'mpv',
        'portable_config\scripts\hikari-update.lua', 'portable_config\scripts\uosc', 'portable_config\scripts\thumbfast.lua',
        'portable_config\script-modules', 'portable_config\fonts', 'portable_config\shaders', 'portable_config\hikari-installed.txt')) {
    Check "uninstall: $rel removed" (-not (Test-Path -LiteralPath (Join-Path $Folder $rel)))
}
Check 'uninstall: settings kept (not ticked)' (Test-Path -LiteralPath $updateConf)
Check 'uninstall: saved positions kept' (Test-Path -LiteralPath (Join-Path $config 'watch_later\ABC'))
Check 'uninstall: own script kept' (Test-Path -LiteralPath (Join-Path $config 'scripts\my-own.lua'))
Check 'uninstall: nothing but portable_config left' (@(Get-ChildItem -LiteralPath $Folder -Force | Where-Object { $_.Name -ne 'portable_config' }).Count -eq 0)
Check 'uninstall: uninstall entry gone' (-not (Test-Path -LiteralPath $uninstallKey))
Check 'uninstall: Software\hikari gone' (-not (Test-Path -LiteralPath $hikariKey))
Check 'uninstall: ProgID gone' (-not (Test-Path -LiteralPath $progId))
Check 'uninstall: .mkv open with gone' ($null -eq (Get-RegValue $mkvKey 'hikari.video'))
Check 'uninstall: .mkv key as before' ((Test-Path -LiteralPath 'HKCU:\Software\Classes\.mkv') -eq $mkvBefore)
Check 'uninstall: registered application gone' ($null -eq (Get-RegValue $registered 'hikari'))
Check 'uninstall: Start menu shortcut gone' (-not (Test-Path -LiteralPath $startLink))

# Installing again finds the user's files where they were, and brings the
# blocks of this version to the input.conf the uninstall kept (no record left
# to say it is an update).
$keptInput = [System.IO.File]::ReadAllText($inputConf)
[System.IO.File]::WriteAllText($inputConf, [regex]::Replace($keptInput, '(?m)^Alt\+l\s.*\r?\n', ''))
Check 'reinstall: exit code 0' ((Invoke-Setup @('/S', "/D=$Folder")) -eq 0)
Check 'reinstall: settings still the user''s' (([System.IO.File]::ReadAllText($updateConf)) -match 'interval_hours=48')
$newInput = [System.IO.File]::ReadAllText($inputConf)
Check 'reinstall: own binding kept in input.conf' ($newInput.StartsWith("q quit-watch-later # mine`r`n"))
Check 'reinstall: new key back in input.conf' ($newInput -match '(?m)^Alt\+l\s+script-binding hikari_language/open-menu')
Check 'reinstall: uninstall exit code 0' ((Invoke-Uninstall) -eq 0)

# A new folder with a portable_config of the user's: installed, the user's
# lines stay, hikari's blocks are added, and the user's hikari-*.lua is not
# cleaned away (the folder is not this installer's yet).
$userFolder = Join-Path $env:TEMP ('hikari-user ' + [guid]::NewGuid().ToString('N'))
$userConfig = Join-Path $userFolder 'portable_config'
New-Item -ItemType Directory -Path (Join-Path $userConfig 'scripts') | Out-Null
[System.IO.File]::WriteAllText((Join-Path $userConfig 'mpv.conf'), "volume=70`r`n")
[System.IO.File]::WriteAllText((Join-Path $userConfig 'input.conf'), "q quit-watch-later # mine`r`n")
[System.IO.File]::WriteAllText((Join-Path $userConfig 'scripts\hikari-mine.lua'), "-- mine`n")
Check 'user config: exit code 0' ((Invoke-Setup @('/S', "/D=$userFolder")) -eq 0)
$userMpv = [System.IO.File]::ReadAllText((Join-Path $userConfig 'mpv.conf'))
$userInput = [System.IO.File]::ReadAllText((Join-Path $userConfig 'input.conf'))
Check 'user config: own mpv.conf line kept, block added' ($userMpv.StartsWith("volume=70`r`n") -and $userMpv.Contains('include="~~/hikari-palette.conf"'))
Check 'user config: own binding kept, keys added' ($userInput.StartsWith("q quit-watch-later # mine`r`n") -and
    $userInput -match '(?m)^Alt\+p\s+script-binding hikari_palettes/open-menu')
Check 'user config: own hikari-*.lua not cleaned away' (Test-Path -LiteralPath (Join-Path $userConfig 'scripts\hikari-mine.lua'))
$exe = Join-Path $userFolder 'uninstall.exe'
$p = Start-Process -FilePath $exe -ArgumentList '/S' -PassThru -Wait
for ($i = 0; $i -lt 120 -and (Test-Path -LiteralPath $exe); $i++) { Start-Sleep -Milliseconds 500 }
Check 'user config: uninstall exit code 0' ($p.ExitCode -eq 0)
Remove-Item -LiteralPath $userFolder -Recurse -Force -ErrorAction SilentlyContinue

Write-Host ''
Write-Host ("{0} passed, {1} failed" -f $script:Passed, $script:Failed)
if ($script:Failed -gt 0) { exit 1 }
exit 0
