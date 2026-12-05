use second
enum First { Same, FirstOther }
pure selected(event) -> Bool { event.action == .Same }
assert selected({action: Same})
assert selected({action: second.Same})
