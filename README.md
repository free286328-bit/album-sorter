# 앨범 정리

아이폰 기본 사진 앱의 앨범을 실제 촬영 시기 순으로 정렬하는 개인용 앱이다. 사진 원본은 건드리지 않고 앨범 안의 순서만 바꾼다.

## 지금 상태

순서 변경은 실제 아이폰의 테스트 앨범에서 확인했다. 지금 앱은 촬영 시기를 알아보는 데까지 하며, 실제 앨범의 순서는 아직 바꾸지 않는다. 앱은 [docs/INSTALL.md](docs/INSTALL.md)를 따라 설치한다. 진행 상황은 [docs/HANDOVER.md](docs/HANDOVER.md), 확인한 것과 못 한 것은 [docs/TEST_RESULTS.md](docs/TEST_RESULTS.md)에 있다.

## 구성

- `Sources/AlbumCore`: 순서 계산, 백업, 적용, 복원
- `Sources/AlbumCore/Timeline`: 촬영 시기 판단과 새 자료의 자리 제안
- `App/Probe`: 아이폰 앱. 순서는 테스트 앨범에서만 바꾸고 실제 앨범은 읽기만 한다
- `App/ProbeTests`: 시뮬레이터의 PhotoKit으로 실행하는 테스트

## 테스트 실행

핵심 로직은 Swift 6이 있는 곳이면 어디서나 실행된다.

    swift test

Docker만 있다면 다음과 같이 실행한다.

    docker run --rm -v "$PWD":/w -w /w swift:6.2 swift test

점검 앱은 Mac이 필요하다. `.github/workflows/verify.yml`이 GitHub의 Mac에서 빌드와 테스트를 실행한다.
