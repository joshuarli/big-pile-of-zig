for location in [p"", p".", p"/", p"a", p"a/", p"a//b/", p"/a/../b", p"../a", p"a/.", p"a//../."] {
  print f"[{location}] [{location.parent()}] [{location.normalize()}]"
}
