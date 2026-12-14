enum Level { Info, Fault(Str) }
pure label(level: Level) -> Str { match level { Info => "info", Fault => "fault" } }
print ${label(Fault("x"))}
