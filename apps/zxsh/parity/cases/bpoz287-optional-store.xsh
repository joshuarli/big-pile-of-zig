type Recorded = {out: List[Str], err: List[Int]}
proc read() -> Int {
  var current: Recorded? = null
  current = {out: [], err: []}
  if let item = current { item.err.len() } else { -1 }
}
print (read())
