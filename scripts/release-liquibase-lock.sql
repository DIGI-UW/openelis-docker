-- Run only after stopping all migration clients. See the recovery steps in README.md.
\set ON_ERROR_STOP on
BEGIN;
-- Keep a new Liquibase acquisition from racing the check and update.
LOCK TABLE clinlims.databasechangeloglock IN EXCLUSIVE MODE NOWAIT;

DO $$
BEGIN
    -- Liquibase commits its lock before applying changes. An idle connection
    -- can still own it, so checking only active queries or row locks is unsafe.
    -- PostgreSQL can hide backend_type and state for sessions of other roles.
    IF EXISTS (
        SELECT 1 FROM pg_stat_activity
        WHERE datname = current_database() AND pid <> pg_backend_pid()
    ) THEN
        RAISE EXCEPTION 'Other sessions are connected. Wait for them to finish before releasing the Liquibase lock.';
    END IF;
END
$$;

UPDATE clinlims.databasechangeloglock
SET locked = false, lockgranted = NULL, lockedby = NULL
WHERE id = 1 AND locked;
COMMIT;
