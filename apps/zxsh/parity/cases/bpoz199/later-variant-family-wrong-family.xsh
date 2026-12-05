enum Action { Add, Remove }
enum Other { Available }
type Event = {action: Action}
pure inspect(event: Event) -> Unit {}
pure f(e) -> Bool { let a = e.action == .Available; inspect(e); a }
