enum Mode { Deferred, Immediate }
pure enabled(mode: Mode) -> Bool { mode == .Immediate }
print ${enabled(mode: .Immediate)}
