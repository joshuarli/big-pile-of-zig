error E = A | B(message: Str, errno: Int)
let a: Error = E.A("bad")
let b: Error = E.B("hello", 7)
assert a.message == "bad"
assert a.errno == null
assert b.message == "hello"
assert b.errno == 7
proc unwrap(x: Error) [error] -> Result[Int] { Err(x) }
if let Err(c) = unwrap(b) { assert c.message == "hello"; assert c.errno == 7 } else { assert false }
error F = Missing : MissingExport
let f: Error = F.Missing("missing")
let result: Result[Int] = Err(f)
assert result is Err(is MissingExport)
error Other = Payload(message: Int, errno: Str)
let other: Error = Other.Payload(5, "not an errno")
assert other.message == "Other.Payload"
assert other.errno == null
