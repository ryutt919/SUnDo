-- 기기 간 동기화 테이블. Supabase 프로젝트 routining(nbthgndvctlgmzrblkzs)에 create_kv_sync로 적용했다.
create table public.kv (
  user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  key text not null,
  value text,
  device text not null,
  updated_at timestamptz not null default now(),
  primary key (user_id, key)
);

alter table public.kv enable row level security;

create policy "kv_select_own" on public.kv for select to authenticated using (user_id = (select auth.uid()));
create policy "kv_insert_own" on public.kv for insert to authenticated with check (user_id = (select auth.uid()));
create policy "kv_update_own" on public.kv for update to authenticated using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));
create policy "kv_delete_own" on public.kv for delete to authenticated using (user_id = (select auth.uid()));

create or replace function public.kv_touch() returns trigger
language plpgsql set search_path = '' as $$
begin
  new.updated_at := now();
  return new;
end;
$$;

create trigger kv_touch before insert or update on public.kv
for each row execute function public.kv_touch();

alter publication supabase_realtime add table public.kv;
