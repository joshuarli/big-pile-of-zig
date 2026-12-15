let online = [0, 1, 3]
let s = online |> map { |id| f"{id}" }.join(",")
print $s
var rows = [{field: "A:", data: "x"}, {field: "On:", data: online |> map { |id| f"{id}" }.join(",")}]
rows += [{field: "Off:", data: online |> where { |id| id > 0 } |> map { |id| f"{id}" }.join("-")}]
for r in rows { print "${r.field} ${r.data}" }
let n = online |> map { |id| id * 2 }.len()
print $n
let links = ["a", "b"]
print (links |> map { |link| f"/dev/{link}" }.join(" "))
