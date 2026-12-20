pure take(r: Result[Int, Str]) -> Int { r? }
let r = try { take(Err("oops")) }
if let Err(e) = r { print $e.message }
