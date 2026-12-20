let row = {a: 3, b: 5}
for k in ["a", "b"] {
  print (row[k].require(Int)? + 2)
}
let key = "b"
print row["a"]
print row[key].require(Int)?
