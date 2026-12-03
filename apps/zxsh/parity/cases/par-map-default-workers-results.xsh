proc check(x: Int) -> Result[Int, Str] { if x == 2 { Err("bad") } else { Ok(x) } }
let values = [1, 2, 3] |> par-map { |item| check(item) }
if let Ok(first) = values[0] { print $first }
if let Err(message) = values[1] { print $message }
if let Ok(last) = values[2] { print $last }
