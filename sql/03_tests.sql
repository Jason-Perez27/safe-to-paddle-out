-- =============================================================================
-- 03_tests.sql  Data quality tests for the clean tables
-- Run after 02_clean.sql:  python src/run_sql.py sql/03_tests.sql
--
-- Each test counts "failures" and compares them to what's allowed.
-- The runner exits with an error if any test has status = 'FAIL', so a broken
-- rebuild stops instead of silently producing wrong charts.
-- =============================================================================

CREATE OR REPLACE TABLE test_results AS
WITH t AS (
    SELECT 'samples: only my 8 stations' AS test,
           (SELECT count(*) FROM samples_clean
             WHERE station_id NOT IN (SELECT station_id FROM station_map)) AS failures,
           0 AS max_allowed

    UNION ALL SELECT 'samples: every station has data',
           (SELECT count(*) FROM station_map m
             WHERE NOT EXISTS (SELECT 1 FROM samples_clean s WHERE s.station_id = m.station_id)),
           0

    UNION ALL SELECT 'samples: dates inside the analysis window',
           (SELECT count(*) FROM samples_clean, params
             WHERE sample_date IS NULL OR sample_date NOT BETWEEN start_dt AND end_dt),
           0

    UNION ALL SELECT 'samples: no exact duplicates left',
           (SELECT count(*) FROM (
               SELECT station_id, sample_date, start_time, qualifier, result_value
               FROM samples_clean GROUP BY ALL HAVING count(*) > 1)),
           0

    UNION ALL SELECT 'samples: qualifier is a known code',
           (SELECT count(*) FROM samples_clean
             WHERE qualifier NOT IN ('=', '<', '>', '>=', 'ND', 'E') OR qualifier IS NULL),
           0

    UNION ALL SELECT 'samples: lab method is CFU or MPN',
           (SELECT count(*) FROM samples_clean WHERE method IS NULL),
           0

    UNION ALL SELECT 'samples: result value present unless ND',
           (SELECT count(*) FROM samples_clean WHERE result_value IS NULL AND qualifier <> 'ND'),
           0

    -- Ambiguous = "<X" with X above the standard etc. Allow up to 5% of samples.
    UNION ALL SELECT 'samples: ambiguous exceedance <= 5%',
           (SELECT count(*) FROM samples_clean WHERE exceeds_standard IS NULL),
           (SELECT (count(*) * 0.05)::INT FROM samples_clean)

    UNION ALL SELECT 'rain: one row per gauge per day',
           (SELECT count(*) FROM (
               SELECT gauge_zone, rain_date FROM rain_daily GROUP BY ALL HAVING count(*) > 1)),
           0

    UNION ALL SELECT 'rain: daily totals between 0 and 10 inches',
           (SELECT count(*) FROM rain_daily WHERE prcp_in < 0 OR prcp_in > 10),
           0

    -- Allow up to 1% of days with no reading from either gauge.
    UNION ALL SELECT 'rain: missing days <= 1%',
           (SELECT count(*) FROM rain_daily WHERE prcp_source = 'missing'),
           (SELECT (count(*) * 0.01)::INT FROM rain_daily)

    UNION ALL SELECT 'analysis: one row per sample',
           (SELECT abs((SELECT count(*) FROM analysis) - (SELECT count(*) FROM samples_clean))),
           0

    -- A sample whose prior 3 days include a missing rain day can't be placed
    -- reliably. Allow up to 2% of samples.
    UNION ALL SELECT 'analysis: prior 72h rain known for >= 98% of samples',
           (SELECT count(*) FROM analysis WHERE rain_prior_72h IS NULL),
           (SELECT (count(*) * 0.02)::INT FROM analysis)
)
SELECT test, failures, max_allowed,
       CASE WHEN failures <= max_allowed THEN 'PASS' ELSE 'FAIL' END AS status
FROM t;

-- ## Data quality tests
SELECT * FROM test_results ORDER BY status, test;
