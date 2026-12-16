# Decision Log

A running record of project decisions: what was decided, what alternatives were considered, and why.

| Date | Decision | Options considered | Why |
| 2026-12-16 | Limit scope to Orange County | All of SoCal; OC + LA County; OC only | OC has SoCal's most popular surf spots and the ones I know personally. A tight scope is finishable in 2 weeks. |
| 2026-12-16 | Focus on Doheny, Bolsa Chica and Blackies, with nearby stations for comparison | Every OC station; only my 3 spots | These are the spots I surf most. Nearby stations add samples and context without losing the personal angle. |
| 2026-12-16 | Use Enterococcus as the only bacteria indicator | Total coliform; fecal coliform; all indicators | Enterococcus is the standard indicator for ocean water. One indicator keeps the "unsafe" definition clear. |
| 2026-12-16 | Use the most recent 5 years of data, extending to 10 if needed | All available years; 10 years; 5 years | Recent data reflects current conditions (El Niño, current infrastructure). Extend if profiling shows too few post-rain samples. |
| 2026-12-16 | A day is "unsafe" if the chance of exceeding the state standard is 25% or higher | 10%; 25%; 50% | 1 in 4 is the risk at which I'd personally skip a session. Too low would skip nearly every post-rain day; 50% is too risky. |
| 2026-12-16 | Define a rain day as at least ~0.1 inch, and also test 0.25" and 0.5" | Any measurable rain; a single fixed threshold | Drizzle likely doesn't create enough runoff to matter. Rain gauges report daily totals, not duration, so "an hour of steady rain" has to become an amount. Testing several levels lets the data show where risk jumps. |
| 2026-12-16 | Analyze historical data; no live forecast | Daily forecast app; historical analysis | The goal is a reliable rule of thumb for surfers, finishable in 2 weeks. A live forecast adds engineering without improving the answer. |
| 2026-12-16 | Build and analyze locally first, then move the pipeline to AWS | Build in AWS from the start | Keeps costs at $0 while experimenting, and the cloud phase becomes moving working code over, not debugging two things at once. |
| 2026-12-16 | Keep raw data out of Git and rebuild it with a download script plus a manifest | Commit the data; manual downloads | The results file is about 1.6 GB, too large for Git. A script plus file hashes makes the project repeatable and records exactly which data version was used. |
