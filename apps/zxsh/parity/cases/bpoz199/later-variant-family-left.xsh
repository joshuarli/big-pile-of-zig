enum Action { Add, Remove }
type Event = {action: Action}
pure inspect(event: Event) -> Unit {}
pure f(e) -> Bool {
  let different = .Remove != e.action
  inspect(e)
  different
}
assert f({action: Add})
assert !f({action: Remove})
