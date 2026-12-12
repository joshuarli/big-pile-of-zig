for v in ["a\0b", "a\u{1}b", "a\u{7f}b", "x\ny\n", "\n", "x\n\n", " x\ny", "x\n y"] { print (json.encode(yaml.encode(v)?)?) }
for v in ["...", "---", "a\u{2028}b", "a\u{2029}b", "\u{85}"] { print (json.encode(yaml.encode(v)?)?) }
