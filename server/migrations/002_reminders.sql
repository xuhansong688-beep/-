CREATE TABLE journal_push_device (
    slot boolean PRIMARY KEY DEFAULT true CHECK (slot),
    device_id uuid NOT NULL,
    token text NOT NULL,
    environment text NOT NULL CHECK (environment IN ('development', 'production'))
);

CREATE TABLE journal_reminders (
    notification_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    kind text NOT NULL,
    record_id uuid NOT NULL,
    occurrence_at timestamptz NOT NULL,
    next_attempt_at timestamptz NOT NULL,
    attempts integer NOT NULL DEFAULT 0,
    state text NOT NULL DEFAULT 'pending'
        CHECK (state IN ('pending', 'cancelled', 'sent', 'failed', 'uncertain')),
    UNIQUE (kind, record_id, occurrence_at)
);

CREATE INDEX journal_reminders_due ON journal_reminders (next_attempt_at) WHERE state = 'pending';

INSERT INTO journal_reminders (kind, record_id, occurrence_at, next_attempt_at)
SELECT kind, record_id, (payload->>'due_at')::timestamptz, (payload->>'due_at')::timestamptz
FROM journal_records
WHERE kind = 'memo' AND NOT deleted AND payload->>'status' = 'active'
    AND (payload->>'due_at')::timestamptz > now();
