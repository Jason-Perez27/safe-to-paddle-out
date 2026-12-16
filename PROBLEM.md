# Problem Statement

## Question
How long after rain is it actually safe to surf at Orange County beaches, and does
that wait depend on how much rain fell? The common advice is to stay out of the
water for 72 hours after any rain, but that one-size-fits-all rule doesn't match
my experience. I want to replace it with an answer based on data.

## Audience
This project is for surfers like me who live inland and drive 45 minutes to an hour
to reach the coast. When it rains during the week, we have to decide before making
the drive whether the water will be safe by the weekend. That decision has become
more frequent this winter, with El Niño bringing more frequent and heavier storms to
Southern California [add NOAA source]. Skipping a session unnecessarily wastes good
waves, but going out too soon risks getting sick.

## Decision Rule
I'm treating a day as unsafe to surf if the estimated chance of the water exceeding
California's Enterococcus standard is 25% or higher. A 1-in-4 chance is the level of
risk at which I would personally skip a session.

## Hypotheses
These were written before looking at any data.

1. **The safe wait time depends on how much it rained.** A fixed 72-hour rule is too
   cautious after light rain (I've surfed the day after light to moderate rain) and
   not cautious enough after heavy El Niño storms.
2. **Doheny State Beach will be the worst of my three spots after rain.** A storm
   drain near the Hammer tends to overflow and drain directly into the area where
   surfers sit.
3. **Bolsa Chica State Beach and Blackies (Newport) will recover fastest**, because
   they are stretches of open coastline without a major runoff source nearby.
   [Check map for nearby creeks, river mouths, harbors or wetland outlets and revise if needed.]

## Definitions
- **Rain day:** a day with at least ~0.1 inch of rainfall, roughly equal to an hour of
  steady rain. Light drizzle below that probably doesn't wash enough runoff into the
  ocean to matter. I'll also test higher thresholds (0.25", 0.5") to see where the risk
  actually jumps.
- **Unsafe sample:** an Enterococcus result above the state single-sample standard
  [confirm value from official source].

## Scope
**In scope:**
- Orange County beaches, focused on Doheny, Bolsa Chica and Blackies, plus nearby
  monitoring stations for comparison
- Enterococcus results
- The most recent 5 years of data, so the findings reflect current conditions.
  If profiling shows too few samples taken shortly after rain, I'll extend to 10 years
  and note the tradeoff.

**Out of scope:**
- Other counties. Orange County has the most popular surf spots in Southern
  California and the ones I know personally.
- A live daily forecast. This project analyzes historical data rather than
  predicting conditions in real time.

## Success
At the end of this project, a surfer will be able to look at one chart or table and
see, for each spot, the chance that the water is unsafe on day 1, 2, 3 and later after
light, moderate or heavy rain. That will let them decide in seconds whether a
weekend session is worth the drive.