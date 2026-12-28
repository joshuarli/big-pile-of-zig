test workers_use_their_own_mock { |ctx|
    let answers = [1, 2, 3, 4] |> par-map(jobs: 4) { |n|
        # One address each: XSH since 2e9bf999c shares the mocks of a test between its workers.
        let url = f"http://127.0.0.1:1/{n}"
        let response: NetResponse = {status: 200 + n, reason: "mocked", bytes: 0, headers: [], url: url, effective_url: url, redirect_count: 0, body: b"", truncated: false}
        test.mock(ctx, "net.start", {url: url}, Ok(response), times: 1)
        let transfer = net.start({method: "GET", url: url})?
        transfer.wait()?.status
    }
    assert answers == [201, 202, 203, 204]
}
