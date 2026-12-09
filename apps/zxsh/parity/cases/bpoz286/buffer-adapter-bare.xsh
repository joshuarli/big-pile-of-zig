let lines = "alpha\nbeta\n" |> text.lines
print ${lines.len()} ${lines[1]}
let rows = "{\"n\":1}\n{\"n\":2}\n" |> json.lines
print ${rows.len()}
for x in " \n" |> json.lines { print "row" }
for l in "a\nb\n" |> text.lines { print ${l} }
