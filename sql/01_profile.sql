-- =============================================================================
-- 01_profile.sql — First look at the California Beach Watch bacteria results
-- Run from the repo root:  python src/run_sql.py sql/01_profile.sql
--
-- Everything is loaded as text (all_varchar) so bad dates or values can't break
-- the load; typing and cleaning happen later in 02_clean.sql. normalize_names
-- turns headers like "Regional Board" into regional_board and handles the
-- byte-order mark at the start of the file.
-- Each query below is preceded by a "-- ## Title" line that the runner prints.
-- =============================================================================

CREATE OR REPLACE VIEW results_raw AS
SELECT *
FROM read_csv('data/raw/beach_results.csv',
              header = true, all_varchar = true, normalize_names = true);

-- Helper view: parsed date + a flag for Orange County Enterococcus rows
CREATE OR REPLACE VIEW results_profiled AS
SELECT *,
       try_strptime(sampledate, '%m/%d/%Y')::DATE AS sample_dt,
       countyname = 'Orange'                      AS is_oc,
       parameter ILIKE '%entero%'                 AS is_entero
FROM results_raw;

-- ## 1. Overall size and date range (whole state)
SELECT count(*)                                 AS total_rows,
       count(*) FILTER (WHERE sample_dt IS NULL) AS unparseable_dates,
       min(sample_dt)                           AS first_sample,
       max(sample_dt)                           AS last_sample
FROM results_profiled;

-- ## 2. Rows by county (top 15)
SELECT countyname, count(*) AS n_rows
FROM results_profiled
GROUP BY ALL ORDER BY n_rows DESC LIMIT 15;

-- ## 3. Orange County: which indicators (parameter) appear, and in what units?
SELECT parameter, unit, count(*) AS n_rows
FROM results_profiled
WHERE is_oc
GROUP BY ALL ORDER BY n_rows DESC;

-- ## 4. Orange County Enterococcus: rows per year (is the 5-year window big enough?)
SELECT year(sample_dt) AS yr, count(*) AS n_rows,
       count(DISTINCT station_id) AS n_stations
FROM results_profiled
WHERE is_oc AND is_entero
GROUP BY ALL ORDER BY yr;

-- ## 5. Orange County Enterococcus, last 5 years: samples by calendar month
--      (looking for the April-October testing pattern vs. the rainy season)
WITH bounds AS (SELECT max(sample_dt) - INTERVAL 5 YEAR AS start_dt FROM results_profiled)
SELECT month(sample_dt) AS month, count(*) AS n_rows
FROM results_profiled, bounds
WHERE is_oc AND is_entero AND sample_dt >= start_dt
GROUP BY ALL ORDER BY month;

-- ## 6. Find my spots: Doheny, Bolsa Chica, Newport/Blackies stations
SELECT beach_name, station_id, station_name, station_description,
       count(*) AS n_entero_rows, min(sample_dt) AS first_dt, max(sample_dt) AS last_dt
FROM results_profiled
WHERE is_oc AND is_entero
  AND (beach_name ILIKE '%doheny%' OR station_description ILIKE '%doheny%'
    OR beach_name ILIKE '%bolsa%'  OR station_description ILIKE '%bolsa%'
    OR beach_name ILIKE '%newport%' OR station_description ILIKE '%newport%'
    OR station_description ILIKE '%blackie%' OR station_description ILIKE '%pier%')
GROUP BY ALL ORDER BY beach_name, station_description;

-- ## 7. All Orange County beaches with Enterococcus data (for picking comparison beaches)
SELECT beach_name, count(DISTINCT station_id) AS n_stations, count(*) AS n_entero_rows,
       min(sample_dt) AS first_dt, max(sample_dt) AS last_dt
FROM results_profiled
WHERE is_oc AND is_entero
GROUP BY ALL ORDER BY n_entero_rows DESC;

-- ## 8. Qualifiers on OC Enterococcus results (how are "<10", ">24196" etc. coded?)
SELECT qualifier, qualifierdescription, count(*) AS n_rows
FROM results_profiled
WHERE is_oc AND is_entero
GROUP BY ALL ORDER BY n_rows DESC;

-- ## 9. Result values that aren't plain numbers (OC Enterococcus)
SELECT result, count(*) AS n_rows
FROM results_profiled
WHERE is_oc AND is_entero AND try_cast(result AS DOUBLE) IS NULL
GROUP BY ALL ORDER BY n_rows DESC LIMIT 20;

-- ## 10. Sample types (regular results vs. duplicates / QA samples)
SELECT sampletype, count(*) AS n_rows
FROM results_profiled
WHERE is_oc AND is_entero
GROUP BY ALL ORDER BY n_rows DESC;

-- ## 11. Exact duplicate measurements (same station, date, time, type, value)
SELECT count(*) AS duplicate_groups, sum(n - 1) AS extra_rows
FROM (
    SELECT station_id, sample_dt, starttime, sampletype, result, count(*) AS n
    FROM results_profiled
    WHERE is_oc AND is_entero
    GROUP BY ALL HAVING count(*) > 1
);

-- ## 12. Bonus field-condition columns: how often are they filled in? (OC Enterococcus)
SELECT count(*)                                         AS n_rows,
       count(*) FILTER (WHERE nullif(trim(weather), '') IS NOT NULL)        AS has_weather,
       count(*) FILTER (WHERE nullif(trim(stormdrainflow), '') IS NOT NULL) AS has_storm_drain_flow,
       count(*) FILTER (WHERE nullif(trim(surfheight), '') IS NOT NULL)     AS has_surf_height
FROM results_profiled
WHERE is_oc AND is_entero;

-- ## 13. Weather values recorded at sampling time (OC Enterococcus)
SELECT weather, count(*) AS n_rows
FROM results_profiled
WHERE is_oc AND is_entero
GROUP BY ALL ORDER BY n_rows DESC LIMIT 15;
