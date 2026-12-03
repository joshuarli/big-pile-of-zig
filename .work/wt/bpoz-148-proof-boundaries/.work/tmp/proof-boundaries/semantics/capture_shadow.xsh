let value: Str = "outer"
[1] |> each { |value| let copy: Int = value; print $copy }
print $value
