var value: Str? = "ready"
let available = value != null
proc mutate() [] { value = null }
guard available else { exit 1 }
mutate()
let checked: Str = value
