-- Install hikari.app: the dialogs of the macOS installer of hikari.
-- tools/build-macos-installer.sh compiles this file with osacompile. It only
-- asks the questions of the Windows installer (interface, open videos) and
-- shows the answers of Contents/Resources/hikari-installer/install.sh, which
-- does all the work and gives every text in the language of macOS (see the
-- comment at its top; tests/macos-installer.test.sh tests it).

on run
	set installer to POSIX path of (path to me) & "Contents/Resources/hikari-installer/install.sh"
	-- A known PATH: an app started from the Finder has a short one anyway.
	set sh to "PATH=/usr/bin:/bin:/usr/sbin:/sbin /bin/bash " & quoted form of installer
	set okButton to my t(sh, "button_ok")
	set cancelButton to my t(sh, "button_cancel")

	try
		do shell script sh & " check"
	on error msg number n
		display dialog msg with title "hikari" buttons {okButton} default button 1 with icon stop
		return
	end try

	display dialog my t(sh, "welcome") with title "hikari" buttons {cancelButton, my t(sh, "button_continue")} ¬
		default button 2 cancel button 1 with icon note

	set current to do shell script sh & " interface"
	set answer to display dialog my t(sh, "interface") with title "hikari" buttons {cancelButton, "suji", "uosc"} ¬
		default button current cancel button 1 with icon note
	set iface to button returned of answer

	set yesButton to my t(sh, "button_yes")
	set answer to display dialog my t(sh, "videos") with title "hikari" buttons {cancelButton, my t(sh, "button_no"), yesButton} ¬
		default button 3 cancel button 1 with icon note
	if button returned of answer is yesButton then
		set videos to "yes"
	else
		set videos to "no"
	end if

	set progress total steps to -1
	set progress description to my t(sh, "installing")
	set progress additional description to ""
	try
		set msg to do shell script sh & " install " & iface & " " & videos without altering line endings
	on error msg number n
		display dialog msg with title "hikari" buttons {okButton} default button 1 with icon stop
		return
	end try
	display dialog msg with title "hikari" buttons {okButton} default button 1 with icon note
end run

-- A text of languages.txt in the language of macOS.
on t(sh, textKey)
	return do shell script sh & " text " & textKey without altering line endings
end t
