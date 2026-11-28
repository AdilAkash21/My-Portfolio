-- Run with psql "$SUPABASE_DB_URL" -v ON_ERROR_STOP=1 -f this_file.
-- Evaluate the live policy predicates without persisting visitor data.
BEGIN;

DO $$
DECLARE
  fixture jsonb;
  predicate text;
  allowed boolean;
  caller text;
  caller_predicate text;
BEGIN
  SELECT with_check INTO STRICT predicate FROM pg_policies
  WHERE schemaname = 'public' AND tablename = 'contact_messages'
    AND policyname = 'Anyone can submit contact messages';

  FOR fixture IN SELECT value FROM jsonb_array_elements(jsonb_build_array(
    jsonb_build_object('name', 'Visitor', 'email', 'visitor@example.com', 'message', 'Hello', 'expected', true),
    jsonb_build_object('name', repeat('n', 100), 'email', repeat('a', 64) || '@' || repeat('b', 63) || '.' || repeat('c', 63) || '.' || repeat('d', 61), 'message', repeat('m', 1000), 'expected', true),
    jsonb_build_object('name', ' ', 'email', 'visitor@example.com', 'message', 'Hello', 'expected', false),
    jsonb_build_object('name', repeat('n', 101), 'email', 'visitor@example.com', 'message', 'Hello', 'expected', false),
    jsonb_build_object('name', 'Visitor', 'email', 'invalid-email', 'message', 'Hello', 'expected', false),
    jsonb_build_object('name', 'Visitor', 'email', repeat('a', 244) || '@example.com', 'message', 'Hello', 'expected', false),
    jsonb_build_object('name', 'Visitor', 'email', 'visitor@example.com', 'message', ' ', 'expected', false),
    jsonb_build_object('name', 'Visitor', 'email', 'visitor@example.com', 'message', repeat('m', 1001), 'expected', false)
  )) LOOP
    EXECUTE 'SELECT ' || predicate || ' FROM jsonb_populate_record(NULL::public.contact_messages, $1)'
      INTO allowed USING fixture - 'expected';
    IF allowed IS DISTINCT FROM (fixture->>'expected')::boolean THEN
      RAISE EXCEPTION 'Contact validation regression';
    END IF;
  END LOOP;

  IF EXISTS (SELECT 1 FROM pg_policies WHERE schemaname = 'storage'
      AND tablename = 'objects' AND policyname = 'Avatars are publicly accessible') THEN
    RAISE EXCEPTION 'Public avatar download policy remains';
  END IF;

  SELECT qual INTO STRICT predicate FROM pg_policies
  WHERE schemaname = 'storage' AND tablename = 'objects'
    AND policyname = 'Users can view their own avatar';

  FOREACH caller IN ARRAY ARRAY['', '22222222-2222-4222-8222-222222222222', '11111111-1111-4111-8111-111111111111'] LOOP
    -- The managed test connection cannot execute managed auth helpers.
    -- Substitute their concrete outputs while evaluating the live rule.
    caller_predicate := replace(predicate, 'auth.uid()', quote_nullable(nullif(caller, '')) || '::uuid');
    caller_predicate := replace(caller_predicate, 'storage.foldername(name)', 'string_to_array(name, ''/'')');
    EXECUTE 'SELECT ' || caller_predicate || ' FROM jsonb_populate_record(NULL::storage.objects, $1)'
      INTO allowed USING jsonb_build_object('bucket_id', 'avatars', 'name', '11111111-1111-4111-8111-111111111111/security-regression-photo');
    IF coalesce(allowed, false) IS DISTINCT FROM (caller = '11111111-1111-4111-8111-111111111111') THEN
      RAISE EXCEPTION 'Avatar owner isolation regression';
    END IF;
  END LOOP;
END $$;

ROLLBACK;