error E = Missing(code: Int)
pure g() -> Result[Int, E] { Err(.Missing(code: 1)) }
pure f() -> Result[Int] { let x = g()?; Ok(x) }
let r = f()
if let Err(e) = r { print $e.message }
