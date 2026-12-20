type Low = {min: Int}
var r: Int? = 3
var low = Low(min: 9)
if r != null {
  low = Low(min: if false or r < low.min { { defer { r = null }; r } } else { low.min })
}
print $low.min
