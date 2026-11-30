#!/usr/bin/env bash
# Seed data using MEDIVAULT_ENC_KEY from the environment (set in docker-compose.yml → .env)

# Expanded demo data: 5 doctors, 20 patients, 32 appointments, 22 medical records,
# 23 prescriptions, 22 invoices. All doctors log in; only pat_alice and pat_bob have patient login roles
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

-- ===================== Extended demo data =====================
-- 3 more doctors (staff_id 3..5, all with login roles) and 12 more patients (patient_id 9..20, data only).

INSERT INTO Doctor (db_username, name, specialty) VALUES
('dr_lefebvre', 'Dr. Claire Lefebvre', 'Cardiology'),   -- 3
('dr_nguyen',   'Dr. Minh Nguyen',     'Pediatrics'),   -- 4
('dr_rossi',    'Dr. Marco Rossi',     'Dermatology');  -- 5

INSERT INTO Patient (db_username, name, date_of_birth, phone, email, billing_address) VALUES
('pat_ines',  'Ines Correia',   '1983-01-14', '+352 621 101 202', 'ines@example.lu',  '3 Rue du Fort Elisabeth, Luxembourg'),     -- 9
('pat_jonas', 'Jonas Becker',   '1999-08-02', '+352 621 303 404', 'jonas@example.lu', '61 Avenue de la Liberte, Luxembourg'),     -- 10
('pat_karin', 'Karin Hoffmann', '1976-06-21', '+352 621 505 606', 'karin@example.lu', '14 Rue de Strasbourg, Luxembourg'),        -- 11
('pat_leo',   'Leo Dupont',     '2015-03-09', '+352 621 707 808', 'leo.parent@example.lu',  '9 Rue des Bains, Luxembourg'),     -- 12 (child)
('pat_maya',  'Maya Lopes',     '2018-10-30', '+352 621 909 010', 'maya.parent@example.lu', '27 Rue de Bonnevoie, Luxembourg'), -- 13 (child)
('pat_nico',  'Nico Reuter',    '1993-12-12', '+352 621 121 314', 'nico@example.lu',  '50 Route d''Arlon, Strassen'),            -- 14
('pat_olga',  'Olga Ivanova',   '1961-04-05', '+352 621 151 617', 'olga@example.lu',  '2 Place d''Armes, Luxembourg'),           -- 15
('pat_paul',  'Paul Wagner',    '1979-09-17', '+352 621 181 920', 'paul@example.lu',  '76 Rue de Luxembourg, Bertrange'),        -- 16
('pat_quinn', 'Quinn Fischer',  '2004-02-28', '+352 621 212 223', 'quinn@example.lu', '11 Rue Principale, Mamer'),               -- 17
('pat_rosa',  'Rosa Ferreira',  '1955-07-07', '+352 621 242 526', 'rosa@example.lu',  '39 Rue de l''Alzette, Esch-sur-Alzette'),  -- 18
('pat_sami',  'Sami Haddad',    '1987-11-11', '+352 621 272 829', 'sami@example.lu',  '8 Boulevard Kennedy, Esch-sur-Alzette'),  -- 19
('pat_tina',  'Tina Kremer',    '2012-05-23', '+352 621 303 132', 'tina.parent@example.lu', '17 Rue de la Gare, Ettelbruck');    -- 20 (child)

-- Appointments 13..32: completed 13-26, scheduled 27-30, cancelled 31-32.
-- Some patients see several doctors (Alice, Ines) so cross-doctor RLS can be demonstrated.
INSERT INTO Appointment (patient_id, staff_id, date_time, status) VALUES
( 9, 3, '2026-11-07 09:00:00+01', 'completed'),  -- 13 Ines  / Lefebvre
(11, 3, '2026-11-07 10:30:00+01', 'completed'),  -- 14 Karin / Lefebvre
(15, 3, '2026-11-09 14:00:00+01', 'completed'),  -- 15 Olga  / Lefebvre
(18, 3, '2026-11-10 09:00:00+01', 'completed'),  -- 16 Rosa  / Lefebvre
(12, 4, '2026-11-07 15:00:00+01', 'completed'),  -- 17 Leo   / Nguyen
(13, 4, '2026-11-09 11:00:00+01', 'completed'),  -- 18 Maya  / Nguyen
(20, 4, '2026-11-10 16:30:00+01', 'completed'),  -- 19 Tina  / Nguyen
(10, 5, '2026-11-08 09:30:00+01', 'completed'),  -- 20 Jonas / Rossi
(14, 5, '2026-11-08 13:00:00+01', 'completed'),  -- 21 Nico  / Rossi
(16, 5, '2026-11-11 10:00:00+01', 'completed'),  -- 22 Paul  / Rossi
(17, 5, '2026-11-11 15:30:00+01', 'completed'),  -- 23 Quinn / Rossi
(19, 1, '2026-11-12 09:00:00+01', 'completed'),  -- 24 Sami  / House
( 9, 2, '2026-11-12 11:30:00+01', 'completed'),  -- 25 Ines  / Wilson
( 1, 3, '2026-11-13 10:00:00+01', 'completed'),  -- 26 Alice / Lefebvre
( 2, 5, '2026-12-02 09:00:00+01', 'scheduled'),  -- 27 Bob   / Rossi
(12, 4, '2026-12-03 10:00:00+01', 'scheduled'),  -- 28 Leo   / Nguyen (follow-up)
(15, 3, '2026-12-04 14:00:00+01', 'scheduled'),  -- 29 Olga  / Lefebvre
(19, 1, '2026-12-05 09:30:00+01', 'scheduled'),  -- 30 Sami  / House
(14, 5, '2026-11-25 11:00:00+01', 'cancelled'),  -- 31 Nico  / Rossi
( 6, 3, '2026-11-26 15:00:00+01', 'cancelled');  -- 32 Frank / Lefebvre

-- Medical records 9..22, one per completed appointment 13..26.
INSERT INTO MedicalRecord (appointment_id, diagnosis, notes, vital_signs) VALUES
(13, pgp_sym_encrypt('Paroxysmal atrial fibrillation', '${MEDIVAULT_ENC_KEY}'),
     pgp_sym_encrypt('Started anticoagulation. Holter monitor booked.', '${MEDIVAULT_ENC_KEY}'),
     '{"bp": "132/84", "heart_rate": 112, "temp_c": 36.7}'::JSONB),
(14, pgp_sym_encrypt('Stable angina pectoris', '${MEDIVAULT_ENC_KEY}'),
     pgp_sym_encrypt('Exercise stress test scheduled. Nitroglycerin as needed.', '${MEDIVAULT_ENC_KEY}'),
     '{"bp": "142/88", "heart_rate": 76, "temp_c": 36.8}'::JSONB),
(15, pgp_sym_encrypt('Heart failure, NYHA class II', '${MEDIVAULT_ENC_KEY}'),
     pgp_sym_encrypt('Fluid restriction 1.5 L/day. Daily weight log.', '${MEDIVAULT_ENC_KEY}'),
     '{"bp": "128/78", "heart_rate": 88, "temp_c": 36.6}'::JSONB),
(16, pgp_sym_encrypt('Hypertensive heart disease', '${MEDIVAULT_ENC_KEY}'),
     pgp_sym_encrypt('Echo shows mild LV hypertrophy. Titrate medication.', '${MEDIVAULT_ENC_KEY}'),
     '{"bp": "158/96", "heart_rate": 80, "temp_c": 36.9}'::JSONB),
(17, pgp_sym_encrypt('Acute otitis media, left ear', '${MEDIVAULT_ENC_KEY}'),
     pgp_sym_encrypt('Pain relief and antibiotics. Recheck in 10 days.', '${MEDIVAULT_ENC_KEY}'),
     '{"bp": "100/65", "heart_rate": 98, "temp_c": 38.4}'::JSONB),
(18, pgp_sym_encrypt('Asthma, mild persistent', '${MEDIVAULT_ENC_KEY}'),
     pgp_sym_encrypt('Inhaler technique taught to parent. Action plan given.', '${MEDIVAULT_ENC_KEY}'),
     '{"bp": "95/60", "heart_rate": 104, "temp_c": 36.9}'::JSONB),
(19, pgp_sym_encrypt('Varicella (chickenpox)', '${MEDIVAULT_ENC_KEY}'),
     pgp_sym_encrypt('Keep home from school until lesions crust over.', '${MEDIVAULT_ENC_KEY}'),
     '{"bp": "102/66", "heart_rate": 96, "temp_c": 38.1}'::JSONB),
(20, pgp_sym_encrypt('Acne vulgaris, moderate', '${MEDIVAULT_ENC_KEY}'),
     pgp_sym_encrypt('Topical retinoid started. Review in 8 weeks.', '${MEDIVAULT_ENC_KEY}'),
     '{"bp": "118/74", "heart_rate": 70, "temp_c": 36.7}'::JSONB),
(21, pgp_sym_encrypt('Chronic plaque psoriasis', '${MEDIVAULT_ENC_KEY}'),
     pgp_sym_encrypt('Topical steroid and vitamin D analogue. Consider phototherapy.', '${MEDIVAULT_ENC_KEY}'),
     '{"bp": "124/80", "heart_rate": 72, "temp_c": 36.6}'::JSONB),
(22, pgp_sym_encrypt('Basal cell carcinoma, excised', '${MEDIVAULT_ENC_KEY}'),
     pgp_sym_encrypt('Clear margins on histology. Annual skin check.', '${MEDIVAULT_ENC_KEY}'),
     '{"bp": "136/86", "heart_rate": 74, "temp_c": 36.8}'::JSONB),
(23, pgp_sym_encrypt('Atopic dermatitis flare', '${MEDIVAULT_ENC_KEY}'),
     pgp_sym_encrypt('Emollients twice daily. Short steroid course.', '${MEDIVAULT_ENC_KEY}'),
     '{"bp": "116/72", "heart_rate": 68, "temp_c": 36.7}'::JSONB),
(24, pgp_sym_encrypt('Suspected pulmonary sarcoidosis', '${MEDIVAULT_ENC_KEY}'),
     pgp_sym_encrypt('CT chest and bronchoscopy requested.', '${MEDIVAULT_ENC_KEY}'),
     '{"bp": "126/82", "heart_rate": 86, "temp_c": 37.4}'::JSONB),
(25, pgp_sym_encrypt('Benign fibroadenoma, right breast', '${MEDIVAULT_ENC_KEY}'),
     pgp_sym_encrypt('Biopsy benign. Ultrasound in 6 months.', '${MEDIVAULT_ENC_KEY}'),
     '{"bp": "120/78", "heart_rate": 74, "temp_c": 36.8}'::JSONB),
(26, pgp_sym_encrypt('Benign palpitations', '${MEDIVAULT_ENC_KEY}'),
     pgp_sym_encrypt('ECG normal. Reduce caffeine. No treatment needed.', '${MEDIVAULT_ENC_KEY}'),
     '{"bp": "124/80", "heart_rate": 92, "temp_c": 36.7}'::JSONB);

INSERT INTO Prescription (record_id, line_no, medication, dosage, duration) VALUES
( 9, 1, 'Apixaban',          '5mg',     'ongoing'),
( 9, 2, 'Bisoprolol',        '2.5mg',   'ongoing'),
(10, 1, 'Nitroglycerin spray','0.4mg',  'as needed'),
(11, 1, 'Furosemide',        '40mg',    'ongoing'),
(11, 2, 'Ramipril',          '5mg',     'ongoing'),
(12, 1, 'Amlodipine',        '10mg',    'ongoing'),
(13, 1, 'Amoxicillin syrup', '250mg',   '7 days'),
(14, 1, 'Salbutamol inhaler','100mcg',  'as needed'),
(14, 2, 'Budesonide inhaler','200mcg',  'ongoing'),
(15, 1, 'Calamine lotion',   'topical', 'as needed'),
(16, 1, 'Adapalene gel',     '0.1%',    '12 weeks'),
(17, 1, 'Calcipotriol/betamethasone','topical','4 weeks'),
(19, 1, 'Hydrocortisone cream','1%',    '7 days'),
(20, 1, 'Prednisone',        '20mg',    '10 days');

-- Invoices for completed appointments 13..26 (record 22 / appointment 26 left void as a demo).
INSERT INTO Invoice (appointment_id, amount, status, issued_on) VALUES
(13, 140.00, 'paid',   '2026-11-07'),
(14, 140.00, 'unpaid', '2026-11-07'),
(15, 160.00, 'unpaid', '2026-11-09'),
(16, 140.00, 'paid',   '2026-11-10'),
(17,  70.00, 'paid',   '2026-11-07'),
(18,  70.00, 'paid',   '2026-11-09'),
(19,  70.00, 'unpaid', '2026-11-10'),
(20,  95.00, 'paid',   '2026-11-08'),
(21,  95.00, 'unpaid', '2026-11-08'),
(22, 260.00, 'unpaid', '2026-11-11'),
(23,  95.00, 'paid',   '2026-11-11'),
(24, 120.00, 'unpaid', '2026-11-12'),
(25, 180.00, 'paid',   '2026-11-12'),
(26, 140.00, 'void',   '2026-11-13');
EOSQL
