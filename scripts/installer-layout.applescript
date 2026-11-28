on run argv
    set installDisk to (POSIX file (item 1 of argv)) as alias
    set backdrop to (POSIX file ((item 1 of argv) & "/.background/install.png")) as alias
    tell application "Finder"
        set destinationFolder to folder installDisk
        open destinationFolder
        set installerWindow to container window of destinationFolder
        set current view of installerWindow to icon view
        set toolbar visible of installerWindow to false
        set statusbar visible of installerWindow to false
        set bounds of installerWindow to {160, 140, 760, 440}
        set options to icon view options of installerWindow
        set arrangement of options to not arranged
        set icon size of options to 96
        set text size of options to 13
        set background picture of options to backdrop
        set position of item "Applications" of destinationFolder to {450, 135}
        set position of item "NotchDock.app" of destinationFolder to {150, 135}
        update destinationFolder without registering applications
        delay 1
        close installerWindow
    end tell
end run
