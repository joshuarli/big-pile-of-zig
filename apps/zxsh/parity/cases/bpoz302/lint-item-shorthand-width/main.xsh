type Hit = {url: Str}
let hits = [Hit(url: "https://example.invalid/item")]
let urls = hits |> map { |hit| hit.url.trim().upper().replace("this string makes the callback longer than forty columns", with: "short") }
print urls.len()
