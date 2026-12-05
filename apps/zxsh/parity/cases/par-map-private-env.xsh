var shared = 4
proc read(item: Int) -> Int {
  if item < 0 { shared = item }
  shared + item
}
proc store(item: Int) -> Int {
  e"XSH_PAR_MAP_VALUE" = item
  item
}
for jobs in [1, 2] {
  let rows = [1, 2] |> par-map(jobs: jobs) { |item|
    env ({XSH_PAR_MAP_VALUE: "inner"}) {
      let _ = store(read(item))
      e"XSH_PAR_MAP_VALUE"?
    }?
  }
  print ${rows[0]} ${rows[1]}
}
shared = 3
print $shared ${env.get_or("XSH_PAR_MAP_VALUE", "absent")?}
