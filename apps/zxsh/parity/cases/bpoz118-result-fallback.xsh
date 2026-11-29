proc good() -> Result[Int] { 7 }
proc bad() -> Result[Int] { fail "failure" }
print f"{good() ?? 9}"
print f"{bad() ?? 9}"
pure success() -> Result[Int] { Ok(7) }
pure choose() -> Int { success() ?? 9 }
print f"{choose()}"
proc values() -> Result[List[Int]] { fail "failure" }
let items = values() ?? []
print f"{items.len()}"
