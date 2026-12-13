type Bounds = {start: Int, end: Int}
proc bounds() [] -> Bounds {
  print "bounds"
  {start: 1, end: 3}
}
let items = [] |> range(...bounds())
let options = {sum: true, min: false, max: false, jobs: 1}
let groups = items |> reduce-by(...options) { |item| {key: "all", value: item} }
print ${groups.get("all") ?? 0}
