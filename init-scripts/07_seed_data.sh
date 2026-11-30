#!/usr/bin/env bash
# Seed data using MEDIVAULT_ENC_KEY from the environment (set in docker-compose.yml → .env)

# Expanded demo data: 2 doctors, 8 patients, 12 appointments, 8 medical records,
# 9 prescriptions, 8 invoices. Only pat_alice and pat_bob have PostgreSQL login roles
# (see 06_create_users.sh), so only they can log in to demonstrate the patient view.
# The other patients exist as data so each doctor sees several of their own patients under Row-Level Security.

set -e

psql -v ON_ERROR_STOP=1 --username "$POSTGRES_USER" --dbname "$POSTGRES_DB" <<-EOSQL
-- Doctors (staff_id 1 = dr_house, 2 = dr_wilson; both have login roles)
INSERT INTO Doctor (db_username, name, specialty) VALUES
('dr_house',  'Dr. Gregory House', 'Diagnostic Medicine'),
('dr_wilson', 'Dr. James Wilson',  'Oncology');

-- Patients (patient_id 1..8). Only pat_alice and pat_bob can log in.
INSERT INTO Patient (db_username, name, date_of_birth, phone, email, billing_address) VALUES
('pat_alice', 'Alice Martin',   '1995-04-12', '+352 621 111 222', 'alice@example.lu',  '12 Avenue de la Gare, Luxembourg'),
('pat_bob',   'Bob Schmit',     '1988-11-23', '+352 621 333 444', 'bob@example.lu',    '45 Boulevard Royal, Luxembourg'),
('pat_carol', 'Carol Weber',    '1972-02-08', '+352 621 555 666', 'carol@example.lu',  '7 Rue de Hollerich, Luxembourg'),
('pat_dave',  'Dave Thompson',  '1965-09-30', '+352 621 777 888', 'dave@example.lu',   '23 Grand-Rue, Luxembourg'),
('pat_erin',  'Erin O''Connor', '2001-07-19', '+352 621 999 000', 'erin@example.lu',   '88 Route d''Esch, Luxembourg'),
('pat_frank', 'Frank Muller',   '1958-12-03', '+352 621 212 343', 'frank@example.lu',  '5 Rue Notre-Dame, Luxembourg'),
('pat_grace', 'Grace Pereira',  '1990-05-27', '+352 621 454 565', 'grace@example.lu',  '19 Avenue Monterey, Luxembourg'),
('pat_henry', 'Henry Klein',    '1949-03-15', '+352 621 676 787', 'henry@example.lu',  '34 Boulevard Prince Henri, Luxembourg');

-- Appointments (appointment_id 1..12). staff_id 1 = House, 2 = Wilson.
-- Completed: 1-8.  Scheduled (upcoming): 9-12.
INSERT INTO Appointment (patient_id, staff_id, date_time, status) VALUES
(1, 1, '2026-11-03 09:00:00+01', 'completed'),  -- 1  Alice / House
(2, 2, '2026-11-03 10:30:00+01', 'completed'),  -- 2  Bob   / Wilson
(3, 1, '2026-11-04 09:30:00+01', 'completed'),  -- 3  Carol / House
(4, 2, '2026-11-04 11:00:00+01', 'completed'),  -- 4  Dave  / Wilson
(5, 1, '2026-11-05 14:00:00+01', 'completed'),  -- 5  Erin  / House
(6, 2, '2026-11-05 15:30:00+01', 'completed'),  -- 6  Frank / Wilson
(7, 1, '2026-11-06 08:30:00+01', 'completed'),  -- 7  Grace / House
(8, 2, '2026-11-06 16:00:00+01', 'completed'),  -- 8  Henry / Wilson
(1, 1, '2026-11-20 09:00:00+01', 'scheduled'),  -- 9  Alice / House  (follow-up)
(3, 1, '2026-11-21 10:00:00+01', 'scheduled'),  -- 10 Carol / House
(2, 2, '2026-11-20 14:00:00+01', 'scheduled'),  -- 11 Bob   / Wilson
(5, 1, '2026-11-22 11:00:00+01', 'scheduled');  -- 12 Erin  / House

-- Medical records (record_id 1..8), one per completed appointment.
-- diagnosis and notes are encrypted with pgcrypto; vital_signs stays plaintext JSONB.
INSERT INTO MedicalRecord (appointment_id, diagnosis, notes, vital_signs) VALUES
(1, pgp_sym_encrypt('Lupus ruled out; mild viral hypertension', '${MEDIVAULT_ENC_KEY}'),
    pgp_sym_encrypt('Patient reported fatigue. Follow up in 2 weeks.', '${MEDIVAULT_ENC_KEY}'),
    '{"bp": "135/85", "heart_rate": 78, "temp_c": 37.1}'::JSONB),
(2, pgp_sym_encrypt('Stage II lymphoma, in remission', '${MEDIVAULT_ENC_KEY}'),
    pgp_sym_encrypt('Continue surveillance; PET scan in 3 months.', '${MEDIVAULT_ENC_KEY}'),
    '{"bp": "128/80", "heart_rate": 72, "temp_c": 36.8}'::JSONB),
(3, pgp_sym_encrypt('Acute bronchitis', '${MEDIVAULT_ENC_KEY}'),
    pgp_sym_encrypt('Prescribed antibiotics. Rest advised.', '${MEDIVAULT_ENC_KEY}'),
    '{"bp": "122/79", "heart_rate": 84, "temp_c": 38.2}'::JSONB),
(4, pgp_sym_encrypt('Colorectal carcinoma, post-operative', '${MEDIVAULT_ENC_KEY}'),
    pgp_sym_encrypt('Chemotherapy cycle 2 of 6. Monitor bloods.', '${MEDIVAULT_ENC_KEY}'),
    '{"bp": "140/88", "heart_rate": 80, "temp_c": 36.9}'::JSONB),
(5, pgp_sym_encrypt('Migraine with aura', '${MEDIVAULT_ENC_KEY}'),
    pgp_sym_encrypt('Trigger diary recommended.', '${MEDIVAULT_ENC_KEY}'),
    '{"bp": "118/76", "heart_rate": 68, "temp_c": 36.7}'::JSONB),
(6, pgp_sym_encrypt('Prostate cancer, active surveillance', '${MEDIVAULT_ENC_KEY}'),
    pgp_sym_encrypt('PSA stable. Review in 6 months.', '${MEDIVAULT_ENC_KEY}'),
    '{"bp": "145/90", "heart_rate": 76, "temp_c": 36.6}'::JSONB),
(7, pgp_sym_encrypt('Essential hypertension', '${MEDIVAULT_ENC_KEY}'),
    pgp_sym_encrypt('Start ACE inhibitor. Lifestyle advice given.', '${MEDIVAULT_ENC_KEY}'),
    '{"bp": "150/95", "heart_rate": 82, "temp_c": 36.8}'::JSONB),
(8, pgp_sym_encrypt('Pancreatic carcinoma, palliative care', '${MEDIVAULT_ENC_KEY}'),
    pgp_sym_encrypt('Pain management plan in place.', '${MEDIVAULT_ENC_KEY}'),
    '{"bp": "110/70", "heart_rate": 88, "temp_c": 37.0}'::JSONB);

-- Prescriptions (record_id, line_no, ...). Records 1 has two lines (weak-entity demo).
INSERT INTO Prescription (record_id, line_no, medication, dosage, duration) VALUES
(1, 1, 'Ibuprofen',   '400mg', '5 days'),
(1, 2, 'Prednisone',  '10mg',  '14 days'),
(2, 1, 'Ondansetron', '8mg',   'as needed'),
(3, 1, 'Amoxicillin', '500mg', '7 days'),
(4, 1, 'Capecitabine','1250mg','14 days'),
(5, 1, 'Sumatriptan', '50mg',  'as needed'),
(6, 1, 'Tamsulosin',  '0.4mg', 'ongoing'),
(7, 1, 'Lisinopril',  '10mg',  'ongoing'),
(8, 1, 'Morphine',    '10mg',  'as needed');

-- Invoices for the completed appointments (appointment_id 1..8).
INSERT INTO Invoice (appointment_id, amount, status, issued_on) VALUES
(1,  85.00, 'paid',   '2026-11-03'),
(2, 120.00, 'unpaid', '2026-11-03'),
(3,  85.00, 'paid',   '2026-11-04'),
(4, 200.00, 'unpaid', '2026-11-04'),
(5,  85.00, 'paid',   '2026-11-05'),
(6, 150.00, 'unpaid', '2026-11-05'),
(7,  95.00, 'paid',   '2026-11-06'),
(8, 175.00, 'unpaid', '2026-11-06');
EOSQL
