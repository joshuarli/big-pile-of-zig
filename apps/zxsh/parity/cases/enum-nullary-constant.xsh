enum State { gone, ready }
const selected = ready
match selected {
  gone => { assert false }
  ready => {
    const copied = ready
    assert copied == selected
    print "ready"
  }
}
