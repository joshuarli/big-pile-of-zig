enum Mode { Deferred, Immediate }
let modes: List[Mode] = [.Deferred, .Immediate]
print ${modes.get(1)? == .Immediate}
