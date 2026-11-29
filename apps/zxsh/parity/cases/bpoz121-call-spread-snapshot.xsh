var xs = [1, 2]
proc mutate() -> Int { xs += [3]; 9 }
proc f(...items: List[Int]) { print ${items.len()} ${items[2]} }
f(@xs, mutate())
