enum Symbol { Braille, Tty }

pure select(utf8: Bool) -> Symbol {
  if utf8 { .Braille } else { .Wrong }
}
