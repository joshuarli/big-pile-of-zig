error Broken = Bad(message:Str)
proc wrong() -> Result[List[Any], Broken]? { Ok("wrong") }
let _ = wrong()
