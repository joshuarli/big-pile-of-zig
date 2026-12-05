const CLASS = rx"^[\x{300}-\x{36F}\x{0000020}\x{1f600}-\x{1f601}]+$"
print ${CLASS.matches("\u{300}\u{36f} 😀😁")}
print ${CLASS.matches("\u{2ff}")}
print ${CLASS.matches("😂")}
print ${rx"[^\x{1f600}]".matches("é")}
print ${rx"[^\x{1f600}]".matches("😀")}
