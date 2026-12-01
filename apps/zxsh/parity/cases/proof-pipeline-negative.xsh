var value: Str? = "ready"
let available = value != null
guard available else { exit 1 }
[1] |> each { |_| value = null }
let checked: Str = value
