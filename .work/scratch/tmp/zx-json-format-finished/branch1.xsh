type Low = {min: Int}
var r: Int? = 3
var low = Low(min: 9)
if r != null {
  low = Low(min: if true { { defer { r = null }; r } } else { low.min })
}
print $low.min
