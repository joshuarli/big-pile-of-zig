proc main() [fs, error] {
  var values = []
  values = [1, 2] |> map { |x| x + 1 }
  print ${values == [2, 3]}
  var more = []
  without fs {
    more = [3] |> collect()
  }
  print ${more.len()}
  var later = []
  print ${later.is_empty()}
  later = ["x", "y"]
  print ${later.join(",")}
  var paths = []
  paths = [p"a", p"b"]
  print ${paths.len()}
}
proc second() [error] {
  var v = []
  v += [1]
  v = [2, 3]
  print ${v.len()}
  var w = []
  if v.len() > 1 { w = ["a"] } else { w = ["b", "c"] }
  print ${w.join("+")}
  var z = []
  for i in [1, 2] { z = [i] }
  print ${z == [2]}
}
main()
second()
