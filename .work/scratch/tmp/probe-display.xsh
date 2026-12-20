enum DisplayLevel: Str { Low = "low", High = "" }
enum DisplayPlain { Quiet, Loud }
type DisplayEntry = {level: DisplayLevel, plain: DisplayPlain}
let level: DisplayLevel = .Low
let silent: DisplayLevel = .High
let entry = DisplayEntry(.Low, .Quiet)
assert f"{level}" == "low"
assert f"<{silent}>" == "<>"
assert f"{level}/{entry.level}" == "low/low"
assert f"[{level:>5}]" == "[  low]"
assert f"[{level:<5}]" == "[low  ]"
assert fp"{level}/x" == p"low/x"
let levels: List[DisplayLevel] = [.Low, .High]
assert [f"{item}" for item in levels] == ["low", ""]
let decoded = json.decode("\"low\"")?.require(DisplayLevel)?
assert f"{decoded}" == "low"
print "done"
