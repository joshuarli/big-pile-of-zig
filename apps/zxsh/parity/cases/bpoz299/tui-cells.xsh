for label in ["日本", "e\u{301}", "\u{301}", "·", "👩‍🔬", "👍🏾", "🇯🇵", "🇯", "1️⃣", "☀️", "⛵︎", "‘\u{fe01}", "\u{17d8}", "a\u{1b}\r\nb\u{202e}c\u{2028}d"] {
  print (tui.safe_single_line(text: label)) "|" (tui.cell_width(label))
  print (tui.cell_clip(label, 1)) "|" (tui.cell_clip(label, 2))
}
print (tui.cell_slice("a界b", start: 2, width: 2)) "|"
print (tui.cell_slice("👩‍🔬x", 1, 2)) "|"
print (tui.cell_slice("a界b", -1, 2)) "|"
print (tui.cell_slice("a界b", 0, -1)) "|"
print (tui.cell_left_pad("界", 3)) "|" (tui.cell_right_pad("界", 3)) "|"
