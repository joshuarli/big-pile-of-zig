error Broken = Bad(message: Str)
error Foreign = Wrong(message: Str)
proc wrong() -> Result[List[Any], Broken]? { Err(Foreign.Wrong(message:"wrong")) }
let _ = wrong()
