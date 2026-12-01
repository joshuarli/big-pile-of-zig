var value: Str? = "ready"
let available = value != null
guard available else { exit 1 }
defer { guard available else { exit 1 }; let checked: Str = value }
