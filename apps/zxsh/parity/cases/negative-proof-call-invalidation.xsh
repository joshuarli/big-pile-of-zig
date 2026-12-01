var value: Str? = "ready"
let absent = value == null
proc mutate() [] { value = null }
mutate()
if !absent { let checked: Str = value }
