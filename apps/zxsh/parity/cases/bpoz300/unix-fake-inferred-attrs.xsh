test inferred_record_keeps_concrete_fields { |ctx|
  test.unix_fake(ctx, {})?
  let script = test.run_xsh(ctx, r"""pure accept(value: Record) -> Bool { true }
proc apply(wanted) -> Result[Int] {
  let input = if wanted.ispeed == wanted.ospeed { 0 } else { wanted.ispeed }
  assert accept({...wanted, ispeed: input})
  unix.set_tty_attrs({...wanted, ispeed: input}, -1, "now")?
  input
}
let attrs = unix.tty_attrs()?
assert apply({...attrs, ispeed: 7, ospeed: 7})? == 0
assert apply({...attrs, ispeed: 7, ospeed: 8})? == 7
""")?
  assert script.success, script.stderr
  let rejected = test.run_xsh(ctx, r"""pure accept(value: Record) -> Bool { true }
pure apply(wanted) -> Bool { accept({...wanted, ispeed: 0}) }
print apply(7)
""")?
  assert !rejected.success
  assert "[check.type-mismatch]" in rejected.stderr, rejected.stderr
  let rejected_list = test.run_xsh(ctx, r"""pure accept(values: List[Record]) -> Bool { values.len() == 1 }
pure apply(wanted) -> Bool {
  let row = {...wanted, ispeed: 0}
  let rows = [row]
  accept(rows)
}
assert apply({ispeed: 7, label: "kept"})
""")?
  assert !rejected_list.success
  assert "[check.type-mismatch]" in rejected_list.stderr, rejected_list.stderr
}
