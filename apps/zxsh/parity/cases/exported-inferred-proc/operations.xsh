##! Generic proc exports.
## Return the input through the proc result.
export proc wrap(value) { value }
## Print and return the input.
export proc report(value) [io] { print $value; value }
