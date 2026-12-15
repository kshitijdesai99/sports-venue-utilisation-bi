# Sports Venue Utilisation BI Pipeline (Azure Data Factory + Azure SQL + Power BI)

An end-to-end analytics engineering project that ingests synthetic venue, session, and attendance CSVs via **Azure Data Factory (ADF)** into **Azure SQL**, transforms them into a star schema with idempotent **T-SQL**, and models **separate fact tables** in **Power BI (TMDL/DAX)** to prevent capacity double-counting.

![Sports Venue Utilisation Dashboard & Reconciliation](screenshots/dashboard_reconciliation.png)

---

## Architecture

```
Synthetic CSVs (venues, sessions, attendance)
        │
        ▼
Azure Blob Storage (raw/)
        │  Azure Data Factory (pl_ingest_sports_venue)
        │  3x Copy Activity (TRUNCATE + INSERT to stg.*)
        ▼
Azure SQL Staging (stg.venues, stg.sessions, stg.attendance)
        │  ADF Stored Procedure Activity: dw.usp_LoadSportsVenueWarehouse
        │  - Deduplicates attendance by (session_id, member_id)
        │  - Sets AvailableCapacity = 0 for cancelled sessions & excludes stray check-ins
        │  - Preserves zero-attendance venues in DimVenue
        ▼
Azure SQL Star Schema (dw.*)
  ├── Shared Dimensions: DimDate, DimVenue, DimProgram
  ├── Fact Table 1: FactSessionCapacity  (grain: 1 row per session)
  └── Fact Table 2: FactAttendance       (grain: 1 row per unique check-in)
        │
        ▼
Power BI Semantic Model (PBIP / TMDL + DAX Measures)
```

---

## Why Separate Fact Tables? (Interview Modelling Explanation)

If you join `FactAttendance` directly to `FactSessionCapacity` on `SessionID` (a **1-to-many** join):
1. **Capacity gets multiplied by attendee count (Fan Trap):** A 40-seat session with 32 attendees sums capacity as `32 × 40 = 1,280` instead of `40`. Across our dataset, a direct join inflated total capacity from **362** to **6,998 (19.3×)** and artificially crushed utilisation from **67.68%** down to **3.50%**.
2. **Zero-attendance venues disappear:** An inner join drops **V05 (Port Adelaide Rowing Shed)** completely, hiding 50 seats of unused capacity.

**The Fix:** Keep `FactSessionCapacity` and `FactAttendance` as **two separate fact tables** with **no direct relationship between them**, both filtering through shared conformed dimensions (`DimDate`, `DimVenue`, `DimProgram`). Each DAX measure (`[Available Capacity]`, `[Total Attendance]`) aggregates at its own grain, and `DIVIDE([Total Attendance], [Available Capacity], 0)` with `COALESCE(..., 0)` reconciles **100% to T-SQL** — including `0.00%` for zero-attendance venues.

---

## Verified Live Test Results

All pipeline runs and T-SQL tests were executed live on **Azure Data Factory** (`adf-sports-venue-kd01`) and **Azure SQL** (`sqldb-sports-venue`). Full logs are in [`tests/test_results.md`](tests/test_results.md).

| Test / Verification | Result | Status |
|---|---|---|
| **ADF Run 1** (`a185532e-f83e-11f1-aea3-7e4ff731d6e2`) | All 4 activities succeeded (3 CSV Copy + Stored Proc) | **PASS** |
| **ADF Run 2 — Idempotency** (`d7de4d22-f83e-11f1-8033-7e4ff731d6e2`) | Re-running full pipeline left all totals 100% unchanged (`245` att / `362` cap / `67.68%`) | **PASS** |
| **Duplicate attendance rows** | 249 raw → **245 clean** (3 duplicates removed + 1 cancelled-session check-in excluded) | **PASS** |
| **Cancelled sessions (`S004`, `S012`)** | `0` available capacity, `0` valid attendance | **PASS** |
| **Zero-attendance venue (`V05`)** | Preserved with `50` available capacity, `0` attendance, `0.00%` utilisation | **PASS** |
| **Broken Direct Join vs Fixed Star Schema** | Demonstrated **6,998** broken capacity (`3.50%`) vs **362** true capacity (`67.68%`) | **PASS** |

---

## Repository Structure

| Path | Description |
|---|---|
| [`data/`](data/) | Deterministic synthetic data generator (`generate_synthetic_data.py`) + `venues.csv`, `sessions.csv`, `attendance.csv` |
| [`adf/`](adf/) | Sanitized Azure Data Factory Linked Services, parameterized Datasets, and `pl_ingest_sports_venue.json` |
| [`sql/`](sql/) | `01_create_schemas_and_tables.sql`, `02_sp_load_warehouse.sql`, `03_reconciliation_and_tests.sql`, `04_double_count_demo.sql` |
| [`powerbi/`](powerbi/) | Power BI Project (`.pbip`), TMDL semantic model (tables, star-schema relationships, measures), and standalone `dax/measures.dax` |
| [`dashboard/`](dashboard/) | Interactive HTML dashboard & reconciliation report built from the verified Azure SQL outputs |
| [`tests/`](tests/) | Automated Azure SQL verification runner (`run_sql_tests.py`) and live `test_results.md` |

---

## Steps Not Run / Platform Constraints (Flagged Explicitly)

- **Power BI Desktop `.pbix` binary & Power BI Service publishing:** Not executed live because development ran on **macOS** (Power BI Desktop is Windows-only) and the student Microsoft 365 tenant (`Adelaide University`) blocks self-service Power BI / Fabric Free sign-up.
  - **Mitigation:** Delivered the complete official **Power BI Project (`.pbip` / TMDL + DAX)** semantic model ready to open directly in Power BI Desktop on Windows, plus a visual reconciliation dashboard (`dashboard/index.html`) verified 100% against live Azure SQL queries.

---

## Re-Running the Tests Yourself

```bash
AZURE_SQL_SERVER=<your-server>.database.windows.net \
AZURE_SQL_DB=sqldb-sports-venue \
AZURE_SQL_USER=sqladmin \
AZURE_SQL_PASSWORD=<your-password> \
uv run --with pymssql python tests/run_sql_tests.py --verify
```
