# Live Execution & Test Results

Executed live against **Azure Data Factory** (`adf-sports-venue-kd01`) and **Azure SQL Database** (`sql-sports-venue-kd01.database.windows.net` / `sqldb-sports-venue`) in `japaneast`.

---

## 1. Azure Data Factory Pipeline Runs (`pl_ingest_sports_venue`)

### Run 1 — Initial Load (`a185532e-f83e-11f1-aea3-7e4ff731d6e2`)
| Activity | Status | Duration (ms) |
|---|---|---:|
| `Copy_Venues_CSV_to_Stg` | **Succeeded** | 21,189 |
| `Copy_Sessions_CSV_to_Stg` | **Succeeded** | 21,870 |
| `Copy_Attendance_CSV_to_Stg` | **Succeeded** | 21,428 |
| `Exec_Load_Warehouse_SP` | **Succeeded** | 11,227 |

### Run 2 — Idempotency Re-Run (`d7de4d22-f83e-11f1-8033-7e4ff731d6e2`)
| Activity | Status | Duration (ms) |
|---|---|---:|
| `Copy_Venues_CSV_to_Stg` | **Succeeded** | 18,628 |
| `Copy_Sessions_CSV_to_Stg` | **Succeeded** | 14,661 |
| `Copy_Attendance_CSV_to_Stg` | **Succeeded** | 14,929 |
| `Exec_Load_Warehouse_SP` | **Succeeded** | 3,742 |

---

## 2. Automated Edge-Case & Idempotency Assertions

| Test Case | Run 1 Result | Run 2 Result | Status |
|---|---|---|---|
| **Test 1: Duplicate attendance rows deduplicated** (249 raw → 245 clean: 3 duplicates removed + 1 cancelled-session check-in excluded) | 249 raw → **245 clean** | 249 raw → **245 clean** | **PASS** |
| **Test 2: Cancelled sessions (`S004`, `S012`) excluded from capacity & attendance** | `0` avail cap / `0` att | `0` avail cap / `0` att | **PASS** |
| **Test 3: Zero-attendance venue (`V05` — Port Adelaide Rowing Shed) preserved** | `50` avail cap / `0` att / `0.00%` | `50` avail cap / `0` att / `0.00%` | **PASS** |
| **Test 4: ADF Pipeline Idempotency** (re-running full pipeline leaves all totals unchanged) | `245` att / `362` cap / `67.68%` | `245` att / `362` cap / `67.68%` | **PASS** |

---

## 3. T-SQL ↔ Power BI Reconciliation (By Venue)

| VenueID | VenueName | Sessions | Cancelled | Available Capacity | Clean Attendance | Utilisation % |
|---|---|---:|---:|---:|---:|---:|
| `V01` | Adelaide Aquatic Centre | 4 | 1 | 110 | 84 | **76.36%** |
| `V02` | Parklands Sports Arena | 4 | 0 | 114 | 91 | **79.82%** |
| `V03` | Glenelg Tennis Hub | 4 | 1 | 48 | 36 | **75.00%** |
| `V04` | Norwood Fitness Studio | 2 | 0 | 40 | 34 | **85.00%** |
| `V05` | Port Adelaide Rowing Shed | 2 | 0 | 50 | 0 | **0.00%** |
| **Total** | **All Venues** | **16** | **2** | **362** | **245** | **67.68%** |

---

## 4. Fan-Trap / Double-Counting Demonstration (Broken Direct Join vs Fixed Star Schema)

Joining `FactAttendance` directly to `FactSessionCapacity` repeats each session's capacity once per attendee row (**19.3× inflation overall**) and drops zero-attendance venues (`V05`) on an inner join:

| VenueID | VenueName | Broken Capacity (Direct Join) | Fixed Capacity (Star Schema) | Broken Utilisation % | Fixed Utilisation % |
|---|---|---:|---:|---:|---:|
| `V01` | Adelaide Aquatic Centre | 3,120 *(28.4×)* | 110 | 2.69% | **76.36%** |
| `V02` | Parklands Sports Arena | 2,622 *(23.0×)* | 114 | 3.47% | **79.82%** |
| `V03` | Glenelg Tennis Hub | 576 *(12.0×)* | 48 | 6.25% | **75.00%** |
| `V04` | Norwood Fitness Studio | 680 *(17.0×)* | 40 | 5.00% | **85.00%** |
| `V05` | Port Adelaide Rowing Shed | *DROPPED* | 50 | *N/A* | **0.00%** |
| **Total** | **All Venues** | **6,998** *(19.3×)* | **362** | **3.50%** | **67.68%** |
