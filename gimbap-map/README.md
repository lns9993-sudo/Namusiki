# 🍙 김밥 도장깨기 지도

피클 앱 밖에서 누구나 열 수 있는 공개 웹 지도입니다. **전국 김밥집**을 대상으로 합니다.

- 주소: <https://lns9993-sudo.github.io/Namusiki/gimbap-map/>
- 기본으로 우장산(강서구) 김밥집 3곳(원조김밥 우장산점 · 우월김밥 · 뚱채김밥 우장산역점)이 올라가 있고, 어느 지역이든 새 김밥집을 신청·추가할 수 있음
- 지도는 등록된 집들에 맞춰 자동으로 범위를 잡음(`fitBounds`, 최대 17줌) — 전국 어디든 추가되면 그쪽으로 넓어짐
- 가게마다 **별점 · 밥/속재료 비율 · 추천 메뉴 · 한줄평**을 남길 수 있음 (**공용 서버**에 모여서 모두에게 보임)
- **김밥 사진 1장**(선택): 올리면 브라우저에서 긴 변 1000px·JPEG로 줄여 Supabase Storage에 올리고, 목록·가게 정보에 둥근 썸네일로 보이며 눌으면 크게 보기(라이트박스)
- **네이버 지도 앱 바로 열기** (모바일 사파리/크롬에서 유니버설 링크로 앱 전환)
- **링크 공유** 버튼으로 카톡 등에 바로 공유 (Open Graph 미리보기 포함)
- 새 김밥집 신청: **검색 → 선택 → 신청** 세 단계. 가게 이름·주소를 치면 OpenStreetMap Nominatim 과 Photon(둘 다 한국 한정)을 함께 뒤져 결과를 보여 주고, 고르면 **이름·주소·동네·좌표**가 자동으로 채워짐 (동네는 주소에서 자동 계산 — 직접 적는 칸 없음). 지도를 직접 눌러 위치를 찍으면 주소·동네도 역지오코딩으로 채워짐. 닉네임은 한 번 적으면 브라우저에 저장되어 다음부터는 한 줄로만 보임
- **홈 화면에 추가**: 안드로이드 크롬은 버튼 한 번으로 설치(PWA), 아이폰 사파리는 공유(⬆️) → ‘홈 화면에 추가’ 안내

## 구성

| 파일 | 설명 |
| --- | --- |
| `index.html` | 사이트 전체 (HTML/CSS/JS 한 파일) |
| `supabase/schema.sql` | Supabase 테이블·RLS·관리자 RPC 스키마 (다시 만들 때 실행) |
| `og-image.png` | 카톡·문자 공유 미리보기 이미지 (1200×630) |
| `icon-180.png` | 아이폰 홈 화면 아이콘 |
| `manifest.json` | 홈 화면에 추가(PWA) 매니페스트 — standalone 실행 |
| `sw.js` | 안드로이드 크롬 1클릭 설치를 위한 빈 서비스워커 |
| `favicon.svg` | 브라우저 탭 아이콘 |
| `.nojekyll` | GitHub Pages에서 Jekyll 빌드 생략 |

지도는 **Leaflet 1.9.4 + OpenStreetMap** 타일을 CDN에서 불러옵니다.
주소·좌표·영업시간은 2026-12-11 네이버 플레이스에서 확인한 값입니다.

## 저장 방식 (공용 DB)

**Supabase 무료 플랜 · 서울 리전(`ap-northeast-2`)** 프로젝트 `gimbap-map`
(`znvjpsckjktmlindnajf.supabase.co`)을 공용 DB로 씁니다. 앱은 REST API(`/rest/v1`)를 직접 호출합니다.

| 테이블 | 용도 |
| --- | --- |
| `shops` | 김밥집. `status` = `approved` / `pending` / `rejected` |
| `reviews` | 별점·밥 비율·추천 메뉴·한줄평·**사진 주소(`photo_url`)**. `unique(shop_id, voter_id)` = **기기당 한 표** |
| `admin_config` | 관리자 PIN 해시(bcrypt). RLS 정책이 없어 앱에서는 읽을 수 없음 |
| Storage `gimbap-photos` | 리뷰 사진(공개 버킷·2MB·jpeg/png/webp). 경로는 `{가게 id}/{기기 id}-{시각}.jpg` |

- 브라우저에는 내 **닉네임**과 **기기 ID**(`gimbapmap.voter.v1`)만 저장됩니다.
- 새로 신청한 집은 `pending` 으로 저장되고, **관리자가 승인해야** 지도에 공개됩니다.
- RLS: anon 은 승인된 집·리뷰만 SELECT, 신청(`pending`)만 INSERT(`shops` UPDATE·DELETE 불가),
  리뷰는 승인된 집에만 쓰기 가능. 관리자 기능은 PIN 을 검증하는 `SECURITY DEFINER` RPC 입니다.

## 관리자

앱 아래 **🔒 관리자** → PIN 입력 →

- **승인 대기**: ✅ 승인 / ❌ 거절 / ✏️ 수정
- **등록된 가게**: ✏️ 수정(이름·동네·주소·영업시간·전화·위치) / 🗑️ 삭제(리뷰까지 함께 삭제, 되돌릴 수 없음)
- **📸 리뷰 관리**: 최근 리뷰 20개와 올라온 사진을 보고 **🗑️ 사진 지우기** / **🗑️ 리뷰 삭제**(사진 파일까지 같이 삭제)

수정·삭제·승인은 PIN 을 검증하는 `SECURITY DEFINER` RPC(`admin_update_shop` · `admin_delete_shop` · `admin_set_shop_status` · `admin_clear_review_photo` · `admin_delete_review`)로 처리하고, 끝나면 지도·목록을 바로 다시 불러옵니다.
PIN 은 이 저장소에 두지 않습니다(공개 저장소라 PIN 을 적으면 누구나 관리자가 됩니다). 잊으면 Supabase SQL Editor 에서
`update public.admin_config set pin_hash = extensions.crypt('새 PIN', extensions.gen_salt('bf'));` 로 바꾸면 됩니다.

## 로컬에서 보기

```bash
cd namusiki-web/gimbap-map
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
