let accounts = [1, 2] |> par-map(jobs: 2) { |item|
  let account = user.current()?
  let by_name = user.lookup(account.name)?
  assert by_name.uid == account.uid
  {index: item, uid: account.uid, home: account.home, name: account.name}
} |> collect()
let caller = user.current()?
assert accounts.len() == 2
for index, row in accounts {
  assert row.index == index + 1
  assert row.uid == caller.uid
  assert row.home == caller.home
  assert row.name == caller.name
}
