type C = {a: Int}
type S = {fg: C?, bg: C?, bold: Bool}
pure f(fgd: Bool, level: Int) -> S {
  var style: S = {fg: null, bg: null, bold: false}
  style = if fgd { {...style, fg: {a: level}} } else { {...style, bg: {a: level}} }
  style
}
let s = f(true, 3)
print ${(s.fg ?? {a: 0}).a} ${(s.bg ?? {a: 0}).a}
let t = f(false, 4)
print ${(t.fg ?? {a: 0}).a} ${(t.bg ?? {a: 0}).a}
