enum Choice { Same, Other }
pure guarded(event) -> Bool { if event != null { event.action == .Same } else { false } }
assert guarded({action: Same})
assert !guarded(null)
