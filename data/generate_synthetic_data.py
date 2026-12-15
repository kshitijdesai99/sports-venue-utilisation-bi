"""Generate deterministic synthetic CSV data for Sports Venue Utilisation BI project.

Includes explicit edge cases required for testing:
1. Duplicate attendance rows (exact duplicate + same member double check-in on same session)
2. Cancelled sessions (excluded from Available Capacity; stray check-in on cancelled session excluded)
3. Venue with zero attendance (V05 - Port Adelaide Rowing Shed has active sessions & capacity, 0 attendance)
"""

import csv
import os
import random
from datetime import datetime, timedelta

OUT_DIR = os.path.dirname(os.path.abspath(__file__))
RNG = random.Random(42)

VENUES = [
    ("V01", "Adelaide Aquatic Centre", "Indoor Pool", "Adelaide CBD", 40),
    ("V02", "Parklands Sports Arena", "Multi-Purpose Hall", "North Adelaide", 30),
    ("V03", "Glenelg Tennis Hub", "Outdoor Courts", "Glenelg", 16),
    ("V04", "Norwood Fitness Studio", "Group Studio", "Norwood", 20),
    ("V05", "Port Adelaide Rowing Shed", "Waterfront Facility", "Port Adelaide", 25),  # Edge Case 3: No attendance
]

# (session_id, venue_id, program_name, session_date, start_time, capacity, status)
SESSIONS = [
    ("S001", "V01", "Swimming",     "2026-11-02", "07:00", 40, "Completed"),
    ("S002", "V01", "Swimming",     "2026-11-04", "07:00", 40, "Completed"),
    ("S003", "V01", "Aqua Fitness", "2026-11-06", "09:00", 30, "Completed"),
    ("S004", "V01", "Swimming",     "2026-11-09", "07:00", 40, "Cancelled"),  # Edge Case 2: Cancelled session (with stray check-in)
    ("S005", "V02", "Basketball",   "2026-11-02", "18:00", 30, "Completed"),
    ("S006", "V02", "Basketball",   "2026-11-05", "18:00", 30, "Completed"),
    ("S007", "V02", "Volleyball",   "2026-11-08", "16:00", 24, "Completed"),
    ("S008", "V02", "Basketball",   "2026-11-10", "18:00", 30, "Completed"),
    ("S009", "V03", "Tennis",       "2026-11-03", "17:00", 16, "Completed"),
    ("S010", "V03", "Tennis",       "2026-11-06", "17:00", 16, "Completed"),
    ("S011", "V03", "Tennis",       "2026-11-09", "17:00", 16, "Completed"),
    ("S012", "V03", "Tennis",       "2026-11-11", "17:00", 16, "Cancelled"),  # Edge Case 2: Cancelled session (no check-ins)
    ("S013", "V04", "HIIT Fitness", "2026-11-03", "06:30", 20, "Completed"),
    ("S014", "V04", "HIIT Fitness", "2026-11-07", "08:00", 20, "Completed"),
    ("S015", "V05", "Rowing",       "2026-11-04", "06:00", 25, "Completed"),  # Edge Case 3: Venue with 0 attendance
    ("S016", "V05", "Rowing",       "2026-11-11", "06:00", 25, "Completed"),  # Edge Case 3: Venue with 0 attendance
]

# Deterministic realistic attendance counts per active session (excluding V05 and Cancelled sessions)
TARGET_ATTENDANCE = {
    "S001": 32,
    "S002": 28,
    "S003": 24,
    "S005": 26,
    "S006": 22,
    "S007": 18,
    "S008": 25,
    "S009": 12,
    "S010": 14,
    "S011": 10,
    "S013": 16,
    "S014": 18,
}


def main():
    # 1. venues.csv
    with open(os.path.join(OUT_DIR, "venues.csv"), "w", newline="") as f:
        w = csv.writer(f)
        w.writerow(["venue_id", "venue_name", "venue_type", "suburb", "default_capacity"])
        w.writerows(VENUES)

    # 2. sessions.csv
    with open(os.path.join(OUT_DIR, "sessions.csv"), "w", newline="") as f:
        w = csv.writer(f)
        w.writerow(["session_id", "venue_id", "program_name", "session_date", "start_time", "capacity", "status"])
        w.writerows(SESSIONS)

    # 3. attendance.csv
    rows = []
    att_seq = 1
    session_map = {s[0]: s for s in SESSIONS}

    for sid, count in TARGET_ATTENDANCE.items():
        s = session_map[sid]
        base_dt = datetime.strptime(f"{s[3]} {s[4]}", "%Y-%m-%d %H:%M")
        members = RNG.sample(range(100, 350), count)
        for m in members:
            offset_min = RNG.randint(-12, 8)
            ts = (base_dt + timedelta(minutes=offset_min)).strftime("%Y-%m-%d %H:%M:%S")
            rows.append((f"A{att_seq:04d}", sid, f"M{m}", ts, "CheckedIn"))
            att_seq += 1

    # EDGE CASE 1a: Exact duplicate row (same attendance_id, session_id, member_id, timestamp)
    rows.append(rows[0])

    # EDGE CASE 1b: Double turnstile scan (same session_id + member_id, 2 minutes later, new attendance_id)
    dup_ref_1 = next(r for r in rows if r[1] == "S002")
    dt1 = datetime.strptime(dup_ref_1[3], "%Y-%m-%d %H:%M:%S") + timedelta(minutes=2)
    rows.append((f"A{att_seq:04d}", dup_ref_1[1], dup_ref_1[2], dt1.strftime("%Y-%m-%d %H:%M:%S"), "CheckedIn"))
    att_seq += 1

    # EDGE CASE 1c: Another double scan on S005
    dup_ref_2 = next(r for r in rows if r[1] == "S005")
    dt2 = datetime.strptime(dup_ref_2[3], "%Y-%m-%d %H:%M:%S") + timedelta(minutes=3)
    rows.append((f"A{att_seq:04d}", dup_ref_2[1], dup_ref_2[2], dt2.strftime("%Y-%m-%d %H:%M:%S"), "CheckedIn"))
    att_seq += 1

    # EDGE CASE 2 (stray check-in): Member scanned in on cancelled session S004
    rows.append((f"A{att_seq:04d}", "S004", "M199", "2026-11-09 06:55:00", "CheckedIn"))

    with open(os.path.join(OUT_DIR, "attendance.csv"), "w", newline="") as f:
        w = csv.writer(f)
        w.writerow(["attendance_id", "session_id", "member_id", "checkin_timestamp", "attendance_status"])
        w.writerows(rows)

    print(f"Generated venues.csv ({len(VENUES)} rows)")
    print(f"Generated sessions.csv ({len(SESSIONS)} rows)")
    print(f"Generated attendance.csv ({len(rows)} raw rows: {sum(TARGET_ATTENDANCE.values())} valid + 3 duplicates + 1 cancelled-session check-in)")


if __name__ == "__main__":
    main()
