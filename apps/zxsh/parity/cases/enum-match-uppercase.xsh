enum Level { Info, Warn }
pure label(level: Level) -> Str { match level { Other => "any" } }
print ${label(Warn)}
