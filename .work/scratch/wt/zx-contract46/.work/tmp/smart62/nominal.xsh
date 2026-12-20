nominal type Principal = {name: Str}
type Principals = {items: List[Principal]}
let x: Any = {items: [{name: "n"}]}
match x {
  user is Principals => print "yes"
  else => print "no"
}
