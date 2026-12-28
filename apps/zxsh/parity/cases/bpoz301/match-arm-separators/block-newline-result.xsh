error Bad = Column
pure choose(column: Str) -> Result[Str,Bad] {
  match column {
    "CPU" => "cpu"
    "MHZ" | "MAXMHZ" | "MINMHZ" => { let kind = "frequency"; kind }
    else => Err(Bad.Column("unknown"))
  }
}
print choose("CPU")?
print choose("MAXMHZ")?
assert choose("bad") is Err(_)
