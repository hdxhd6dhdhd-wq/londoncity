create table players (
  username text primary key,
  data jsonb default '{}'::jsonb,
  updated_at timestamptz default now()
);
alter table players enable row level security;
