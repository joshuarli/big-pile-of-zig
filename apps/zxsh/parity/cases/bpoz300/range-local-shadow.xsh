pure bit_lines(table: List[Str]) -> List[Str] {
  let out = collect {
    for entry in table {
      let parts = entry.split("|")
      let range = parts[0].split(" ")
      let high = range[0].parse_int() ?? 0
      let low = range[1].parse_int() ?? 0
      var shifted = 64
      for _ in range(low) { shifted = shifted / 2 }
      var span = 1
      for _ in range(high - low + 1) { span = span * 2 }
      yield f"[{high}:{low}] {shifted % span}"
    }
  }
  out
}

for line in bit_lines(["2 1|one", "5 4|two"]) { print $line }
