# Architecture rules

- Verify database permission changes with transactional SQL predicate regression tests in `supabase/tests`; rollback keeps security fixtures out of real visitor data.