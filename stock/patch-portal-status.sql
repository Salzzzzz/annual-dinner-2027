-- ============================================================
-- 门户入口状态：让门户能读到羊市风云的实时状态
-- 在「股票库」执行（Supabase 项目 cltyxgrbaomgoqovibmx → SQL Editor）
-- 纯只读函数，只暴露 status 和结束时间，不含金额/玩家数据，可安全开放给 anon
-- ============================================================

create or replace function public.get_market_status()
returns jsonb
language sql
security definer
set search_path = public
stable
as $$
  select jsonb_build_object(
    'status',   status,
    'ends_at',  ends_at,
    'closing_at', closing_at
  )
  from public.games
  where code = 'ANNUAL_DINNER_2027'
  limit 1
$$;

grant execute on function public.get_market_status() to anon, authenticated;

-- 自检：应返回类似 {"status":"open","ends_at":"...","closing_at":null}
select public.get_market_status();
