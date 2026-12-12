enum Symbol { Braille, Tty }

pure select(utf8: Bool) -> Symbol {
  if utf8 { .Braille } else { .Tty }
}

pure direct(utf8: Bool) -> Symbol {
  return if utf8 { .Braille } else { .Tty }
}

assert select(true) == .Braille
assert select(false) == .Tty
assert direct(true) == .Braille
assert direct(false) == .Tty
