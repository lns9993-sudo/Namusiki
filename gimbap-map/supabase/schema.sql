-- 🍙 우장산 김밥 도장깨기 지도 — Supabase 스키마 (2026-12-11)
-- Supabase SQL Editor 에서 그대로 실행합니다. 여러 번 실행해도 안전합니다.

create extension if not exists pgcrypto with schema extensions;

/* ---------------- 테이블 ---------------- */
create table if not exists public.shops (
  id           text primary key,
  name         text not null,
  area         text not null default '',
  address      text not null default '',
  hours        text not null default '',
  phone        text not null default '',
  naver_id     text,
  lat          double precision,
  lng          double precision,
  status       text not null default 'pending' check (status in ('approved','pending','rejected')),
  submitted_by text not null default '',
  created_at   timestamptz not null default now()
);

create table if not exists public.reviews (
  id         bigint generated always as identity primary key,
  shop_id    text not null references public.shops(id) on delete cascade,
  voter_id   text not null,
  nickname   text not null,
  rating     int  not null check (rating between 1 and 5),
  rice_ratio text not null default '',
  menu       text not null default '',
  comment    text not null default '',
  updated_at timestamptz not null default now(),
  unique (shop_id, voter_id)
);
create index if not exists reviews_shop_idx on public.reviews (shop_id);

-- 리뷰 사진 1장 (Supabase Storage 'gimbap-photos' 버킷의 공개 URL)
alter table public.reviews add column if not exists photo_url text;

-- 관리자 PIN 해시 보관용. RLS 켜고 정책을 하나도 만들지 않아 anon 은 읽을 수 없습니다.
create table if not exists public.admin_config (
  id         text primary key default 'main',
  pin_hash   text not null,
  created_at timestamptz not null default now()
);

/* ---------------- 권한 ---------------- */
grant usage on schema public to anon, authenticated;
grant select, insert on public.shops to anon, authenticated;
grant select, insert, update, delete on public.reviews to anon, authenticated;
grant usage, select on all sequences in schema public to anon, authenticated;

/* ---------------- RLS ---------------- */
alter table public.shops        enable row level security;
alter table public.reviews      enable row level security;
alter table public.admin_config enable row level security;

-- shops: 승인된 집만 읽기, 신청은 'pending' 으로만 넣기. 수정·삭제는 정책 없음 = anon 불가.
drop policy if exists shops_select_approved on public.shops;
create policy shops_select_approved on public.shops
  for select to anon, authenticated
  using (status = 'approved');

drop policy if exists shops_insert_pending on public.shops;
create policy shops_insert_pending on public.shops
  for insert to anon, authenticated
  with check (status = 'pending' and char_length(btrim(name)) between 1 and 40);

-- reviews: 승인된 집의 리뷰만 읽기/쓰기. 한 사람(기기) 한 표는 unique(shop_id, voter_id).
drop policy if exists reviews_select_approved on public.reviews;
create policy reviews_select_approved on public.reviews
  for select to anon, authenticated
  using (exists (select 1 from public.shops s where s.id = reviews.shop_id and s.status = 'approved'));

drop policy if exists reviews_insert_approved on public.reviews;
create policy reviews_insert_approved on public.reviews
  for insert to anon, authenticated
  with check (exists (select 1 from public.shops s where s.id = reviews.shop_id and s.status = 'approved'));

drop policy if exists reviews_update_own on public.reviews;
create policy reviews_update_own on public.reviews
  for update to anon, authenticated
  using (exists (select 1 from public.shops s where s.id = reviews.shop_id and s.status = 'approved'))
  with check (exists (select 1 from public.shops s where s.id = reviews.shop_id and s.status = 'approved'));

drop policy if exists reviews_delete_own on public.reviews;
create policy reviews_delete_own on public.reviews
  for delete to anon, authenticated
  using (exists (select 1 from public.shops s where s.id = reviews.shop_id and s.status = 'approved'));

/* ---------------- 리뷰 잠금 트리거 ---------------- */
create or replace function public.reviews_touch() returns trigger
language plpgsql as $$
begin
  if new.shop_id is distinct from old.shop_id or new.voter_id is distinct from old.voter_id then
    raise exception 'shop_id와 voter_id는 바꿀 수 없어요';
  end if;
  new.updated_at := now();
  return new;
end $$;

drop trigger if exists reviews_touch on public.reviews;
create trigger reviews_touch before update on public.reviews
  for each row execute function public.reviews_touch();

/* ---------------- 관리자 함수 ---------------- */
create or replace function public.admin_ok(pin text) returns boolean
language sql stable security definer set search_path = public, extensions as $$
  select exists (
    select 1 from public.admin_config c
    where c.id = 'main' and c.pin_hash = extensions.crypt(coalesce(pin, ''), c.pin_hash)
  );
$$;

create or replace function public.admin_list_pending(pin text)
returns table (id text, name text, area text, address text, hours text, phone text,
               naver_id text, lat double precision, lng double precision,
               submitted_by text, created_at timestamptz)
language plpgsql security definer set search_path = public, extensions as $$
begin
  if not public.admin_ok(pin) then
    raise exception 'invalid_pin' using errcode = '28000';
  end if;
  return query
    select s.id, s.name, s.area, s.address, s.hours, s.phone, s.naver_id, s.lat, s.lng,
           s.submitted_by, s.created_at
      from public.shops s
     where s.status = 'pending'
     order by s.created_at asc;
end $$;

create or replace function public.admin_set_shop_status(pin text, target_id text, new_status text)
returns json language plpgsql security definer set search_path = public, extensions as $$
begin
  if not public.admin_ok(pin) then
    raise exception 'invalid_pin' using errcode = '28000';
  end if;
  if new_status not in ('approved', 'pending', 'rejected') then
    raise exception 'bad_status';
  end if;
  if new_status = 'rejected' then
    delete from public.shops where id = target_id;
    return json_build_object('ok', true, 'id', target_id, 'status', 'deleted');
  end if;
  update public.shops set status = new_status where id = target_id;
  if not found then
    raise exception 'not_found';
  end if;
  return json_build_object('ok', true, 'id', target_id, 'status', new_status);
end $$;

create or replace function public.admin_delete_shop(pin text, target_id text)
returns json language plpgsql security definer set search_path = public, extensions as $$
begin
  if not public.admin_ok(pin) then
    raise exception 'invalid_pin' using errcode = '28000';
  end if;
  delete from public.shops where id = target_id;
  return json_build_object('ok', true, 'id', target_id);
end $$;

-- 관리자 화면에서 가게 정보를 고치는 함수. 빈 값으로 보낸 칸은 지우고(NULL 이면 그대로 둡니다),
-- 이름만은 비워도 기존 이름을 유지합니다.
create or replace function public.admin_update_shop(
  pin text,
  target_id text,
  new_name text,
  new_area text,
  new_address text,
  new_hours text,
  new_phone text,
  new_lat double precision,
  new_lng double precision
) returns void
language plpgsql security definer set search_path = public, extensions as $$
begin
  if not public.admin_ok(pin) then
    raise exception 'invalid admin pin' using errcode = '28000';
  end if;
  update public.shops
  set
    name = coalesce(nullif(trim(new_name), ''), name),
    area = coalesce(trim(new_area), area),
    address = coalesce(trim(new_address), address),
    hours = coalesce(trim(new_hours), hours),
    phone = coalesce(trim(new_phone), phone),
    lat = new_lat,
    lng = new_lng
  where id = target_id;
end;
$$;

-- 최초 1회만 PIN 을 심는 함수. 이미 PIN 이 있으면 아무것도 하지 않습니다.
create or replace function public.admin_init_pin(pin text)
returns json language plpgsql security definer set search_path = public, extensions as $$
begin
  if exists (select 1 from public.admin_config) then
    raise exception 'already_initialized';
  end if;
  if pin is null or char_length(pin) < 4 then
    raise exception 'weak_pin';
  end if;
  insert into public.admin_config (id, pin_hash)
  values ('main', extensions.crypt(pin, extensions.gen_salt('bf', 11)));
  return json_build_object('ok', true);
end $$;

/* ---------------- 리뷰 사진 저장소 (Storage) ---------------- */
-- 공개 버킷: 누구나 읽고, 승인된 가게 폴더에만 2MB 이하 사진을 올릴 수 있습니다.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('gimbap-photos', 'gimbap-photos', true, 2097152, array['image/jpeg','image/png','image/webp'])
on conflict (id) do update set
  public = true, file_size_limit = 2097152,
  allowed_mime_types = array['image/jpeg','image/png','image/webp'];

-- 경로는 '{가게 id}/{기기 id}-{시각}.jpg' 두 칸만 허용하고, 첫 칸은 승인된 가게여야 합니다.
-- (정책 안에서 shops 를 직접 조회하면 이름이 모호해지므로 함수로 뺐습니다)
create or replace function public.gimbap_photo_path_ok(p_name text) returns boolean
language sql stable security definer set search_path = public as $$
  select array_length(string_to_array(p_name, '/'), 1) = 2
     and length(p_name) <= 200
     and exists (select 1 from public.shops s where s.id = split_part(p_name, '/', 1) and s.status = 'approved');
$$;
grant execute on function public.gimbap_photo_path_ok(text) to anon, authenticated;

drop policy if exists gimbap_photos_read on storage.objects;
create policy gimbap_photos_read on storage.objects
  for select using (bucket_id = 'gimbap-photos');

drop policy if exists gimbap_photos_insert on storage.objects;
create policy gimbap_photos_insert on storage.objects
  for insert to anon, authenticated
  with check (bucket_id = 'gimbap-photos' and public.gimbap_photo_path_ok(name));

-- 사진 지우기는 anon 에게 열지 않습니다. 관리자 함수와 '내 기록 지우기' 함수만 storage 행을 지웁니다.
-- (storage.protect_delete 트리거가 직접 삭제를 막으므로 함수 안에서만 허용 플래그를 켭니다)
create or replace function public.admin_clear_review_photo(pin text, target_review_id bigint)
returns json language plpgsql security definer set search_path = public, extensions as $$
declare v_shop text; v_voter text; v_photo text;
begin
  if not public.admin_ok(pin) then raise exception 'invalid_pin' using errcode = '28000'; end if;
  select shop_id, voter_id, photo_url into v_shop, v_voter, v_photo
    from public.reviews where id = target_review_id;
  if v_shop is null then raise exception 'not_found'; end if;
  update public.reviews set photo_url = null where id = target_review_id;
  if length(coalesce(v_voter, '')) >= 8 then
    perform set_config('storage.allow_delete_query', 'true', true);
    delete from storage.objects
     where bucket_id = 'gimbap-photos'
       and split_part(name, '/', 1) = v_shop
       and left(split_part(name, '/', 2), length(v_voter) + 1) = v_voter || '-';
  end if;
  return json_build_object('ok', true, 'id', target_review_id, 'had_photo', coalesce(v_photo, '') <> '');
end $$;

create or replace function public.admin_delete_review(pin text, target_review_id bigint)
returns json language plpgsql security definer set search_path = public, extensions as $$
declare v_shop text; v_voter text;
begin
  if not public.admin_ok(pin) then raise exception 'invalid_pin' using errcode = '28000'; end if;
  select shop_id, voter_id into v_shop, v_voter from public.reviews where id = target_review_id;
  if v_shop is null then raise exception 'not_found'; end if;
  delete from public.reviews where id = target_review_id;
  if length(coalesce(v_voter, '')) >= 8 then
    perform set_config('storage.allow_delete_query', 'true', true);
    delete from storage.objects
     where bucket_id = 'gimbap-photos'
       and split_part(name, '/', 1) = v_shop
       and left(split_part(name, '/', 2), length(v_voter) + 1) = v_voter || '-';
  end if;
  return json_build_object('ok', true, 'id', target_review_id);
end $$;

-- '내 기록 지우기': 리뷰와 사진을 함께 지웁니다 (기기 id 가 맞을 때만).
create or replace function public.delete_my_review(target_review_id bigint, p_voter text)
returns json language plpgsql security definer set search_path = public, extensions as $$
declare v_shop text; v_voter text;
begin
  select shop_id, voter_id into v_shop, v_voter from public.reviews
   where id = target_review_id and voter_id = coalesce(p_voter, '');
  if v_shop is null then return json_build_object('ok', false); end if;
  delete from public.reviews where id = target_review_id and voter_id = v_voter;
  if length(coalesce(v_voter, '')) >= 8 then
    perform set_config('storage.allow_delete_query', 'true', true);
    delete from storage.objects
     where bucket_id = 'gimbap-photos'
       and split_part(name, '/', 1) = v_shop
       and left(split_part(name, '/', 2), length(v_voter) + 1) = v_voter || '-';
  end if;
  return json_build_object('ok', true, 'id', target_review_id);
end $$;

grant execute on function public.admin_clear_review_photo(text, bigint) to anon, authenticated;
grant execute on function public.admin_delete_review(text, bigint)     to anon, authenticated;
grant execute on function public.delete_my_review(bigint, text)        to anon, authenticated;

grant execute on function public.admin_list_pending(text)         to anon, authenticated;
grant execute on function public.admin_set_shop_status(text,text,text) to anon, authenticated;
grant execute on function public.admin_delete_shop(text,text)     to anon, authenticated;
grant execute on function public.admin_update_shop(text, text, text, text, text, text, text, double precision, double precision) to anon, authenticated;
grant execute on function public.admin_init_pin(text)             to anon, authenticated;

-- PIN 대입을 시도할 수 있는 admin_ok 는 anon 에게 열지 않습니다.
revoke execute on function public.admin_ok(text) from public, anon, authenticated;

/* ---------------- 기본 김밥집 3곳 ---------------- */
insert into public.shops (id, name, area, address, hours, phone, naver_id, lat, lng, status, submitted_by)
values
  ('wonjo',     '원조김밥 우장산점',   '우장산',   '서울 강서구 강서로45길 9',
   '06:00~20:30 · 브레이크 15:00~16:00 · 화요일 휴무', '0507-1370-8462', '18394515',
   37.5477744, 126.8356214, 'approved', '운영자'),
  ('woowol',    '우월김밥',            '우장산',   '서울 강서구 강서로45가길 10',
   '매일 08:00~21:00', '0507-1336-2399', '2023934462',
   37.5474910, 126.8353869, 'approved', '운영자'),
  ('ddungchae', '뚱채김밥 우장산역점', '우장산역', '서울 강서구 강서로 247',
   '매일 08:00~20:00 · 일요일 휴무', '02-2690-3550', '2049859129',
   37.5477960, 126.8360474, 'approved', '운영자')
on conflict (id) do update set
  name = excluded.name, area = excluded.area, address = excluded.address,
  hours = excluded.hours, phone = excluded.phone, naver_id = excluded.naver_id,
  lat = excluded.lat, lng = excluded.lng, status = 'approved';

notify pgrst, 'reload schema';
