-- herdr-tab://<workspace>/<tab>（例 herdr-tab://w2Q/t7）を開くと、herdr のそのタブへ移動して Ghostty を前に出す
on open location theURL
	set AppleScript's text item delimiters to "/"
	set parts to text items of theURL
	set AppleScript's text item delimiters to ""
	if (count of parts) < 4 then return
	set tabId to (item 3 of parts) & ":" & (item 4 of parts)
	do shell script "/opt/homebrew/bin/herdr tab focus " & quoted form of tabId
	tell application "Ghostty" to activate
end open location
