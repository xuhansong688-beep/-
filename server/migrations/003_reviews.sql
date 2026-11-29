CREATE TABLE journal_review_preferences (
    slot boolean PRIMARY KEY DEFAULT true CHECK (slot),
    consent_provider text,
    tone text NOT NULL
);

CREATE TABLE journal_reviews (
    review_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    journal_id uuid NOT NULL REFERENCES journal_records (record_id),
    journal_version bigint NOT NULL,
    tone text NOT NULL,
    initial_operation_id uuid NOT NULL UNIQUE,
    context jsonb NOT NULL,
    messages jsonb NOT NULL,
    UNIQUE (journal_id, journal_version, tone)
);

CREATE TABLE journal_review_turns (
    operation_id uuid PRIMARY KEY,
    review_id uuid NOT NULL REFERENCES journal_reviews (review_id),
    user_text text NOT NULL
);
