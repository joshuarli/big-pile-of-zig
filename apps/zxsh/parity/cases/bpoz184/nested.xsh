error Problem = Bad | Missing
pure nested() -> Result[Result[Int]] { Ok(Err(Problem.Bad("broken"))) }
let inner = nested()?
if let Err(reason) = inner { assert reason.message == "broken" } else { assert false }
