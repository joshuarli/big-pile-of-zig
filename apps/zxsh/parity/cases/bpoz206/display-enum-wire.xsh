enum Level: Str { Low = "low", Silent = "" }
let level: Level = .Low
let silent: Level = .Silent
print $level f"<{silent}>"
print f"[{level:>5}]" fp"{level}/x"
run echo level-${level}
