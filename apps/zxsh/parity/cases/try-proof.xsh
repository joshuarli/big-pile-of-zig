let value: Str? = null
let available = value != null
let recovered: Result[Unit] = try { assert available, "missing" }
let checked: Str = value
