var value: Str? = "ready"
let available = value != null
stream later() [] -> Stream[Str] { guard available else { return }; yield value }
