proc count(text: Str) [error] -> Int {
  let n = text.parse_int() ?? { |e|
    print "bad: ${e.message}"
    return -1
  }
  n
}
proc unit_ret(text: Str) [error] {
  let n = text.parse_int() ?? { |_|
    print "skip"
    return
  }
  print ${n}
}
print ${count("4")} ${count("x")}
unit_ret("x")
unit_ret("8")
for w in ["1", "z"] {
  let n = w.parse_int() ?? { |e|
    print "loop ${e.message}"
    continue
  }
  print ${n}
}
