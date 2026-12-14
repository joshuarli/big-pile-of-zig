pure plain(item: Int) -> Result[Int] {
  if item == 2 { Err("plain two") } else { item }
}
let outcome = try { [1, 2, 3] |> par-map(jobs: 2) { |item| plain(item)? } }
if let Err(e) = outcome { print $e.message } else { print "ok" }
