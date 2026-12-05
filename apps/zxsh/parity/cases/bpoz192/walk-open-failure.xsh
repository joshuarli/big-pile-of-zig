proc main() [fs] {
  print (fs.files(p"missing") |> where .modified > 0 |> map .modified |> sum)
}
