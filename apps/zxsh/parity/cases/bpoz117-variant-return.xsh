enum Mode { Deferred, Immediate }
pure selected() -> Mode { .Immediate }
print ${.Immediate == selected()}
