# origin: XSH 88c37ad:tests/xsh/atomically.xsh::test_atomically_replaces_the_destination_after_the_body
# The state path is substituted by scripts/conformance-drivers.sh.
atomically replace p"@STATE@/key.json" as partial {
  partial.write("k=2\n")
}
