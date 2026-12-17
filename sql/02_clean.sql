-- =============================================================================
-- 02_clean.sql  Build the clean tables used by the analysis
-- Run from the repo root:  python src/run_sql.py sql/02_clean.sql
--
-- Output tables (saved in data/processed/beaches.duckdb):
--   params          analysis settings in one place (window, standard, rain day)
--   station_map     my 8 monitoring stations and which spot / rain gauge each uses
--   samples_clean   Enterococcus results for those stations, typed and flagged
--   rain_daily      one row per gauge per calendar day, in inches, gaps flagged
--   rain_events     consecutive wet days grouped into storms with storm totals
--   analysis        each sample joined to the rain history before it
-- See DECISIONS.md for why each choice below was made.
-- =============================================================================


-- -----------------------------------------------------------------------------
-- 0. Settings  (change values here, never further down)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE TABLE params AS
SELECT DATE '2021-03-05' AS start_dt,         -- 5 years before the last published sample
       DATE '2026-03-05' AS end_dt,           -- last sample published by the state
       104.0             AS entero_standard,  -- AB 411 single-sample max, per 100 mL
       0.10              AS rain_day_in,      -- a "rain day" has at least this much rain
       0.01              AS wet_day_in,       -- any measurable rain, used to group storms
       14                AS rain_lookback_days;

-- -----------------------------------------------------------------------------
-- 1. Station map: my spots -> monitoring stations -> rain gauge zone
-- -----------------------------------------------------------------------------
CREATE OR REPLACE TABLE station_map AS
SELECT * FROM (VALUES
    (893, 'SJC1Z', 'Doheny',         'San Juan Creek ocean interface', 'south'),
    (658, 'S-0',   'Doheny',         'Surfzone at outfall',            'south'),
    ( 52, '39N',   'Bolsa Chica',    'Bolsa Chica Beach',              'north'),
    ( 44, '33N',   'Bolsa Chica',    'Bolsa Chica Reserve',            'north'),
    ( 16, '15S',   'Blackies',       '15th/16th St',                   'north'),
    ( 76, '9S',    'Blackies',       '38th Street',                    'north'),
    ( 38, '29S',   'Corona del Mar', 'Corona del Mar (comparison)',    'north'),
    ( 34, '27S',   'The Wedge',      'The Wedge (comparison)',         'north')
) AS t(station_id, station_code, spot, station_label, gauge_zone);

-- -----------------------------------------------------------------------------
-- 2. Raw results as text (same load as the profiling step)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE VIEW results_raw AS
SELECT *
FROM read_csv('data/raw/beach_results.csv',
              header = true, all_varchar = true, normalize_names = true);

-- -----------------------------------------------------------------------------
-- 3. samples_clean
--    Keep: Enterococcus, Orange County, my 8 stations, inside the window.
--    Drop: unparseable dates, exact duplicate rows.
--    Add:  numeric value, lab method, exceeds_standard (TRUE / FALSE / NULL),
--          and how many samples that station had that day.
-- -----------------------------------------------------------------------------
CREATE OR REPLACE TABLE samples_clean AS
WITH base AS (
    SELECT
        try_cast(r.results_id AS BIGINT)                   AS result_id,
        m.station_id, m.station_code, m.spot, m.station_label, m.gauge_zone,
        try_strptime(r.sampledate, '%m/%d/%Y')::DATE       AS sample_date,
        nullif(trim(r.starttime), '')                      AS start_time,
        trim(r.qualifier)                                  AS qualifier,
        try_cast(r.result AS DOUBLE)                       AS result_value,
        CASE WHEN r.unit ILIKE 'CFU%' THEN 'CFU'
             WHEN r.unit ILIKE 'MPN%' THEN 'MPN' END       AS method,
        r.analysismethod                                   AS analysis_method,
        r.sampletype                                       AS sample_type
    FROM results_raw r
    JOIN station_map m
      ON try_cast(r.station_id AS INTEGER) = m.station_id
    WHERE r.parameter ILIKE '%entero%'
      AND r.countyname = 'Orange'
),
in_window AS (
    SELECT b.*
    FROM base b, params p
    WHERE b.sample_date BETWEEN p.start_dt AND p.end_dt
),
deduped AS (
    -- An exact duplicate = same station, date, time, qualifier and value.
    -- Keep the row with the lowest result_id.
    SELECT * EXCLUDE (dup_rank)
    FROM (
        SELECT *, row_number() OVER (
                    PARTITION BY station_id, sample_date, start_time, qualifier, result_value
                    ORDER BY result_id) AS dup_rank
        FROM in_window
    )
    WHERE dup_rank = 1
)
SELECT
    d.*,
    -- Is the true value above the standard?
    --   "<X" or ND: true value is below X, so FALSE when X <= standard, else unknown
    --   ">X":       true value is above X, so TRUE when X >= standard, else unknown
    --   ">=X":      TRUE when X > standard, else unknown
    --   "=" / "E":  compare directly
    CASE
        WHEN d.qualifier = 'ND'                         THEN FALSE
        WHEN d.result_value IS NULL                     THEN NULL
        WHEN d.qualifier = '<'  AND d.result_value <= p.entero_standard THEN FALSE
        WHEN d.qualifier = '<'                          THEN NULL
        WHEN d.qualifier = '>'  AND d.result_value >= p.entero_standard THEN TRUE
        WHEN d.qualifier = '>'                          THEN NULL
        WHEN d.qualifier = '>=' AND d.result_value >  p.entero_standard THEN TRUE
        WHEN d.qualifier = '>='                         THEN NULL
        ELSE d.result_value > p.entero_standard
    END                                                 AS exceeds_standard,
    -- After a bad result, agencies often resample the same spot within days.
    -- These columns let the analysis use one sample per station per day.
    count(*) OVER (PARTITION BY d.station_id, d.sample_date)                 AS n_samples_that_day,
    row_number() OVER (PARTITION BY d.station_id, d.sample_date
                       ORDER BY d.start_time NULLS LAST, d.result_id) = 1    AS is_first_sample_of_day
FROM deduped d, params p;

-- -----------------------------------------------------------------------------
-- 4. rain_daily
--    GHCN PRCP is in tenths of a millimetre. 1 inch = 254 tenths of a mm.
--    Each gauge reading covers the 24 hours BEFORE its observation time:
--      Newport Beach Harbor reads at 3:30 pm  -> reading on day D is mostly day D
--      San Juan Capistrano (CoCoRaHS) reads ~7 am -> reading on day D is mostly day D-1
--    rain_date puts both on the same calendar-day basis.
--    South gaps are filled from the north gauge and flagged.
-- -----------------------------------------------------------------------------
CREATE OR REPLACE TABLE rain_readings AS
WITH raw AS (
    SELECT 'north' AS gauge_zone, 0 AS day_shift, station, "date", prcp, prcp_attributes, mdpr
    FROM read_csv('data/raw/rain_newport_harbor_USC00046175.csv',
                  header = true, all_varchar = true, normalize_names = true)
    UNION ALL
    SELECT 'south', -1, station, "date", prcp, prcp_attributes, mdpr
    FROM read_csv('data/raw/rain_san_juan_capistrano_US1CAOR0070.csv',
                  header = true, all_varchar = true, normalize_names = true)
)
SELECT
    gauge_zone,
    station                                                    AS gauge_id,
    try_cast("date" AS DATE)                                   AS reading_date,
    try_cast("date" AS DATE) + day_shift                       AS rain_date,
    split_part(coalesce(prcp_attributes, ''), ',', 2)          AS quality_flag,
    nullif(trim(mdpr), '') IS NOT NULL                         AS is_multiday_total,
    CASE
        WHEN split_part(coalesce(prcp_attributes, ''), ',', 2) <> '' THEN NULL  -- failed NOAA QC
        ELSE try_cast(trim(prcp) AS DOUBLE) / 254.0
    END                                                        AS prcp_in
FROM raw;

CREATE OR REPLACE TABLE rain_daily AS
WITH spine AS (
    -- every calendar day for both zones, from the lookback before the window to its end
    SELECT z.gauge_zone, d::DATE AS rain_date
    FROM (VALUES ('north'), ('south')) AS z(gauge_zone),
         params p,
         generate_series(p.start_dt - p.rain_lookback_days * INTERVAL 1 DAY,
                         p.end_dt, INTERVAL 1 DAY) AS g(d)
),
own AS (
    SELECT s.gauge_zone, s.rain_date, r.prcp_in
    FROM spine s
    LEFT JOIN rain_readings r
      ON r.gauge_zone = s.gauge_zone AND r.rain_date = s.rain_date
),
north AS (
    SELECT rain_date, prcp_in AS north_prcp_in FROM own WHERE gauge_zone = 'north'
)
SELECT
    o.gauge_zone,
    o.rain_date,
    coalesce(o.prcp_in, CASE WHEN o.gauge_zone = 'south' THEN n.north_prcp_in END) AS prcp_in,
    CASE
        WHEN o.prcp_in IS NOT NULL                               THEN 'gauge'
        WHEN o.gauge_zone = 'south' AND n.north_prcp_in IS NOT NULL THEN 'filled_from_north'
        ELSE 'missing'
    END                                                         AS prcp_source
FROM own o
LEFT JOIN north n USING (rain_date);

-- -----------------------------------------------------------------------------
-- 5. rain_events: group back-to-back wet days into one storm
--    (a new storm starts after any dry or missing day)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE TABLE rain_events AS
WITH flagged AS (
    SELECT rd.*,
           coalesce(rd.prcp_in, 0) >= p.wet_day_in AS is_wet
    FROM rain_daily rd, params p
),
grouped AS (
    SELECT *,
           sum(CASE WHEN is_wet THEN 0 ELSE 1 END)
               OVER (PARTITION BY gauge_zone ORDER BY rain_date) AS dry_run_id
    FROM flagged
)
SELECT gauge_zone,
       min(rain_date)  AS storm_start,
       max(rain_date)  AS storm_end,
       count(*)        AS storm_days,
       sum(prcp_in)    AS storm_total_in,
       max(prcp_in)    AS storm_peak_day_in
FROM grouped
WHERE is_wet
GROUP BY gauge_zone, dry_run_id;

-- -----------------------------------------------------------------------------
-- 6. analysis: each sample + the rain before it
--    rain_d1 = rain on the calendar day before the sample, rain_d2 two days
--    before, and so on. Same-day rain is kept separately because it may have
--    fallen after the sample was taken.
-- -----------------------------------------------------------------------------
CREATE OR REPLACE TABLE analysis AS
WITH lags AS (
    SELECT
        s.result_id,
        max(CASE WHEN r.rain_date = s.sample_date     THEN r.prcp_in END) AS rain_same_day,
        max(CASE WHEN r.rain_date = s.sample_date - 1 THEN r.prcp_in END) AS rain_d1,
        max(CASE WHEN r.rain_date = s.sample_date - 2 THEN r.prcp_in END) AS rain_d2,
        max(CASE WHEN r.rain_date = s.sample_date - 3 THEN r.prcp_in END) AS rain_d3,
        max(CASE WHEN r.rain_date = s.sample_date - 4 THEN r.prcp_in END) AS rain_d4,
        max(CASE WHEN r.rain_date = s.sample_date - 5 THEN r.prcp_in END) AS rain_d5,
        max(CASE WHEN r.rain_date = s.sample_date - 6 THEN r.prcp_in END) AS rain_d6,
        max(CASE WHEN r.rain_date = s.sample_date - 7 THEN r.prcp_in END) AS rain_d7,
        count(*) FILTER (WHERE r.prcp_source = 'missing'
                           AND r.rain_date BETWEEN s.sample_date - 7 AND s.sample_date - 1) AS n_missing_days_prior_week,
        count(*) FILTER (WHERE r.prcp_source = 'filled_from_north'
                           AND r.rain_date BETWEEN s.sample_date - 7 AND s.sample_date - 1) AS n_filled_days_prior_week
    FROM samples_clean s
    JOIN rain_daily r
      ON r.gauge_zone = s.gauge_zone
     AND r.rain_date BETWEEN s.sample_date - 7 AND s.sample_date
    GROUP BY s.result_id
),
last_rain AS (
    -- most recent rain day (>= rain_day_in) strictly before the sample date
    SELECT s.result_id,
           max(r.rain_date) AS last_rain_date
    FROM samples_clean s
    JOIN rain_daily r
      ON r.gauge_zone = s.gauge_zone
     AND r.rain_date <  s.sample_date
     AND r.rain_date >= s.sample_date - (SELECT rain_lookback_days FROM params)
    , params p
    WHERE r.prcp_in >= p.rain_day_in
    GROUP BY s.result_id
)
SELECT
    s.*,
    l.rain_same_day, l.rain_d1, l.rain_d2, l.rain_d3, l.rain_d4, l.rain_d5, l.rain_d6, l.rain_d7,
    l.rain_d1 + l.rain_d2 + l.rain_d3                                   AS rain_prior_72h,
    l.rain_d1 + l.rain_d2 + l.rain_d3 + l.rain_d4 + l.rain_d5 + l.rain_d6 + l.rain_d7 AS rain_prior_7d,
    lr.last_rain_date,
    s.sample_date - lr.last_rain_date                                   AS days_since_rain,  -- 1 = rained yesterday, NULL = none in lookback
    e.storm_total_in                                                    AS last_storm_total_in,
    e.storm_peak_day_in                                                 AS last_storm_peak_day_in,
    e.storm_days                                                        AS last_storm_days,
    l.n_missing_days_prior_week,
    l.n_filled_days_prior_week
FROM samples_clean s
LEFT JOIN lags      l  USING (result_id)
LEFT JOIN last_rain lr USING (result_id)
LEFT JOIN rain_events e
       ON e.gauge_zone = s.gauge_zone
      AND lr.last_rain_date BETWEEN e.storm_start AND e.storm_end;

-- -----------------------------------------------------------------------------
-- 7. Quick summary of what was built
-- -----------------------------------------------------------------------------

-- ## Rows per table
SELECT 'samples_clean' AS tbl, count(*) AS n_rows FROM samples_clean
UNION ALL SELECT 'rain_daily',  count(*) FROM rain_daily
UNION ALL SELECT 'rain_events', count(*) FROM rain_events
UNION ALL SELECT 'analysis',    count(*) FROM analysis;

-- ## Samples per spot / station, with exceedance rate (first sample of the day only)
SELECT spot, station_code, count(*) AS n_samples,
       count(*) FILTER (WHERE exceeds_standard IS NULL)       AS n_ambiguous,
       round(avg(exceeds_standard::INT) * 100, 1)             AS pct_exceeding
FROM analysis
WHERE is_first_sample_of_day
GROUP BY ALL ORDER BY spot, station_code;

-- ## Rain data coverage by gauge
SELECT gauge_zone, prcp_source, count(*) AS n_days
FROM rain_daily GROUP BY ALL ORDER BY gauge_zone, prcp_source;

-- ## Exceedance rate by days since rain (first sample of the day, all spots)
SELECT days_since_rain,
       count(*)                                   AS n_samples,
       round(avg(exceeds_standard::INT) * 100, 1) AS pct_exceeding
FROM analysis
WHERE is_first_sample_of_day AND exceeds_standard IS NOT NULL
GROUP BY days_since_rain
ORDER BY days_since_rain NULLS LAST;
