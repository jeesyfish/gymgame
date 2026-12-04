-- 在 Supabase 项目的 SQL Editor 中完整执行一次。
-- 存档表不开放 anon 直连；页面只能通过以下两个 RPC 凭完整存档码读写。
-- data 兼容原始 schema v1 对象与 { encoding: 'gzip-base64', payload } 压缩封装，无需修改表或 RPC。

create table if not exists public.cloud_saves (
  code text primary key check (code ~ '^[A-Z2-7]{32}$'),
  data jsonb not null check (jsonb_typeof(data) = 'object' and pg_column_size(data) <= 5000000),
  revision bigint not null default 1 check (revision > 0),
  updated_at timestamptz not null default now()
);

alter table public.cloud_saves enable row level security;
revoke all on table public.cloud_saves from public, anon, authenticated;

create or replace function public.load_cloud_save(p_code text)
returns table (data jsonb, revision bigint, updated_at timestamptz)
language sql
security definer
set search_path = public
as $$
  select s.data, s.revision, s.updated_at
  from public.cloud_saves as s
  where s.code = p_code;
$$;

create or replace function public.write_cloud_save(
  p_code text,
  p_data jsonb,
  p_expected_revision bigint
)
returns table (data jsonb, revision bigint, updated_at timestamptz)
language sql
security definer
set search_path = public
as $$
  with updated as (
    update public.cloud_saves as s
    set data = p_data,
        revision = s.revision + 1,
        updated_at = now()
    where s.code = p_code
      and s.revision = p_expected_revision
    returning s.data, s.revision, s.updated_at
  ),
  inserted as (
    insert into public.cloud_saves as s (code, data, revision, updated_at)
    select p_code, p_data, 1, now()
    where p_expected_revision = 0
      and not exists (select 1 from public.cloud_saves where code = p_code)
    on conflict (code) do nothing
    returning s.data, s.revision, s.updated_at
  )
  select * from updated
  union all
  select * from inserted;
$$;

revoke all on function public.load_cloud_save(text) from public;
revoke all on function public.write_cloud_save(text, jsonb, bigint) from public;
grant execute on function public.load_cloud_save(text) to anon, authenticated;
grant execute on function public.write_cloud_save(text, jsonb, bigint) to anon, authenticated;
