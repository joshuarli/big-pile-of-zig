for item in [1, 2] {
  defer { print $item }
  if item == 1 { continue }
  break
}
