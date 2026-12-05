var attempts = 0
let result = within 30ms {
  let tried = retry [1s, 1s] {
    attempts += 1
    assert attempts == 3
    attempts
  }
  tried ?? 9
}
print $attempts
print (result is Err(_))
