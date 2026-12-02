proc fallback() [io] -> Int { print "default"; 1 }
proc render(value = fallback()) [] -> Result[Int] { value }
let result = render()?
