var m: Map[Int] = {b: 2, a: 1}
for {key, value} in m {
  m = {}
  print $key $value ${m.len()}
}
