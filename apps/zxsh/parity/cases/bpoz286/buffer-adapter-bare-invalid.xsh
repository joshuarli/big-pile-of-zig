for x in "{bad\n" |> json.lines { print "row" }
print "after"
