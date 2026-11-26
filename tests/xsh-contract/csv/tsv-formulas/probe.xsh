let rows = [{value: "=1+2"}]
print csv.encode(rows)?
print csv.encode(rows, escape_formulas: true)?
print json.encode(codec.decode("tsv", "name\tvalue\nAda\tx\\ty\n")?)?
print json.encode(codec.decode("tsv", "name\tvalue\nAda\t\\N\n")?)?
print codec.encode("tsv", [{name: "Ada", value: "x\ty"}])?
