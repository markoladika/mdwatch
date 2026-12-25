-- The MDWatch button for the Finder toolbar: a new Markdown file in the folder the front
-- Finder window shows. ⌘-drag "New Markdown File.app" from MDWatch.app/Contents/Resources
-- into a Finder window's toolbar once.
on run
	set here to ""
	try
		tell application "Finder" to set here to POSIX path of (target of front Finder window as alias)
	end try
	if here is "" then set here to POSIX path of (path to desktop folder)
	set mdw to POSIX path of (path to me) & "../mdw"
	do shell script quoted form of mdw & " --new " & quoted form of here
end run
