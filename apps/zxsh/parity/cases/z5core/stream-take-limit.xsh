run mkdir -p take-root/one/x take-root/many/p take-root/many/q take-root/many/r
let lines = p"take-root/lines.txt"
lines.write("a\nb\nc\n")?
let one = p"take-root/one"
let many = p"take-root/many"
print "one ${fs.children(one)? |> take(1) |> count()}"
print "collect ${(fs.children(one)? |> take(1) |> collect()).len()}"
let bound = fs.children(one)?
print "bound ${bound |> take(1) |> count()}"
for limit in [0, 1, 2, 5] {
  print "many ${limit} ${(fs.children(many)? |> take(limit) |> collect()).len()}"
}
print "lines ${(lines.lines()? |> take(2) |> collect()).len()}"
