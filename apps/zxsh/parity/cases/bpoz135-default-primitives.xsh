pure delay(value = 30s) -> Duration { value }
pure label(value = "ok") -> Str { value }
pure enabled(value = true) -> Bool { value }
pure path(value = Path("config")) -> Path { value }
print ${delay() == 30s} ${label()} ${enabled()} ${path().display()}
