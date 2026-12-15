-- ============================================================================
-- 04_double_count_demo.sql
-- Demonstrates the classic fan-trap / double-counting bug when joining
-- attendance directly to sessions, versus the fixed star-schema aggregation
-- using separate FactSessionCapacity and FactAttendance tables.
-- ============================================================================

-- BROKEN APPROACH: Direct 1-to-Many join between Sessions and Attendance
-- Every attendance row repeats the session's AvailableCapacity, multiplying
-- capacity by the number of attendees (and dropping venues with 0 attendance
-- if an INNER JOIN is used)!
SELECT
    'BROKEN (Direct Join: Sessions -> Attendance)' AS ModellingApproach,
    v.VenueID,
    v.VenueName,
    SUM(fsc.AvailableCapacity) AS ReportedCapacity,
    SUM(fa.AttendanceCount)    AS ReportedAttendance,
    CAST(100.0 * SUM(fa.AttendanceCount) / NULLIF(SUM(fsc.AvailableCapacity), 0) AS DECIMAL(5,2)) AS ReportedUtilisationPct
FROM dw.FactSessionCapacity fsc
INNER JOIN dw.FactAttendance fa ON fa.SessionID = fsc.SessionID
INNER JOIN dw.DimVenue v        ON v.VenueKey   = fsc.VenueKey
GROUP BY v.VenueID, v.VenueName
ORDER BY v.VenueID;

-- FIXED APPROACH: Aggregate each fact table at its own grain via shared DimVenue
WITH Cap AS (
    SELECT VenueKey, SUM(AvailableCapacity) AS AvailableCapacity
    FROM dw.FactSessionCapacity
    GROUP BY VenueKey
),
Att AS (
    SELECT VenueKey, SUM(AttendanceCount) AS TotalAttendance
    FROM dw.FactAttendance
    GROUP BY VenueKey
)
SELECT
    'FIXED (Separate Fact Tables + Shared Dimensions)' AS ModellingApproach,
    v.VenueID,
    v.VenueName,
    ISNULL(c.AvailableCapacity, 0) AS ReportedCapacity,
    ISNULL(a.TotalAttendance, 0)   AS ReportedAttendance,
    CAST(100.0 * ISNULL(a.TotalAttendance, 0) / NULLIF(ISNULL(c.AvailableCapacity, 0), 0) AS DECIMAL(5,2)) AS ReportedUtilisationPct
FROM dw.DimVenue v
LEFT JOIN Cap c ON c.VenueKey = v.VenueKey
LEFT JOIN Att a ON a.VenueKey = v.VenueKey
ORDER BY v.VenueID;
