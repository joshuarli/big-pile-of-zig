let items = "-0.0\n1e2\n" |> json.lines()
print (json.encode(items)?)
