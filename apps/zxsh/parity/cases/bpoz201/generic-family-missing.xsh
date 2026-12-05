enum A { Same, Other }
enum B { Missing }
pure selected(event) -> Bool { event.action == .Same }
assert selected({action: Missing})
