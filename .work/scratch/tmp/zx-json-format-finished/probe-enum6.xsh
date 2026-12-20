enum Mode { Single, Double }
pure change(flag: Bool) -> Mode {
  var mode: Mode = .Single
  mode = if flag { .Single } else { .Double }
  mode
}
assert change(false) == .Double
