error Problem = Bad
pure inner() -> Result[Int, Problem] { Err(Problem.Bad("broken")) }
pure outer() -> Result[Int, Problem] { inner()? }
let result = retry [] { ctx "phase" { outer()? } }
result?
