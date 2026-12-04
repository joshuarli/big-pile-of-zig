type Inner = {count: Int, name: Str}
type Outer = {inner: Inner, enabled: Bool}
pure choose(flag: Bool) -> Result[Outer, Str] {
  if flag { return Ok({inner: {count: 4, name: "yes"}, enabled: true}) }
  return Err("no")
}
proc show(flag: Bool) [io] {
  guard let {inner: {count, name: label}, enabled} = choose(flag) else {
    print "failure"
    return
  }
  print $count $label $enabled
}
show(true)
show(false)
