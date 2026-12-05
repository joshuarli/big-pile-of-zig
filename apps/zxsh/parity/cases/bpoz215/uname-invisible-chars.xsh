let invisible = rx"[^\x20-\x7e☀-♮🌀-🏺]"
print invisible.replace("Darwin ☀ 🌀\tGNU/Linux é", with: "?")
print invisible.matches("Darwin ☀ 🌀 GNU/Linux")
print invisible.matches("Darwin\tGNU/Linux")
print invisible.matches("Darwin é")
