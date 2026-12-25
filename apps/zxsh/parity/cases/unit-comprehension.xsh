# A comprehension may collect what a proc without a value gives.
proc show(n: Int) -> Unit { print f"show {n}" }
proc tried(n: Int) { print f"tried {n}" }
let shown = [show(n) for n in [1, 2]]
print f"{shown.len()} {shown == [show(3), show(4)]}"
for _ in shown { print "item" }
let results = [tried(n) for n in range(0, 2)]
print f"{results.len()} {results[1] is Ok(_)}"
defer { print f"{[show(n) for n in [5, 6] if n > 5].len()}" }
defer { let _ = [tried(n)? for n in [7]] }
