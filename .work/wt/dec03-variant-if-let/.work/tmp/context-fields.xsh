error Problem = Bad(message: Str, code: Int)
pure attempt() -> Result[Int, Problem] { Err(Problem.Bad("broken", 7)) }
let result: Result[Int, Problem] = retry [] { ctx "phase" { attempt()? } }
if let Err(e) = result { print ${e.message} }
if let Err(.Bad {message: detail, code: code}) = result { print $detail; print $code }
