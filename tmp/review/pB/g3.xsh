error E = Stop
pure g() -> Result[Int, E] { Err(.Stop("")) }
let x = g()?
