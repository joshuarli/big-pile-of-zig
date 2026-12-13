proc show_level(read_level: Bool) {
  var level = null
  for selected in [read_level] {
    if selected { level = 3 }
  }
  if level != null {
    let next = level ?? 0
    print $next
  }
}
show_level(true)
show_level(false)
