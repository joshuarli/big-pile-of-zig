# An `if` arm without an else, followed on the same line by the `else =>` arm.
error E = Invalid : Usage
pure f(perms: Str, who: Str, d: Bool) -> Result[Int] {
  var copied = 0
  var bits = 0
  for p in perms {
      match p {
        "t" => if "o" in who { bits = 3 }
        "q" => if true { bits = 9 } else { bits = 8 }
        else => return Err(E.Invalid("bad"))
      }
  }
  copied + bits
}
print "${f("t", "ugo", true) ?? -1}"
print "${f("t", "u", false) ?? -1} ${f("z", "u", false) ?? -1}"
