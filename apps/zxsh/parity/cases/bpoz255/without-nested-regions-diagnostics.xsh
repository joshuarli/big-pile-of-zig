proc main() [fs, net, error] {
  without net {
    without fs {
      let _ = p"a".read_text()?
      let _ = net.request({method: "GET", url: "https://example.test/"})?
    }

    let _ = p"b".read_text()?
    let _ = net.request({method: "GET", url: "https://example.test/"})?
  }

  let _ = net.request({method: "GET", url: "https://example.test/"})?
}

proc local_only() [fs, error] {
  without fs {
    let _ = p"a".exists()
    p"c".mkdir()
  }
}
