-- ============================================================
-- 02_rules_views.sql  |  Aturan deteksi (mencocokkan beberapa sumber data) dan pemberian skor
-- Dijalankan otomatis oleh scripts/build_db.py setelah data terisi.
-- ============================================================

DROP VIEW IF EXISTS risk_register;
DROP VIEW IF EXISTS v_kri_monthly;
DROP VIEW IF EXISTS claim_alerts;
DROP VIEW IF EXISTS all_flags;
DROP VIEW IF EXISTS r6_after_resign;
DROP VIEW IF EXISTS r5_below_limit;
DROP VIEW IF EXISTS r4_high_frequency;
DROP VIEW IF EXISTS r3_amount_outlier;
DROP VIEW IF EXISTS r2_inpatient_but_present;
DROP VIEW IF EXISTS r1_duplicate;
DROP VIEW IF EXISTS v_claims_enriched;

-- ---------- 0. tabel gabungan: klaim + karyawan + pasien + penyedia layanan (4 tabel disambung) ----------
CREATE VIEW v_claims_enriched AS
SELECT c.claim_id, c.emp_id, e.department, e.site, c.patient_id, p.relation,
       c.provider_id, v.provider_name, v.provider_type, v.is_partner,
       c.claim_type, c.diagnosis_code, c.service_start, c.service_end,
       c.submitted_date, c.amount, c.status,
       SUBSTR(c.service_start, 1, 7) AS month
FROM claims c
JOIN employees e ON e.emp_id = c.emp_id
JOIN patients  p ON p.patient_id = c.patient_id
JOIN providers v ON v.provider_id = c.provider_id;

-- ---------- R1: klaim ganda (window function) ----------
-- Dua klaim dengan karyawan, pasien, penyedia layanan, tanggal, dan nilai yang sama.
-- Yang ditandai hanya salinan yang masuk belakangan.
CREATE VIEW r1_duplicate AS
SELECT claim_id, 'R1' AS rule_id
FROM (
    SELECT claim_id,
           COUNT(*) OVER w AS n_same,
           ROW_NUMBER() OVER (PARTITION BY emp_id, patient_id, provider_id,
                                           service_start, amount
                              ORDER BY submitted_date, claim_id) AS rn
    FROM claims
    WINDOW w AS (PARTITION BY emp_id, patient_id, provider_id,
                              service_start, amount)
)
WHERE n_same > 1 AND rn > 1;

-- ---------- R2: rawat inap tapi hadir kerja (JOIN klaim x absensi) ----------
CREATE VIEW r2_inpatient_but_present AS
SELECT c.claim_id, 'R2' AS rule_id
FROM claims c
JOIN patients p   ON p.patient_id = c.patient_id
JOIN attendance a ON a.emp_id = c.emp_id
                 AND a.work_date BETWEEN c.service_start AND c.service_end
WHERE c.claim_type = 'Rawat Inap'
  AND p.relation   = 'Diri Sendiri'
  AND a.status IN ('Hadir', 'Dinas')
GROUP BY c.claim_id
HAVING COUNT(*) >= 2;

-- ---------- R3: nilai klaim ekstrem (tabel sementara WITH + statistik per jenis klaim) ----------
-- SQLite tidak punya fungsi simpangan baku, jadi dihitung dengan rumus: akar dari (rata-rata kuadrat dikurangi kuadrat rata-rata)
CREATE VIEW r3_amount_outlier AS
WITH stats AS (
    SELECT claim_type,
           AVG(amount) AS mu,
           SQRT(AVG(amount * amount * 1.0) - AVG(amount) * AVG(amount)) AS sd
    FROM claims
    GROUP BY claim_type
)
SELECT c.claim_id, 'R3' AS rule_id
FROM claims c
JOIN stats s ON s.claim_type = c.claim_type
WHERE c.amount > s.mu + 3 * s.sd;

-- ---------- R4: 6 klaim atau lebih dalam 30 hari (window function dengan rentang bergerak) ----------
CREATE VIEW r4_high_frequency AS
SELECT claim_id, 'R4' AS rule_id
FROM (
    SELECT claim_id,
           COUNT(*) OVER (PARTITION BY emp_id
                          ORDER BY JULIANDAY(service_start)
                          RANGE BETWEEN 29 PRECEDING AND CURRENT ROW) AS n_30d
    FROM claims
)
WHERE n_30d >= 6;

-- ---------- R5: nilai klaim 95% sampai 100% dari batas persetujuan ----------
CREATE VIEW r5_below_limit AS
SELECT c.claim_id, 'R5' AS rule_id
FROM claims c
JOIN claim_limits l ON l.claim_type = c.claim_type
WHERE c.amount BETWEEN 0.95 * l.approval_limit AND l.approval_limit;

-- ---------- R6: klaim setelah tanggal berhenti bekerja (resign) ----------
CREATE VIEW r6_after_resign AS
SELECT c.claim_id, 'R6' AS rule_id
FROM claims c
JOIN employees e ON e.emp_id = c.emp_id
WHERE e.resign_date IS NOT NULL
  AND c.service_start > e.resign_date;

-- ---------- gabungan semua tanda curiga (flag) dari keenam aturan ----------
CREATE VIEW all_flags AS
SELECT * FROM r1_duplicate
UNION ALL SELECT * FROM r2_inpatient_but_present
UNION ALL SELECT * FROM r3_amount_outlier
UNION ALL SELECT * FROM r4_high_frequency
UNION ALL SELECT * FROM r5_below_limit
UNION ALL SELECT * FROM r6_after_resign;

-- ---------- skor peringatan (alert) per klaim ----------
CREATE VIEW claim_alerts AS
SELECT f.claim_id,
       GROUP_CONCAT(f.rule_id, ',') AS rules_hit,
       COUNT(*)                     AS n_rules,
       SUM(r.weight)                AS score,
       CASE WHEN SUM(r.weight) >= 60 THEN 'High'
            WHEN SUM(r.weight) >= 30 THEN 'Medium'
            ELSE 'Low' END          AS alert_level
FROM all_flags f
JOIN rule_catalog r ON r.rule_id = f.rule_id
GROUP BY f.claim_id;

-- ---------- Indikator risiko utama (Key Risk Indicator) bulanan: persentase kebocoran dan status Hijau/Kuning/Merah ----------
CREATE VIEW v_kri_monthly AS
WITH m AS (
    SELECT SUBSTR(c.service_start, 1, 7) AS month,
           COUNT(*)                                                AS total_claims,
           SUM(c.amount)                                           AS total_amount,
           COUNT(a.claim_id)                                       AS flagged_claims,
           SUM(CASE WHEN a.claim_id IS NOT NULL THEN c.amount ELSE 0 END) AS flagged_amount
    FROM claims c
    LEFT JOIN claim_alerts a ON a.claim_id = c.claim_id
    GROUP BY 1
)
SELECT m.*,
       ROUND(100.0 * flagged_amount / total_amount, 2) AS leakage_pct,
       CASE WHEN 100.0 * flagged_amount / total_amount <= t.green_max  THEN 'Hijau'
            WHEN 100.0 * flagged_amount / total_amount <= t.yellow_max THEN 'Kuning'
            ELSE 'Merah' END AS kri_status
FROM m
CROSS JOIN kri_thresholds t
WHERE t.kri_name = 'leakage_pct';

-- ---------- Daftar risiko (risk register): kemungkinan (likelihood) x dampak (impact), skala 1 sampai 5 ----------
-- Kemungkinan = rata-rata kejadian per bulan; dampak = total nilai klaim yang ditandai.
-- Batas ini hanya contoh; di perusahaan nyata ditetapkan dari tingkat risiko yang sanggup ditanggung (risk appetite).
CREATE VIEW risk_register AS
WITH agg AS (
    SELECT f.rule_id,
           COUNT(*)                         AS n_events,
           ROUND(COUNT(*) / 10.0, 1)        AS events_per_month,
           SUM(c.amount)                    AS exposure_idr
    FROM all_flags f
    JOIN claims c ON c.claim_id = f.claim_id
    GROUP BY f.rule_id
), scored AS (
    SELECT a.*,
           CASE WHEN events_per_month < 1  THEN 1
                WHEN events_per_month < 2  THEN 2
                WHEN events_per_month < 4  THEN 3
                WHEN events_per_month < 8  THEN 4 ELSE 5 END AS likelihood,
           CASE WHEN exposure_idr < 20000000  THEN 1
                WHEN exposure_idr < 50000000  THEN 2
                WHEN exposure_idr < 100000000 THEN 3
                WHEN exposure_idr < 200000000 THEN 4 ELSE 5 END AS impact
    FROM agg a
)
SELECT r.rule_id AS risk_id, r.risk_event, s.n_events, s.exposure_idr,
       s.likelihood, s.impact, s.likelihood * s.impact AS risk_score,
       CASE WHEN s.likelihood * s.impact >= 15 THEN 'Tinggi'
            WHEN s.likelihood * s.impact >= 8  THEN 'Sedang'
            ELSE 'Rendah' END AS risk_rating,
       r.mitigation, r.risk_owner
FROM scored s
JOIN rule_catalog r ON r.rule_id = s.rule_id;
