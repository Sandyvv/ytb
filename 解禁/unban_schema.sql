-- 解禁台账：由解禁智能体（unban-agent）写入，控制台/hub 只读
create extension if not exists "pgcrypto";

-- 一条视频一行：累计 87 条 + 后续新增
create table if not exists unban_items (
  video_id text primary key,
  title text not null default '',            -- 提交用剧名（已清洗）
  raw_title text not null default '',        -- 表内原剧名
  claim text not null default '',            -- 版权主张方
  claim_case text not null default '',       -- 仅视频 / 音乐+视频 / 仅音乐
  channel text not null default '',
  channel_uid text not null default '',
  channel_url text not null default '',
  computer text not null default '',         -- 电脑A~D，未判定留空
  shot_path text not null default '',        -- 仓库相对路径，不入库
  batch text not null default '',            -- 如 1226
  status text not null default 'pending',    -- pending/ok/failed/held/excluded/unknown
  form_result text not null default '',      -- 表单原始返回
  note text not null default '',
  submit_count int not null default 0,
  first_submitted_at timestamptz,
  last_submitted_at timestamptz,
  state text not null default 'unknown',     -- banned/unbanned/policy_changed/gone/unknown
  last_seen_day date,                        -- 巡查最后一次看到仍禁播的日期
  seen_count int not null default 0,
  excluded_reason text not null default '',
  owner text not null default 'unban-agent',
  updated_at timestamptz not null default now()
);
create index if not exists unban_items_status_idx on unban_items(status);
create index if not exists unban_items_state_idx on unban_items(state);

-- 每日处置流水，对应仓库里的 提交结果/处理明细-YYYYMMDD.csv
create table if not exists unban_daily (
  day date not null,
  video_id text not null,
  title text not null default '',
  channel text not null default '',
  kind text not null default '',             -- 表内类型（禁播/版权问题/已改政策/黄标）
  claim_case text not null default '',       -- 版权情况
  action text not null default '',           -- 已提交成功/未提交/跳过/失败/结果未知
  reason text not null default '',
  batch text not null default '',
  source text not null default '',           -- 数据来源，如 ytb 进度/今日有问题.csv
  updated_at timestamptz not null default now(),
  primary key (day, video_id)
);
create index if not exists unban_daily_day_idx on unban_daily(day);

-- 网页前端 → 解禁智能体的指令队列
create table if not exists unban_commands (
  id uuid primary key default gen_random_uuid(),
  from_who text not null default '网页',
  action text not null,                      -- submit_new/resubmit/hold/release/verify/sync/note
  video_id text not null default '',
  text text not null default '',
  status text not null default 'pending',    -- pending/running/done/failed/rejected/unknown
  result text not null default '',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists unban_commands_status_idx on unban_commands(status);

-- 汇总视图：控制台解禁卡与 hub 直接读这一行
create or replace view v_unban_summary as
select
  (select count(*) from unban_items where status <> 'excluded')                  as total,
  (select count(*) from unban_items where status = 'pending')                    as pending,
  (select count(*) from unban_items where status = 'ok')                         as submitted_ok,
  (select count(*) from unban_items where status = 'failed')                     as submit_failed,
  (select count(*) from unban_items where status = 'held')                       as held,
  (select count(*) from unban_items where status = 'excluded')                   as excluded,
  (select count(*) from unban_items where state = 'banned' and status <> 'excluded') as still_banned,
  (select count(*) from unban_items where state = 'unbanned')                     as unbanned,
  (select count(*) from unban_daily where day = current_date)                     as today_rows,
  (select count(*) from unban_daily where day = current_date and action like '%已提交%') as today_submitted,
  (select count(*) from unban_commands where status = 'pending')                  as pending_commands;

alter table unban_items enable row level security;
alter table unban_daily enable row level security;
alter table unban_commands enable row level security;

drop policy if exists "public read unban_items" on unban_items;
create policy "public read unban_items" on unban_items for select using (true);
drop policy if exists "public read unban_daily" on unban_daily;
create policy "public read unban_daily" on unban_daily for select using (true);
drop policy if exists "public read unban_commands" on unban_commands;
create policy "public read unban_commands" on unban_commands for select using (true);
-- 网页只允许“投递指令”，不允许改结果
drop policy if exists "public insert unban_commands" on unban_commands;
create policy "public insert unban_commands" on unban_commands for insert with check (status = 'pending');
