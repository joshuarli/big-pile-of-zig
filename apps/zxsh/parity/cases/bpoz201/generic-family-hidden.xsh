use first
use hidden
pure selected(event) -> Bool { event.action == .Same }
assert selected({action: hidden.choice()})
