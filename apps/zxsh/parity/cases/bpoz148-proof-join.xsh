type R = {x: Str?}
proc f(r: R, choice: Bool) [error] -> Str {
 let available = r.x != null
 if choice { assert available } else { assert available }
 r.x
}
print ${f({x: "ok"}, true)}
