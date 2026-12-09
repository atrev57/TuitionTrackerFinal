-- =====================================================================
-- Tuition Reimbursement Tracker (Pantex prototype)
-- PBIs 7-10: Workflow rules package (TR_WORKFLOW)
-- File: sql/03_workflow_package.sql
-- Run in: Oracle APEX > SQL Workshop > SQL Scripts
--
-- Every status change goes through this package so the business rules
-- live in one place. APEX pages only call these procedures and functions.
-- Every action also writes a CLAIM_HISTORY row (PBI 11).
--
-- Errors are raised as ORA-20001 with a plain-English message that APEX
-- shows to the user.
-- =====================================================================

CREATE OR REPLACE PACKAGE tr_workflow AS

  -- Policy settings (Tech Debt TD5: move to a settings table later)
  c_term_limit          CONSTANT NUMBER := 4000;
  c_annual_limit        CONSTANT NUMBER := 8000;
  c_submit_window_days  CONSTANT NUMBER := 60;
  c_min_service_days    CONSTANT NUMBER := 90;

  -- Amounts ---------------------------------------------------------
  -- Claimed  = tuition + mandatory fees for every course on the claim
  -- Eligible = tuition + mandatory fees for courses HR marked eligible
  FUNCTION claimed_amount       (p_claim_id IN NUMBER) RETURN NUMBER;
  FUNCTION eligible_amount      (p_claim_id IN NUMBER) RETURN NUMBER;
  FUNCTION benefit_year         (p_claim_id IN NUMBER) RETURN NUMBER;
  FUNCTION term_remaining       (p_claim_id IN NUMBER) RETURN NUMBER;
  FUNCTION year_remaining       (p_claim_id IN NUMBER) RETURN NUMBER;
  FUNCTION calc_approved_amount (p_claim_id IN NUMBER) RETURN NUMBER;

  -- Display helper: who needs to act next
  FUNCTION next_actor (p_claim_id IN NUMBER) RETURN VARCHAR2;

  -- Rules -------------------------------------------------------------
  -- 'Y' if a first submission on p_as_of is within 60 days of term end
  FUNCTION is_within_submission_window (p_term_end_date IN DATE,
                                        p_as_of         IN DATE DEFAULT SYSDATE)
    RETURN VARCHAR2;

  -- NULL when the claim is ready to submit, otherwise what is missing
  FUNCTION get_submit_errors (p_claim_id IN NUMBER,
                              p_as_of    IN DATE DEFAULT SYSDATE) RETURN VARCHAR2;

  -- Workflow actions --------------------------------------------------
  PROCEDURE submit_claim    (p_claim_id IN NUMBER, p_user_id IN NUMBER,
                             p_as_of    IN DATE DEFAULT SYSDATE);

  PROCEDURE manager_endorse (p_claim_id IN NUMBER, p_user_id IN NUMBER);
  PROCEDURE manager_return  (p_claim_id IN NUMBER, p_user_id IN NUMBER, p_reason IN VARCHAR2);
  PROCEDURE manager_decline (p_claim_id IN NUMBER, p_user_id IN NUMBER, p_reason IN VARCHAR2);

  PROCEDURE set_eligibility_from_grades (p_claim_id IN NUMBER);
  PROCEDURE hr_approve (p_claim_id IN NUMBER, p_user_id IN NUMBER, p_reason IN VARCHAR2 DEFAULT NULL);
  PROCEDURE hr_return  (p_claim_id IN NUMBER, p_user_id IN NUMBER, p_reason IN VARCHAR2);
  PROCEDURE hr_deny    (p_claim_id IN NUMBER, p_user_id IN NUMBER, p_reason IN VARCHAR2);

  PROCEDURE record_payment (p_claim_id      IN NUMBER,
                            p_user_id       IN NUMBER,
                            p_amount        IN NUMBER,
                            p_payment_date  IN DATE,
                            p_reference     IN VARCHAR2,
                            p_is_successful IN VARCHAR2,
                            p_issue_note    IN VARCHAR2 DEFAULT NULL);

END tr_workflow;
/

CREATE OR REPLACE PACKAGE BODY tr_workflow AS

  -- ===================================================================
  -- Private helpers
  -- ===================================================================
  PROCEDURE fail (p_message IN VARCHAR2) IS
  BEGIN
    RAISE_APPLICATION_ERROR(-20001, p_message);
  END fail;

  FUNCTION money (p_amount IN NUMBER) RETURN VARCHAR2 IS
  BEGIN
    RETURN TO_CHAR(NVL(p_amount, 0), 'FML999G999G990D00');
  END money;

  FUNCTION get_claim (p_claim_id IN NUMBER) RETURN claim%ROWTYPE IS
    r claim%ROWTYPE;
  BEGIN
    SELECT * INTO r FROM claim WHERE claim_id = p_claim_id;
    RETURN r;
  EXCEPTION
    WHEN NO_DATA_FOUND THEN
      fail('Claim ' || p_claim_id || ' was not found.');
      RAISE;  -- not reached; keeps the compiler happy
  END get_claim;

  FUNCTION full_name (p_employee_id IN NUMBER) RETURN VARCHAR2 IS
    l_name VARCHAR2(110);
  BEGIN
    SELECT first_name || ' ' || last_name INTO l_name
      FROM employee WHERE employee_id = p_employee_id;
    RETURN l_name;
  EXCEPTION
    WHEN NO_DATA_FOUND THEN RETURN NULL;
  END full_name;

  PROCEDURE assert_role (p_user_id IN NUMBER, p_role IN VARCHAR2) IS
    l_count NUMBER;
  BEGIN
    SELECT COUNT(*) INTO l_count
      FROM employee
     WHERE employee_id = p_user_id
       AND role = p_role
       AND is_active = 'Y';
    IF l_count = 0 THEN
      fail('You do not have permission to perform this action.');
    END IF;
  END assert_role;

  PROCEDURE assert_status (p_claim IN claim%ROWTYPE, p_status IN VARCHAR2) IS
  BEGIN
    IF p_claim.status <> p_status THEN
      fail('This action is not allowed because the claim status is '
           || INITCAP(REPLACE(p_claim.status, '_', ' ')) || '.');
    END IF;
  END assert_status;

  PROCEDURE require_reason (p_reason IN VARCHAR2) IS
  BEGIN
    IF TRIM(p_reason) IS NULL THEN
      fail('Please enter a reason.');
    END IF;
  END require_reason;

  PROCEDURE log_action (p_claim_id IN NUMBER, p_action IN VARCHAR2,
                        p_user_id  IN NUMBER, p_reason IN VARCHAR2 DEFAULT NULL) IS
  BEGIN
    INSERT INTO claim_history (claim_id, action, reason, performed_by)
    VALUES (p_claim_id, p_action, SUBSTR(p_reason, 1, 1000), p_user_id);
  END log_action;

  -- Fingerprint of what the manager reviewed: course codes, titles, and
  -- the purpose statement. Saved when HR returns a claim; compared on
  -- resubmit to decide whether the manager must review again.
  FUNCTION content_hash (p_claim_id IN NUMBER) RETURN VARCHAR2 IS
    l_hash VARCHAR2(64);
  BEGIN
    SELECT ORA_HASH(NVL(c.purpose_statement, '-')) || '-' ||
           ORA_HASH(NVL((SELECT LISTAGG(co.course_code || '~' || co.course_title, '|')
                                  WITHIN GROUP (ORDER BY co.course_code, co.course_title)
                           FROM course co
                          WHERE co.claim_id = c.claim_id), '-'))
      INTO l_hash
      FROM claim c
     WHERE c.claim_id = p_claim_id;
    RETURN l_hash;
  END content_hash;

  -- Total approved on the employee's OTHER claims in the same benefit
  -- year (and same term when p_same_term = 'Y'). Only approved and paid
  -- claims count; drafts, claims under review, and denials do not.
  FUNCTION approved_total (p_claim_id IN NUMBER, p_same_term IN VARCHAR2) RETURN NUMBER IS
    r       claim%ROWTYPE := get_claim(p_claim_id);
    l_total NUMBER;
  BEGIN
    SELECT NVL(SUM(c.approved_amount), 0)
      INTO l_total
      FROM claim c
     WHERE c.employee_id = r.employee_id
       AND c.claim_id   <> r.claim_id
       AND c.status IN ('APPROVED_AWAITING_PAYMENT', 'PAID')
       AND EXTRACT(YEAR FROM c.term_end_date) = EXTRACT(YEAR FROM r.term_end_date)
       AND (p_same_term = 'N'
            OR UPPER(TRIM(c.academic_term)) = UPPER(TRIM(r.academic_term)));
    RETURN l_total;
  END approved_total;

  -- ===================================================================
  -- Amounts
  -- ===================================================================
  FUNCTION claimed_amount (p_claim_id IN NUMBER) RETURN NUMBER IS
    l_amount NUMBER;
  BEGIN
    SELECT NVL(SUM(tuition_paid + mandatory_fees_paid), 0)
      INTO l_amount
      FROM course
     WHERE claim_id = p_claim_id;
    RETURN l_amount;
  END claimed_amount;

  FUNCTION eligible_amount (p_claim_id IN NUMBER) RETURN NUMBER IS
    l_amount NUMBER;
  BEGIN
    SELECT NVL(SUM(tuition_paid + mandatory_fees_paid), 0)
      INTO l_amount
      FROM course
     WHERE claim_id = p_claim_id
       AND is_eligible = 'Y';
    RETURN l_amount;
  END eligible_amount;

  -- Benefit year = calendar year in which the term ends
  FUNCTION benefit_year (p_claim_id IN NUMBER) RETURN NUMBER IS
  BEGIN
    RETURN TO_NUMBER(TO_CHAR(get_claim(p_claim_id).term_end_date, 'YYYY'));
  END benefit_year;

  FUNCTION term_remaining (p_claim_id IN NUMBER) RETURN NUMBER IS
  BEGIN
    RETURN GREATEST(0, c_term_limit - approved_total(p_claim_id, 'Y'));
  END term_remaining;

  FUNCTION year_remaining (p_claim_id IN NUMBER) RETURN NUMBER IS
  BEGIN
    RETURN GREATEST(0, c_annual_limit - approved_total(p_claim_id, 'N'));
  END year_remaining;

  -- Approved = smallest of eligible costs, unused term allowance,
  -- and unused annual allowance (never below zero)
  FUNCTION calc_approved_amount (p_claim_id IN NUMBER) RETURN NUMBER IS
  BEGIN
    RETURN GREATEST(0, LEAST(eligible_amount(p_claim_id),
                             term_remaining(p_claim_id),
                             year_remaining(p_claim_id)));
  END calc_approved_amount;

  -- ===================================================================
  -- Display helper
  -- ===================================================================
  FUNCTION next_actor (p_claim_id IN NUMBER) RETURN VARCHAR2 IS
    r claim%ROWTYPE := get_claim(p_claim_id);
  BEGIN
    RETURN CASE r.status
             WHEN 'DRAFT'                     THEN full_name(r.employee_id) || ' (employee)'
             WHEN 'RETURNED_BY_MANAGER'       THEN full_name(r.employee_id) || ' (employee)'
             WHEN 'RETURNED_BY_HR'            THEN full_name(r.employee_id) || ' (employee)'
             WHEN 'PENDING_MANAGER'           THEN full_name(r.current_reviewer_id) || ' (manager)'
             WHEN 'PENDING_HR'                THEN 'HR Benefits'
             WHEN 'APPROVED_AWAITING_PAYMENT' THEN 'Payroll'
             ELSE 'No one - claim is closed'
           END;
  END next_actor;

  -- ===================================================================
  -- Rules
  -- ===================================================================
  FUNCTION is_within_submission_window (p_term_end_date IN DATE,
                                        p_as_of         IN DATE DEFAULT SYSDATE)
    RETURN VARCHAR2 IS
  BEGIN
    RETURN CASE WHEN TRUNC(p_as_of) <= TRUNC(p_term_end_date) + c_submit_window_days
                THEN 'Y' ELSE 'N' END;
  END is_within_submission_window;

  FUNCTION get_submit_errors (p_claim_id IN NUMBER,
                              p_as_of    IN DATE DEFAULT SYSDATE) RETURN VARCHAR2 IS
    r        claim%ROWTYPE := get_claim(p_claim_id);
    e        employee%ROWTYPE;
    l_errors VARCHAR2(4000);
    l_count  NUMBER;

    PROCEDURE add_error (p_message IN VARCHAR2) IS
    BEGIN
      l_errors := l_errors || CASE WHEN l_errors IS NOT NULL THEN ' ' END || p_message;
    END add_error;
  BEGIN
    IF r.status NOT IN ('DRAFT', 'RETURNED_BY_MANAGER', 'RETURNED_BY_HR') THEN
      RETURN 'This claim has already been submitted.';
    END IF;

    SELECT * INTO e FROM employee WHERE employee_id = r.employee_id;

    -- Claim content
    IF TRIM(r.purpose_statement) IS NULL THEN
      add_error('Explain how the courses support your work or development plan.');
    END IF;

    SELECT COUNT(*) INTO l_count FROM course WHERE claim_id = p_claim_id;
    IF l_count = 0 THEN
      add_error('Add at least one course.');
    END IF;

    SELECT COUNT(*) INTO l_count
      FROM course WHERE claim_id = p_claim_id AND grade IS NULL;
    IF l_count > 0 THEN
      add_error('Enter the final grade for every course.');
    END IF;

    -- Every course must be covered by a proof of payment and a grade report
    SELECT COUNT(*) INTO l_count
      FROM course co
     WHERE co.claim_id = p_claim_id
       AND NOT EXISTS (SELECT 1
                         FROM document_course dc
                         JOIN claim_document d ON d.document_id = dc.document_id
                        WHERE dc.course_id = co.course_id
                          AND d.document_type = 'PROOF_OF_PAYMENT');
    IF l_count > 0 THEN
      add_error('Attach proof of payment that covers every course.');
    END IF;

    SELECT COUNT(*) INTO l_count
      FROM course co
     WHERE co.claim_id = p_claim_id
       AND NOT EXISTS (SELECT 1
                         FROM document_course dc
                         JOIN claim_document d ON d.document_id = dc.document_id
                        WHERE dc.course_id = co.course_id
                          AND d.document_type = 'GRADE_REPORT');
    IF l_count > 0 THEN
      add_error('Attach a grade report that covers every course.');
    END IF;

    -- Employee eligibility
    IF e.manager_id IS NULL THEN
      add_error('You have no manager assigned. Contact HR Benefits.');
    END IF;
    IF e.is_active <> 'Y' THEN
      add_error('Only active employees can submit claims.');
    END IF;
    IF e.is_full_time <> 'Y' THEN
      add_error('Only full-time employees are eligible.');
    END IF;
    IF r.term_start_date - e.hire_date < c_min_service_days THEN
      add_error('You need at least ' || c_min_service_days
                || ' days of service on the day the term starts.');
    END IF;

    -- 60-day window applies to the FIRST submission only
    IF r.submitted_date IS NULL
       AND is_within_submission_window(r.term_end_date, p_as_of) = 'N' THEN
      add_error('Claims must be submitted within ' || c_submit_window_days
                || ' days after the term ends. The deadline was '
                || TO_CHAR(r.term_end_date + c_submit_window_days, 'Mon DD, YYYY') || '.');
    END IF;

    RETURN l_errors;
  END get_submit_errors;

  -- ===================================================================
  -- Employee
  -- ===================================================================
  PROCEDURE submit_claim (p_claim_id IN NUMBER, p_user_id IN NUMBER,
                          p_as_of    IN DATE DEFAULT SYSDATE) IS
    r            claim%ROWTYPE := get_claim(p_claim_id);
    l_errors     VARCHAR2(4000);
    l_manager_id NUMBER;
  BEGIN
    IF r.employee_id <> p_user_id THEN
      fail('You can only submit your own claims.');
    END IF;

    l_errors := get_submit_errors(p_claim_id, p_as_of);
    IF l_errors IS NOT NULL THEN
      fail(l_errors);
    END IF;

    SELECT manager_id INTO l_manager_id FROM employee WHERE employee_id = r.employee_id;

    IF r.status = 'DRAFT' THEN
      UPDATE claim
         SET status              = 'PENDING_MANAGER',
             submitted_date      = TRUNC(p_as_of),
             current_reviewer_id = l_manager_id,
             decision_reason     = NULL
       WHERE claim_id = p_claim_id;
      log_action(p_claim_id, 'SUBMITTED', p_user_id);

    ELSIF r.status = 'RETURNED_BY_MANAGER' THEN
      -- Goes back to the same manager who returned it
      UPDATE claim
         SET status          = 'PENDING_MANAGER',
             decision_reason = NULL
       WHERE claim_id = p_claim_id;
      log_action(p_claim_id, 'RESUBMITTED', p_user_id,
                 'Sent back to ' || full_name(r.current_reviewer_id) || ' (manager).');

    ELSIF r.status = 'RETURNED_BY_HR' THEN
      IF content_hash(p_claim_id) = r.returned_content_hash THEN
        UPDATE claim
           SET status              = 'PENDING_HR',
               current_reviewer_id = NULL,
               decision_reason     = NULL
         WHERE claim_id = p_claim_id;
        log_action(p_claim_id, 'RESUBMITTED', p_user_id, 'Sent back to HR Benefits.');
      ELSE
        UPDATE claim
           SET status              = 'PENDING_MANAGER',
               current_reviewer_id = l_manager_id,
               decision_reason     = NULL
         WHERE claim_id = p_claim_id;
        log_action(p_claim_id, 'RESUBMITTED', p_user_id,
                   'Courses or purpose changed, so the manager must review again.');
      END IF;
    END IF;
  END submit_claim;

  -- ===================================================================
  -- Manager
  -- ===================================================================
  PROCEDURE assert_assigned_manager (p_claim IN claim%ROWTYPE, p_user_id IN NUMBER) IS
  BEGIN
    assert_status(p_claim, 'PENDING_MANAGER');
    IF p_claim.current_reviewer_id IS NULL OR p_claim.current_reviewer_id <> p_user_id THEN
      fail('This claim is not assigned to you for review.');
    END IF;
  END assert_assigned_manager;

  PROCEDURE manager_endorse (p_claim_id IN NUMBER, p_user_id IN NUMBER) IS
    r claim%ROWTYPE := get_claim(p_claim_id);
  BEGIN
    assert_assigned_manager(r, p_user_id);
    UPDATE claim
       SET status = 'PENDING_HR', current_reviewer_id = NULL
     WHERE claim_id = p_claim_id;
    log_action(p_claim_id, 'ENDORSED', p_user_id);
  END manager_endorse;

  PROCEDURE manager_return (p_claim_id IN NUMBER, p_user_id IN NUMBER, p_reason IN VARCHAR2) IS
    r claim%ROWTYPE := get_claim(p_claim_id);
  BEGIN
    assert_assigned_manager(r, p_user_id);
    require_reason(p_reason);
    -- current_reviewer_id is kept so the claim returns to this manager
    UPDATE claim
       SET status = 'RETURNED_BY_MANAGER', decision_reason = p_reason
     WHERE claim_id = p_claim_id;
    log_action(p_claim_id, 'RETURNED', p_user_id, p_reason);
  END manager_return;

  PROCEDURE manager_decline (p_claim_id IN NUMBER, p_user_id IN NUMBER, p_reason IN VARCHAR2) IS
    r claim%ROWTYPE := get_claim(p_claim_id);
  BEGIN
    assert_assigned_manager(r, p_user_id);
    require_reason(p_reason);
    UPDATE claim
       SET status = 'DENIED', decision_reason = p_reason,
           current_reviewer_id = NULL, approved_amount = 0
     WHERE claim_id = p_claim_id;
    log_action(p_claim_id, 'DENIED', p_user_id, p_reason);
  END manager_decline;

  -- ===================================================================
  -- HR Benefits
  -- ===================================================================
  -- Suggests eligibility from grades for courses HR has not marked yet:
  -- C or higher (or Pass on a pass/fail course) = eligible.
  -- HR can still change any course before approving.
  PROCEDURE set_eligibility_from_grades (p_claim_id IN NUMBER) IS
  BEGIN
    UPDATE course
       SET is_eligible =
             CASE
               WHEN is_pass_fail = 'Y'
                    AND UPPER(TRIM(grade)) IN ('P', 'PASS') THEN 'Y'
               WHEN is_pass_fail = 'N'
                    AND UPPER(TRIM(grade)) IN ('A+', 'A', 'A-', 'B+', 'B', 'B-', 'C+', 'C') THEN 'Y'
               ELSE 'N'
             END
     WHERE claim_id = p_claim_id
       AND is_eligible IS NULL;
  END set_eligibility_from_grades;

  PROCEDURE hr_approve (p_claim_id IN NUMBER, p_user_id IN NUMBER, p_reason IN VARCHAR2 DEFAULT NULL) IS
    r         claim%ROWTYPE;
    l_lock    NUMBER;
    l_count   NUMBER;
    l_amount  NUMBER;
    l_claimed NUMBER;
  BEGIN
    assert_role(p_user_id, 'HR_BENEFITS');
    r := get_claim(p_claim_id);
    assert_status(r, 'PENDING_HR');

    -- Lock the employee row so two approvals for the same person can't run
    -- at the same time and together go over a limit.
    SELECT employee_id INTO l_lock FROM employee
     WHERE employee_id = r.employee_id FOR UPDATE;

    SELECT COUNT(*) INTO l_count
      FROM course WHERE claim_id = p_claim_id AND is_eligible IS NULL;
    IF l_count > 0 THEN
      fail('Mark every course as Eligible or Not eligible before approving.');
    END IF;

    -- Recheck both allowances at the moment of approval
    l_amount  := calc_approved_amount(p_claim_id);
    l_claimed := claimed_amount(p_claim_id);

    IF l_amount <= 0 THEN
      fail('The approved amount would be $0.00. Use Deny and explain why.');
    END IF;

    IF l_amount < l_claimed AND TRIM(p_reason) IS NULL THEN
      fail('The approved amount (' || money(l_amount) || ') is less than the amount requested ('
           || money(l_claimed) || '). Enter a reason that explains the reduction.');
    END IF;

    UPDATE claim
       SET status              = 'APPROVED_AWAITING_PAYMENT',
           approved_amount     = l_amount,
           decision_reason     = p_reason,
           current_reviewer_id = NULL
     WHERE claim_id = p_claim_id;

    log_action(p_claim_id, 'APPROVED', p_user_id,
               'Approved ' || money(l_amount)
               || CASE WHEN TRIM(p_reason) IS NOT NULL THEN '. ' || p_reason END);
  END hr_approve;

  PROCEDURE hr_return (p_claim_id IN NUMBER, p_user_id IN NUMBER, p_reason IN VARCHAR2) IS
    r      claim%ROWTYPE;
    l_hash VARCHAR2(64);
  BEGIN
    assert_role(p_user_id, 'HR_BENEFITS');
    r := get_claim(p_claim_id);
    assert_status(r, 'PENDING_HR');
    require_reason(p_reason);
    l_hash := content_hash(p_claim_id);  -- private functions can't be called inside SQL
    UPDATE claim
       SET status                = 'RETURNED_BY_HR',
           decision_reason       = p_reason,
           returned_content_hash = l_hash
     WHERE claim_id = p_claim_id;
    log_action(p_claim_id, 'RETURNED', p_user_id, p_reason);
  END hr_return;

  PROCEDURE hr_deny (p_claim_id IN NUMBER, p_user_id IN NUMBER, p_reason IN VARCHAR2) IS
    r claim%ROWTYPE;
  BEGIN
    assert_role(p_user_id, 'HR_BENEFITS');
    r := get_claim(p_claim_id);
    assert_status(r, 'PENDING_HR');
    require_reason(p_reason);
    UPDATE claim
       SET status = 'DENIED', approved_amount = 0, decision_reason = p_reason
     WHERE claim_id = p_claim_id;
    log_action(p_claim_id, 'DENIED', p_user_id, p_reason);
  END hr_deny;

  -- ===================================================================
  -- Payroll
  -- ===================================================================
  PROCEDURE record_payment (p_claim_id      IN NUMBER,
                            p_user_id       IN NUMBER,
                            p_amount        IN NUMBER,
                            p_payment_date  IN DATE,
                            p_reference     IN VARCHAR2,
                            p_is_successful IN VARCHAR2,
                            p_issue_note    IN VARCHAR2 DEFAULT NULL) IS
    r claim%ROWTYPE;
  BEGIN
    assert_role(p_user_id, 'PAYROLL');
    r := get_claim(p_claim_id);
    assert_status(r, 'APPROVED_AWAITING_PAYMENT');

    IF p_amount IS NULL OR p_payment_date IS NULL OR TRIM(p_reference) IS NULL THEN
      fail('Enter the payment amount, payment date, and payroll reference.');
    END IF;
    IF NVL(p_is_successful, 'X') NOT IN ('Y', 'N') THEN
      fail('Choose whether the payment succeeded or failed.');
    END IF;
    IF p_is_successful = 'Y' AND p_amount <> r.approved_amount THEN
      fail('A successful payment must equal the approved amount of '
           || money(r.approved_amount) || '.');
    END IF;
    IF p_is_successful = 'N' AND TRIM(p_issue_note) IS NULL THEN
      fail('Describe the payment issue so it can be followed up.');
    END IF;

    INSERT INTO payment (claim_id, amount_paid, payment_date, payroll_reference,
                         is_successful, issue_note, recorded_by)
    VALUES (p_claim_id, p_amount, p_payment_date, p_reference,
            p_is_successful, p_issue_note, p_user_id);

    IF p_is_successful = 'Y' THEN
      UPDATE claim SET status = 'PAID' WHERE claim_id = p_claim_id;
      log_action(p_claim_id, 'PAYMENT_RECORDED', p_user_id,
                 'Paid ' || money(p_amount) || ', reference ' || p_reference);
    ELSE
      -- Claim stays approved and awaiting payment for follow-up
      log_action(p_claim_id, 'PAYMENT_FAILED', p_user_id, p_issue_note);
    END IF;
  END record_payment;

END tr_workflow;
/

-- Check that the package compiled (expect VALID for both rows)
SELECT object_name, object_type, status
  FROM user_objects
 WHERE object_name = 'TR_WORKFLOW';
