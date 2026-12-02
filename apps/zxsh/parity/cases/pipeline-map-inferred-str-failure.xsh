var closed = 0
stream values(value) { defer { closed += 1 }; yield value; yield value }
proc fail_if(reject: Bool) -> Result[Int, Str] { if reject { Err("callback failure") } else { Ok(1) } }
proc mapped(value, reject: Bool) {
  values(value) |> map { |item| let _ = fail_if(reject)?; item }
}
let failed: Result[List[Int], Str] = mapped(7, true)
match failed {
  Err(error) => assert error == "callback failure"
  Ok(_) => assert false
}
let succeeded: Result[List[Str], Str] = mapped("kept", false)
let expected: Result[List[Str], Str] = Ok(["kept", "kept"])
assert succeeded == expected
assert closed == 2
