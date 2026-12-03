error Problem = Bad
pure attempt() -> Result[Int, Problem] { Err(Problem.Bad("broken")) }
let original = attempt()
let retried: Result[Int, Problem] = retry [] { ctx "phase" { original? } }
if let Err(e) = original { print ${e.message} }
if let Err(e) = retried { print ${e.message} }
