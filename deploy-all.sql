-- ============================================================
-- 2027 年会四入口 · 一键建库脚本（合并版 v2）
-- 用法：整个文件贴到 Supabase → SQL Editor，点 Run 一次。
-- 可重复执行：建表/建函数幂等，不会清空已有成绩。
-- 顺序：①基础 → ②答题 → ③名单 → ④管理员/复位
-- 修订：补 -- 注释；删名单多余分号；vote_ballots 改为单主键+employee_id unique
-- ============================================================


-- ============================================================
-- 【① 基础：名单/色彩/投票/管理员/存储桶】来源：site/supabase.sql
-- ============================================================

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

-- ============================================================
-- 【② 答题：100 题题库 + 答题表 + 答题函数】来源：site/quiz/supabase.sql
-- ============================================================

create extension if not exists pgcrypto with schema extensions;
create table if not exists public.quiz_questions(id int primary key,category text not null,question text not null,options text[] not null,correct_index int not null);
create table if not exists public.quiz_control(id int primary key default 1,is_open boolean not null default false,admin_hash text not null);
create table if not exists public.quiz_attempts(id uuid primary key default gen_random_uuid(),name text not null,employee_id text not null,question_ids int[] not null,current_index int not null default 0,wrong_count int not null default 0,penalty_seconds int not null default 0,started_at timestamptz not null default now(),completed_at timestamptz,total_seconds int);
alter table public.quiz_questions enable row level security;alter table public.quiz_control enable row level security;alter table public.quiz_attempts enable row level security;revoke all on public.quiz_questions,public.quiz_control,public.quiz_attempts from anon,authenticated;
truncate public.quiz_questions;
insert into public.quiz_questions values
(1,'单位运算','1000 mm 等于多少米？',array['0.1 m','1 m','10 m','100 m'],1),
(2,'单位运算','2.5 m 等于多少毫米？',array['25 mm','250 mm','2500 mm','25000 mm'],2),
(3,'单位运算','0.8 kg 等于多少克？',array['8 g','80 g','800 g','8000 g'],2),
(4,'单位运算','1500 g 等于多少千克？',array['0.15 kg','1.5 kg','15 kg','150 kg'],1),
(5,'单位运算','3 分钟等于多少秒？',array['30 s','90 s','180 s','300 s'],2),
(6,'单位运算','0.5 小时等于多少分钟？',array['5 min','20 min','30 min','50 min'],2),
(7,'单位运算','2 A × 12 V 的功率是多少？',array['6 W','14 W','24 W','120 W'],2),
(8,'单位运算','100 W设备运行2小时耗电多少？',array['0.02 kWh','0.2 kWh','2 kWh','20 kWh'],1),
(9,'单位运算','直径20 mm的半径是多少？',array['5 mm','10 mm','20 mm','40 mm'],1),
(10,'单位运算','边长4 cm正方形面积是多少？',array['8 cm²','12 cm²','16 cm²','20 cm²'],2),
(11,'单位运算','5 N作用在0.5 m力臂上，力矩是多少？',array['1 N·m','2.5 N·m','5.5 N·m','10 N·m'],1),
(12,'单位运算','1 MPa 等于多少 kPa？',array['10','100','1000','10000'],2),
(13,'单位运算','25°C升高10°C后是多少？',array['15°C','25°C','35°C','250°C'],2),
(14,'单位运算','600 rpm 表示每秒多少转？',array['1','6','10','60'],2),
(15,'单位运算','4个零件每个250 g，总质量？',array['0.1 kg','0.5 kg','1 kg','10 kg'],2),
(16,'单位运算','10 mm + 0.5 cm 等于？',array['10.5 mm','15 mm','50 mm','60 mm'],1),
(17,'单位运算','2.4 L 等于多少 mL？',array['24','240','2400','24000'],2),
(18,'单位运算','200件中4件不良，不良率？',array['0.2%','2%','4%','20%'],1),
(19,'单位运算','目标50件完成40件，完成率？',array['20%','40%','80%','90%'],2),
(20,'单位运算','3个10Ω电阻串联，总电阻？',array['3.3Ω','10Ω','20Ω','30Ω'],3),
(21,'单位运算','12 V / 4 Ω 的电流是多少？',array['0.3 A','3 A','4 A','48 A'],1),
(22,'单位运算','长2 m宽0.5 m，面积？',array['0.25 m²','1 m²','2.5 m²','4 m²'],1),
(23,'单位运算','1.2 mm 等于多少μm？',array['12','120','1200','12000'],2),
(24,'单位运算','公差±0.1 mm，总公差带？',array['0.1 mm','0.2 mm','1 mm','2 mm'],1),
(25,'单位运算','测得9.98 mm，目标10.00 mm，偏差？',array['-0.02 mm','+0.02 mm','-0.2 mm','+0.2 mm'],0),
(26,'测试安全','设备防护罩缺失，正确做法？',array['继续低速运行','停机并升级汇报','纸板代替','提醒后继续'],1),
(27,'测试安全','维修前首先应做什么？',array['切断并隔离能源','先拆防护罩','先试运行','只戴手套'],0),
(28,'测试安全','急停按钮通常是什么颜色？',array['绿色','蓝色','红色','白色'],2),
(29,'测试安全','急停复位后设备应？',array['自动启动','立即满速','确认后再启动','无需检查'],2),
(30,'测试安全','安全门打开后设备仍运行，应？',array['正常','停机并报告','关门即可','加快操作'],1),
(31,'测试安全','地面有油污时优先？',array['跨过去','立即清理并警示','纸覆盖','等下班'],1),
(32,'测试安全','旋转设备旁哪项最危险？',array['佩戴护目镜','宽松衣袖靠近轴','保持距离','使用防护罩'],1),
(33,'测试安全','光幕被遮挡后设备应？',array['继续运行','停止危险运动','提高速度','只报警'],1),
(34,'测试安全','拆卸弹簧部件应？',array['快速拆开','缓慢释放储能','直接剪断','徒手按住'],1),
(35,'测试安全','进入危险区前应确认？',array['声音变小','危险能源已隔离','同事在旁','照明足够'],1),
(36,'测试安全','防护装置受损时应？',array['继续使用','不得启动并报告','胶带固定','降速运行'],1),
(37,'测试安全','高温部件维修前应？',array['喷水立即拆','等待冷却','普通手套即可','加快拆'],1),
(38,'测试安全','安全标志红色通常表示？',array['安全状态','禁止或停止','必须执行','一般信息'],1),
(39,'测试安全','双手按钮主要目的？',array['提高速度','双手远离危险区','降低噪声','节省空间'],1),
(40,'测试安全','设备试运行推荐顺序？',array['负载→空载→点动','手动→点动→空载→负载','高速→低速','直接负载'],1),
(41,'测试安全','发现电线破损应？',array['继续使用','断电并报修','纸缠绕','用脚移开'],1),
(42,'测试安全','可以用压缩空气清洁身体吗？',array['可以','不可以','低压可以','只吹衣服可以'],1),
(43,'测试安全','起吊物下方可以站人吗？',array['短暂停留可以','不可以','戴安全帽即可','有人看护即可'],1),
(44,'测试安全','高处作业首先要？',array['确认防坠措施','加快速度','减少工具','关闭照明'],0),
(45,'测试安全','化学品进入眼睛优先？',array['揉眼','按要求冲洗并求助','闭眼休息','用纸擦'],1),
(46,'测试安全','机器运动夹点最可能造成？',array['夹挤伤害','听力提升','照明不足','温度下降'],0),
(47,'测试安全','防护罩设计不应产生？',array['物理屏障','新的尖锐边缘','安全距离','牢固连接'],1),
(48,'测试安全','安全装置被人为旁路，应？',array['继续生产','立即停止并恢复','记录即可','降低速度'],1),
(49,'测试安全','通道被物料堵塞，应？',array['绕行','清理并保持畅通','跨越','关闭标识'],1),
(50,'测试安全','异常振动突然增大，应？',array['继续观察','停机检查','提高转速','关闭报警'],1),
(51,'设计基础','设计评审主要目的之一？',array['尽早发现风险','替代所有测试','只确认外观','减少记录'],0),
(52,'设计基础','图纸尺寸未标单位时？',array['凭经验猜','确认默认单位','按最大值','忽略单位'],1),
(53,'设计基础','公差过紧通常导致？',array['制造成本可能上升','零件一定更轻','装配一定更快','强度自动提高'],0),
(54,'设计基础','圆角设计通常有助于？',array['减少应力集中','增加尖角','取消装配','提高噪声'],0),
(55,'设计基础','关键尺寸应优先？',array['清晰标注并验证','隐藏备注','口头说明','不设公差'],0),
(56,'设计基础','设计变更后最重要？',array['更新受控资料并通知','只改个人文件','删除旧记录','口头通知'],0),
(57,'设计基础','DFMEA用于？',array['识别潜在失效与风险','计算工资','排会议室','采购用品'],0),
(58,'设计基础','材料选择首先匹配？',array['功能、环境和风险要求','颜色偏好','供应商名称','文件大小'],0),
(59,'设计基础','装配方向易装反优先？',array['防错设计','增加提醒','让员工记住','取消检验'],0),
(60,'设计基础','螺钉反复松动优先检查？',array['扭矩与防松方案','包装颜色','图纸字体','工号格式'],0),
(61,'设计基础','可维修性设计考虑？',array['工具和维护空间','隐藏紧固件','增加步骤','取消标识'],0),
(62,'设计基础','结构干涉检查最好在？',array['设计阶段','量产后','投诉后','报废后'],0),
(63,'设计基础','对称零件易混装可采用？',array['差异化特征或防错','完全相同标识','取消方向','只靠培训'],0),
(64,'设计基础','设计输入不清晰时？',array['先澄清再设计','自行假设','跳过评审','直接量产'],0),
(65,'设计基础','基准主要作用？',array['统一测量定位参考','增加重量','改变材料','减少颜色'],0),
(66,'设计基础','尺寸链分析用于？',array['评估装配累积影响','员工数量','包装颜色','设备功耗'],0),
(67,'设计基础','样机测试失败后？',array['定位原因并闭环','只重测','修改结果','忽略'],0),
(68,'设计基础','安全设计优先顺序？',array['先消除风险再防护','先贴警告','只配PPE','只培训'],0),
(69,'设计基础','锐边靠近手持区域？',array['倒角或圆角','保留定位','涂色','提高速度'],0),
(70,'设计基础','防护罩常需拆卸应考虑？',array['安全维护和互锁','随机螺钉','取消防护','只贴标签'],0),
(71,'设计基础','图纸版本不一致时？',array['以受控有效版本为准','任选一个','最旧版本','自己合并'],0),
(72,'设计基础','密封设计首先明确？',array['介质、压力和温度','标签颜色','部门人数','会议时间'],0),
(73,'设计基础','人体工学主要关注？',array['使用舒适与风险','软件版本','采购周期','仓库面积'],0),
(74,'设计基础','设计验证核心问题？',array['输出是否满足输入','订单是否付款','会议是否结束','人员是否齐全'],0),
(75,'设计基础','设计确认更关注？',array['是否满足预期用途','图纸是否打印','文件是否压缩','电脑是否联网'],0),
(76,'测试质量','重复测量波动大先检查？',array['测量系统和方法','餐单','文件名','显示器'],0),
(77,'测试质量','测试前校准仪器目的？',array['保证测量可信','改善外观','样品归零','改变标准'],0),
(78,'测试质量','测试样品数量为0能得结论？',array['能','不能','凭经验能','照片即可'],1),
(79,'测试质量','测试条件偏离标准应？',array['记录偏差并评估','隐藏','直接通过','删除数据'],0),
(80,'测试质量','测试结果应保留？',array['原始数据和条件','只保留结论','只口头','只标题'],0),
(81,'测试质量','量具超过校准有效期？',array['停止使用并处理','继续使用','修改日期','测非关键尺寸'],0),
(82,'测试质量','GR&R主要评估？',array['测量系统变差','材料价格','工时','包装强度'],0),
(83,'测试质量','测试失败第一步？',array['确认条件、样品和设备','修改规格','删除失败记录','重复到通过'],0),
(84,'测试质量','对照样品作用？',array['帮助比较和验证测试状态','替代所有样品','提高转速','减少记录'],0),
(85,'测试质量','抽样检验风险？',array['可能漏掉部分不良','一定检出全部不良','无需标准','无需随机'],0),
(86,'测试质量','测试记录至少包含？',array['样品、条件、结果','只有名字','只有日期','只有照片'],0),
(87,'测试质量','仪器分辨率相对公差应？',array['足够小','尽量大','完全无关','等于零'],0),
(88,'测试质量','测试中设备异常应？',array['暂停并记录','继续到结束','删除报警','更改结果'],0),
(89,'测试质量','首件确认主要目的？',array['验证开工条件与输出','替代量产检验','只看包装','统计出勤'],0),
(90,'测试质量','不良品应？',array['识别、隔离并记录','混入良品','删除标签','返工不记录'],0),
(91,'测试质量','测试方法变更后？',array['评审并验证','直接使用','只通知一人','隐藏旧方法'],0),
(92,'测试质量','温度影响测量时？',array['控制或记录温度','忽略温度','加快读数','更换操作者'],0),
(93,'测试质量','数据出现离群点？',array['调查原因再处理','直接删除','改成平均值','全部判废'],0),
(94,'测试质量','测试结论应基于？',array['数据和判定准则','个人感觉','职位高低','文件颜色'],0),
(95,'测试质量','复测通过是否否定首次失败？',array['不是，应调查差异','是','只看最后一次','随意'],0),
(96,'测试质量','测试样品应如何标识？',array['唯一且可追溯','只写颜色','无需标识','口头记住'],0),
(97,'测试质量','测试前应核对什么？',array['方法、设备和样品状态','午餐时间','人员工龄','文件颜色'],0),
(98,'测试质量','发现记录填写错误应？',array['按流程更正并保留痕迹','直接涂黑','撕掉重写且不留痕','忽略'],0),
(99,'测试质量','测试重复性差时应？',array['检查操作方法和夹具','修改合格标准','只取最好结果','停止记录'],0),
(100,'测试质量','判定合格应依据？',array['批准的规格和标准','操作者感觉','历史最好值','客户未投诉'],0);
insert into public.quiz_control(id,is_open,admin_hash) values(1,false,encode(extensions.digest('ChangeAdmin2026!','sha256'),'hex')) on conflict(id) do nothing;
create or replace function public.quiz_get_control() returns jsonb language sql security definer set search_path=public stable as $$select jsonb_build_object('is_open',is_open) from quiz_control where id=1$$;
create or replace function public.quiz_start(p_name text,p_employee_id text) returns uuid language plpgsql security definer set search_path=public as $$declare a uuid;q int[];begin if not public.event_check_employee(coalesce(p_name,''),p_employee_id) then raise exception '工号不在名单中，请核对（注意前导零）';end if;if not(select is_open from quiz_control where id=1) then raise exception '答题尚未开放';end if;if exists(select 1 from quiz_attempts where employee_id=trim(p_employee_id) and completed_at is not null) then raise exception '该工号已完成挑战';end if;select array_agg(id) into q from(select id from quiz_questions order by random() limit 10)s;insert into quiz_attempts(name,employee_id,question_ids) values(left(trim(p_name),20),left(trim(p_employee_id),30),q) returning id into a;return a;end$$;
create or replace function public.quiz_get_question(p_attempt_id uuid,p_index int) returns jsonb language sql security definer set search_path=public stable as $$select jsonb_build_object('category',q.category,'question',q.question,'options',q.options) from quiz_attempts a join quiz_questions q on q.id=a.question_ids[p_index+1] where a.id=p_attempt_id and a.completed_at is null and p_index between 0 and 9$$;
create or replace function public.quiz_get_live_time(p_attempt_id uuid) returns int language sql security definer set search_path=public stable as $$select floor(extract(epoch from(now()-started_at)))::int+penalty_seconds from quiz_attempts where id=p_attempt_id$$;
create or replace function public.quiz_answer(p_attempt_id uuid,p_index int,p_option int) returns jsonb language plpgsql security definer set search_path=public as $$declare a quiz_attempts;qid int;ok boolean;tot int;begin select * into a from quiz_attempts where id=p_attempt_id for update;if a.completed_at is not null or a.current_index<>p_index then raise exception '题目状态无效';end if;qid:=a.question_ids[p_index+1];select correct_index=p_option into ok from quiz_questions where id=qid;update quiz_attempts set current_index=current_index+1,wrong_count=wrong_count+(case when ok then 0 else 1 end),penalty_seconds=penalty_seconds+(case when ok then 0 else 15 end) where id=p_attempt_id;if p_index=9 then tot:=floor(extract(epoch from(now()-a.started_at)))::int+a.penalty_seconds+(case when ok then 0 else 15 end);update quiz_attempts set completed_at=now(),total_seconds=tot where id=p_attempt_id;end if;return jsonb_build_object('correct',ok);end$$;
create or replace function public.quiz_leaderboard() returns table(name text,employee_id text,total_seconds int) language sql security definer set search_path=public stable as $$select name,employee_id,total_seconds from quiz_attempts where completed_at is not null order by total_seconds,completed_at limit 100$$;
create or replace function public.quiz_admin_ok(p text) returns boolean language sql security definer set search_path=public,extensions stable as $$select admin_hash=encode(extensions.digest(p,'sha256'),'hex') from quiz_control where id=1$$;
create or replace function public.quiz_admin_state(p_admin_password text) returns jsonb language plpgsql security definer set search_path=public as $$begin if not quiz_admin_ok(p_admin_password) then raise exception '验证失败';end if;return (select jsonb_build_object('is_open',is_open,'count',(select count(*) from quiz_attempts where completed_at is not null)) from quiz_control where id=1);end$$;
create or replace function public.quiz_admin_set_open(p_admin_password text,p_open boolean) returns void language plpgsql security definer set search_path=public as $$begin if not quiz_admin_ok(p_admin_password) then raise exception '验证失败';end if;update quiz_control set is_open=p_open where id=1;end$$;
create or replace function public.quiz_admin_clear(p_admin_password text) returns void language plpgsql security definer set search_path=public as $$begin if not quiz_admin_ok(p_admin_password) then raise exception '验证失败';end if;delete from quiz_attempts;end$$;
grant execute on function public.quiz_get_control(),public.quiz_start(text,text),public.quiz_get_question(uuid,int),public.quiz_get_live_time(uuid),public.quiz_answer(uuid,int,int),public.quiz_leaderboard(),public.quiz_admin_state(text),public.quiz_admin_set_open(text,boolean),public.quiz_admin_clear(text) to anon,authenticated;

-- ============================================================
-- 【③ 员工名单：528 人】来源：site/employees.sql
-- ============================================================

-- 年会名单导入：528 人，来源 年会名单 - 抽奖游戏.xlsx
insert into public.employees(employee_id,name) values
('827314','Barry Pears'),
('001215','George Fung'),
('148791','云玲丽'),
('218216','罗兰'),
('118233','王玲'),
('305874','黄楚梅'),
('357640','陈勇'),
('275659','郑正秀'),
('43762','刘黎明'),
('42682','曾小菊'),
('813455','王巧雅'),
('815226','周丹丹'),
('64859','魏娜'),
('813085','王展富'),
('814602','刘倩'),
('811549','刘小琴'),
('819472','吴爱贤'),
('813084','黎震东'),
('825874','王晓娜'),
('848829','叶晓琳'),
('457782','张杨俊'),
('822118','陆艳荣'),
('865784','叶敏强'),
('819877','郭诗娟'),
('56600','江增强'),
('222776','姚杰镔'),
('813411','欧家伟'),
('814523','占俊强'),
('819033','徐維偉'),
('822085','许观明'),
('822835','谢德盛'),
('849150','杨子鹏'),
('322488','袁青'),
('820671','程帅奇'),
('822796','张素珍'),
('59863','黎友锐'),
('811983','张利'),
('812980','汪进林'),
('819491','韦杨'),
('819429','黄勇航'),
('822087','阳立豪'),
('385778','周时良'),
('814828','郑臻'),
('871611','叶惠婷'),
('230063','林海凌'),
('32766','韓德勇'),
('820892','黎志明'),
('821863','聶文'),
('79180','談英翔'),
('289765','何熹'),
('819729','盘飞'),
('832917','余长青'),
('284566','莫德永'),
('323664','蔡昊明'),
('395579','裴周航'),
('812944','戴富杰'),
('23111','张艳军'),
('25669','李平'),
('37438','金德祥'),
('159945','朱玲燕'),
('300165','彭利'),
('326956','谢建'),
('388650','劉富'),
('810833','羅發吉'),
('818990','张铮铮'),
('820235','肖磊'),
('822019','尚泽琰'),
('822323','胡一凡'),
('828005','张乔杰'),
('872783','刘盈锋'),
('287438','陈耀良'),
('324335','朱聪'),
('326434','王卫兵'),
('811733','李国瑜'),
('819473','毛远飞'),
('821004','辛青岳'),
('823209','文志权'),
('84766','李铭'),
('57210','孙晓平'),
('268938','程立'),
('872817','洪婉仪'),
('625265','肖南坤'),
('84884','柳莉'),
('98969','唐伟'),
('802885','王玮'),
('601604','崔裕坚'),
('78420','苏陶霞'),
('71208','皮八兴'),
('597817','邓珍梅'),
('58956','黄永南'),
('595188','庄才余'),
('593408','黄先安'),
('492159','龙路得'),
('504621','邵婉仪'),
('472756','陈仲飞'),
('369121','张晓东'),
('412412','王丹'),
('44894','谭德才'),
('240689','张莎'),
('28569','范铎'),
('273959','姚美惠'),
('9228','赖军'),
('107155','吴翠云'),
('18865','李湖海'),
('100146','米兴元'),
('22008','周辉'),
('235943','施华'),
('79254','郑永仓'),
('618242','詹启光'),
('368463','庞毅'),
('300170','郑岳平'),
('12957','汪勇'),
('11523','彭明智'),
('79473','文涛'),
('318512','周红艳'),
('272334','粟争争'),
('17058','陈志武'),
('143349','林凌'),
('239264','羊海英'),
('625933','于家娥'),
('500265','王素兰'),
('389629','郑丹'),
('109919','肖向阳'),
('153850','尹运红'),
('134052','曾桓辉'),
('871691','林洚晓'),
('871688','文永祥'),
('871668','刘楚鑫'),
('241387','黄春娇'),
('238933','董甜'),
('29185','熊国辉'),
('267849','王卫兵'),
('52631','刘仕春'),
('82220','何俊云'),
('86532','邵平'),
('256056','高金华'),
('322381','韦挺'),
('367843','杨洪亮'),
('872832','沙鑫志'),
('244003','严江生'),
('286932','吴耀辉'),
('336959','彭裕坤'),
('327908','刘文章'),
('872036','范斌'),
('57271','李照海'),
('818970','汪维鸿'),
('813698','韦文智'),
('819640','邓海鹏'),
('330319','张仕毫'),
('298240','龙伟强'),
('310436','莫博雄'),
('386406','张平'),
('388594','徐健建'),
('394077','姚应'),
('815071','王富麟'),
('814684','梁育铭'),
('87017','陈恩'),
('821294','覃情'),
('224320','王吉良'),
('227134','吴金松'),
('235486','樊鑫'),
('25074','郑风'),
('102123','汪之权'),
('319094','喻广'),
('243044','陈军然'),
('566963','杨必旺'),
('566964','何建武'),
('851936','蔡如姬'),
('135850','张文凯'),
('821651','黃一樑'),
('823636','林嘉偉'),
('227027','饶丽芳'),
('31887','蔡俊生'),
('35031','吴俊萍'),
('149052','郭维丹'),
('363840','冯秋君'),
('300528','陈国祥'),
('364615','金鸣'),
('813267','刘畅'),
('811797','肖莹'),
('814668','侯志方'),
('814567','王阳成'),
('64964','孙凌翔'),
('823179','王鑫'),
('89353','楚林'),
('87383','刘奇'),
('235935','李华森'),
('154085','马晓红'),
('222588','毛武兵'),
('290319','孙广远'),
('243915','雷强'),
('359294','张晓强'),
('811858','萧泳良'),
('86847','杨陈养'),
('824861','吴旭奎'),
('822136','陈津福'),
('816049','陈家辉'),
('874094','刘勋'),
('811839','黄齐赏'),
('358765','曾爱琼'),
('550152','谭晓欢'),
('823863','沈伟飞'),
('825238','廖永飞'),
('821983','陈友洲'),
('823827','张祖堂'),
('820941','翟洋'),
('226629','沈俊冬'),
('871617','郭菊'),
('871649','陈荧荧'),
('871657','彭隽烨'),
('871664','许诗宇'),
('871761','江郑才'),
('871768','谢才本'),
('871905','韩宇杰'),
('871991','杨书雁'),
('872576','朱承强'),
('253094','江伟'),
('296948','刘昆明'),
('19105','杨涛'),
('236649','吴源柏'),
('317174','叶旺南'),
('296949','郭钊杰'),
('45112','黄宇'),
('57410','赵江'),
('59451','赵建国'),
('811799','谭周示'),
('69660','刘亚宾'),
('812842','何攀'),
('811824','潘春喜'),
('810834','潘家兴'),
('86791','李盛平'),
('822738','陈康'),
('811594','马少蒙'),
('821794','戴志锴'),
('820600','贾云砚'),
('811831','鲁莲莲'),
('814918','陈家伟'),
('812165','周思行'),
('811809','郭俊杰'),
('813174','张怡'),
('826116','黄国越'),
('822503','李运南'),
('825734','林少云'),
('826930','罗鑫蛟'),
('822748','彭贞儿'),
('830292','吴兵兵'),
('289269','高俊杰'),
('321778','蔡丹文'),
('332828','吴丽娟'),
('295375','赵晓飞'),
('295156','黄曦桥'),
('368092','夏启培'),
('822231','陈妙玲'),
('824836','曹景茹'),
('828323','张熊'),
('271624','肖经鉴'),
('242069','明强'),
('241889','徐良红'),
('20508','梁天亮'),
('25778','邱小平'),
('362524','钟俊杰'),
('43300','张鹏'),
('388987','周启立'),
('37865','袁红春'),
('42046','颜继洲'),
('43772','吴小勇'),
('388600','周莹莹'),
('811557','刘霄'),
('811103','章俊'),
('76756','陈锦耀'),
('64487','梁观富'),
('815092','徐长辉'),
('813547','宁刚'),
('821272','李海舜'),
('813421','薛展标'),
('84677','麦艺'),
('826708','陈积发'),
('820278','罗海龙'),
('872322','邹顺达'),
('153522','尹国鸿'),
('263420','刘辉述'),
('233802','唐海丰'),
('287440','覃天奎'),
('284487','叶幼兵'),
('32181','李碧华'),
('324334','朱君卓'),
('299109','胡贻强'),
('388598','蔡伟煌'),
('42045','柴文杰'),
('36964','辛运强'),
('388691','吴慧明'),
('811582','陈莹飞'),
('820189','严乐'),
('820190','黄金灿'),
('820903','邓延标'),
('811115','曾强'),
('813546','罗加力'),
('813708','陈顺友'),
('814848','方春昊'),
('815753','徐展'),
('819730','张术'),
('810607','周颖华'),
('811798','陆世满'),
('64544','王孝锋'),
('821376','李闽南'),
('91908','颜任强'),
('823684','周聪'),
('819842','何涛'),
('822242','姚吴恙'),
('825308','刘恒坤'),
('828216','臧爱春'),
('812483','Daniel Hong'),
('80128','刘海蓉'),
('98495','周金林'),
('150636','Stephane Blanchard'),
('821275','杨健长'),
('875088','向文杰'),
('382827','王印祥'),
('822650','周云龙'),
('873683','陈宇阳'),
('819621','黄泽周'),
('364781','郭可可'),
('831248','杨威龙'),
('823660','冯昌泉'),
('814554','匡灵童'),
('339156','胡黎辉'),
('372639','黄建航'),
('872789','马炜袁'),
('823783','陈文涛'),
('59608','杨旺平'),
('57129','陈义发'),
('330098','何永煜'),
('871465','周若愚'),
('38846','唐克辉'),
('324292','唐国金'),
('263424','李孟胜'),
('822066','林智杰'),
('815093','柳兴琴'),
('384195','陈胜祥'),
('821409','袁锦辉'),
('224120','贺雄伟'),
('97381','王超'),
('254261','关欣仪'),
('814442','张宇超'),
('811541','郑智轩'),
('828404','林文炎'),
('1418','郑宗峰'),
('158203','姚小伦'),
('334934','吴裕彬'),
('813252','谢辉'),
('55566','李晓波'),
('821967','傅良康'),
('820599','苏金柱'),
('21442','宋华兵'),
('821997','何远城'),
('80747','梁锦生'),
('823212','杜嘉怡'),
('826315','陈珊珊'),
('823399','黄绮莉'),
('56734','石美红'),
('59842','潘桂香'),
('823635','李智'),
('45550','覃玉妹'),
('29097','郭文钰'),
('21633','陈小花'),
('39222','赵军丽'),
('32338','付平晖'),
('45220','冯良'),
('324288','尹子琳'),
('323442','陈彩红'),
('8422','刘少英'),
('283006','官珍'),
('822090','薛小岗'),
('813115','张兴勇'),
('814674','柯昌彦'),
('826580','付冰芯'),
('873987','言博林'),
('259194','廖宁康'),
('547477','戴帆'),
('509058','方李恩'),
('833853','曾振宇'),
('812157','吴双'),
('154498','张国安'),
('242940','吴新凤'),
('238934','伍双江'),
('133628','熊义勇'),
('362125','李忠鹏'),
('73925','王德强'),
('76670','乔瑞红'),
('811133','彭龙'),
('813437','陈联凤'),
('79264','韦开明'),
('812987','黄伟梁'),
('872628','尹伟谦'),
('25050','任宏胜'),
('222981','李超'),
('289511','黄康'),
('394298','陈啸东'),
('388652','陈满河'),
('819057','蒋卢佳'),
('814458','胡涛'),
('810791','潘志荣'),
('812457','陶光成'),
('71350','周劲锋'),
('76533','周桂芳'),
('812586','陈丰格'),
('84009','张清锋'),
('872158','李源鹏'),
('298366','曹咏明'),
('813201','杨一林'),
('812903','王亮'),
('821277','王浩泉'),
('823096','周键航'),
('812236','曾彪'),
('822901','刘沛雄'),
('823785','宋于俭'),
('10290','覃正霞'),
('10973','黄菊丝'),
('361826','张涛'),
('24970','王良和'),
('315562','陈石岚'),
('268091','方锦添'),
('330669','陈俊冀'),
('286935','何善成'),
('269009','王仁杰'),
('312111','李岩'),
('813214','方家荣'),
('818961','梁铿明'),
('812143','左卫'),
('813959','陶显飞'),
('871618','万意'),
('872940','晁熙'),
('817469','张新阳'),
('816053','王自军'),
('816485','杨盛东'),
('815097','岳阳'),
('815100','钟艾君'),
('818883','王世海'),
('823792','朱秋高'),
('155384','梁娣'),
('362518','李宗芬'),
('24992','周杨剑'),
('263423','张保安'),
('22754','李永民'),
('388677','方仲康'),
('385836','孙继光'),
('388401','李绍律'),
('812979','朱志均'),
('815099','胡真'),
('80244','周维安'),
('813511','孙炜'),
('813557','李丽锋'),
('818307','杨超坤'),
('73198','谢立华'),
('823405','刘强'),
('824012','陈茂春'),
('82705','江春兰'),
('820243','潘磊'),
('872751','黎祯钦'),
('812887','文超'),
('295908','汪芳'),
('388679','黄梓腾'),
('388680','谢焕发'),
('812760','张叶'),
('819402','吴金锋'),
('813291','陈国轩'),
('813101','罗海明'),
('813480','郭溪'),
('815095','袁丽霞'),
('811547','江欣'),
('811550','陈梓聪'),
('819859','王锦涛'),
('823705','钟伟杰'),
('240990','Albert Lim'),
('812891','Gavin Gao Yong Sheng'),
('814986','Andrew Lo Yuk Tung'),
('813370','Anthony Tsui Yung Fai'),
('827362','Jeff Loebig'),
('110571','叶德安'),
('811176','Frank Jacob Bedaux'),
('809290','Ng Wing Leung'),
('136103','万亮'),
('131266','钟新建'),
('823185','梁启荣'),
('114014','邹芸'),
('812858','陈裕合'),
('108969','李金勇'),
('288950','何群'),
('823679','黄志强'),
('233803','扶东崎'),
('813680','余丙胜'),
('823737','林强群'),
('824867','李巾'),
('109705','王雪松'),
('139475','杨宏伟'),
('822430','左小明'),
('226193','梁静文'),
('830869','Kam Chan Kam Man'),
('134134','黄燕'),
('126912','黎菊英'),
('163144','陈当禹'),
('135982','徐伟强'),
('120913','张燕菊'),
('291408','李赛先'),
('256880','陈沛芬'),
('299833','Edwin Chan Kin Shing'),
('275747','张建城'),
('388988','杨浩'),
('291074','李海东'),
('275912','王楚雄'),
('275692','任作家'),
('116655','郭辉'),
('306677','李芬芳'),
('818903','陈飞龙'),
('390686','韩志杰'),
('801350','王程义'),
('275637','安莉玲'),
('821307','蓝福桥'),
('807679','曾思春'),
('389537','陈志强'),
('119803','李亿武'),
('223169','瞿静'),
('816023','欧楚惠'),
('323576','尹彩银'),
('813442','Amelie Rohn'),
('131231','杨然'),
('229554','丁凯丽'),
('478978','廖陈缘')
on conflict(employee_id) do update set name=excluded.name;

-- ============================================================
-- 【④ 管理员双账号 + 一键复位（须在②之后）】来源：site/admin-reset.sql
-- ============================================================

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
