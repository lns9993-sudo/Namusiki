# 🥒 남식이 웹

공개 웹 도구 모음입니다. GitHub Pages로 서빙됩니다.

- 🍙 [우장산 김밥 도장깨기 지도](./gimbap-map/) — <https://lns9993-sudo.github.io/Namusiki/gimbap-map/>
- 🛒 [트레이더스 할인마](./traders-discount/) — <https://lns9993-sudo.github.io/Namusiki/traders-discount/>
- 첫 화면: <https://lns9993-sudo.github.io/Namusiki/>

## 구성

| 경로 | 설명 |
| --- | --- |
| `index.html` | 두 도구를 고르는 첫 화면 |
| `gimbap-map/` | 우장산 김밥집 지도 (Leaflet + OpenStreetMap) |
| `traders-discount/` | 트레이더스 전단 할인·가격 이력 검색 |
| `.nojekyll` | GitHub Pages에서 Jekyll 빌드 생략 |

## 배포

이 저장소의 Pages는 **`gh-pages` 브랜치 루트**를 서빙합니다
(Pages 사이트 생성 시 `gh-pages` 브랜치가 자동으로 소스가 되었고,
연결된 GitHub 앱 권한으로는 소스를 `main`으로 바꾸는 API 호출이 막혀 있습니다).

그래서 `main`과 `gh-pages`를 같은 내용으로 유지합니다.

```bash
git add -A
git commit -m "내용 수정"
git push origin main
git push origin main:gh-pages   # 실제 배포되는 브랜치
```

push하면 1~2분 안에 <https://lns9993-sudo.github.io/Namusiki/> 가 갱신됩니다.
