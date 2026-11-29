for location in [p"", p"/", p"a", p"a//b.txt/", p"a/..", p".hidden", p"a/."] {
  print f"[{location.name()}]"
}
