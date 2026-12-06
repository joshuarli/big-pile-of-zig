let result = collect {
  let value = within 5s { yield 4
    1
  }
  yield value ?? 0
}
print (result == [4, 1])
