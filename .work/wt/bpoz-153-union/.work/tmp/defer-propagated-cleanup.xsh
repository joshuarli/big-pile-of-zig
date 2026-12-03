proc child() [io, error] -> Result[Str] { defer { assert false, "cleanup" }; "returned" }
proc work() [io, error] -> Result[Str] { let s = child()?; s }
let _ = work()?
