var count = [1]
let selected: List[Int] = { defer { count = [2] }; (count) }
print ${selected[0]} ${count[0]}
