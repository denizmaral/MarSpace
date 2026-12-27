# Prints the texts of one command as an entry of a Swift dictionary (Sources/Common/cmdTextsGenerated.swift): its purpose, what only agents are told, and the
# description of each flag. They are read from docs/marspace-<command>.adoc, with the files that it includes. For generate-cmd-help.sh:
# awk -v command=<command> -v folder=docs -f cmd-texts.awk docs/marspace-<command>.adoc

/^:manpurpose: / { purpose = substr($0, length(":manpurpose: ") + 1) }
/^:foragents: / { agents = substr($0, length(":foragents: ") + 1) }
/^\/\/ tag::body/ { inBody = 1; next }
/^\/\/ end::body/ { inBody = 0; flag = "" }
inBody { read($0) }

END {
    printf "    \"%s\": CmdTexts(purpose: %s, forAgents: %s, flags: [", command, quoted(escaped(purpose)), (agents == "" ? "nil" : quoted(escaped(agents)))
    if (count == 0) printf ":"
    for (i = 1; i <= count; i++) printf "\n        \"%s\": %s,", flags[i], quoted(texts[flags[i]])
    print (count == 0 ? "" : "\n    ") "]),"
}

function read(line,    file, included, found) {
    if (line ~ /^include::/) {
        file = line
        sub(/^include::(\.\/)?/, "", file)
        sub(/\[.*$/, "", file)
        while ((found = (getline included < (folder "/" file))) > 0) read(included)
        if (found < 0) { print command ": can't read " folder "/" file > "/dev/stderr"; exit 1 }
        close(folder "/" file)
    } else if (line ~ /^--[a-z-]+.*::( |$)/) {
        match(line, /^--[a-z-]+/)
        flag = substr(line, 1, RLENGTH)
        if (flag in texts) { print command ": " flag " is described twice" > "/dev/stderr"; exit 1 }
        flags[++count] = flag
        texts[flag] = ""
        sub(/^[^:]*::( |$)/, "", line)
        add(line)
    } else if (line ~ /^(\/\/|=|ifn?def::|-h, )/ || line ~ /::( |$)/) {
        flag = "" # The next heading or entry
    } else {
        add(line)
    }
}

function add(line) {
    if (line == "+") { isNewParagraph = 1; return }
    sub(/ *\+$/, "", line)
    if (flag == "" || line == "") return
    while (match(line, /(https?:|xref:)[^ \[]+\[[^\]]*\]/)) line = substr(line, 1, RSTART - 1) linkText(substr(line, RSTART, RLENGTH)) substr(line, RSTART + RLENGTH)
    isItem = sub(/^[.*] /, "- ", line)
    texts[flag] = texts[flag] (texts[flag] == "" ? "" : (isItem || wasItem || isNewParagraph ? "\\n" : " ")) escaped(line)
    wasItem = isItem
    isNewParagraph = 0
}

function linkText(link) { sub(/^[^\[]*\[/, "", link); sub(/\]$/, "", link); return link }
function escaped(text) { gsub(/\\/, "\\\\", text); gsub(/"/, "\\\"", text); return text }
function quoted(text) { return "\"" text "\"" }
