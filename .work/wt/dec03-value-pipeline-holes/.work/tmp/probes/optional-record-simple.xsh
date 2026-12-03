type R0 = {f0: List[Bool]}
proc describe() [] -> Result[List[Str]] {
  try {
    var out: List[Str] = []
    let o: R0? = {...R0(f0: [true, false]), f0: [false, false, false]}
    let value = if o == null {
      "null"
    } else {
      "R0"
    }
    [value]
  }
}
for line in describe()? { print ${line} }
