stream paths() -> Stream[Str] {
  yield "aa"
  yield "bb"
  yield "c"
}
let options = {count: 2, max_bytes: 20}
let from_list = ["aa", "bb", "c"] |> batch(...options)
let from_stream = paths() |> batch(...options)
print ${from_list.len()} ${from_stream.len()}
print ${from_list[0].len()} ${from_stream[1].len()}

proc limits() [io] -> {count: Int} {
  print "limits"
  return {count: 1}
}
let configured = ["a", "b"] |> batch(...limits())
for batch in configured {
  print ${batch[0]}
}
