-- =====================================================================
-- Tuition Reimbursement Tracker (Pantex prototype)
-- PBI 3: Fictional sample data for employees and claims
-- File: sql/02_sample_data.sql
-- Run in: Oracle APEX > SQL Workshop > SQL Scripts
--
-- WARNING: This script DELETES ALL ROWS in every table, then reloads the
-- sample data. Run it any time you want to reset the prototype for testing.
--
-- All people, schools, and amounts are fictional.
-- APEX usernames must match the APEX accounts you create in PBI 4.
--
-- Sample cases (from the description document):
--   Jordan Ellis  Fall 2026  DRAFT, two courses, no documents yet
--                            (tester uploads documents, then submits)
--   Alex Vega     Fall 2026  PENDING_HR, $4,500 eligible; $1,200 already
--                            approved this term, $6,500 this year
--                            -> expected approval $1,500
--   Morgan Shaw   Fall 2026  PENDING_HR, $1,700, receipt does not show
--                            payment -> expected: return for proof
--   Casey Reed    Fall 2026  PENDING_HR, $900, term ends Dec 18 2026,
--                            submitted Jan 12 2027 (simulated future
--                            date), $8,000 already approved in 2026
--                            -> expected: deny, annual limit used up
-- =====================================================================

DECLARE
  -- People
  l_manager   NUMBER;
  l_hr        NUMBER;
  l_payroll   NUMBER;
  l_jordan    NUMBER;
  l_alex      NUMBER;
  l_morgan    NUMBER;
  l_casey     NUMBER;

  -- Working variables
  l_claim     NUMBER;
  l_course1   NUMBER;
  l_course2   NUMBER;

  c_school    CONSTANT VARCHAR2(100) := 'High Plains State University';

  -- -------------------------------------------------------------------
  -- Helpers
  -- -------------------------------------------------------------------
  FUNCTION new_employee (p_first VARCHAR2, p_last VARCHAR2, p_dept VARCHAR2,
                         p_role VARCHAR2, p_manager NUMBER, p_hired DATE,
                         p_username VARCHAR2) RETURN NUMBER IS
    l_id NUMBER;
  BEGIN
    INSERT INTO employee (first_name, last_name, department, role, manager_id,
                          is_active, is_full_time, hire_date, apex_username)
    VALUES (p_first, p_last, p_dept, p_role, p_manager, 'Y', 'Y', p_hired, p_username)
    RETURNING employee_id INTO l_id;
    RETURN l_id;
  END;

  FUNCTION new_claim (p_employee NUMBER, p_term VARCHAR2, p_start DATE, p_end DATE,
                      p_purpose VARCHAR2, p_status VARCHAR2, p_submitted DATE,
                      p_approved NUMBER, p_reviewer NUMBER,
                      p_reason VARCHAR2 DEFAULT NULL) RETURN NUMBER IS
    l_id NUMBER;
  BEGIN
    INSERT INTO claim (employee_id, school_name, academic_term, term_start_date,
                       term_end_date, purpose_statement, status, submitted_date,
                       approved_amount, decision_reason, current_reviewer_id)
    VALUES (p_employee, c_school, p_term, p_start, p_end, p_purpose, p_status,
            p_submitted, p_approved, p_reason, p_reviewer)
    RETURNING claim_id INTO l_id;
    RETURN l_id;
  END;

  FUNCTION new_course (p_claim NUMBER, p_code VARCHAR2, p_title VARCHAR2,
                       p_tuition NUMBER, p_fees NUMBER, p_grade VARCHAR2,
                       p_eligible VARCHAR2 DEFAULT NULL) RETURN NUMBER IS
    l_id NUMBER;
  BEGIN
    INSERT INTO course (claim_id, course_code, course_title, tuition_paid,
                        mandatory_fees_paid, grade, is_pass_fail, is_eligible)
    VALUES (p_claim, p_code, p_title, p_tuition, p_fees, p_grade, 'N', p_eligible)
    RETURNING course_id INTO l_id;
    RETURN l_id;
  END;

  -- Sample documents are small text files so they can be downloaded and read.
  PROCEDURE new_document (p_claim NUMBER, p_type VARCHAR2, p_file VARCHAR2,
                          p_text VARCHAR2, p_course1 NUMBER,
                          p_course2 NUMBER DEFAULT NULL) IS
    l_id NUMBER;
  BEGIN
    INSERT INTO claim_document (claim_id, document_type, file_name, mime_type,
                                file_blob, uploaded_date)
    VALUES (p_claim, p_type, p_file, 'text/plain',
            TO_BLOB(UTL_RAW.CAST_TO_RAW(p_text)), SYSDATE)
    RETURNING document_id INTO l_id;

    INSERT INTO document_course (document_id, course_id) VALUES (l_id, p_course1);
    IF p_course2 IS NOT NULL THEN
      INSERT INTO document_course (document_id, course_id) VALUES (l_id, p_course2);
    END IF;
  END;

  PROCEDURE add_history (p_claim NUMBER, p_action VARCHAR2, p_by NUMBER,
                     p_when TIMESTAMP, p_reason VARCHAR2 DEFAULT NULL) IS
  BEGIN
    INSERT INTO claim_history (claim_id, action, action_date, reason, performed_by)
    VALUES (p_claim, p_action, p_when, p_reason, p_by);
  END;

  PROCEDURE add_payment (p_claim NUMBER, p_amount NUMBER, p_date DATE, p_ref VARCHAR2) IS
  BEGIN
    INSERT INTO payment (claim_id, amount_paid, payment_date, payroll_reference,
                         is_successful, recorded_by)
    VALUES (p_claim, p_amount, p_date, p_ref, 'Y', l_payroll);
  END;

BEGIN
  -- -------------------------------------------------------------------
  -- 1. Clear existing data (children before parents)
  --    The history-protection trigger (PBI 11) is paused if it exists.
  -- -------------------------------------------------------------------
  FOR t IN (SELECT 1 FROM user_triggers WHERE trigger_name = 'CLAIM_HISTORY_NO_CHANGE') LOOP
    EXECUTE IMMEDIATE 'ALTER TRIGGER claim_history_no_change DISABLE';
  END LOOP;

  DELETE FROM claim_history;
  DELETE FROM payment;
  DELETE FROM document_course;
  DELETE FROM claim_document;
  DELETE FROM course;
  DELETE FROM claim;
  UPDATE employee SET manager_id = NULL;
  DELETE FROM employee;

  -- -------------------------------------------------------------------
  -- 2. People (one per role, plus the four sample employees)
  -- -------------------------------------------------------------------
  l_manager := new_employee('Taylor', 'Brooks', 'Engineering',     'MANAGER',     NULL, DATE '2014-05-19', 'TBROOKS');
  l_hr      := new_employee('Riley',  'Chen',   'Human Resources', 'HR_BENEFITS', NULL, DATE '2016-02-08', 'RCHEN');
  l_payroll := new_employee('Sam',    'Patel',  'Payroll',         'PAYROLL',     NULL, DATE '2018-10-01', 'SPATEL');

  l_jordan  := new_employee('Jordan', 'Ellis',  'Engineering', 'EMPLOYEE', l_manager, DATE '2021-03-15', 'JELLIS');
  l_alex    := new_employee('Alex',   'Vega',   'Engineering', 'EMPLOYEE', l_manager, DATE '2019-06-03', 'AVEGA');
  l_morgan  := new_employee('Morgan', 'Shaw',   'Engineering', 'EMPLOYEE', l_manager, DATE '2022-01-10', 'MSHAW');
  l_casey   := new_employee('Casey',  'Reed',   'Engineering', 'EMPLOYEE', l_manager, DATE '2020-09-08', 'CREED');

  -- -------------------------------------------------------------------
  -- 3. Jordan Ellis - Fall 2026 DRAFT (happy path, tested live)
  --    Claimed: 2,100 + 1,450 + 150 = 3,700. No documents yet, so the
  --    first submit attempt should be blocked (missing-receipt exception).
  -- -------------------------------------------------------------------
  l_claim := new_claim(l_jordan, 'Fall 2026', DATE '2026-08-24', DATE '2026-12-04',
    'Data Analytics helps me build the production reports my engineering team relies on. '
    || 'Project Management supports my development plan goal of leading small projects.',
    'DRAFT', NULL, NULL, NULL);
  l_course1 := new_course(l_claim, 'DATA 3310', 'Data Analytics',     2100,   0, 'A');
  l_course2 := new_course(l_claim, 'MGMT 3320', 'Project Management', 1450, 150, 'B');

  -- -------------------------------------------------------------------
  -- 4. Alex Vega - prior approvals in 2026 (total 6,500; Fall 1,200)
  -- -------------------------------------------------------------------
  -- Spring 2026: 4,000 approved (reduced to term limit) and paid
  l_claim := new_claim(l_alex, 'Spring 2026', DATE '2026-01-12', DATE '2026-05-08',
    'Database skills for maintaining engineering systems data.',
    'PAID', DATE '2026-05-20', 4000, NULL, 'Reduced to the $4,000 term limit.');
  l_course1 := new_course(l_claim, 'CIDM 3350', 'Database Systems', 4200, 0, 'A', 'Y');
  add_history(l_claim, 'SUBMITTED',        l_alex,    TIMESTAMP '2026-05-20 09:00:00');
  add_history(l_claim, 'ENDORSED',         l_manager, TIMESTAMP '2026-05-21 14:10:00');
  add_history(l_claim, 'APPROVED',         l_hr,      TIMESTAMP '2026-05-26 10:30:00',
          'Approved $4,000.00. Reduced to the $4,000 term limit.');
  add_payment(l_claim, 4000, DATE '2026-06-05', 'PR-2026-0605-0112');
  add_history(l_claim, 'PAYMENT_RECORDED', l_payroll, TIMESTAMP '2026-06-05 08:45:00',
          'Paid $4,000.00, reference PR-2026-0605-0112');

  -- Summer 2026: 1,300 approved and paid
  l_claim := new_claim(l_alex, 'Summer 2026', DATE '2026-06-01', DATE '2026-08-07',
    'Statistics for analyzing equipment test results.',
    'PAID', DATE '2026-08-14', 1300, NULL);
  l_course1 := new_course(l_claim, 'MATH 3330', 'Business Statistics', 1300, 0, 'B', 'Y');
  add_history(l_claim, 'SUBMITTED',        l_alex,    TIMESTAMP '2026-08-14 11:20:00');
  add_history(l_claim, 'ENDORSED',         l_manager, TIMESTAMP '2026-08-17 09:05:00');
  add_history(l_claim, 'APPROVED',         l_hr,      TIMESTAMP '2026-08-20 15:40:00', 'Approved $1,300.00');
  add_payment(l_claim, 1300, DATE '2026-09-04', 'PR-2026-0904-0087');
  add_history(l_claim, 'PAYMENT_RECORDED', l_payroll, TIMESTAMP '2026-09-04 08:30:00',
          'Paid $1,300.00, reference PR-2026-0904-0087');

  -- Fall 2026 (first claim): 1,200 approved, awaiting payment
  l_claim := new_claim(l_alex, 'Fall 2026', DATE '2026-08-24', DATE '2026-12-04',
    'Business writing for engineering change reports.',
    'APPROVED_AWAITING_PAYMENT', DATE '2026-12-05', 1200, NULL);
  l_course1 := new_course(l_claim, 'ENGL 3360', 'Business Writing', 1200, 0, 'A', 'Y');
  add_history(l_claim, 'SUBMITTED', l_alex,    TIMESTAMP '2026-12-05 09:00:00');
  add_history(l_claim, 'ENDORSED',  l_manager, TIMESTAMP '2026-12-06 10:00:00');
  add_history(l_claim, 'APPROVED',  l_hr,      TIMESTAMP '2026-12-07 13:15:00', 'Approved $1,200.00');

  -- -------------------------------------------------------------------
  -- 5. Alex Vega - Fall 2026 second claim, waiting for HR
  --    Eligible 4,500. Term left 2,800, year left 1,500 -> approve 1,500.
  -- -------------------------------------------------------------------
  l_claim := new_claim(l_alex, 'Fall 2026', DATE '2026-08-24', DATE '2026-12-04',
    'Network security and cloud computing support my move to the infrastructure team '
    || 'in my development plan.',
    'PENDING_HR', DATE '2026-12-07', NULL, NULL);
  l_course1 := new_course(l_claim, 'CIDM 4360', 'Network Security', 2000, 250, 'A');
  l_course2 := new_course(l_claim, 'CIDM 4370', 'Cloud Computing',  2000, 250, 'B');
  new_document(l_claim, 'PROOF_OF_PAYMENT', 'alex_fall2026_receipt.txt',
    'HIGH PLAINS STATE UNIVERSITY - PAYMENT RECEIPT' || CHR(10) ||
    'Student: Alex Vega   Term: Fall 2026' || CHR(10) ||
    'CIDM 4360 Network Security  Tuition $2,000.00  Course fee $250.00' || CHR(10) ||
    'CIDM 4370 Cloud Computing   Tuition $2,000.00  Course fee $250.00' || CHR(10) ||
    'Total paid: $4,500.00   Paid in full on 08/20/2026', l_course1, l_course2);
  new_document(l_claim, 'GRADE_REPORT', 'alex_fall2026_grades.txt',
    'HIGH PLAINS STATE UNIVERSITY - FINAL GRADES, FALL 2026' || CHR(10) ||
    'Student: Alex Vega' || CHR(10) ||
    'CIDM 4360 Network Security  A' || CHR(10) ||
    'CIDM 4370 Cloud Computing   B', l_course1, l_course2);
  add_history(l_claim, 'SUBMITTED', l_alex,    TIMESTAMP '2026-12-07 10:15:00');
  add_history(l_claim, 'ENDORSED',  l_manager, TIMESTAMP '2026-12-08 08:00:00');

  -- -------------------------------------------------------------------
  -- 6. Morgan Shaw - Fall 2026, waiting for HR.
  --    Receipt shows the amount billed, not paid -> HR should return it.
  -- -------------------------------------------------------------------
  l_claim := new_claim(l_morgan, 'Fall 2026', DATE '2026-08-24', DATE '2026-12-04',
    'Technical writing improves the procedures and work instructions I write.',
    'PENDING_HR', DATE '2026-12-07', NULL, NULL);
  l_course1 := new_course(l_claim, 'ENGL 3310', 'Technical Writing', 1700, 0, 'B');
  new_document(l_claim, 'PROOF_OF_PAYMENT', 'morgan_statement_of_charges.txt',
    'HIGH PLAINS STATE UNIVERSITY - STATEMENT OF CHARGES' || CHR(10) ||
    'Student: Morgan Shaw   Term: Fall 2026' || CHR(10) ||
    'ENGL 3310 Technical Writing  Tuition $1,700.00' || CHR(10) ||
    'Amount due: $1,700.00' || CHR(10) ||
    'Payments received: (none shown)', l_course1);
  new_document(l_claim, 'GRADE_REPORT', 'morgan_fall2026_grades.txt',
    'HIGH PLAINS STATE UNIVERSITY - FINAL GRADES, FALL 2026' || CHR(10) ||
    'Student: Morgan Shaw' || CHR(10) ||
    'ENGL 3310 Technical Writing  B', l_course1);
  add_history(l_claim, 'SUBMITTED', l_morgan,  TIMESTAMP '2026-12-07 11:30:00');
  add_history(l_claim, 'ENDORSED',  l_manager, TIMESTAMP '2026-12-08 08:05:00');

  -- -------------------------------------------------------------------
  -- 7. Casey Reed - 2026 prior approvals use the full 8,000
  -- -------------------------------------------------------------------
  l_claim := new_claim(l_casey, 'Spring 2026', DATE '2026-01-12', DATE '2026-05-08',
    'Electrical systems coursework for my technician role.',
    'PAID', DATE '2026-05-18', 4000, NULL);
  l_course1 := new_course(l_claim, 'ENGR 3340', 'Electrical Systems', 4000, 0, 'B', 'Y');
  add_history(l_claim, 'SUBMITTED',        l_casey,   TIMESTAMP '2026-05-18 09:00:00');
  add_history(l_claim, 'ENDORSED',         l_manager, TIMESTAMP '2026-05-19 09:00:00');
  add_history(l_claim, 'APPROVED',         l_hr,      TIMESTAMP '2026-05-22 09:00:00', 'Approved $4,000.00');
  add_payment(l_claim, 4000, DATE '2026-06-05', 'PR-2026-0605-0131');
  add_history(l_claim, 'PAYMENT_RECORDED', l_payroll, TIMESTAMP '2026-06-05 08:50:00',
          'Paid $4,000.00, reference PR-2026-0605-0131');

  l_claim := new_claim(l_casey, 'Summer 2026', DATE '2026-06-01', DATE '2026-08-07',
    'Control systems coursework for my technician role.',
    'PAID', DATE '2026-08-12', 4000, NULL);
  l_course1 := new_course(l_claim, 'ENGR 3350', 'Control Systems', 4000, 0, 'A', 'Y');
  add_history(l_claim, 'SUBMITTED',        l_casey,   TIMESTAMP '2026-08-12 09:00:00');
  add_history(l_claim, 'ENDORSED',         l_manager, TIMESTAMP '2026-08-13 09:00:00');
  add_history(l_claim, 'APPROVED',         l_hr,      TIMESTAMP '2026-08-18 09:00:00', 'Approved $4,000.00');
  add_payment(l_claim, 4000, DATE '2026-09-04', 'PR-2026-0904-0093');
  add_history(l_claim, 'PAYMENT_RECORDED', l_payroll, TIMESTAMP '2026-09-04 08:35:00',
          'Paid $4,000.00, reference PR-2026-0904-0093');

  -- -------------------------------------------------------------------
  -- 8. Casey Reed - Fall 2026, term ends Dec 18, submitted Jan 12 2027
  --    (simulated: those dates are in the future when this script is written)
  --    No 2026 allowance left -> HR should deny.
  -- -------------------------------------------------------------------
  l_claim := new_claim(l_casey, 'Fall 2026', DATE '2026-08-24', DATE '2026-12-18',
    'Programming fundamentals for automating test equipment.',
    'PENDING_HR', DATE '2027-01-12', NULL, NULL);
  l_course1 := new_course(l_claim, 'CIDM 1315', 'Introduction to Programming', 900, 0, 'A');
  new_document(l_claim, 'PROOF_OF_PAYMENT', 'casey_fall2026_receipt.txt',
    'HIGH PLAINS STATE UNIVERSITY - PAYMENT RECEIPT' || CHR(10) ||
    'Student: Casey Reed   Term: Fall 2026' || CHR(10) ||
    'CIDM 1315 Introduction to Programming  Tuition $900.00' || CHR(10) ||
    'Total paid: $900.00   Paid in full on 08/18/2026', l_course1);
  new_document(l_claim, 'GRADE_REPORT', 'casey_fall2026_grades.txt',
    'HIGH PLAINS STATE UNIVERSITY - FINAL GRADES, FALL 2026' || CHR(10) ||
    'Student: Casey Reed' || CHR(10) ||
    'CIDM 1315 Introduction to Programming  A', l_course1);
  add_history(l_claim, 'SUBMITTED', l_casey,   TIMESTAMP '2027-01-12 09:30:00');
  add_history(l_claim, 'ENDORSED',  l_manager, TIMESTAMP '2027-01-13 10:00:00');

  COMMIT;

  FOR t IN (SELECT 1 FROM user_triggers WHERE trigger_name = 'CLAIM_HISTORY_NO_CHANGE') LOOP
    EXECUTE IMMEDIATE 'ALTER TRIGGER claim_history_no_change ENABLE';
  END LOOP;
END;
/

-- ---------------------------------------------------------------------
-- Quick check: row counts (expected: 7 employees, 9 claims)
-- ---------------------------------------------------------------------
SELECT 'EMPLOYEE' AS table_name, COUNT(*) AS row_count FROM employee
UNION ALL SELECT 'CLAIM',          COUNT(*) FROM claim
UNION ALL SELECT 'COURSE',         COUNT(*) FROM course
UNION ALL SELECT 'CLAIM_DOCUMENT', COUNT(*) FROM claim_document
UNION ALL SELECT 'PAYMENT',        COUNT(*) FROM payment
UNION ALL SELECT 'CLAIM_HISTORY',  COUNT(*) FROM claim_history;
