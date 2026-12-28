# BPOZ-329 runner footprint trial

#217 replaced native matrix's possible 19 concurrent jobs with `max-parallel: 10` and retains all 19 shards (9 AMD64, 10 ARM64), 11 profiles and exact 26 test lanes per architecture. Corrected exact PR run 52234235206 succeeded 22/22 including aggregate; independently verified artifact18025862894. That establishes unchanged coverage and hard maximum, not automatically improved fleet cost.

|Run|Native jobs|Observed peak overlapping started jobs|Total native job runner-minutes|p90 job seconds|p90 created-to-start seconds|
|---|---:|---:|---:|---:|---:|
|52227037761 #215 PR|19|14|94.8|421|286|
|52229022952 #215 default|19|11|95.3|415|567|
|52234235206 #217 PR|19|10|99.68|500|422|

Timestamps directly from GitHub job listing (exclude suite/aggregate, use half-open started/completed intervals, nearest-rank p90). First #217 52232360765 red due upload/lint and excluded as production success. Different source revisions, cache and shared fleet demand; no causal cost or throughput improvement inferred. Default 52236084756 and next accepted BPOZ run are follow-up samples.

Concurrent representative fleet snapshot Dec28 05:32–06:09 UTC: XSH 26 workflow runs created, Stuff 3, Buildlib 0. XSH Test 52234848527 sampled six started jobs, p90 assigned wait731s (ARM64 xsh test build); native lex52234848515 three x86 jobs p9050s; Test52235730446 six jobs p90222s; native lex52235730441 p90140s. Stuff ci52235660740 at observation 11 jobs (7 done,1 active,3 queued), started p90 assigned wait521s (AMD64 dynamic-musl), ARM64 dynamic-musl440s. GitHub workflow pending jobs with no job records omitted; snapshot is censored and excludes unobserved repos/runner billing. Queueing remains a material cross-repo issue, especially ARM64, even after the cap. Account-wide runner-minute savings cannot be inferred from BPOZ job durations.

Owned capacity review: Niceforge master86efaf2a06519b5b2e89fc12a131a50c392bf408 roadmap records successful sealed native VM jobs for Buildlib, XSH lint/Rust tests/aarch64 packaging, Stuff, usr and kache on the owned Threadripper platform, plus a 6/6 budgeted workload gate. This is promising but the BPOZ full 19-shard native qualification and its nested container/isolation/peer requirements are not reported as admitted or qualified. Smolrunners' distinct native admission remains disabled pending confinement and its Threadripper extension. No confirmed currently accessible BPOZ-ready Linux x86/ARM capacity in this environment or user authorization to provision paid capacity. Fleet Stuff5260d4eb89d00194a9d0141929f58d8c508bc4b3 roadmap STUF-225 already owns fleet-wide CI ranking and explicitly tracks BPOZ ARM checkout queue. Do not silently switch required native labels to emulation or unqualified owned capacity. Keep cap10 as bounded admission policy; report default/future observations and coordinate any later external runner adoption with fleet owner. No automatic claims of faster fleet CI or lower spend.
