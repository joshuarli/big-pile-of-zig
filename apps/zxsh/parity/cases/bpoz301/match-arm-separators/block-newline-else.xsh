pure choose(column: Str) -> Str {
  match column {
    "CPU" => "cpu"
    "MHZ" | "MAXMHZ" | "MINMHZ" => { let kind = "frequency"; kind }
    else => "unknown"
  }
}
print choose("CPU")
print choose("MAXMHZ")
print choose("bad")
