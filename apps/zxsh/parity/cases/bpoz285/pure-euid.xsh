pure bad() -> Int {
  return applet.current_euid()
}
print "${bad()}"
