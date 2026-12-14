error E = Stop
pure g() -> Result[Int, E] { Err(.Stop("x")) }
let r = try { g()? }
if let Err(e) = r { print $e.message }
let y = r?
