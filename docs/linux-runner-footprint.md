# Linux qualification runner footprint (BPOZ-329)

Baseline: `7abd9d1b394a548e29559d563f3f44bd406c757c`. This is a bounded scheduling trial, not a reduction in coverage or a completed owned-runner migration. CI retains the exact 19 native Linux matrix jobs, all profile commands, both architectures, the separate ZXSH suite, and the required evidence aggregation. Set `linux.strategy.max-parallel: 10` to limit this matrix to ten concurrently running jobs per workflow; other jobs and other workflows are not capped by it.

## Observed baseline

Seven successful, fully executed main push runs (22/22 jobs each) from Dec 26–28 UTC. From GitHub's workflow-job API: `runner-min` is sum of actual native matrix execution seconds / 60, not a billing figure; queue is job creation→start (nearest-rank); fanout span is common `changes` completion→last matrix completion; peak counts half-open `[start,end)` intervals. Counts exclude the ZXSH and evidence jobs.

| Run | Matrix runner-min | Peak | Queue p50/p90/max (s) | Fanout span (s) | Max job (s) |
|---|---:|---:|---:|---:|---:|
| [52219473847](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52219473847) | 99.0 | 11 | 268/410/470 | 831 | 506 |
| [52156847154](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52156847154) | 131.0 | 11 | 371/557/577 | 1539 | 1160 |
| [52068956416](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52068956416) | 96.9 | 6 | 917/1520/1794 | 2073 | 482 |
| [52054535209](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52054535209) | 92.9 | 11 | 110/562/593 | 926 | 404 |
| [52050320633](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52050320633) | 92.6 | 7 | 730/1254/1319 | 1637 | 426 |
| [52044728283](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52044728283) | 94.9 | 6 | 1597/2340/2494 | 2739 | 391 |
| [52024251116](https://github.com/joshuarli/big-pile-of-zig/actions/runs/52024251116) | 90.0 | 7 | 999/1554/1853 | 2046 | 512 |

The prior ticket receipt identifies the 1,160s ARM64 M1 job in run 52156847154 as an 879s checkout stall, not general qualification compute. Do not discard it when reporting outliers; compare checkout and actual qualification separately.

Sampled contemporaneous jobs: window 2026-12-27 02:34:08Z (BPOZ run 52044728283 changes complete) to 03:22:57Z. Count only jobs created during the window with an actual hosted Ubuntu runner and terminal timestamps. This purposive sample is not account-level telemetry or a complete fleet inventory; the personal and organization repositories need not share a runner pool. It shows same-owner consumer delay worth measuring, not that BPOZ caused it.

| Consumer | Jobs | Queue p50/p90/max (s) |
|---|---:|---:|
| joshuarli/ctrs | 23 | 210/621/865 |
| joshuarli/crabc | 9 | 398/845/845 |
| laputa-systems/xsh | 42 | 5/8/20 |
| laputa-systems/buildlib | 1 | 7/7/7 |

## Scheduling counterfactual (not measured CI)

Using those exact 19 observed durations, assign each job to the first least-loaded of N identical available slots at time zero. Report API response order and longest-duration-first order respectively. This models neither GitHub's queue nor architecture capacity, cache contention, arrival order, coordination overhead, or cross-workflow load; the latter ordering is merely a comparison, not a proposed scheduler. Runner-minutes stay unchanged in this model.

| Run | 6 slots (s) | 8 slots (s) | 10 slots (s) | 12 slots (s) |
|---|---:|---:|---:|---:|
| 52219473847 | 1114/1122 | 866/849 | 737/686 | 721/570 |
| 52156847154 | 1458/1421 | 1160/1160 | 1160/1160 | 1160/1160 |
| 52068956416 | 1160/1120 | 887/847 | 763/632 | 685/549 |
| 52054535209 | 1068/1103 | 860/839 | 652/585 | 620/556 |
| 52050320633 | 1071/1078 | 868/803 | 686/631 | 652/535 |
| 52044728283 | 1086/1108 | 899/855 | 689/603 | 643/574 |
| 52024251116 | 1007/1015 | 877/758 | 663/585 | 659/523 |

Ten is the initial trial, not a proven optimum: the cap is below the highest observed ordinary peak of 11 while API-order simulated ordinary fanout is 652–763s, versus observed 831–2,739s with queueing. A cap cannot itself reduce identical job durations and cannot promise improved latency. Earlier quiet full run 51989336601 completed in 11.9 min (ticket #174); do not trade this away for a misleading utilization metric.

## Acceptance and stop conditions

1. Observe the next three naturally triggered full code-change runs, without artificial dispatches or extra qualification jobs. Each must retain exactly the 19 native jobs and required logical profiles for AMD64 and ARM64, green required evidence checks and ZXSH, exact revision/compiler identity, no unavailable or emulated substitution, and both legacy and structured receipts when enabled. A failing source gate is not exempted by this trial.
2. For each, retain the same timestamps and checkout/qualification-step durations, common `changes` completion→matrix job start (cap can delay job creation), actual started→completed runner minutes, maximum job duration, matrix peak, and workflow creation→last required check completion. Compare other same-owner Ubuntu CTRS/Crabc jobs created in corresponding windows where available. Report their queue p50/p90/max, not a causal savings estimate. A lack of overlap or only one quiet/busy sample is incomplete evidence.
3. All three must be full green and show the cap actually applied. Preserve the quiet reference: compare a trial run with low observed peer queueing (median ≤60 s where peers are present) and no checkout stall >120 s against prior 11.9-min quiet workflow; ≤14.9 min is the provisional wall-time ceiling. If no quiet run among the three, keep BPOZ-329 open until one arrives. If quiet latency exceeds the ceiling without an independently evidenced external stall, or coverage is weakened, revert/adjust the cap; if unrelated-consumer queueing does not improve under comparable contention, keep the ticket open rather than claiming fleet throughput improvement. Do not report less runner cost solely from a cap. Require an actual improvement in comparable fleet-facing queue measurements or further controlled evidence before closing the optimization ticket.
4. For owned capacity, Smolrunners is the existing GitHub-compatible path; the first native AMD64 pilot on Threadripper should run an unchanged qualification job including privileged Docker, NET_ADMIN/SYS_ADMIN and inner isolation checks, prove exact artifact/receipt parity, and compare native timing/resource ceilings under an operator-approved spare slot. Do not route any mandatory native ARM64 job there. The Niceforge roadmap's live authorization and native ARM64 advertisement gates remain in force. No new service or deployment follows from this trial.

## Raw fixture

Source: `GET /repos/joshuarli/big-pile-of-zig/actions/runs/{run}/jobs?per_page=100`, stored order. Each row is run id, job id, native matrix suffix (without `linux-`), created/start/completed seconds relative to the run's `changes` completion, whose UTC timestamp precedes that run's rows. A reader can reconstruct the exact UTC times, durations, queue and simulated lists from these integer offsets; no credentials or private runner metadata are needed.

```tsv
# 52219473847	2026-12-28T03:48:10Z
52219473847	161481854267	arm64-offline-checkout	0	287	641
52219473847	161481854271	arm64-m4	0	29	242
52219473847	161481854279	amd64-tests-system	0	8	305
52219473847	161481854285	amd64-m3	0	371	619
52219473847	161481854288	amd64-offline-checkout	0	410	831
52219473847	161481854289	arm64-offline-relocated	0	66	388
52219473847	161481854290	amd64-m2	0	322	828
52219473847	161481854302	amd64-m4	0	395	718
52219473847	161481854311	arm64-tests-network	1	269	533
52219473847	161481854312	arm64-tests-system	1	63	316
52219473847	161481854319	amd64-tests-compress-network	1	49	404
52219473847	161481854320	amd64-m1	1	8	268
52219473847	161481854322	amd64-isolation-m0	1	340	609
52219473847	161481854323	amd64-offline-relocated	1	151	624
52219473847	161481854328	arm64-m1	1	166	464
52219473847	161481854332	arm64-m2	1	19	283
52219473847	161481854340	arm64-isolation-m0	1	272	550
52219473847	161481854365	arm64-tests-compress	1	471	728
52219473847	161481854379	arm64-m3	1	405	689
# 52156847154	2026-12-27T19:04:36Z
52156847154	161280488757	amd64-tests-system	0	6	409
52156847154	161280488759	amd64-tests-compress-network	0	22	383
52156847154	161280488771	amd64-isolation-m0	0	8	443
52156847154	161280488781	amd64-offline-checkout	0	7	603
52156847154	161280488794	arm64-m1	0	379	1539
52156847154	161280488806	amd64-m3	0	6	378
52156847154	161280488810	arm64-m3	0	154	540
52156847154	161280488812	arm64-tests-system	0	428	787
52156847154	161280488837	arm64-offline-relocated	0	25	464
52156847154	161280488842	arm64-m2	0	371	732
52156847154	161280488847	amd64-m1	0	522	785
52156847154	161280488850	amd64-m2	0	7	559
52156847154	161280488854	amd64-offline-relocated	0	7	466
52156847154	161280488855	arm64-tests-compress	0	461	723
52156847154	161280488865	arm64-tests-network	0	498	804
52156847154	161280488876	amd64-m4	0	521	808
52156847154	161280488890	arm64-offline-checkout	0	546	807
52156847154	161280488929	arm64-m4	0	557	869
52156847154	161280488980	arm64-isolation-m0	0	577	861
# 52068956416	2026-12-27T06:30:53Z
52068956416	160999857787	amd64-isolation-m0	0	917	1187
52068956416	160999857792	arm64-offline-checkout	0	531	910
52068956416	160999857800	amd64-m4	0	63	388
52068956416	160999857815	arm64-m2	0	1307	1549
52068956416	160999857820	amd64-offline-checkout	0	1204	1638
52068956416	160999857821	arm64-tests-compress	0	36	368
52068956416	160999857822	arm64-offline-relocated	0	81	460
52068956416	160999857826	amd64-tests-system	0	1794	2073
52068956416	160999857833	amd64-m1	0	905	1131
52068956416	160999857837	arm64-tests-system	0	751	1052
52068956416	160999857840	amd64-m3	0	587	811
52068956416	160999857844	amd64-m2	0	1348	1830
52068956416	160999857863	arm64-m4	0	33	260
52068956416	160999857868	arm64-tests-network	0	1315	1634
52068956416	160999857875	arm64-m1	0	1041	1239
52068956416	160999857903	arm64-isolation-m0	0	921	1186
52068956416	160999857914	amd64-tests-compress-network	0	1363	1605
52068956416	160999857947	amd64-offline-relocated	0	1520	1904
52068956416	160999857954	arm64-m3	0	36	340
# 52054535209	2026-12-27T04:06:23Z
52054535209	160953207045	amd64-m1	0	374	590
52054535209	160953207051	amd64-isolation-m0	0	96	377
52054535209	160953207073	amd64-m2	0	106	452
52054535209	160953207074	arm64-m1	0	5	288
52054535209	160953207087	arm64-m3	0	5	309
52054535209	160953207088	amd64-offline-checkout	0	423	827
52054535209	160953207089	amd64-tests-compress-network	0	115	445
52054535209	160953207090	amd64-m4	0	593	926
52054535209	160953207091	amd64-m3	0	101	351
52054535209	160953207096	arm64-isolation-m0	0	388	661
52054535209	160953207108	arm64-offline-checkout	0	14	328
52054535209	160953207118	amd64-offline-relocated	0	61	414
52054535209	160953207137	arm64-tests-network	0	334	586
52054535209	160953207140	arm64-m4	0	381	597
52054535209	160953207146	arm64-offline-relocated	0	63	369
52054535209	160953207153	arm64-tests-system	0	7	288
52054535209	160953207164	arm64-m2	0	562	818
52054535209	160953207176	arm64-tests-compress	0	355	625
52054535209	160953207187	amd64-tests-system	0	110	416
# 52050320633	2026-12-27T03:29:32Z
52050320633	160941155293	amd64-m3	0	1138	1350
52050320633	160941155295	amd64-m4	0	1100	1358
52050320633	160941155309	amd64-tests-compress-network	0	817	1043
52050320633	160941155310	amd64-isolation-m0	0	1094	1319
52050320633	160941155315	arm64-isolation-m0	0	745	1005
52050320633	160941155318	arm64-m1	0	7	284
52050320633	160941155319	arm64-m3	0	421	724
52050320633	160941155326	amd64-m1	0	140	366
52050320633	160941155328	amd64-offline-relocated	0	569	988
52050320633	160941155329	amd64-tests-system	0	678	895
52050320633	160941155332	amd64-m2	0	685	1090
52050320633	160941155343	arm64-m4	0	29	347
52050320633	160941155352	amd64-offline-checkout	0	730	1133
52050320633	160941155353	arm64-offline-relocated	0	584	911
52050320633	160941155355	arm64-tests-compress	0	1319	1637
52050320633	160941155364	arm64-tests-system	0	1107	1337
52050320633	160941155367	arm64-offline-checkout	0	130	556
52050320633	160941155370	arm64-m2	0	1094	1334
52050320633	160941155388	arm64-tests-network	0	1254	1519
# 52044728283	2026-12-27T02:34:08Z
52044728283	160922634071	amd64-tests-system	0	1597	1837
52044728283	160922634086	amd64-tests-compress-network	0	205	511
52044728283	160922634096	amd64-m3	0	1430	1663
52044728283	160922634098	arm64-m2	0	2494	2739
52044728283	160922634102	amd64-m2	0	1689	2053
52044728283	160922634105	arm64-isolation-m0	0	1907	2204
52044728283	160922634107	arm64-offline-checkout	0	659	1050
52044728283	160922634119	amd64-m1	0	1877	2134
52044728283	160922634133	arm64-m3	0	1973	2178
52044728283	160922634134	arm64-m4	0	1011	1335
52044728283	160922634141	arm64-m1	0	633	941
52044728283	160922634143	amd64-offline-relocated	0	1598	1984
52044728283	160922634155	amd64-m4	0	1430	1720
52044728283	160922634170	amd64-isolation-m0	0	2340	2594
52044728283	160922634186	arm64-tests-compress	0	131	453
52044728283	160922634193	arm64-tests-network	0	1300	1584
52044728283	160922634200	amd64-offline-checkout	0	1900	2219
52044728283	160922634223	arm64-tests-system	0	1988	2334
52044728283	160922634227	arm64-offline-relocated	0	1301	1626
# 52024251116	2026-12-26T23:23:44Z
52024251116	160856049208	amd64-m3	0	71	329
52024251116	160856049213	amd64-m1	0	808	1022
52024251116	160856049229	amd64-isolation-m0	0	766	997
52024251116	160856049270	arm64-m1	0	779	1062
52024251116	160856049273	amd64-m2	0	440	952
52024251116	160856049274	arm64-isolation-m0	0	455	716
52024251116	160856049283	amd64-tests-system	0	999	1183
52024251116	160856049288	amd64-offline-relocated	0	1067	1329
52024251116	160856049290	arm64-offline-checkout	0	706	1054
52024251116	160856049294	arm64-m2	0	1192	1454
52024251116	160856049308	arm64-m3	0	719	994
52024251116	160856049314	arm64-m4	0	1554	1767
52024251116	160856049323	amd64-offline-checkout	0	1250	1550
52024251116	160856049349	amd64-m4	0	993	1272
52024251116	160856049386	arm64-tests-compress	0	1058	1320
52024251116	160856049389	arm64-tests-system	0	1035	1356
52024251116	160856049394	amd64-tests-compress-network	0	1336	1737
52024251116	160856049408	arm64-offline-relocated	0	1058	1400
52024251116	160856049439	arm64-tests-network	0	1853	2046
```

Peer fixture: UTC origin `2026-12-27T02:34:08Z`; include sampled hosted Ubuntu jobs whose creation precedes window end and whose completion follows window start. Columns: repo, run id, job id, runner label, created/start/end offsets, conclusion, job name. Filter `0 <= created < 2929` for the peer queue table above. These are selected runs, not a complete account census.

```tsv
joshuarli/ctrs	52043425835	160919667736	ubuntu-26.04	-519	-46	41	success	ARM64 qualification (environment compatibility)
joshuarli/ctrs	52043472799	160922229309	ubuntu-26.04	-70	211	305	success	ARM64 qualification (platform)
joshuarli/ctrs	52043472799	160922229351	ubuntu-26.04	-70	296	394	success	ARM64 qualification (lifecycle)
joshuarli/ctrs	52043472799	160922229368	ubuntu-26.04	-70	418	506	success	ARM64 qualification (identity)
joshuarli/ctrs	52043472799	160922229446	ubuntu-26.04	-70	411	492	success	ARM64 qualification (environment compatibility)
joshuarli/ctrs	52045969056	160925522846	ubuntu-26.04	513	641	646	success	changes
joshuarli/ctrs	52045969056	160926243570	ubuntu-26.04	646	1039	1234	success	ARM64 qualification build (native AMD64)
joshuarli/ctrs	52045969056	160926243611	ubuntu-26.04-arm	646	744	987	success	Test (Linux ARM64 musl)
joshuarli/ctrs	52045969056	160926243612	ubuntu-26.04	646	1103	1273	success	ARM64 qualification (cross-arm64)
joshuarli/ctrs	52045969056	160926243613	ubuntu-26.04	646	1115	1331	success	ARM64 qualification (cross-amd64)
joshuarli/ctrs	52045969056	160926243618	ubuntu-26.04	646	856	1090	success	Test (Linux x86_64 musl)
joshuarli/ctrs	52045969056	160926243643	ubuntu-26.04	646	817	850	success	Benchmark harness (offline)
joshuarli/ctrs	52045969056	160929451324	ubuntu-26.04	1234	1360	1446	success	ARM64 qualification (environment compatibility)
joshuarli/ctrs	52045969056	160929451340	ubuntu-26.04	1234	1537	1627	success	ARM64 qualification (platform)
joshuarli/ctrs	52045969056	160929451348	ubuntu-26.04	1234	1292	1388	success	ARM64 qualification (lifecycle)
joshuarli/ctrs	52045969056	160929451388	ubuntu-26.04	1234	1341	1450	success	ARM64 qualification (identity)
joshuarli/ctrs	52045969056	160931554996	ubuntu-26.04	1627	1820	1825	success	CI evidence
joshuarli/ctrs	52048352588	160933199609	ubuntu-26.04	1916	1960	1969	success	changes
joshuarli/ctrs	52048352588	160933497032	ubuntu-26.04	1969	2161	2348	success	ARM64 qualification build (native AMD64)
joshuarli/ctrs	52048352588	160933497057	ubuntu-26.04	1969	1998	2180	success	ARM64 qualification (cross-arm64)
joshuarli/ctrs	52048352588	160933497096	ubuntu-26.04	1969	2191	2383	success	Test (Linux x86_64 musl)
joshuarli/ctrs	52048352588	160933497121	ubuntu-26.04	1969	2239	2274	success	Benchmark harness (offline)
joshuarli/ctrs	52048352588	160933497152	ubuntu-26.04-arm	1969	2139	2374	success	Test (Linux ARM64 musl)
joshuarli/ctrs	52048352588	160933497352	ubuntu-26.04	1969	2497	2725	success	ARM64 qualification (cross-amd64)
joshuarli/ctrs	52048352588	160935653860	ubuntu-26.04	2348	2955	3045	success	ARM64 qualification (environment compatibility)
joshuarli/ctrs	52048352588	160935653902	ubuntu-26.04	2348	2969	3082	success	ARM64 qualification (identity)
joshuarli/ctrs	52048352588	160935653934	ubuntu-26.04	2348	3213	3308	success	ARM64 qualification (platform)
joshuarli/ctrs	52048352588	160935653981	ubuntu-26.04	2348	3046	3134	success	ARM64 qualification (lifecycle)
joshuarli/crabc	52048815909	160936221721	ubuntu-26.04	2450	2985	3567	success	harness tests
joshuarli/crabc	52048815909	160936222013	ubuntu-26.04	2450	3124	3230	success	standalone libc checks
joshuarli/crabc	52048815909	160936222066	ubuntu-26.04	2450	3295	3522	success	test
joshuarli/crabc	52049128862	160935733030	ubuntu-26.04	2362	2387	2497	success	standalone libc checks
joshuarli/crabc	52049128862	160935733303	ubuntu-26.04	2362	2544	2736	success	test
joshuarli/crabc	52049128862	160935733383	ubuntu-26.04	2362	2760	3346	success	harness tests
joshuarli/crabc	52050036997	160938652798	ubuntu-26.04	2875	3221	3988	cancelled	harness tests
joshuarli/crabc	52050036997	160938653023	ubuntu-26.04	2875	3235	3472	success	test
joshuarli/crabc	52050036997	160938653106	ubuntu-26.04	2875	3662	3745	failure	standalone libc checks
laputa-systems/xsh	52045849043	160925126484	ubuntu-26.04	443	463	472	success	Map the changed paths to job groups
laputa-systems/xsh	52045849043	160925291238	ubuntu-26.04-arm	472	477	586	success	Build the Linux test products (lib)
laputa-systems/xsh	52045849043	160925291287	ubuntu-26.04-arm	472	477	1319	success	Build and audit the Lean formal project
laputa-systems/xsh	52045849043	160925291346	ubuntu-26.04-arm	472	477	691	success	Build the Linux test products (xsh)
laputa-systems/xsh	52045849043	160926494615	ubuntu-26.04-arm	691	696	709	success	Check the Rust lexer and grammar against the Lean definitions
laputa-systems/xsh	52045849043	160926494625	ubuntu-26.04-arm	691	696	995	success	Test shard native 3/3
laputa-systems/xsh	52045849043	160926494645	ubuntu-26.04-arm	691	696	981	success	Test shard native 1/3
laputa-systems/xsh	52045849043	160926494650	ubuntu-26.04-arm	691	696	1104	success	Test shard rust 1/3
laputa-systems/xsh	52045849043	160926494655	ubuntu-26.04-arm	691	696	1007	success	Test shard rust 3/3
laputa-systems/xsh	52045849043	160926494677	ubuntu-26.04-arm	691	696	1127	success	Test shard native 2/3
laputa-systems/xsh	52045849043	160926494715	ubuntu-26.04-arm	691	696	1072	success	Test shard rust 2/3
laputa-systems/xsh	52045849043	160928894464	ubuntu-26.04	1127	1137	1150	success	Test on Ubuntu (native)
laputa-systems/xsh	52045849043	160928894521	ubuntu-26.04	1127	1135	1149	success	Test on Ubuntu (rust)
laputa-systems/xsh	52047411812	160930201509	ubuntu-26.04	1377	1384	1393	success	Find a passing pull request run of this tree
laputa-systems/xsh	52047411812	160930207775	ubuntu-26.04	1378	1386	1396	success	Map the changed paths to job groups
laputa-systems/xsh	52047411812	160930302902	ubuntu-26.04-arm	1396	1401	1513	success	Build the Linux test products (lib)
laputa-systems/xsh	52047411812	160930302922	ubuntu-26.04-arm	1396	1401	1921	success	Build and audit the Lean formal project
laputa-systems/xsh	52047411812	160930302941	ubuntu-26.04-arm	1396	1401	1694	success	Build the Linux test products (xsh)
laputa-systems/xsh	52047411812	160931933659	ubuntu-26.04-arm	1694	1699	1710	success	Check the Rust lexer and grammar against the Lean definitions
laputa-systems/xsh	52047411812	160931933695	ubuntu-26.04-arm	1694	1699	2070	success	Test shard native 3/3
laputa-systems/xsh	52047411812	160931933703	ubuntu-26.04-arm	1694	1699	2071	success	Test shard rust 2/3
laputa-systems/xsh	52047411812	160931933733	ubuntu-26.04-arm	1694	1700	2081	success	Test shard rust 1/3
laputa-systems/xsh	52047411812	160931933743	ubuntu-26.04-arm	1694	1699	2092	success	Test shard native 2/3
laputa-systems/xsh	52047411812	160931933756	ubuntu-26.04-arm	1694	1699	2099	success	Test shard native 1/3
laputa-systems/xsh	52047411812	160931933771	ubuntu-26.04-arm	1694	1699	1970	success	Test shard rust 3/3
laputa-systems/xsh	52047411812	160934244851	ubuntu-26.04	2100	2106	2120	success	Test on Ubuntu (rust)
laputa-systems/xsh	52047411812	160934244910	ubuntu-26.04	2100	2107	2118	success	Test on Ubuntu (native)
laputa-systems/xsh	52049023002	160935380068	ubuntu-26.04	2299	2306	2313	success	Map the changed paths to job groups
laputa-systems/xsh	52049023002	160935460274	ubuntu-26.04-arm	2314	2318	2415	success	Build the Linux test products (lib)
laputa-systems/xsh	52049023002	160935460297	ubuntu-26.04-arm	2314	2318	2537	success	Build the Linux test products (xsh)
laputa-systems/xsh	52049023002	160935460307	ubuntu-26.04-arm	2314	2319	2344	success	Build and audit the Lean formal project
laputa-systems/xsh	52049023002	160936742897	ubuntu-26.04-arm	2537	2542	2785	success	Check the Rust lexer and grammar against the Lean definitions
laputa-systems/xsh	52049023002	160936742934	ubuntu-26.04-arm	2537	2542	2901	success	Test shard native 1/3
laputa-systems/xsh	52049023002	160936742953	ubuntu-26.04-arm	2537	2542	2887	success	Test shard rust 2/3
laputa-systems/xsh	52049023002	160936742984	ubuntu-26.04-arm	2537	2553	2943	success	Test shard native 2/3
laputa-systems/xsh	52049023002	160936742988	ubuntu-26.04-arm	2537	2542	2976	success	Test shard native 3/3
laputa-systems/xsh	52049023002	160936742993	ubuntu-26.04-arm	2537	2542	2835	success	Test shard rust 3/3
laputa-systems/xsh	52049023002	160936743004	ubuntu-26.04-arm	2537	2542	2921	success	Test shard rust 1/3
laputa-systems/xsh	52049702991	160937584428	ubuntu-26.04	2687	2694	2701	success	Map the changed paths to job groups
laputa-systems/xsh	52049702991	160937668260	ubuntu-26.04-arm	2702	2707	3172	success	Build the Linux test products (xsh)
laputa-systems/xsh	52049702991	160937668314	ubuntu-26.04-arm	2702	2707	2733	success	Build and audit the Lean formal project
laputa-systems/xsh	52049702991	160937668318	ubuntu-26.04-arm	2702	2706	3032	success	Build the Linux test products (lib)
laputa-systems/buildlib	52048155218	160932576646	ubuntu-26.04	1807	1814	2458	success	compare with ZXSH (never blocks)
```
