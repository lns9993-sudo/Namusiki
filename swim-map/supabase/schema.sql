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

/* ---------------- 추가 수영장 19곳 (서울·경기, 2026-12-11 확인) ---------------- */
-- 자유수영 운영 여부와 시간·요금은 각 시설 공식 안내(구청·시설관리공단·도시공사 누리집)와
-- 서울시 생활체육포털 시설 정보로 확인한 값입니다. 영업 중단(잠실제1수영장·고양체육관 등)은 제외했습니다.
insert into public.swim_pools (id, name, area, address, free_swim_hours, fee, phone,
  lane_length, water_type, break_time, lane_signs, naver_id, lat, lng, status, submitted_by, sort_order)
values
  ('yangcheon-gumin', '양천구민체육센터 수영장', '양천·신정', '서울 양천구 목동동로 87',
   '월~금 16:00·17:00·18:00 (각 50분) · 토 17:00·18:00 (각 50분) · 화·목·토 13:00은 수중걷기(수영 불가) (일요일·공휴일 휴관, 매월 마지막 주 금요일 18시 미운영)',
   '성인 3,500원 · 청소년 2,200원 · 어린이 1,800원 (1회)', '02-2652-1792',
   '25m', '일반 락스', '정보 없음', '정보 없음', null,
   37.5165111, 126.8643431, 'approved', '운영자', 4),
  ('sinwol-munhwa', '신월문화체육센터 수영장', '양천·신월', '서울 양천구 지양로 47',
   '월~토 13:00·18:00 (각 50분) · 토 16:00·17:00 (각 50분) (일요일·공휴일 휴관, 매월 셋째 수요일 휴장)',
   '성인 3,500원 · 청소년 2,200원 · 어린이 1,800원 (1회)', '02-2605-4093',
   '25m', '일반 락스', '정보 없음', '정보 없음', null,
   37.519788, 126.8349848, 'approved', '운영자', 5),
  ('ydp-1', '영등포제1스포츠센터 수영장', '영등포·신길', '서울 영등포구 신풍로 1',
   '월~금 12:00~12:50 · 토 13:00~14:50·15:00~16:50 · 일 10:00~11:50·13:00~14:50·15:00~16:50 (첫째·셋째 일요일만, 공휴일 휴관)',
   '성인 4,000원(평일)·4,500원(주말) · 청소년 3,000/3,500원 · 어린이 2,500/3,000원', '02-2650-1500',
   '25m', '일반 락스', '정보 없음', '정보 없음', null,
   37.5005076, 126.9063157, 'approved', '운영자', 6),
  ('ydp-2', '영등포제2스포츠센터 수영장', '영등포·당산', '서울 영등포구 국회대로 615',
   '월·수·금 12:00~12:50 · 토 13:00~14:50·15:00~16:50 · 일 10:00~11:50·13:00~14:50·15:00~16:50 (둘째·넷째 일요일만, 공휴일 휴관)',
   '성인 4,000원(평일)·4,500원(주말) · 청소년 3,000/3,500원 · 어린이 2,500/3,000원', '02-2630-2900',
   '25m', '일반 락스', '정보 없음', '정보 없음', null,
   37.5266684, 126.9027386, 'approved', '운영자', 7),
  ('magok-leports', '마곡레포츠센터 수영장', '강서·마곡', '서울 강서구 양천로 251',
   '월~금 08:00·14:00·18:00 (각 50분) · 토 07:00~08:50·10:00~11:50·13:00~14:50 (일요일·공휴일 휴관)',
   '성인 3,500원(평일)·7,000원(토) · 청소년 2,500/5,000원 · 어린이 2,000/4,000원', '02-3663-7171',
   '25m', '일반 락스', '정보 없음', '정보 없음', null,
   37.5731444, 126.8321029, 'approved', '운영자', 8),
  ('gonghangdong', '공항동문화체육센터 수영장', '강서·공항동', '서울 강서구 송정로 45',
   '월~금 15:00·18:00·21:00 (각 50분) · 월·수·금 16:00 (50분) · 토 09:00~11:50·13:00~15:50 (일요일·공휴일 휴관)',
   '성인 3,500원(평일)·5,500원(토) · 청소년 2,400/4,400원 · 어린이 1,900/3,500원', '02-2666-9003',
   '25m', '일반 락스', '정보 없음', '정보 없음', null,
   37.5585677, 126.8100905, 'approved', '운영자', 9),
  ('kbs-sportsworld', 'KBS스포츠월드 수영장', '강서·화곡', '서울 강서구 공항대로 376',
   '월~금 13:30~15:30 · 토·일 09:00~11:30·12:30~15:00·16:00~18:30 (10~5월 둘째·넷째 일요일 휴장)',
   '성인 9,000원(평일)·10,000원(주말) · 청소년 8,000/9,000원 · 어린이 7,000/8,000원', '02-2600-8808',
   '50m', '일반 락스', '정보 없음', '정보 없음', null,
   37.5566101, 126.8483497, 'approved', '운영자', 10),
  ('seocho-gumin', '서초구민체육센터 수영장', '서초·반포', '서울 서초구 사평대로 55',
   '화·목 12:00~12:50 · 월·수·금 18:00~18:50 (일요일·공휴일 휴관, 보수공사 기간 휴관)',
   '성인 3,300원 · 청소년 2,200원 · 어린이·경로 1,500원 (1회)', '02-591-6060',
   '25m', '일반 락스', '정보 없음', '정보 없음', null,
   37.4988259, 126.9904937, 'approved', '운영자', 11),
  ('gangnam-sports', '강남스포츠문화센터 수영장', '강남·수서', '서울 강남구 밤고개로1길 52',
   '월~금 12:30·15:30·16:30 (각 50분) · 토 06:30~17:20 (50분 단위) · 일 09:30~12:20·13:30~15:20 (둘째·넷째 일요일만, 첫째·셋째·다섯째 일요일 휴관)',
   '성인 5,000원 (일일입장, 선착순 마감)', '02-2176-0803',
   '25m', '일반 락스', '50분 수영 후 10분 정비·휴식(퇴수)', '정보 없음', null,
   37.4889719, 127.1053398, 'approved', '운영자', 12),
  ('songpa-culture', '송파구체육문화회관 수영장', '송파·마천', '서울 송파구 양산로 15',
   '월~금 13:00~13:50 · 토 13:20~14:50·15:20~16:50 (일요일·공휴일 휴관)',
   '성인 5,000원 · 청소년 4,500원 · 어린이 3,500원 (1회)', '02-402-3291',
   '25m', '일반 락스', '정보 없음', '정보 없음', null,
   37.490769, 127.142844, 'approved', '운영자', 13),
  ('seongdong-gumin', '성동구민종합체육센터 수영장', '성동·행당', '서울 성동구 왕십리로 89',
   '토 17:00~18:30 (정원 80명) — 평일 일일 자유수영 없음 (일요일 휴관)',
   '성인 5,300원 · 청소년 3,800원 · 어린이 2,700원 (1회)', '02-2204-7900',
   '25m', '일반 락스', '정보 없음', '정보 없음', null,
   37.5457885, 127.0441303, 'approved', '운영자', 14),
  ('chungmu', '충무스포츠센터 수영장', '중구·충무로', '서울 중구 퇴계로 387',
   '월~토 08:00·14:00·21:00 (각 50분, 토 3부는 18:00~19:50) · 일 09:30~11:50·13:00~14:50·16:00~17:50 (둘째·넷째 일요일·공휴일 휴관)',
   '성인·청소년 5,000원(중구민)·6,000원(타구민) · 어린이 4,000원 (1회)', '02-2280-8400',
   '25m', '해수·인공해수', '정보 없음', '정보 없음', null,
   37.5660133, 127.014919, 'approved', '운영자', 15),
  ('gimpo-hangang', '김포한강스포츠센터 수영장', '김포·마산', '경기 김포시 김포한강4로 419-37',
   '월~금 08:00·12:00·14:00·18:00·20:50 (각 50분) · 토·일(2·4주) 09:00~11:00·12:00~14:00·15:00~17:00 (일요일 1·3·5주, 공휴일 휴관)',
   '성인 5,000원(김포시민)·5,500원(관외) · 청소년 3,000원 · 어린이 2,000원 (1회)', '031-986-9690',
   '25m', '일반 락스', '부 사이 1시간 정비, 매시간 55분 퇴수', '정보 없음', null,
   37.6475729, 126.6380045, 'approved', '운영자', 16),
  ('bucheon-gumin', '부천국민체육센터 수영장', '부천·중동', '경기 부천시 원미구 석천로 293',
   '월~금 08:00·12:00~13:50·18:00·21:00 · 토·일·공휴일 09:00~10:50·12:00~13:50·15:00~16:50 (둘째·넷째·다섯째 일요일 휴관)',
   '성인 3,500원(관내)·5,250원(관외) · 청소년 3,000/4,500원 · 어린이 2,500/3,750원', '032-340-5320',
   '25m', '일반 락스', '정보 없음', '정보 없음', null,
   37.5133694, 126.7632053, 'approved', '운영자', 17),
  ('ilsan-olympic', '일산올림픽스포츠센터 수영장', '고양·마두', '경기 고양시 일산동구 중앙로 1182',
   '월~금 08:00·12:00·13:00·16:00·18:00 (각 50분) · 토·일·공휴일 09:00~11:50·13:00~14:50·16:00~17:50 (매월 둘째 일요일 휴관)',
   '성인 6,000원 · 청소년 5,000원 (비회원 1회)', '031-900-1780',
   '25m', '일반 락스', '50분 수영·10분 휴식', '정보 없음', null,
   37.6525755, 126.7781157, 'approved', '운영자', 18),
  ('goyang-baekseok', '고양백석체육센터 수영장', '고양·백석', '경기 고양시 일산동구 경의로 84',
   '월~금 08:00·18:00 (각 50분) · 토·일 09:00~11:50·13:00~14:50·16:00~17:50 (매월 1·3주 일요일·공휴일 휴관)',
   '성인 5,500원 · 청소년 4,400원 · 어린이 3,900원 (비회원 1회)', '031-909-9900',
   '25m', '일반 락스', '정보 없음', '정보 없음', null,
   37.641076, 126.7951121, 'approved', '운영자', 19),
  ('tancheon', '탄천종합운동장 수영장', '성남·야탑', '경기 성남시 분당구 탄천로 215',
   '월~금 06:00~07:50·12:00~13:50·15:00~16:50·19:00~20:50 · 토 07:00~08:50·10:00~11:50·13:00~14:50·16:00~17:50 · 일 09:00~10:50·13:00~14:50·16:00~17:50 (1·3주 일요일·설·추석 연휴 휴관)',
   '성인 3,600원 · 청소년 3,000원 · 어린이 2,400원 (1회 2시간)', '031-725-7100',
   '50m', '일반 락스', '정보 없음', '정보 없음', null,
   37.410118, 127.1204089, 'approved', '운영자', 20),
  ('anyang-stadium', '안양종합운동장 실내수영장', '안양·평촌', '경기 안양시 동안구 평촌대로 389',
   '월~금 08:00·12:00·14:00·15:00·16:00·17:00·18:00·19:00·20:00 (각 50분) · 토·공휴일 09:00·11:00·14:00·16:00 (각 50분) (일요일·설·추석 연휴 휴장)',
   '성인 3,500원 · 청소년 3,000원 · 어린이 2,500원 (1회)', '031-389-5234',
   '50m', '일반 락스', '평일 13:00~14:00 클린타임', '정보 없음', null,
   37.405304, 126.946422, 'approved', '운영자', 21),
  ('gwanggyo', '광교복합체육센터 수영장', '수원·광교', '경기 수원시 영통구 광교호수로 165',
   '월~금 06:00~21:30 (1회 1시간) · 토·일 09:00~12:00·14:00~17:30 (매월 마지막 일요일·공휴일 휴관)',
   '성인 4,000원 · 청소년 3,500원 · 어린이 3,000원 (1회)', '031-216-8760',
   '50m', '일반 락스', '매시간 50분~정각 안전점검', '정보 없음', null,
   37.2821064, 127.0701892, 'approved', '운영자', 22)
on conflict (id) do update set
  name = excluded.name, area = excluded.area, address = excluded.address,
  free_swim_hours = excluded.free_swim_hours, fee = excluded.fee, phone = excluded.phone,
  lane_length = excluded.lane_length, water_type = excluded.water_type,
  break_time = excluded.break_time, lane_signs = excluded.lane_signs,
  lat = excluded.lat, lng = excluded.lng,
  status = 'approved', sort_order = excluded.sort_order;

notify pgrst, 'reload schema';
