proc f(m: Int?) [io] {
  guard let r: Str = m else { return }
  print $r
}
f(3)
