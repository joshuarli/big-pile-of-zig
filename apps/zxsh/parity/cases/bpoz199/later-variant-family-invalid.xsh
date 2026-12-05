enum Action { Add, Remove }
type Event = {action: Action}
pure inspect(event: Event) -> Unit {}
pure f(e) -> Bool { let a = e.action == .Missing; inspect(e); a }
assert f({action: Add})
