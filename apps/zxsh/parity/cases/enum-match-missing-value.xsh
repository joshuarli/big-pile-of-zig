enum Level { Info, Warn }
pure label(level: Level) -> Str { match level { Info => "info" } }
print ${label(Info)}
