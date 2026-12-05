enum Action { Add, Remove }
type Event = {action: Action}
pure consume(event: Event) -> Unit {}
pure f(e) -> Bool { let a = e.action == .Add; consume(e); a }
assert f({action: Add})
assert !f({action: Remove})
