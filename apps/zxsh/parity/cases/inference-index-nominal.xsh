error Declined = Text
pure reject(value: Str) -> Result[Str, Declined] { Err(Declined.Text(value)) }
proc page(items) { reject(items[0])? }
let failure: Result[Str, Declined] = page(["nominal"])
if let Err(error) = failure { assert error.message == "nominal" } else { assert false }
