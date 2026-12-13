-- ============================================================
-- 智速争锋 · 补丁：给 quiz_start 增加服务端名单校验
-- 用法：共享库 SQL Editor → New query → 整段粘贴 → Run（只需跑一次，可重复执行）
--
-- 背景：原来 quiz_start 只校验「答题是否开放」和「该工号是否已完成」，
--      没有校验工号是否在 528 人名单内。绕过前端直接调接口就能用任意工号答题。
-- 本补丁只替换这一个函数，不动题库、榜单、开关、名单。
-- ============================================================

create or replace function public.quiz_start(p_name text,p_employee_id text) returns uuid language plpgsql security definer set search_path=public as $$declare a uuid;q int[];begin if not public.event_check_employee(coalesce(p_name,''),p_employee_id) then raise exception '工号不在名单中，请核对（注意前导零）';end if;if not(select is_open from quiz_control where id=1) then raise exception '答题尚未开放';end if;if exists(select 1 from quiz_attempts where employee_id=trim(p_employee_id) and completed_at is not null) then raise exception '该工号已完成挑战';end if;select array_agg(id) into q from(select id from quiz_questions order by random() limit 10)s;insert into quiz_attempts(name,employee_id,question_ids) values(left(trim(p_name),20),left(trim(p_employee_id),30),q) returning id into a;return a;end$$;

-- 自检：下面两条应分别返回 false 与 true（若返回 true 说明补丁生效且名单校验可用）
select public.event_check_employee('x','000000') as outside_roster_should_be_false;
select public.event_check_employee('x','118233') as in_roster_should_be_true;
