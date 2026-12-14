error E = Stop
pure g() -> Result[Int, E] { Err(.Stop("E.Stop")) }
let x = g()?
