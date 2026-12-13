-- ============================================================
-- 2027 年会互动 · 管理员账号 + 一键彩排复位（在 supabase.sql 之后执行）
-- ============================================================

-- 1) 管理员账号表：admin1 / admin2，各自独立密码
create extension if not exists pgcrypto with schema extensions;

create table if not exists public.director_admins(
  username text primary key,
  pass_hash text not null
);
alter table public.director_admins enable row level security;
revoke all on public.director_admins from anon,authenticated;

-- 初始哈希直接沿用既有导演控制表的哈希，避免任何明文凭证出现在脚本里。
-- 正式启用前请到 Supabase 控制台为两个账号分别设置不同的强密码，例如：
--   update public.director_admins
--   set pass_hash=extensions.crypt('你的新密码', extensions.gen_salt('bf'))
--   where username='admin1';
-- 若使用 sha256 校验，可改为：encode(extensions.digest('你的新密码','sha256'),'hex')
insert into public.director_admins(username,pass_hash)
select 'admin1', admin_hash from public.vote_control where id=1
on conflict(username) do nothing;
insert into public.director_admins(username,pass_hash)
select 'admin2', admin_hash from public.vote_control where id=1
on conflict(username) do nothing;

-- 2) 统一管理员校验（覆盖 supabase.sql 中的旧版本，改查账号表）
create or replace function public.director_ok(p text) returns boolean
language sql security definer set search_path=public,extensions stable as $$
  select exists(select 1 from public.director_admins
    where pass_hash=encode(extensions.digest(p,'sha256'),'hex'))
$$;

create or replace function public.director_login(p_user text,p_password text) returns boolean
language sql security definer set search_path=public,extensions stable as $$
  select exists(select 1 from public.director_admins
    where username=trim(p_user)
      and pass_hash=encode(extensions.digest(p_password,'sha256'),'hex'))
$$;

-- 答题后台也统一走同一套管理员账号（覆盖 quiz 包里的旧校验）
create or replace function public.quiz_admin_ok(p text) returns boolean
language sql security definer set search_path=public,extensions stable as $$
  select public.director_ok(p)
$$;

-- 3) 一键彩排复位：清空全部榜单/选票，并关闭所有入口（保留名单与节目配置）
create or replace function public.director_reset(p_user text,p_password text) returns jsonb
language plpgsql security definer set search_path=public,extensions as $$
begin
  if not public.director_login(p_user,p_password) then
    raise exception '验证失败';
  end if;

  delete from public.cm_scores;
  delete from public.vote_ballots;
  delete from public.quiz_attempts;

  update public.cm_control   set is_open=false where id=1;
  update public.vote_control set is_open=false where id=1;
  update public.quiz_control set is_open=false where id=1;

  return jsonb_build_object('ok',true,'at',now());
end
$$;

grant execute on function
  public.director_login(text,text),
  public.director_reset(text,text),
  public.quiz_admin_ok(text)
to anon,authenticated;
