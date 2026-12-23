# Bots alone (python tools/heist/drive.py botrun)

Bots in every role, the first player only watching (`client/watch.lua`), difficulty normal, at most 25 minutes a run.
"Longest still": the longest a bot stood within 20 m on one intent other than work it stands for; 60 s or more is called stuck.
Journals (every log line with its time) in `botrun/` (gitignored).

| Mission | Run | Result | Minutes | Bot deaths | Longest still (s) | Script errors | Notes |
|---|---|---|---|---|---|---|---|
| Fleeca Job - Scope Out | 1 | passed | 12.7 | 0 | 63 | 0 | reason: every rule done; stuck 63 s: Crew 1 (park) at [684, -1017, 34], rules {"0": 8}, held {"1": {"i": 0, "kind": "peds", "by": -2, "pos": {"1": 698.3, "2": -1010.1, "3": 32.8}}} |
| Fleeca Job - Scope Out | 2 | passed | 13.5 | 0 | 92 | 0 | reason: every rule done; stuck 92 s: Crew 2 (ride) at [-3004, 257, 16], rules {"0": 3}, held {"1": {"i": 0, "kind": "peds", "by": -1, "pos": {"1": -3004.0, "2": 257.2, "3": 16.4}}} |
| Fleeca Job - Scope Out | 3 | passed | 11.4 | 0 | 85 | 0 | reason: every rule done; stuck 85 s: Crew 2 (park) at [683, -1020, 34], rules {"0": 8}, held {"1": {"i": 0, "kind": "peds", "by": -1, "pos": {"1": 694.3, "2": -1015.8, "3": 33.4}}} |
| Fleeca Job - Kuruma | 1 | passed | 4.2 | 0 | 21 | 0 | reason: every rule done |
| Fleeca Job - Kuruma | 2 | passed | 4.5 | 0 | 35 | 0 | reason: every rule done |
| Fleeca Job - Kuruma | 3 | passed | 3.8 | 0 | 21 | 0 | reason: every rule done |
| The Fleeca Job | 1 | passed | 9.5 | 0 | 35 | 0 | reason: every rule done |
| The Fleeca Job | 2 | passed | 9.9 | 0 | 28 | 0 | reason: every rule done |
| The Fleeca Job | 3 | passed | 9.5 | 0 | 35 | 0 | reason: every rule done |

9 of 9 passed.
