pure join(prefix: Str, value: Str, suffix: Str) -> Str { prefix + value + suffix }
assert ("middle" |> join("[", _, "]")) == "[middle]"
assert ("middle" |> join("[", value: _, suffix: "]")) == "[middle]"
assert ("middle" |> join("[", value: _, ...{suffix: "]"})) == "[middle]"
assert ("x" |> Path(_)) == p"x"
