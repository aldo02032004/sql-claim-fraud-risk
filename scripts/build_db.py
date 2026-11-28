"""
build_db.py
Membuat database SQLite SINTETIS (claims.db) untuk proyek
"Medical Claim Fraud & Risk Monitoring" ala perusahaan tambang batubara.
Semua nama, angka, dan kejadian fiktif. Anomali sengaja disisipkan
supaya aturan SQL punya sesuatu untuk dideteksi.

Jalankan dari root repo:  python scripts/build_db.py
Hasil: claims.db (tabel + data sintetis + view aturan dari sql/02_rules_views.sql).
"""
import os
import random
import sqlite3
from datetime import date, timedelta

random.seed(42)
BASE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))   # root repo
DB = os.path.join(BASE, "claims.db")

START, END = date(2026, 1, 1), date(2026, 10, 31)
SITES = ["Tanjung Redeb", "Gunung Tabur", "Sambarata", "Lati"]
SITE_W = [30, 25, 25, 20]
DEPTS = ["Mining Operation", "Maintenance", "HSE", "Logistics",
         "Finance", "HR & GA", "IT"]
DEPT_W = [35, 25, 8, 12, 6, 7, 7]
DX = ["J06", "K30", "M54", "A09", "I10", "Z01"]


def d(x):
    return x.isoformat()


def rand_date(a, b):
    return a + timedelta(days=random.randint(0, (b - a).days))


def money(x, step=1000):
    return int(round(x / step) * step)


if os.path.exists(DB):
    os.remove(DB)
con = sqlite3.connect(DB)
con.executescript(open(os.path.join(BASE, "sql", "01_schema.sql"), encoding="utf-8").read())

# ---------------- employees ----------------
employees = []
for i in range(1, 401):
    emp_id = f"E{i:04d}"
    hire = rand_date(date(2012, 1, 1), date(2025, 12, 31))
    employees.append({
        "id": emp_id,
        "name": f"Karyawan {i:04d}",
        "dept": random.choices(DEPTS, DEPT_W)[0],
        "site": random.choices(SITES, SITE_W)[0],
        "grade": random.randint(1, 8),
        "hire": hire,
        "resign": None,
    })
# 14 karyawan resign antara Feb-Jul 2026
for e in random.sample(employees, 14):
    e["resign"] = rand_date(date(2026, 2, 1), date(2026, 7, 31))
con.executemany(
    "INSERT INTO employees VALUES (?,?,?,?,?,?,?)",
    [(e["id"], e["name"], e["dept"], e["site"], e["grade"], d(e["hire"]),
      d(e["resign"]) if e["resign"] else None) for e in employees])

# ---------------- patients ----------------
patients = []          # (patient_id, emp_id, relation)
pat_by_emp = {}
for e in employees:
    plist = [(f"{e['id']}-0", e["id"], "Diri Sendiri")]
    if random.random() < 0.6:
        plist.append((f"{e['id']}-1", e["id"], "Pasangan"))
    for k in range(random.choice([0, 0, 1, 2, 3])):
        plist.append((f"{e['id']}-{k + 2}", e["id"], "Anak"))
    patients += plist
    pat_by_emp[e["id"]] = plist
con.executemany("INSERT INTO patients VALUES (?,?,?)", patients)

# ---------------- providers ----------------
cities = ["Tanjung Redeb", "Samarinda", "Balikpapan", "Gunung Tabur", "Tarakan"]
providers = []
specs = [("RS", 12), ("Klinik", 14), ("Apotek", 8), ("Optik", 6)]
n = 0
for ptype, cnt in specs:
    for _ in range(cnt):
        n += 1
        providers.append((f"PRV-{n:03d}", f"{ptype} Fiktif {n:02d}", ptype,
                          random.choice(cities),
                          1 if random.random() < 0.75 else 0))
con.executemany("INSERT INTO providers VALUES (?,?,?,?,?)", providers)
prov_by_type = {}
for p in providers:
    prov_by_type.setdefault(p[2], []).append(p[0])
HOT_PROVIDER = prov_by_type["Klinik"][2]      # klinik "langganan" pelaku R4

# ---------------- attendance (di memori dulu) ----------------
att = {}
day = START
all_days = []
while day <= END:
    all_days.append(day)
    day += timedelta(days=1)
for e in employees:
    for day in all_days:
        if day < e["hire"]:
            continue
        if e["resign"] and day > e["resign"]:
            continue
        if day.weekday() == 6:
            s = "Off"
        else:
            r = random.random()
            s = ("Cuti" if r < 0.03 else "Sakit" if r < 0.045
                 else "Dinas" if r < 0.065 else "Hadir")
        att[(e["id"], day)] = s

# ---------------- claims ----------------
claims = []
truth = []
counter = [0]
emp_map = {e["id"]: e for e in employees}


def add_claim(emp, patient, provider, ctype, dx, s, e_, amount,
              submitted=None, status=None, rule=None):
    counter[0] += 1
    cid = f"CLM-{counter[0]:06d}"
    if submitted is None:
        submitted = e_ + timedelta(days=random.randint(1, 14))
    if status is None:
        status = random.choices(["Disetujui", "Menunggu", "Ditolak"],
                                [93, 4, 3])[0]
    claims.append([cid, emp, patient, provider, ctype, dx,
                   d(s), d(e_), d(submitted), amount, status])
    if rule:
        truth.append((cid, rule))
    return cid


def last_active(emp):
    return emp["resign"] or END


def normal_amount(ctype):
    if ctype == "Rawat Jalan":
        return money(random.triangular(150_000, 900_000, 350_000))
    if ctype == "Obat":
        return money(random.triangular(50_000, 600_000, 200_000))
    if ctype == "Kacamata":
        return money(random.triangular(500_000, 1_400_000, 900_000))
    return money(random.triangular(3_000_000, 14_000_000, 7_000_000))


def provider_for(ctype):
    ptype = {"Rawat Jalan": random.choice(["Klinik", "RS"]), "Obat": "Apotek",
             "Kacamata": "Optik", "Rawat Inap": "RS"}[ctype]
    pool = prov_by_type[ptype]
    partners = [p[0] for p in providers if p[2] == ptype and p[4] == 1]
    return random.choice(partners) if random.random() < 0.85 else random.choice(pool)


# 1) klaim normal
for e in employees:
    for m in range(1, 11):
        m_start = date(2026, m, 1)
        m_end = (date(2026, m + 1, 1) - timedelta(days=1)) if m < 12 else END
        m_end = min(m_end, END)
        n_claims = random.choices([0, 1, 2, 3, 4], [45, 33, 15, 6, 1])[0]
        for _ in range(n_claims):
            lo = max(m_start, e["hire"])
            hi = min(m_end, last_active(e))
            if lo > hi:
                continue
            ctype = random.choices(
                ["Rawat Jalan", "Obat", "Kacamata", "Rawat Inap"],
                [60, 28, 5, 7])[0]
            pat = random.choice(pat_by_emp[e["id"]])
            s = rand_date(lo, hi)
            stay = 1
            if ctype == "Rawat Inap":
                stay = random.randint(2, 6)
                if s + timedelta(days=stay - 1) > min(END, last_active(e)):
                    ctype = "Rawat Jalan"
                    stay = 1
            en = s + timedelta(days=stay - 1)
            if ctype == "Rawat Inap" and pat[2] == "Diri Sendiri":
                for k in range(stay):          # karyawan memang tidak masuk
                    key = (e["id"], s + timedelta(days=k))
                    if key in att:
                        att[key] = random.choice(["Sakit", "Sakit", "Cuti"])
            add_claim(e["id"], pat[0], provider_for(ctype), ctype,
                      random.choice(DX) if ctype != "Kacamata" else "H52",
                      s, en, normal_amount(ctype))

normal_pool = [c for c in claims if c[4] in ("Rawat Jalan", "Obat")]

# 2) R1 klaim ganda (30)
for src in random.sample(normal_pool, 30):
    s = date.fromisoformat(src[6])
    sub = date.fromisoformat(src[8]) + timedelta(days=random.randint(1, 3))
    add_claim(src[1], src[2], src[3], src[4], src[5], s, s, src[9],
              submitted=sub, status="Disetujui", rule="R1")

# 3) R2 rawat inap tapi hadir kerja (25)
active = [e for e in employees if not e["resign"]]
for _ in range(25):
    e = random.choice(active)
    while True:
        s = rand_date(date(2026, 2, 1), date(2026, 9, 15))
        stay = random.randint(3, 5)
        days = [s + timedelta(days=k) for k in range(stay)]
        if sum(att.get((e["id"], x)) in ("Hadir", "Dinas") for x in days) >= 3:
            break
    add_claim(e["id"], f"{e['id']}-0", provider_for("Rawat Inap"), "Rawat Inap",
              random.choice(DX), s, days[-1], normal_amount("Rawat Inap"),
              status="Disetujui", rule="R2")

# 4) R3 nominal ekstrem (20)
for _ in range(12):
    e = random.choice(active)
    s = rand_date(date(2026, 1, 5), date(2026, 10, 20))
    add_claim(e["id"], f"{e['id']}-0", provider_for("Rawat Jalan"), "Rawat Jalan",
              random.choice(DX), s, s, money(random.uniform(5_000_000, 9_000_000)),
              status="Disetujui", rule="R3")
for _ in range(8):
    e = random.choice(active)
    s = rand_date(date(2026, 1, 5), date(2026, 10, 20))
    add_claim(e["id"], f"{e['id']}-0", provider_for("Obat"), "Obat",
              random.choice(DX), s, s, money(random.uniform(3_000_000, 5_000_000)),
              status="Disetujui", rule="R3")

# 5) R4 frekuensi tinggi: 6 karyawan x 9 klaim dalam 25 hari di klinik yang sama
for e in random.sample(active, 6):
    base = rand_date(date(2026, 2, 1), date(2026, 8, 31))
    days = sorted(random.sample(range(0, 25), 9))
    for k in days:
        s = base + timedelta(days=k)
        pat = random.choice(pat_by_emp[e["id"]])
        add_claim(e["id"], pat[0], HOT_PROVIDER, "Rawat Jalan", random.choice(DX),
                  s, s, money(random.uniform(300_000, 700_000)),
                  status="Disetujui", rule="R4")

# 6) R5 nominal tepat di bawah limit Rawat Jalan (Rp 1.000.000): 25 klaim, 5 pelaku
for e in random.sample(active, 5):
    for _ in range(5):
        s = rand_date(date(2026, 1, 5), date(2026, 10, 20))
        pat = random.choice(pat_by_emp[e["id"]])
        add_claim(e["id"], pat[0], provider_for("Rawat Jalan"), "Rawat Jalan",
                  random.choice(DX), s, s, money(random.uniform(960_000, 999_000)),
                  status="Disetujui", rule="R5")

# 7) R6 klaim setelah resign (18)
resigned = [e for e in employees if e["resign"]]
for _ in range(18):
    e = random.choice(resigned)
    lo = e["resign"] + timedelta(days=15)
    hi = min(END, e["resign"] + timedelta(days=120))
    if lo > hi:
        lo = hi = min(END, e["resign"] + timedelta(days=5))
    s = rand_date(lo, hi)
    ctype = random.choice(["Rawat Jalan", "Obat"])
    add_claim(e["id"], f"{e['id']}-0", provider_for(ctype), ctype,
              random.choice(DX), s, s, normal_amount(ctype),
              status="Disetujui", rule="R6")

# ---------------- tulis ke DB ----------------
con.executemany("INSERT INTO claims VALUES (?,?,?,?,?,?,?,?,?,?,?)", claims)
con.executemany("INSERT INTO attendance VALUES (?,?,?)",
                [(k[0], d(k[1]), v) for k, v in att.items()])
con.executemany("INSERT INTO ground_truth VALUES (?,?)", truth)
con.commit()

for t in ["employees", "patients", "providers", "claims", "attendance", "ground_truth"]:
    print(f"{t:13s}", con.execute(f"SELECT COUNT(*) FROM {t}").fetchone()[0])
con.executescript(open(os.path.join(BASE, "sql", "02_rules_views.sql"), encoding="utf-8").read())
con.commit()
print("SQLite versi", sqlite3.sqlite_version, "-> claims.db siap")
con.close()
