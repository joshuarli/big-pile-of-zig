proc resolve(name: Str) -> Result[List[Str], Error] {
  dns.reverse(name)
}
pure servers() -> Result[List[Str], Error] {
  dns.nameservers()
}
proc flag() [error] -> Bool {
  env.bool("HOME")?
}
print resolve("127.0.0.1")?.len()
