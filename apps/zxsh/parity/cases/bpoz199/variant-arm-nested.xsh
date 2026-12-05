enum Level { Info, Warn, Other }
let level: Level = Warn
let label = match level { Info | .Warn => "known", else => "other" }
print $label
