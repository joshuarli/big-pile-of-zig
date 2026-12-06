proc f(m: Int?) [io] {
  guard let r: Int = m else { print "none"; return }
  print $r
}
proc g() [error] -> Result[Int] { Ok(5) }
proc h() [io, error] {
  guard let r: Int = g() else { return }
  print $r
}
f(3)
f(null)
h()
