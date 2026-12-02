stream no_values() [] -> Stream[Int] {
    defer { print "closed" }
    for i in range(0) { yield i }
}
let selected = no_values() |> min()?
print $selected
