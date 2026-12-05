type Observer = proc(value: Int) [] -> Int

proc plain(value: Int) [] -> Int { value + 1 }

pure apply(action, value: Int) {
  action(value)
}

let action: Observer = plain
print apply(action, 1)
