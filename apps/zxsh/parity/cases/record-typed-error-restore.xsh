error ReadFailure = Invalid(code: Int)
type Box = {result: Result[Int, ReadFailure]}
proc read() [] -> Result[Int, ReadFailure] { Err(ReadFailure.Invalid(17)) }
let original: Box = {result: read()}
let erased: Record = original
let recovered = erased.require(Box)?
match recovered.result {
  Err(ReadFailure.Invalid {code}) => assert code == 17
  else => assert false
}
print "restored"
type Original = {value: Result[List[Str], Str]}
type Other = {value: Result[List[Int], Str]}
let source: Original = {value: Ok(["a"])}
let hidden: Record = source
let actual = hidden.require(Other)
assert actual is Err(_)
match actual { Err(problem) => print $problem.message; else => assert false }
