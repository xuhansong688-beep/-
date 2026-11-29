CREATE TABLE journal_sessions (
    token_digest text PRIMARY KEY,
    expires_at timestamptz NOT NULL
);

CREATE TABLE journal_records (
    record_id uuid PRIMARY KEY,
    kind text NOT NULL,
    version bigint NOT NULL,
    deleted boolean NOT NULL,
    payload jsonb
);

CREATE TABLE journal_changes (
    cursor bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    value jsonb NOT NULL
);

CREATE TABLE journal_operations (
    operation_id uuid PRIMARY KEY,
    mutation jsonb NOT NULL,
    result jsonb NOT NULL
);
