# 🏊 자유수영 후기 지도

피클 앱 밖에서 누구나 열 수 있는 공개 웹 지도입니다. **전국 자유수영 수영장**을 대상으로 합니다.

- 주소: <https://lns9993-sudo.github.io/Namusiki/swim-map/>
- 기본으로 서울·경기 수영장 22곳(평화스포웰빙 · 강서구민올림픽 · 올림픽수영장 + 양천·신월·영등포·마곡·공항동·KBS스포츠월드·서초·강남·송파·성동·충무·김포·부천·일산·백석·탄천·안양·광교)이 올라가 있고, 어느 지역이든 새 수영장을 신청·추가할 수 있음
- 수영장마다 **자유수영 시간 · 입장료 · 레인 길이(25m/50m) · 수질 방식 · 쉬는 시간 · 레인 팻말**을 카드에서 바로 보여 줌
- **후기 한 표**: 내 수영 레벨(초급/중급/상급/마스터즈) · 별점 · 물 맑기 · 혼잡도 · 수영장 매너 · 한줄평 (**기기당 한 표**, 다시 저장하면 내 후기만 수정)
- **네이버 지도 앱 바로 열기** (모바일 사파리/크롬에서 유니버설 링크로 앱 전환) + 네이버 지도 웹 · 카카오맵 링크
- **링크 공유** 버튼으로 카톡 등에 바로 공유 (Open Graph 미리보기 포함)
- 새 수영장 신청 + 전국 지도 장소 검색(OpenStreetMap Nominatim, 비어 있으면 Photon 으로 한 번 더 — 한국 결과만) + 지도 핀 찍기 + 관리자 승인 후 공개
- **홈 화면에 추가**: 안드로이드 크롬은 버튼 한 번으로 설치(PWA), 아이폰 사파리는 공유(⬆️) → ‘홈 화면에 추가’ 안내
- 디자인은 김밥 지도와 완전히 다른 **오션 블루/아쿠아** 테마

## 구성

| 파일 | 설명 |
| --- | --- |
| `index.html` | 사이트 전체 (HTML/CSS/JS 한 파일) |
| `supabase/schema.sql` | Supabase 테이블·RLS·관리자 RPC 스키마 (다시 만들 때 실행) |
| `og-image.png` | 카톡·문자 공유 미리보기 이미지 (1200×630) |
| `icon-180.png` · `icon-512.png` | 아이폰 홈 화면 · PWA 아이콘 |
| `manifest.json` | 홈 화면에 추가(PWA) 매니페스트 — standalone 실행 |
| `sw.js` | 안드로이드 크롬 1클릭 설치를 위한 빈 서비스워커 |
| `favicon.svg` | 브라우저 탭 아이콘 |
| `.nojekyll` | GitHub Pages에서 Jekyll 빌드 생략 (저장소 루트에 있음) |

지도는 **Leaflet 1.9.4 + OpenStreetMap** 타일을 CDN에서 불러옵니다.
자유수영 시간·요금은 2026-12-11 각 시설 공식 안내와 수영장 안내 사이트에서 확인한 값입니다.

## 저장 방식 (공용 DB)

**Supabase 무료 플랜 · 서울 리전(`ap-northeast-2`)** 프로젝트 `gimbap-map`
(`znvjpsckjktmlindnajf.supabase.co`)을 김밥 지도와 함께 씁니다. 앱은 REST API(`/rest/v1`)를 직접 호출합니다.
테이블 이름에 `swim_` 접두사를 붙여 김밥 지도(`shops`·`reviews`)와 겹치지 않습니다.

| 테이블 | 용도 |
| --- | --- |
| `swim_pools` | 수영장. `status` = `approved` / `pending` / `rejected` |
| `swim_reviews` | 레벨·별점·물 맑기·혼잡도·매너·한줄평. `unique(pool_id, voter_id)` = **기기당 한 표** |
| `admin_config` | 관리자 PIN 해시(bcrypt). **김밥 지도와 공유**(PIN `0721`). RLS 정책이 없어 앱에서는 읽을 수 없음 |

- 브라우저에는 내 **닉네임**과 **기기 ID**(`swimmap.voter.v1`)만 저장됩니다.
- 새로 신청한 수영장은 `pending` 으로 저장되고, **관리자가 승인해야** 지도에 공개됩니다.
- RLS: anon 은 승인된 수영장·후기만 SELECT, 신청(`pending`)만 INSERT(`swim_pools` UPDATE·DELETE 불가),
  후기는 승인된 수영장에만 쓰기 가능. 후기 삭제는 `swim_delete_my_review` RPC(기기 id 일치 시)와 관리자 RPC 만 가능.
- 관리자 기능은 PIN 을 검증하는 `SECURITY DEFINER` RPC 입니다:
  `swim_admin_list_pending` · `swim_admin_set_status` · `swim_admin_update_pool` · `swim_admin_delete_pool` · `swim_admin_delete_review`.

## 관리자

앱 아래 **🔒 관리자** → PIN 입력 →

- **승인 대기**: ✅ 승인 / ❌ 거절 / ✏️ 수정
- **등록된 수영장**: ✏️ 수정(이름·지역·주소·자유수영 시간·입장료·레인 길이·수질 방식·쉬는 시간·레인 팻말·전화·네이버 ID·위치) / 🗑️ 삭제(후기까지 함께 삭제, 되돌릴 수 없음)
- **📝 후기 관리**: 최근 후기 20개를 보고 🗑️ 후기 삭제

PIN 은 이 저장소에 두지 않습니다(공개 저장소라 PIN 을 적으면 누구나 관리자가 됩니다). 잊으면 Supabase SQL Editor 에서
`update public.admin_config set pin_hash = extensions.crypt('새 PIN', extensions.gen_salt('bf'));` 로 바꾸면 됩니다.
※ 이 PIN 은 김밥 지도와 공유되므로 두 지도에 함께 적용됩니다.

## 로컬에서 보기

```bash
cd namusiki-web/swim-map
python3 -m http.server 8000
# http://localhost:8000
```

## 배포

`Namusiki` 저장소에서 `main`과 `gh-pages` 두 브랜치를 같은 내용으로 push하면 GitHub Pages(`gh-pages` 브랜치 서빙)가 자동으로 다시 배포합니다.

```bash
git add -A
git commit -m "지도 내용 수정"
git push origin main
git push origin main:gh-pages
```
