"""Execute Azure SQL schema setup, stored procedure deployment, reconciliation,
double-count demonstration, and idempotency verification tests.

Usage:
    AZURE_SQL_SERVER=sql-sports-venue-kd01.database.windows.net \
    AZURE_SQL_DB=sqldb-sports-venue \
    AZURE_SQL_USER=sqladmin \
    AZURE_SQL_PASSWORD=... \
    uv run --with pymssql python tests/run_sql_tests.py [--setup | --verify]
"""

import argparse
import json
import os
import re
import sys
import pymssql

ROOT_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SQL_DIR = os.path.join(ROOT_DIR, "sql")


def get_conn():
    return pymssql.connect(
        server=os.environ["AZURE_SQL_SERVER"],
        user=os.environ["AZURE_SQL_USER"],
        password=os.environ["AZURE_SQL_PASSWORD"],
        database=os.environ["AZURE_SQL_DB"],
        as_dict=True,
        autocommit=True,
    )


def exec_sql_file(conn, filename):
    path = os.path.join(SQL_DIR, filename)
    with open(path, "r") as f:
        sql_text = f.read()
    # Split on GO batch separators
    batches = [b.strip() for b in re.split(r"(?im)^\s*GO\s*$", sql_text) if b.strip()]
    cur = conn.cursor()
    for b in batches:
        cur.execute(b)
    cur.close()
    print(f"[OK] Executed {filename} ({len(batches)} batches)")


def fetch_all_results(conn, sql_query):
    cur = conn.cursor()
    cur.execute(sql_query)
    rows = cur.fetchall()
    cur.close()
    return rows


def run_verify(conn, label="VERIFY"):
    # 1. KPI Summary
    summary = fetch_all_results(
        conn,
        """
        SELECT
            (SELECT COUNT(*) FROM stg.attendance)                             AS RawAttendanceRows,
            (SELECT SUM(AttendanceCount) FROM dw.FactAttendance)              AS CleanAttendance,
            (SELECT SUM(ScheduledCapacity) FROM dw.FactSessionCapacity)       AS TotalScheduledCapacity,
            (SELECT SUM(AvailableCapacity) FROM dw.FactSessionCapacity)       AS AvailableCapacity,
            CAST(
                100.0 * (SELECT SUM(AttendanceCount) FROM dw.FactAttendance)
                / NULLIF((SELECT SUM(AvailableCapacity) FROM dw.FactSessionCapacity), 0)
                AS DECIMAL(5,2)
            )                                                                 AS OverallUtilisationPct
        """,
    )[0]

    # 2. Venue-level reconciliation
    by_venue = fetch_all_results(
        conn,
        """
        WITH CapByVenue AS (
            SELECT
                VenueKey,
                COUNT(*)                      AS TotalSessions,
                SUM(CAST(IsCancelled AS INT)) AS CancelledSessions,
                SUM(ScheduledCapacity)        AS ScheduledCapacity,
                SUM(AvailableCapacity)        AS AvailableCapacity
            FROM dw.FactSessionCapacity
            GROUP BY VenueKey
        ),
        AttByVenue AS (
            SELECT VenueKey, SUM(AttendanceCount) AS TotalAttendance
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
        ORDER BY v.VenueID
        """,
    )

    # 3. Broken direct-join double-count demo
    broken_demo = fetch_all_results(
        conn,
        """
        SELECT
            v.VenueID,
            v.VenueName,
            SUM(fsc.AvailableCapacity) AS BrokenCapacity,
            SUM(fa.AttendanceCount)    AS ReportedAttendance,
            CAST(100.0 * SUM(fa.AttendanceCount) / NULLIF(SUM(fsc.AvailableCapacity), 0) AS DECIMAL(5,2)) AS BrokenUtilisationPct
        FROM dw.FactSessionCapacity fsc
        INNER JOIN dw.FactAttendance fa ON fa.SessionID = fsc.SessionID
        INNER JOIN dw.DimVenue v        ON v.VenueKey   = fsc.VenueKey
        GROUP BY v.VenueID, v.VenueName
        ORDER BY v.VenueID
        """,
    )

    # 4. Edge-case assertions
    assertions = fetch_all_results(
        conn,
        """
        SELECT
            'Test 1: Duplicate attendance rows deduplicated' AS TestName,
            (SELECT COUNT(*) FROM stg.attendance) AS MetricA,
            (SELECT COUNT(*) FROM dw.FactAttendance) AS MetricB,
            CASE WHEN (SELECT COUNT(*) FROM dw.FactAttendance) = 245 THEN 'PASS' ELSE 'FAIL' END AS Status
        UNION ALL
        SELECT
            'Test 2: Cancelled sessions excluded from capacity & attendance',
            (SELECT SUM(AvailableCapacity) FROM dw.FactSessionCapacity WHERE IsCancelled = 1),
            (SELECT COUNT(*) FROM dw.FactAttendance fa INNER JOIN dw.FactSessionCapacity fsc ON fsc.SessionID = fa.SessionID WHERE fsc.IsCancelled = 1),
            CASE WHEN (SELECT SUM(AvailableCapacity) FROM dw.FactSessionCapacity WHERE IsCancelled = 1) = 0
                  AND (SELECT COUNT(*) FROM dw.FactAttendance fa INNER JOIN dw.FactSessionCapacity fsc ON fsc.SessionID = fa.SessionID WHERE fsc.IsCancelled = 1) = 0
                 THEN 'PASS' ELSE 'FAIL' END
        UNION ALL
        SELECT
            'Test 3: Zero-attendance venue V05 preserved (50 cap, 0 att)',
            (SELECT SUM(fsc.AvailableCapacity) FROM dw.FactSessionCapacity fsc INNER JOIN dw.DimVenue v ON v.VenueKey = fsc.VenueKey WHERE v.VenueID = 'V05'),
            (SELECT COUNT(*) FROM dw.FactAttendance fa INNER JOIN dw.DimVenue v ON v.VenueKey = fa.VenueKey WHERE v.VenueID = 'V05'),
            CASE WHEN (SELECT SUM(fsc.AvailableCapacity) FROM dw.FactSessionCapacity fsc INNER JOIN dw.DimVenue v ON v.VenueKey = fsc.VenueKey WHERE v.VenueID = 'V05') = 50
                  AND (SELECT COUNT(*) FROM dw.FactAttendance fa INNER JOIN dw.DimVenue v ON v.VenueKey = fa.VenueKey WHERE v.VenueID = 'V05') = 0
                 THEN 'PASS' ELSE 'FAIL' END
        """,
    )

    # Convert Decimals to float for clean JSON output
    def clean(obj):
        if isinstance(obj, list):
            return [clean(x) for x in obj]
        if isinstance(obj, dict):
            return {k: (float(v) if hasattr(v, "as_tuple") else v) for k, v in obj.items()}
        return obj

    result = {
        "label": label,
        "summary": clean(summary),
        "by_venue": clean(by_venue),
        "broken_direct_join": clean(broken_demo),
        "assertions": clean(assertions),
    }
    print(json.dumps(result, indent=2))
    if any(a["Status"] != "PASS" for a in assertions):
        sys.exit(1)
    return result


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--setup", action="store_true", help="Create schemas, tables, and stored procedure")
    parser.add_argument("--verify", action="store_true", help="Run reconciliation, double-count demo, and edge-case tests")
    parser.add_argument("--label", default="VERIFY")
    args = parser.parse_args()

    conn = get_conn()
    if args.setup:
        exec_sql_file(conn, "01_create_schemas_and_tables.sql")
        exec_sql_file(conn, "02_sp_load_warehouse.sql")
    if args.verify:
        run_verify(conn, label=args.label)
    conn.close()


if __name__ == "__main__":
    main()
