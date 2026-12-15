-- ============================================================================
-- 01_create_schemas_and_tables.sql
-- Creates staging (stg) and star-schema warehouse (dw) tables in Azure SQL.
-- Separate fact tables (FactSessionCapacity & FactAttendance) prevent capacity
-- double-counting when joined through shared DimDate, DimVenue, DimProgram.
-- ============================================================================

IF NOT EXISTS (SELECT 1 FROM sys.schemas WHERE name = 'stg')
    EXEC('CREATE SCHEMA stg');
GO

IF NOT EXISTS (SELECT 1 FROM sys.schemas WHERE name = 'dw')
    EXEC('CREATE SCHEMA dw');
GO

-- ----------------------------------------------------------------------------
-- Staging Tables (loaded directly by Azure Data Factory Copy Activities)
-- ----------------------------------------------------------------------------
DROP TABLE IF EXISTS stg.attendance;
DROP TABLE IF EXISTS stg.sessions;
DROP TABLE IF EXISTS stg.venues;
GO

CREATE TABLE stg.venues (
    venue_id         VARCHAR(20)  NOT NULL,
    venue_name       VARCHAR(100) NOT NULL,
    venue_type       VARCHAR(50)  NOT NULL,
    suburb           VARCHAR(50)  NOT NULL,
    default_capacity INT          NOT NULL
);

CREATE TABLE stg.sessions (
    session_id   VARCHAR(20)  NOT NULL,
    venue_id     VARCHAR(20)  NOT NULL,
    program_name VARCHAR(50)  NOT NULL,
    session_date DATE         NOT NULL,
    start_time   VARCHAR(10)  NOT NULL,
    capacity     INT          NOT NULL,
    status       VARCHAR(20)  NOT NULL
);

CREATE TABLE stg.attendance (
    attendance_id     VARCHAR(20) NOT NULL,
    session_id        VARCHAR(20) NOT NULL,
    member_id         VARCHAR(20) NOT NULL,
    checkin_timestamp DATETIME2   NOT NULL,
    attendance_status VARCHAR(20) NOT NULL
);
GO

-- ----------------------------------------------------------------------------
-- Warehouse Star Schema Tables (dw)
-- ----------------------------------------------------------------------------
DROP TABLE IF EXISTS dw.FactAttendance;
DROP TABLE IF EXISTS dw.FactSessionCapacity;
DROP TABLE IF EXISTS dw.DimProgram;
DROP TABLE IF EXISTS dw.DimVenue;
DROP TABLE IF EXISTS dw.DimDate;
GO

CREATE TABLE dw.DimDate (
    DateKey     INT         NOT NULL PRIMARY KEY, -- YYYYMMDD
    FullDate    DATE        NOT NULL UNIQUE,
    DayOfWeek   VARCHAR(15) NOT NULL,
    WeekNumber  INT         NOT NULL,
    MonthName   VARCHAR(15) NOT NULL,
    CalendarYear INT        NOT NULL
);

CREATE TABLE dw.DimVenue (
    VenueKey        INT IDENTITY(1,1) NOT NULL PRIMARY KEY,
    VenueID         VARCHAR(20)       NOT NULL UNIQUE,
    VenueName       VARCHAR(100)      NOT NULL,
    VenueType       VARCHAR(50)       NOT NULL,
    Suburb          VARCHAR(50)       NOT NULL,
    DefaultCapacity INT               NOT NULL
);

CREATE TABLE dw.DimProgram (
    ProgramKey  INT IDENTITY(1,1) NOT NULL PRIMARY KEY,
    ProgramName VARCHAR(50)       NOT NULL UNIQUE
);

-- Fact Table 1: Grain = 1 row per scheduled session
CREATE TABLE dw.FactSessionCapacity (
    SessionID         VARCHAR(20) NOT NULL PRIMARY KEY,
    DateKey           INT         NOT NULL REFERENCES dw.DimDate(DateKey),
    VenueKey          INT         NOT NULL REFERENCES dw.DimVenue(VenueKey),
    ProgramKey        INT         NOT NULL REFERENCES dw.DimProgram(ProgramKey),
    StartTime         VARCHAR(10) NOT NULL,
    SessionStatus     VARCHAR(20) NOT NULL,
    IsCancelled       BIT         NOT NULL,
    ScheduledCapacity INT         NOT NULL,
    AvailableCapacity INT         NOT NULL  -- 0 when IsCancelled = 1
);

-- Fact Table 2: Grain = 1 row per unique (session_id, member_id) check-in on non-cancelled sessions
CREATE TABLE dw.FactAttendance (
    AttendanceKey    INT IDENTITY(1,1) NOT NULL PRIMARY KEY,
    AttendanceID     VARCHAR(20)       NOT NULL,
    SessionID        VARCHAR(20)       NOT NULL,
    MemberID         VARCHAR(20)       NOT NULL,
    DateKey          INT               NOT NULL REFERENCES dw.DimDate(DateKey),
    VenueKey         INT               NOT NULL REFERENCES dw.DimVenue(VenueKey),
    ProgramKey       INT               NOT NULL REFERENCES dw.DimProgram(ProgramKey),
    CheckinTimestamp DATETIME2         NOT NULL,
    AttendanceCount  INT               NOT NULL DEFAULT 1,
    CONSTRAINT UQ_FactAttendance_SessionMember UNIQUE (SessionID, MemberID)
);
GO
