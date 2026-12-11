# 🍙 우장산 김밥 도장깨기 지도

피클 앱 밖에서 누구나 열 수 있는 공개 웹 지도입니다.

- 주소: <https://lns9993-sudo.github.io/Namusiki/gimbap-map/>
- 우장산 김밥집 3곳(원조김밥 우장산점 · 우월김밥 · 뚱채김밥 우장산역점)을 지도에 표시
- 가게마다 **별점 · 밥/속재료 비율 · 추천 메뉴 · 한줄평**을 남길 수 있음
- **네이버 지도 앱 바로 열기** (모바일 사파리/크롬에서 유니버설 링크로 앱 전환)
- **링크 공유** 버튼으로 카톡 등에 바로 공유 (Open Graph 미리보기 포함)
- 새 김밥집 추가 + 지도에서 핀 위치 찍기

## 구성

| 파일 | 설명 |
| --- | --- |
| `index.html` | 사이트 전체 (HTML/CSS/JS 한 파일) |
| `og-image.png` | 카톡·문자 공유 미리보기 이미지 (1200×630) |
| `icon-180.png` | 아이폰 홈 화면 아이콘 |
| `favicon.svg` | 브라우저 탭 아이콘 |
| `.nojekyll` | GitHub Pages에서 Jekyll 빌드 생략 |

지도는 **Leaflet 1.9.4 + OpenStreetMap** 타일을 CDN에서 불러옵니다.
주소·좌표·영업시간은 2026-12-11 네이버 플레이스에서 확인한 값입니다.

## 저장 방식

서버가 없는 정적 사이트라 **별점·한줄평·추가한 가게는 `localStorage`(`gimbapmap.v1`)에만 저장**됩니다.
그래서 친구가 링크를 열어 남긴 기록은 친구 브라우저에 따로 쌓이고, 내 화면에는 보이지 않습니다.
여러 사람의 평가를 한 지도에 모으려면 별도 백엔드(DB)가 필요합니다.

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
