# chmod's permission_bits: an `if` arm, then `else =>` on the same line.
error ModeError = Invalid : Usage
pure permission_bits(perms: Str, who: Str, mode: Int, directory: Bool) -> Result[Int] {
  var bits = 0
  var copied = 0
  if perms == "u" { copied = mode / 64 % 8 } else if perms == "g" { copied = mode / 8 % 8 } else if perms == "o" { copied = mode % 8 } else {
    for p in perms {
      match p {
        "r" => copied = copied.bit_or(4)
        "w" => copied = copied.bit_or(2)
        "x" => copied = copied.bit_or(1)
        "X" => if directory or mode.bit_and(0o111) != 0 { copied = copied.bit_or(1) }
        "s" => { if "u" in who { bits = bits.bit_or(0o4000) }; if "g" in who { bits = bits.bit_or(0o2000) } }
        "t" => if "o" in who { bits = bits.bit_or(0o1000) } else => return Err(ModeError.Invalid("invalid mode"))
      }
    }
  }
  if "u" in who { bits = bits.bit_or(copied * 64) }
  if "g" in who { bits = bits.bit_or(copied * 8) }
  if "o" in who { bits = bits.bit_or(copied) }
  bits
}
print "${permission_bits("rwxXst", "ugo", 0o644, true) ?? -1} ${permission_bits("z", "u", 0, false) ?? -1}"
