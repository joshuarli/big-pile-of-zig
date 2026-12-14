error E = Stop(message: Str, code: Int)
pure g() -> Result[Int, E] { Err(.Stop(message: "E.Stop", code: 1)) }
let x = g()?
