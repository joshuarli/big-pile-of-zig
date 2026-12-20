## Summary

Shard native Linux qualification across native amd64 and arm64 runners, cache the qualification image by exact owned inputs, bake the owned Python interpreter into that image, fold `make lint` into the arm64 M3 shard with a warmable compiler cache, and add a downstream evidence gate that proves the shard union still runs every required profile and test lane exactly once.

The fanout now needs **19 concurrent shard slots**, not 20: on amd64 the network test lane shares the isolation/M0 runner. That lane combination was the cheapest compatible measured pair. Coverage is still validated as the exact profile and lane union; shard count is deliberately not the coverage contract.

## Why

The monolithic Linux arm64 job was the time-to-green bottleneck. The goal is a required critical-path CI job under 8 minutes without dropping qualification coverage or hiding the runner-minute cost.

## Provider measurements

Baseline, push to `main` at `9500567bad89ef0bd7c32a509158a2a019a3fd9f`:

- CI run `50210377373`: wall **2,836 s**; critical `linux-arm64` job **2,831 s** (`Native Linux qualification` about 2,803 s); Linux job time **74.87 runner-minutes**.
- Lint run `50210377450`: **154 s**, for **77.43 runner-minutes** total.
- This baseline is a push to `main`, while the candidate measurements below are PR runs/reruns, so the comparison is close but not perfectly same-scenario.

Final head `5aa26f255b2527d1883c8df6ee51cd52ad029021`, tested merge revision `9983027fb656d2964e8fa0b00322cc52eb9171d4`, run `50244403172`:

| Attempt | Conditions | Wall to `linux-evidence` | Slowest shard job | Runner minutes | Result |
| --- | --- | ---: | ---: | ---: | --- |
| 1 | warm caches, overlapped a large `joshuarli/kache` run | **640 s** | **441 s** (`linux-amd64-offline-checkout`) | **96.08** | success |
| 2 | warm caches, quiet window, manual rerun started 2026-12-18T07:12:25Z | **417 s** | **383 s** (`linux-amd64-isolation-m0-tests-network`) | **88.77** | success |

Attempt 2 is the clean measurement. Every one of the 19 shard jobs started within **3–9 s** of the rerun trigger. The critical shard finished **391 s** after the trigger; downstream evidence added **26 s**. Its native qualification step was **368 s**. `linux-evidence` itself took **19 s**. Queueing across shard jobs was min/median/max **3/7/9 s**. Thus both targets were met in this measured run: critical job **383 s < 480 s** and trigger-to-green wall **417 s < 480 s**.

Attempt 1 is retained separately rather than averaged: external kache work left shard queueing at min/median/max **7/127/347 s**, producing the 640 s wall despite successful coverage. It demonstrates the remaining hosted-concurrency externality; it is not comparable to the quiet run.

Warm lint cache evidence is consistent across the final and prior measurements: `make lint` is about **20–21 s** warm versus **144 s** cold. The exact final-run lint step was **21 s**. Qualification-image cache restore/load were exact-key hits and only a few seconds per shard.

## Coverage and failure-path evidence

Attempt 2 downloaded exactly **9 amd64** and **10 arm64** shard artifacts. The evidence job printed:

- `check-sharded-record: 9 shards passed with every required profile and test lane exactly once` for amd64;
- `check-sharded-record: 10 shards passed with every required profile and test lane exactly once` for arm64.

The validator requires native successful shard records at tested merge revision `9983027fb656d2964e8fa0b00322cc52eb9171d4`, compiler 0.17.1, the exact required profile union without duplicates, and every required module unit lane plus `test-component`, `test-xsh-contract`, and `fuzz-http` exactly once with nested test execution. Combined evidence artifact: `qualification-linux-9983027fb656d2964e8fa0b00322cc52eb9171d4`, artifact ID `17204935604`.

The evidence job also runs positive and negative validator fixtures. Duplicate module coverage, missing module coverage, a missing fixed lane, an empty lane with no nested test execution, a duplicated profile, a missing profile shard, wrong-architecture evidence, and test-lane evidence packed into a combined shard are all exercised. Shards upload evidence with `if: always()`, and `linux-evidence` also runs with `if: always()`, so a failed or missing shard cannot silently produce a green aggregate. An earlier sharded run (`50222336884`) did fail overall when a child shard failed; no intentional failing commit was rerun on the final head, so the final-shape failure proof is the fixture suite plus that workflow structure.

## Cost and caveats

Runner minutes increased while wall time fell: final-layout attempts cost **88.77–96.08 runner-minutes** versus **77.43** for the baseline CI plus lint measurement, roughly **+14% to +24%**. Only one or two real attempts are available for each layout, so treat the exact percentage as noisy; the direction and approximate cost are clear. This is the price of parallel qualification and duplicated per-shard setup/compilation. It is reported rather than hidden.

A fresh local four-CPU probe of consolidating all logical test lanes into one shard had not completed after 6.5 minutes and was stopped. That direction was rejected: it would add architecture-specific complexity and risk the arm64 critical path for only a small additional reduction in slot count. No code from that probe is retained.

The peak fanout is now 19 shard jobs, leaving one GitHub Free hosted slot for other account work. A larger fleet storm can still queue shards and push strict wall time over 8 minutes; no in-repository shard layout can create hosted capacity. The clean measurement records external inputs explicitly instead of claiming immunity to that externality. The fleet p90 also cannot be established from one clean run; this PR proves the optimized shape and measured budget, while repeated default-branch evidence after merge is the p90 source.

Cold qualification-image cache runs remain a separate scenario and are not averaged into the warm-cache result. Alpine package repository contents are external and not represented in the exact image-cache key; shard logs record the loaded image ID. Evidence artifact overwrite is deliberate so same-SHA reruns can replace prior artifacts; run/attempt and artifact IDs are reported separately.

GitHub branch protection for `main` still has **no required checks**. The measurement policy treats `linux-evidence` as the required final gate and requires every shard job to succeed; enabling provider enforcement is a separate owner action.

## Verification

- Final CI run `50244403172`, attempts 1 and 2: success; all 19 shards and `linux-evidence` succeeded in both attempts.
- `ci-campaign` receipts and normalized evidence were collected for attempt 2: `wall_s=417`, `complete_run=true`, `results_known=true`, `acceptable=true`, `completions_known=true`, and `work_executed=true`.
- `workflow-lint --profile=strict -- .github/workflows/ci.yml`: exit 0.
- `gh actions-lock --verify-local --fail-on-warning` and `gh actions-lock --verify`: exit 0.
- `python3 tests/gates/linux/test_check_sharded_record.py`: positive, duplicate, missing, empty-lane, incomplete, wrong-architecture, and combined-shard fixtures behaved as required.
- `python3 tests/gates/linux/test_qualification_image.py`: complete saves install atomically, loads work, and failed saves leave no tar.
- `shellcheck --shell=sh --enable=check-extra-masked-returns` over the touched shell scripts: exit 0.
