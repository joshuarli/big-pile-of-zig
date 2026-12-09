# Origin: BPOZ-258, XSH 2c92eebef tests/xsh/resource-ownership.xsh:521-528: a directory stream is passed to a stream typed Stream[FsEntry] and its entries are FsEntry records.
p"dir".mkdir()
p"dir/b.txt".write("bb")
p"dir/a".mkdir()
stream relay(source: Stream[FsEntry]) -> Stream[FsEntry] { yield @source }
let items = relay(fs.children(p"dir", ordered: true)?) |> collect()
for item in items {
  let e: FsEntry = item
  print "${e.name} ${e.kind}"
}
let walked = relay(fs.walk(p"dir")?) |> collect()
print walked.len()
