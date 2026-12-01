var value: Str? = "ready"
let absent = value == null
value = null
if !absent { let checked: Str = value }
