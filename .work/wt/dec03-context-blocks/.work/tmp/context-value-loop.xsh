var count = 0
for item in [1, 2, 3] {
  ctx "loop" {
    defer { print f"cleanup:{item}" }
    continue when item == 1
    break when item == 2
    count += item
  }
}
let value = ctx "value" { defer { print "value cleanup" }; 7 }
print $count $value
