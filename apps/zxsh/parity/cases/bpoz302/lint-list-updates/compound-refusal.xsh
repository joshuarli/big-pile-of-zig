pure item() -> Int {
  return 2
}

var values = [1]
values = values.push(item())
var container = {values: [1]}
container.values = container.values.push(2)
let pushed = values.push(3)
var multiline = [1]
multiline = multiline.push(
  2, # keep
)
print ${values.len()} ${container.values.len()} ${pushed.len()} ${multiline.len()}
