-- 노션 연동 테이블. Supabase 프로젝트 routining(nbthgndvctlgmzrblkzs)에 create_notion으로 적용했다.

-- 노션 토큰. RLS를 켜고 정책을 두지 않아 앱에서는 읽을 수 없고, 서버 함수(service role)만 쓴다.
create table public.notion_connections (
  user_id uuid primary key references auth.users(id) on delete cascade,
  access_token text not null,
  refresh_token text,
  expires_at timestamptz,
  workspace_name text,
  refresh_lock timestamptz,
  updated_at timestamptz not null default now()
);
alter table public.notion_connections enable row level security;
revoke all on public.notion_connections from anon, authenticated;

-- 노션 로그인 중에만 쓰는 일회용 값. 10분이 지나면 받지 않는다.
create table public.notion_oauth_states (
  state text primary key,
  user_id uuid not null references auth.users(id) on delete cascade,
  mobile boolean not null default false,
  created_at timestamptz not null default now()
);
alter table public.notion_oauth_states enable row level security;
revoke all on public.notion_oauth_states from anon, authenticated;
create index notion_oauth_states_user on public.notion_oauth_states (user_id);

-- 연결한 표와 속성 설정. 같은 계정의 기기가 함께 쓴다.
create table public.notion_config (
  user_id uuid primary key default auth.uid() references auth.users(id) on delete cascade,
  config jsonb not null
);
alter table public.notion_config enable row level security;
create policy "notion_config_own" on public.notion_config for all to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));

-- 투두와 노션 페이지의 짝. 기본 키와 page_id 유일 제약이 두 기기의 중복 생성을 막는다.
-- page_id가 null이면 어떤 기기가 페이지를 만드는 중이다.
-- status: linked(연결됨), kept(투두만 지우고 페이지는 남김), trashed(페이지도 휴지통)
create table public.notion_links (
  user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  data_source_id text not null,
  todo_id text not null,
  page_id text,
  status text not null default 'linked' check (status in ('linked', 'kept', 'trashed')),
  claimed_at timestamptz not null default now(),
  primary key (user_id, data_source_id, todo_id),
  unique (user_id, data_source_id, page_id)
);
alter table public.notion_links enable row level security;
create policy "notion_links_own" on public.notion_links for all to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));
