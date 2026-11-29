proc early(first: SqliteDb, second: SqliteDb) [fs, error] -> Result[Int] {
  with a = first {
    with b = second {
      return 2
    }
  }
}
let one = sqlite.memory()?
let two = sqlite.memory()?
print f"{early(one, two)?}"
one.close()?
