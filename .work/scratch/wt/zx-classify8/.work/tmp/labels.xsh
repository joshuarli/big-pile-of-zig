error Broken = Bad(kind: Str, message: Str)
proc reject(kind: Str) -> Result[Unit, Broken] { Err(Broken.Bad(kind: kind, message: "user-defined")) }
test spoof { reject("not-found")? }
test spoof2 { reject("validation")? }
test spoof3 { reject("AssertionError.Failed")? }
test spoof4 { reject("status-kind")? }
