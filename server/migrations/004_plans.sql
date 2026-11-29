CREATE TABLE IF NOT EXISTS journal_plans (
    plan_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    journal_id uuid NOT NULL UNIQUE REFERENCES journal_records (record_id),
    target_date date NOT NULL,
    revision integer NOT NULL DEFAULT 1,
    items jsonb NOT NULL
);
