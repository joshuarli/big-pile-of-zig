proc default_row(label: Str) [io] -> Int { print $label; 7 }
stream rows(item: Int = default_row("default")) [io, error] -> Stream[Int] {
  defer { print "closed" }
  print "pull"
  yield item
  print "second pull"
  yield 9
}
let source = rows()
print "before"
let first = source |> first()
print ${first ?? 0}
for item in source { print $item }
print "after"
let no_pull = rows() |> take(0) |> first()
test.error_kind(no_pull, "empty-stream")
print ${(rows(8) |> first()) ?? 0}
