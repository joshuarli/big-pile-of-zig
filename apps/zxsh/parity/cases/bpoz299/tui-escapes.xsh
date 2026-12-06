let codes = [tui.reset(), tui.bold(), tui.dim(), tui.red(), tui.green(), tui.yellow(), tui.blue(), tui.magenta(), tui.cyan(), tui.white(), tui.gray(), tui.clear(), tui.home(), tui.erase_line(), tui.hide_cursor(), tui.show_cursor()]
for code in codes {
  print "[${code}]"
}
for width in [-1, 0, 3, 8] {
  let left = tui.left_pad("ab", width)
  let right = tui.right_pad("ab", width)
  print "[${left}] [${right}]"
}
let styled = tui.red() + "héllo" + tui.reset()
let padded = tui.left_pad(styled, 8)
print "[${padded}]"
let lines = tui.right_pad("a\r\nb", 5)
print "[${lines}]"
let wide = tui.left_pad("日本", 4)
print "[${wide}]"
