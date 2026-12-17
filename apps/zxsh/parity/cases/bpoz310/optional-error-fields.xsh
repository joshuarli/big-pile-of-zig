error E = Bad(code: Int?, message: Str)
enum Mode { Quiet, Changed }

pure make_error(code: Int?) -> E {
  let made: E = .Bad(code: code, message: "m")
  made
}

pure flip(flag: Bool) -> Mode {
  var notice: Mode = Quiet
  notice = .Changed unless flag
  notice
}

pure widen_value(flag: Bool, value: Int?) -> Int {
  let items = if flag { [value] } else { [1] }
  items[0] ?? 9
}

pure widen_record(flag: Bool, output: Int?) -> Int {
  let hops = if flag { [{ifindex: output, gateway: "a"}] } else { [{ifindex: 2, gateway: "b"}] }
  hops[0].ifindex ?? 0
}

proc main() {
  assert make_error(null) == E.Bad(code: null, message: "m")
  assert make_error(4) == E.Bad(code: 4, message: "m")
  assert flip(false) == .Changed and flip(true) == .Quiet
  print f"{widen_value(true, null)} {widen_value(false, null)} {widen_record(true, null)} {widen_record(false, null)}"
}
