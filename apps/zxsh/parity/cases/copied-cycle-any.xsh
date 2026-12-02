pure rotate(first, second, third) {
  var left = first; left = second
  var middle = second; middle = third
  var right = third; right = first
  {left, middle, right}
}
let dynamic: Any = 3
let _ = rotate(null, dynamic, null)
