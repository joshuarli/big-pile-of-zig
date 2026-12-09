# Origin: BPOZ-258, XSH 2c92eebef crates/xsh-registry/src/records.rs process_entry_type: a field the process entry lacks is check.unknown-field.
let rows = process.list()?
for row in rows {
  print $row.state
}
