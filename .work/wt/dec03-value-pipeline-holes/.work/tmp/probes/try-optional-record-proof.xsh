type R = {f: Str}
let rec: R? = R(f: "yes")
let captured: Result[Str] = try { assert rec != null; rec.f }
assert captured? == "yes"
