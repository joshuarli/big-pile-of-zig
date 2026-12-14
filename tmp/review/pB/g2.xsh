error E = Stop
pure g() -> Result[Int, E] { Err(.Stop("Stop")) }
let x = g()?
