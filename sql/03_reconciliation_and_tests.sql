-- ============================================================================
-- 03_reconciliation_and_tests.sql
-- Automated verification & reconciliation queries for:
--   Test 1: Duplicate attendance rows removed
--   Test 2: Cancelled sessions excluded from AvailableCapacity & Attendance
--   Test 3: Venue with no attendance preserved with 0 attendance & 0.0% utilisation
--   Test 4: Venue-level & overall reconciliation totals (source of truth for Power BI)
-- ============================================================================

-- Summary KPI Totals (Source of Truth for Power BI Reconciliation)
SELECT
    (SELECT COUNT(*) FROM stg.attendance)                             AS RawAttendanceRows,
    (SELECT SUM(AttendanceCount) FROM dw.FactAttendance)              AS CleanAttendance,
    (SELECT SUM(ScheduledCapacity) FROM dw.FactSessionCapacity)       AS TotalScheduledCapacity,
    (SELECT SUM(AvailableCapacity) FROM dw.FactSessionCapacity)       AS AvailableCapacity,
    CAST(
        100.0 * (SELECT SUM(AttendanceCount) FROM dw.FactAttendance)
        / NULLIF((SELECT SUM(AvailableCapacity) FROM dw.FactSessionCapacity), 0)
        AS DECIMAL(5,2)
    )                                                                 AS OverallUtilisationPct;

-- Venue-Level Reconciliation Table (LEFT JOIN from DimVenue -> separate pre-aggregated facts)
WITH CapByVenue AS (
    SELECT
        VenueKey,
        COUNT(*)               AS TotalSessions,
        SUM(CAST(IsCancelled AS INT)) AS CancelledSessions,
        SUM(ScheduledCapacity) AS ScheduledCapacity,
        SUM(AvailableCapacity) AS AvailableCapacity
    FROM dw.FactSessionCapacity
    GROUP BY VenueKey
),
AttByVenue AS (
    SELECT
        VenueKey,
        SUM(AttendanceCount) AS TotalAttendance
    FROM dw.FactAttendance
    GROUP BY VenueKey
)
SELECT
    v.VenueID,
    v.VenueName,
    ISNULL(c.TotalSessions, 0)     AS TotalSessions,
    ISNULL(c.CancelledSessions, 0) AS CancelledSessions,
    ISNULL(c.AvailableCapacity, 0) AS AvailableCapacity,
    ISNULL(a.TotalAttendance, 0)   AS TotalAttendance,
    CAST(
        CASE
            WHEN ISNULL(c.AvailableCapacity, 0) = 0 THEN 0.0
            ELSE 100.0 * ISNULL(a.TotalAttendance, 0) / c.AvailableCapacity
        END AS DECIMAL(5,2)
    ) AS UtilisationPct
FROM dw.DimVenue v
LEFT JOIN CapByVenue c ON c.VenueKey = v.VenueKey
LEFT JOIN AttByVenue a ON a.VenueKey = v.VenueKey
ORDER BY v.VenueID;

-- Edge Case Assertions
SELECT
    'Test 1: Duplicate attendance rows deduplicated' AS TestName,
    (SELECT COUNT(*) FROM stg.attendance) AS RawRows,
    (SELECT COUNT(*) FROM dw.FactAttendance) AS CleanRows,
    CASE WHEN (SELECT COUNT(*) FROM dw.FactAttendance) = 245 THEN 'PASS' ELSE 'FAIL' END AS Status
UNION ALL
SELECT
    'Test 2: Cancelled sessions have 0 available capacity & 0 attendance',
    (SELECT SUM(AvailableCapacity) FROM dw.FactSessionCapacity WHERE IsCancelled = 1),
    (SELECT COUNT(*) FROM dw.FactAttendance fa INNER JOIN dw.FactSessionCapacity fsc ON fsc.SessionID = fa.SessionID WHERE fsc.IsCancelled = 1),
    CASE WHEN (SELECT SUM(AvailableCapacity) FROM dw.FactSessionCapacity WHERE IsCancelled = 1) = 0
          AND (SELECT COUNT(*) FROM dw.FactAttendance fa INNER JOIN dw.FactSessionCapacity fsc ON fsc.SessionID = fa.SessionID WHERE fsc.IsCancelled = 1) = 0
         THEN 'PASS' ELSE 'FAIL' END
UNION ALL
SELECT
    'Test 3: Venue V05 (no attendance) preserved with 50 capacity & 0 attendance',
    (SELECT SUM(fsc.AvailableCapacity) FROM dw.FactSessionCapacity fsc INNER JOIN dw.DimVenue v ON v.VenueKey = fsc.VenueKey WHERE v.VenueID = 'V05'),
    (SELECT COUNT(*) FROM dw.FactAttendance fa INNER JOIN dw.DimVenue v ON v.VenueKey = fa.VenueKey WHERE v.VenueID = 'V05'),
    CASE WHEN (SELECT SUM(fsc.AvailableCapacity) FROM dw.FactSessionCapacity fsc INNER JOIN dw.DimVenue v ON v.VenueKey = fsc.VenueKey WHERE v.VenueID = 'V05') = 50
          AND (SELECT COUNT(*) FROM dw.FactAttendance fa INNER JOIN dw.DimVenue v ON v.VenueKey = fa.VenueKey WHERE v.VenueID = 'V05') = 0
         THEN 'PASS' ELSE 'FAIL' END;
