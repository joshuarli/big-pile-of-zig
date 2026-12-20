type Low = {min: Int}
var r: Int? = 3
var low = Low(min: 9)
if r != null {
  low = Low(min: if r < low.min { { r } } else { low.min })
}
print $low.min
