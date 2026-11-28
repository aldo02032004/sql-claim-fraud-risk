-- ============================================================
-- 01_schema.sql  |  Proyek: Medical Claim Fraud & Risk Monitoring
-- DATA SINTETIS (bukan data perusahaan sungguhan)
-- ============================================================
PRAGMA foreign_keys = ON;

DROP TABLE IF EXISTS ground_truth;
DROP TABLE IF EXISTS claims;
DROP TABLE IF EXISTS attendance;
DROP TABLE IF EXISTS patients;
DROP TABLE IF EXISTS providers;
DROP TABLE IF EXISTS employees;
DROP TABLE IF EXISTS claim_limits;
DROP TABLE IF EXISTS rule_catalog;
DROP TABLE IF EXISTS kri_thresholds;

CREATE TABLE employees (
    emp_id       TEXT PRIMARY KEY,
    emp_name     TEXT NOT NULL,
    department   TEXT NOT NULL,
    site         TEXT NOT NULL,
    grade        INTEGER,
    hire_date    TEXT NOT NULL,          -- format YYYY-MM-DD
    resign_date  TEXT                    -- NULL = masih aktif
);

CREATE TABLE patients (                  -- karyawan + keluarga yang ditanggung
    patient_id   TEXT PRIMARY KEY,
    emp_id       TEXT NOT NULL REFERENCES employees(emp_id),
    relation     TEXT NOT NULL           -- Diri Sendiri / Pasangan / Anak
);

CREATE TABLE providers (
    provider_id   TEXT PRIMARY KEY,
    provider_name TEXT NOT NULL,
    provider_type TEXT NOT NULL,         -- RS / Klinik / Apotek / Optik
    city          TEXT NOT NULL,
    is_partner    INTEGER NOT NULL       -- 1 = rekanan resmi, 0 = non-rekanan
);

CREATE TABLE claims (
    claim_id       TEXT PRIMARY KEY,
    emp_id         TEXT NOT NULL REFERENCES employees(emp_id),
    patient_id     TEXT NOT NULL REFERENCES patients(patient_id),
    provider_id    TEXT NOT NULL REFERENCES providers(provider_id),
    claim_type     TEXT NOT NULL,        -- Rawat Jalan / Rawat Inap / Obat / Kacamata
    diagnosis_code TEXT,
    service_start  TEXT NOT NULL,
    service_end    TEXT NOT NULL,
    submitted_date TEXT NOT NULL,
    amount         INTEGER NOT NULL,     -- Rupiah
    status         TEXT NOT NULL         -- Disetujui / Menunggu / Ditolak
);

CREATE TABLE attendance (
    emp_id    TEXT NOT NULL REFERENCES employees(emp_id),
    work_date TEXT NOT NULL,
    status    TEXT NOT NULL,             -- Hadir / Cuti / Sakit / Dinas / Off
    PRIMARY KEY (emp_id, work_date)
);

-- ---------- tabel referensi / parameter ----------
CREATE TABLE claim_limits (
    claim_type     TEXT PRIMARY KEY,
    approval_limit INTEGER NOT NULL      -- di atas ini butuh persetujuan atasan
);

CREATE TABLE rule_catalog (
    rule_id     TEXT PRIMARY KEY,
    rule_name   TEXT NOT NULL,
    weight      INTEGER NOT NULL,        -- bobot skor alert
    risk_event  TEXT NOT NULL,           -- bahasa risk register
    mitigation  TEXT NOT NULL,
    risk_owner  TEXT NOT NULL
);

CREATE TABLE kri_thresholds (
    kri_name   TEXT PRIMARY KEY,
    green_max  REAL NOT NULL,
    yellow_max REAL NOT NULL             -- di atas yellow_max = merah
);

-- hanya untuk data sintetis: kunci jawaban untuk menguji aturan
CREATE TABLE ground_truth (
    claim_id TEXT NOT NULL,
    rule_id  TEXT NOT NULL
);

CREATE INDEX idx_claims_emp   ON claims(emp_id, service_start);
CREATE INDEX idx_claims_prov  ON claims(provider_id);
CREATE INDEX idx_att_date     ON attendance(emp_id, work_date);

INSERT INTO claim_limits VALUES
 ('Rawat Jalan', 1000000),
 ('Obat',          750000),
 ('Kacamata',     1500000),
 ('Rawat Inap',  15000000);

INSERT INTO rule_catalog VALUES
 ('R1','Klaim ganda',                    40,'Pembayaran ganda atas satu layanan medis','Validasi otomatis duplikat sebelum pembayaran','Finance'),
 ('R2','Rawat inap tapi hadir kerja',    50,'Klaim rawat inap fiktif / tidak sesuai kehadiran','Cross-check absensi dan surat dokter','HR & GA'),
 ('R3','Nominal ekstrem (outlier)',      30,'Penggelembungan nilai klaim','Review manual klaim di atas batas statistik','Finance'),
 ('R4','Frekuensi klaim tinggi',         25,'Penyalahgunaan benefit berulang','Batas frekuensi dan audit penyedia layanan','HR & GA'),
 ('R5','Nominal tepat di bawah limit',   20,'Pemecahan klaim untuk menghindari persetujuan','Penurunan limit approval dan review pola','Finance'),
 ('R6','Klaim setelah resign',           60,'Klaim oleh karyawan yang sudah tidak aktif','Sinkronisasi data HRIS dan klaim harian','HR & GA');

-- KRI: kebocoran klaim = nilai klaim ter-flag / total nilai klaim (persen)
INSERT INTO kri_thresholds VALUES ('leakage_pct', 5.0, 10.0);
