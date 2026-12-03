type R0 = {f0: List[Bool]}
proc describe() [] -> Result[List[Str]] {
  try {
    var out: List[Str] = []
    let o: R0? = {...R0(f0: [true, false]), f0: [false, false, false]}
    out += [if o == null {
      "null"
    } else {
      "R0{" + ("[" + [f"{r}" for r in o.f0].join(",") + "]") + "}"
    }]
    out
  }
}
for line in describe()? { print ${line} }
