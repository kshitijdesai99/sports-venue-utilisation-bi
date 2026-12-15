-- ============================================================================
-- 02_sp_load_warehouse.sql
-- Idempotent stored procedure invoked by Azure Data Factory after staging load.
-- 1. Upserts shared dimensions (DimDate, DimVenue, DimProgram)
-- 2. Reloads FactSessionCapacity (sets AvailableCapacity = 0 for cancelled sessions)
-- 3. Deduplicates stg.attendance by (session_id, member_id), excludes cancelled
--    sessions, and loads FactAttendance idempotently.
-- Re-running this procedure (or the entire ADF pipeline) leaves totals unchanged.
-- ============================================================================

CREATE OR ALTER PROCEDURE dw.usp_LoadSportsVenueWarehouse
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    BEGIN TRANSACTION;

    -- 1. Upsert DimDate
    INSERT INTO dw.DimDate (DateKey, FullDate, DayOfWeek, WeekNumber, MonthName, CalendarYear)
    SELECT DISTINCT
        CAST(CONVERT(CHAR(8), s.session_date, 112) AS INT) AS DateKey,
        s.session_date                                     AS FullDate,
        DATENAME(WEEKDAY, s.session_date)                  AS DayOfWeek,
        DATEPART(ISO_WEEK, s.session_date)                 AS WeekNumber,
        DATENAME(MONTH, s.session_date)                    AS MonthName,
        YEAR(s.session_date)                               AS CalendarYear
    FROM stg.sessions s
    WHERE NOT EXISTS (
        SELECT 1 FROM dw.DimDate d WHERE d.FullDate = s.session_date
    );

    -- 2. Upsert DimVenue (preserves venues even if they have 0 sessions or 0 attendance)
    MERGE dw.DimVenue AS tgt
    USING (
        SELECT DISTINCT venue_id, venue_name, venue_type, suburb, default_capacity
        FROM stg.venues
    ) AS src
    ON tgt.VenueID = src.venue_id
    WHEN MATCHED THEN
        UPDATE SET
            tgt.VenueName       = src.venue_name,
            tgt.VenueType       = src.venue_type,
            tgt.Suburb          = src.suburb,
            tgt.DefaultCapacity = src.default_capacity
    WHEN NOT MATCHED THEN
        INSERT (VenueID, VenueName, VenueType, Suburb, DefaultCapacity)
        VALUES (src.venue_id, src.venue_name, src.venue_type, src.suburb, src.default_capacity);

    -- 3. Upsert DimProgram
    INSERT INTO dw.DimProgram (ProgramName)
    SELECT DISTINCT s.program_name
    FROM stg.sessions s
    WHERE NOT EXISTS (
        SELECT 1 FROM dw.DimProgram p WHERE p.ProgramName = s.program_name
    );

    -- 4. Idempotent reload of FactSessionCapacity
    --    Cancelled sessions are retained for audit/reporting with IsCancelled = 1
    --    and AvailableCapacity = 0 so they do not inflate utilisation denominators.
    DELETE FROM dw.FactAttendance;
    DELETE FROM dw.FactSessionCapacity;

    INSERT INTO dw.FactSessionCapacity (
        SessionID, DateKey, VenueKey, ProgramKey,
        StartTime, SessionStatus, IsCancelled,
        ScheduledCapacity, AvailableCapacity
    )
    SELECT
        s.session_id,
        d.DateKey,
        v.VenueKey,
        p.ProgramKey,
        s.start_time,
        s.status,
        CASE WHEN s.status = 'Cancelled' THEN 1 ELSE 0 END AS IsCancelled,
        s.capacity                                          AS ScheduledCapacity,
        CASE WHEN s.status = 'Cancelled' THEN 0 ELSE s.capacity END AS AvailableCapacity
    FROM (
        SELECT *,
               ROW_NUMBER() OVER (PARTITION BY session_id ORDER BY session_date DESC) AS rn
        FROM stg.sessions
    ) s
    INNER JOIN dw.DimDate    d ON d.FullDate    = s.session_date
    INNER JOIN dw.DimVenue   v ON v.VenueID     = s.venue_id
    INNER JOIN dw.DimProgram p ON p.ProgramName = s.program_name
    WHERE s.rn = 1;

    -- 5. Deduplicate attendance by (session_id, member_id) keeping earliest check-in,
    --    and exclude any stray attendance rows linked to cancelled sessions.
    ;WITH DeduplicatedAttendance AS (
        SELECT
            a.attendance_id,
            a.session_id,
            a.member_id,
            a.checkin_timestamp,
            ROW_NUMBER() OVER (
                PARTITION BY a.session_id, a.member_id
                ORDER BY a.checkin_timestamp ASC, a.attendance_id ASC
            ) AS rn
        FROM stg.attendance a
        WHERE a.attendance_status = 'CheckedIn'
    )
    INSERT INTO dw.FactAttendance (
        AttendanceID, SessionID, MemberID,
        DateKey, VenueKey, ProgramKey,
        CheckinTimestamp, AttendanceCount
    )
    SELECT
        da.attendance_id,
        da.session_id,
        da.member_id,
        fsc.DateKey,
        fsc.VenueKey,
        fsc.ProgramKey,
        da.checkin_timestamp,
        1 AS AttendanceCount
    FROM DeduplicatedAttendance da
    INNER JOIN dw.FactSessionCapacity fsc
        ON fsc.SessionID = da.session_id
       AND fsc.IsCancelled = 0  -- exclude stray check-ins on cancelled sessions
    WHERE da.rn = 1;

    COMMIT TRANSACTION;
END;
GO
