enum Outcome { Finished(Int), Late(Int), Rejected(Int) }
error ExecError = TimedOut(cause: ProcessError) | Missing(id: Int)
proc describe(item: Result[Outcome, Error]) [io] {
  match item {
    Ok(.Finished(n)) => print $n
    Ok(.Late(_)) => print "late"
    Ok(.Rejected(_)) | Err(_) => print "failed"
  }
}
describe(Ok(Finished(5)))
describe(Ok(Late(4)))
describe(Ok(Rejected(0)))
describe(Err(ExecError.Missing(id: 1)))
