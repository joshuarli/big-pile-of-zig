error E = Stop(code: Int)
pure g() -> Result[Int, E] { Err(.Stop(code: 1)) }
let x = g()?
