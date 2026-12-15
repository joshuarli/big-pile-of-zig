p"x.txt".write("x")?
p"y.txt".write("y")?
p"z.txt".write("z")?
archive.create(p"a.tar", p".", [p"x.txt", p"y.txt", p"z.txt"], .Tar)?
print "archive ${(archive.list(p"a.tar", .Tar)? |> take(2) |> collect()).len()}"
let rows = run.stream --text sh -c "printf 'a\\nb\\nc\\n'"
print "process ${(rows |> take(2) |> collect()).len()}"
print "codec ${(("{\"n\":1}\n{\"n\":2}\n{\"n\":3}\n" |> json.lines) |> take(2) |> collect()).len()}"
print "codec-zero ${(("{\"n\":1}\n" |> json.lines) |> take(0) |> collect()).len()}"
