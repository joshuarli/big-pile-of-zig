use identity as models
pure get() -> Int { let transform = models.get("identity")?; transform(7) }
let number = get()
print $number
