pure assignment_regex() -> Regex { rx"(?i)^\s*[a-z_]+=([0-9]+)$" }
let assignment = assignment_regex()
print f"size={assignment.matches("  SIZE=42")}"
let caps = assignment.captures("SIZE=42")
print f"c1={caps[1]}"
print f"replace={assignment.replace("SIZE=42", with: "$1")}"
let words = rx"[a-z]+".find("a 1 bc")
print f"n={words.len()} e0={words[0].end}"
print f"escaped={rx"\$\{literal\}".matches(r"${literal}")}"
let extended = rx"""(?x)
  ^ (a+) # repeated letters
  (b+) $
"""
print f"extended={extended.matches("aabb")}"
