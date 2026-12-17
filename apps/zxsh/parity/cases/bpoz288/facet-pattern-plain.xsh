error StoreError = Gone() : Vanished
let r: Result[Int, StoreError] = Ok(1)
print (r is PermissionDenied)
print (r is Vanished)
let x: Int = 1
print (x is NotFound)
