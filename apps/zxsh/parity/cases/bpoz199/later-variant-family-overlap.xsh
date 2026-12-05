use alternate
enum Action { Add, Remove }
type Event = {action: Action}
pure inspect(event: Event) -> Unit {}
pure f(e) -> Bool { let a = e.action == .Add; inspect(e); a }
assert f({action: Add})
assert !f({action: Remove})
assert alternate.Add != alternate.Alternate
