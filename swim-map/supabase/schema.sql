-- 🏊 자유수영 후기 지도 — Supabase 스키마 (2026-12-11)
-- Supabase SQL Editor 에서 그대로 실행합니다. 여러 번 실행해도 안전합니다.
-- 기존 김밥 지도(gimbap-map)와 같은 프로젝트(znvjpsckjktmlindnajf)를 쓰며,
-- 관리자 PIN 은 두 지도가 함께 쓰는 public.admin_config 하나를 공유합니다 (PIN 0721).

create extension if not exists pgcrypto with schema extensions;

/* ---------------- 테이블 ---------------- */
create table if not exists public.swim_pools (
  id              text primary key,
  name            text not null,
  area            text not null default '',
  address         text not null default '',
  free_swim_hours text not null default '',
  fee             text not null default '',
  phone           text not null default '',
  lane_length     text not null default '25m' check (lane_length in ('25m','50m','기타')),
  water_type      text not null default '일반 락스' check (water_type in ('일반 락스','해수·인공해수','기타')),
  break_time      text not null default '정보 없음',
  lane_signs      text not null default '정보 없음',
  naver_id        text,
  lat             double precision,
  lng             double precision,
  status          text not null default 'pending' check (status in ('approved','pending','rejected')),
  submitted_by    text not null default '',
  created_at      timestamptz not null default now()
);

-- 목록 노출 순서 (작을수록 먼저). 새로 신청된 수영장은 100 으로 뒤에 붙습니다.
alter table public.swim_pools add column if not exists sort_order int not null default 100;

create table if not exists public.swim_reviews (
  id            bigint generated always as identity primary key,
  pool_id       text not null references public.swim_pools(id) on delete cascade,
  voter_id      text not null,
  nickname      text not null,
  swimmer_level text not null check (swimmer_level in ('초급','중급','상급','마스터즈')),
  rating        int  not null check (rating between 1 and 5),
  water_quality text not null default '' check (water_quality in ('','매우 맑음','보통','아쉬움')),
  crowdedness   text not null default '' check (crowdedness in ('','여유','적당','북적임')),
  manner        text not null default '' check (manner in ('','매너 좋음','보통','아쉬움')),
  comment       text not null default '',
  updated_at    timestamptz not null default now(),
  unique (pool_id, voter_id)
);
create index if not exists swim_reviews_pool_idx on public.swim_reviews (pool_id);

-- 관리자 PIN 해시 보관용 (김밥 지도와 공유). RLS 켜고 정책을 하나도 만들지 않아 anon 은 읽을 수 없습니다.
create table if not exists public.admin_config (
  id         text primary key default 'main',
  pin_hash   text not null,
  created_at timestamptz not null default now()
);

/* ---------------- 권한 ---------------- */
grant usage on schema public to anon, authenticated;
grant select, insert on public.swim_pools to anon, authenticated;
grant select, insert, update on public.swim_reviews to anon, authenticated;
grant usage, select on all sequences in schema public to anon, authenticated;

/* ---------------- RLS ---------------- */
alter table public.swim_pools   enable row level security;
alter table public.swim_reviews enable row level security;
alter table public.admin_config enable row level security;

-- pools: 승인된 수영장만 읽기, 신청은 'pending' 으로만 넣기. 수정·삭제는 정책 없음 = anon 불가.
drop policy if exists swim_pools_select_approved on public.swim_pools;
create policy swim_pools_select_approved on public.swim_pools
  for select to anon, authenticated
  using (status = 'approved');

drop policy if exists swim_pools_insert_pending on public.swim_pools;
create policy swim_pools_insert_pending on public.swim_pools
  for insert to anon, authenticated
  with check (status = 'pending' and char_length(btrim(name)) between 1 and 40);

-- reviews: 승인된 수영장의 후기만 읽기/쓰기. 한 사람(기기) 한 표는 unique(pool_id, voter_id).
drop policy if exists swim_reviews_select_approved on public.swim_reviews;
create policy swim_reviews_select_approved on public.swim_reviews
  for select to anon, authenticated
  using (exists (select 1 from public.swim_pools p where p.id = swim_reviews.pool_id and p.status = 'approved'));

drop policy if exists swim_reviews_insert_approved on public.swim_reviews;
create policy swim_reviews_insert_approved on public.swim_reviews
  for insert to anon, authenticated
  with check (exists (select 1 from public.swim_pools p where p.id = swim_reviews.pool_id and p.status = 'approved'));

drop policy if exists swim_reviews_update_own on public.swim_reviews;
create policy swim_reviews_update_own on public.swim_reviews
  for update to anon, authenticated
  using (exists (select 1 from public.swim_pools p where p.id = swim_reviews.pool_id and p.status = 'approved'))
  with check (exists (select 1 from public.swim_pools p where p.id = swim_reviews.pool_id and p.status = 'approved'));

-- 후기 삭제는 anon 에게 직접 열지 않습니다. '내 후기 지우기' RPC 와 관리자 RPC 만 지웁니다.

/* ---------------- 후기 잠금 트리거 ---------------- */
create or replace function public.swim_reviews_touch() returns trigger
language plpgsql as $$
begin
  if new.pool_id is distinct from old.pool_id or new.voter_id is distinct from old.voter_id then
    raise exception 'pool_id와 voter_id는 바꿀 수 없어요';
  end if;
  new.updated_at := now();
  return new;
end $$;

drop trigger if exists swim_reviews_touch on public.swim_reviews;
create trigger swim_reviews_touch before update on public.swim_reviews
  for each row execute function public.swim_reviews_touch();

/* ---------------- 관리자 함수 ---------------- */
create or replace function public.admin_ok(pin text) returns boolean
language sql stable security definer set search_path = public, extensions as $$
  select exists (
    select 1 from public.admin_config c
    where c.id = 'main' and c.pin_hash = extensions.crypt(coalesce(pin, ''), c.pin_hash)
  );
$$;

create or replace function public.swim_admin_list_pending(pin text)
returns table (id text, name text, area text, address text, free_swim_hours text, fee text,
               phone text, lane_length text, water_type text, break_time text, lane_signs text,
               naver_id text, lat double precision, lng double precision,
               submitted_by text, created_at timestamptz)
language plpgsql security definer set search_path = public, extensions as $$
begin
  if not public.admin_ok(pin) then
    raise exception 'invalid_pin' using errcode = '28000';
  end if;
  return query
    select p.id, p.name, p.area, p.address, p.free_swim_hours, p.fee, p.phone,
           p.lane_length, p.water_type, p.break_time, p.lane_signs,
           p.naver_id, p.lat, p.lng, p.submitted_by, p.created_at
      from public.swim_pools p
     where p.status = 'pending'
     order by p.created_at asc;
end $$;

create or replace function public.swim_admin_set_status(pin text, target_id text, new_status text)
returns json language plpgsql security definer set search_path = public, extensions as $$
begin
  if not public.admin_ok(pin) then
    raise exception 'invalid_pin' using errcode = '28000';
  end if;
  if new_status not in ('approved', 'pending', 'rejected') then
    raise exception 'bad_status';
  end if;
  if new_status = 'rejected' then
    delete from public.swim_pools where id = target_id;
    return json_build_object('ok', true, 'id', target_id, 'status', 'deleted');
  end if;
  update public.swim_pools set status = new_status where id = target_id;
  if not found then
    raise exception 'not_found';
  end if;
  return json_build_object('ok', true, 'id', target_id, 'status', new_status);
end $$;

create or replace function public.swim_admin_delete_pool(pin text, target_id text)
returns json language plpgsql security definer set search_path = public, extensions as $$
begin
  if not public.admin_ok(pin) then
    raise exception 'invalid_pin' using errcode = '28000';
  end if;
  delete from public.swim_pools where id = target_id;
  return json_build_object('ok', true, 'id', target_id);
end $$;

-- 관리자 화면에서 수영장 정보를 고치는 함수.
-- 이름은 빈 값이면 기존 이름을 유지하고, 나머지 글자 칸은 빈 값으로 보내면 비웁니다(NULL 이면 그대로 둠).
create or replace function public.swim_admin_update_pool(
  pin text,
  target_id text,
  new_name text,
  new_area text,
  new_address text,
  new_free_swim_hours text,
  new_fee text,
  new_phone text,
  new_lane_length text,
  new_water_type text,
  new_break_time text,
  new_lane_signs text,
  new_naver_id text,
  new_lat double precision,
  new_lng double precision
) returns void
language plpgsql security definer set search_path = public, extensions as $$
begin
  if not public.admin_ok(pin) then
    raise exception 'invalid_pin' using errcode = '28000';
  end if;
  if new_lane_length is not null and new_lane_length not in ('25m','50m','기타') then
    raise exception 'bad_lane_length';
  end if;
  if new_water_type is not null and new_water_type not in ('일반 락스','해수·인공해수','기타') then
    raise exception 'bad_water_type';
  end if;
  update public.swim_pools
  set
    name            = coalesce(nullif(trim(new_name), ''), name),
    area            = coalesce(trim(new_area), area),
    address         = coalesce(trim(new_address), address),
    free_swim_hours = coalesce(trim(new_free_swim_hours), free_swim_hours),
    fee             = coalesce(trim(new_fee), fee),
    phone           = coalesce(trim(new_phone), phone),
    lane_length     = coalesce(new_lane_length, lane_length),
    water_type      = coalesce(new_water_type, water_type),
    break_time      = coalesce(nullif(trim(new_break_time), ''), break_time),
    lane_signs      = coalesce(nullif(trim(new_lane_signs), ''), lane_signs),
    naver_id        = case when new_naver_id is null then naver_id else nullif(trim(new_naver_id), '') end,
    lat             = new_lat,
    lng             = new_lng
  where id = target_id;
  if not found then
    raise exception 'not_found';
  end if;
end $$;

create or replace function public.swim_admin_delete_review(pin text, target_review_id bigint)
returns json language plpgsql security definer set search_path = public, extensions as $$
begin
  if not public.admin_ok(pin) then
    raise exception 'invalid_pin' using errcode = '28000';
  end if;
  delete from public.swim_reviews where id = target_review_id;
  if not found then
    raise exception 'not_found';
  end if;
  return json_build_object('ok', true, 'id', target_review_id);
end $$;

-- '내 후기 지우기': 기기 id 가 맞을 때만 지웁니다.
create or replace function public.swim_delete_my_review(target_review_id bigint, target_voter_id text)
returns json language plpgsql security definer set search_path = public, extensions as $$
begin
  delete from public.swim_reviews
   where id = target_review_id and voter_id = coalesce(target_voter_id, '');
  if not found then
    return json_build_object('ok', false);
  end if;
  return json_build_object('ok', true, 'id', target_review_id);
end $$;

grant execute on function public.swim_admin_list_pending(text)         to anon, authenticated;
grant execute on function public.swim_admin_set_status(text,text,text) to anon, authenticated;
grant execute on function public.swim_admin_delete_pool(text,text)     to anon, authenticated;
grant execute on function public.swim_admin_update_pool(text, text, text, text, text, text, text, text, text, text, text, text, text, double precision, double precision) to anon, authenticated;
grant execute on function public.swim_admin_delete_review(text, bigint) to anon, authenticated;
grant execute on function public.swim_delete_my_review(bigint, text)    to anon, authenticated;

-- PIN 대입을 시도할 수 있는 admin_ok 는 anon 에게 열지 않습니다.
revoke execute on function public.admin_ok(text) from public, anon, authenticated;

/* ---------------- 기본 수영장 3곳 ---------------- */
-- 자유수영 시간·요금은 2026-12-11 각 시설 공식 안내와 수영장 안내 사이트에서 확인한 값입니다.
insert into public.swim_pools (id, name, area, address, free_swim_hours, fee, phone,
  lane_length, water_type, break_time, lane_signs, naver_id, lat, lng, status, submitted_by, sort_order)
values
  ('pyeonghwa', '평화스포웰빙 수영장', '서초·남부터미널', '서울 서초구 서초동 1451-34',
   '월·수·금 12:00~18:00 · 화·목 06:00~21:30 · 공휴일 09:00~18:30 (일요일 휴무)',
   '성인 20,000원 · 어린이(초등) 15,000원 (1회)', '02-2258-8600',
   '25m', '일반 락스', '정보 없음', '정보 없음', null,
   37.4828087, 127.0126974, 'approved', '운영자', 1),
  ('gangseo-olympic', '강서구민올림픽체육센터 수영장', '강서·화곡', '서울 강서구 화곡로65길 62',
   '월·수·금 08:00·12:00·18:00·21:00 / 화·목 08:00·12:00·18:00 (각 50분) · 토 07:00~08:50·09:50~11:40·13:00~14:50 (일요일·공휴일 휴관)',
   '성인 3,500원 (평일) · 7,000원 (토요일)', '02-3661-1999',
   '25m', '일반 락스', '회차 사이 10분 휴식', '정보 없음', null,
   37.5597020, 126.8505982, 'approved', '운영자', 2),
  ('olympic-park', '올림픽수영장', '송파·올림픽공원', '서울 송파구 올림픽로 424',
   '월~금 13:00·18:00·19:00·21:00 (각 50분) · 토·일·공휴일 1부 09:00~12:50 / 2부 14:00~17:50',
   '비회원 성인 7,000원 · 초중고 6,000원 (당월 회원 1,000원 할인)', '02-2180-3743',
   '50m', '일반 락스', '매시 50분~정각 퇴수·휴식', '수준별 레인 (기초·초급·중급·상급·연수)', null,
   37.5210190, 127.1266223, 'approved', '운영자', 3)
on conflict (id) do update set
  name = excluded.name, area = excluded.area, address = excluded.address,
  free_swim_hours = excluded.free_swim_hours, fee = excluded.fee, phone = excluded.phone,
  lane_length = excluded.lane_length, water_type = excluded.water_type,
  break_time = excluded.break_time, lane_signs = excluded.lane_signs,
  naver_id = excluded.naver_id, lat = excluded.lat, lng = excluded.lng,
  status = 'approved', sort_order = excluded.sort_order;

notify pgrst, 'reload schema';
