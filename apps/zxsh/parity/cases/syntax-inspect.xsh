# Every kind of declaration, the bracket groups, and what the parser reports.
proc show(source: Str, groups: Bool) {
  let snapshot = syntax.inspect(source, groups)
  for found in snapshot.findings {
    print f"{found.kind} {found.name ?? "-"} {found.import_binding ?? "-"} {found.start}..{found.end}"
  }
  for reported in snapshot.diagnostics {
    print f"{reported.severity} {reported.code ?? "-"} {reported.start ?? -1}..{reported.end ?? -1}: {reported.message}"
  }
  print f"{snapshot.findings.len()} {snapshot.diagnostics.len()}"
}

let declared = r"""#!/usr/bin/env xsh
##! A module.

use missing.file
use one as first
use two.three as third  # at the end
## Documented.
export type Row = {value: Int}   
type Number = Int
error Lost = Gone | Late(minutes: Int)
export error Broken = Bent
enum Shape { Round, Square }
export pure twice(n: Int) -> Int { n * 2 }
proc a() { print "a" }; proc b() {}
stream rows() { yield 1 }
cli main(args: List[Str]) { print "main" }
test one { |ctx| assert true }
on SIGINT [process] { exit 1 }
let value = 1
if true { proc inner() {} }
"""
show(declared, false)
show("pure one() { 1 }\r\n\r\ntype A = Int \r\n", true)
show(r"""let xs = [1, (2), {a: [3]}]  # ( not a group
print "(text)" ${xs.len()} "${xs[0]}"
let s = [f"{xs.len()} (text)", r"["]
run echo ${s[0]} "a (b" -- (s[1])
""", true)
show("", true)
show("let = 1\nproc {\nlet b = )", true)
show("let a = 'x'\n", false)

pure outline(source: Str) -> List[Str] {
  [f"{found.kind} {found.name ?? ""}" for found in syntax.inspect(source: source, include_groups: false).findings]
}
print ${outline("type A = Int\ntype B = Int\n").join(", ")}
print ${(["proc a() {}", "proc b() {}"] |> par-map(jobs: 2) { |text| outline(text) } |> collect()).len()}
