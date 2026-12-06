# Origin: Z4 gate review (BPOZ-279), checked against Rust XSH 2c92eebef:
# a fifteenth level exceeds the limit (98,303 nodes) and Rust rejects that
# constant with check.local-inference (BPOZ-271 item 2, type-size part).
const leaf = {item: 5}
const level_0 = {left: leaf, right: leaf}
const level_1 = {left: level_0, right: level_0}
const level_2 = {left: level_1, right: level_1}
const level_3 = {left: level_2, right: level_2}
const level_4 = {left: level_3, right: level_3}
const level_5 = {left: level_4, right: level_4}
const level_6 = {left: level_5, right: level_5}
const level_7 = {left: level_6, right: level_6}
const level_8 = {left: level_7, right: level_7}
const level_9 = {left: level_8, right: level_8}
const level_10 = {left: level_9, right: level_9}
const level_11 = {left: level_10, right: level_10}
const level_12 = {left: level_11, right: level_11}
const level_13 = {left: level_12, right: level_12}
const level_14 = {left: level_13, right: level_13}
print $level_14.left.left.left.left.left.left.left.left.left.left.left.left.left.left.left.item
