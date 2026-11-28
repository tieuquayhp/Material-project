-- Supabase cấp sẵn các quyền này cho role authenticated; trên Postgres thường cần cấp thủ công.
grant usage on schema public to authenticated, anon;
grant select, insert, update, delete on all tables in schema public to authenticated;
grant usage, select on all sequences in schema public to authenticated;
grant execute on all functions in schema public to authenticated;
