type Low = {min: Int}
var r: Int? = 3
var low = Low(min: 9)
if r != null {
  low = Low(min: low.min + { defer { r = null }; r })
}
print $low.min
