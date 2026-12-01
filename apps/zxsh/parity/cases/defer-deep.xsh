var count = 0
proc chain(n: Int) {
  if n > 0 { defer { count += 1; chain(n - 1) } }
}
chain(1000)
print $count
