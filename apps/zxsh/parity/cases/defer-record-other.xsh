type Low = {min: Int}
var r: Int? = 3
var low = Low(min: 9)
let other = Low(min: 10)
if r != null {
  low = Low(min: if r < other.min { { defer { r = null }; r } } else { low.min })
}
print $low.min
