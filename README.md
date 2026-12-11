# 🥒 남식이 웹

공개 웹 도구 모음입니다. GitHub Pages로 서빙됩니다.

- 🍙 [우장산 김밥 도장깨기 지도](./gimbap-map/) — <https://lns9993-sudo.github.io/Namusiki/gimbap-map/>
- 🛒 [트레이더스 할인마](./traders-discount/) — <https://lns9993-sudo.github.io/Namusiki/traders-discount/>

## 구성

| 경로 | 설명 |
| --- | --- |
| `index.html` | 두 도구를 고르는 첫 화면 |
| `gimbap-map/` | 우장산 김밥집 지도 (Leaflet + OSM) |
| `traders-discount/` | 트레이더스 전단 할인·가격 이력 검색 |
| `.nojekyll` | GitHub Pages에서 Jekyll 빌드 생략 |

## 배포

`main` 브랜치에 push하면 GitHub Pages가 자동으로 다시 배포합니다.

```bash
git add -A
git commit -m "내용 수정"
git push
```
