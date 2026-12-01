var values = [1, 2]
stream rows() [] -> Stream[Int] { yield @values }
proc main() [io] {
  for n in rows() {
    print $n
    values += [3]
  }
  print ${values.len()}
}
