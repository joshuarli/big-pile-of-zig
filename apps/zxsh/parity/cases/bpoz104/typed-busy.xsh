with first = sqlite.open(p"busy.sqlite")? {
  let _ = first.execute("CREATE TABLE item (value INTEGER)")?
  with second = sqlite.open(p"busy.sqlite", busy_timeout: 0ms)? {
    first.begin(mode: .Immediate)
    match second.begin(mode: .Immediate) {
      Ok(_) => print "began"
      Err(SqliteError.Busy { message, operation, code, extended_code }) => print "$message|$operation|${code ?? -1}|${extended_code ?? -1}"
      Err(_) => print "other"
    }
    first.rollback()
    second.begin(mode: .Immediate)
    let _ = second.execute("INSERT INTO item VALUES (9)")?
    second.commit()
    print first.query("SELECT value FROM item")?.rows.len()
  }
}
