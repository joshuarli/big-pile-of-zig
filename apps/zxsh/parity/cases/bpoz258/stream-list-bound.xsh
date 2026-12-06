# Origin: BPOZ-258, XSH 2c92eebef tests/xsh/resource-ownership.xsh:185: a list of producer calls bound by let keeps each stream unpulled until the loop collects it.
stream nums(n: Int) -> Stream[Int] { yield n }
let sources = [nums(1), nums(2)]
print sources.len()
for s in sources {
  let got = s |> collect()
  print got.len()
}
