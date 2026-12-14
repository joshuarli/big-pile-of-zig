pure handled(value) { let inner = Ok(value); inner ?? { |error| value } }
print handled(9)
