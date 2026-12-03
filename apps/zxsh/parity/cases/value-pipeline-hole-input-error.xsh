proc input() [error] -> Result[Str] { print "input"; fail "stop" }
proc other() [] -> Str { print "other"; "suffix" }
pure join(value: Str, suffix: Str) -> Str { value + suffix }
let result = input()? |> join(_, other())
print $result
