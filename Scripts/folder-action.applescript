use framework "Foundation"

-- Leave these empty when using the recommended installer paths.
property executablePath : ""
property configPath : ""

on resolvedUserPath(configuredPath, pathBelowHome)
    if configuredPath is not "" then return configuredPath
    return ((current application's NSHomeDirectory()) as text) & "/" & pathBelowHome
end resolvedUserPath

-- facofget/flst are the standard Folder Actions "adding items" event identifiers.
on «event facofget» this_folder given «class flst»:added_items
    if (count of added_items) is 0 then return

    set resolvedExecutablePath to my resolvedUserPath(executablePath, "Library/Application Support/MeetingMinutes/bin/meeting-minutes")
    set resolvedConfigPath to my resolvedUserPath(configPath, "Library/Application Support/MeetingMinutes/config.json")
    set audioArguments to ""
    repeat with added_item in added_items
        set item_path to POSIX path of added_item
        set audioArguments to audioArguments & " " & quoted form of item_path
    end repeat

    set commandText to "/usr/bin/nohup " & quoted form of resolvedExecutablePath & ¬
        " process --config " & quoted form of resolvedConfigPath & audioArguments & ¬
        " >/dev/null 2>&1 </dev/null &"
    «event sysoexec» commandText
end «event facofget»
