let value: Str? = "outer"
[1] |> each { |value| let checked: Int = value; print $value }
print $value
