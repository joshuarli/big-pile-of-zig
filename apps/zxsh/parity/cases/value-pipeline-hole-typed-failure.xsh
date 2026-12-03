error Stop = Stopped(message: Str)
proc input() [] -> Result[Str, Stop] { print "input"; Err(Stop.Stopped(message: "stop")) }
proc receiver() [] -> Str { print "receiver"; "a" }
proc other() [] -> Str { print "other"; "b" }
let selected = input()? |> receiver().replace(_, with: other())
print $selected
