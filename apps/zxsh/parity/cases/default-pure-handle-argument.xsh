pure identity(n: List[Int]) -> Int { n[0] }
pure choose(callback = identity) -> Pure { callback }
let callback = choose()
print ${callback.call(["bad"]).require(Int)?}
