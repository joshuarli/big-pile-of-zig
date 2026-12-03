stream empty(include: Bool = false) [io, error] -> Stream[Int] {
  defer { print "closed empty source" }
  if include { yield 9 }
}
let no_rows = empty() |> first()
test.error_kind(no_rows, "empty-stream")
print ${no_rows ?? -1}
let list: List[Int] = []
let no_list = list |> first()
test.error_kind(no_list, "empty-stream")
print ${([3, 4] |> first()) ?? 0}
