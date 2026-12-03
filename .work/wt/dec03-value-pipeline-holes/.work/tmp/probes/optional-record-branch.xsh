type R = {f: List[Bool]}
pure read(o: R?) -> Str {
  if o == null { "null" } else { [f"{value}" for value in o.f].join(",") }
}
let yes: R? = R(f: [true, false])
let no: R? = null
assert read(yes) == "true,false"
assert read(no) == "null"
