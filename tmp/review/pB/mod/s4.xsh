use shapes as s
let p: s.Lookup = .Denied("x")
match p {
  s.Lookup.Missing {name} => print $name
  s.Lookup.Denied {message} => print $message
}
