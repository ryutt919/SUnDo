-- 노션 연동 보완. Supabase 프로젝트 routining에 notion_links_shared_base로 적용했다(create_notion 다음).
-- port: PC 앱이 로그인 결과를 기다리는 로컬 포트. 비어 있으면 앱 딥링크로 돌려보낸다.
alter table public.notion_oauth_states add column port integer check (port between 1024 and 65535);
alter table public.notion_oauth_states drop column mobile;

-- 표를 연결할 때마다 새 connection_id를 쓴다. base는 기기들이 마지막으로 맞춘 값이다.
alter table public.notion_links rename column data_source_id to connection_id;
alter table public.notion_links add column base jsonb;
alter table public.notion_links add column updated_at timestamptz not null default now();
create index notion_links_updated on public.notion_links (user_id, connection_id, updated_at);
create trigger notion_links_touch before insert or update on public.notion_links
for each row execute function public.kv_touch();

grant select, insert, update, delete on public.notion_config, public.notion_links to authenticated;
revoke all on public.notion_config, public.notion_links from anon;
grant all on public.notion_connections, public.notion_oauth_states to service_role;
