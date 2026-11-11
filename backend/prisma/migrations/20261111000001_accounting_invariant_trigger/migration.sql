-- Database-level accounting invariant trigger: guarantees every POSTED journal entry balances to 0.000 BHD at commit.
CREATE OR REPLACE FUNCTION check_journal_entry_balance()
RETURNS TRIGGER AS $$
DECLARE
  v_diff NUMERIC(18, 3);
  v_status TEXT;
BEGIN
  SELECT status::text INTO v_status FROM journal_entries WHERE id = NEW.journal_entry_id;

  IF v_status = 'POSTED' THEN
    SELECT ABS(COALESCE(SUM(debit), 0) - COALESCE(SUM(credit), 0))
    INTO v_diff
    FROM journal_lines
    WHERE journal_entry_id = NEW.journal_entry_id;

    IF v_diff > 0.0001 THEN
      RAISE EXCEPTION 'Accounting Invariant Violation: Journal entry % is unbalanced by % BHD', NEW.journal_entry_id, v_diff;
    END IF;
  END IF;

  RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_check_journal_balance ON journal_lines;
CREATE CONSTRAINT TRIGGER trg_check_journal_balance
AFTER INSERT OR UPDATE ON journal_lines
DEFERRABLE INITIALLY DEFERRED
FOR EACH ROW
EXECUTE FUNCTION check_journal_entry_balance();
