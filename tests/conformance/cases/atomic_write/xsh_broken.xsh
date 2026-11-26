# origin: XSH 88c37ad:tests/xsh/atomically.xsh::test_atomically_never_publishes_what_an_earlier_run_left
# Seeded fault: the destination is removed before the replacement is published,
# so a crash in that window leaves no key at all.
let destination = p"@STATE@/key.json"
destination.unlink()?
atomically replace destination as partial {
  partial.write("k=2\n")
}
