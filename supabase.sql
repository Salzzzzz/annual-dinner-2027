-- 2027 年会四入口 · 色彩迷阵与节目投票的 Supabase 初始化脚本
-- 在 Supabase SQL Editor 执行。执行前请修改下面的管理密码。
-- 默认管理密码：ChangeDirector2026!（请务必修改，且与智速争锋、羊市风云的密码不要复用）
-- 请先执行 employees.sql 导入 528 人名单，否则登录与所有名单校验都会失败。

create extension if not exists pgcrypto with schema extensions;

-- 共用员工名单（请从年会名单 Excel 导入：employee_id, name）
create table if not exists public.employees(
  employee_id text primary key,
  name text not null
);

-- ============ 色彩迷阵 ============
create table if not exists public.cm_control(
  id int primary key default 1,
  is_open boolean not null default true,
  admin_hash text not null
);
insert into public.cm_control(id,is_open,admin_hash)
values(1,true,encode(extensions.digest('ChangeDirector2026!','sha256'),'hex'))
on conflict(id) do nothing;

create table if not exists public.cm_scores(
  id uuid primary key default gen_random_uuid(),
  session_id text not null,
  name text not null,
  employee_id text not null,
  score int not null,
  accuracy int not null,
  created_at timestamptz not null default now(),
  unique(session_id, employee_id)
);
create index if not exists cm_scores_top_idx on public.cm_scores(session_id, score desc, accuracy desc);

-- ============ 节目投票 ============
create table if not exists public.vote_programs(
  id int primary key,
  name text not null,
  image_url text
);
insert into public.vote_programs(id,name,image_url) values
(1,'节目1',null),(2,'节目2',null),(3,'节目3',null),(4,'节目4',null),(5,'节目5',null),
(6,'节目6',null),(7,'节目7',null),(8,'节目8',null),(9,'节目9',null),(10,'节目10',null),
(11,'节目11',null),(12,'节目12',null),(13,'节目13',null)
on conflict(id) do nothing;

create table if not exists public.vote_control(
  id int primary key default 1,
  is_open boolean not null default false,
  admin_hash text not null
);
insert into public.vote_control(id,is_open,admin_hash)
values(1,false,encode(extensions.digest('ChangeDirector2026!','sha256'),'hex'))
on conflict(id) do nothing;

create table if not exists public.vote_ballots(
  id uuid primary key default gen_random_uuid(),
  employee_id text not null unique,
  name text not null,
  program_ids int[] not null,
  created_at timestamptz not null default now()
);

-- ============ RLS ============
alter table public.employees enable row level security;
alter table public.cm_control enable row level security;
alter table public.cm_scores enable row level security;
alter table public.vote_programs enable row level security;
alter table public.vote_control enable row level security;
alter table public.vote_ballots enable row level security;
revoke all on public.employees,public.cm_control,public.cm_scores,public.vote_programs,public.vote_control,public.vote_ballots from anon,authenticated;

-- ============ 管理员账号（admin1 / admin2，各自独立密码）===
create table if not exists public.director_admins(
  username text primary key,
  pass_hash text not null
);
alter table public.director_admins enable row level security;
revoke all on public.director_admins from anon,authenticated;
-- 初始密码与旧导演密码一致，正式启用前请在 Supabase 控制台更新为各自不同的强密码。
-- 更新示例：update public.director_admins set pass_hash=encode(extensions.digest('新密码','sha256'),'hex') where username='admin1';
insert into public.director_admins(username,pass_hash) values
  ('admin1',encode(extensions.digest('ChangeDirector2026!','sha256'),'hex')),
  ('admin2',encode(extensions.digest('ChangeDirector2026!','sha256'),'hex'))
on conflict(username) do nothing;

-- === 公共函数 ============
create or replace function public.director_ok(p text) returns boolean
language sql security definer set search_path=public,extensions stable as $$
  select exists(select 1 from public.director_admins where pass_hash=encode(extensions.digest(p,'sha256'),'hex'))
$$;

create or replace function public.director_login(p_user text,p_password text) returns boolean
language sql security definer set search_path=public,extensions stable as $$
  select exists(select 1 from public.director_admins
    where username=trim(p_user)
      and pass_hash=encode(extensions.digest(p_password,'sha256'),'hex'))
$$;

create or replace function public.event_check_employee(p_name text,p_employee_id text) returns boolean
language sql security definer set search_path=public stable as $$
  select exists(select 1 from public.employees where employee_id=trim(p_employee_id))
$$;

-- ============ 色彩迷阵函数 ============
create or replace function public.cm_get_control() returns jsonb
language sql security definer set search_path=public stable as $$
  select jsonb_build_object('is_open',is_open) from public.cm_control where id=1
$$;

create or replace function public.cm_submit(p_session text,p_name text,p_employee_id text,p_score int,p_acc int) returns jsonb
language plpgsql security definer set search_path=public as $$
begin
  if not (select is_open from public.cm_control where id=1) then raise exception '挑战暂未开放'; end if;
  if not public.event_check_employee(p_name,p_employee_id) then raise exception '工号不在名单中，请核对（注意前导零）'; end if;
  insert into public.cm_scores(session_id,name,employee_id,score,accuracy)
  values(coalesce(nullif(trim(p_session),''),'main'),left(trim(p_name),20),left(trim(p_employee_id),30),greatest(0,p_score),greatest(0,least(100,p_acc)))
  on conflict(session_id,employee_id) do update set
    name=excluded.name,
    score=greatest(public.cm_scores.score,excluded.score),
    accuracy=case when excluded.score>public.cm_scores.score then excluded.accuracy else public.cm_scores.accuracy end,
    created_at=now();
  return jsonb_build_object('ok',true);
end
$$;

create or replace function public.cm_top(p_session text) returns table(name text,employee_id text,score int,accuracy int)
language sql security definer set search_path=public stable as $$
  select name,employee_id,score,accuracy from public.cm_scores
  where session_id=coalesce(nullif(trim(p_session),''),'main')
  order by score desc, accuracy desc, created_at asc limit 20
$$;

create or replace function public.cm_admin_state(p text) returns jsonb
language plpgsql security definer set search_path=public as $$
begin
  if not public.director_ok(p) then raise exception '验证失败'; end if;
  return (select jsonb_build_object('is_open',is_open,'count',(select count(*) from public.cm_scores)) from public.cm_control where id=1);
end
$$;

create or replace function public.cm_admin_set_open(p text,p_open boolean) returns void
language plpgsql security definer set search_path=public as $$
begin
  if not public.director_ok(p) then raise exception '验证失败'; end if;
  update public.cm_control set is_open=p_open where id=1;
end
$$;

create or replace function public.cm_admin_clear(p text) returns void
language plpgsql security definer set search_path=public as $$
begin
  if not public.director_ok(p) then raise exception '验证失败'; end if;
  delete from public.cm_scores;
end
$$;

-- ============ 节目投票函数 ============
create or replace function public.vote_get_programs() returns table(id int,name text,image_url text)
language sql security definer set search_path=public stable as $$
  select id,name,image_url from public.vote_programs order by id
$$;

create or replace function public.vote_get_control() returns jsonb
language sql security definer set search_path=public stable as $$
  select jsonb_build_object('is_open',is_open) from public.vote_control where id=1
$$;

create or replace function public.vote_cast(p_name text,p_employee_id text,p_program_ids int[]) returns jsonb
language plpgsql security definer set search_path=public as $$
declare v_ids int[];
begin
  if not (select is_open from public.vote_control where id=1) then raise exception '投票尚未开放'; end if;
  if not public.event_check_employee(p_name,p_employee_id) then raise exception '工号不在名单中，请核对（注意前导零）'; end if;
  if exists(select 1 from public.vote_ballots where employee_id=trim(p_employee_id)) then raise exception '该工号已完成投票，不能改票'; end if;
  if p_program_ids is null or cardinality(p_program_ids)<>3 then raise exception '请选择 3 个节目'; end if;
  select array_agg(distinct x) into v_ids from unnest(p_program_ids) x;
  if cardinality(v_ids)<>3 then raise exception '3 个节目不能重复'; end if;
  if exists(select 1 from unnest(p_program_ids) x where x<1 or x>13) then raise exception '节目编号无效'; end if;
  insert into public.vote_ballots(employee_id,name,program_ids)
  values(left(trim(p_employee_id),30),left(trim(p_name),20),p_program_ids);
  return jsonb_build_object('ok',true);
end
$$;

create or replace function public.vote_board() returns table(id int,name text,image_url text,votes int)
language sql security definer set search_path=public stable as $$
  select p.id,p.name,p.image_url,count(b.id)::int as votes
  from public.vote_programs p
  left join public.vote_ballots b on p.id = any(b.program_ids)
  group by p.id,p.name,p.image_url
  order by votes desc,p.id asc
$$;

create or replace function public.vote_admin_state(p text) returns jsonb
language plpgsql security definer set search_path=public as $$
begin
  if not public.director_ok(p) then raise exception '验证失败'; end if;
  return jsonb_build_object(
    'is_open',(select is_open from public.vote_control where id=1),
    'voted',(select count(*) from public.vote_ballots),
    'programs',(select jsonb_agg(jsonb_build_object('id',id,'name',name,'image_url',image_url) order by id) from public.vote_programs)
  );
end
$$;

create or replace function public.vote_admin_set_open(p text,p_open boolean) returns void
language plpgsql security definer set search_path=public as $$
begin
  if not public.director_ok(p) then raise exception '验证失败'; end if;
  update public.vote_control set is_open=p_open where id=1;
end
$$;

create or replace function public.vote_admin_rename(p text,p_id int,p_name text) returns void
language plpgsql security definer set search_path=public as $$
begin
  if not public.director_ok(p) then raise exception '验证失败'; end if;
  update public.vote_programs set name=left(trim(p_name),40) where id=p_id;
end
$$;

create or replace function public.vote_admin_set_image(p text,p_id int,p_url text) returns void
language plpgsql security definer set search_path=public as $$
begin
  if not public.director_ok(p) then raise exception '验证失败'; end if;
  update public.vote_programs set image_url=left(trim(p_url),500) where id=p_id;
end
$$;

create or replace function public.vote_admin_clear(p text) returns void
language plpgsql security definer set search_path=public as $$
begin
  if not public.director_ok(p) then raise exception '验证失败'; end if;
  delete from public.vote_ballots;
end
$$;

-- ============ 授权 ============
grant execute on function
  public.director_ok(text),
  public.event_check_employee(text,text),
  public.cm_get_control(),
  public.cm_submit(text,text,text,int,int),
  public.cm_top(text),
  public.cm_admin_state(text),
  public.cm_admin_set_open(text,boolean),
  public.cm_admin_clear(text),
  public.vote_get_programs(),
  public.vote_get_control(),
  public.vote_cast(text,text,int[]),
  public.vote_board(),
  public.vote_admin_state(text),
  public.vote_admin_set_open(text,boolean),
  public.vote_admin_rename(text,int,text),
  public.vote_admin_set_image(text,int,text),
  public.vote_admin_clear(text)
to anon,authenticated;

-- ============ 节目图片存储桶（可选） ============
insert into storage.buckets(id,name,public,file_size_limit)
values('program-images','program-images',true,1048576)
on conflict(id) do nothing;

drop policy if exists "program images public read" on storage.objects;
create policy "program images public read" on storage.objects
for select to anon,authenticated using (bucket_id='program-images');

drop policy if exists "program images admin upload" on storage.objects;
create policy "program images admin upload" on storage.objects
for insert to anon,authenticated with check (bucket_id='program-images');

drop policy if exists "program images admin replace" on storage.objects;
create policy "program images admin replace" on storage.objects
for update to anon,authenticated using (bucket_id='program-images') with check (bucket_id='program-images');
